import Darwin
import Foundation

enum ReviewSpeed: String, CaseIterable, Identifiable {
    case quick = "Quick", standard = "Standard", deep = "Deep"
    var id: Self { self }
    var reviewNodes: Int {
        switch self {
        case .quick: 25_000
        case .standard: 100_000
        case .deep: 500_000
        }
    }
}

enum Score: Equatable {
    case centipawns(Int), mate(Int)

    var reversed: Score {
        switch self {
        case .centipawns(let value): .centipawns(-value)
        case .mate(let value): .mate(-value)
        }
    }

    var value: Int {
        switch self {
        case .centipawns(let value): max(-2500, min(2500, value))
        case .mate(let distance): (distance > 0 ? 1 : -1) * (10_000 - min(abs(distance), 999))
        }
    }

    var advantage: Double {
        switch self {
        case .centipawns(let cp): 1 / (1 + exp(-Double(cp) / 185))
        case .mate(let moves): moves > 0 ? 1 : 0
        }
    }

    var label: String {
        switch self {
        case .centipawns(let cp): cp == 0 ? "0.0" : String(format: "%+.1f", Double(cp) / 100)
        case .mate(let distance): distance > 0 ? "+M\(distance)" : "−M\(abs(distance))"
        }
    }
}

struct EngineLine: Identifiable {
    let rank: Int
    let depth: Int
    let score: Score
    let moves: [String]
    var id: Int { rank }

    func san(from root: Position, limit: Int = 8) -> String {
        var position = root
        var tokens: [String] = []
        for (index, uci) in moves.prefix(limit).enumerated() {
            guard let move = position.matchingUCI(uci) else { break }
            if position.turn == .white {
                tokens.append("\(position.fullmove).")
            } else if index == 0 {
                tokens.append("\(position.fullmove)...")
            }
            tokens.append(position.san(move))
            position = position.applying(move)
        }
        return tokens.joined(separator: " ")
    }
}

struct Analysis {
    let lines: [EngineLine]
    let whiteScore: Score
    let terminal: String?

    static func terminal(for position: Position) -> Analysis? {
        guard position.legalMoves().isEmpty else { return nil }
        if position.inCheck(position.turn) {
            let winner = position.turn.opposite
            return Analysis(lines: [], whiteScore: .mate(winner == .white ? 1 : -1),
                            terminal: "Checkmate · \(winner.name) wins")
        }
        return Analysis(lines: [], whiteScore: .centipawns(0), terminal: "Stalemate")
    }
}

enum EngineError: LocalizedError {
    case missing, stopped, timeout, output(String)
    var errorDescription: String? {
        switch self {
        case .missing: "Stockfish was not found. Choose the executable from your Stockfish clone."
        case .stopped: "Stockfish stopped responding. Check that its neural network is available."
        case .timeout: "Stockfish took too long to respond. Try running the review again."
        case .output(let message): message
        }
    }
}

enum EngineLocation {
    static func executable(at path: String) -> URL? {
        let cleaned = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = (cleaned as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        var isDirectory: ObjCBool = false
        let files = FileManager.default
        guard files.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
              files.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }

    static func find() -> URL? {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let clone = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let appClone = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let candidates: [String?] = [
            UserDefaults.standard.string(forKey: "stockfishPath"),
            ProcessInfo.processInfo.environment["STOCKFISH_PATH"],
            Bundle.main.url(forAuxiliaryExecutable: "stockfish")?.path,
            appClone.appendingPathComponent("src/stockfish").path,
            clone.appendingPathComponent("src/stockfish").path,
            clone.appendingPathComponent("Stockfish/src/stockfish").path,
            root.appendingPathComponent("src/stockfish").path,
            root.appendingPathComponent("../src/stockfish").path
        ]
        for path in candidates.compactMap({ $0 }) {
            if let executable = executable(at: path) { return executable }
        }
        return nil
    }
}

final class Stockfish {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var pending = Data()
    private var multiPV = 0

    init(executable: URL) throws {
        process.executableURL = executable
        process.currentDirectoryURL = executable.deletingLastPathComponent()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        try process.run()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try send("uci")
            try wait(for: "uciok")
            try send("setoption name Threads value 1")
            try send("setoption name Hash value 32")
            try send("isready")
            try wait(for: "readyok")
        } catch {
            if process.isRunning { process.terminate() }
            throw error
        }
    }

    deinit {
        if process.isRunning { process.terminate() }
    }

    func analyze(fen: String, history: [Move], position: Position, nodes: Int,
                 variations: Int = 1, only: Move? = nil) throws -> Analysis {
        try Task.checkCancellation()
        if let terminal = Analysis.terminal(for: position) { return terminal }
        if multiPV != variations {
            try send("setoption name MultiPV value \(variations)")
            multiPV = variations
        }
        var command = "position fen " + fen
        if !history.isEmpty { command += " moves " + history.map(\.uci).joined(separator: " ") }
        try send(command)
        let restriction = only.map { " searchmoves " + $0.uci } ?? ""
        try send("go nodes \(nodes)" + restriction)
        var lines: [Int: EngineLine] = [:]
        let deadline = ProcessInfo.processInfo.systemUptime + 25
        while true {
            let row = try readLine(deadline: deadline)
            if row.hasPrefix("bestmove") { break }
            if row.contains("Failed to load") || row.contains("Network evaluation parameters") {
                throw EngineError.output(row.replacingOccurrences(of: "info string ", with: ""))
            }
            if let line = Self.parse(row) { lines[line.rank] = line }
        }
        let sorted = lines.values.sorted { $0.rank < $1.rank }
        guard let best = sorted.first else { throw EngineError.output("Stockfish returned no evaluation.") }
        return Analysis(lines: sorted, whiteScore: position.turn == .white ? best.score : best.score.reversed, terminal: nil)
    }

