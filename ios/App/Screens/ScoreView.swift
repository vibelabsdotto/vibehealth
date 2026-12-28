import SwiftUI

struct ScoreView: View {
    let model: AppModel
    let key: DayKey
    let navigator: Navigator
    @State private var isExplained = false
    @Environment(\.palette) private var palette

    var body: some View {
        let day = model.day(key)
        let week = (0..<14).reversed().map { model.day(key.advanced(by: -$0)) }
        DetailPage {
            HorizonHeader(profile: week.compactMap(\.score).count > 2 ? .smooth(Self.bridged(week.map(\.score))) : nil,
                          axis: axis, reading: { reading(week, at: $0) }, isEndMarked: day.score != nil) {
                Figure(label: "Vibe Check", value: day.score.map(String.init) ?? "–", line: String(localized: Weather(score: day.score).name))
            }
        } content: {
            Text("Die letzten 14 Tage. Zieh über den Horizont, um einzelne Tage zu sehen.").font(.subheadline).foregroundStyle(palette.secondary)
            if day.factors.isEmpty {
                Text(Words.missing(day, hasStrap: true)).font(.sentence).padding(.top, 24)
            } else {
                SectionTitle("Was heute zählt")
                ForEach(day.factors) { FactorRow(factor: $0) }
            }
            Button {
                withAnimation(.snappy) { isExplained.toggle() }
            } label: {
                HStack {
                    Text("Wie entsteht der Wert?").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).rotationEffect(.degrees(isExplained ? 180 : 0))
                }
                .padding(.vertical, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.quiet)
            .padding(.top, 20)
            if isExplained {
                Text("Der Vibe Check vergleicht deine letzte Nacht mit deinen eigenen letzten 30 Nächten, nie mit anderen Menschen. Die HRV zählt zur Hälfte, Ruhepuls und Schlaf zu je einem Viertel. Eine ganz normale Nacht landet bei etwa 62.\n\nDer Wert ist eine eigene Rechnung dieser App und nicht der Recovery-Wert von WHOOP. Er ist keine medizinische Aussage.")
                    .font(.body).foregroundStyle(palette.secondary)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
    }

    private var axis: [(Double, String)] {
        [0.0, 7.0 / 13].map { ($0, key.advanced(by: Int(($0 * 13).rounded()) - 13).date.formatted(.dateTime.day().month(.defaultDigits))) }
            + [(1.0, key == model.currentKey ? String(localized: "Heute") : key.date.formatted(.dateTime.day().month(.defaultDigits)))]
    }

    private func reading(_ week: [Day], at x: Double) -> String? {
        let day = week[Int((x * Double(week.count - 1)).rounded())]
        let date = day.key.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return "\(date) · \(day.score.map(String.init) ?? String(localized: "keine Daten"))"
    }

    /// Heights for a course with holes. A hole takes the height of its neighbour.
    static func bridged(_ scores: [Int?]) -> [Double] {
        var last = scores.compactMap { $0 }.first ?? 0
        return scores.map { score in
            if let score { last = score }
            return Double(last) / 100
        }
    }
}

private struct FactorRow: View {
    var factor: Factor
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(title).font(.rowTitle).foregroundStyle(palette.secondary)
                Spacer()
                Text(value).font(.rowValue)
                Text(unit).font(.unit).foregroundStyle(palette.secondary)
            }
            RangeBar(value: factor.value, usual: factor.usual)
            HStack(alignment: .firstTextBaseline) {
                Text(Words.reason(factor)).font(.subheadline)
                Spacer(minLength: 12)
                Image(systemName: factor.effect > 0.05 ? "arrow.up.right" : factor.effect < -0.05 ? "arrow.down.right" : "arrow.right")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
                    .accessibilityLabel(factor.effect > 0.05 ? "Hebt den Wert" : factor.effect < -0.05 ? "Senkt den Wert" : "Ohne Einfluss")
            }
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }

    private var title: LocalizedStringKey {
        switch factor.kind {
        case .hrv: "Herzratenvariabilität"
        case .restingRate: "Ruhepuls"
        case .sleep: "Schlaf"
        }
    }
    private var value: String { factor.kind == .sleep ? Words.clock(factor.value) : Words.number(factor.value) }
    private var unit: String {
        switch factor.kind {
        case .hrv: "ms"
        case .restingRate: "bpm"
        case .sleep: "h"
        }
    }
}
