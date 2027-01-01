import SwiftUI

struct RootView: View {
    let host: Host

    var body: some View {
        ZStack {
            Color.paper.ignoresSafeArea()
            if let model = host.model {
                if model.hasFinishedSetup {
                    MainView(model: model, host: host).transition(.opacity)
                } else {
                    OnboardingView(model: model, host: host).transition(.opacity)
                }
            } else if let failure = host.failure {
                ContentUnavailableView("Deine Daten lassen sich nicht öffnen.", systemImage: "externaldrive.badge.exclamationmark", description: Text(failure))
            } else {
                Opening().transition(.opacity)
            }
        }
        .foregroundStyle(Color.ink)
        // Content fades out below the bars. A hard line would cut through the light and the numbers.
        .scrollEdgeEffectStyle(.soft, for: .top)
        .animation(.easeInOut(duration: 0.4), value: host.model?.hasFinishedSetup)
        // The light needs the dark. There is no bright version of this app.
        .preferredColorScheme(.dark)
    }
}

/// The line of the day, still at rest. Only shows when opening the data takes noticeably long.
private struct Opening: View {
    @State private var isShown = false
    var body: some View {
        OpeningHorizon(stage: .searching, ground: 0.52)
            .opacity(isShown ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(180))
                withAnimation(.easeOut(duration: 0.25)) { isShown = true }
            }
            .accessibilityElement().accessibilityLabel("Deine Daten werden geöffnet")
    }
}

/// Moves the user around the app from anywhere.
@Observable final class Navigator {
    enum Tab { case today, biomarkers, history, mood }
    enum Detail: Hashable { case recovery, sleep, plan, strain, heart, metric(Metric) }
    var tab = Tab.today
    /// `nil` follows the current day.
    var day: DayKey?
    var path: [Detail] = []

    func open(_ key: DayKey, isCurrent: Bool) {
        day = isCurrent ? nil : key
        path = []
        tab = .today
    }
}

struct MainView: View {
    let model: AppModel
    let host: Host
    @State private var navigator = Navigator()

    var body: some View {
        ZStack {
            tabs
            if model.alarm.isNightShown, let bedtime = model.alarm.bedtime {
                BedtimeView(model: model, bedtime: bedtime).transition(.opacity).zIndex(1)
            }
        }
        // The light goes out slowly.
        .animation(.easeInOut(duration: 0.8), value: model.alarm.isNightShown)
        .statusBarHidden(model.alarm.isNightShown)
        .environment(\.isSample, model.source == .sample)
    }

    private var tabs: some View {
        TabView(selection: $navigator.tab) {
            Tab("Heute", systemImage: "circle.bottomhalf.filled", value: Navigator.Tab.today) {
                TodayView(model: model, host: host, navigator: navigator)
            }
            Tab("Biomarker", systemImage: "waveform.path.ecg", value: Navigator.Tab.biomarkers) {
                BiomarkersView(model: model, navigator: navigator)
            }
            Tab("Verlauf", systemImage: "chart.bar.fill", value: Navigator.Tab.history) {
                HistoryView(model: model, navigator: navigator)
            }
            if model.isMoodEnabled {
                Tab("Journal", systemImage: "book.closed.fill", value: Navigator.Tab.mood) {
                    JournalView(model: model, navigator: navigator)
                }
            }
        }
        .tint(Color.ink)
        .onChange(of: model.isMoodEnabled) { _, isEnabled in
            if !isEnabled, navigator.tab == .mood { navigator.tab = .today }
        }
        .onChange(of: model.alarm.isPlanWanted, initial: true) { _, isWanted in
            guard isWanted else { return }
            model.alarm.isPlanWanted = false
            navigator.open(model.currentKey, isCurrent: true)
            navigator.path = [.plan]
        }
        .accessibilityHidden(model.alarm.isNightShown)
        .onOpenURL { _ in navigator.open(model.currentKey, isCurrent: true) }
    }
}

extension View {
    /// Made-up values always say so, on every screen that shows some.
    func subtitle(_ text: String = "", isSample: Bool) -> some View {
        navigationSubtitle(isSample ? (text.isEmpty ? String(localized: "Beispieldaten") : String(localized: "\(text), Beispieldaten")) : text)
    }
}

extension EnvironmentValues {
    @Entry var isSample = false
}
