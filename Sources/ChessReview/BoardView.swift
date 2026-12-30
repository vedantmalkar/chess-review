import SwiftUI

let backdrop = Color(red: 0.061, green: 0.087, blue: 0.087)
let surface = Color(red: 0.091, green: 0.126, blue: 0.122)
let tile = Color(red: 0.121, green: 0.167, blue: 0.158)
let edgeInk = Color(red: 0.19, green: 0.25, blue: 0.23)
let ink = Color(red: 0.92, green: 0.95, blue: 0.90)
let secondaryInk = Color(red: 0.63, green: 0.71, blue: 0.67)
let mint = Color(red: 0.65, green: 0.87, blue: 0.72)
let amber = Color(red: 0.99, green: 0.79, blue: 0.47)

extension Grade {
    var color: Color {
        switch self {
        case .brilliant: Color(red: 0.38, green: 0.89, blue: 0.87)
        case .great: Color(red: 0.52, green: 0.76, blue: 0.97)
        case .best, .excellent: mint
        case .good: Color(red: 0.60, green: 0.75, blue: 0.58)
        case .book: Color(red: 0.78, green: 0.72, blue: 0.57)
        case .forced: Color(red: 0.59, green: 0.74, blue: 0.70)
        case .miss: Color(red: 1, green: 0.54, blue: 0.55)
        case .missedWin: Color(red: 0.98, green: 0.73, blue: 0.38)
        case .inaccuracy: amber
        case .mistake: Color(red: 1, green: 0.63, blue: 0.41)
        case .blunder: Color(red: 1, green: 0.46, blue: 0.46)
        }
    }
}

struct BoardView: View {
    let position: Position
    let facing: Side
    let lastMove: Move?
    var selected: Square? = nil
    var targets: Set<Square> = []
    var arrow: Move? = nil
    var grade: Grade? = nil
    let size: CGFloat
    var tap: ((Square) -> Void)? = nil

    private let light = Color(red: 0.87, green: 0.88, blue: 0.77)
    private let dark = Color(red: 0.31, green: 0.48, blue: 0.41)
    private let highlighted = Color(red: 0.65, green: 0.73, blue: 0.43)
    private let checked = Color(red: 0.82, green: 0.43, blue: 0.38)

    private func displayPoint(_ square: Square) -> CGPoint {
        let x = facing == .white ? square.file : 7 - square.file
        let y = facing == .white ? 7 - square.rank : square.rank
        return CGPoint(x: (CGFloat(x) + 0.5) * size / 8, y: (CGFloat(y) + 0.5) * size / 8)
    }

