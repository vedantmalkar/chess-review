import Foundation

enum Side: String, Hashable {
    case white = "w", black = "b"
    var opposite: Side { self == .white ? .black : .white }
    var step: Int { self == .white ? 1 : -1 }
    var home: Int { self == .white ? 0 : 7 }
    var name: String { self == .white ? "White" : "Black" }
}

enum Kind: String, CaseIterable {
    case pawn = "p", knight = "n", bishop = "b", rook = "r", queen = "q", king = "k"
    static let promotions: [Kind] = [.queen, .rook, .bishop, .knight]

    var value: Int {
        switch self {
        case .pawn: 1
        case .knight, .bishop: 3
        case .rook: 5
        case .queen: 9
        case .king: 0
        }
    }

    var glyph: String {
        switch self {
        case .pawn: "♟"
        case .knight: "♞"
        case .bishop: "♝"
        case .rook: "♜"
        case .queen: "♛"
        case .king: "♚"
        }
    }

    var name: String {
        switch self {
        case .pawn: "Pawn"
        case .knight: "Knight"
        case .bishop: "Bishop"
        case .rook: "Rook"
        case .queen: "Queen"
        case .king: "King"
        }
    }
}

struct Piece: Equatable {
    let side: Side
    let kind: Kind
}

struct DisplayedPiece: Identifiable, Equatable {
    let id: Int
    let square: Square
    let piece: Piece
}

struct Square: Hashable {
    static let files = Array("abcdefgh")
    let index: Int
    var file: Int { index % 8 }
    var rank: Int { index / 8 }
    var name: String { "\(Self.files[file])\(rank + 1)" }

    init(_ index: Int) { self.index = index }

    init?(file: Int, rank: Int) {
        guard (0..<8).contains(file), (0..<8).contains(rank) else { return nil }
        index = rank * 8 + file
    }

    init?(_ name: String) {
        let chars = Array(name)
        guard chars.count == 2, let file = Self.files.firstIndex(of: chars[0]),
              let rank = chars[1].wholeNumberValue else { return nil }
        self.init(file: file, rank: rank - 1)
    }

    func offset(_ x: Int, _ y: Int) -> Square? {
        Square(file: file + x, rank: rank + y)
    }
}

struct Move: Hashable {
    let from: Square
    let to: Square
    var promotion: Kind? = nil
    var uci: String { from.name + to.name + (promotion?.rawValue ?? "") }
}

enum ChessError: LocalizedError {
    case invalidFEN
    case invalidPGN(String)

    var errorDescription: String? {
        switch self {
        case .invalidFEN: "The FEN does not describe a valid standard chess position."
        case .invalidPGN(let detail): detail
        }
    }
}

struct Position {
    static let startFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
    static let start = try! Position(fen: startFEN)
    private static let diagonal = [(1, 1), (1, -1), (-1, 1), (-1, -1)]
    private static let straight = [(1, 0), (-1, 0), (0, 1), (0, -1)]
    private static let adjacent = straight + diagonal
    private static let jumps = [(1, 2), (2, 1), (-1, 2), (-2, 1), (1, -2), (2, -1), (-1, -2), (-2, -1)]

    private(set) var board: [Piece?] = Array(repeating: nil, count: 64)
    private var pieceIDs: [Int?] = Array(repeating: nil, count: 64)
    private(set) var turn: Side
    private var rights: Set<Character>
    private var passant: Square?
    private var halfmove: Int
    private(set) var fullmove: Int
    private var kings = [Square(4), Square(60)]

