import SwiftUI

struct StrainView: View {
    let model: AppModel
    let key: DayKey
    @Environment(\.palette) private var palette

    var body: some View {
        let day = model.day(key), scene = model.scene(key)
        let course = day.curve.isEmpty ? [] : Profile.strainCourse(day)
        let lived = scene.lived
        DetailPage {
            HorizonHeader(profile: course.count > 2 ? .smooth(padded(course)) : nil, axis: axis(scene), limit: lived, band: 150,
                          reading: { x in
                              let index = min(Int(x / max(lived, 0.001) * Double(course.count - 1)), course.count - 1)
                              guard course.indices.contains(index) else { return nil }
                              return "\(scene.date(at: x).formatted(date: .omitted, time: .shortened)) · \(Words.number(course[index], digits: 1))"
                          }) {
                Figure(label: "Belastung", value: day.strain.map { Words.number($0, digits: 1) } ?? "–", unit: day.strain == nil ? nil : String(localized: "von 21"),
                       line: day.strain.map(Words.strain))
            }
        } content: {
            if day.strain == nil {
                Text("Noch zu wenig Puls für eine Belastung.").font(.sentence)
                Text("Nach etwa zehn Minuten am Handgelenk geht es los.").font(.body).foregroundStyle(palette.secondary).padding(.top, 8)
            } else {
                if day.zones.reduce(0, +) > 0 {
                    ZoneList(zones: day.zones, maximum: Double(day.maximumRate ?? 190))
                } else {
                    Text("Heute war dein Puls noch in keiner Trainingszone.").font(.body).foregroundStyle(palette.secondary)
                }
                SectionTitle("Anstrengungen")
                if day.activities.isEmpty {
                    Text("Keine längere Anstrengung erkannt. Ab zehn Minuten mit deutlich erhöhtem Puls erscheint sie hier.")
                        .font(.body).foregroundStyle(palette.secondary)
                }
                ForEach(day.activities) { ActivityRow(activity: $0) }
            }
        }
    }

    /// The curve ends where the day stands. The rest stays level.
    private func padded(_ course: [Double]) -> [Double] {
        let total = Int(Terrain.span / Curve.step) + 1
        return (0..<total).map { index in (index < course.count ? course[index] : course[course.count - 1]) / 21 }
    }

    private func axis(_ scene: DayScene) -> [(Double, String)] {
        [6, 12, 18].compactMap { hour in
            Calendar.current.nextDate(after: scene.start, matching: DateComponents(hour: hour, minute: 0), matchingPolicy: .nextTime)
                .map { (scene.fraction(of: $0), String(format: "%02d", hour)) }
        }
    }
}

private struct ZoneList: View {
    var zones: [Int]
    var maximum: Double
    @Environment(\.palette) private var palette
    var body: some View {
        let most = Double(max(zones.max() ?? 1, 1))
        VStack(spacing: 0) {
            ForEach((0..<5).reversed(), id: \.self) { zone in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Zone \(zone + 1)").font(.rowTitle)
                        Text(bounds(zone)).font(.caption).monospacedDigit().foregroundStyle(palette.secondary)
                    }
                    .frame(width: 92, alignment: .leading)
                    GeometryReader { proxy in
                        Capsule().fill(zones[zone] > 0 ? palette.accent.opacity(0.45 + 0.11 * Double(zone)) : palette.text.opacity(0.10))
                            .frame(width: max(proxy.size.width * Double(zones[zone]) / most, 6), height: 10)
                            .frame(maxHeight: .infinity)
                    }
                    Text(Words.duration(Double(zones[zone]))).font(.subheadline.weight(.medium)).monospacedDigit().frame(width: 72, alignment: .trailing)
                }
                .frame(minHeight: 48)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func bounds(_ zone: Int) -> String {
        let low = Int((maximum * (0.5 + 0.1 * Double(zone))).rounded())
        return zone == 4 ? String(localized: "ab \(low) bpm") : "\(low)–\(Int((maximum * (0.6 + 0.1 * Double(zone))).rounded()) - 1) bpm"
    }
}

private struct ActivityRow: View {
    var activity: Activity
    @Environment(\.palette) private var palette
    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    if let name = activity.name { Text(Words.sport(name)).font(.body.weight(.medium)) }
                    Text("\(activity.start.formatted(date: .omitted, time: .shortened)) · \(Words.duration(activity.end.timeIntervalSince(activity.start) / 60))")
                        .font(activity.name == nil ? .body.weight(.medium) : .subheadline).monospacedDigit()
                    Text("Ø \(activity.averageRate) bpm, höchstens \(activity.maximumRate)").font(.subheadline).foregroundStyle(palette.secondary)
                }
                Spacer()
                Text(Words.number(activity.strain, digits: 1)).font(.rowValue)
            }
            .padding(.vertical, 12)
        }
        .accessibilityElement(children: .combine)
    }
}