    var body: some View {
        let unit = size / 8
        let checkedKing = position.inCheck(position.turn) ? position.kingSquare(position.turn) : nil
        VStack(spacing: 0) {
            ForEach(0..<8) { row in
                HStack(spacing: 0) {
                    ForEach(0..<8) { col in
                        let square = Square(file: facing == .white ? col : 7 - col,
                                            rank: facing == .white ? 7 - row : row)!
                        let isLight = (square.rank + square.file).isMultiple(of: 2) == false
                        let recent = lastMove?.from == square || lastMove?.to == square
                        let piece = position[square]
                        ZStack {
                            squareColor(checked: checkedKing == square, selected: selected == square,
                                        recent: recent, lightSquare: isLight)
                            if targets.contains(square) {
                                if piece == nil {
                                    Circle().fill(backdrop.opacity(0.35)).frame(width: unit * 0.25, height: unit * 0.25)
                                } else {
                                    RoundedRectangle(cornerRadius: unit * 0.15)
                                        .strokeBorder(backdrop.opacity(0.46), lineWidth: unit * 0.065)
                                }
                            }
                            if row == 7 {
                                coordinate(String(Square.files[square.file]), unit: unit, lightSquare: isLight)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            }
                            if col == 0 {
                                coordinate(String(square.rank + 1), unit: unit, lightSquare: isLight)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            }
                        }
                        .frame(width: unit, height: unit)
                        .contentShape(Rectangle())
                        .onTapGesture { tap?(square) }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(square.name), \(piece.map { $0.side.name + " " + $0.kind.name } ?? "empty")")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { tap?(square) }
                    }
                }
            }
        }
        .overlay {
            ZStack {
                ForEach(position.displayedPieces) { token in
                    PieceView(piece: token.piece, size: unit * 0.82)
                        .position(displayPoint(token.square))
                        .transition(.opacity)
                }
            }
            .frame(width: size, height: size)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .overlay {
            if let arrow {
                Canvas { context, _ in
                    let from = displayPoint(arrow.from)
                    let to = displayPoint(arrow.to)
                    let distance = hypot(to.x - from.x, to.y - from.y)
                    guard distance > 0 else { return }
                    let dx = (to.x - from.x) / distance
                    let dy = (to.y - from.y) / distance
                    let tip = CGPoint(x: to.x - dx * unit * 0.13, y: to.y - dy * unit * 0.13)
                    let neck = CGPoint(x: tip.x - dx * unit * 0.30, y: tip.y - dy * unit * 0.30)
                    let base = CGPoint(x: from.x + dx * unit * 0.24, y: from.y + dy * unit * 0.24)
                    var shaft = Path()
                    shaft.move(to: base)
                    shaft.addLine(to: neck)
                    let style = StrokeStyle(lineWidth: unit * 0.12, lineCap: .round)
                    let color = Color(red: 0.98, green: 0.72, blue: 0.29).opacity(0.82)
                    context.stroke(shaft, with: .color(color), style: style)
                    var head = Path()
                    head.move(to: tip)
                    head.addLine(to: CGPoint(x: neck.x - dy * unit * 0.16, y: neck.y + dx * unit * 0.16))
                    head.addLine(to: CGPoint(x: neck.x + dy * unit * 0.16, y: neck.y - dx * unit * 0.16))
                    head.closeSubpath()
                    context.fill(head, with: .color(color))
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .overlay {
            if let grade, let destination = lastMove?.to {
                let center = displayPoint(destination)
                GradeBadge(grade: grade, size: unit * 0.36)
                    .position(x: center.x + unit * 0.29, y: center.y - unit * 0.29)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.014))
    }

    private func squareColor(checked: Bool, selected: Bool, recent: Bool, lightSquare: Bool) -> Color {
        if checked { return self.checked }
        if selected { return amber }
        if recent { return lightSquare ? highlighted : Color(red: 0.56, green: 0.65, blue: 0.37) }
        return lightSquare ? light : dark
    }

    private func coordinate(_ value: String, unit: CGFloat, lightSquare: Bool) -> some View {
        Text(value).font(.system(size: unit * 0.17, weight: .bold, design: .monospaced))
            .foregroundStyle(lightSquare ? dark : light)
            .padding(unit * 0.065)
            .allowsHitTesting(false)
    }
}

struct GradeBadge: View {
    let grade: Grade
    let size: CGFloat

    private var icon: String? {
        switch grade {
        case .book: "book.fill"
        case .forced: "arrow.right"
        case .good: "checkmark"
        case .excellent: "hand.thumbsup.fill"
        case .best: "star.fill"
        case .miss: "xmark"
        case .missedWin: "minus"
        default: nil
        }
    }

    var body: some View {
        Group {
            if let icon {
                Image(systemName: icon).font(.system(size: size * 0.51, weight: .bold))
            } else {
                Text(grade.mark).font(.system(size: size * 0.57, weight: .black, design: .rounded))
                    .tracking(-size * 0.035)
            }
        }
        .foregroundStyle(backdrop)
        .frame(width: size, height: size)
        .background(grade.color, in: Circle())
        .overlay { Circle().strokeBorder(backdrop.opacity(0.25), lineWidth: 1) }
        .accessibilityLabel(grade.rawValue)
        .help(grade.rawValue)
    }
}

struct PieceView: View {
    let piece: Piece
    let size: CGFloat

    var body: some View {
        Text(piece.kind.glyph + "\u{fe0e}")
            .font(.custom("Apple Symbols", size: size))
            .foregroundStyle(piece.side == .white ? Color(red: 1, green: 0.98, blue: 0.88) :
                Color(red: 0.09, green: 0.14, blue: 0.15))
            .shadow(color: piece.side == .white ? backdrop.opacity(0.85) : .black.opacity(0.40),
                    radius: max(1, size * 0.023), x: 0, y: max(1, size * 0.035))
            .frame(width: size, height: size)
    }
}

struct EvaluationBar: View {
    let score: Score?
    let facing: Side
    let height: CGFloat
    var terminal = false

    var body: some View {
        let fraction = score.map { min(0.98, max(0.02, $0.advantage)) } ?? 0.5
        let whiteHeight = fraction * height
        let paper = Color(red: 0.95, green: 0.93, blue: 0.85)
        let coal = Color(red: 0.15, green: 0.22, blue: 0.21)
        ZStack(alignment: facing == .white ? .bottom : .top) {
            Rectangle().fill(coal)
            Rectangle().fill(paper).frame(height: whiteHeight)
            if let score, !terminal {
                let whiteAhead = score.value >= 0
                let atBottom = whiteAhead == (facing == .white)
                Text(score.label).font(.system(size: 9, weight: .bold, design: .monospaced))
                    .minimumScaleFactor(0.7).lineLimit(1)
                    .foregroundStyle(whiteAhead ? coal : paper)
                    .frame(maxHeight: .infinity, alignment: atBottom ? .bottom : .top)
                    .padding(.vertical, 7)
            }
        }
        .frame(width: 33, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(edgeInk, lineWidth: 1) }
        .accessibilityLabel("Stockfish evaluation from White’s perspective, \(score?.label ?? "pending")")
        .help("Stockfish evaluation from White’s perspective. Positive favors White.")
    }
}
