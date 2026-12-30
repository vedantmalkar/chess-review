import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum WorkspacePage: String, CaseIterable {
    case home = "Home", review = "Review", openings = "Openings"

    var icon: String {
        switch self {
        case .home: "house"
        case .review: "checkerboard.rectangle"
        case .openings: "books.vertical"
        }
    }
}

@main
struct ChessReviewApp: App {
    @StateObject private var model = ReviewModel()
    @State private var importing = false
    @State private var editingEngine = false
    @State private var page = WorkspacePage.home

    var body: some Scene {
        WindowGroup("Chess Review") {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Group {
                        if let url = AppResources.url("Blunder", extension: "icns"),
                           let icon = NSImage(contentsOf: url) {
                            Image(nsImage: icon).resizable().interpolation(.high)
                                .frame(width: 34, height: 34)
                        } else {
                            GradeBadge(grade: .blunder, size: 29)
                        }
                    }
                    .accessibilityHidden(true)
                    Text("Chess Review").font(.system(size: 19, weight: .semibold, design: .serif))
                    Spacer()
                    EnginePathControl(url: model.engineURL, action: editEngine)
                    HStack(spacing: 5) {
                        ForEach(WorkspacePage.allCases, id: \.self) { destination in
                            Button(destination.rawValue, systemImage: destination.icon) { navigate(destination) }
                                .buttonStyle(ReviewButton(prominent: page == destination))
                        }
                    }
                }
                .padding(.horizontal, 22).padding(.vertical, 10)
                Divider().overlay(edgeInk)
                switch page {
                case .home:
                    HomePanel(paste: pastePGN, open: openPGN, review: { navigate(.review) },
                              openings: { navigate(.openings) })
                case .review:
                    ReviewView(model: model, importing: $importing, editEngine: editEngine)
                case .openings:
                    OpeningsView { game in
                        model.load(game: game)
                        navigate(.review)
                    }
                }
            }
            .frame(minWidth: 850, minHeight: 700)
            .background(backdrop)
            .foregroundStyle(ink)
            .preferredColorScheme(.dark)
            .sheet(isPresented: $editingEngine) {
                EnginePathEditor(model: model, isPresented: $editingEngine)
            }
        }
        .defaultSize(width: 1150, height: 850)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open PGN…", action: openPGN).keyboardShortcut("o")
                Button("Paste PGN…", action: pastePGN).keyboardShortcut("i")
            }
        }
    }

    private func editEngine() {
        model.pause()
        editingEngine = true
    }

    private func navigate(_ destination: WorkspacePage) {
        if destination != .review { model.pause() }
        page = destination
    }

    private func openPGN() {
        navigate(.review)
        model.openPGN()
    }

    private func pastePGN() {
        navigate(.review)
        importing = true
    }
}

private struct EnginePathControl: View {
    let url: URL?
    let action: () -> Void

    var body: some View {
        let currentPath = url?.path
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "cpu")
                Text("Stockfish")
                Text(currentPath.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Set path…")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 240, alignment: .leading)
            }
        }
        .buttonStyle(ReviewButton())
        .accessibilityLabel("Stockfish path")
        .accessibilityValue(currentPath ?? "Not set")
        .help(currentPath ?? "Set the path to your Stockfish executable")
    }
}

private struct EnginePathEditor: View {
    @ObservedObject var model: ReviewModel
    @Binding var isPresented: Bool
    @State private var path = ""
    @State private var validation: String?
    @State private var browsing = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Stockfish path")
                .font(.system(size: 25, weight: .semibold, design: .serif))
            Text("Paste the path to the Stockfish executable or browse to select it.")
                .foregroundStyle(secondaryInk)
            HStack(spacing: 8) {
                TextField("~/Open_Source/Stockfish/src/stockfish", text: $path)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(8)
                    .background(tile, in: RoundedRectangle(cornerRadius: 6))
                    .focused($fieldFocused)
                    .accessibilityLabel("Path to the Stockfish executable")
                    .onChange(of: path) { _, _ in validation = nil }
                    .onSubmit(save)
                Button("Browse…") { browsing = true }
                .buttonStyle(ReviewButton())
            }
            if let validation {
                Text(validation).font(.system(size: 12)).foregroundStyle(Grade.blunder.color)
            }
            HStack {
                Spacer()
                Button("Cancel") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(ReviewButton())
                Button("Use Stockfish", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(ReviewButton(prominent: true))
            }
        }
        .padding(21)
        .frame(width: 565)
        .background(surface)
        .foregroundStyle(ink)
        .onAppear {
            path = model.engineURL?.path ?? ""
            fieldFocused = true
        }
        .fileImporter(isPresented: $browsing, allowedContentTypes: [.item]) { result in
            switch result {
            case .success(let url): path = url.path
            case .failure(let error): validation = error.localizedDescription
            }
        }
    }

    private func save() {
        do {
            try model.setEnginePath(path)
            isPresented = false
        } catch {
            validation = error.localizedDescription
        }
    }
}

