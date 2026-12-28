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
            } else if day.origin == .whoop {
                Card { Text("Dieser Tag kommt aus deinem WHOOP-Konto. Den Pulsverlauf gibt WHOOP nicht heraus.").font(.subheadline).foregroundStyle(Color.muted) }
            }
            SectionTitle("Werte")
            Card {
                Rows {
                    ForEach([Metric.resting, .hrv, .stress, .average, .peak, .vo2max]) { metric in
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
}
