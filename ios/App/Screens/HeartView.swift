import SwiftUI

struct HeartView: View {
    let model: AppModel
    let key: DayKey
    @State private var isFeeling = false
    @State private var impact = UIImpactFeedbackGenerator(style: .heavy)
    @Environment(\.palette) private var palette

    var body: some View {
        let day = model.day(key), scene = model.scene(key)
        let isLive = key == model.currentKey && model.heartbeat != nil
        DetailPage {
            HorizonHeader(profile: scene.isMeasured ? .smooth(scene.front.heights) : nil, axis: axis(scene), limit: scene.lived, band: 140,
                          reading: { x in
                              let date = scene.date(at: x)
                              return "\(date.formatted(date: .omitted, time: .shortened)) · \(day.curve.rate(at: date).map { "\($0) bpm" } ?? String(localized: "keine Daten"))"
                          }) {
                if isLive, let beat = model.heartbeat {
                    HStack(alignment: .top) {
                        Figure(label: "Gerade jetzt", value: String(beat.rate), unit: "bpm")
                            .contentTransition(.identity)
                        Spacer()
                        BeatDot(isLive: true, beat: model.lastHeartbeat, size: 18).padding(.top, 34)
                    }
                } else {
                    Figure(label: "Ruhepuls", value: day.restingRate.map { Words.number($0) } ?? "–", unit: day.restingRate == nil ? nil : "bpm")
                }
            }
        } content: {
            if isLive { feel }
            if day.curve.isEmpty && day.restingRate == nil {
                Text("Für diesen Tag gibt es keinen Puls.").font(.sentence)
            } else {
                if let range = day.curve.range {
                    FactRow(title: "Niedrigster Puls", value: String(range.lowerBound), unit: "bpm")
                    FactRow(title: "Höchster Puls", value: String(range.upperBound), unit: "bpm")
                } else if day.origin == .whoop {
                    Text("Aus deinem WHOOP-Konto. Den Pulsverlauf gibt WHOOP nicht heraus.").font(.subheadline)
                        .foregroundStyle(palette.secondary).padding(.bottom, 8)
                }
                WeekRow(title: "Ruhepuls", unit: "bpm", values: week(\.restingRate))
                WeekRow(title: "Herzratenvariabilität", unit: "ms", values: week(\.hrv))
                WeekRow(title: "Atemzüge in der Nacht", unit: "/ min", values: week(\.respiration), digits: 1)
            }
        }
        .onChange(of: model.lastHeartbeat) { if isFeeling { impact.impactOccurred() } }
    }

    /// Hold it and the phone beats like your heart.
    private var feel: some View {
        HStack(spacing: 14) {
            Image(systemName: "hand.point.up.left").font(.title3).foregroundStyle(palette.accent)
            Text(isFeeling ? "Das ist dein Herz." : "Halten, um deinen Puls zu fühlen").font(.body.weight(.medium))
            Spacer()
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 56)
        .background(palette.accent.opacity(isFeeling ? 0.22 : 0.10), in: .capsule)
        .scaleEffect(isFeeling ? 0.98 : 1)
        .animation(.snappy(duration: 0.2), value: isFeeling)
        .onLongPressGesture(minimumDuration: 120, maximumDistance: 60) {} onPressingChanged: { isPressing in
            isFeeling = isPressing
            if isPressing { impact.prepare() }
        }
        .padding(.bottom, 14)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isFeeling.toggle() }
    }

    private func week(_ value: (Day) -> Double?) -> [Double?] { (0..<7).reversed().map { value(model.day(key.advanced(by: -$0))) } }

    private func axis(_ scene: DayScene) -> [(Double, String)] {
        [6, 12, 18].compactMap { hour in
            Calendar.current.nextDate(after: scene.start, matching: DateComponents(hour: hour, minute: 0), matchingPolicy: .nextTime)
                .map { (scene.fraction(of: $0), String(format: "%02d", hour)) }
        }
    }
}

private struct WeekRow: View {
    var title: LocalizedStringKey
    var unit: String
    var values: [Double?]
    var digits = 0
    @Environment(\.palette) private var palette
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.rowTitle).foregroundStyle(palette.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(values.last.flatMap { $0 }.map { Words.number($0, digits: digits) } ?? "–").font(.rowValue)
                        Text(unit).font(.unit).foregroundStyle(palette.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    TrendGlyph(values: values).frame(width: 128, height: 36)
                    Text("7 Tage").font(.label).foregroundStyle(palette.secondary)
                }
                .accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            Hairline()
        }
        .accessibilityElement(children: .combine)
    }
}
