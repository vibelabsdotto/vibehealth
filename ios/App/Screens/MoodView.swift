import SwiftUI

extension Mood {
    var words: String {
        let light: String = switch lightness {
        case ..<0.2: String(localized: "Schwer")
        case ..<0.4: String(localized: "Gedrückt")
        case ..<0.6: String(localized: "Okay")
        case ..<0.8: String(localized: "Gut")
        default: String(localized: "Leicht")
        }
        let tense: String = switch tension {
        case ..<0.34: String(localized: "ruhig")
        case ..<0.67: String(localized: "wach")
        default: String(localized: "unter Strom")
        }
        return String(localized: "\(light) und \(tense)")
    }
}

// MARK: Dots

/// A field of dots that swell around a point. Up is light, right is wired.
struct DotField: View {
    var x: Double
    var y: Double
    var columns = 13
    var rows = 11
    /// A handle on the exact spot, for the field that can be dragged.
    var hasHandle = false

    var body: some View {
        Canvas { context, size in
            let step = CGSize(width: size.width / CGFloat(columns), height: size.height / CGFloat(rows)), unit = min(step.width, step.height)
            let spot = CGPoint(x: x * size.width, y: (1 - y) * size.height)
            for row in 0..<rows {
                for column in 0..<columns {
                    let center = CGPoint(x: (CGFloat(column) + 0.5) * step.width, y: (CGFloat(row) + 0.5) * step.height)
                    let distance = hypot(center.x - spot.x, center.y - spot.y) / unit
                    let near = exp(-distance * distance / 3.2)
                    let radius = unit * (0.075 + 0.34 * near)
                    context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)),
                                 with: .color(.ink.opacity(hasHandle ? 0.2 + 0.28 * near : 0.22 + 0.78 * near)))
                }
            }
            if hasHandle {
                let circle = { (radius: CGFloat) in Path(ellipseIn: CGRect(x: spot.x - radius, y: spot.y - radius, width: 2 * radius, height: 2 * radius)) }
                context.fill(circle(17), with: .color(Color(hex: 0x161616)))
                context.stroke(circle(15), with: .color(.ink), lineWidth: 2)
                context.fill(circle(9), with: .color(.ink))
            }
        }
    }
}

/// The same field in small, for lists.
struct MoodGlyph: View {
    var mood: Mood
    var body: some View {
        DotField(x: 0.1 + 0.8 * mood.tension, y: 0.1 + 0.8 * mood.lightness, columns: 5, rows: 5).frame(width: 40, height: 40).accessibilityHidden(true)
    }
}

// MARK: Today

struct CheckIn: View {
    let model: AppModel
    let key: DayKey
    @State private var edited: Mood?

    var body: some View {
        let moods = model.moods(on: key)
        Block {
            Text("Stimmung").font(.headline).padding(.bottom, moods.isEmpty ? 0 : 4)
            Rows {
                ForEach(moods) { mood in Button { edited = mood } label: { MoodLine(mood: mood) }.buttonStyle(.quiet) }
                Button { edited = Mood(date: moment, lightness: 0.5, tension: 0.5) } label: {
                    HStack {
                        Text(moods.isEmpty ? "Wie geht's dir?" : "Noch einen Eintrag").font(.body).foregroundStyle(Color.muted)
                        Spacer()
                        Image(systemName: "plus").font(.body.weight(.semibold))
                            .frame(width: 36, height: 36).background(Color.track, in: .circle)
                    }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }
                .buttonStyle(.quiet)
            }
        }
        .sheet(item: $edited) { mood in MoodEditor(model: model, mood: mood, isNew: !moods.contains { $0.id == mood.id }) }
    }

    /// For a day in the past the entry goes to its evening.
    private var moment: Date { key == model.currentKey ? .now : key.date.addingTimeInterval(20 * 3600) }
}

