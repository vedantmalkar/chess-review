import AVFoundation
import Foundation
import Testing
@testable import ChessReview

struct ChessReviewTests {
    @Test func testSamplePGNAndOpening() throws {
        let game = Game.sample
        #expect(game.moves.count == 48)
        #expect(game.notation.last == "Qe1#")
        #expect(game.elo(.black) == "547")
        #expect(game.result == "0-1")
        #expect(OpeningBook.shared.lookup(game).opening?.name == "Italian Game")
        #expect(OpeningBook.shared.lookup(game).plies == 5)
        let final = try #require(game.positions.last)
        #expect(Analysis.terminal(for: final)?.terminal == "Checkmate · Black wins")
    }

    @Test func testMoveGenerationAgainstKnownPositionCounts() throws {
        func perft(_ position: Position, depth: Int) -> Int {
            if depth == 0 { return 1 }
            return position.legalMoves().reduce(0) { $0 + perft(position.applying($1), depth: depth - 1) }
        }
        #expect(perft(.start, depth: 3) == 8902)
        let kiwipete = try Position(fen: "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1")
        #expect(perft(kiwipete, depth: 2) == 2039)
    }

    @Test func testPGNCommentsVariationsAndEnPassant() throws {
        let game = try Game(pgn: """
        [White "Alice (A)"]
        [Black "Bob"]

        1.e4 { first move } (1.d4 (1.c4) d5) a6 $1
        2.e5 d5 ; alternate was f6
        3.exd6 e.p. *
        """)
        #expect(game.player(.white) == "Alice (A)")
        #expect(game.notation == ["e4", "a6", "e5", "d5", "exd6"])
        #expect(game.positions.last?[Square("d5")!] == nil)
        #expect(game.positions.last?[Square("d6")!] == Piece(side: .white, kind: .pawn))
    }

    @Test func testPromotionAndBlackToMoveFEN() throws {
        let game = try Game(pgn: """
        [SetUp "1"]
        [FEN "4k3/8/8/8/8/8/p7/4K3 b - - 0 42"]

        42...a1=N *
        """)
        #expect(game.positions[0].fullmove == 42)
        #expect(game.notation == ["a1=N"])
        #expect(game.positions[0].legalMoves().filter { $0.promotion != nil }.count == 4)
        #expect(game.positions[1][Square("a1")!]?.kind == .knight)
    }

    @Test func testInvalidPGNDoesNotSilentlyImportPartialGame() {
        #expect(throws: ChessError.self) { try Game(pgn: "1. e4 e5 2. Ne7 *") }
        #expect(throws: ChessError.self) { try Game(pgn: "1. e4 { incomplete") }
        #expect(throws: ChessError.self) { try Game(pgn: "1. e4 1-0\n1. d4 0-1") }
    }

    @Test func testStockfishPathAcceptsExecutableAndRejectsDirectory() throws {
        let executable = try #require(EngineLocation.find())
        let shortened = (executable.path as NSString).abbreviatingWithTildeInPath
        #expect(EngineLocation.executable(at: "  " + shortened + "\n") == executable)
        #expect(EngineLocation.executable(at: executable.deletingLastPathComponent().path) == nil)
        #expect(EngineLocation.executable(at: "stockfish") == nil)
        #expect(EngineLocation.executable(at: "") == nil)
    }

    @Test func testStockfishMultiPVAndForcedMate() throws {
        let executable = try #require(EngineLocation.find(), "Build Stockfish to run the UCI integration test.")
        let engine = try Stockfish(executable: executable)
        let start = try engine.analyze(fen: Position.startFEN, history: [], position: .start, nodes: 45_000, variations: 3)
        #expect(start.lines.count == 3)
        #expect(Position.start.matchingUCI(try #require(start.lines.first?.moves.first)) != nil)
        let game = Game.sample
        let position = game.positions[47]
        let history = Array(game.moves.prefix(47))
        let mate = try engine.analyze(fen: game.startFEN, history: history, position: position, nodes: 25_000)
        #expect(mate.whiteScore == .mate(-1))
        #expect(mate.lines.first?.moves.first == "e5e1")
        let alternative = try #require(position.legalMoves().first { $0.uci != "e5e1" })
        let forced = try engine.analyze(fen: game.startFEN, history: history, position: position,
                                        nodes: 15_000, only: alternative)
        #expect(forced.lines.first?.moves.first == alternative.uci)
    }

