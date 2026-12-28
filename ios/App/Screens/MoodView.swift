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
        // In the middle there is nothing to add.
        return switch tension {
        case ..<0.34: String(localized: "\(light) und ruhig")
        case ..<0.67: light
        default: String(localized: "\(light) und unter Strom")
        }
    }
}

nonisolated extension Mood {
    /// The mood of a day with several entries. Face and words both come from here.
    static func mean(_ moods: [Mood]) -> Mood? {
        guard var mean = moods.last else { return nil }
        mean.lightness = moods.map(\.lightness).reduce(0, +) / Double(moods.count)
        mean.tension = moods.map(\.tension).reduce(0, +) / Double(moods.count)
        return mean
    }
}

extension AppModel {
    func creature(_ key: DayKey) -> Creature { Creature(day: day(key), moods: moods(on: key)) }
}

// MARK: Today

/// The being of the day. It sleeps until you have written something.
struct CreatureCard: View {
    let model: AppModel
    let key: DayKey
    @State private var edited: Mood?
    @State private var isOpen = false

    var body: some View {
        let moods = model.moods(on: key), isToday = key == model.currentKey
        Card {
            Button { if moods.isEmpty { write() } else { isOpen = true } } label: {
                HStack(spacing: 10) {
                    Group {
                        if moods.isEmpty { Pearl(creature: model.creature(key)) } else { CreatureView(creature: model.creature(key)) }
                    }
                    .frame(width: 124, height: 124).padding(.vertical, -8).padding(.leading, -12)
                    VStack(alignment: .leading, spacing: 3) {
                        if let mood = Mood.mean(moods) {
                            Text(isToday ? "Dein Vibe von heute" : "Dein Vibe").font(.footnote.weight(.medium)).foregroundStyle(Color.muted)
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(mood.words).font(.headline)
                                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Color.muted)
                            }
                            if let thing = moods.flatMap(\.gratitude).first { Gratitude(text: thing).lineLimit(2).padding(.top, 3) }
                        } else {
                            Text(isToday ? "Wie geht's dir?" : "Wie ging's dir?").font(.headline)
                            Text("Aus deinem Tag entsteht dein Vibe.").font(.subheadline).foregroundStyle(Color.muted)
                            Text("Eintragen").font(.subheadline.weight(.semibold)).foregroundStyle(Color.paper)
                                .padding(.horizontal, 16).frame(minHeight: 36).background(Color.ink, in: .capsule).padding(.top, 8)
                        }
                    }
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .padding(.trailing, moods.isEmpty ? 0 : 40)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.quiet)
            .accessibilityElement(children: .combine)
            .accessibilityHint(moods.isEmpty ? "Öffnet einen neuen Eintrag" : "Zeigt, was du eingetragen hast")
            .overlay(alignment: .trailing) {
                if !moods.isEmpty {
                    Button(action: write) {
                        Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 40, height: 40).background(Color.track, in: .circle).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.quiet).accessibilityLabel("Noch ein Eintrag")
                }
            }
        }
        .sheet(item: $edited) { mood in JournalEditor(model: model, mood: mood, isNew: true) }
        .sheet(isPresented: $isOpen) { CreatureSheet(model: model, key: key) }
    }

    private func write() { edited = .new(on: key, model: model) }
}

/// Something you are grateful for, with its light.
private struct Gratitude: View {
    var text: String
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            LightDot().alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
            Text(text).multilineTextAlignment(.leading)
        }
        .font(.subheadline)
    }
}

extension Mood {
    /// For a day in the past the entry goes to its evening.
    static func new(on key: DayKey, model: AppModel) -> Mood {
        Mood(date: key == model.currentKey ? .now : key.date.addingTimeInterval(20 * 3600), lightness: 0.6, tension: 0.4)
    }
}

// MARK: What is behind a creature

