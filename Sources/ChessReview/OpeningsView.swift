import SwiftUI

struct HomePanel: View {
    let paste: () -> Void
    let open: () -> Void
    let review: () -> Void
    let openings: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let boardSize = min(440, geometry.size.width * 0.42, geometry.size.height - 76)
            HStack(spacing: 36) {
                VStack(alignment: .leading, spacing: 19) {
                    Text("Study your\nnext move.")
                        .font(.system(size: 59, weight: .medium, design: .serif))
                        .lineSpacing(-4)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 9) {
                        destination("Review a game", subtitle: "Paste a PGN and see where the game turned.",
                                    icon: "checkerboard.rectangle", action: paste)
                        destination("Browse openings", subtitle: "Replay opening lines one move at a time.",
                                    icon: "book.closed", action: openings)
                    }
                    HStack(spacing: 8) {
                        Button("Open PGN file", systemImage: "folder", action: open)
                        Button("Go to review", systemImage: "arrow.right", action: review)
                    }
                    .buttonStyle(ReviewButton())
                }
                .frame(maxWidth: 445, alignment: .leading)

                let game = Game.sample
                let ply = 7
                VStack(alignment: .leading, spacing: 10) {
                    BoardView(position: game.positions[ply], facing: .white, lastMove: game.moves[ply - 1], size: boardSize)
                        .accessibilityHidden(true)
                    HStack {
                        Label("Italian Game", systemImage: "book.closed")
                        Spacer()
                        Text("C50").fontDesign(.monospaced)
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(secondaryInk)
                }
                .frame(width: boardSize)
                .padding(13)
                .background(surface, in: RoundedRectangle(cornerRadius: 13))
                .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(edgeInk) }
            }
            .padding(26)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func destination(_ title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(mint).frame(width: 37, height: 37)
                    .background(mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(secondaryInk)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(mint)
            }
            .padding(10)
            .reviewCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct OpeningsView: View {
    let openInReview: (Game) -> Void
    @State private var query = ""
    @State private var selected: OpeningLine?
    @State private var game: Game?
    @State private var ply = 0
    @State private var facing = Side.white
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let featured = [
        "Italian Game", "Sicilian Defense", "Queen's Gambit", "Ruy Lopez", "Caro-Kann Defense",
        "French Defense", "London System", "King's Indian Defense", "English Opening"
    ]

    private var matches: [OpeningLine] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        if terms.isEmpty { return OpeningBook.shared.lines }
        return OpeningBook.shared.lines.filter { line in
            let title = line.opening.name + " " + line.opening.eco
            return terms.allSatisfy { title.localizedStandardContains(String($0)) }
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let listWidth = min(330, geometry.size.width * 0.31)
            let boardSize = max(260, min(470, geometry.size.height - 175, (geometry.size.width - listWidth - 62) * 0.62))
            HStack(alignment: .top, spacing: 18) {
                library.frame(width: listWidth)
                if let selected, let game {
                    detail(selected, game: game, boardSize: boardSize)
                } else {
                    ContentUnavailableView("Opening unavailable", systemImage: "book.closed")
                }
            }
            .padding(18)
        }
        .task {
            if selected == nil, let first = OpeningBook.shared.lines.first(where: { $0.opening.name == "Italian Game" }) {
                select(first)
            }
        }
    }

    private var library: some View {
        let results = matches
        return VStack(alignment: .leading, spacing: 10) {
            Text("Opening library").font(.system(size: 23, weight: .semibold, design: .serif))
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(secondaryInk)
                TextField("Search by name or ECO", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).help("Clear search")
                }
            }
            .padding(9)
            .background(tile, in: RoundedRectangle(cornerRadius: 7))

            if results.isEmpty {
                Text("No openings match this search.")
                    .font(.system(size: 12)).foregroundStyle(secondaryInk)
                    .padding(.vertical, 12)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("Common openings").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(secondaryInk).padding(.vertical, 5)
                            ForEach(featured, id: \.self) { name in
                                if let line = results.first(where: { $0.opening.name == name }) {
                                    openingRow(line)
                                }
                            }
                        }
                        Text(query.isEmpty ? "All openings" : "\(results.count) matches")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(secondaryInk).padding(.vertical, 5)
                        ForEach(results) { line in openingRow(line) }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .reviewCard()
    }

    private func openingRow(_ line: OpeningLine) -> some View {
        Button { select(line) } label: {
            HStack(spacing: 7) {
                Text(line.opening.eco).font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(mint).frame(width: 30, alignment: .leading)
                Text(line.opening.name).font(.system(size: 11, weight: .medium)).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(7)
            .frame(minHeight: 29)
            .background(selected?.id == line.id ? mint.opacity(0.15) : tile.opacity(0.3),
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func detail(_ line: OpeningLine, game: Game, boardSize: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(line.opening.eco).font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(mint)
                    Text(line.opening.name).font(.system(size: 26, weight: .semibold, design: .serif))
                        .lineLimit(2)
                }
                Spacer(minLength: 5)
                Button("Explore in Review", systemImage: "arrow.branch") { openInReview(game) }
                    .buttonStyle(ReviewButton(prominent: true))
            }
            HStack(alignment: .top, spacing: 13) {
                VStack(spacing: 9) {
                    BoardView(position: game.positions[ply], facing: facing, lastMove: ply > 0 ? game.moves[ply - 1] : nil,
                              size: boardSize)
                    HStack(spacing: 7) {
                        Button("Start") { go(to: 0) }.disabled(ply == 0)
                        Button("Previous", systemImage: "chevron.left") { go(to: ply - 1) }
                            .labelStyle(.iconOnly).disabled(ply == 0).help("Previous move")
                            .keyboardShortcut(.leftArrow, modifiers: [])
                        Button("Next", systemImage: "chevron.right") { go(to: ply + 1) }
                            .labelStyle(.iconOnly).disabled(ply == game.moves.count).help("Next move")
                            .keyboardShortcut(.rightArrow, modifiers: [])
                        Spacer(minLength: 0)
                        Text("\(ply) / \(game.moves.count)").font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(secondaryInk)
                        Button("Flip", systemImage: "arrow.up.arrow.down") { facing = facing.opposite }
                            .labelStyle(.iconOnly).help("Flip board")
                    }
                    .buttonStyle(ReviewButton())
                    .frame(width: boardSize)
                }
                VStack(alignment: .leading, spacing: 9) {
                    Text("How to play").font(.system(size: 14, weight: .semibold))
                    Text(guide(for: line.opening.name))
                        .font(.system(size: 12)).foregroundStyle(secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider().overlay(edgeInk)
                    Text(ply == 0 ? "Select a move to begin." : description(game: game, ply: ply))
                        .font(.system(size: 11, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 3) {
                                ForEach(game.notation.indices, id: \.self) { index in
                                    let root = game.positions[index]
                                    Button { go(to: index + 1) } label: {
                                        HStack(spacing: 5) {
                                            Text("\(root.fullmove)\(root.turn == .white ? "." : "…")")
                                                .foregroundStyle(secondaryInk).frame(width: 28, alignment: .leading)
                                            Text(game.notation[index])
                                            Spacer(minLength: 0)
                                        }
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .padding(6)
                                        .background(ply == index + 1 ? mint.opacity(0.18) : tile,
                                                    in: RoundedRectangle(cornerRadius: 4))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .id(index + 1)
                                }
                            }
                        }
                        .onChange(of: ply) { _, step in
                            if step > 0 { proxy.scrollTo(step) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: boardSize + 33, alignment: .topLeading)
            }
        }
        .padding(13)
        .reviewCard()
    }

    private func select(_ line: OpeningLine) {
        ply = 0
        selected = line
        game = try? line.game()
    }

    private func go(to next: Int) {
        guard let game, (0...game.moves.count).contains(next) else { return }
        withAnimation(!reduceMotion && abs(ply - next) == 1 ? .easeInOut(duration: 0.21) : nil) { ply = next }
    }

    private func description(game: Game, ply: Int) -> String {
        let root = game.positions[ply - 1]
        let move = game.moves[ply - 1]
        guard let kind = root[move.from]?.kind else { return game.notation[ply - 1] }
        if kind == .king && abs(move.from.file - move.to.file) == 2 {
            return "\(root.turn.name) castles \(move.to.file == 6 ? "kingside" : "queenside") to safeguard the king."
        }
        if let captured = root.captured(by: move) {
            return "\(root.turn.name)’s \(kind.name.lowercased()) takes a \(captured.kind.name.lowercased()) on \(move.to.name)."
        }
        if kind == .pawn && [3, 4].contains(move.to.file) && (2...5).contains(move.to.rank) {
            return "\(root.turn.name) pushes the \(Square.files[move.from.file])-pawn to \(move.to.name) to contest the center."
        }
        if (kind == .knight || kind == .bishop) && move.from.rank == root.turn.home {
            return "\(root.turn.name) develops the \(kind.name.lowercased()) to \(move.to.name)."
        }
        return "\(root.turn.name) moves the \(kind.name.lowercased()) from \(move.from.name) to \(move.to.name)."
    }

    private func guide(for name: String) -> String {
        if name.hasPrefix("Italian Game") {
            return "White develops the bishop to c4 and eyes f7. Develop the kingside, castle early, and look for a prepared d4 break."
        }
        if name.hasPrefix("Sicilian Defense") {
            return "Black answers 1.e4 with …c5 and contests d4. In open lines, White often aims for rapid development while Black uses the half-open c-file."
        }
        if name.hasPrefix("Queen's Gambit") {
            return "White plays d4 and c4 to challenge Black’s central d5 pawn. Develop pieces before trying to recover a pawn Black takes on c4."
        }
        if name.hasPrefix("Ruy Lopez") {
            return "White’s bishop on b5 pressures the knight defending e5. White often castles early and prepares c3 and d4 to build the center."
        }
        if name.hasPrefix("Caro-Kann Defense") {
            return "Black prepares …d5 with …c6. Look to develop the light-squared bishop before playing …e6 when the line allows it."
        }
        if name.hasPrefix("French Defense") {
            return "Black challenges e4 with …e6 and …d5. In closed lines, look for the …c5 break against White’s pawn chain."
        }
        if name.contains("London System") {
            return "White brings the bishop to f4 before playing e3. Nf3, c3, and Bd3 are common supporting moves."
        }
        if name.hasPrefix("King's Indian Defense") {
            return "Black develops the bishop to g7 and castles while White takes central space. Black challenges the center with …e5 or …c5."
        }
        if name.hasPrefix("English Opening") {
            return "White starts with c4 to control d5 and often follows with Nc3 and g3. Watch for move orders that transpose into queen’s-pawn openings."
        }
        return "Step through this line and watch how each side develops pieces and contests the center. Explore it in Review to try a different reply."
    }
}
