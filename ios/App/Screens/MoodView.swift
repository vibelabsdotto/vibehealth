import SwiftUI

/// How a feeling looks: light is a bright sky, tension is a rough ridge.
nonisolated enum InnerWeather {
    enum Part { case top, horizon, ridge, text }

    /// From a violet evening over rose, gold and pale cream to a clear blue. The cream in between keeps gold and blue from turning grey.
    private static let stops: [(at: Double, light: [UInt32], dark: [UInt32])] = [
        (0, [0x857C9F, 0xC4B8C8, 0x6B6082, 0x2A2238], [0x130F1F, 0x55476B, 0x29213C, 0xEDE8F3]),
        (0.28, [0xB68C9D, 0xE3C1B9, 0x8A6478, 0x38202B], [0x2B1722, 0x7A4F5C, 0x3F2631, 0xF5E8EA]),
        (0.52, [0xD0A766, 0xE8CF9F, 0x93714C, 0x33240F], [0x1C1408, 0x77572A, 0x372813, 0xF5ECDD]),
        (0.74, [0xDCD4B8, 0xF1EAD4, 0x8B9079, 0x2C3128], [0x1B211C, 0x6C6A4E, 0x2C3226, 0xF0F0E4]),
        (1, [0x6FA9C6, 0xBFD9D6, 0x5F878F, 0x12303A], [0x071B26, 0x2A6672, 0x13313B, 0xE8F3F2]),
    ]

    static func color(_ lightness: Double, _ part: Part) -> Color {
        let index = switch part {
        case .top: 0
        case .horizon: 1
        case .ridge: 2
        case .text: 3
        }
        let next = stops.firstIndex { $0.at >= lightness } ?? stops.count - 1
        guard next > 0 else { return Color(light: stops[0].light[index], dark: stops[0].dark[index]) }
        let from = stops[next - 1], to = stops[next]
        return Color(light: from.light[index], dark: from.dark[index])
            .mix(with: Color(light: to.light[index], dark: to.dark[index]), by: (lightness - from.at) / (to.at - from.at))
    }

    static func terrain(_ mood: Mood) -> [Double] {
        (0...60).map { index in
            let x = Double(index) / 60
            let calm = 0.42 + 0.20 * sin(x * 5 + 0.6)
            let rough = 0.24 * sin(x * 31) * cos(x * 17 + 1) + 0.16 * sin(x * 53 + 2)
            return min(max(calm + rough * mood.tension * 1.25, 0.05), 1)
        }
    }

    static func words(_ mood: Mood) -> String {
        let light: String = switch mood.lightness {
        case ..<0.34: String(localized: "Schwer")
        case ..<0.67: String(localized: "Okay")
        default: String(localized: "Leicht")
        }
        let tense: String = switch mood.tension {
        case ..<0.34: String(localized: "ruhig")
        case ..<0.67: String(localized: "wach")
        default: String(localized: "unter Strom")
        }
        return String(localized: "\(light) und \(tense)")
    }
}

/// The question on the Today screen.
struct CheckIn: View {
    let model: AppModel
    let key: DayKey
    @Bindable var navigator: Navigator
    @State private var edited: Mood?
    @Environment(\.palette) private var palette