struct CreatureSheet: View {
    let model: AppModel
    let key: DayKey
    @State private var edited: Mood?
    @State private var turn = CGPoint.zero
    @State private var hop = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let day = model.day(key), moods = model.moods(on: key).sorted { $0.date < $1.date }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.gap) {
                    creature.frame(maxWidth: .infinity)
                    Text(Mood.mean(moods)?.words ?? String(localized: "Noch kein Vibe")).font(.title.weight(.bold)).frame(maxWidth: .infinity).padding(.top, -30).padding(.bottom, 12)
                    ForEach(moods) { mood in Button { edited = mood } label: { EntryCard(mood: mood, isOnly: moods.count == 1) }.buttonStyle(.quiet) }
                    if moods.isEmpty { Button("Wie ging's dir?") { edited = .new(on: key, model: model) }.buttonStyle(.prominent).padding(.vertical, 6) }
                    SectionTitle("Woraus er besteht")
                    Card { Rows { ForEach(Ingredient.all(day, moods: moods)) { IngredientRow(ingredient: $0) } } }
                }
                .padding(.horizontal, Layout.margin).padding(.bottom, 32)
            }
            .background(Color.paper)
            .navigationTitle(key.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
            .toolbarTitleDisplayMode(.inline)
            .subtitle(isSample: model.source == .sample)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Schließen", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) { Button("Noch ein Eintrag", systemImage: "plus") { edited = .new(on: key, model: model) } }
            }
            .sheet(item: $edited) { mood in JournalEditor(model: model, mood: mood, isNew: !moods.contains { $0.id == mood.id }) }
        }
        .foregroundStyle(Color.ink).tint(Color.ink)
    }

    /// Looks at the finger and hops when tapped.
    private var creature: some View {
        Group {
            if model.moods(on: key).isEmpty { Pearl(creature: model.creature(key)) } else { CreatureView(creature: model.creature(key), turn: turn) }
        }
        .frame(width: 290, height: 290).padding(.top, -10)
            .keyframeAnimator(initialValue: 0.0, trigger: hop) { view, height in view.offset(y: -height).scaleEffect(x: 1 - height / 700, y: 1 + height / 500, anchor: .bottom) } keyframes: { _ in
                SpringKeyframe(34, duration: 0.18, spring: .snappy)
                SpringKeyframe(0, duration: 0.55, spring: .bouncy(duration: 0.4, extraBounce: 0.15))
            }
            .contentShape(Circle())
            .onTapGesture { hop += 1 }
            .gesture(DragGesture(minimumDistance: 6).onChanged { drag in
                withAnimation(.snappy(duration: 0.2)) { turn = CGPoint(x: min(max(drag.location.x / 145 - 1, -1), 1), y: min(max(1 - drag.location.y / 145, -1), 1)) }
            }.onEnded { _ in withAnimation(.spring(duration: 0.6)) { turn = .zero } })
            .sensoryFeedback(.impact(flexibility: .soft), trigger: hop)
    }
}

/// One entry as it was written.
private struct EntryCard: View {
    var mood: Mood
    /// Then its words already stand above.
    var isOnly: Bool
    var body: some View {
        let time = mood.date.formatted(date: .omitted, time: .shortened)
        Card {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if !isOnly { Text(mood.words).font(.headline) }
                Text(isOnly ? String(localized: "Um \(time)") : time).font(.footnote).monospacedDigit().foregroundStyle(Color.muted)
                Spacer()
                Text("Bearbeiten").font(.footnote.weight(.semibold))
            }
            if !mood.gratitude.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Dankbar für").font(.cardTitle).foregroundStyle(Color.muted)
                    ForEach(Array(mood.gratitude.enumerated()), id: \.offset) { _, thing in Gratitude(text: thing).font(.body) }
                }
                .padding(.top, 12)
            }
            if !mood.note.isEmpty {
                Text("Notiz").font(.cardTitle).foregroundStyle(Color.muted).padding(.top, 14)
                Text(mood.note).font(.body).multilineTextAlignment(.leading).padding(.top, 4)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Öffnet den Eintrag")
    }
}

/// The light that circles the creature for each thing you are grateful for.
private struct LightDot: View {
    static let tint = Color(hex: 0xFFECBC)
    var body: some View { Circle().fill(Self.tint).frame(width: 6, height: 6).shadow(color: Self.tint.opacity(0.7), radius: 3) }
}

/// What a trait of the creature stands for.
struct Ingredient: Identifiable {
    var trait: LocalizedStringKey
    var source: String
    var value: String
    var tint: Color
    var id: String { source }

