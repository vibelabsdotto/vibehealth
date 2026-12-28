import SwiftUI

/// Recovery as visibility. The clearer the air, the more your body has in reserve.
nonisolated enum Weather: Sendable, Equatable {
    case clear, haze, overcast, fog

    init(score: Int?) {
        self = switch score {
        case nil: .fog
        case let score? where score >= 67: .clear
        case let score? where score >= 34: .haze
        default: .overcast
        }
    }

    var name: LocalizedStringResource {
        switch self {
        case .clear: "Klar"
        case .haze: "Dunst"
        case .overcast: "Verhangen"
        case .fog: "Nebel"
        }
    }
}

nonisolated struct Palette: Sendable, Equatable {
    var top, middle, horizon: Color
    /// Far, middle, near.
    var ridges: [Color]
    var ground, text, secondary, accent: Color

    static subscript(_ weather: Weather) -> Palette {
        switch weather {
        case .clear: clear
        case .haze: haze
        case .overcast: overcast
        case .fog: fog
        }
    }

    private static let clear = Palette(
        light: [0x6FA9C6, 0x9CC6D6, 0xBFD9D6, 0xA9C6C8, 0x86A9AE, 0x5F878F, 0xF4F6F2, 0x12303A, 0x48626A, 0x0B6577],
        dark: [0x071B26, 0x0F3444, 0x2A6672, 0x22525D, 0x1A414C, 0x13313B, 0x081419, 0xE8F3F2, 0x9DB4B6, 0x7CC8C0])
    private static let haze = Palette(
        light: [0xC9A163, 0xD9B980, 0xE6CC9C, 0xD3B585, 0xB8956A, 0x93714C, 0xF6F4EE, 0x33240F, 0x6A583F, 0x8A5200],
        dark: [0x1C1408, 0x3D2C13, 0x77572A, 0x614822, 0x4B371A, 0x372813, 0x15100A, 0xF5ECDD, 0xBBAA90, 0xE0B062])
    private static let overcast = Palette(
        light: [0x857C9F, 0xA59BB6, 0xC4B8C8, 0xAEA2B8, 0x8F839F, 0x6B6082, 0xF4F2F5, 0x2A2238, 0x5F566E, 0x6B4FA0],
        dark: [0x130F1F, 0x2A223E, 0x55476B, 0x463A5B, 0x372D4C, 0x29213C, 0x100D18, 0xEDE8F3, 0xA99FB8, 0xB79BE0])
    private static let fog = Palette(
        light: [0xBFC4C8, 0xCCD0D3, 0xD6D9DB, 0xC9CDD0, 0xBBC0C4, 0xAAB0B5, 0xF3F4F4, 0x2B3033, 0x5A6267, 0x4D5A63],
        dark: [0x14171A, 0x20252A, 0x3A4147, 0x32383E, 0x2A2F34, 0x22272B, 0x111416, 0xE6E9EA, 0x9BA3A8, 0xAEB8BE])

    private init(light: [UInt32], dark: [UInt32]) {
        let colors = zip(light, dark).map { Color(light: $0, dark: $1) }
        top = colors[0]; middle = colors[1]; horizon = colors[2]
        ridges = Array(colors[3...5])
        ground = colors[6]; text = colors[7]; secondary = colors[8]; accent = colors[9]
    }

    var hairline: Color { text.opacity(0.12) }
    /// The lowest third lies behind the ridges, so the horizon colour is reached above them.
    var sky: LinearGradient {
        LinearGradient(stops: [.init(color: top, location: 0), .init(color: middle, location: 0.42), .init(color: horizon, location: 0.74)],
                       startPoint: .top, endPoint: .bottom)
    }
}

extension Color {
    nonisolated init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }
}

extension UIColor {
    nonisolated convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension EnvironmentValues {
    /// The whole app wears the colours of the day on screen.
    @Entry var palette = Palette[.fog]
}

/// Type sizes. All of them follow Dynamic Type except the numeral in the sky.
extension Font {
    static let sentence = Font.title2
    static let rowTitle = Font.subheadline.weight(.medium)
    static let rowValue = Font.title.weight(.semibold).width(.condensed).monospacedDigit()
    static let unit = Font.subheadline
    static let readout = Font.headline.width(.condensed).monospacedDigit()
    static let label = Font.caption.weight(.medium)
    static let figure = Font.system(.largeTitle, weight: .heavy).width(.condensed).monospacedDigit()
}

enum Layout {
    static let margin: CGFloat = 22
}