    init(fen: String) throws {
        let fields = fen.split(whereSeparator: \.isWhitespace)
        guard fields.count == 6, let turn = Side(rawValue: String(fields[1])),
              let halfmove = Int(fields[4]), (0...10_000).contains(halfmove),
              let fullmove = Int(fields[5]), (1...10_000).contains(fullmove) else { throw ChessError.invalidFEN }
        self.turn = turn
        self.halfmove = halfmove
        self.fullmove = fullmove
        rights = fields[2] == "-" ? [] : Set(fields[2])
        passant = Square(String(fields[3]))
        guard rights.allSatisfy({ "KQkq".contains($0) }),
              fields[2] == "-" || rights.count == fields[2].count,
              fields[3] == "-" || passant != nil else { throw ChessError.invalidFEN }
        let ranks = fields[0].split(separator: "/", omittingEmptySubsequences: false)
        guard ranks.count == 8 else { throw ChessError.invalidFEN }
        for (rank, row) in ranks.reversed().enumerated() {
            var file = 0
            for char in row {
                if let count = char.wholeNumberValue, (1...8).contains(count) {
                    file += count
                } else if file < 8, let kind = Kind(rawValue: char.lowercased()),
                          kind != .pawn || (1...6).contains(rank) {
                    pieceIDs[rank * 8 + file] = rank * 8 + file
                    board[rank * 8 + file] = Piece(side: char.isUppercase ? .white : .black, kind: kind)
                    file += 1
                } else {
                    throw ChessError.invalidFEN
                }
            }
            guard file == 8 else { throw ChessError.invalidFEN }
        }
        for side in [Side.white, .black] {
            let sidePieces = board.indices.filter { board[$0]?.side == side }
            let kingSquares = sidePieces.filter { board[$0]?.kind == .king }
            guard kingSquares.count == 1, sidePieces.count <= 16,
                  sidePieces.filter({ board[$0]?.kind == .pawn }).count <= 8 else { throw ChessError.invalidFEN }
            kings[side == .white ? 0 : 1] = Square(kingSquares[0])
            for kingSide in [true, false] where rights.contains(Self.castlingRight(side, kingSide)) {
                guard self[square(4, side.home)] == Piece(side: side, kind: .king),
                      self[square(kingSide ? 7 : 0, side.home)] == Piece(side: side, kind: .rook)
                else { throw ChessError.invalidFEN }
            }
        }
        if let target = passant {
            guard target.rank == (turn == .white ? 5 : 2), self[target] == nil,
                  let pawn = target.offset(0, -turn.step), let origin = target.offset(0, turn.step),
                  self[pawn] == Piece(side: turn.opposite, kind: .pawn), self[origin] == nil else {
                throw ChessError.invalidFEN
            }
        }
        guard !inCheck(turn.opposite) else { throw ChessError.invalidFEN }
    }

    subscript(_ square: Square) -> Piece? { board[square.index] }

    var displayedPieces: [DisplayedPiece] {
        board.indices.compactMap { index in
            guard let piece = board[index], let id = pieceIDs[index] else { return nil }
            return DisplayedPiece(id: id, square: Square(index), piece: piece)
        }
    }

    func captured(by move: Move) -> Piece? {
        if self[move.from]?.kind == .pawn, move.to == passant, self[move.to] == nil,
           let passedPawn = move.to.offset(0, -turn.step) {
            return self[passedPawn]
        }
        return self[move.to]
    }

    func kingSquare(_ side: Side) -> Square { kings[side == .white ? 0 : 1] }

    func inCheck(_ side: Side) -> Bool {
        attacked(kingSquare(side), by: side.opposite)
    }

    private func square(_ file: Int, _ rank: Int) -> Square { Square(rank * 8 + file) }

    private static func castlingRight(_ side: Side, _ kingSide: Bool) -> Character {
        switch (side, kingSide) {
        case (.white, true): "K"
        case (.white, false): "Q"
        case (.black, true): "k"
        case (.black, false): "q"
        }
    }

    private func attacked(_ target: Square, by side: Side) -> Bool {
        for x in [-1, 1] {
            if let from = target.offset(x, -side.step), self[from] == Piece(side: side, kind: .pawn) { return true }
        }
        for (x, y) in Self.jumps {
            if let from = target.offset(x, y), self[from] == Piece(side: side, kind: .knight) { return true }
        }
        for (x, y) in Self.adjacent {
            var distance = 1
            while let from = target.offset(x * distance, y * distance) {
                if let piece = self[from] {
                    let slider: Kind = x == 0 || y == 0 ? .rook : .bishop
                    if piece.side == side && (piece.kind == slider || piece.kind == .queen ||
                        (distance == 1 && piece.kind == .king)) { return true }
                    break
                }
                distance += 1
            }
        }
        return false
    }

    func legalMoves() -> [Move] {
        var moves: [Move] = []
        for index in board.indices where board[index]?.side == turn {
            let from = Square(index)
            let piece = board[index]!
            switch piece.kind {
            case .pawn:
                func add(_ to: Square) {
                    if to.rank == turn.opposite.home {
                        moves.append(contentsOf: Kind.promotions.map { Move(from: from, to: to, promotion: $0) })
                    } else {
                        moves.append(Move(from: from, to: to))
                    }
                }
                if let to = from.offset(0, turn.step), self[to] == nil {
                    add(to)
                    if from.rank == turn.home + turn.step,
                       let double = to.offset(0, turn.step), self[double] == nil { add(double) }
                }
                for x in [-1, 1] {
                    guard let to = from.offset(x, turn.step) else { continue }
                    if self[to]?.side == turn.opposite || to == passant { add(to) }
                }
            case .knight, .bishop, .rook, .queen, .king:
                let directions: [(Int, Int)]
                switch piece.kind {
                case .knight: directions = Self.jumps
                case .bishop: directions = Self.diagonal
                case .rook: directions = Self.straight
                default: directions = Self.adjacent
                }
                for (x, y) in directions {
                    var distance = 1
                    while let to = from.offset(x * distance, y * distance), self[to]?.side != turn {
                        moves.append(Move(from: from, to: to))
                        if self[to] != nil || piece.kind == .knight || piece.kind == .king { break }
                        distance += 1
                    }
                }
                if piece.kind == .king, from == square(4, turn.home), !inCheck(turn) {
                    for kingSide in [true, false] where rights.contains(Self.castlingRight(turn, kingSide)) {
                        let emptyFiles = kingSide ? [5, 6] : [1, 2, 3]
                        let transit = square(kingSide ? 5 : 3, turn.home)
                        if emptyFiles.allSatisfy({ self[square($0, turn.home)] == nil }),
                           !applying(Move(from: from, to: transit)).inCheck(turn) {
                            moves.append(Move(from: from, to: square(kingSide ? 6 : 2, turn.home)))
                        }
                    }
                }
            }
        }
        return moves.filter { self[$0.to]?.kind != .king && !applying($0).inCheck(turn) }
    }

