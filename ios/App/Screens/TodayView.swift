import SwiftUI

struct TodayView: View {
    let model: AppModel
    let host: Host
    @Bindable var navigator: Navigator

    @State private var isCalendarOpen = false
    @State private var isSettingsOpen = false
    @State private var isTitleShown = false
    /// 0 before the score has risen, 1 afterwards.
    @State private var rise = 1.0
    @State private var isTextShown = true
    @State private var position = ScrollPosition()
    @State private var fade = Fade()
    @State private var screenHeight: CGFloat = 852
    @State private var isPairing = false
    @AppStorage(Look.key) private var look = Look.horizon
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("revealed") private var revealed = ""
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var key: DayKey { navigator.day ?? model.currentKey }
    private var isCurrent: Bool { key == model.currentKey }

    var body: some View {
        let day = model.day(key), level = Level(day.score)
        NavigationStack(path: $navigator.path) {
            ScrollView {
                Group {
                    switch look {
                    case .horizon: horizon(day, level)
                    case .level: filled(day, level)
                    }
                }
                .environment(\.look, look)
            }
            .scrollPosition($position)
            .onChange(of: key) { position.scrollTo(edge: .top) }
            .ignoresSafeArea(edges: .top)
            .background(Color.paper)
            .onScrollGeometryChange(for: Double.self) { [start = look == .horizon ? HorizonHero<EmptyView>.fadeStart(model.line(key)) : LevelHero.fadeStart(score: day.score, height: heroHeight)] in
                min(max(($0.contentOffset.y + $0.contentInsets.top - start) / 45, 0), 1)
            } action: { _, amount in
                fade.amount = amount
                if (amount > 0.5) != isTitleShown { withAnimation(.easeOut(duration: 0.2)) { isTitleShown = amount > 0.5 } }
            }
            .scrollEdgeEffectHidden(!isTitleShown, for: .top)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .toolbar { toolbar(day, level) }
            .toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: Navigator.Detail.self) { detail in
                Group {
                    switch detail {
                    case .recovery: RecoveryView(model: model, key: key)
                    case .sleep: SleepView(model: model, key: key)
                    case .strain: StrainView(model: model, key: key)
                    case .heart: HeartView(model: model, key: key)
                    case let .metric(metric): MetricView(model: model, metric: metric, key: key)
                    }
                }
                .environment(\.level, level)
                .navigationTransition(.zoom(sourceID: detail, in: space))
            }
        }
        .environment(\.level, level)
        .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.top + $0.safeAreaInsets.bottom } action: { screenHeight = $0 }
        .animation(.spring(duration: 0.45, bounce: 0.08), value: key)
        .sheet(isPresented: $isCalendarOpen) { CalendarView(model: model, selected: key) { change(to: $0) } }
        .sheet(isPresented: $isSettingsOpen) { SettingsView(model: model, host: host) }
        .sheet(isPresented: $isPairing) { PairingView(model: model) }
        .task(id: revealToken(day)) { await playReveal(day) }
        .onChange(of: look) { model.publishSnapshot() }
    }

    private func change(to next: DayKey) { navigator.day = next == model.currentKey ? nil : next }
    /// Leaves room for sleep, strain and the week above the tab bar.
    private var heroHeight: CGFloat { min(max(screenHeight - 312, 470), 660) }
    private func sentence(_ day: Day) -> String { isCurrent ? Words.today(day, hasStrap: model.strapName != nil) : Words.past(day) }
    private func nights(_ day: Day) -> Int? { day.score != nil || day.night == nil ? nil : min(day.baselineNights + 1, Recovery.nightsNeeded) }

    // MARK: Horizon

    private func horizon(_ day: Day, _ level: Level) -> some View {
        let line = model.line(key)
        return VStack(alignment: .leading, spacing: 0) {
            HorizonHero(line: line, level: level, score: day.score, nights: nights(day), rise: rise, beat: isCurrent ? model.lastHeartbeat : nil, isMoving: !isTitleShown, fade: fade,
                        read: { read(line, day, at: $0) }) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Erholung").font(.headline).foregroundStyle(Color.ink.opacity(0.85))
                    Text(level.name).font(.title.weight(.bold)).opacity(isTextShown ? 1 : 0)
                }
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
            .modifier(HeroButton(day: day, level: level, text: sentence(day), space: space) { navigator.path = [.recovery] })
            VStack(alignment: .leading, spacing: Layout.gap) {
                Text(sentence(day)).font(.title3.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4).padding(.top, 8).padding(.bottom, 6).opacity(isTextShown ? 1 : 0)
                if isCurrent { StatusLine(model: model) }
                if day.isEmpty { empty } else {
                    HStack(spacing: Layout.gap) {
                        sleepTile(day)
                        strainTile(day)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                WeekStrip(model: model, selected: key) { change(to: $0) }.padding(.top, 2).padding(.bottom, 10)
                if !day.isEmpty {
                    stress(day)
                    biomarkers(day)
                    activities(day)
                }
                if model.isMoodEnabled, !day.isEmpty || isCurrent { CheckIn(model: model, key: key) }
            }
            .padding(.horizontal, Layout.margin).padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.paper)
        }
    }

    /// What the finger on the line points at.
    private func read(_ line: DayLine, _ day: Day, at x: Double) -> (when: String, what: String) {
        switch line.source {
        case let .pulse(start):
            let date = start.addingTimeInterval(x * 86400)
            return (date.formatted(date: .omitted, time: .shortened), day.curve.rate(at: date).map { "\($0) bpm" } ?? String(localized: "Keine Messung"))
        case let .recovery(first, days):
            let shown = first.advanced(by: Int((min(x / 0.93, 1) * Double(days - 1)).rounded()))
            return (shown.date.formatted(.dateTime.weekday(.wide).day().month()), model.day(shown).score.map { "\($0) %" } ?? String(localized: "Keine Messung"))
        }
    }

    // MARK: Level

    private func filled(_ day: Day, _ level: Level) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LevelHero(level: level, score: day.score, nights: nights(day), text: sentence(day), rise: rise, isTextShown: isTextShown,
                      beat: isCurrent ? model.lastHeartbeat : nil, isMoving: !isTitleShown, height: heroHeight, fade: fade)
                .modifier(HeroButton(day: day, level: level, text: sentence(day), space: space) { navigator.path = [.recovery] })
                .visualEffect { [reduceMotion] content, proxy in
                    let y = proxy.frame(in: .scrollView).minY
                    return content.offset(y: reduceMotion ? 0 : y > 0 ? -y * 0.55 : -y * (1 - LevelHero.drift)).opacity(reduceMotion ? 1 : max(1 + y / 1100, 0.35))
                }
                .background(alignment: .top) { Color.black.frame(height: 600).offset(y: -600) }
            VStack(alignment: .leading, spacing: 30) {
                if isCurrent { StatusLine(model: model) }
                if typeSize.isAccessibilitySize { Text(sentence(day)).font(.title3.weight(.medium)) }
                if day.isEmpty { empty } else {
                    HStack(alignment: .top, spacing: 20) {
                        sleepTile(day)
                        strainTile(day)
                    }
                }
                WeekStrip(model: model, selected: key) { change(to: $0) }.padding(.horizontal, -6).padding(.top, -14)
                if day.curve.tellsADay {
                    Button { navigator.path = [.heart] } label: { DayBars(day: day) }.buttonStyle(.quiet)
                }
                if let night = day.night {
                    Button { navigator.path = [.sleep] } label: { NightStrip(night: night).contentShape(Rectangle()) }.buttonStyle(.quiet)
                }
                stress(day)
                if !day.isEmpty {
                    biomarkers(day)
                    activities(day)
                }
                if model.isMoodEnabled, !day.isEmpty || isCurrent { CheckIn(model: model, key: key) }
            }
            .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 40)
            .frame(maxWidth: .infinity, minHeight: 260, alignment: .topLeading)
            .background(alignment: .top) { UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32).fill(Color.sheet).padding(.bottom, -800) }
            .padding(.top, -40)
        }
    }

    // MARK: Parts of both

    @ViewBuilder private var empty: some View {
        Block {
            Text(isCurrent ? "Sobald dein Band Daten schickt, stehen hier Schlaf, Belastung und alle Biomarker." : "An diesem Tag hast du das Band nicht getragen.")
                .font(.body).foregroundStyle(Color.muted)
            if isCurrent, model.strapName == nil {
                Button("Band verbinden") { isPairing = true }.buttonStyle(.prominent).padding(.top, 16)
            }
        }
    }

    private func sleepTile(_ day: Day) -> some View {
        tile("Schlaf", value: day.sleepPerformance.map { Words.number($0) } ?? day.night.map { Words.clock($0.minutesAsleep) }, unit: day.sleepPerformance == nil ? "h" : "%",
             meter: (day.sleepPerformance ?? 0) / 100, target: nil,
             line: day.night.map { night in
                 day.sleepNeed.map { String(localized: "\(Words.clock(night.minutesAsleep)) von \(Words.clock($0.total)) h") } ?? "\(Words.clock(night.minutesAsleep)) h"
             } ?? String(localized: "Keine Schlafdaten")) { navigator.path = [.sleep] }
            .matchedTransitionSource(id: Navigator.Detail.sleep, in: space)
    }

    private func strainTile(_ day: Day) -> some View {
        let target = day.score.map(Load.target)
        return tile("Belastung", value: day.strain.map { Words.number($0, digits: 1) }, unit: nil, meter: (day.strain ?? 0) / 21,
                    target: target.map { ($0.lowerBound / 21)...($0.upperBound / 21) },
                    line: day.strain == nil ? String(localized: "Noch zu wenig Puls")
                        : target.map { String(localized: "Ziel \(Words.number($0.lowerBound)) bis \(Words.number($0.upperBound))") } ?? String(localized: "von 21")) { navigator.path = [.strain] }
            .matchedTransitionSource(id: Navigator.Detail.strain, in: space)
    }

    private func tile(_ title: LocalizedStringKey, value: String?, unit: String?, meter: Double, target: ClosedRange<Double>?, line: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Block {
                Text(title).font(.cardTitle).foregroundStyle(Color.muted)
                Amount(value: value, unit: unit, font: .system(size: look == .horizon ? 38 : 46, weight: .bold).monospacedDigit()).padding(.top, 2)
                Meter(value: meter * rise, target: target, tint: Level(model.day(key).score).tint).padding(.top, 6)
                Text(line).font(.footnote).foregroundStyle(Color.muted).lineLimit(2).multilineTextAlignment(.leading).padding(.top, 9)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.quiet)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func stress(_ day: Day) -> some View {
        let levels = Stress.levels(day)
        if levels.contains(where: { $0.level != nil }) {
            Button { navigator.path = [.metric(.stress)] } label: {
                Block { StressBars(levels: levels, mean: day.stress, now: isCurrent ? model.stressNow : nil) }.contentShape(Rectangle())
            }
            .buttonStyle(.quiet).matchedTransitionSource(id: Navigator.Detail.metric(.stress), in: space)
        }
    }

    private func biomarkers(_ day: Day) -> some View {
        Block {
            HStack {
                Text("Biomarker").font(.headline)
                Spacer()
                Button("Alle") { navigator.tab = .biomarkers }.font(.subheadline.weight(.medium)).foregroundStyle(Color.muted)
                    .frame(minWidth: 44, minHeight: 32, alignment: .trailing).contentShape(Rectangle())
            }
            .padding(.bottom, look == .level ? 8 : 0)
            Rows {
                if isCurrent, let heartbeat = model.heartbeat {
                    Button { navigator.path = [.heart] } label: { PulseRow(rate: heartbeat.rate, beat: model.lastHeartbeat, range: day.curve.range) }
                        .buttonStyle(.quiet).matchedTransitionSource(id: Navigator.Detail.heart, in: space)
                }
                ForEach([Metric.hrv, .resting, .respiration, .skin, .spo2, .energy, .steps].filter { model.value($0, key) != nil }) { metric in
                    MetricRow(model: model, metric: metric, key: key) { navigator.path = [.metric(metric)] }
                        .matchedTransitionSource(id: Navigator.Detail.metric(metric), in: space)
                }
            }
        }
    }

    @ViewBuilder private func activities(_ day: Day) -> some View {
        if !day.activities.isEmpty {
            Block {
                Text("Aktivitäten").font(.headline).padding(.bottom, 4)
                Rows { ForEach(day.activities.sorted { $0.start < $1.start }) { ActivityRow(activity: $0) } }
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private func toolbar(_ day: Day, _ level: Level) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { isCalendarOpen = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar").font(.footnote.weight(.semibold))
                    Text(isCurrent ? String(localized: "Heute") : key.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Color.ink)
            }
            .accessibilityHint("Öffnet den Kalender")
        }
        ToolbarItem(placement: .principal) {
            if isTitleShown, let score = day.score {
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Circle().fill(level.tint).frame(width: 8, height: 8)
                        Text("\(score) %").font(.headline).monospacedDigit()
                    }
                    if model.source == .sample { Text("Beispieldaten").font(.caption2).foregroundStyle(Color.muted) }
                }
                .foregroundStyle(Color.ink)
                .transition(.opacity.combined(with: .offset(y: 6)))
            } else if model.source == .sample, !isCurrent {
                Text("Beispieldaten").font(.caption.weight(.medium)).foregroundStyle(Color.ink.opacity(0.8))
            } else if model.source == .sample {
                Button { Task { await host.open(.strap) } } label: {
                    VStack(spacing: 0) {
                        Text("Beispieldaten").font(.caption2.weight(.medium)).foregroundStyle(Color.ink.opacity(0.8))
                        Text("Demo beenden").font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(Color.ink).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.quiet)
            } else if isCurrent, model.phase == .connected, let battery = model.battery {
                Button { isSettingsOpen = true } label: {
                    VStack(spacing: 0) {
                        Text("Band").font(.caption2.weight(.medium)).foregroundStyle(Color.ink.opacity(0.8))
                        HStack(spacing: 5) {
                            Image(systemName: model.isCharging ? "battery.100percent.bolt" : BatterySymbol.name(battery)).font(.footnote)
                            Text("\(Int(battery)) %").font(.subheadline.weight(.semibold)).monospacedDigit()
                        }
                    }
                    .foregroundStyle(Color.ink).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.quiet)
                .accessibilityElement(children: .combine).accessibilityLabel("Akku vom Band")
            }
        }
        if !isCurrent {
            ToolbarItem(placement: .topBarTrailing) { Button("Heute") { navigator.day = nil }.foregroundStyle(Color.ink) }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Einstellungen", systemImage: "gearshape") { isSettingsOpen = true }.foregroundStyle(Color.ink)
        }
    }

    // MARK: Motion

    private func revealToken(_ day: Day) -> String { isCurrent && day.score != nil ? "\(day.key)" : "" }

    /// A new score rises once, and the light with it. Every later visit finds it standing.
    private func playReveal(_ day: Day) async {
        let token = revealToken(day)
        guard !token.isEmpty, model.source == .sample ? !Self.sampleRevealed.contains(token) : revealed != token else { return }
        if model.source == .sample { Self.sampleRevealed.insert(token) } else { revealed = token }
        guard !reduceMotion else { return }
        rise = 0
        isTextShown = false
        try? await Task.sleep(for: .milliseconds(120))
        withAnimation(.spring(duration: 0.85, bounce: 0.06)) { rise = 1 }
        withAnimation(.easeOut(duration: 0.3).delay(0.15)) { isTextShown = true }
        try? await Task.sleep(for: .milliseconds(650))
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private static var sampleRevealed: Set<String> = []
}

extension EnvironmentValues {
    @Entry var look = Look.horizon
}

/// A card on the horizon, a plain section on the sheet.
struct Block<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.look) private var look
    var body: some View {
        switch look {
        case .horizon: Card { content }
        case .level: VStack(alignment: .leading, spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The top of the day is one large button to what is behind the score.
private struct HeroButton: ViewModifier {
    var day: Day
    var level: Level
    var text: String
    var space: Namespace.ID
    var action: () -> Void

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture { if !day.isEmpty { action() } }
            .matchedTransitionSource(id: Navigator.Detail.recovery, in: space)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(day.score.map { "Erholung \($0) Prozent, \(level.name). \(text)" } ?? "Erholung noch offen. \(text)")
            .accessibilityHint(day.isEmpty ? "" : "Zeigt, wie der Wert entsteht")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if !day.isEmpty { action() } }
    }
}

/// The pulse of this moment.
struct PulseRow: View {
    var rate: Int
    var beat: Date?
    var range: ClosedRange<Int>?
    @Environment(\.look) private var look

    var body: some View {
        let line = range.map { String(localized: "\($0.lowerBound) bis \($0.upperBound) heute") } ?? String(localized: "Live vom Band")
        Group {
            if look == .level {
                PosterLine(title: String(localized: "Puls jetzt"), line: line, value: String(rate), unit: "bpm") { BeatDot(beat: beat, size: 9) }
            } else {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Puls jetzt").font(.body)
                        Text(line).font(.footnote).foregroundStyle(Color.muted).monospacedDigit()
                    }
                    Spacer(minLength: 6)
                    BeatDot(beat: beat, size: 9)
                    Amount(value: String(rate), unit: "bpm", font: .rowNumber).frame(minWidth: 72, alignment: .trailing)
                }
                .padding(.vertical, 10)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Large value on the left, its name on the right.
struct PosterLine<Mark: View>: View {
    var title: String
    var line: String
    var value: String?
    var unit: String?
    @ViewBuilder var mark: Mark

    var body: some View {
        HStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value ?? "–").font(.system(size: 38, weight: .bold).monospacedDigit()).tracking(-1).contentTransition(.numericText())
                if let unit { Text(unit).font(.subheadline.weight(.medium)).foregroundStyle(Color.muted) }
                mark.padding(.leading, 4)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(line).font(.footnote).monospacedDigit().foregroundStyle(Color.muted)
            }
            .multilineTextAlignment(.trailing).layoutPriority(1)
        }
        .padding(.vertical, 8)
    }
}

