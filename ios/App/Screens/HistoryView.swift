import SwiftUI

struct HistoryView: View {
    let model: AppModel
    let navigator: Navigator

    enum Metric: String, CaseIterable, Identifiable {
        case score, sleep, hrv, resting, strain
        var id: Self { self }
        var title: LocalizedStringKey {
            switch self {
            case .score: "Vibe Check"
            case .sleep: "Schlaf"
            case .hrv: "HRV"
            case .resting: "Ruhepuls"
            case .strain: "Belastung"
            }
        }
        func value(_ day: Day) -> Double? {
            switch self {
            case .score: day.score.map(Double.init)
            case .sleep: day.night?.minutesAsleep
            case .hrv: day.hrv
            case .resting: day.restingRate
            case .strain: day.strain
            }
        }
        func text(_ value: Double) -> String {
            switch self {
            case .sleep: Words.clock(value)
            case .strain: Words.number(value, digits: 1)
            default: Words.number(value)
            }
        }
        var unit: String? {
            switch self {
            case .score, .strain: nil
            case .sleep: "h"
            case .hrv: "ms"
            case .resting: "bpm"
            }
        }
        /// Where the plain lies. Scores and strain have a true zero, the others only make sense around their usual values.
        func bounds(_ values: [Double]) -> ClosedRange<Double> {
            let low = values.min() ?? 0, high = values.max() ?? 1
            switch self {
            case .score: return 0...100
            case .strain: return 0...21
            case .sleep: return min(low * 0.9, 240)...max(high, 540)
            case .hrv, .resting:
                let spread = max(high - low, 6)
                return (low - spread * 0.35)...(high + spread * 0.05)
            }
        }
    }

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

    @State private var metric = Metric.score
    @State private var period = Period.month
    @State private var selected: Int?

    var body: some View {
        let today = model.currentKey
        let days = (0..<period.rawValue).reversed().map { model.day(today.advanced(by: -$0)) }
        let before = (period.rawValue..<(2 * period.rawValue)).map { model.day(today.advanced(by: -$0)) }
        let palette = Palette[Weather(score: model.day(today).score)]
        NavigationStack {
            DetailPage {
                RangeHeader(days: days, metric: metric, selected: $selected) { navigator.open($0, isCurrent: $0 == today) }
            } content: {
                Picker("Zeitraum", selection: $period) { ForEach(Period.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
                if model.hasHistory {
                    summary(days: days, before: before).padding(.top, 8)
                    dayList
                } else {
                    Text("Hier wächst mit jedem Tag dein Gebirge.").font(.sentence).padding(.top, 24)
                    Text("Der erste Tag erscheint, sobald dein Band Daten geschickt hat.").font(.body).foregroundStyle(palette.secondary).padding(.top, 8)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Wert", selection: $metric) { ForEach(Metric.allCases) { Text($0.title).tag($0) } }
                    } label: {
                        HStack(spacing: 5) {
                            Text(metric.title).font(.subheadline.weight(.semibold))
                            Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(palette.text)
                    }
                    .accessibilityLabel("Wert wählen")
                }
            }
            .environment(\.palette, palette)
        }
        .sensoryFeedback(.selection, trigger: selected) { $0 != nil && $1 != nil }
        .sensoryFeedback(.selection, trigger: period)
        .sensoryFeedback(.selection, trigger: metric)
    }

    @ViewBuilder private func summary(days: [Day], before: [Day]) -> some View {
        let values = days.compactMap(metric.value), earlier = before.compactMap(metric.value)
        if let mean = Statistics.mean(values) {
            FactRow(title: "Durchschnitt", value: metric.text(mean), unit: metric.unit)
            // A comparison needs enough on both sides to mean anything.
            if let past = Statistics.mean(earlier), earlier.count * 2 >= period.rawValue, values.count * 2 >= period.rawValue {
                FactRow(title: "Zum Zeitraum davor", value: change(mean - past), unit: metric == .sleep ? "min" : metric.unit)
            }
            if let low = values.min(), let high = values.max(), values.count > 1 {
                FactRow(title: "Spanne", value: "\(metric.text(low)) – \(metric.text(high))", unit: metric.unit)
            }
        }
        FactRow(title: "Tage mit Daten", value: String(localized: "\(values.count) von \(period.rawValue)"))
    }

    private func change(_ difference: Double) -> String {
        let digits = metric == .strain ? 1 : 0
        let value = difference.formatted(.number.precision(.fractionLength(digits)).sign(strategy: .always(includingZero: false)))
        return value
    }

    private var dayList: some View {
        LazyVStack(spacing: 0) {
            SectionTitle("Alle Tage").frame(maxWidth: .infinity, alignment: .leading)
            ForEach(model.knownKeys.reversed(), id: \.self) { key in
                DayRow(day: model.day(key), metric: metric) { navigator.open(key, isCurrent: key == model.currentKey) }
            }
        }
    }
}

private struct DayRow: View {
    var day: Day
    var metric: HistoryView.Metric
    var open: () -> Void
    @Environment(\.palette) private var palette
    var body: some View {
        Button(action: open) {
            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 3).fill(Palette[Weather(score: day.score)].ridges[1]).frame(width: 6, height: 30)
                    Text(day.key.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year(.twoDigits)))
                        .font(.body)
                    Spacer()
                    if let value = metric.value(day) {
                        Text(metric.text(value)).font(.title3.weight(.semibold).width(.condensed)).monospacedDigit()
                    } else {
                        Text("–").foregroundStyle(palette.secondary)
                    }
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.secondary.opacity(0.6))
                }
                .frame(minHeight: 52)
                Hairline()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.quiet)
        .accessibilityElement(children: .combine)
    }
}