    static func all(_ day: Day, moods: [Mood]) -> [Ingredient] {
        let thanks = moods.reduce(0) { $0 + $1.gratitude.count }
        var parts: [Ingredient] = []
        if let score = day.score { parts.append(Ingredient(trait: "Farbe", source: String(localized: "Erholung"), value: Metric.recovery.full(Double(score)), tint: Level(score).tint)) }
        if let sleep = day.sleepPerformance { parts.append(Ingredient(trait: "Augen", source: String(localized: "Schlaf"), value: Metric.performance.full(sleep), tint: Stage.light.tint)) }
        if let stress = day.stress { parts.append(Ingredient(trait: "Rand", source: String(localized: "Stress"), value: Words.number(stress, digits: 1), tint: Stress.Zone(stress).tint)) }
        if let strain = day.strain { parts.append(Ingredient(trait: "Größe", source: String(localized: "Belastung"), value: Words.number(strain, digits: 1), tint: .ink)) }
        if let mood = Mood.mean(moods) { parts.append(Ingredient(trait: "Gesicht", source: moods.count > 1 ? String(localized: "Stimmung, Mittel aus \(moods.count) Einträgen") : String(localized: "Stimmung"), value: mood.words, tint: Color(hex: 0xFF9EA8))) }
        if thanks > 0 { parts.append(Ingredient(trait: "Lichter", source: String(localized: "Dankbarkeit"), value: "\(min(thanks, 3))", tint: LightDot.tint)) }
        return parts
    }
}

private struct IngredientRow: View {
    var ingredient: Ingredient
    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(ingredient.tint).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 2) {
                Text(ingredient.trait).font(.body)
                Text(ingredient.source).font(.footnote).foregroundStyle(Color.muted)
            }
            Spacer(minLength: 8)
            Text(ingredient.value).font(.rowNumber).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Editor