private struct MoodLine: View {
    var mood: Mood
    var body: some View {
        HStack(spacing: 12) {
            MoodGlyph(mood: mood)
            VStack(alignment: .leading, spacing: 2) {
                Text(mood.words).font(.body.weight(.medium))
                if !mood.note.isEmpty { Text(mood.note).font(.subheadline).foregroundStyle(Color.muted).lineLimit(3).multilineTextAlignment(.leading) }
            }
            Spacer(minLength: 8)
            Text(mood.date.formatted(date: .omitted, time: .shortened)).font(.footnote).monospacedDigit().foregroundStyle(Color.muted)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: Editor

struct MoodEditor: View {
    let model: AppModel
    @State var mood: Mood
    var isNew: Bool
    @State private var isTouching = false
    @State private var isDeleting = false
    @FocusState private var isWriting: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(mood.words).font(.title.weight(.bold)).contentTransition(.opacity).animation(.easeOut(duration: 0.15), value: mood.words)
                        Text("Zieh den Punkt dorthin, wo du gerade bist.").font(.subheadline).foregroundStyle(Color.muted)
                    }
                    pad
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Notiz").font(.cardTitle).foregroundStyle(Color.muted)
                        TextField("Was war los?", text: $mood.note, axis: .vertical)
                            .font(.body).lineLimit(3...8).focused($isWriting)
                            .padding(14).background(Color.card, in: .rect(cornerRadius: 14))
                    }
                    DatePicker("Zeitpunkt", selection: $mood.date, in: ...Date.now).font(.body)
                    if !isNew { Button("Eintrag löschen", role: .destructive) { isDeleting = true }.frame(minHeight: 44) }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.paper)
            .foregroundStyle(Color.ink)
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
        .tint(Color.ink)
        .presentationDetents([.large])
        .sensoryFeedback(.success, trigger: model.moods.count)
    }

    private var pad: some View {
        VStack(spacing: 8) {
            Text("Leicht").font(.label).foregroundStyle(Color.muted)
            HStack(spacing: 8) {
                edge("Ruhig", turn: -90)
                GeometryReader { proxy in
                    let size = proxy.size
                    DotFieldMotion(x: mood.tension, y: mood.lightness)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            isWriting = false
                            let apply = {
                                mood.tension = min(max(drag.location.x / size.width, 0.04), 0.96)
                                mood.lightness = 1 - min(max(drag.location.y / size.height, 0.04), 0.96)
                            }
                            if isTouching { apply() } else { withAnimation(.snappy(duration: 0.22)) { apply() }; isTouching = true }
                        }.onEnded { _ in isTouching = false })
                }
                .aspectRatio(13 / 11, contentMode: .fit)
                edge("Unter Strom", turn: 90)
            }
            Text("Schwer").font(.label).foregroundStyle(Color.muted)
        }
        .padding(.vertical, 14).padding(.horizontal, 8)
        .background(Color.card, in: .rect(cornerRadius: Layout.radius))
        .sensoryFeedback(.selection, trigger: "\(Int(mood.lightness * 11))\(Int(mood.tension * 13))")
        .accessibilityElement()
        .accessibilityLabel("Stimmung")
        .accessibilityValue(mood.words)
        .accessibilityAdjustableAction { mood.lightness = min(max(mood.lightness + ($0 == .increment ? 0.2 : -0.2), 0), 1) }
    }

    private func edge(_ text: LocalizedStringKey, turn: Double) -> some View {
        Text(text).font(.label).foregroundStyle(Color.muted).fixedSize().rotationEffect(.degrees(turn)).frame(width: 16)
    }
}

/// Lets the swelling travel when the point jumps.
private struct DotFieldMotion: View, Animatable {
    var x: Double
    var y: Double
    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(x, y) }
        set { x = newValue.first; y = newValue.second }
    }
    var body: some View { DotField(x: x, y: y, hasHandle: true) }
}

// MARK: Tab

struct MoodView: View {
    let model: AppModel
    let navigator: Navigator
    @State private var edited: Mood?

