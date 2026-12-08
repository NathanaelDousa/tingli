import SwiftUI

/// Animates a character's strokes in the order they're written.
struct StrokeOrderView: View {
    let character: String
    @StateObject private var shown = LocalState<Int>(0)
    @StateObject private var timer = LocalState<Timer?>(nil)

    var body: some View {
        let strokes = StrokeOutlines.paths(for: character)
        VStack(spacing: 6) {
            if strokes.isEmpty {
                Text("No stroke data for \(character)")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textFaint)
            } else {
                Canvas { context, size in
                    let side = min(size.width, size.height)
                    let scale = side / 1024
                    let origin = CGPoint(x: (size.width - side) / 2, y: (size.height - side) / 2)
                    // Practice grid.
                    var grid = Path()
                    grid.move(to: CGPoint(x: origin.x + side / 2, y: origin.y))
                    grid.addLine(to: CGPoint(x: origin.x + side / 2, y: origin.y + side))
                    grid.move(to: CGPoint(x: origin.x, y: origin.y + side / 2))
                    grid.addLine(to: CGPoint(x: origin.x + side, y: origin.y + side / 2))
                    context.stroke(grid, with: .color(.white.opacity(0.08)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                    for (index, stroke) in strokes.enumerated() {
                        // Make Me a Hanzi uses a 1024 box with y pointing up from 900.
                        let transform = CGAffineTransform(translationX: origin.x, y: origin.y + 900 * scale)
                            .scaledBy(x: scale, y: -scale)
                        let path = stroke.applying(transform)
                        let color: Color = index < shown.value
                            ? (index == shown.value - 1 ? Theme.accent : .white)
                            : .white.opacity(0.12)
                        context.fill(path, with: .color(color))
                    }
                }
                HStack(spacing: 10) {
                    Text("\(min(shown.value, strokes.count))/\(strokes.count) strokes")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textFaint)
                    Button { animate(count: strokes.count) } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.textSecondary)
                        .help("Play again")
                }
            }
        }
        .onAppear { animate(count: strokes.count) }
        .onChange(of: character) { _, _ in animate(count: StrokeOutlines.paths(for: character).count) }
        .onDisappear { timer.value?.invalidate() }
    }

    private func animate(count: Int) {
        timer.value?.invalidate()
        shown.value = 0
        guard count > 0 else { return }
        timer.value = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { t in
            MainActor.assumeIsolated {
                if shown.value >= count { t.invalidate() } else { shown.value += 1 }
            }
        }
    }
}

/// Parses the SVG outlines from the bundled stroke data.
@MainActor
enum StrokeOutlines {
    private static var cache: [String: [Path]] = [:]

    static func paths(for character: String) -> [Path] {
        if let hit = cache[character] { return hit }
        let paths = ChineseDictionary.shared.strokes(for: character).map(parse)
        cache[character] = paths
        return paths
    }

    /// Supports the absolute commands the data uses: M, L, Q, C, Z.
    static func parse(_ d: String) -> Path {
        var path = Path()
        var tokens: [String] = []
        var number = ""
        func flush() { if !number.isEmpty { tokens.append(number); number = "" } }
        for ch in d {
            if ch.isLetter {
                flush()
                tokens.append(String(ch))
            } else if ch == " " || ch == "," {
                flush()
            } else if ch == "-" && !number.isEmpty && number.last != "e" {
                flush()
                number.append(ch)
            } else {
                number.append(ch)
            }
        }
        flush()

        var i = 0
        var command = "M"
        func next() -> CGFloat? {
            guard i < tokens.count, let v = Double(tokens[i]) else { return nil }
            i += 1
            return CGFloat(v)
        }
        func point() -> CGPoint? {
            guard let x = next(), let y = next() else { return nil }
            return CGPoint(x: x, y: y)
        }
        while i < tokens.count {
            if let first = tokens[i].first, first.isLetter {
                command = tokens[i]
                i += 1
                if command.uppercased() == "Z" { path.closeSubpath(); continue }
            }
            switch command {
            case "M":
                guard let p = point() else { i += 1; continue }
                path.move(to: p)
                command = "L"
            case "L":
                guard let p = point() else { i += 1; continue }
                path.addLine(to: p)
            case "Q":
                guard let c = point(), let p = point() else { i += 1; continue }
                path.addQuadCurve(to: p, control: c)
            case "C":
                guard let c1 = point(), let c2 = point(), let p = point() else { i += 1; continue }
                path.addCurve(to: p, control1: c1, control2: c2)
            default:
                i += 1
            }
        }
        return path
    }
}