struct JournalEditor: View {
    let model: AppModel
    @State var mood: Mood
    var isNew: Bool
    @State private var thanks = ["", "", ""]
    @State private var isTouching = false
    @State private var isDeleting = false
    @State private var isFinished = false
    /// Where the pearl is on the screen.
    @State private var pearl = CGPoint.zero
    @FocusState private var focus: Int?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack { form.background(Color.paper) }
            // Lies above the form, so the pearl stays exactly where it was let go.
            .overlay { if isFinished { CreatureMoment(model: model, mood: mood, origin: pearl) { dismiss() }.transition(.identity) } }
            .foregroundStyle(Color.ink)
            .tint(Color.ink)
        .presentationDetents([.large])
        .interactiveDismissDisabled(isNew && !isFinished && (!mood.note.isEmpty || !filled.isEmpty))
        .onAppear { for (index, thing) in mood.gratitude.prefix(3).enumerated() { thanks[index] = thing } }
    }

    private var filled: [String] { thanks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty } }

    private var form: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(mood.words).font(.title.weight(.bold)).contentTransition(.opacity).animation(.easeOut(duration: 0.15), value: mood.words)
                        Text("Zieh die Perle dorthin, wo du gerade bist.").font(.subheadline).foregroundStyle(Color.muted)
                    }
                    pad
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Wofür bist du dankbar?").font(.headline)
                        VStack(spacing: 0) {
                            ForEach(0..<3) { index in
                                HStack(spacing: 14) {
                                    let isWritten = !thanks[index].trimmingCharacters(in: .whitespaces).isEmpty
                                    ZStack {
                                        if isWritten { LightDot().transition(.scale(scale: 0.2).combined(with: .opacity)) } else {
                                            Text("\(index + 1)").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Color.faint).transition(.opacity)
                                        }
                                    }
                                    .frame(width: 10).animation(.spring(duration: 0.35), value: isWritten)
                                    TextField("", text: $thanks[index], prompt: Text([LocalizedStringKey("Etwas Großes oder Kleines"), "Ein Mensch", "Ein Moment"][index]).foregroundStyle(Color(hex: 0x93939B)))
                                        .font(.body).focused($focus, equals: index).submitLabel(index < 2 ? .next : .done)
                                        .onSubmit { focus = index < 2 ? index + 1 : nil }
                                        .frame(minHeight: 52)
                                }
                                .padding(.horizontal, 16).contentShape(Rectangle()).onTapGesture { focus = index }
                                if index < 2 { Hairline().padding(.leading, 40) }
                            }
                        }
                        .background(Color.card, in: .rect(cornerRadius: 16))
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Was sonst noch war").font(.headline)
                        TextField("", text: $mood.note, prompt: Text("Schreib einfach drauflos").foregroundStyle(Color(hex: 0x93939B)), axis: .vertical)
                            .font(.body).lineLimit(4...12).focused($focus, equals: 3)
                            .padding(16).background(Color.card, in: .rect(cornerRadius: 16))
                    }
                    .id("note")
                    DatePicker("Zeitpunkt", selection: $mood.date, in: ...Date.now).font(.body)
                    if !isNew { Button("Eintrag löschen", role: .destructive) { isDeleting = true }.frame(minHeight: 44) }
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: focus) { if focus == 3 { withAnimation { reader.scrollTo("note", anchor: .center) } } }
        }
        .toolbarTitleDisplayMode(.inline)
        .subtitle(isSample: model.source == .sample)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Abbrechen", systemImage: "xmark") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Sichern", systemImage: "checkmark", action: save) }
        }
        .confirmationDialog("Eintrag löschen?", isPresented: $isDeleting) {
            Button("Löschen", role: .destructive) { model.delete(mood); dismiss() }
        }
    }

    private func save() {
        focus = nil
        mood.note = mood.note.trimmingCharacters(in: .whitespacesAndNewlines)
        mood.gratitude = filled
        model.save(mood)
        if isNew { isFinished = true } else { dismiss() }
    }

    private var pad: some View {
        VStack(spacing: 6) {
            Direction(name: "Leicht", symbol: "arrow.up")
            GeometryReader { proxy in
                let size = proxy.size
                ZStack(alignment: .topLeading) {
                    DotField(x: mood.tension, y: mood.lightness, tint: Level(model.day(DayKey(mood.date)).score).tint, pull: isFinished ? 1 : 0)
                        .animation(.easeOut(duration: 0.24), value: isFinished)
                    HStack {
                        Direction(name: "Ruhig", symbol: "arrow.left").padding(.trailing, 8).padding(.vertical, 6).background(Color.card).background(Color.paper)
                        Spacer()
                        Direction(name: "Unter Strom", symbol: "arrow.right", isAfter: true).padding(.leading, 8).padding(.vertical, 6).background(Color.card).background(Color.paper)
                    }
                    .frame(maxHeight: .infinity)
                    // What it will become stays a surprise until the end.
                    Pearl(creature: model.creature(DayKey(mood.date)))
                        .frame(width: 104, height: 104).scaleEffect(isTouching ? 1.18 : 1).animation(.spring(duration: 0.3, bounce: 0.4), value: isTouching)
                        .opacity(isFinished ? 0 : 1)
                        .contentShape(Circle())
                        .onGeometryChange(for: CGPoint.self) { CGPoint(x: $0.frame(in: .global).midX, y: $0.frame(in: .global).midY) } action: { if !isFinished { pearl = $0 } }
                        // Only the pearl itself is dragged. A finger next to it scrolls the page.
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("pad")).onChanged { drag in
                            focus = nil
                            if isTouching { move(to: drag.location, in: size) } else { withAnimation(.snappy(duration: 0.22)) { move(to: drag.location, in: size) }; isTouching = true }
                        }.onEnded { _ in isTouching = false })
                        .position(x: 62 + mood.tension * (size.width - 124), y: 62 + (1 - mood.lightness) * (size.height - 124))
                }
                .coordinateSpace(.named("pad"))
                .contentShape(Rectangle())
                .onTapGesture { spot in
                    focus = nil
                    withAnimation(.spring(duration: 0.4, bounce: 0.25)) { move(to: spot, in: size) }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            Direction(name: "Schwer", symbol: "arrow.down")
        }
        .padding(14)
        .background(Color.card, in: .rect(cornerRadius: Layout.radius))
        .sensoryFeedback(.selection, trigger: "\(Int(mood.lightness * 10))\(Int(mood.tension * 10))")
        .accessibilityElement()
        .accessibilityLabel("Stimmung")
        .accessibilityValue(mood.words)
        .accessibilityAdjustableAction { mood.lightness = min(max(mood.lightness + ($0 == .increment ? 0.2 : -0.2), 0), 1) }
    }

    private func move(to spot: CGPoint, in size: CGSize) {
        mood.tension = min(max((spot.x - 62) / (size.width - 124), 0), 1)
        mood.lightness = 1 - min(max((spot.y - 62) / (size.height - 124), 0), 1)
    }
}

