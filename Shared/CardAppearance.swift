import SwiftUI

enum CardAppearance {
    case monochrome
    case color
    // Let WidgetKit supply contrast in accented, clear and vibrant modes.
    case system

    var text: Color { self == .system ? .primary : .white }
    var line: Color { self == .color ? Color(red: 0.57, green: 0.95, blue: 1) : text }

    func tint(_ agent: Agent) -> Color {
        guard self == .color else { return text }
        switch agent {
        case .codex: return Color(red: 0.40, green: 0.84, blue: 1)
        case .claude: return Color(red: 1, green: 0.69, blue: 0.45)
        }
    }
}

struct CardSky: View {
    @Environment(\.colorScheme) private var scheme
    var opaque = false

    var body: some View {
        let dark = scheme == .dark
        let colors = dark
            ? [Color(red: 0.11, green: 0.31, blue: 0.55), Color(red: 0.08, green: 0.20, blue: 0.35),
               Color(red: 0.04, green: 0.11, blue: 0.22)]
            : [Color(red: 0.13, green: 0.46, blue: 0.78), Color(red: 0.07, green: 0.34, blue: 0.60),
               Color(red: 0.07, green: 0.18, blue: 0.33)]
        LinearGradient(colors: [colors[0].opacity(opaque ? 1 : 0.94), colors[1].opacity(opaque ? 1 : 0.84),
                                colors[2].opacity(opaque ? 1 : 0.95)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
