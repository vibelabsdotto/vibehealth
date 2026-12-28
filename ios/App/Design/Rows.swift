import SwiftUI

struct Hairline: View {
    @Environment(\.palette) private var palette
    var body: some View { Rectangle().fill(palette.hairline).frame(height: 0.5) }
}

/// One line of the day: name, number, small picture.
struct MetricRow<Glyph: View>: View {
    var title: LocalizedStringKey
    var value: String?
    var unit: String?
    var note: LocalizedStringKey?
    @ViewBuilder var glyph: Glyph
    var action: () -> Void
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Hairline()
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.rowTitle).foregroundStyle(palette.secondary)
                        if let value {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(value).font(.rowValue).foregroundStyle(palette.text)
                                if let unit { Text(unit).font(.unit).foregroundStyle(palette.secondary) }
                            }
                        } else if let note {
                            Text(note).font(.body).foregroundStyle(palette.text).padding(.vertical, 5)
                        }
                    }
                    Spacer(minLength: 8)
                    if !typeSize.isAccessibilitySize { glyph.frame(width: 104, height: 36).accessibilityHidden(true) }
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.secondary.opacity(0.6))
                }
                .padding(.vertical, 12)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.quiet)
        .accessibilityElement(children: .combine)
    }
}

/// The night as terraces: awake on top, deep sleep at the bottom.
struct NightGlyph: View {
    var night: Night
    @Environment(\.palette) private var palette
    var body: some View {
        if night.spans.isEmpty {
            // Only sums are known, so there is no course to draw: deep, light, REM and awake side by side.
            Canvas { context, size in
                let stages: [Stage] = [.deep, .light, .rem, .awake]
                let total = stages.reduce(0) { $0 + night.minutes(in: $1) }
                guard total > 0 else { return }
                var x: CGFloat = 0
                for stage in stages {
                    let width = (size.width - 6) * night.minutes(in: stage) / total, height = 34 * Profile.level(stage)
                    context.fill(Path(CGRect(x: x, y: size.height - 1 - height, width: width, height: height)), with: .color(palette.accent.opacity(0.85)))
                    x += width + 2
                }
            }
        } else {
            Profile.night(night).shape(band: 34, base: 1).fill(palette.accent.opacity(0.85))
        }
    }
}

/// How strain added up over the day.
struct StrainGlyph: View {
    var day: Day
    @Environment(\.palette) private var palette
    var body: some View {
        Profile.strain(day).shape(band: 33, base: 1.5).fill(palette.accent.opacity(0.85))
    }
}

/// The last two minutes, beat by beat.
struct PulseGlyph: View {
    var beats: [(date: Date, rate: Int)]
    @Environment(\.palette) private var palette
    var body: some View {
        Canvas { context, size in
            let recent = beats.suffix(60)
            guard let low = recent.map(\.rate).min(), let high = recent.map(\.rate).max(), recent.count > 1 else { return }
            let span = Double(max(high - low, 8))
            let points = recent.enumerated().map { index, beat in
                CGPoint(x: size.width - 5 - CGFloat(recent.count - 1 - index) * (size.width - 8) / 59,
                        y: size.height - 5 - CGFloat(Double(beat.rate - low) / span) * (size.height - 10))
            }
            context.stroke(.monotone(points), with: .color(palette.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let last = points.last {
                context.fill(Path(ellipseIn: CGRect(x: last.x - 3.5, y: last.y - 3.5, width: 7, height: 7)), with: .color(palette.accent))
            }
        }
    }
}

/// Seven days as dots, today filled in the accent colour.
struct TrendGlyph: View {
    var values: [Double?]
    @Environment(\.palette) private var palette
    var body: some View {
        Canvas { context, size in
            let known = values.compactMap { $0 }
            guard let low = known.min(), let high = known.max() else { return }
            let span = max(high - low, 1)
            var points: [CGPoint] = []
            for (index, value) in values.enumerated() {
                guard let value else { continue }
                points.append(CGPoint(x: 5 + CGFloat(index) * (size.width - 10) / CGFloat(max(values.count - 1, 1)),
                                      y: size.height - 6 - CGFloat((value - low) / span) * (size.height - 12)))
            }
            context.stroke(.monotone(points), with: .color(palette.secondary.opacity(0.45)), lineWidth: 1.5)
            for (index, point) in points.enumerated() {
                let isLast = index == points.count - 1, radius: CGFloat = isLast ? 4 : 2.5
                context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)),
                             with: .color(isLast ? palette.accent : palette.secondary))
            }
        }
    }
}

struct ProminentButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(palette.ground)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(palette.text.opacity(isEnabled ? 1 : 0.35), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == ProminentButtonStyle {
    static var prominent: ProminentButtonStyle { ProminentButtonStyle() }
}