    static func parse(_ text: String) -> EngineLine? {
        let words = text.split(separator: " ")
        guard words.first == "info", !words.contains("upperbound"), !words.contains("lowerbound"),
              let scoreIndex = words.firstIndex(of: "score"), words.count > scoreIndex + 2,
              let value = Int(words[scoreIndex + 2]),
              let pv = words.firstIndex(of: "pv"), pv + 1 < words.count,
              let depthIndex = words.firstIndex(of: "depth"), depthIndex + 1 < words.count,
              let depth = Int(words[depthIndex + 1]) else { return nil }
        let rankIndex = words.firstIndex(of: "multipv")
        let rank = rankIndex.flatMap { $0 + 1 < words.count ? Int(words[$0 + 1]) : nil } ?? 1
        let score: Score = words[scoreIndex + 1] == "mate" ? .mate(value) : .centipawns(value)
        return EngineLine(rank: rank, depth: depth, score: score, moves: words[(pv + 1)...].map(String.init))
    }

    private func send(_ command: String) throws {
        guard process.isRunning else { throw EngineError.stopped }
        try input.fileHandleForWriting.write(contentsOf: Data((command + "\n").utf8))
    }

    private func wait(for marker: String) throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 12
        while try readLine(deadline: deadline) != marker {}
    }

    private func readLine(deadline: TimeInterval) throws -> String {
        let handle = output.fileHandleForReading
        while true {
            try Task.checkCancellation()
            if let newline = pending.firstIndex(of: 10) {
                let line = String(decoding: pending[..<newline], as: UTF8.self)
                pending.removeSubrange(...newline)
                return line.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else { throw EngineError.timeout }
            var fd = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&fd, 1, 80)
            if ready < 0 && errno != EINTR { throw EngineError.stopped }
            if ready > 0 {
                var bytes = [UInt8](repeating: 0, count: 8192)
                let count = bytes.withUnsafeMutableBytes { Darwin.read(handle.fileDescriptor, $0.baseAddress, $0.count) }
                guard count > 0 else { throw EngineError.stopped }
                pending.append(contentsOf: bytes.prefix(count))
            }
        }
    }
}

enum Grade: String, CaseIterable, Identifiable {
    case brilliant = "Brilliant", great = "Great", best = "Best", excellent = "Excellent", good = "Good",
         book = "Book", forced = "Forced", inaccuracy = "Inaccuracy", mistake = "Mistake",
         miss = "Miss", missedWin = "Missed Win", blunder = "Blunder"

    var id: Self { self }

    var mark: String {
        switch self {
        case .brilliant: "!!"
        case .great: "!"
        case .best: "★"
        case .excellent: "✦"
        case .good: "✓"
        case .book: "▣"
        case .forced: "→"
        case .miss: "×"
        case .missedWin: "−"
        case .inaccuracy: "?!"
        case .mistake: "?"
        case .blunder: "??"
        }
    }

    var detail: String {
        switch self {
        case .brilliant: "A sound sacrifice supported by the engine line."
        case .great: "The engine’s strongest move, with a clear gap to the alternatives."
        case .best: "Matches Stockfish’s first choice."
        case .excellent: "Keeps nearly all of the position’s value."
        case .good: "Keeps the position close to the engine’s best line."
        case .book: "Appears in a known opening line."
        case .forced: "This was the only legal move."
        case .miss: "Misses a forced mate while keeping a winning advantage."
        case .missedWin: "Lets a winning advantage slip away."
        case .inaccuracy: "Gives away some of the position’s advantage."
        case .mistake: "Gives the opponent a substantially better position."
        case .blunder: "Loses a decisive amount of value or allows forced mate."
        }
    }
}

struct MoveReview {
    let grade: Grade
    let best: EngineLine
    let played: EngineLine

    static func classify(position: Position, move: Move, best: EngineLine, played: EngineLine,
                         book: Bool, runnerUp: EngineLine? = nil) -> Grade {
        if book { return .book }
        if position.legalMoves().count == 1 { return .forced }
        let loss = max(0, best.score.advantage - played.score.advantage)
        let cpLoss = max(0, best.score.value - played.score.value)
        if best.score.advantage >= 0.85 && played.score.advantage >= 0.35 &&
            played.score.advantage < 0.69 && loss >= 0.20 { return .missedWin }
        if case .mate(let distance) = best.score, distance > 0,
           case .centipawns = played.score, played.score.advantage >= 0.85 { return .miss }
        if loss >= 0.25 && cpLoss >= 160 { return .blunder }
        if loss >= 0.14 && cpLoss >= 85 { return .mistake }
        if loss >= 0.07 && cpLoss >= 40 { return .inaccuracy }
        if cpLoss <= 35, played.score.advantage >= 0.48, losesMaterial(position, move, played.moves) {
            return .brilliant
        }
        if best.moves.first == move.uci {
            if let runnerUp, best.score.advantage >= 0.48,
               best.score.advantage - runnerUp.score.advantage >= 0.19,
               case .centipawns = best.score { return .great }
            return .best
        }
        if loss <= 0.035 || cpLoss <= 30 { return .excellent }
        return .good
    }

    private static func losesMaterial(_ position: Position, _ move: Move, _ pv: [String]) -> Bool {
        guard position[move.from]?.kind.value ?? 0 >= 3, pv.count >= 4,
              let reply = position.applying(move).matchingUCI(pv[1]), reply.to == move.to else { return false }
        var current = position.applying(move).applying(reply)
        for token in pv.dropFirst(2).prefix(2) {
            guard let next = current.matchingUCI(token) else { return false }
            current = current.applying(next)
        }
        return position.material(for: position.turn) - current.material(for: position.turn) >= 2
    }
}
