import SwiftUI

enum Theme {
    static let accent   = Color("Accent")
    static let leftTint = Color("Accent")
    static let rightTint = Color(.sRGB, red: 0.45, green: 0.29, blue: 1.00, opacity: 1)

    static let card  = Color(.secondarySystemGroupedBackground)
    static let sunk  = Color(.tertiarySystemFill)
    static let bg    = Color(.systemGroupedBackground)
    static let done  = Color(.sRGB, red: 0.06, green: 0.66, blue: 0.33, opacity: 1)

    /// Non-gym activity — walks, yoga, climbing. Deliberately far from the pink
    /// accent so a glance at the calendar separates lifting days from moving days.
    static let activity = Color(.sRGB, red: 0.00, green: 0.66, blue: 0.80, opacity: 1)
    static let protein  = Color(.sRGB, red: 1.00, green: 0.54, blue: 0.00, opacity: 1)

    /// Pink into violet, for the screen title.
    static let hero = LinearGradient(colors: [accent, rightTint],
                                     startPoint: .leading, endPoint: .trailing)

    static func display(_ size: CGFloat, _ weight: Font.Weight = .heavy) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

extension View {
    func cardStyle() -> some View {
        self.padding(14)
            .background(Theme.card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Small uppercase label used above values and sections.
struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(0.9)
            .foregroundStyle(.tertiary)
    }
}

func mmss(_ s: Int) -> String {
    String(format: "%d:%02d", s / 60, s % 60)
}

func durationText(_ t: TimeInterval) -> String {
    let s = max(0, Int(t))
    let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
    if h > 0 { return "\(h)h \(m)m" }
    if m > 0 { return "\(m)m \(sec)s" }
    return "\(sec)s"
}
