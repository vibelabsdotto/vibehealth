import Charts
import SwiftUI

struct HeartView: View {
    let model: AppModel
    let key: DayKey
    @State private var selected: Date?
    @State private var isFeeling = false
    @State private var impact = UIImpactFeedbackGenerator(style: .heavy)
    @Environment(\.level) private var level

    var body: some View {
        let day = model.day(key), isLive = key == model.currentKey && model.heartbeat != nil
        DetailPage(title: "Puls") {
            if isLive, let beat = model.heartbeat {
                HStack(alignment: .center) {
                    Figure(value: String(beat.rate), unit: "bpm", line: String(localized: "Gerade jetzt"))
                    BeatDot(beat: model.lastHeartbeat, size: 18).padding(.trailing, 12)
                }
            } else {
                Figure(value: day.restingRate.map { Words.number($0) }, unit: "bpm", line: day.restingRate == nil ? String(localized: "Für diesen Tag gibt es keinen Puls.") : String(localized: "Ruhepuls"))
            }
        } content: {
            if isLive { feel }
            if !day.curve.isEmpty {
                Card {
                    ChartTitle(title: "Tagesverlauf", day: day, selected: selected)
                    RateChart(day: day, height: 200, selected: $selected).padding(.top, 10)
                }
                stress(day)
            } else if day.origin == .whoop {
                Card { Text("Dieser Tag kommt aus deinem WHOOP-Konto. Den Pulsverlauf gibt WHOOP nicht heraus.").font(.subheadline).foregroundStyle(Color.muted) }
            }
            SectionTitle("Werte")
            Card {
                Rows {
                    ForEach([Metric.resting, .hrv, .average, .peak, .vo2max]) { metric in
                        NavigationLink(value: Navigator.Detail.metric(metric)) { ValueLine(model: model, metric: metric, key: key) }.buttonStyle(.quiet)
                    }
                }
            }
        }
        .onChange(of: model.lastHeartbeat) { if isFeeling { impact.impactOccurred() } }
    }

    /// Hold it and the phone beats like your heart.
    private var feel: some View {
        HStack(spacing: 12) {
            Image(systemName: isFeeling ? "hand.point.up.left.fill" : "hand.point.up.left").font(.body.weight(.medium)).foregroundStyle(isFeeling ? level.tint : Color.ink)
            Text(isFeeling ? "Das ist dein Herz." : "Gedrückt halten und deinen Puls spüren").font(.body.weight(.medium))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 56)
        .background(isFeeling ? AnyShapeStyle(level.tint.opacity(0.24)) : AnyShapeStyle(Color.card), in: .rect(cornerRadius: Layout.radius))
        .scaleEffect(isFeeling ? 0.98 : 1)
        .animation(.snappy(duration: 0.2), value: isFeeling)
        .onLongPressGesture(minimumDuration: 120, maximumDistance: 60) {} onPressingChanged: { isPressing in
            isFeeling = isPressing
            if isPressing { impact.prepare() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isFeeling.toggle() }
    }

    @ViewBuilder private func stress(_ day: Day) -> some View {
        let levels = Stress.levels(day)
        if let mean = day.stress, let end = levels.last?.date, let start = levels.first?.date, end > start {
            Card {
                HStack(alignment: .firstTextBaseline) {
                    Text("Stress").font(.headline)
                    Spacer()
                    Text("Ø \(Words.number(mean, digits: 1)) von 3").font(.subheadline).monospacedDigit().foregroundStyle(Color.muted)
                }
                Chart {
                    ForEach(levels.filter { $0.level != nil }, id: \.date) { point in
                        BarMark(x: .value("Zeit", point.date, unit: .minute), yStart: .value("", 0), yEnd: .value("Stress", max(point.level!, 0.05)), width: .fixed(1.5))
                            .foregroundStyle(.white.opacity(0.28 + 0.24 * point.level!))
                    }
                }
                .chartXScale(domain: start...end)
                .chartYScale(domain: 0...3)
                .chartYAxis {
                    AxisMarks(position: .trailing, values: [0, 1, 2, 3]) { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(Color.hairline)
                        AxisValueLabel().font(.label).foregroundStyle(Color.muted)
                    }
                }
                .chartXAxis {
                    hourMarks(from: start, to: end, step: 3)
                }
                .frame(height: 110)
                .padding(.top, 10)
                .accessibilityLabel("Stress über den Tag")
                Text("Aktivitäten zählen nicht mit.").font(.footnote).foregroundStyle(Color.muted).padding(.top, 8)
            }
        }
    }
}
