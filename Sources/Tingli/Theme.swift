import SwiftUI

enum Theme {
    static let background = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let panel = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let panelRaised = Color(red: 0.15, green: 0.15, blue: 0.16)
    static let accent = Color(red: 0.98, green: 0.36, blue: 0.29)
    static let textPrimary = Color.white
    static let textSecondary = Color.white.opacity(0.6)
    static let textFaint = Color.white.opacity(0.35)
    /// Underline for words you haven't marked as known.
    static let unknown = Color(red: 0.55, green: 0.75, blue: 1.0).opacity(0.7)

    static func hsk(_ level: Int) -> Color {
        switch level {
        case 1: return Color(red: 0.40, green: 0.85, blue: 0.55)
        case 2: return Color(red: 0.45, green: 0.80, blue: 0.85)
        case 3: return Color(red: 0.45, green: 0.62, blue: 0.98)
        case 4: return Color(red: 0.70, green: 0.55, blue: 0.98)
        case 5: return Color(red: 0.95, green: 0.55, blue: 0.80)
        case 6: return Color(red: 0.98, green: 0.65, blue: 0.35)
        default: return Color(red: 0.95, green: 0.40, blue: 0.35)
        }
    }

    /// The usual learner convention: tone 1 red, 2 orange, 3 green, 4 blue, neutral grey.
    static func tone(_ tone: Int) -> Color {
        switch tone {
        case 1: return Color(red: 0.95, green: 0.35, blue: 0.35)
        case 2: return Color(red: 0.98, green: 0.65, blue: 0.25)
        case 3: return Color(red: 0.40, green: 0.80, blue: 0.45)
        case 4: return Color(red: 0.35, green: 0.60, blue: 0.98)
        case 5: return Color.white.opacity(0.55)
        default: return Color.white.opacity(0.55)
        }
    }
}

extension Double {
    var timestamp: String {
        let total = Int(self)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Stands in for SwiftUI's `@State`. Its macro plugin ships only with Xcode, and
/// this project builds with the Command Line Tools alone.
final class LocalState<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}
