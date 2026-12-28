import SwiftUI

/// Recovery in WHOOP's three colours. The top of the green has a name of its own.
nonisolated enum Level: Sendable, Equatable, CaseIterable {
    case lockedIn, dialedIn, steady, recharge, unknown

    init(_ score: Int?) {
        guard let score else { self = .unknown; return }
        self = switch score {
        case 80...: .lockedIn
        case 67..<80: .dialedIn
        case 34..<67: .steady
        default: .recharge
        }
    }

    var name: String {
        switch self {
        case .lockedIn: "Locked in"
        case .dialedIn: "Dialed in"
        case .steady: "Steady"
        case .recharge: "Recharge"
        case .unknown: String(localized: "Noch offen")
        }
    }

    /// For text, dots and bars on black.
    var tint: Color {
        switch self {
        case .lockedIn, .dialedIn: Color(hex: 0x2CE66B)
        case .steady: Color(hex: 0xFFD21F)
        case .recharge: Color(hex: 0xFF3B4E)
        case .unknown: Color(hex: 0x8E8E93)
        }
    }

    /// Bright, full and deep: the way the light falls off into black.
    var light: [Color] {
        switch self {
        case .lockedIn: [Color(hex: 0x6BFF9C), Color(hex: 0x0FB04C), Color(hex: 0x04361F)]
        case .dialedIn: [Color(hex: 0x4FE07F), Color(hex: 0x129048), Color(hex: 0x052E1B)]
        case .steady: [Color(hex: 0xFFD84A), Color(hex: 0xC98300), Color(hex: 0x3D2200)]
        case .recharge: [Color(hex: 0xFF6A5E), Color(hex: 0xC9122F), Color(hex: 0x3D0414)]
        case .unknown: [Color(hex: 0x9A9AA0), Color(hex: 0x4A4A50), Color(hex: 0x18181B)]
        }
    }
}

extension Color {
    nonisolated init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// Everything that is not a state is black, white or one of these greys.
    nonisolated static let paper = Color.black
    nonisolated static let ink = Color(hex: 0xF5F5F5)
    nonisolated static let muted = Color(hex: 0xA3A3A3)
    nonisolated static let faint = Color(hex: 0x87878C)
    nonisolated static let card = Color.white.opacity(0.085)
    nonisolated static let track = Color.white.opacity(0.14)
    nonisolated static let hairline = Color.white.opacity(0.10)
}

extension Font {
    /// One family. Numbers are heavy and tight, everything else stays quiet.
    static func number(_ size: CGFloat) -> Font { .system(size: size, weight: .heavy) }
    static let cardNumber = Font.system(.title, weight: .bold).monospacedDigit()
    static let rowNumber = Font.system(.body, weight: .semibold).monospacedDigit()
    static let cardTitle = Font.subheadline.weight(.medium)
    static let section = Font.title3.weight(.semibold)
    static let label = Font.caption.weight(.medium)
}

enum Layout {
    static let margin: CGFloat = 16
    static let gap: CGFloat = 10
    static let radius: CGFloat = 20
}

extension EnvironmentValues {
    /// The recovery of the day on screen colours the whole app.
    @Entry var level = Level.unknown
}
