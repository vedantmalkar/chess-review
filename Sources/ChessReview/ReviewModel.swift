import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TrailStep: Identifiable {
    let id: Int
    let label: String
}

@MainActor
final class ReviewModel: ObservableObject {
    @Published private(set) var capturedPieces: [Piece] = []
    @Published private(set) var game = Game.sample
    @Published private(set) var position = Game.sample.positions[0]
    @Published private(set) var legal = Game.sample.positions[0].legalMoves()
    @Published private(set) var path: [Move] = []
    @Published private(set) var reviews: [Int: MoveReview] = [:]
    @Published private(set) var positionAnalysis: Analysis?
    @Published private(set) var liveBusy = false
    @Published private(set) var reviewing = false
    @Published private(set) var playing = false
    @Published private(set) var selected: Square?
    @Published var promotion: [Move] = []
    @Published var facing: Side = .black
    @Published var showArrow = true
    @Published var speed = ReviewSpeed.standard
    @Published var error: String?
    @Published private(set) var engineURL = EngineLocation.find()
    @Published private(set) var opening: Opening?
    @Published private(set) var bookPlies = 0

    private let sounds = MoveSounds()
    private var started = false
    private var reviewTask: Task<Void, Never>?
    private var liveTask: Task<Void, Never>?
    private var playbackTask: Task<Void, Never>?
    private var savedBranches: [[Move]: [Move]] = [:]
    private var preferred: [[Move]: Move] = [:]
    private var evaluations: [[Move]: Analysis] = [:]
    private var liveCache: [[Move]: Analysis] = [:]

    var mainPly: Int? { game.moves.starts(with: path) ? path.count : nil }
    var commonPly: Int { zip(path, game.moves).prefix(while: { $0 == $1 }).count }
    var currentReview: MoveReview? { mainPly.flatMap { reviews[$0] } }
    var selectedTargets: Set<Square> { Set(legal.filter { $0.from == selected }.map(\.to)) }
    var forwardChoices: [Move] { savedBranches[path] ?? [] }
    var canGoForward: Bool { nextMove != nil }
    var evaluation: Analysis? { positionAnalysis ?? evaluations[path] }
    var bestMove: Move? { evaluation?.lines.first?.moves.first.flatMap(position.matchingUCI) }
    var lastMove: Move? { path.last }

    var boardGrade: Grade? {
        guard let ply = mainPly, ply > 0 else { return nil }
        return reviews[ply]?.grade ?? (ply <= bookPlies ? .book : nil)
    }

    func captures(by side: Side) -> [Piece] {
        capturedPieces.filter { $0.side == side.opposite }.sorted { $0.kind.value < $1.kind.value }
    }

    var trail: [TrailStep] {
        guard mainPly == nil else { return [] }
        var position = game.positions[commonPly]
        return path.dropFirst(commonPly).enumerated().map { offset, move in
            let prefix = position.turn == .white ? "\(position.fullmove)." : "\(position.fullmove)..."
            let step = TrailStep(id: commonPly + offset + 1, label: prefix + " " + position.san(move))
            position = position.applying(move)
            return step
        }
    }

    private var nextMove: Move? {
        if let index = mainPly, index < game.moves.count { return game.moves[index] }
        if let choice = preferred[path] { return choice }
        return forwardChoices.first
    }

    func start() {
        guard !started else { return }
        started = true
        updateOpening()
        review()
        analyzePosition()
    }

    func load(pgn: String) throws {
        load(game: try Game(pgn: pgn))
    }

    func loadSample() { load(game: .sample) }

    func load(game imported: Game) {
        started = true
        pause()
        reviewTask?.cancel()
        liveTask?.cancel()
        savedBranches.removeAll()
        preferred.removeAll()
        evaluations.removeAll()
        liveCache.removeAll()
        positionAnalysis = nil
        game = imported
        reviews.removeAll()
        updateOpening()
        if imported.player(.black).lowercased() == "vedalkar" {
            facing = .black
        } else {
            facing = .white
        }
        navigate(to: [])
        review()
    }