/// Where the field leads to.
private struct Direction: View {
    var name: LocalizedStringKey
    var symbol: String
    var isAfter = false
    var body: some View {
        HStack(spacing: 4) {
            if !isAfter { Image(systemName: symbol).imageScale(.small) }
            Text(name)
            if isAfter { Image(systemName: symbol).imageScale(.small) }
        }
        .font(.footnote.weight(.medium)).foregroundStyle(Color.muted).lineLimit(1).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// Dots that swell around the pearl. Up is light, right is wired.
struct DotField: View, Animatable {
    var x: Double
    var y: Double
    var tint = Color.ink
    /// 1 when the dots lean towards the pearl.
    var pull = 0.0
    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, Double> {
        get { AnimatablePair(AnimatablePair(x, y), pull) }
        set { x = newValue.first.first; y = newValue.first.second; pull = newValue.second }
    }

    var body: some View {
        Canvas { context, size in
            let count = 13, step = size.width / CGFloat(count), rows = Int(size.height / step)
            let spot = CGPoint(x: 62 + x * (size.width - 124), y: 62 + (1 - y) * (size.height - 124))
            for row in 0..<rows {
                for column in 0..<count {
                    var center = CGPoint(x: (CGFloat(column) + 0.5) * step, y: (CGFloat(row) + 0.5) * step)
                    let distance = hypot(center.x - spot.x, center.y - spot.y) / step, near = exp(-distance * distance / 14)
                    let lean = pull * 16 / max(distance * step, 16)
                    center = CGPoint(x: center.x + (spot.x - center.x) * lean, y: center.y + (spot.y - center.y) * lean)
                    let radius = step * (0.07 + 0.15 * near)
                    context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)),
                                 with: .color(near > 0.02 ? tint.mix(with: .white, by: 1 - near).opacity(0.2 + 0.5 * near) : .white.opacity(0.2)))
                }
            }
        }
    }
}

/// Everything the day left behind flows together. Then it looks where you let it go, and at you.
private struct CreatureMoment: View {
    let model: AppModel
    var mood: Mood
    /// Where the pearl was let go on the screen.
    var origin: CGPoint
    var done: () -> Void
    @State private var assembly = 0.0
    /// 1 where the pearl was let go, 0 in the middle.
    @State private var distance = 1.0
    @State private var isDark = false
    @State private var isWhole = false
    @State private var isNamed = false
    @State private var isSkipped = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let key = DayKey(mood.date)
        GeometryReader { proxy in
            let frame = proxy.frame(in: .global), center = CGPoint(x: frame.width / 2, y: frame.height * 0.40)
            let away = CGPoint(x: origin.x - frame.minX - center.x, y: origin.y - frame.minY - center.y), length = max(hypot(away.x, away.y), 1)
            Color.paper.opacity(isDark ? 1 : 0).ignoresSafeArea()
            CreatureView(creature: model.creature(key), turn: assembly == 0 ? CGPoint(x: away.x / length, y: -away.y / length) : .zero, assembly: isSkipped ? 1 : assembly)
                .id(isSkipped).transition(.opacity)
                .frame(width: Pearl.stage, height: Pearl.stage)
                .position(x: center.x + away.x * distance, y: center.y + away.y * distance)
            VStack(spacing: 6) {
                Text("Das ist dein Vibe.").font(.title.weight(.bold))
                Text("\(key.date.formatted(.dateTime.weekday(.wide))) · \(Mood.mean(model.moods(on: key))?.words ?? mood.words)").font(.subheadline).foregroundStyle(Color.muted)
            }
            .multilineTextAlignment(.center).frame(width: frame.width).opacity(isNamed ? 1 : 0).offset(y: center.y + 142 + (isNamed ? 0 : 6))
            VStack {
                Spacer()
                Button("Fertig", action: done).buttonStyle(.prominent).opacity(isWhole ? 1 : 0).disabled(!isWhole)
            }
            .padding(.horizontal, 24).padding(.bottom, 12)
        }
        .ignoresSafeArea(.keyboard)
        .contentShape(Rectangle())
        // Whoever is in a hurry sees it at once.
        .onTapGesture { if !isWhole { withAnimation(.easeOut(duration: 0.2)) { (isSkipped, isNamed, isWhole, distance) = (true, true, true, 0) } } }
        .accessibilityAction { done() }
        .task { await play(length: model.moods(on: key).count > 1 ? 1.1 : 2.1) }
    }

    /// The first time of a day it takes its time, afterwards it is quick. The shares are those of the shader, see `impact` and `wake`.
    private func play(length: Double) async {
        // The dots lean towards the pearl before the field goes dark.
        withAnimation(.easeOut(duration: 0.26).delay(0.08)) { isDark = true }
        guard !reduceMotion else {
            distance = 0
            withAnimation(.easeOut(duration: 0.3)) { (isSkipped, isNamed, isWhole) = (true, true, true) }
            return
        }
        withAnimation(.timingCurve(0.30, 0.12, 0.20, 1, duration: 0.46).delay(0.08)) { distance = 0 }
        try? await Task.sleep(for: .milliseconds(260))
        withAnimation(.linear(duration: length)) { assembly = 1 }
        try? await Task.sleep(for: .seconds(0.41 * length))
        guard !isSkipped else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.65)
        try? await Task.sleep(for: .seconds(0.26 * length))
        guard !isSkipped else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.2)
        try? await Task.sleep(for: .seconds(0.30 * length))
        withAnimation(.easeOut(duration: 0.3)) { isNamed = true }
        try? await Task.sleep(for: .milliseconds(180))
        withAnimation(.easeOut(duration: 0.22)) { isWhole = true }
    }
}

