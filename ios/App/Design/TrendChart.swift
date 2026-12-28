import Charts
import SwiftUI

enum Period: Int, CaseIterable, Identifiable {
    case week = 7, month = 30, quarter = 91, year = 365
    var id: Self { self }
    var title: LocalizedStringKey {
        switch self {
        case .week: "Woche"
        case .month: "Monat"
        case .quarter: "3 Monate"
        case .year: "Jahr"
        }
    }
}

/// A metric over days. Long periods are drawn in weeks, 365 single bars would only be noise.
struct TrendChart: View {
    let model: AppModel
    var metric: Metric
    var end: DayKey
    var period: Period
    var height: CGFloat = 180
    var open: ((DayKey) -> Void)?
    @State private var selected: Date?
    @Environment(\.level) private var level

    struct Slot: Identifiable, Equatable {
        var key: DayKey
        var length: Int
        var value: Double?
        var score: Int?
        var id: DayKey { key }
        var middle: Date { key.date.addingTimeInterval(Double(length) * 43200) }
        var title: String {
            guard length > 1 else { return key.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
            return "\(key.date.formatted(.dateTime.day().month(.abbreviated))) – \(key.advanced(by: length - 1).date.formatted(.dateTime.day().month(.abbreviated)))"
        }
    }

    var body: some View {
        let slots = slots, known = slots.compactMap(\.value), mean = Statistics.mean(known)
        let shown = selected.flatMap { date in slots.last { $0.key.date <= date } }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(shown?.title ?? String(localized: "Ø \(span(slots))")).font(.subheadline.weight(.medium)).foregroundStyle(Color.muted)
                Spacer()
                Amount(value: (shown == nil ? mean : shown?.value).map(metric.text), unit: metric.unit, font: .system(.title3, weight: .bold).monospacedDigit())
            }
            if known.isEmpty {
                Text("In diesem Zeitraum gibt es keine Werte.").font(.subheadline).foregroundStyle(Color.muted).frame(maxWidth: .infinity, minHeight: height)
            } else {
                chart(slots, known: known, shown: shown)
            }
        }
        .sensoryFeedback(.selection, trigger: shown?.key) { $0 != nil && $1 != nil }
    }

    /// The days behind the average, or "month" would leave open which one.
    private func span(_ slots: [Slot]) -> String {
        guard let first = slots.first?.key.date, first < end.date else { return end.date.formatted(.dateTime.day().month(.abbreviated)) }
        return (first..<end.date).formatted(.interval.day().month(.abbreviated))
    }

    private func chart(_ slots: [Slot], known: [Double], shown: Slot?) -> some View {
        let bounds = bounds(known)
        return Chart {
            ForEach(slots) { slot in
                if let value = slot.value {
                    let isDimmed = shown != nil && shown != slot
                    if metric.isBar {
                        // A bar fills two thirds of its day, or of its week.
                        RectangleMark(xStart: .value("Von", slot.middle.addingTimeInterval(-Double(slot.length) * 28800)),
                                      xEnd: .value("Bis", slot.middle.addingTimeInterval(Double(slot.length) * 28800)),
                                      yStart: .value("", bounds.lowerBound), yEnd: .value(metric.title, value))
                            .cornerRadius(slots.count > 40 ? 1.5 : 4)
                            .foregroundStyle(color(slot).opacity(isDimmed ? 0.4 : 1))
                    } else {
                        LineMark(x: .value("Tag", slot.middle), y: .value(metric.title, value)).foregroundStyle(.white.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        if slots.count < 40 {
                            PointMark(x: .value("Tag", slot.middle), y: .value(metric.title, value)).symbolSize(shown == slot ? 90 : 26)
                                .foregroundStyle(slot.key == end || shown == slot ? level.tint : Color.ink)
                        } else if shown == slot {
                            PointMark(x: .value("Tag", slot.middle), y: .value(metric.title, value)).symbolSize(90).foregroundStyle(level.tint)
                        }
                    }
                }
            }
        }
        .chartXScale(domain: slots.first!.key.date...slots.last!.key.advanced(by: slots.last!.length).date)
        .chartYScale(domain: bounds)
        .chartXSelection(value: $selected)
        .chartXAxis { axis }
        .chartYAxis {
            AxisMarks(position: .trailing, values: marks(bounds)) { mark in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.hairline)
                AxisValueLabel { if let value = mark.as(Double.self) { Text(metric == .strain ? Words.number(value) : metric.text(value)).font(.label).foregroundStyle(Color.muted) } }
            }
        }
        .frame(height: height)
        .accessibilityLabel(metric.title)
    }

    @AxisContentBuilder private var axis: some AxisContent {
        switch period {
        case .week:
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true).font(.label).foregroundStyle(Color.muted)
            }
        case .month:
            AxisMarks(values: .stride(by: .weekOfYear)) { _ in
                AxisValueLabel(format: .dateTime.day().month(.defaultDigits), anchor: .top).font(.label).foregroundStyle(Color.muted)
            }
        case .quarter, .year:
            AxisMarks(values: .stride(by: .month, count: period == .year ? 2 : 1)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated), anchor: .top).font(.label).foregroundStyle(Color.muted)
            }
        }
    }

    private func color(_ slot: Slot) -> Color {
        if metric == .recovery { return Level(slot.score).tint }
        return slot.key == end ? .ink : .white.opacity(0.62)
    }

    private func marks(_ bounds: ClosedRange<Double>) -> [Double] {
        switch metric {
        case .recovery: return [0, 34, 67, 100]
        case .performance: return [0, 50, 100]
        case .strain: return [0, 7, 14, 21]
        case .sleep, .deep, .rem, .debt:
            let step = bounds.upperBound > 400 ? 180.0 : bounds.upperBound > 150 ? 60 : 30
            return Array(stride(from: 0, through: bounds.upperBound, by: step))
        default:
            let low = metric.isBar ? 0 : bounds.lowerBound, span = bounds.upperBound - low
            let raw = span / 3, unit = pow(10, floor(log10(raw)))
            let step = [1, 2, 5, 10].map { $0 * unit }.first { $0 >= raw } ?? raw
            return Array(stride(from: (low / step).rounded(.up) * step, through: bounds.upperBound, by: step))
        }
    }

    private func bounds(_ values: [Double]) -> ClosedRange<Double> {
        if let ceiling = metric.ceiling { return 0...ceiling }
        let low = values.min() ?? 0, high = values.max() ?? 1
        if metric.isBar { return 0...max(high * 1.08, 1) }
        let spread = max(high - low, metric == .skin ? 0.6 : metric == .respiration || metric == .stress || metric == .spo2 ? 1 : 6)
        return (low - spread * 0.2)...(high + spread * 0.2)
    }

    private var slots: [Slot] {
        let days = (0..<period.rawValue).reversed().map { model.day(end.advanced(by: -$0)) }
        guard period == .year else { return days.map { Slot(key: $0.key, length: 1, value: metric.value($0, body: model.body), score: $0.score) } }
        return stride(from: days.count % 7, to: days.count, by: 7).map { start in
            let week = days[start..<(start + 7)]
            return Slot(key: week.first!.key, length: 7, value: Statistics.mean(week.compactMap { metric.value($0, body: model.body) }),
                        score: Statistics.mean(week.compactMap { $0.score.map(Double.init) }).map { Int($0.rounded()) })
        }
    }
}
