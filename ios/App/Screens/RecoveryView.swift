import SwiftUI

struct RecoveryView: View {
    let model: AppModel
    let key: DayKey
    @Environment(\.level) private var level

    var body: some View {
        let day = model.day(key)
        DetailPage(title: "Erholung", amount: 0.75) {
            Figure(value: day.score.map(String.init), unit: "%", line: day.score == nil ? Words.missing(day, hasStrap: true) : level.name, rating: model.rating(.recovery, key))
        } content: {
            ComparisonCard(model: model, metric: .recovery, key: key)
            Scale(score: day.score)
            if !day.factors.isEmpty {
                SectionTitle("Was dahintersteckt")
                Card { Rows { ForEach(day.factors) { FactorRow(factor: $0, usual: usual($0)) } } }
            }
            SectionTitle("Letzte Nacht")
            Card {
                Rows {
                    ForEach([Metric.respiration, .skin, .spo2]) { metric in
                        NavigationLink(value: Navigator.Detail.metric(metric)) { ValueLine(model: model, metric: metric, key: key) }.buttonStyle(.quiet)
                    }
                }
            }
            SectionTitle("Verlauf")
            Card { TrendChart(model: model, metric: .recovery, end: key, period: .month) }
            Explanation(title: "Wie entsteht der Wert?", text: "Am meisten zählt deine HRV im Schlaf, dazu kommen Ruhepuls und wie viel von deinem Schlafbedarf du bekommen hast. Alles wird mit deinen eigenen letzten Nächten verglichen, mindestens vier, höchstens dreißig. Die Formel ist an echten WHOOP-Werten geeicht und liegt im Schnitt etwa sechs Punkte daneben. Tage aus deinem WHOOP-Konto zeigen den Wert von WHOOP.")
        }
    }
}

private extension RecoveryView {
    /// The same usual range that every other page shows.
    func usual(_ factor: Factor) -> ClosedRange<Double> {
        switch factor.kind {
        case .hrv: model.usual(.hrv, before: key) ?? factor.usual
        case .restingRate: model.usual(.resting, before: key) ?? factor.usual
        case .sleep: factor.usual
        }
    }
}

/// Where the score stands between red, yellow and green, with the names of the levels.
private struct Scale: View {
    var score: Int?
    private let parts: [(level: Level, from: Int, to: Int)] = [(.recharge, 0, 33), (.steady, 34, 66), (.dialedIn, 67, 79), (.lockedIn, 80, 100)]

    var body: some View {
        Card {
            GeometryReader { proxy in
                let width = proxy.size.width
                HStack(spacing: 3) {
                    ForEach(parts, id: \.from) { part in
                        Capsule().fill(part.level.tint.opacity(part.level == Level(score) ? 1 : 0.28))
                            .frame(width: (width - 9) * CGFloat(part.to - part.from + 1) / 101)
                    }
                }
                .frame(height: 8).frame(maxHeight: .infinity)
                if let score {
                    RoundedRectangle(cornerRadius: 2.5).fill(Color.ink).frame(width: 5, height: 22)
                        .overlay { RoundedRectangle(cornerRadius: 3.5).stroke(Color.paper, lineWidth: 2).padding(-1) }
                        .position(x: width * CGFloat(score) / 100, y: proxy.size.height / 2)
                }
            }
            .frame(height: 24)
            .accessibilityHidden(true)
            VStack(spacing: 7) {
                ForEach(parts.reversed(), id: \.from) { part in
                    let isCurrent = part.level == Level(score) && score != nil
                    HStack(spacing: 9) {
                        Circle().fill(part.level.tint).frame(width: 7, height: 7)
                        Text(part.level.name).fontWeight(isCurrent ? .semibold : .regular)
                        Spacer()
                        Text("\(part.from) – \(part.to) %").monospacedDigit()
                    }
                    .font(.subheadline).foregroundStyle(isCurrent ? Color.ink : .muted)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 12)
        }
    }
}

private struct FactorRow: View {
    var factor: Factor
    var usual: ClosedRange<Double>
    @Environment(\.level) private var level

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.body)
                Spacer()
                Amount(value: text(factor.value), unit: unit, font: .rowNumber)
            }
            RangeMeter(value: factor.value, usual: usual, tint: level.tint)
            Text("\(Words.reason(factor)) \(range)").font(.footnote).foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        switch factor.kind {
        case .hrv: String(localized: "HRV")
        case .restingRate: String(localized: "Ruhepuls")
        case .sleep: String(localized: "Schlaf")
        }
    }

    private var unit: String {
        switch factor.kind {
        case .hrv: "ms"
        case .restingRate: "bpm"
        case .sleep: "h"
        }
    }

    private func text(_ value: Double) -> String { factor.kind == .sleep ? Words.clock(value) : Words.number(value) }

    private var range: String {
        let low = text(usual.lowerBound), high = text(usual.upperBound)
        return factor.kind == .sleep ? String(localized: "Gebraucht hättest du \(high) h.") : String(localized: "Üblich sind \(low) bis \(high).")
    }
}

/// Name, comparison and value of a metric without its little chart.
struct ValueLine: View {
    let model: AppModel
    var metric: Metric
    var key: DayKey
    var body: some View {
        let value = model.value(metric, key)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(metric.title).font(.body)
                if let rating = model.rating(metric, key) { RatingLabel(rating: rating, metric: metric) } else {
                    Text(value == nil ? metric.missing(model.day(key), model: model) : String(localized: "Noch kein Vergleich")).font(.footnote).foregroundStyle(Color.muted)
                }
            }
            Spacer(minLength: 8)
            Amount(value: value.map(metric.text), unit: metric.unit, font: .rowNumber).layoutPriority(1)
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
