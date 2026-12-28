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
