import SwiftUI

/// One biomarker in full. Stress has a page of its own, because its course matters more than its mean.
struct MetricView: View {
    let model: AppModel
    let metric: Metric
    let key: DayKey
    var body: some View {
        if metric == .stress { StressView(model: model, key: key) } else { MetricPage(model: model, metric: metric, key: key) }
    }
}

/// Today, the usual range, the trend and what it means.
private struct MetricPage: View {
    let model: AppModel
    let metric: Metric
    let key: DayKey
    @State private var period = Period.month
    @Environment(\.level) private var level

    var body: some View {
        let day = model.day(key), value = model.value(metric, key), usual = model.usual(metric, before: key)
        DetailPage(title: LocalizedStringKey(metric.title)) {
            Figure(value: value.map(metric.text), unit: metric.unit, line: value == nil ? metric.missing(day, model: model) : compare(value!, usual))
        } content: {
            if metric == .skin, let absolute = day.skinTemperature {
                Card { FactRow(title: "Gemessen", value: Words.number(absolute, digits: 1), unit: "°C") }
            }
            if metric == .steps, value == nil { StepsButton(model: model) }
            if metric == .energy || metric == .vo2max, value == nil { NavigationLink("Körperdaten eintragen") { BodyForm(model: model) }.buttonStyle(.prominent) }
            if let value, let usual {
                Card {
                    RangeMeter(value: value, usual: usual, tint: level.tint)
                    Text("Üblich sind \(metric.text(usual.lowerBound)) bis \(metric.text(usual.upperBound))\(metric.unit.map { " \($0)" } ?? ""). Die helle Fläche zeigt deine letzten 30 Tage.")
                        .font(.footnote).foregroundStyle(Color.muted).padding(.top, 8)
                }
            }
            Picker("Zeitraum", selection: $period) { ForEach(Period.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).padding(.top, 8)
            Card { TrendChart(model: model, metric: metric, end: key, period: period, height: 210) }
            Card {
                Text("Was ist das?").font(.headline)
                Text(metric.explanation).font(.subheadline).foregroundStyle(Color.muted).padding(.top, 6)
            }
        }
        .sensoryFeedback(.selection, trigger: period)
    }

    private func compare(_ value: Double, _ usual: ClosedRange<Double>?) -> String {
        guard let usual else { return String(localized: "Noch kein Vergleich") }
        return value < usual.lowerBound ? String(localized: "Niedriger als üblich") : value > usual.upperBound ? String(localized: "Höher als üblich") : String(localized: "Im üblichen Bereich")
    }
}

struct StepsButton: View {
    let model: AppModel
    @Environment(\.openURL) private var openURL
    var body: some View {
        Button(model.areStepsDenied ? "Einstellungen öffnen" : "Schritte vom iPhone übernehmen") {
            if model.areStepsDenied { openURL(URL(string: UIApplication.openSettingsURLString)!) } else { model.enableSteps() }
        }
        .buttonStyle(.prominent)
    }
}