    var body: some View {
        let moods = model.moods(on: key)
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            ForEach(moods) { mood in
                Button { edited = mood } label: { MoodLine(mood: mood) }.buttonStyle(.quiet)
                Hairline()
            }
            Button { edited = Mood(date: moment, lightness: 0.5, tension: 0.4) } label: {
                HStack {
                    Text(moods.isEmpty ? "Wie sieht's innen aus?" : "Noch einen Moment festhalten").font(.body.weight(.medium))
                    Spacer()
                    Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(palette.accent)
                }
                .foregroundStyle(palette.text)
                .frame(minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(.quiet)
        }
        .sheet(item: $edited) { mood in MoodEditor(model: model, mood: mood, isNew: !moods.contains { $0.id == mood.id }) }
    }

    /// For a day in the past the entry goes to its evening.
    private var moment: Date { key == model.currentKey ? .now : key.date.addingTimeInterval(20 * 3600) }
}

private struct MoodLine: View {
    var mood: Mood
    @Environment(\.palette) private var palette
    var body: some View {
        HStack(spacing: 14) {
            MoodTile(mood: mood).frame(width: 54, height: 38).clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(InnerWeather.words(mood)).font(.body.weight(.medium)).foregroundStyle(palette.text)
                if !mood.note.isEmpty { Text(mood.note).font(.subheadline).foregroundStyle(palette.secondary).lineLimit(2).multilineTextAlignment(.leading) }
            }
            Spacer(minLength: 8)
            Text(mood.date.formatted(date: .omitted, time: .shortened)).font(.subheadline).monospacedDigit().foregroundStyle(palette.secondary)
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct MoodTile: View {
    var mood: Mood
    var body: some View {
        ZStack {
            LinearGradient(colors: [InnerWeather.color(mood.lightness, .top), InnerWeather.color(mood.lightness, .horizon)], startPoint: .top, endPoint: .bottom)
            GeometryReader { proxy in
                Profile.smooth(InnerWeather.terrain(mood)).shape(band: proxy.size.height * 0.62, base: 0)
                    .fill(InnerWeather.color(mood.lightness, .ridge))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A small landscape you push into place with one finger.
struct MoodEditor: View {
    let model: AppModel
    @State var mood: Mood
    var isNew: Bool
    @State private var hasTouched = false
    @State private var isDeleting = false
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var outer

    var body: some View {
        let palette = Palette[Weather(score: model.day(model.currentKey).score)]
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    pad(palette)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Ein Satz dazu?").font(.rowTitle).foregroundStyle(palette.secondary)
                        TextField("Was war los?", text: $mood.note, axis: .vertical)
                            .font(.body).lineLimit(3...8).focused($isWriting)
                            .padding(14)
                            .background(palette.text.opacity(0.06), in: .rect(cornerRadius: 14))
                    }
                    DatePicker("Zeitpunkt", selection: $mood.date, in: ...Date.now).font(.body)
                    if !isNew {
                        Button("Eintrag löschen", role: .destructive) { isDeleting = true }.frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, Layout.margin)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(palette.ground)
            .navigationTitle("Wie sieht's innen aus?")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Sichern", systemImage: "checkmark") {
                        mood.note = mood.note.trimmingCharacters(in: .whitespacesAndNewlines)
                        model.save(mood)
                        dismiss()
                    }
                }
            }
            .confirmationDialog("Eintrag löschen?", isPresented: $isDeleting) {
                Button("Löschen", role: .destructive) { model.delete(mood); dismiss() }
            }
        }
        .environment(\.palette, palette)
        .tint(palette.accent)
        .presentationDetents([.large])
        .sensoryFeedback(.success, trigger: model.moods.count)
    }

    private func pad(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(InnerWeather.words(mood)).font(.title2.weight(.semibold)).contentTransition(.opacity)
                .animation(.easeOut(duration: 0.15), value: InnerWeather.words(mood))
            GeometryReader { proxy in
                let size = proxy.size
                ZStack {
                    MoodTile(mood: mood)
                    Circle().fill(Color(light: 0xF7F6F2, dark: 0x111416)).stroke(InnerWeather.color(mood.lightness, .text), lineWidth: 2.5)
                        .frame(width: 30, height: 30)
                        .position(x: 24 + mood.tension * (size.width - 48), y: 24 + (1 - mood.lightness) * (size.height - 48))
                }
                .clipShape(.rect(cornerRadius: 22))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    isWriting = false
                    let apply = {
                        mood.tension = min(max((drag.location.x - 24) / (size.width - 48), 0), 1)
                        mood.lightness = 1 - min(max((drag.location.y - 24) / (size.height - 48), 0), 1)
                    }
                    if hasTouched { apply() } else { withAnimation(.snappy(duration: 0.2)) { apply() }; hasTouched = true }
                }.onEnded { _ in hasTouched = false })
            }
            .frame(height: 250)
            .sensoryFeedback(.selection, trigger: "\(Int(mood.lightness * 5))\(Int(mood.tension * 5))")
            .accessibilityElement()
            .accessibilityLabel("Stimmung")
            .accessibilityValue(InnerWeather.words(mood))
            .accessibilityAdjustableAction { mood.lightness = min(max(mood.lightness + ($0 == .increment ? 0.2 : -0.2), 0), 1) }
            HStack {
                Text("Oben leicht, unten schwer")
                Spacer()
                Text("Links ruhig, rechts unter Strom")
            }
            .font(.caption).foregroundStyle(palette.secondary)
        }
    }
}

/// Body above the waterline, mind as its reflection.
struct MoodView: View {
    let model: AppModel
    let navigator: Navigator
    @State private var edited: Mood?

