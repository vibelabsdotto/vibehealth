import Charts
import SwiftUI

/// Heart rate over the day. Gaps stay gaps.
struct RateChart: View {
    var day: Day
    var height: CGFloat = 170
    @Binding var selected: Date?
    @Environment(\.level) private var level

    private struct Piece: Identifiable { var id: Int; var points: [(date: Date, rate: Double)] }

    var body: some View {
        let range = day.curve.range ?? 40...120
        let low = Double(max(range.lowerBound - 8, 30)), high = Double(range.upperBound + 8)
        let end = max(day.curve.end, day.curve.start.addingTimeInterval(3600))
        Chart {
            if let night = day.night {
                RectangleMark(xStart: .value("Von", night.start), xEnd: .value("Bis", min(night.end, end)), yStart: .value("", low), yEnd: .value("", high))
                    .foregroundStyle(.white.opacity(0.055))
            }
            ForEach(pieces) { piece in
                ForEach(piece.points, id: \.date) { point in
                    AreaMark(x: .value("Zeit", point.date), yStart: .value("", low), yEnd: .value("Puls", point.rate), series: .value("", piece.id))
                        .foregroundStyle(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Zeit", point.date), y: .value("Puls", point.rate), series: .value("", piece.id))
                        .foregroundStyle(Color.ink).lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                }
            }
            if let selected, let rate = day.curve.rate(at: selected) {
                RuleMark(x: .value("", selected)).foregroundStyle(.white.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("", selected), y: .value("", rate)).foregroundStyle(level.tint).symbolSize(70)
            }
        }
        .chartXScale(domain: day.curve.start...end)
        .chartYScale(domain: low...high)
        .chartXSelection(value: $selected)
        .chartXAxis {
            hourMarks(from: day.curve.start, to: end)
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.hairline)
                AxisValueLabel().font(.label).foregroundStyle(Color.muted)
            }
        }
        .frame(height: height)
        .sensoryFeedback(.selection, trigger: selected.flatMap { day.curve.rate(at: $0) }) { $0 != nil && $1 != nil }
        .accessibilityLabel("Puls über den Tag")
        .accessibilityValue(day.curve.range.map { "\($0.lowerBound) – \($0.upperBound) bpm" } ?? "")
    }

    private var pieces: [Piece] {
        var result: [Piece] = []
        var isOpen = false
        for (index, rate) in day.curve.values.enumerated() {
            guard rate > 0 else { isOpen = false; continue }
            if !isOpen { result.append(Piece(id: index, points: [])); isOpen = true }
            result[result.count - 1].points.append((day.curve.start.addingTimeInterval((Double(index) + 0.5) * Curve.step), Double(rate)))
        }
        return result
    }
}

/// 06, 12, 18: the hours people read a day by.
@AxisContentBuilder func hourMarks(from: Date, to: Date, step: Int = 6) -> some AxisContent {
    let first = Calendar.current.startOfDay(for: from)
    let hours = (0..<16).compactMap { Calendar.current.date(byAdding: .hour, value: $0 * step, to: first) }.filter { $0 >= from && $0 <= to }
    AxisMarks(values: hours) { mark in
        AxisValueLabel(anchor: .top) {
            if let date = mark.as(Date.self) { Text(String(format: "%02d", Calendar.current.component(.hour, from: date))).font(.label).foregroundStyle(Color.muted) }
        }
    }
}

extension Stage {
    var name: LocalizedStringKey {
        switch self {
        case .awake: "Wach"
        case .rem: "REM"
        case .light: "Leicht"
        case .deep: "Tief"
        }
    }

    /// Brighter means deeper and more valuable.
    var shade: Color {
        switch self {
        case .awake: .white.opacity(0.22)
        case .light: .white.opacity(0.42)
        case .rem: .white.opacity(0.70)
        case .deep: .white
        }
    }
}

/// Four lanes, one for each stage, with thin risers between them.
struct NightChart: View {
    var night: Night
    @Binding var selected: Date?

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach([Stage.awake, .rem, .light, .deep], id: \.self) { stage in
                        Text(stage.name).font(.label).foregroundStyle(Color.muted).frame(maxHeight: .infinity)
                    }
                }
                .frame(width: 44, alignment: .leading)
                GeometryReader { proxy in
                    Canvas { context, size in draw(context, size) }
                        .gesture(HorizontalPan { x in
                            let fraction = min(max(x / proxy.size.width, 0), 1)
                            selected = night.start.addingTimeInterval(fraction * night.end.timeIntervalSince(night.start) - 1)
                        } onEnd: { selected = nil })
                }
            }
            .frame(height: 148)
            HStack {
                Text(night.start.formatted(date: .omitted, time: .shortened))
                Spacer()
                Text(night.end.formatted(date: .omitted, time: .shortened))
            }
            .font(.label).monospacedDigit().foregroundStyle(Color.muted).padding(.leading, 54)
        }
        .accessibilityElement()
        .accessibilityLabel("Schlafphasen")
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let lane = size.height / 4, total = night.end.timeIntervalSince(night.start), bar: CGFloat = 20
        let x = { (date: Date) in size.width * date.timeIntervalSince(night.start) / total }
        let y = { (stage: Stage) in lane * (CGFloat(stage.rawValue) + 0.5) }
        for index in 0..<4 {
            context.fill(Path(CGRect(x: 0, y: lane * (CGFloat(index) + 0.5) - 0.5, width: size.width, height: 1)), with: .color(.hairline))
        }
        for (span, next) in zip(night.spans, night.spans.dropFirst()) {
            let from = y(span.stage), to = y(next.stage)
            context.fill(Path(CGRect(x: x(span.end) - 0.5, y: min(from, to), width: 1, height: abs(to - from))), with: .color(.white.opacity(0.22)))
        }
        for span in night.spans {
            let isDimmed = selected.map { !($0 >= span.start && $0 < span.end) } ?? false
            let rect = CGRect(x: x(span.start), y: y(span.stage) - bar / 2, width: max(x(span.end) - x(span.start), 2), height: bar)
            context.fill(Path(roundedRect: rect, cornerRadius: min(5, rect.width / 2)), with: .color(span.stage.shade.opacity(isDimmed ? 0.45 : 1)))
        }
    }
}