    @Test func testMoveGradingUsesEngineScoreAndSacrificeLine() throws {
        let position = try Position(fen: "n1k4r/1p4p1/p6p/4p1p1/8/2P1B3/PPP2PPP/4R1K1 b - - 0 20")
        let move = try #require(position.matchingUCI("h8e8"))
        let best = EngineLine(rank: 1, depth: 14, score: .centipawns(80), moves: ["h8e8"])
        let inferior = EngineLine(rank: 1, depth: 14, score: .centipawns(-160), moves: ["h8e8"])
        #expect(MoveReview.classify(position: position, move: move, best: best, played: best, book: false) == .best)
        #expect(MoveReview.classify(position: position, move: move, best: best, played: best, book: true) == .book)
        #expect(MoveReview.classify(position: position, move: move, best: best, played: inferior, book: false) == .blunder)

        let tactic = try Position(fen: "rnbqkbnr/pppp1ppp/8/4p3/2B5/4P3/PPPP1PPP/RNBQK1NR w KQkq - 0 3")
        let sacrifice = try #require(tactic.matchingUCI("c4f7"))
        let line = EngineLine(rank: 1, depth: 16, score: .centipawns(60),
                              moves: ["c4f7", "e8f7", "g1f3", "b8c6"])
        #expect(MoveReview.classify(position: tactic, move: sacrifice, best: line, played: line, book: false) == .brilliant)
    }

    @Test @MainActor func testSampleReviewAndInteractiveVariation() async throws {
        let model = ReviewModel()
        model.speed = .quick
        model.start()
        for _ in 0..<150 {
            if !model.reviewing { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.error == nil)
        #expect(model.reviews.count == 48)
        #expect(model.reviews[5]?.grade == .book)
        #expect(model.reviews.values.contains { $0.grade == .blunder })
        #expect(model.reviews[48]?.grade == .best)

        model.jump(to: 5)
        let branch = try #require(model.position.matchingUCI("f8c5"))
        model.tap(branch.from)
        #expect(model.selectedTargets.contains(branch.to))
        model.tap(branch.to)
        #expect(model.mainPly == nil)
        #expect(model.commonPly == 5)
        #expect(model.trail.last?.label == "3... Bc5")
        model.jump(to: model.commonPly)
        #expect(model.forwardChoices == [branch])
        model.forward()
        #expect(model.mainPly == 6)
        #expect(model.lastMove?.uci == "f7f6")
    }

    @Test func testPieceIdentityAcrossMovesAndCaptures() throws {
        let game = try Game(pgn: "1. e4 a6 2. e5 d5 3. exd6 e.p. *")
        let first = try #require(game.positions[0].displayedPieces.first { $0.square.name == "e2" })
        let last = try #require(game.positions[5].displayedPieces.first { $0.square.name == "d6" })
        #expect(first.id == last.id)
        #expect(game.positions[4].captured(by: game.moves[4]) == Piece(side: .black, kind: .pawn))
        #expect(game.positions[5].displayedPieces.count == 31)

        let castle = try Game(pgn: """
        [FEN "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1"]
        1.O-O *
        """)
        let startingRook = try #require(castle.positions[0].displayedPieces.first { $0.square.name == "h1" })
        let castledRook = try #require(castle.positions[1].displayedPieces.first { $0.square.name == "f1" })
        #expect(startingRook.id == castledRook.id)
    }

    @Test func testOpeningLibraryAndSoundAssets() throws {
        let variations = OpeningBook.shared.lines
        #expect(variations.count > 3000)
        #expect(Set(variations.map(\.id)).count == variations.count)
        for name in ["Italian Game", "Sicilian Defense", "Queen's Gambit"] {
            let line = try #require(variations.first { $0.opening.name == name })
            let game = try line.game()
            #expect(game.notation == line.notation)
            #expect(OpeningBook.shared.lookup(game).opening?.name == name)
        }
        let moveURL = try #require(AppResources.url("Move", extension: "wav"))
        let captureURL = try #require(AppResources.url("Capture", extension: "wav"))
        let move = try AVAudioFile(forReading: moveURL)
        let capture = try AVAudioFile(forReading: captureURL)
        #expect(move.length > 0)
        #expect(capture.length > move.length)
    }

    @Test @MainActor func testCapturedPiecesFollowTheSelectedPath() throws {
        let model = ReviewModel()
        try model.load(pgn: "1. e4 a6 2. e5 d5 3. exd6 e.p. *")
        model.jump(to: 5)
        #expect(model.captures(by: .white) == [Piece(side: .black, kind: .pawn)])
        #expect(model.captures(by: .black).isEmpty)
        model.back()
        #expect(model.captures(by: .white).isEmpty)
        let otherMove = try #require(model.position.matchingUCI("e5e6"))
        model.make(otherMove)
        #expect(model.captures(by: .white).isEmpty)
    }

}