/// The period as a mountain range. Every day wears the colour of its weather.
private struct RangeHeader: View {
    var days: [Day]
    var metric: HistoryView.Metric
    @Binding var selected: Int?
    var open: (DayKey) -> Void
    @State private var width: CGFloat = 393
    @Environment(\.palette) private var palette
    private let height: CGFloat = 372, base: CGFloat = 28, band: CGFloat = 178

    var body: some View {
        let values = days.map(metric.value), known = values.compactMap { $0 }
        let bounds = metric.bounds(known)
        let shown = selected.flatMap { days.indices.contains($0) ? days[$0] : nil }
        ZStack(alignment: .topLeading) {
            Rectangle().fill(palette.sky).visualEffect { content, proxy in
                content.offset(y: max(-proxy.frame(in: .scrollView).minY, 0) * 0.5)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(shown.map { $0.key.date.formatted(.dateTime.weekday(.wide).day().month(.wide)) } ?? String(localized: "Durchschnitt")).font(.label)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text((shown.map(metric.value) ?? Statistics.mean(known)).map(metric.text) ?? "–")
                        .font(.system(size: 64, weight: .heavy).width(.compressed)).monospacedDigit()
                    if let unit = metric.unit { Text(unit).font(.title3.weight(.medium)) }
                }
                .padding(.vertical, -6)
            }
            .foregroundStyle(palette.text)
            .padding(.horizontal, Layout.margin).padding(.top, 108)

            Canvas { context, size in draw(context, size, values: values, bounds: bounds) }
                .accessibilityHidden(true)
            ForEach(axis, id: \.0) { index, label in
                Text(label).font(.label).monospacedDigit().foregroundStyle(palette.secondary)
                    .fixedSize()
                    .position(x: min(max(center(index), 26), width - 26), y: height - 12)
            }
            .accessibilityHidden(true)
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(HorizontalPan { select($0) } onEnd: { withAnimation(.easeOut(duration: 0.2)) { selected = nil } })
        .onTapGesture { location in
            guard location.y > height - base - band - 10 else { return }
            let index = index(at: location.x)
            if !days[index].isEmpty { open(days[index].key) }
        }
        .accessibilityElement(children: .combine)
    }

    private func index(at x: CGFloat) -> Int { min(max(Int(x / width * CGFloat(days.count)), 0), days.count - 1) }
    private func center(_ index: Int) -> CGFloat { (CGFloat(index) + 0.5) * width / CGFloat(days.count) }
    private func select(_ x: CGFloat) { selected = index(at: x) }

    private func draw(_ context: GraphicsContext, _ size: CGSize, values: [Double?], bounds: ClosedRange<Double>) {
        let slot = size.width / CGFloat(days.count), floor = size.height - base
        func y(_ value: Double) -> CGFloat {
            floor - 6 - (band - 6) * CGFloat(min(max((value - bounds.lowerBound) / (bounds.upperBound - bounds.lowerBound), 0), 1))
        }
        context.fill(Path(CGRect(x: 0, y: floor, width: size.width, height: base + 1)), with: .color(palette.ground))
        // Unbroken stretches become ridges, days without data stay empty.
        var start = 0
        while start < values.count {
            guard values[start] != nil else { start += 1; continue }
            var stop = start
            while stop + 1 < values.count, values[stop + 1] != nil { stop += 1 }
            var points = (start...stop).map { CGPoint(x: (CGFloat($0) + 0.5) * slot, y: y(values[$0]!)) }
            points.insert(CGPoint(x: CGFloat(start) * slot, y: points[0].y), at: 0)
            points.append(CGPoint(x: CGFloat(stop + 1) * slot, y: points[points.count - 1].y))
            var ridge = Path.monotone(points)
            ridge.addLine(to: CGPoint(x: CGFloat(stop + 1) * slot, y: floor))
            ridge.addLine(to: CGPoint(x: CGFloat(start) * slot, y: floor))
            ridge.closeSubpath()
            for index in start...stop {
                var slice = context
                slice.clip(to: ridge)
                let colors = Palette[Weather(score: days[index].score)]
                let isDimmed = selected != nil && selected != index
                // One point of overlap hides the seams between neighbours of the same colour.
                slice.fill(Path(CGRect(x: CGFloat(index) * slot, y: 0, width: slot + (index == stop ? 0 : 0.6), height: floor + 1)),
                           with: .color(colors.ridges[2].opacity(isDimmed ? 0.45 : 1)))
            }
            start = stop + 1
        }
        if let selected, days.indices.contains(selected), let value = values[selected] {
            let spot = CGPoint(x: (CGFloat(selected) + 0.5) * slot, y: y(value))
            context.fill(Path(ellipseIn: CGRect(x: spot.x - 5, y: spot.y - 5, width: 10, height: 10)), with: .color(palette.text))
        }
    }

    private var axis: [(Int, String)] {
        let calendar = Calendar.current
        switch days.count {
        case ...7: return days.enumerated().map { ($0, $1.key.date.formatted(.dateTime.weekday(.abbreviated))) }
        case ...31: return days.enumerated().filter { calendar.component(.weekday, from: $1.key.date) == 2 }
            .map { ($0, $1.key.date.formatted(.dateTime.day().month(.defaultDigits))) }
        default:
            let firsts = days.enumerated().filter { calendar.component(.day, from: $1.key.date) == 1 }
            return firsts.enumerated().filter { days.count < 200 || $0.offset % 2 == 0 }
                .map { ($0.element.offset, $0.element.element.key.date.formatted(.dateTime.month(.abbreviated))) }
        }
    }
}
