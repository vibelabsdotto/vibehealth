import SwiftUI

/// The two faces of the Today screen. Chosen in the settings.
enum Look: String, CaseIterable, Identifiable {
    case horizon, level
    var id: Self { self }
    static let key = "look"

    var name: LocalizedStringKey {
        switch self {
        case .horizon: "Horizont"
        case .level: "Füllstand"
        }
    }

    var line: LocalizedStringKey {
        switch self {
        case .horizon: "Dein Puls zieht die Linie."
        case .level: "So voll, wie du erholt bist."
        }
    }
}

/// Both looks in small, side by side, in today's colour.
struct LookPicker: View {
    var level: Level
    var score: Int?
    @AppStorage(Look.key) private var look = Look.horizon

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(Look.allCases) { option in
                let isChosen = option == look
                Button { withAnimation(.snappy) { look = option } } label: {
                    VStack(spacing: 10) {
                        LookPreview(look: option, level: level, score: score ?? 82)
                            .frame(height: 188)
                            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(isChosen ? Color.ink : .hairline, lineWidth: isChosen ? 2.5 : 1) }
                        VStack(spacing: 2) {
                            HStack(spacing: 6) {
                                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle").font(.subheadline).foregroundStyle(isChosen ? Color.ink : .faint)
                                Text(option.name).font(.subheadline.weight(.semibold))
                            }
                            Text(option.line).font(.caption).foregroundStyle(Color.muted).multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.quiet)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(.vertical, 8)
        .sensoryFeedback(.selection, trigger: look)
    }
}

private struct LookPreview: View {
    var look: Look
    var level: Level
    var score: Int
    private static let day: [Double] = [0.06, 0.03, 0.07, 0.04, 0.08, 0.42, 0.3, 0.26, 0.36, 0.5, 0.3, 0.32, 0.27, 0.4, 0.9, 0.42]

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                Color.black
                switch look {
                case .horizon:
                    Aura(level: level, amount: Double(score) / 100, isMoving: false).frame(height: size.height * 0.66)
                    Canvas { context, size in
                        let ground = size.height * 0.60, band = size.height * 0.17
                        let points = Self.day.enumerated().map { CGPoint(x: size.width * 0.86 * Double($0) / Double(Self.day.count - 1), y: ground - band * $1) }
                        let line = Path.monotone(points)
                        var body = line
                        body.addLine(to: CGPoint(x: size.width, y: ground))
                        body.addLine(to: CGPoint(x: size.width, y: size.height))
                        body.addLine(to: CGPoint(x: 0, y: size.height))
                        context.fill(body, with: .color(.black))
                        context.stroke(line, with: .color(.ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                        let end = points.last!
                        context.fill(Path(ellipseIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6)), with: .color(level.tint))
                        for index in 0..<2 {
                            let width = (size.width - 28) / 2
                            context.fill(Path(roundedRect: CGRect(x: 10 + CGFloat(index) * (width + 8), y: size.height * 0.68, width: width, height: size.height * 0.2), cornerRadius: 8), with: .color(.card))
                        }
                    }
                    number(.ink).offset(x: 11, y: size.height * 0.12)
                case .level:
                    let surface = size.height * (0.08 + 0.7 * (1 - Double(score) / 100))
                    number(.ink).offset(x: 11, y: size.height * 0.24)
                    ZStack(alignment: .topLeading) {
                        level.fill()
                        number(.onFill).offset(x: 11, y: size.height * 0.24)
                    }
                    .clipShape(Wave(surface: surface, swell: 3, time: 0.6, slope: 0))
                    UnevenRoundedRectangle(topLeadingRadius: 14, topTrailingRadius: 14).fill(Color.sheet).frame(height: size.height * 0.24).offset(y: size.height * 0.76)
                }
            }
        }
        .clipShape(.rect(cornerRadius: 20))
        .accessibilityHidden(true)
    }

    private func number(_ color: Color) -> some View {
        Text("\(score)\u{200A}").font(.number(52)).tracking(-2.5).foregroundStyle(color).dynamicTypeSize(.large)
    }
}