    var body: some View {
        let days = Dictionary(grouping: model.moods) { DayKey($0.date) }.sorted { $0.key > $1.key }
        let level = Level(model.day(model.currentKey).score)
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Layout.gap) {
                    if days.isEmpty { empty } else { comparison(days) }
                    ForEach(days, id: \.key) { key, moods in day(key, moods) }
                }
                .padding(.horizontal, Layout.margin).padding(.top, 6).padding(.bottom, 32)
                .background(alignment: .top) { Aura(level: level, amount: 0.1, isMoving: false).opacity(0.7).frame(height: 420).padding(.top, -220) }
            }
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .navigationTitle("Stimmung")
            .subtitle(isSample: model.source == .sample)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Neuer Eintrag", systemImage: "plus") { edited = Mood(lightness: 0.5, tension: 0.5) }.foregroundStyle(Color.ink)
                }
            }
            .sheet(item: $edited) { mood in MoodEditor(model: model, mood: mood, isNew: !model.moods.contains { $0.id == mood.id }) }
        }
        .environment(\.level, level)
    }

    private var empty: some View {
        Card {
            DotField(x: 0.62, y: 0.7).aspectRatio(13 / 8, contentMode: .fit).padding(.bottom, 14).accessibilityHidden(true)
            Text("Wie geht's dir?").font(.title2.weight(.bold))
            Text("Halt fest, wie du dich fühlst, dazu ein Satz, wenn du magst. Mit der Zeit siehst du, wie deine Stimmung mit deiner Erholung zusammenhängt.")
                .font(.subheadline).foregroundStyle(Color.muted).padding(.top, 4)
            Button("Ersten Eintrag machen") { edited = Mood(lightness: 0.5, tension: 0.5) }.buttonStyle(.prominent).padding(.top, 16)
        }
    }

    /// Mood on green, yellow and red days. Only shown when there is enough to compare.
    @ViewBuilder private func comparison(_ days: [(key: DayKey, value: [Mood])]) -> some View {
        let pairs = days.compactMap { key, moods in
            model.day(key).score.map { (score: $0, lightness: moods.map(\.lightness).reduce(0, +) / Double(moods.count)) }
        }
        let groups: [(level: Level, title: LocalizedStringKey, values: [Double])] = [
            (.dialedIn, "Grüne Tage", pairs.filter { $0.score >= 67 }.map(\.lightness)),
            (.steady, "Gelbe Tage", pairs.filter { (34..<67).contains($0.score) }.map(\.lightness)),
            (.recharge, "Rote Tage", pairs.filter { $0.score < 34 }.map(\.lightness)),
        ].filter { $0.2.count >= 3 }
        if groups.count > 1 {
            Card {
                Text("Stimmung nach Erholung").font(.headline).padding(.bottom, 4)
                Rows {
                    ForEach(groups, id: \.level) { group in
                        let mean = group.values.reduce(0, +) / Double(group.values.count)
                        VStack(spacing: 8) {
                            HStack {
                                Circle().fill(group.level.tint).frame(width: 7, height: 7)
                                Text(group.title).font(.body)
                                Text("\(group.values.count)").font(.footnote).monospacedDigit().foregroundStyle(Color.muted)
                                Spacer()
                                Text("\(Int((mean * 100).rounded()))").font(.rowNumber)
                            }
                            Meter(value: mean)
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                    }
                }
                Text("0 ist schwer, 100 ist leicht.").font(.footnote).foregroundStyle(Color.muted).padding(.top, 4)
            }
        }
    }

    private func day(_ key: DayKey, _ moods: [Mood]) -> some View {
        let score = model.day(key).score
        return Card {
            Button { navigator.open(key, isCurrent: key == model.currentKey) } label: {
                HStack {
                    Text(key.date.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.headline)
                    Spacer()
                    if let score {
                        Circle().fill(Level(score).tint).frame(width: 7, height: 7)
                        Text("\(score) %").font(.subheadline.weight(.medium)).monospacedDigit()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.quiet)
            .accessibilityHint("Öffnet den Tag")
            Rows {
                ForEach(moods.sorted { $0.date < $1.date }) { mood in Button { edited = mood } label: { MoodLine(mood: mood) }.buttonStyle(.quiet) }
            }
            .padding(.top, 6)
        }
    }
}
