import SwiftUI

struct TodayView: View {
    let model: AppModel
    let host: Host
    @Bindable var navigator: Navigator

    @State private var isCalendarOpen = false
    @State private var isSettingsOpen = false
    @State private var isTitleShown = false
    @State private var reveal = Landscape.Reveal.done
    @State private var isTextShown = true
    @State private var rowsShown = true
    @AppStorage("revealed") private var revealed = ""
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var key: DayKey { navigator.day ?? model.currentKey }
    private var isCurrent: Bool { key == model.currentKey }

    var body: some View {
        let day = model.day(key), scene = model.scene(key), palette = Palette[scene.weather]
        NavigationStack(path: $navigator.path) {
            ScrollView {
                VStack(spacing: 0) {
                    Landscape(scene: scene, day: day, moods: model.moods(on: key), isLive: isCurrent && model.heartbeat != nil,
                              beat: isCurrent ? model.lastHeartbeat : nil, fog: fog(day), reveal: reveal,
                              openScore: { navigator.path = [.score] },
                              openYesterday: { change(to: key.advanced(by: -1)) })
                        .matchedTransitionSource(id: Navigator.Detail.score, in: space)
                        .id(key)
                        .transition(.opacity)
                    content(day)
                        .padding(.horizontal, Layout.margin)
                        .padding(.top, 14)
                        .padding(.bottom, 32)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.ground)
                }
            }
            .ignoresSafeArea(edges: .top)
            .background { VStack(spacing: 0) { palette.top; palette.ground }.ignoresSafeArea() }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 210 } action: { _, isPast in
                withAnimation(.easeOut(duration: 0.2)) { isTitleShown = isPast }
            }
            .scrollEdgeEffectHidden(!isTitleShown, for: .top)
            .toolbar { toolbar(day, palette: palette) }
            .toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: Navigator.Detail.self) { detail in
                Group {
                    switch detail {
                    case .score: ScoreView(model: model, key: key, navigator: navigator)
                    case .sleep: SleepView(model: model, key: key)
                    case .strain: StrainView(model: model, key: key)
                    case .heart: HeartView(model: model, key: key)
                    }
                }
                .environment(\.palette, palette)
                .navigationTransition(.zoom(sourceID: detail, in: space))
            }
            .environment(\.palette, palette)
        }
        .animation(.easeInOut(duration: 0.35), value: key)
        .animation(.easeInOut(duration: 0.8), value: scene.weather)
        .sheet(isPresented: $isCalendarOpen) {
            CalendarView(model: model, selected: key) { change(to: $0) }
        }
        .sheet(isPresented: $isSettingsOpen) { SettingsView(model: model, host: host) }
        .task(id: revealToken(day)) { await playReveal(day) }
    }

    private func change(to next: DayKey) {
        navigator.day = next == model.currentKey ? nil : next
    }

    // MARK: Below the horizon

    @ViewBuilder private func content(_ day: Day) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isCurrent ? Words.today(day, hasStrap: model.strapName != nil) : past(day))
                .font(.sentence)
                .foregroundStyle(Palette[Weather(score: day.score)].text)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(isTextShown ? 1 : 0)
                .offset(y: isTextShown || reduceMotion ? 0 : 8)
                .padding(.bottom, 18)
            if isCurrent { StatusLine(model: model) }
            if day.isEmpty {
                if isCurrent, model.strapName == nil {
                    Button("Band verbinden") { isSettingsOpen = true }.buttonStyle(.prominent).padding(.top, 4).padding(.bottom, 22)
                }
            } else {
                rows(day)
            }
            if model.isMoodEnabled, !day.isEmpty || isCurrent { CheckIn(model: model, key: key, navigator: navigator) }
        }
    }

    private func past(_ day: Day) -> String {
        guard !day.isEmpty else { return String(localized: "Für diesen Tag gibt es keine Daten.") }
        guard day.score != nil, let factor = day.factors.first else { return Words.missing(day, hasStrap: true) }
        return Words.reason(factor).replacingOccurrences(of: String(localized: " liegt "), with: String(localized: " lag "))
            .replacingOccurrences(of: String(localized: "Dir fehlen"), with: String(localized: "Dir fehlten"))
            .replacingOccurrences(of: String(localized: " ist wie immer"), with: String(localized: " war wie immer"))
    }

    @ViewBuilder private func rows(_ day: Day) -> some View {
        let isLive = isCurrent && model.heartbeat != nil
        VStack(spacing: 0) {
            MetricRow(title: "Schlaf", value: day.night.map { Words.clock($0.minutesAsleep) }, unit: "h",
                      note: day.night == nil ? "Keine Schlafdaten" : nil) {
                if let night = day.night { NightGlyph(night: night) }
            } action: { navigator.path = [.sleep] }
                .matchedTransitionSource(id: Navigator.Detail.sleep, in: space)
            MetricRow(title: "Belastung", value: day.strain.map { Words.number($0, digits: 1) },
                      unit: day.strain.map(Words.strain), note: day.strain == nil ? "Noch zu wenig Puls" : nil) {
                if !day.curve.isEmpty { StrainGlyph(day: day) } else { TrendGlyph(values: week(\.strain)) }
            } action: { navigator.path = [.strain] }
                .matchedTransitionSource(id: Navigator.Detail.strain, in: space)
            MetricRow(title: isLive ? "Herz, gerade jetzt" : "Ruhepuls",
                      value: isLive ? model.heartbeat.map { String($0.rate) } : day.restingRate.map { Words.number($0) },
                      unit: "bpm", note: !isLive && day.restingRate == nil ? "Keine Messung" : nil) {
                if isLive { PulseGlyph(beats: model.recentBeats) } else { TrendGlyph(values: week(\.restingRate)) }
            } action: { navigator.path = [.heart] }
                .matchedTransitionSource(id: Navigator.Detail.heart, in: space)
        }
        .opacity(rowsShown ? 1 : 0)
        .offset(y: rowsShown || reduceMotion ? 0 : 14)
    }

    private func week(_ value: (Day) -> Double?) -> [Double?] {
        (0..<7).reversed().map { value(model.day(key.advanced(by: -$0))) }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private func toolbar(_ day: Day, palette: Palette) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { isCalendarOpen = true } label: {
                Text(isCurrent ? String(localized: "Heute, \(key.date.formatted(.dateTime.day().month(.abbreviated)))")
                    : key.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.text)
                    .contentTransition(.opacity)
            }
            .accessibilityHint("Öffnet den Kalender")
        }
        ToolbarItem(placement: .principal) {
            if isTitleShown, let score = day.score {
                Text(String(score))
                    .font(.system(.title2, weight: .heavy).width(.compressed))
                    .foregroundStyle(palette.text)
                    .transition(.opacity.combined(with: .offset(y: 6)))
            }
        }
        if !isCurrent {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Heute") { navigator.day = nil }.foregroundStyle(palette.text)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Einstellungen", systemImage: "gearshape") { isSettingsOpen = true }.foregroundStyle(palette.text)
        }
    }

    // MARK: Motion

    /// Fog lifts exactly as far as data has arrived.
    private func fog(_ day: Day) -> Double {
        guard isCurrent else { return 0 }
        if let progress = model.receivingProgress, day.score == nil { return 1 - progress }
        return day.isEmpty ? 1 : day.score == nil ? 0.35 : 0
    }

    private func revealToken(_ day: Day) -> String { isCurrent && day.score != nil ? "\(day.key)" : "" }

    /// A new score rises once. Every later visit finds it standing.
    private func playReveal(_ day: Day) async {
        let token = revealToken(day)
        guard !token.isEmpty, model.source == .sample ? !Self.sampleRevealed.contains(token) : revealed != token else { return }
        if model.source == .sample { Self.sampleRevealed.insert(token) } else { revealed = token }
        reveal = .hidden
        isTextShown = false
        rowsShown = false
        let isCalm = reduceMotion
        for index in 0..<3 {
            withAnimation(isCalm ? .easeOut(duration: 0.4) : .spring(duration: 0.7, bounce: 0.08).delay(0.06 * Double(index))) { reveal.back[index] = 1 }
        }
        withAnimation(isCalm ? .easeOut(duration: 0.4) : .spring(duration: 0.75, bounce: 0.1).delay(0.16)) { reveal.front = 1 }
        withAnimation(isCalm ? .easeOut(duration: 0.4) : .spring(response: 0.9, dampingFraction: 0.82).delay(0.35)) { reveal.numeral = 1 }
        withAnimation(.easeOut(duration: 0.45).delay(isCalm ? 0 : 0.9)) { isTextShown = true }
        withAnimation(isCalm ? .easeOut(duration: 0.4) : .spring(duration: 0.6, bounce: 0.05).delay(1.0)) { rowsShown = true }
        guard !isCalm else { return }
        try? await Task.sleep(for: .milliseconds(820))
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private static var sampleRevealed: Set<String> = []
}
