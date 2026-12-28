import SwiftUI

struct SleepView: View {
    let model: AppModel
    let key: DayKey
    @Environment(\.palette) private var palette

    var body: some View {
        let day = model.day(key)
        DetailPage {
            HorizonHeader(profile: day.night.flatMap { $0.spans.isEmpty ? nil : .night($0) }, axis: axis(day.night), band: 118,
                          reading: { reading(day, at: $0) }) {
                Figure(label: "Schlaf", value: day.night.map { Words.clock($0.minutesAsleep) } ?? "–", unit: day.night == nil ? nil : "h",
                       line: day.night.map { "\($0.start.formatted(date: .omitted, time: .shortened)) – \($0.end.formatted(date: .omitted, time: .shortened))" })
            }
        } content: {
            if let night = day.night {
                if night.hasStages {
                    ForEach(Stage.allCases, id: \.self) { StageRow(stage: $0, night: night) }
                } else {
                    Text("Dein Band hat für diese Nacht nur Bewegung geliefert. Dauer und Zeiten stimmen, Schlafphasen gibt es nicht.")
                        .font(.body).foregroundStyle(palette.secondary)
                }
                if day.origin == .whoop {
                    Text("Aus deinem WHOOP-Konto. Dort gibt es die Phasen nur als Summe, nicht im Verlauf.")
                        .font(.subheadline).foregroundStyle(palette.secondary).padding(.top, 12)
                }
                SectionTitle("In der Nacht")
                if let hrv = day.hrv { FactRow(title: "Herzratenvariabilität", value: Words.number(hrv), unit: "ms") }
                if let resting = day.restingRate { FactRow(title: "Ruhepuls", value: Words.number(resting), unit: "bpm") }
                if let respiration = day.respiration { FactRow(title: "Atemzüge", value: Words.number(respiration, digits: 1), unit: "/ min") }
                FactRow(title: "Zeit im Bett", value: Words.clock(night.minutesInBed), unit: "h")
                FactRow(title: "Davon geschlafen", value: Words.number(night.efficiency * 100), unit: "%")
                if let need = day.factors.first(where: { $0.kind == .sleep }) {
                    FactRow(title: "Dein Bedarf", value: Words.clock((need.usual.lowerBound + need.usual.upperBound) / 2), unit: "h")
                }
                if night.hasStages, day.origin == .strap {
                    Text("Schlafphasen vom Handgelenk sind eine Schätzung aus Puls, Schlagabständen und Bewegung.")
                        .font(.footnote).foregroundStyle(palette.secondary).padding(.top, 16)
                }
            } else {
                Text("Für diese Nacht gibt es keine Schlafdaten.").font(.sentence)
                Text("Trag dein Band nachts, dann steht hier morgens deine Nacht.").font(.body).foregroundStyle(palette.secondary).padding(.top, 8)
            }
        }
    }

    private func axis(_ night: Night?) -> [(Double, String)] {
        guard let night, !night.spans.isEmpty else { return [] }
        let length = night.end.timeIntervalSince(night.start)
        return stride(from: 0, through: 24, by: 2).compactMap { hour in
            guard let date = Calendar.current.nextDate(after: night.start, matching: DateComponents(hour: hour % 24, minute: 0), matchingPolicy: .nextTime)
            else { return nil }
            let x = date.timeIntervalSince(night.start) / length
            return x < 0.97 && x > 0.03 && hour < 24 ? (x, String(format: "%02d", hour)) : nil
        }
    }

    private func reading(_ day: Day, at x: Double) -> String? {
        guard let night = day.night else { return nil }
        let date = night.start.addingTimeInterval(x * night.end.timeIntervalSince(night.start) * 0.9999)
        var parts = [date.formatted(date: .omitted, time: .shortened)]
        if let stage = night.stage(at: date) { parts.append(String(localized: stage.name)) }
        if let rate = day.curve.rate(at: date) { parts.append("\(rate) bpm") }
        return parts.joined(separator: " · ")
    }
}

private struct StageRow: View {
    var stage: Stage
    var night: Night
    @Environment(\.palette) private var palette
    var body: some View {
        let minutes = night.minutes(in: stage)
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(stage.name).font(.rowTitle).foregroundStyle(palette.secondary)
                Spacer()
                Text(Words.duration(minutes)).font(.title3.weight(.semibold).width(.condensed)).monospacedDigit()
                Text("\(Int((minutes / max(night.minutesInBed, 1) * 100).rounded())) %").font(.subheadline).monospacedDigit()
                    .foregroundStyle(palette.secondary).frame(width: 44, alignment: .trailing)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(palette.text.opacity(0.10))
                    Capsule().fill(stage == .awake ? palette.secondary : palette.accent)
                        .frame(width: max(proxy.size.width * minutes / max(night.minutesInBed, 1), minutes > 0 ? 6 : 0))
                }
            }
            .frame(height: 6)
        }
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}
