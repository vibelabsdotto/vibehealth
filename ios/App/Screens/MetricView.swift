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
            Figure(value: value.map(metric.text), unit: metric.unit, line: value == nil ? metric.missing(day, model: model) : model.rating(metric, key) == nil ? String(localized: "Noch kein Vergleich") : nil,
                   rating: model.rating(metric, key))
        } content: {
            if metric == .skin, let absolute = day.skinTemperature {
                Card { FactRow(title: "Gemessen", value: Words.number(absolute, digits: 1), unit: "°C") }
            }
            if metric == .steps {
                if value == nil || day.bandSteps != nil && day.phoneSteps == nil, model.source == .strap { StepsButton(model: model) }
                if day.bandSteps != nil || day.phoneSteps != nil {
                    Card {
                        if let band = day.bandSteps { FactRow(title: "Zähler im Band", value: metric.text(Double(band)), unit: nil) }
                        if let phone = day.phoneSteps { FactRow(title: "Zähler im iPhone", value: metric.text(Double(phone)), unit: nil) }
                    }
                }
            }
            if metric == .energy || metric == .vo2max, value == nil { NavigationLink("Körperdaten eintragen") { BodyForm(model: model) }.buttonStyle(.prominent) }
            ComparisonCard(model: model, metric: metric, key: key)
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
