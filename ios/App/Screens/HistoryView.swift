import SwiftUI

struct HistoryView: View {
    let model: AppModel
    let navigator: Navigator
    @State private var metric = Metric.recovery
    @State private var period = Period.month
    @State private var months = 3

    private static let choices: [Metric] = [.recovery, .sleep, .strain, .hrv, .resting]

    var body: some View {
        let today = model.currentKey, level = Level(model.day(today).score)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.gap) {
                    if model.hasHistory {
                        ScrollView(.horizontal) {
                            HStack(spacing: 8) { ForEach(Self.choices) { choice($0) } }.padding(.horizontal, Layout.margin)
                        }
                        .scrollIndicators(.hidden)
                        .padding(.horizontal, -Layout.margin)
                        .padding(.vertical, 6)
                        Card { TrendChart(model: model, metric: metric, end: today, period: period, height: 210) }
                        Picker("Zeitraum", selection: $period) { ForEach(Period.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                        summary(today)
                        calendar(today)
                    } else {
                        Card {
                            Text("Noch kein Verlauf").font(.headline)
                            Text("Der erste Tag erscheint, sobald dein Band Daten geschickt hat.").font(.subheadline).foregroundStyle(Color.muted).padding(.top, 4)
                        }
                        .padding(.top, 8)
                    }
                }
                .padding(.horizontal, Layout.margin).padding(.bottom, 32)
                .background(alignment: .top) { Aura(level: level, amount: 0.1, isMoving: false).opacity(0.7).frame(height: 420).padding(.top, -220) }
            }
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .navigationTitle("Verlauf")
            .subtitle(isSample: model.source == .sample)
        }
        .environment(\.level, level)
        .sensoryFeedback(.selection, trigger: period)
        .sensoryFeedback(.selection, trigger: metric)
    }

    private func choice(_ option: Metric) -> some View {
        Button { metric = option } label: {
            Text(option.title).font(.subheadline.weight(.semibold))
                .foregroundStyle(option == metric ? Color.paper : .ink)
                .padding(.horizontal, 15).frame(minHeight: 38)
                .background(option == metric ? AnyShapeStyle(Color.ink) : AnyShapeStyle(Color.card), in: .capsule)
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.quiet)
        .accessibilityAddTraits(option == metric ? .isSelected : [])
    }

    @ViewBuilder private func summary(_ today: DayKey) -> some View {
        let days = (0..<period.rawValue).map { model.day(today.advanced(by: -$0)) }
        let values = days.compactMap { metric.value($0) }
        let earlier = (period.rawValue..<(2 * period.rawValue)).compactMap { metric.value(model.day(today.advanced(by: -$0))) }
        if let mean = Statistics.mean(values), values.count > 1 {
            Card {
                if metric == .recovery { distribution(days) }
                Rows {
                    // A comparison needs enough on both sides to mean anything.
                    if let past = Statistics.mean(earlier), earlier.count * 2 >= period.rawValue, values.count * 2 >= period.rawValue {
                        FactRow(title: "Zum Zeitraum davor", value: change(mean - past), unit: metric == .sleep ? "min" : metric.unit)
                    }
                    FactRow(title: "Spanne", value: "\(metric.text(values.min()!)) – \(metric.text(values.max()!))", unit: metric.unit)
                    FactRow(title: "Tage mit Daten", value: String(localized: "\(values.count) von \(period.rawValue)"))
                }
            }
        }
    }

    /// How many green, yellow and red days there were.
    private func distribution(_ days: [Day]) -> some View {
        let scores = days.compactMap(\.score)
        let parts: [(Level, Int)] = [(.dialedIn, scores.count { $0 >= 67 }), (.steady, scores.count { (34..<67).contains($0) }), (.recharge, scores.count { $0 < 34 })]
        return VStack(spacing: 10) {
            GeometryReader { proxy in
                HStack(spacing: 3) {
                    ForEach(parts.filter { $0.1 > 0 }, id: \.0) { level, count in
                        Capsule().fill(level.tint).frame(width: max((proxy.size.width - 6) * CGFloat(count) / CGFloat(max(scores.count, 1)), 8))
                    }
                }
            }
            .frame(height: 8)
            HStack {
                ForEach(parts, id: \.0) { level, count in
                    HStack(spacing: 6) {
                        Circle().fill(level.tint).frame(width: 7, height: 7)
                        Text("\(count) \(level == .dialedIn ? String(localized: "grün") : level == .steady ? String(localized: "gelb") : String(localized: "rot"))").monospacedDigit()
                    }
                    if level != .recharge { Spacer() }
                }
            }
            .font(.subheadline).foregroundStyle(Color.muted)
        }
        .padding(.bottom, 12)
        .accessibilityElement(children: .combine)
    }

    private func change(_ difference: Double) -> String {
        difference.formatted(.number.precision(.fractionLength(metric == .strain ? 1 : 0)).sign(strategy: .always(includingZero: false)))
    }

    @ViewBuilder private func calendar(_ today: DayKey) -> some View {
        SectionTitle("Kalender")
        let all = Array(CalendarView.months(model).reversed())
        ForEach(all.prefix(months), id: \.self) { month in
            Card { MonthGrid(model: model, month: month, selected: navigator.day) { navigator.open($0, isCurrent: $0 == today) } }
        }
        if all.count > months {
            Button("Frühere Monate") { withAnimation(.snappy) { months += 3 } }.font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
        }
    }
}