// MARK: Tab

/// All creatures of a month, then what was written.
struct JournalView: View {
    let model: AppModel
    let navigator: Navigator
    @State private var edited: Mood?
    @State private var opened: DayKey?
    @State private var month = Date.now

    var body: some View {
        let days = Dictionary(grouping: model.moods) { DayKey($0.date) }.sorted { $0.key > $1.key }
        let level = Level(model.day(model.currentKey).score)
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Layout.gap) {
                    if days.isEmpty { empty } else {
                        collection(Set(days.map(\.key)))
                        comparison(days)
                        SectionTitle("Einträge")
                        ForEach(days, id: \.key) { key, moods in Button { opened = key } label: { DayEntry(model: model, key: key, moods: moods) }.buttonStyle(.quiet) }
                    }
                }
                .padding(.horizontal, Layout.margin).padding(.top, 6).padding(.bottom, 32)
                .background(alignment: .top) { Aura(level: level, amount: 0.1, isMoving: false).opacity(0.7).frame(height: 420).padding(.top, -220) }
            }
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .navigationTitle("Journal")
            .subtitle(isSample: model.source == .sample)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Neuer Eintrag", systemImage: "plus") { edited = .new(on: model.currentKey, model: model) }.foregroundStyle(Color.ink)
                }
            }
            .sheet(item: $edited) { mood in JournalEditor(model: model, mood: mood, isNew: true) }
            .sheet(item: $opened) { key in CreatureSheet(model: model, key: key) }
        }
        .environment(\.level, level)
    }

    private var empty: some View {
        Card {
            CreatureView(creature: .example).frame(height: 230).frame(maxWidth: .infinity)
            Text("Jeder Tag hat seinen Vibe").font(.title2.weight(.bold))
            Text("Erholung, Schlaf, Stress und Belastung geben ihm Farbe und Form. Deine Stimmung gibt ihm ein Gesicht, und für alles, wofür du dankbar bist, bekommt er ein Licht.")
                .font(.subheadline).foregroundStyle(Color.muted).padding(.top, 4)
            Button("Vibe von heute erstellen") { edited = .new(on: model.currentKey, model: model) }.buttonStyle(.prominent).padding(.top, 16)
        }
    }

    // MARK: Month

    private func collection(_ written: Set<DayKey>) -> some View {
        let calendar = Calendar.current, interval = calendar.dateInterval(of: .month, for: month) ?? DateInterval()
        let count = calendar.dateComponents([.day], from: interval.start, to: interval.end).day ?? 30
        let lead = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        let first = DayKey(interval.start), isNewest = calendar.isDate(month, equalTo: .now, toGranularity: .month)
        return Card {
            HStack {
                Text(month.formatted(.dateTime.month(.wide).year())).font(.headline).contentTransition(.opacity)
                Spacer()
                step("chevron.left", -1, "Voriger Monat")
                step("chevron.right", 1, "Nächster Monat").disabled(isNewest).opacity(isNewest ? 0.3 : 1)
            }
            .padding(.vertical, -8)
            HStack(spacing: 2) {
                ForEach(0..<7, id: \.self) { column in
                    Text(calendar.shortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + column) % 7]).font(.label).foregroundStyle(Color.muted).frame(maxWidth: .infinity)
                }
            }
            .padding(.top, 10).accessibilityHidden(true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 6) {
                ForEach(-lead..<count, id: \.self) { offset in
                    if offset < 0 { Color.clear.frame(height: 1) } else { cell(first.advanced(by: offset), written) }
                }
            }
            .padding(.top, 10)
        }
    }

    private func step(_ symbol: String, _ months: Int, _ label: LocalizedStringKey) -> some View {
        Button { withAnimation(.snappy) { month = Calendar.current.date(byAdding: .month, value: months, to: month) ?? month } } label: {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.quiet).accessibilityLabel(label)
    }

    private func cell(_ key: DayKey, _ written: Set<DayKey>) -> some View {
        let isFuture = key > model.currentKey, isWritten = written.contains(key)
        return Button { if isWritten { opened = key } else { edited = .new(on: key, model: model) } } label: {
            VStack(spacing: 0) {
                ZStack {
                    if isWritten { CreatureView(creature: model.creature(key), isAlive: false).scaleEffect(1.12) } else {
                        // A ring waits for its entry, a dot has not come yet.
                        if isFuture { Circle().fill(Color.track).frame(width: 5, height: 5) } else { Circle().stroke(Color(hex: 0x77777F), lineWidth: 1.5).frame(width: 10, height: 10) }
                    }
                }
                .frame(height: 46)
                Text(key.date.formatted(.dateTime.day())).font(.caption2.weight(.medium)).monospacedDigit()
                    .foregroundStyle(key == model.currentKey ? Color.paper : isFuture ? .faint : .muted)
                    .padding(.horizontal, 6).padding(.vertical, 1).background(key == model.currentKey ? Color.ink : .clear, in: .capsule)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.quiet).disabled(isFuture)
        .accessibilityLabel(key.date.formatted(date: .long, time: .omitted))
        .accessibilityHint(isWritten ? "Zeigt, was du eingetragen hast" : "Öffnet einen neuen Eintrag")
    }

    /// Mood on green, yellow and red days. Only shown when there is enough to compare.
    @ViewBuilder private func comparison(_ days: [(key: DayKey, value: [Mood])]) -> some View {
        let pairs = days.compactMap { key, moods in
            model.day(key).score.map { (score: $0, lightness: moods.map(\.lightness).reduce(0, +) / Double(moods.count)) }
        }
        let groups: [(level: Level, title: String, values: [Double])] = [
            (.dialedIn, String(localized: "grüne Tage"), pairs.filter { $0.score >= 67 }.map(\.lightness)),
            (.steady, String(localized: "gelbe Tage"), pairs.filter { (34..<67).contains($0.score) }.map(\.lightness)),
            (.recharge, String(localized: "rote Tage"), pairs.filter { $0.score < 34 }.map(\.lightness)),
        ].filter { $0.2.count >= 3 }
        if groups.count > 1 {
            Card {
                Text("Stimmung nach Erholung").font(.headline)
                Text("Alle Einträge, von 0 schwer bis 100 leicht").font(.footnote).foregroundStyle(Color.muted).padding(.top, 2).padding(.bottom, 6)
                Rows {
                    ForEach(groups, id: \.level) { group in
                        let mean = group.values.reduce(0, +) / Double(group.values.count)
                        VStack(spacing: 8) {
                            HStack {
                                Circle().fill(group.level.tint).frame(width: 7, height: 7)
                                Text("\(group.values.count) \(group.title)").font(.body).monospacedDigit()
                                Spacer()
                                Text("\(Int((mean * 100).rounded()))").font(.rowNumber)
                            }
                            Meter(value: mean, tint: group.level.tint)
                        }
                        .padding(.vertical, 10)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

extension DayKey: Identifiable { var id: String { description } }

/// A day in the list: its creature, what was good, what was written.
private struct DayEntry: View {
    let model: AppModel
    var key: DayKey
    var moods: [Mood]
    var body: some View {
        let thanks = moods.flatMap(\.gratitude), note = moods.map(\.note).first { !$0.isEmpty }
        Card(padding: 12) {
            HStack(alignment: .center, spacing: 12) {
                CreatureView(creature: model.creature(key), isAlive: false).frame(width: 76, height: 76)
                VStack(alignment: .leading, spacing: 3) {
                    Text(key.date.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.footnote.weight(.medium)).foregroundStyle(Color.muted)
                    Text(Mood.mean(moods)?.words ?? "").font(.headline)
                    if !thanks.isEmpty {
                        Gratitude(text: thanks.joined(separator: ", ")).lineLimit(2)
                    }
                    if let note { Text(note).font(.subheadline).foregroundStyle(Color.muted).lineLimit(2) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