/// The last seven days with the colour of their recovery.
struct WeekStrip: View {
    let model: AppModel
    var selected: DayKey
    var choose: (DayKey) -> Void

    var body: some View {
        let last = max(selected.advanced(by: 3), model.currentKey) == model.currentKey || selected.advanced(by: 3) > model.currentKey ? model.currentKey : selected.advanced(by: 3)
        HStack(spacing: 0) {
            ForEach((0..<7).reversed().map { last.advanced(by: -$0) }, id: \.self) { key in
                let score = model.day(key).score, isSelected = key == selected
                Button { choose(key) } label: {
                    VStack(spacing: 6) {
                        Text(key.date.formatted(.dateTime.weekday(.narrow))).font(.label).foregroundStyle(isSelected ? Color.ink : .muted)
                        Text(key.date.formatted(.dateTime.day())).font(.subheadline.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(isSelected ? Color.paper : .ink)
                            .frame(width: 34, height: 34)
                            .background { Circle().fill(isSelected ? Color.ink : .clear) }
                        Capsule().fill(score == nil ? Color.track : Level(score).tint).frame(width: 18, height: 4)
                    }
                    .frame(maxWidth: .infinity, minHeight: 66)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.quiet)
                .accessibilityLabel("\(key.date.formatted(date: .long, time: .omitted))\(score.map { ", \($0) %" } ?? "")")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}

/// One biomarker: value, how it compares, and the last two weeks.
struct MetricRow: View {
    let model: AppModel
    var metric: Metric
    var key: DayKey
    var action: () -> Void
    @Environment(\.level) private var level
    @Environment(\.look) private var look
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let value = model.value(metric, key)
        Button(action: action) {
            if look == .level {
                PosterLine(title: metric.title, line: status(value), value: value.map(metric.text), unit: metric.unit) { EmptyView() }
                    .contentShape(Rectangle())
            } else { row(value) }
        }
        .buttonStyle(.quiet)
        .accessibilityElement(children: .combine)
    }

    private func row(_ value: Double?) -> some View {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(metric.title).font(.body)
                    Text(status(value)).font(.footnote).foregroundStyle(Color.muted).lineLimit(1).minimumScaleFactor(0.85)
                }
                Spacer(minLength: 6)
                if value != nil, !typeSize.isAccessibilitySize {
                    Spark(values: model.values(metric, through: key, count: 14), tint: level.tint).frame(width: 64, height: 26)
                }
                Amount(value: value.map(metric.text), unit: metric.unit, font: .rowNumber).frame(minWidth: 72, alignment: .trailing).layoutPriority(1)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
    }

    private func status(_ value: Double?) -> String {
        guard let value else { return metric.missing(model.day(key), model: model) }
        guard let usual = model.usual(metric, before: key) else { return String(localized: "Noch kein Vergleich") }
        return value < usual.lowerBound ? String(localized: "Niedriger als üblich") : value > usual.upperBound ? String(localized: "Höher als üblich") : String(localized: "Im üblichen Bereich")
    }
}

struct ActivityRow: View {
    var activity: Activity
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(activity.name.map(Words.sport) ?? String(localized: "Aktivität")).font(.body)
                Text("\(activity.start.formatted(date: .omitted, time: .shortened)), \(Words.duration(activity.end.timeIntervalSince(activity.start) / 60)), Ø \(activity.averageRate) bpm")
                    .font(.footnote).monospacedDigit().foregroundStyle(Color.muted)
            }
            Spacer(minLength: 8)
            Amount(value: Words.number(activity.strain, digits: 1), font: .rowNumber)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}