    func openPGN() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "pgn") ?? .plainText, .plainText]
        panel.message = "Choose a standard chess PGN containing one game."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text: String
            if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
                text = utf8
            } else if let latin = try? String(contentsOf: url, encoding: .isoLatin1) {
                text = latin
            } else {
                text = try String(contentsOf: url)
            }
            try load(pgn: text)
        } catch {
            self.error = error.localizedDescription
        }
    }

    func setEnginePath(_ path: String) throws {
        guard let executable = EngineLocation.executable(at: path) else {
            throw EngineError.output("Enter the path to an executable Stockfish file, such as ~/Open_Source/Stockfish/src/stockfish.")
        }
        UserDefaults.standard.set(executable.path, forKey: "stockfishPath")
        guard executable != engineURL else { return }
        engineURL = executable
        if started { restartAnalysis() }
    }

    private func updateOpening() {
        (opening, bookPlies) = OpeningBook.shared.lookup(game)
    }

    func restartAnalysis() {
        liveCache.removeAll()
        review()
        analyzePosition()
    }

    func review() {
        reviewTask?.cancel()
        reviews.removeAll()
        evaluations.removeAll()
        guard let executable = engineURL else {
            reviewing = false
            return
        }
        let game = self.game
        let bookPlies = self.bookPlies
        let nodes = speed.reviewNodes
        reviewing = true
        error = nil
        reviewTask = Task.detached(priority: .utility) { [weak self] in
            do {
                let engine = try Stockfish(executable: executable)
                var history: [Move] = []
                for (index, move) in game.moves.enumerated() {
                    try Task.checkCancellation()
                    let position = game.positions[index]
                    let analysis = try engine.analyze(fen: game.startFEN, history: history, position: position,
                                                      nodes: nodes, variations: 2)
                    guard let best = analysis.lines.first else { break }
                    let played: EngineLine
                    if best.moves.first == move.uci {
                        played = best
                    } else {
                        let forced = try engine.analyze(fen: game.startFEN, history: history, position: position,
                                                        nodes: nodes, only: move)
                        guard let forcedLine = forced.lines.first else { break }
                        played = forcedLine
                    }
                    let grade = MoveReview.classify(position: position, move: move, best: best, played: played,
                                                    book: index < bookPlies, runnerUp: analysis.lines.dropFirst().first)
                    await self?.storeReview(index: index, analysis: analysis,
                                            review: MoveReview(grade: grade, best: best, played: played))
                    history.append(move)
                }
                let final = try engine.analyze(fen: game.startFEN, history: history,
                                               position: game.positions[history.count], nodes: nodes)
                await self?.completeReview(history: history, final: final, error: nil)
            } catch is CancellationError {
            } catch {
                await self?.completeReview(history: [], final: nil, error: error.localizedDescription)
            }
        }
    }

    private func storeReview(index: Int, analysis: Analysis, review: MoveReview) {
        guard !Task.isCancelled else { return }
        evaluations[Array(game.moves.prefix(index))] = analysis
        reviews[index + 1] = review
    }

    private func completeReview(history: [Move], final: Analysis?, error: String?) {
        guard !Task.isCancelled else { return }
        if let final { evaluations[history] = final }
        if let error { self.error = error }
        reviewing = false
    }

    private func analyzePosition() {
        liveTask?.cancel()
        positionAnalysis = liveCache[path] ?? Analysis.terminal(for: position)
        liveBusy = false
        guard positionAnalysis == nil, let executable = engineURL else { return }
        let history = path
        let position = self.position
        let fen = game.startFEN
        let nodes = max(100_000, speed.reviewNodes * 2)
        liveBusy = true
        liveTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(170))
                let engine = try Stockfish(executable: executable)
                let result = try engine.analyze(fen: fen, history: history, position: position, nodes: nodes, variations: 3)
                await self?.completeLive(history: history, result: result)
            } catch is CancellationError {
            } catch {
                await self?.completeLive(history: history, result: nil, error: error.localizedDescription)
            }
        }
    }

    private func completeLive(history: [Move], result: Analysis?, error: String? = nil) {
        guard !Task.isCancelled, history == path else { return }
        if let result {
            liveCache[history] = result
            positionAnalysis = result
        }
        if let error { self.error = error }
        liveBusy = false
    }

    private func navigate(to destination: [Move]) {
        let forwardStep = destination.count == path.count + 1 && destination.starts(with: path)
        let backwardStep = path.count == destination.count + 1 && path.starts(with: destination)
        let captureSound = forwardStep && destination.last.map { position.captured(by: $0) != nil } == true
        var next = game.positions[0]
        var captures: [Piece] = []
        for move in destination {
            if let piece = next.captured(by: move) { captures.append(piece) }
            next = next.applying(move)
        }
        path = destination
        withAnimation(forwardStep || backwardStep ? .easeInOut(duration: 0.21) : nil) {
            position = next
            capturedPieces = captures
        }
        if forwardStep && UserDefaults.standard.object(forKey: "moveSounds") as? Bool != false {
            sounds.play(capture: captureSound)
        }
        legal = next.legalMoves()
        selected = nil
        promotion = []
        analyzePosition()
    }

    func jump(to ply: Int) {
        pause()
        navigate(to: Array(game.moves.prefix(ply)))
    }

    func jumpInVariation(to ply: Int) {
        pause()
        navigate(to: Array(path.prefix(ply)))
    }

    func back() {
        pause()
        guard !path.isEmpty else { return }
        navigate(to: Array(path.dropLast()))
    }

    func forward() {
        pause()
        if let nextMove { navigate(to: path + [nextMove]) }
    }

    func togglePlayback() {
        if playing { pause(); return }
        guard mainPly != nil else { return }
        if path.count == game.moves.count { navigate(to: []) }
        guard !game.moves.isEmpty else { return }
        playing = true
        playbackTask = Task { [weak self] in
            while let self, let ply = self.mainPly, ply < self.game.moves.count {
                do { try await Task.sleep(for: .milliseconds(950)) } catch { return }
                self.navigate(to: Array(self.game.moves.prefix(ply + 1)))
            }
            self?.pause()
        }
    }

    func pause() {
        playbackTask?.cancel()
        playbackTask = nil
        playing = false
    }

    func tap(_ square: Square) {
        pause()
        let candidates = legal.filter { $0.from == selected && $0.to == square }
        if candidates.count > 1 {
            promotion = candidates
        } else if let move = candidates.first {
            make(move)
        } else {
            selected = position[square]?.side == position.turn && selected != square ? square : nil
        }
    }

    func make(_ move: Move) {
        pause()
        guard legal.contains(move) else { return }
        let onMainLine = mainPly.map { $0 < game.moves.count && game.moves[$0] == move } ?? false
        if !onMainLine && !(savedBranches[path] ?? []).contains(move) {
            savedBranches[path, default: []].append(move)
        }
        preferred[path] = move
        navigate(to: path + [move])
    }
}