struct ReviewView: View {
    @ObservedObject var model: ReviewModel
    @Binding var importing: Bool
    let editEngine: () -> Void
    @State private var pgn = ""
    @State private var importError: String?
    @AppStorage("moveSounds") private var moveSounds = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider().overlay(edgeInk)
            GeometryReader { geometry in
                let sidebarWidth = min(390, max(322, geometry.size.width * 0.345))
                let boardColumnWidth = geometry.size.width - sidebarWidth - 66
                let footerHeight: CGFloat = 36
                let bottomMargin: CGFloat = 28
                let topMargin: CGFloat = 15
                let footerSpacing: CGFloat = 10
                let contentHeight = geometry.size.height - topMargin - footerSpacing - footerHeight - bottomMargin
                let boardSize = max(1, min(boardColumnWidth - 43, contentHeight - 162))
                VStack(alignment: .leading, spacing: footerSpacing) {
                    HStack(alignment: .top, spacing: 22) {
                        boardPane(size: boardSize)
                            .frame(width: boardColumnWidth)
                        sidebarPane
                            .frame(width: sidebarWidth)
                    }
                    .frame(height: contentHeight, alignment: .top)
                    .clipped()

                    boardControls
                        .frame(width: boardSize + 43)
                        .frame(width: boardColumnWidth, height: footerHeight)
                }
                .padding(.horizontal, 22)
                .padding(.top, topMargin)
                .padding(.bottom, bottomMargin)
            }
        }
        .background(backdrop)
        .foregroundStyle(ink)
        .task { model.start() }
        .onChange(of: importing, initial: true) { _, isOpening in
            guard isOpening else { return }
            pgn = NSPasteboard.general.string(forType: .string) ?? ""
            importError = nil
            model.pause()
        }
        .sheet(isPresented: $importing) { importSheet }
        .confirmationDialog("Promote pawn", isPresented: Binding(
            get: { !model.promotion.isEmpty },
            set: { if !$0 { model.promotion = [] } }
        )) {
            ForEach(model.promotion, id: \.self) { move in
                Button(move.promotion?.name ?? "Promote") { model.make(move) }
            }
        }
        .alert("Chess Review", isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button("OK") { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Text("\(model.game.player(.white)) vs \(model.game.player(.black))")
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
            Spacer()
            Button("Open PGN", systemImage: "folder", action: model.openPGN)
                .buttonStyle(ReviewButton())
            Button("Paste PGN", systemImage: "doc.on.clipboard") {
                importing = true
            }
            .buttonStyle(ReviewButton(prominent: true))
            Menu {
                Button("Choose Stockfish…", action: editEngine)
                Toggle("Move sounds", isOn: $moveSounds)
                Button("Run review again", action: model.restartAnalysis)
                    .disabled(model.engineURL == nil)
                Divider()
                Picker("Search depth", selection: $model.speed) {
                    ForEach(ReviewSpeed.allCases) { speed in Text(speed.rawValue).tag(speed) }
                }
            } label: {
                Image(systemName: "gearshape").font(.system(size: 15, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Engine settings")
            .onChange(of: model.speed) { _, _ in model.restartAnalysis() }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 13)
    }

    private func boardPane(size: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.mainPly == nil ? "Variation" : "Game position")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if model.liveBusy {
                    ProgressView().controlSize(.mini).help("Analyzing position")
                }
                Text(model.evaluation?.terminal ?? "\(model.position.turn.name) to move")
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryInk)
            }
            coachingBanner
            player(model.facing.opposite, atTop: true)
            HStack(spacing: 10) {
                EvaluationBar(score: model.evaluation?.whiteScore, facing: model.facing, height: size,
                              terminal: model.evaluation?.terminal != nil)
                BoardView(position: model.position, facing: model.facing, lastMove: model.lastMove,
                          selected: model.selected, targets: model.selectedTargets,
                          arrow: model.showArrow && model.selected == nil ? model.bestMove : nil,
                          grade: model.boardGrade, size: size, tap: model.tap)
                    .transaction { if reduceMotion { $0.animation = nil } }
            }
            player(model.facing, atTop: false)
        }
        .frame(width: size + 43)
    }

    private var boardControls: some View {
        HStack(spacing: 5) {
            icon("backward.end.fill", "First position") { model.jump(to: 0) }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
            icon("chevron.left", "Previous move", disabled: model.path.isEmpty, action: model.back)
                .keyboardShortcut(.leftArrow, modifiers: [])
            icon(model.playing ? "pause.fill" : "play.fill", model.playing ? "Pause" : "Play game",
                 disabled: model.mainPly == nil || model.game.moves.isEmpty, action: model.togglePlayback)
                .keyboardShortcut(.space, modifiers: [])
            icon("chevron.right", "Next move", disabled: !model.canGoForward, action: model.forward)
                .keyboardShortcut(.rightArrow, modifiers: [])
            icon("forward.end.fill", "Final position") { model.jump(to: model.game.moves.count) }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
            Spacer()
            icon("arrow.up.arrow.down", "Flip board") { model.facing = model.facing.opposite }
            icon(model.showArrow ? "arrow.up.right.circle.fill" : "arrow.up.right.circle",
                 model.showArrow ? "Hide best move arrow" : "Show best move arrow") { model.showArrow.toggle() }
            icon("square.and.arrow.down", "Export board as PNG", action: exportPNG)
        }
    }

    private var coachingBanner: some View {
        let grade = model.boardGrade
        let ply = model.mainPly ?? 0
        let move = ply > 0 ? model.game.notation[ply - 1] : nil
        let played = model.currentReview
        let better: String? = played.flatMap { review in
            guard grade != .book, grade != .forced, review.best.moves.first != model.lastMove?.uci,
                  review.best.score.value > review.played.score.value, ply > 0,
                  let rootMove = review.best.moves.first.flatMap(model.game.positions[ply - 1].matchingUCI)
            else { return nil }
            return model.game.positions[ply - 1].san(rootMove)
        }

        return HStack(spacing: 8) {
            if let grade {
                GradeBadge(grade: grade, size: 23)
            } else {
                Image(systemName: model.mainPly == nil ? "arrow.branch" : "sparkle.magnifyingglass")
                    .foregroundStyle(mint).frame(width: 23)
            }
            if let grade, let move {
                Text("\(move) · \(grade.rawValue). " + (better.map { "Stockfish preferred \($0)." } ?? grade.detail))
                    .font(.system(size: 11, weight: .medium))
            } else {
                Text(model.mainPly == nil ? "Explore this line with the engine suggestions." :
                        (ply == 0 ? "Select a move to see its review." : "Reviewing this move…"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(secondaryInk)
            }
            Spacer(minLength: 0)
            if let better, let played, ply > 0 {
                Button("Try \(better)") {
                    let root = model.game.positions[ply - 1]
                    if let candidate = played.best.moves.first.flatMap(root.matchingUCI) {
                        model.jump(to: ply - 1)
                        model.make(candidate)
                    }
                }.buttonStyle(ReviewButton())
            }
        }
        .lineLimit(2)
        .frame(height: 30)
        .padding(.horizontal, 8)
        .background(surface, in: RoundedRectangle(cornerRadius: 6))
    }

    private func player(_ side: Side, atTop: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if !atTop { captures(by: side) }
            HStack(spacing: 9) {
                Circle().fill(side == .white ? ink : Color(red: 0.23, green: 0.30, blue: 0.28))
                    .overlay { Circle().strokeBorder(edgeInk, lineWidth: 1) }
                    .frame(width: 13, height: 13)
                    .padding(.horizontal, 10)
                Text(model.game.player(side)).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if let rating = model.game.elo(side) {
                    Text(rating).font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(secondaryInk)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(tile, in: RoundedRectangle(cornerRadius: 4))
                        .accessibilityLabel("Elo \(rating)")
                }
                Spacer()
                if model.position.turn == side, model.evaluation?.terminal == nil {
                    Circle().fill(mint).frame(width: 6, height: 6).help("To move")
                }
            }
            .frame(height: 23)
            if atTop { captures(by: side) }
        }
    }

    private func captures(by side: Side) -> some View {
        let captures = model.captures(by: side)
        let material = model.position.material(for: side)
        return HStack(spacing: 3) {
            if !captures.isEmpty {
                ForEach(Array(captures.enumerated()), id: \.offset) { entry in
                    Text(entry.element.kind.glyph + "\u{fe0e}")
                        .font(.custom("Apple Symbols", size: 16))
                        .foregroundStyle(entry.element.side == .white ? ink : secondaryInk)
                }
                if material > 0 {
                    Text("+\(material)").font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(secondaryInk).padding(.leading, 3)
                }
            }
        }
        .padding(.leading, 44)
        .frame(height: 15)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(captures.isEmpty ? "No captures" : "Captured " + captures.map { $0.kind.name }.joined(separator: ", "))
    }

    private var sidebarPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            openingCard
            movesCard
            analysisCard
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var openingCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Opening", systemImage: "book.closed")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(secondaryInk)
                Spacer()
                if let opening = model.opening, !opening.eco.isEmpty {
                    Text(opening.eco).font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(mint)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(mint.opacity(0.11), in: RoundedRectangle(cornerRadius: 4))
                }
            }
            Text(model.opening?.name ?? "Unidentified opening")
                .font(.system(size: 21, weight: .medium, design: .serif))
                .lineLimit(2)
        }
        .padding(13)
        .reviewCard()
    }

    private var movesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Game moves").font(.system(size: 14, weight: .semibold))
                Spacer()
                if model.reviewing {
                    ProgressView().controlSize(.mini)
                    Text("\(model.reviews.count)/\(model.game.moves.count)").font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(secondaryInk).help("Moves reviewed")
                }
                if model.game.result != "*" {
                    Text(model.game.result).font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(secondaryInk)
                }
            }
            .padding(12)
            HStack(spacing: 4) {
                Text("#").frame(width: 28)
                Text(model.game.player(.white)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(model.game.player(.black)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(secondaryInk)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(tile.opacity(0.65))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(moveRows, id: \.number) { row in
                            HStack(spacing: 4) {
                                Text("\(row.number).")
                                    .foregroundStyle(secondaryInk)
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(width: 28)
                                moveCell(ply: row.white)
                                moveCell(ply: row.black)
                            }
                            .id(row.number)
                            .padding(.horizontal, 5)
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                }
                .frame(minHeight: 68)
                .onChange(of: model.mainPly) { _, ply in
                    if let ply, ply > 0 {
                        withAnimation(.easeOut(duration: 0.18)) {
                            proxy.scrollTo(model.game.positions[ply - 1].fullmove)
                        }
                    } else if ply == 0, let first = moveRows.first {
                        proxy.scrollTo(first.number, anchor: .top)
                    }
                }
            }
            if !model.reviews.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 9) {
                        ForEach(Grade.allCases) { grade in
                            let count = model.reviews.values.filter { $0.grade == grade }.count
                            if count > 0 {
                                HStack(spacing: 3) {
                                    GradeBadge(grade: grade, size: 15)
                                    Text("\(count)").foregroundStyle(secondaryInk)
                                }
                                .font(.system(size: 10, design: .monospaced))
                                .help(grade.rawValue)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
        .reviewCard()
        .layoutPriority(1)
    }

    private struct MoveRow {
        let number: Int
        var white: Int?
        var black: Int?
    }

    private var moveRows: [MoveRow] {
        var rows: [MoveRow] = []
        for index in model.game.moves.indices {
            let position = model.game.positions[index]
            if rows.last?.number != position.fullmove { rows.append(MoveRow(number: position.fullmove)) }
            if position.turn == .white { rows[rows.count - 1].white = index + 1 }
            else { rows[rows.count - 1].black = index + 1 }
        }
        return rows
    }

    private func moveCell(ply: Int?) -> some View {
        Group {
            if let ply {
                let grade = model.reviews[ply]?.grade ?? (ply <= model.bookPlies ? .book : nil)
                let active = model.mainPly == ply
                Button {
                    model.jump(to: ply)
                } label: {
                    HStack(spacing: 4) {
                        Text(model.game.notation[ply - 1]).lineLimit(1)
                        Spacer(minLength: 0)
                        if let grade { GradeBadge(grade: grade, size: 18) }
                    }
                    .font(.system(size: 12, weight: active ? .bold : .medium, design: .monospaced))
                    .padding(.horizontal, 7).frame(height: 25)
                    .background(active ? mint.opacity(0.17) : tile.opacity(0.35), in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help(grade?.rawValue ?? "Go to move")
                .accessibilityLabel(model.game.notation[ply - 1] + (grade.map { ", " + $0.rawValue } ?? ""))
            } else {
                Color.clear.frame(height: 25)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var analysisCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            if model.mainPly == nil { variationHeader }
            if !model.forwardChoices.isEmpty { branchChoices }
            if let review = model.currentReview, let ply = model.mainPly {
                HStack(spacing: 7) {
                    GradeBadge(grade: review.grade, size: 19)
                    Text("\(model.game.notation[ply - 1]) · \(review.grade.rawValue)")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(review.grade.color)
                Text(review.grade.detail).font(.system(size: 11)).foregroundStyle(secondaryInk)
                Divider().overlay(edgeInk)
            }
            HStack {
                Label("Engine lines", systemImage: "cpu")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if let depth = model.evaluation?.lines.first?.depth {
                    Text("Depth \(depth)").font(.system(size: 10, design: .monospaced)).foregroundStyle(secondaryInk)
                }
            }
            if let terminal = model.evaluation?.terminal {
                Text(terminal).font(.system(size: 12)).foregroundStyle(secondaryInk)
            } else if let lines = model.evaluation?.lines, !lines.isEmpty {
                ForEach(lines) { line in
                    let variation = line.san(from: model.position)
                    Button {
                        if let token = line.moves.first, let move = model.position.matchingUCI(token) { model.make(move) }
                    } label: {
                        HStack(spacing: 7) {
                            let white = model.position.turn == .white ? line.score : line.score.reversed
                            Text(white.label)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(mint)
                                .frame(width: 40, alignment: .leading)
                            Text(variation)
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(6)
                        .background(tile, in: RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .help(variation + " · Play first move")
                }
            } else if model.engineURL == nil {
                Button("Choose Stockfish…", action: editEngine).buttonStyle(ReviewButton())
            } else {
                Text(model.liveBusy ? "Analyzing position…" : "Evaluation unavailable")
                    .font(.system(size: 11)).foregroundStyle(secondaryInk)
            }
        }
        .padding(12)
        .reviewCard()
    }

    private var variationHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Variation").font(.system(size: 13, weight: .semibold)).foregroundStyle(amber)
                Spacer()
                Button("Back to game") { model.jump(to: model.commonPly) }.buttonStyle(ReviewButton())
            }
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(model.trail) { step in
                        Button(step.label) { model.jumpInVariation(to: step.id) }
                            .buttonStyle(ReviewButton())
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private var branchChoices: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                Text("Variations").font(.system(size: 11)).foregroundStyle(secondaryInk)
                ForEach(model.forwardChoices, id: \.self) { move in
                    Button(model.position.san(move)) { model.make(move) }
                        .buttonStyle(ReviewButton())
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var importSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Paste PGN").font(.system(size: 25, weight: .semibold, design: .serif))
            Text("Paste the PGN for one game, including player and rating headers if available.")
                .foregroundStyle(secondaryInk)
            TextEditor(text: $pgn).font(.system(size: 13, design: .monospaced))
                .scrollContentBackground(.hidden).padding(7)
                .background(tile, in: RoundedRectangle(cornerRadius: 8))
                .frame(minHeight: 230)
                .accessibilityLabel("PGN")
            if let importError { Text(importError).foregroundStyle(Grade.blunder.color) }
            HStack {
                Button("Load sample") {
                    model.pause()
                    model.loadSample()
                    importing = false
                }
                .buttonStyle(ReviewButton())
                Spacer()
                Button("Cancel") { importing = false }.keyboardShortcut(.cancelAction).buttonStyle(ReviewButton())
                Button("Analyze game") {
                    do {
                        try model.load(pgn: pgn)
                        importing = false
                    } catch {
                        importError = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(ReviewButton(prominent: true))
                .disabled(pgn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 575)
        .background(surface)
        .foregroundStyle(ink)
    }

    private func icon(_ symbol: String, _ label: String, disabled: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(minWidth: 13)
        }
        .buttonStyle(ReviewButton())
        .disabled(disabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private func exportPNG() {
        model.pause()
        let renderer = ImageRenderer(content: HStack(spacing: 14) {
            EvaluationBar(score: model.evaluation?.whiteScore, facing: model.facing, height: 600,
                          terminal: model.evaluation?.terminal != nil)
            BoardView(position: model.position, facing: model.facing, lastMove: model.lastMove,
                      grade: model.boardGrade, size: 600)
        }.padding(14).background(backdrop))
        renderer.scale = 2
        guard let cgImage = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:]) else {
            model.error = "Could not render the board."
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Chess position.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try png.write(to: url, options: .atomic) }
        catch { model.error = error.localizedDescription }
    }
}

struct ReviewButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(prominent ? backdrop : ink)
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .background(prominent ? mint : tile, in: RoundedRectangle(cornerRadius: 6))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.4)
    }
}

extension View {
    func reviewCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(edgeInk, lineWidth: 1).allowsHitTesting(false) }
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
