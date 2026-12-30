import Foundation

struct Game {
    let headers: [String: String]
    let startFEN: String
    let positions: [Position]
    let moves: [Move]
    let notation: [String]
    let result: String

    static let sample = try! Game(pgn: """
    [Event "Live Chess"]
    [Site "Chess.com"]
    [Date "2026.12.30"]
    [Round "?"]
    [White "yufannn"]
    [Black "vedalkar"]
    [Result "0-1"]
    [TimeControl "600"]
    [WhiteElo "517"]
    [BlackElo "547"]
    [Termination "vedalkar won by checkmate"]
    [ECO "C50"]
    [EndTime "6:54:05 GMT+0000"]
    [Link "https://www.chess.com/game/live/191264952066?move=0"]

    1. e4 e5 2. Nf3 Nc6 3. Bc4 f6 4. d4 d6 5. dxe5 fxe5 6. Bxg8 Rxg8 7. Bg5 Be7 8.
    Nc3 h6 9. Bh4 Bxh4 10. Nxh4 g5 11. Nf3 Be6 12. O-O Qf6 13. b3 O-O-O 14. Na4 b5
    15. Qe2 bxa4 16. Qa6+ Kd7 17. bxa4 Nd4 18. Nxd4 exd4 19. Rab1 Ra8 20. Qb7 Rgb8
    21. e5 Qxe5 22. Qf3 Rxb1 23. Rxb1 Rb8 24. Rxb8 Qe1# 0-1
    """)

