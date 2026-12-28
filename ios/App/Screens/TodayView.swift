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
    @AppStorage("revealed") private var revealed = ""
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var key: DayKey { navigator.day ?? model.currentKey }
    private var isCurrent: Bool { key == model.currentKey }

    var body: some View {
        let day = model.day(key), level = Level(day.score)
        NavigationStack(path: $navigator.path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero(day, level)
                    VStack(spacing: Layout.gap) {
                        WeekStrip(model: model, selected: key) { change(to: $0) }.padding(.bottom, 8)
                        if isCurrent { StatusLine(model: model) }
                        if day.isEmpty { empty } else { cards(day) }
                        if model.isMoodEnabled, !day.isEmpty || isCurrent { CheckIn(model: model, key: key) }
                    }
                    .padding(.horizontal, Layout.margin)
                    .padding(.bottom, 32)
                }
                .background(alignment: .top) {
                    Aura(level: level, amount: Double(day.score ?? 12) / 100 * rise, beat: isCurrent ? model.lastHeartbeat : nil, isMoving: !isTitleShown)
                        .frame(height: 620)
                        .visualEffect { content, proxy in content.offset(y: max(-proxy.frame(in: .scrollView).minY, 0) * 0.35) }
                }
            }
            .scrollPosition($position)
            .onChange(of: key) { position.scrollTo(edge: .top) }
            .ignoresSafeArea(edges: .top)
            .background(Color.paper)
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 200 } action: { _, isPast in
                withAnimation(.easeOut(duration: 0.2)) { isTitleShown = isPast }
            }
            .scrollEdgeEffectHidden(!isTitleShown, for: .top)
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
        .animation(.easeInOut(duration: 0.45), value: key)
        .sheet(isPresented: $isCalendarOpen) { CalendarView(model: model, selected: key) { change(to: $0) } }
        .sheet(isPresented: $isSettingsOpen) { SettingsView(model: model, host: host) }
        .task(id: revealToken(day)) { await playReveal(day) }
    }

    private func change(to next: DayKey) { navigator.day = next == model.currentKey ? nil : next }

    // MARK: Hero

    private func hero(_ day: Day, _ level: Level) -> some View {
        Button { if !day.isEmpty { navigator.path = [.recovery] } } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text("Erholung").font(.headline).foregroundStyle(Color.ink.opacity(0.9))
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    // The hair space keeps the tight tracking from cutting into the last digit.
                    if let score = day.score {
                        Text("\(Int((Double(score) * rise).rounded()))\u{200A}").font(.number(132)).tracking(-6)
                            .contentTransition(.numericText(value: Double(score) * rise))
                        Text("%").font(.number(44)).foregroundStyle(Color.ink.opacity(0.8)).padding(.leading, 4)
                    } else if day.night != nil {
                        Text("\(min(day.baselineNights + 1, Recovery.nightsNeeded))\u{200A}").font(.number(132)).tracking(-6)
                        Text("von \(Recovery.nightsNeeded + 1) Nächten").font(.title2.weight(.bold)).foregroundStyle(Color.ink.opacity(0.8)).padding(.leading, 8)
                    } else {
                        Text("Noch offen").font(.number(48)).tracking(-1.5).padding(.vertical, 24)
                    }
                }
                .padding(.vertical, -14)
                Text(level.name).font(.title.weight(.bold)).padding(.top, 8).opacity(day.score == nil ? 0 : 1)
                    .frame(height: day.score == nil ? 0 : nil)
                Text(isCurrent ? Words.today(day, hasStrap: model.strapName != nil) : Words.past(day))
                    .font(.body).foregroundStyle(Color.ink.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading).padding(.top, 4)
                    .opacity(isTextShown ? 1 : 0)
            }
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 20).padding(.top, 128).padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.quiet)
        .matchedTransitionSource(id: Navigator.Detail.recovery, in: space)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(day.score.map { "Erholung \($0) Prozent, \(level.name)" } ?? "Erholung noch offen")
        .accessibilityHint("Zeigt, wie der Wert entsteht")
    }

    // MARK: Cards

    private var empty: some View {
        Card {
            Text(isCurrent ? "Sobald dein Band Daten schickt, stehen hier Schlaf, Belastung und alle Biomarker." : "An diesem Tag hast du das Band nicht getragen.")
                .font(.body).foregroundStyle(Color.muted)
            if isCurrent, model.strapName == nil {
                Button("Band verbinden") { isSettingsOpen = true }.buttonStyle(.prominent).padding(.top, 16)
            }
        }
    }

    @ViewBuilder private func cards(_ day: Day) -> some View {
        HStack(spacing: Layout.gap) {
            tile("Schlaf", value: day.sleepPerformance.map { Words.number($0) }, unit: "%", meter: (day.sleepPerformance ?? 0) / 100, target: nil,
                 line: day.night.map { night in
                     day.sleepNeed.map { String(localized: "\(Words.clock(night.minutesAsleep)) von \(Words.clock($0.total)) h") } ?? "\(Words.clock(night.minutesAsleep)) h"
                 } ?? String(localized: "Keine Schlafdaten")) { navigator.path = [.sleep] }
                .matchedTransitionSource(id: Navigator.Detail.sleep, in: space)
            let target = day.score.map(Load.target)
            tile("Belastung", value: day.strain.map { Words.number($0, digits: 1) }, unit: nil, meter: (day.strain ?? 0) / 21,
                 target: target.map { ($0.lowerBound / 21)...($0.upperBound / 21) },
                 line: day.strain == nil ? String(localized: "Noch zu wenig Puls")
                     : target.map { String(localized: "Ziel \(Words.number($0.lowerBound)) bis \(Words.number($0.upperBound))") } ?? String(localized: "von 21")) { navigator.path = [.strain] }
                .matchedTransitionSource(id: Navigator.Detail.strain, in: space)
        }
        .fixedSize(horizontal: false, vertical: true)
        pulse(day)
        biomarkers(day)
        if !day.activities.isEmpty { activities(day) }
    }

    private func tile(_ title: LocalizedStringKey, value: String?, unit: String?, meter: Double, target: ClosedRange<Double>?, line: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Card {
                Text(title).font(.cardTitle).foregroundStyle(Color.muted)
                Amount(value: value, unit: unit, font: .system(size: 38, weight: .bold).monospacedDigit()).padding(.top, 2)
                Meter(value: meter * rise, target: target).padding(.top, 6)
                Text(line).font(.footnote).foregroundStyle(Color.muted).lineLimit(2, reservesSpace: false).multilineTextAlignment(.leading).padding(.top, 9)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.quiet)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func pulse(_ day: Day) -> some View {
        let isLive = isCurrent && model.heartbeat != nil
        if !day.curve.isEmpty || day.restingRate != nil || isLive {
            Button { navigator.path = [.heart] } label: {
                Card {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 7) {
                                if isLive { BeatDot(beat: model.lastHeartbeat) }
                                Text(isLive ? "Puls jetzt" : day.curve.isEmpty ? "Ruhepuls" : "Puls").font(.cardTitle).foregroundStyle(Color.muted)
                            }
                            Amount(value: isLive ? model.heartbeat.map { String($0.rate) } : (day.curve.isEmpty ? day.restingRate : day.averageRate).map { Words.number($0) }, unit: isLive || day.curve.isEmpty ? "bpm" : "bpm im Schnitt")
                        }
                        Spacer()
                        if let range = day.curve.range { Text("\(range.lowerBound) – \(range.upperBound)").font(.subheadline).monospacedDigit().foregroundStyle(Color.muted) }
                    }
                    if !day.curve.isEmpty { RateLine(day: day).frame(height: 64).padding(.top, 10) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.quiet)
            .matchedTransitionSource(id: Navigator.Detail.heart, in: space)
            .accessibilityElement(children: .combine)
        }
    }

    private func biomarkers(_ day: Day) -> some View {
        Card {
            HStack {
                Text("Biomarker").font(.headline)
                Spacer()
                Button("Alle") { navigator.tab = .biomarkers }.font(.subheadline.weight(.medium)).foregroundStyle(Color.muted)
                    .frame(minWidth: 44, minHeight: 32, alignment: .trailing).contentShape(Rectangle())
            }
            Rows {
                ForEach([Metric.hrv, .resting, .respiration, .skin, .spo2]) { metric in
                    if metric != .spo2 || model.value(metric, key) != nil {
                        MetricRow(model: model, metric: metric, key: key) { navigator.path = [.metric(metric)] }
                            .matchedTransitionSource(id: Navigator.Detail.metric(metric), in: space)
                    }
                }
            }
        }
    }

    private func activities(_ day: Day) -> some View {
        Card {
            Text("Aktivitäten").font(.headline).padding(.bottom, 4)
            Rows { ForEach(day.activities.sorted { $0.start < $1.start }) { ActivityRow(activity: $0) } }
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
            } else if model.source == .sample {
                Button { Task { await host.open(.strap) } } label: {
                    VStack(spacing: 0) {
                        Text("Beispieldaten").font(.caption2.weight(.medium)).foregroundStyle(Color.ink.opacity(0.8))
                        Text("Demo beenden").font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(Color.ink).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.quiet)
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
        withAnimation(.spring(duration: 1.25, bounce: 0.08)) { rise = 1 }
        withAnimation(.easeOut(duration: 0.4).delay(0.55)) { isTextShown = true }
        try? await Task.sleep(for: .milliseconds(900))
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private static var sampleRevealed: Set<String> = []
}

/// The pulse of the day as one plain line, for small places.
struct RateLine: View {
    var day: Day
    var body: some View {
        Canvas { context, size in
            guard let range = day.curve.range, day.curve.values.count > 1 else { return }
            let span = Double(max(range.upperBound - range.lowerBound, 20))
            var path = Path(), isOpen = false
            for (index, rate) in day.curve.values.enumerated() {
                guard rate > 0 else { isOpen = false; continue }
                let point = CGPoint(x: CGFloat(index) / CGFloat(day.curve.values.count - 1) * size.width,
                                    y: size.height - 1 - CGFloat(Double(Int(rate) - range.lowerBound) / span) * (size.height - 2))
                if isOpen { path.addLine(to: point) } else { path.move(to: point); isOpen = true }
            }
            context.stroke(path, with: .color(.ink), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let value = model.value(metric, key)
        Button(action: action) {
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
        .buttonStyle(.quiet)
        .accessibilityElement(children: .combine)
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