    var body: some View {
        let palette = Palette[Weather(score: model.day(model.currentKey).score)]
        let days = Dictionary(grouping: model.moods) { DayKey($0.date) }.sorted { $0.key > $1.key }
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    if days.isEmpty { empty(palette) }
                    ForEach(days, id: \.key) { key, moods in
                        MirrorDay(model: model, key: key, moods: moods, open: { navigator.open(key, isCurrent: key == model.currentKey) }) { edited = $0 }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .background(palette.ground)
            .navigationTitle("Stimmung")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Neuer Eintrag", systemImage: "plus") { edited = Mood(lightness: 0.5, tension: 0.4) }
                }
            }
            .sheet(item: $edited) { mood in MoodEditor(model: model, mood: mood, isNew: !model.moods.contains { $0.id == mood.id }) }
            .environment(\.palette, palette)
            .foregroundStyle(palette.text)
        }
    }

    private func empty(_ palette: Palette) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MoodTile(mood: Mood(lightness: 0.7, tension: 0.25)).frame(height: 170)
            VStack(alignment: .leading, spacing: 10) {
                Text("Oben dein Körper, unten dein Kopf.").font(.sentence)
                Text("Halte fest, wie es innen aussieht. Dann siehst du mit der Zeit, wann beides zusammenpasst und wann nicht.")
                    .font(.body).foregroundStyle(palette.secondary)
                Button("Ersten Eintrag machen") { edited = Mood(lightness: 0.5, tension: 0.4) }.buttonStyle(.prominent).padding(.top, 10)
            }
            .padding(.horizontal, Layout.margin).padding(.top, 10)
        }
    }
}

private struct MirrorDay: View {
    let model: AppModel
    var key: DayKey
    var moods: [Mood]
    var open: () -> Void
    var edit: (Mood) -> Void
    @Environment(\.palette) private var palette

    var body: some View {
        let day = model.day(key), scene = model.scene(key), colors = Palette[scene.weather]
        let mean = Mood(lightness: moods.map(\.lightness).reduce(0, +) / Double(moods.count), tension: moods.map(\.tension).reduce(0, +) / Double(moods.count))
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(key.date.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.headline)
                Text(summary(day, mean)).font(.subheadline).foregroundStyle(palette.secondary)
            }
            .padding(.horizontal, Layout.margin)
            Button(action: open) {
                VStack(spacing: 0) {
                    ZStack {
                        LinearGradient(colors: [colors.top, colors.horizon], startPoint: .top, endPoint: .bottom)
                        Profile.smooth(scene.isMeasured ? scene.front.heights : Terrain.swell(1, height: 0.4).heights).shape(band: 58, base: 0).fill(colors.ridges[2])
                    }
                    .frame(height: 84)
                    ZStack {
                        LinearGradient(colors: [InnerWeather.color(mean.lightness, .horizon), InnerWeather.color(mean.lightness, .top)], startPoint: .top, endPoint: .bottom)
                        Profile.smooth(InnerWeather.terrain(mean)).shape(band: 58, base: 0).fill(InnerWeather.color(mean.lightness, .ridge))
                            .scaleEffect(y: -1)
                    }
                    .frame(height: 84)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.quiet)
            .accessibilityLabel("Tag öffnen")
            VStack(spacing: 0) {
                ForEach(moods.sorted { $0.date < $1.date }) { mood in
                    Button { edit(mood) } label: { MoodLine(mood: mood) }.buttonStyle(.quiet)
                    if mood.id != moods.max(by: { $0.date < $1.date })?.id { Hairline() }
                }
            }
            .padding(.horizontal, Layout.margin)
        }
    }

    private func summary(_ day: Day, _ mood: Mood) -> String {
        guard let score = day.score else { return InnerWeather.words(mood) }
        let isLight = mood.lightness >= 0.5
        return switch (Weather(score: score), isLight) {
        case (.clear, true): String(localized: "Körper erholt, Kopf auch.")
        case (.clear, false): String(localized: "Körper erholt, Kopf nicht.")
        case (.overcast, true): String(localized: "Körper müde, Kopf leicht.")
        case (.overcast, false): String(localized: "Beide brauchten Ruhe.")
        case (_, true): String(localized: "Körper so lala, Kopf leicht.")
        case (_, false): String(localized: "Körper so lala, Kopf schwer.")
        }
    }
}
