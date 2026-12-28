import SwiftUI

struct StrainView: View {
    let model: AppModel
    let key: DayKey
    @State private var selected: Date?
    @Environment(\.level) private var level

    var body: some View {
        let day = model.day(key), target = day.score.map(Load.target)
        DetailPage(title: "Belastung") {
            Figure(value: day.strain.map { Words.number($0, digits: 1) }, unit: String(localized: "von 21"), line: line(day, target))
        } content: {
            if let strain = day.strain {
                Card {
                    Meter(value: strain / 21, target: target.map { ($0.lowerBound / 21)...($0.upperBound / 21) }, height: 10)
                    HStack {
                        Text("0"); Spacer(); Text("21")
                    }
                    .font(.label).monospacedDigit().foregroundStyle(Color.muted).padding(.top, 8)
                    if let target {
                        Text("Bei \(day.score!) % Erholung passt heute eine Belastung von \(Words.number(target.lowerBound)) bis \(Words.number(target.upperBound)).")
                            .font(.footnote).foregroundStyle(Color.muted).padding(.top, 6)
                    }
                }
            }
            if !day.curve.isEmpty {
                Card {
                    ChartTitle(title: "Puls", day: day, selected: selected)
                    RateChart(day: day, selected: $selected).padding(.top, 10)
                }
            }
            if day.zones.contains(where: { $0 > 0 }) { zones(day) }
            if !day.activities.isEmpty {
                SectionTitle("Aktivitäten")
                Card { Rows { ForEach(day.activities.sorted { $0.start < $1.start }) { ActivityRow(model: model, key: key, activity: $0) } } }
            }
            SectionTitle("Bewegung")
            Card {
                Rows {
                    ForEach([Metric.energy, .steps, .average, .peak]) { metric in
                        NavigationLink(value: Navigator.Detail.metric(metric)) { ValueLine(model: model, metric: metric, key: key) }.buttonStyle(.quiet)
                    }
                }
            }
            SectionTitle("Verlauf")
            Card { TrendChart(model: model, metric: .strain, end: key, period: .month) }
        }
    }

    private func line(_ day: Day, _ target: ClosedRange<Double>?) -> String {
        // Counts with what is on screen, so that the difference adds up.
        guard let strain = day.strain.map({ ($0 * 10).rounded() / 10 }) else { return String(localized: "Dafür fehlt noch Puls.") }
        let word = Words.strain(strain)
        guard let target else { return word }
        if strain > target.upperBound { return String(localized: "\(word), mehr als deine Erholung hergibt") }
        return strain < target.lowerBound ? String(localized: "\(word), bis zum Ziel fehlen \(Words.number(target.lowerBound - strain, digits: 1))") : String(localized: "\(word), genau im Ziel")
    }

    private func zones(_ day: Day) -> some View {
        let bounds = Load.zoneBounds(maximum: Double(day.maximumRate ?? Int(model.body.maximumRate))), most = max(Double(day.zones.max() ?? 0), 30)
        return Group {
            SectionTitle("Pulszonen")
            Card {
                Rows {
                    ForEach((0..<day.zones.count).reversed(), id: \.self) { index in
                        VStack(spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text("Zone \(index + 1)").font(.body)
                                Text("\(bounds[index].lowerBound) – \(bounds[index].upperBound) bpm").font(.footnote).monospacedDigit().foregroundStyle(Color.muted)
                                Spacer()
                                Amount(value: String(day.zones[index]), unit: "min", font: .rowNumber)
                            }
                            Meter(value: Double(day.zones[index]) / most, tint: .white.opacity(0.45 + 0.13 * Double(index)))
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// Title of a pulse chart that reads out the point under the finger.
struct ChartTitle: View {
    var title: LocalizedStringKey
    var day: Day
    var selected: Date?
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.headline)
            Spacer()
            if let selected {
                Text("\(selected.formatted(date: .omitted, time: .shortened)), \(day.curve.rate(at: selected).map { "\($0) bpm" } ?? String(localized: "keine Daten"))")
                    .font(.subheadline.weight(.medium)).monospacedDigit()
            } else if let range = day.curve.range {
                Text("\(range.lowerBound) – \(range.upperBound) bpm").font(.subheadline).monospacedDigit().foregroundStyle(Color.muted)
            }
        }
    }
}