    func applying(_ move: Move) -> Position {
        guard let piece = self[move.from] else { return self }
        var next = self
        next.pieceIDs[move.to.index] = next.pieceIDs[move.from.index]
        next.pieceIDs[move.from.index] = nil
        next.board[move.from.index] = nil
        next.board[move.to.index] = Piece(side: turn, kind: move.promotion ?? piece.kind)
        next.passant = nil

        if piece.kind == .pawn {
            if move.to == passant && self[move.to] == nil,
               let captured = move.to.offset(0, -turn.step) {
                next.board[captured.index] = nil
                next.pieceIDs[captured.index] = nil
            }
            if abs(move.to.rank - move.from.rank) == 2 { next.passant = move.from.offset(0, turn.step) }
        }
        if piece.kind == .king {
            next.kings[turn == .white ? 0 : 1] = move.to
            next.rights.remove(Self.castlingRight(turn, true))
            next.rights.remove(Self.castlingRight(turn, false))
            if abs(move.to.file - move.from.file) == 2 {
                let kingSide = move.to.file == 6
                let rookFrom = square(kingSide ? 7 : 0, turn.home)
                let rookTo = square(kingSide ? 5 : 3, turn.home)
                next.pieceIDs[rookTo.index] = next.pieceIDs[rookFrom.index]
                next.pieceIDs[rookFrom.index] = nil
                next.board[rookTo.index] = next.board[rookFrom.index]
                next.board[rookFrom.index] = nil
            }
        }
        for side in [Side.white, .black] {
            for kingSide in [true, false] where next.rights.contains(Self.castlingRight(side, kingSide)) {
                let corner = square(kingSide ? 7 : 0, side.home)
                if move.from == corner || move.to == corner { next.rights.remove(Self.castlingRight(side, kingSide)) }
            }
        }
        next.halfmove = piece.kind == .pawn || self[move.to] != nil ? 0 : halfmove + 1
        next.fullmove = fullmove + (turn == .black ? 1 : 0)
        next.turn = turn.opposite
        return next
    }

    func san(_ move: Move, legal: [Move]? = nil) -> String {
        guard let piece = self[move.from] else { return move.uci }
        var notation = ""
        if piece.kind == .king && abs(move.from.file - move.to.file) == 2 {
            notation = move.to.file == 6 ? "O-O" : "O-O-O"
        } else {
            let capture = self[move.to] != nil || (piece.kind == .pawn && move.from.file != move.to.file)
            if piece.kind == .pawn {
                if capture { notation += String(Square.files[move.from.file]) }
            } else {
                notation += piece.kind.rawValue.uppercased()
                let rivals = (legal ?? legalMoves()).filter {
                    $0.from != move.from && $0.to == move.to && self[$0.from]?.kind == piece.kind
                }
                if !rivals.isEmpty {
                    if rivals.allSatisfy({ $0.from.file != move.from.file }) {
                        notation += String(Square.files[move.from.file])
                    } else if rivals.allSatisfy({ $0.from.rank != move.from.rank }) {
                        notation += String(move.from.rank + 1)
                    } else {
                        notation += move.from.name
                    }
                }
            }
            notation += (capture ? "x" : "") + move.to.name
            if let promotion = move.promotion { notation += "=" + promotion.rawValue.uppercased() }
        }
        let next = applying(move)
        if next.inCheck(next.turn) { notation += next.legalMoves().isEmpty ? "#" : "+" }
        return notation
    }

    func move(matching notation: String) -> Move? {
        let legal = legalMoves()
        func normalized(_ san: String) -> String {
            san.replacingOccurrences(of: "0", with: "O")
                .trimmingCharacters(in: CharacterSet(charactersIn: "+#!?"))
                .replacingOccurrences(of: "=", with: "")
        }
        let token = normalized(notation)
        return legal.first { $0.uci == token || normalized(san($0, legal: legal)) == token }
    }

    func matchingUCI(_ uci: String) -> Move? { legalMoves().first { $0.uci == uci } }

    func material(for side: Side) -> Int {
        board.compactMap { $0 }.reduce(0) { $0 + ($1.side == side ? $1.kind.value : -$1.kind.value) }
    }
}