    init(pgn: String) throws {
        let clean = try Self.stripComments(pgn)
        let tag = try NSRegularExpression(pattern: #"\[\s*(\w+)\s+"((?:\\.|[^"\\])*)"\s*\]"#)
        let ns = clean as NSString
        let range = NSRange(location: 0, length: ns.length)
        let tags = tag.matches(in: clean, range: range)
        if let first = tags.first, let last = tags.last {
            let tagBlock = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
            let middle = ns.substring(with: tagBlock)
            let remainder = tag.stringByReplacingMatches(
                in: middle, range: NSRange(location: 0, length: (middle as NSString).length), withTemplate: ""
            )
            guard remainder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ChessError.invalidPGN("Open one PGN game at a time.")
            }
        }
        var headers: [String: String] = [:]
        for match in tags {
            headers[ns.substring(with: match.range(at: 1))] = ns.substring(with: match.range(at: 2))
                .replacingOccurrences(of: #"\""#, with: "\"")
                .replacingOccurrences(of: #"\\"#, with: "\\")
        }
        if let variant = headers["Variant"], !["standard", "chess"].contains(variant.lowercased()) {
            throw ChessError.invalidPGN("This app supports standard chess. The PGN specifies \(variant).")
        }
        let fen = headers["FEN"] ?? Position.startFEN
        var position = try Position(fen: fen)
        var positions = [position]
        var moves: [Move] = []
        var notation: [String] = []
        var result: String?
        let body = tag.stringByReplacingMatches(in: clean, range: range, withTemplate: " ")
        for token in Self.tokens(body) {
            if result != nil { throw ChessError.invalidPGN("Open one PGN game at a time.") }
            if ["1-0", "0-1", "1/2-1/2", "*"].contains(token) {
                result = token
                continue
            }
            guard let move = position.move(matching: token) else {
                let dots = position.turn == .white ? "." : "..."
                throw ChessError.invalidPGN("Could not read \(position.fullmove)\(dots) \(token) as a legal move.")
            }
            moves.append(move)
            notation.append(position.san(move))
            position = position.applying(move)
            positions.append(position)
        }
        guard !moves.isEmpty || headers["FEN"] != nil else {
            throw ChessError.invalidPGN("Paste a PGN with at least one move, or a FEN in a PGN header.")
        }
        self.headers = headers
        startFEN = fen
        self.positions = positions
        self.moves = moves
        self.notation = notation
        self.result = result ?? headers["Result"] ?? "*"
    }

    func player(_ side: Side) -> String { headers[side.name] ?? side.name }
    func elo(_ side: Side) -> String? {
        guard let value = headers[side.name + "Elo"], let rating = Int(value), rating > 0 else { return nil }
        return value
    }

    static func tokens(_ body: String) -> [String] {
        body.replacingOccurrences(of: #"\$\d+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\d+\.{1,3}"#, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { !["...", "e.p.", "ep", "!?", "?!", "!", "?", "!!", "??"].contains($0) }
    }

    private static func stripComments(_ pgn: String) throws -> String {
        var output = ""
        var depth = 0
        var brace = false
        var lineComment = false
        var lineStart = true
        var quoted = false
        var escaped = false
        for char in pgn {
            if char.isNewline {
                lineComment = false
                lineStart = true
                output.append("\n")
                continue
            }
            if lineComment { continue }
            if brace {
                if char == "}" { brace = false }
                continue
            }
            if quoted {
                output.append(char)
                if char == "\"" && !escaped { quoted = false }
                escaped = char == "\\" && !escaped
                continue
            }
            if char == "{" || char == ";" || (lineStart && char == "%") {
                brace = char == "{"
                lineComment = !brace
                output.append(" ")
                continue
            }
            if !char.isWhitespace { lineStart = false }
            if char == "(" {
                depth += 1
                output.append(" ")
            } else if char == ")" {
                depth -= 1
                if depth < 0 { break }
            } else if depth == 0 && char != "\u{feff}" {
                if char == "\"" { quoted = true }
                output.append(char)
            }
        }
        guard depth == 0 && !brace && !quoted else {
            throw ChessError.invalidPGN("The PGN contains an unclosed tag, comment, or variation.")
        }
        return output
    }
}

struct Opening {
    let eco: String
    let name: String
}

struct OpeningLine: Identifiable {
    let opening: Opening
    let pgn: String
    var id: String { opening.eco + "|" + opening.name + "|" + pgn }
    var notation: [String] { Game.tokens(pgn) }

    func game() throws -> Game {
        let safeName = opening.name.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return try Game(pgn: """
        [Event "Opening study"]
        [Opening "\(safeName)"]
        [ECO "\(opening.eco)"]

        \(pgn) *
        """)
    }
}

struct OpeningBook {
    static let shared = OpeningBook()
    private var names: [String: Opening] = [:]
    private var prefixes: Set<String> = []
    private(set) var lines: [OpeningLine] = []

    private init() {
        for volume in ["a", "b", "c", "d", "e"] {
            guard let url = AppResources.url(volume, extension: "tsv"),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for row in text.split(whereSeparator: \.isNewline).dropFirst() {
                let fields = row.split(separator: "\t")
                guard fields.count == 3 else { continue }
                var key = ""
                for move in Game.tokens(String(fields[2])) {
                    key += move + " "
                    prefixes.insert(key)
                }
                let opening = Opening(eco: String(fields[0]), name: String(fields[1]))
                names[key] = opening
                lines.append(OpeningLine(opening: opening, pgn: String(fields[2])))
            }
        }
        lines.sort {
            let order = $0.opening.name.localizedStandardCompare($1.opening.name)
            if order != .orderedSame { return order == .orderedAscending }
            return $0.pgn.count < $1.pgn.count
        }
    }

    func lookup(_ game: Game) -> (opening: Opening?, plies: Int) {
        var match: Opening?
        var count = 0
        if game.startFEN == Position.startFEN {
            var key = ""
            for move in game.notation {
                key += move + " "
                guard prefixes.contains(key) else { break }
                count += 1
                match = names[key] ?? match
            }
        }
        if let opening = game.headers["Opening"], !opening.isEmpty && opening != "?" {
            match = Opening(eco: game.headers["ECO"] ?? match?.eco ?? "", name: opening)
        }
        if match == nil, let eco = game.headers["ECO"], !eco.isEmpty {
            match = Opening(eco: eco, name: "Opening from PGN")
        }
        return (match, count)
    }
}
