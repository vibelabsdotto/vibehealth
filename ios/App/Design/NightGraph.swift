import SwiftUI

extension Stage {
    var name: LocalizedStringKey {
        switch self {
        case .awake: "Wach"
        case .rem: "REM"
        case .light: "Leicht"
        case .deep: "Tief"
        }
    }

    /// From pale lilac while awake down to deep violet.
    var tint: Color {
        switch self {
        case .awake: Color(hex: 0xE3D3FF)
        case .rem: Color(hex: 0x5CB8FF)
        case .light: Color(hex: 0x8C86FF)
        case .deep: Color(hex: 0x6A3CF5)
        }
    }

    static let shown: [Stage] = [.awake, .rem, .light, .deep]
}

/// The night as one band that sinks and rises through the stages.
struct NightGraph: View {
    var night: Night
    @Binding var selected: Date?
    var height: CGFloat = 172
    var hasNames = true

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                if hasNames {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Stage.shown, id: \.self) { stage in
                            Text(stage.name).font(.label).foregroundStyle(stage.tint.mix(with: .white, by: stage == .deep ? 0.4 : 0.1)).frame(maxHeight: .infinity)
                        }
                    }
                    .frame(width: 42, alignment: .leading)
                }
                GeometryReader { proxy in
                    Canvas { context, size in draw(context, size) }
                        .contentShape(Rectangle())
                        .gesture(HorizontalPan(isEnabled: hasNames) { x in
                            let fraction = min(max(x / proxy.size.width, 0), 1)
                            selected = night.start.addingTimeInterval(fraction * night.end.timeIntervalSince(night.start) - 1)
                        } onEnd: { selected = nil })
                }
            }
            .frame(height: height)
            HStack {
                Text(night.start.formatted(date: .omitted, time: .shortened))
                Spacer()
                Text(night.end.formatted(date: .omitted, time: .shortened))
            }
            .font(.label).monospacedDigit().foregroundStyle(Color.muted).padding(.leading, hasNames ? 52 : 0)
        }
        .accessibilityElement()
        .accessibilityLabel("Schlafphasen")
    }

    /// Below this many minutes a block would only be a scratch at this size.
    private static let shortest = 4.0
    private var spans: [StageSpan] {
        var result: [StageSpan] = []
        for span in night.spans {
            if let last = result.last, last.stage == span.stage || span.minutes < Self.shortest { result[result.count - 1].end = span.end } else { result.append(span) }
        }
        return result
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let lane = size.height / 4, total = max(night.end.timeIntervalSince(night.start), 1), bar = min(lane * 0.62, 26), spans = spans
        let x = { (date: Date) in size.width * date.timeIntervalSince(night.start) / total }
        let y = { (stage: Stage) in lane * (CGFloat(stage.rawValue) + 0.5) }
        if hasNames {
            for index in 0..<4 {
                context.fill(Path(CGRect(x: 0, y: lane * (CGFloat(index) + 0.5) - 0.5, width: size.width, height: 1)), with: .color(.white.opacity(0.07)))
            }
        }
        // The way from one stage to the next fades from colour to colour.
        for (span, next) in zip(spans, spans.dropFirst()) {
            let from = y(span.stage), to = y(next.stage), at = x(span.end), opacity = selected == nil ? 0.75 : 0.3
            context.fill(Path(CGRect(x: at - 1, y: min(from, to), width: 2, height: abs(to - from))),
                         with: .linearGradient(Gradient(colors: [span.stage.tint.opacity(opacity), next.stage.tint.opacity(opacity)]),
                                               startPoint: CGPoint(x: at, y: from), endPoint: CGPoint(x: at, y: to)))
        }
        for span in spans {
            let isDimmed = selected.map { !($0 >= span.start && $0 < span.end) } ?? false
            let rect = CGRect(x: x(span.start) - 1, y: y(span.stage) - bar / 2, width: max(x(span.end) - x(span.start) + 2, 4), height: bar)
            context.fill(Path(roundedRect: rect, cornerRadius: min(8, rect.width / 2), style: .continuous),
                         with: .linearGradient(Gradient(colors: [span.stage.tint.mix(with: .white, by: 0.18), span.stage.tint]).opacity(isDimmed ? 0.3 : 1),
                                               startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
        }
        // Short wakings add up. They stand as thin strokes above the stage they interrupt.
        for span in night.spans where span.stage == .awake && span.minutes < Self.shortest {
            let isDimmed = selected.map { !($0 >= span.start && $0 < span.end) } ?? false
            let rect = CGRect(x: x(span.start), y: y(.awake) - bar / 2, width: max(x(span.end) - x(span.start), 2), height: bar)
            context.fill(Path(roundedRect: rect, cornerRadius: rect.width / 2), with: .color(Stage.awake.tint.opacity(isDimmed ? 0.3 : 0.9)))
        }
    }
}

private extension Gradient {
    func opacity(_ value: Double) -> Gradient { Gradient(stops: stops.map { .init(color: $0.color.opacity(value), location: $0.location) }) }
}

/// Shares of the stages in one bar, for every night with stages.
struct StageBar: View {
    var night: Night
    var height: CGFloat = 14
    var body: some View {
        GeometryReader { proxy in
            let total = max(Stage.allCases.reduce(0) { $0 + night.minutes(in: $1) }, 1)
            HStack(spacing: 3) {
                ForEach([Stage.deep, .rem, .light, .awake], id: \.self) { stage in
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(stage.tint.gradient)
                        .frame(width: max((proxy.size.width - 9) * night.minutes(in: stage) / total, 3))
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

extension Night {
    var times: String { "\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))" }
}

/// The night on the day's page: its course, then share and length of every stage.
struct NightSummary: View {
    var night: Night
    var body: some View {
        let total = max(Stage.allCases.reduce(0) { $0 + night.minutes(in: $1) }, 1)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Deine Nacht").font(.headline)
                Spacer()
                // The graph carries its own times.
                if night.spans.isEmpty { Text(night.times).font(.subheadline.weight(.medium)).monospacedDigit().foregroundStyle(Color.muted) }
            }
            if night.spans.isEmpty { StageBar(night: night, height: 22) } else { NightGraph(night: night, selected: .constant(nil), height: 104, hasNames: false).allowsHitTesting(false) }
            if night.hasStages {
                HStack(alignment: .top, spacing: 8) {
                    ForEach([Stage.deep, .rem, .light, .awake], id: \.self) { stage in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Circle().fill(stage.tint).frame(width: 7, height: 7)
                                Text(stage.name).font(.caption.weight(.medium)).foregroundStyle(Color.muted)
                            }
                            Text("\(Int((night.minutes(in: stage) / total * 100).rounded())) %").font(.rowNumber)
                            Text("\(Words.clock(night.minutes(in: stage))) h").font(.caption).monospacedDigit().foregroundStyle(Color.muted)
                        }
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
