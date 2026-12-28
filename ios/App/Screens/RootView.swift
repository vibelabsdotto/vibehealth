import SwiftUI

struct RootView: View {
    let host: Host

    var body: some View {
        ZStack {
            if let model = host.model {
                if model.hasFinishedSetup {
                    MainView(model: model, host: host).transition(.opacity)
                } else {
                    OnboardingView(model: model, host: host).transition(.opacity)
                }
            } else {
                Color(.launchFog).ignoresSafeArea()
                if let failure = host.failure {
                    ContentUnavailableView("Deine Daten lassen sich nicht öffnen.", systemImage: "externaldrive.badge.exclamationmark",
                                           description: Text(failure))
                }
            }
        }
        .animation(.easeInOut(duration: 0.4), value: host.model?.hasFinishedSetup)
    }
}

/// Moves the user around the app from anywhere.
@Observable final class Navigator {
    enum Tab { case today, history, mood }
    enum Detail: Hashable { case score, sleep, strain, heart }
    var tab = Tab.today
    /// `nil` follows the current day.
    var day: DayKey?
    var path: [Detail] = []
    var isCheckingIn = false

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
        let key = navigator.day ?? model.currentKey
        TabView(selection: $navigator.tab) {
            Tab("Heute", systemImage: "mountain.2", value: Navigator.Tab.today) {
                TodayView(model: model, host: host, navigator: navigator)
            }
            Tab("Verlauf", systemImage: "chart.bar", value: Navigator.Tab.history) {
                HistoryView(model: model, navigator: navigator)
            }
            if model.isMoodEnabled {
                Tab("Stimmung", systemImage: "water.waves", value: Navigator.Tab.mood) {
                    MoodView(model: model, navigator: navigator)
                }
            }
        }
        .modifier(SampleNotice(isShown: model.source == .sample) { Task { await host.open(.strap) } })
        .tint(Palette[Weather(score: model.day(key).score)].accent)
        .onChange(of: model.isMoodEnabled) { _, isEnabled in
            if !isEnabled, navigator.tab == .mood { navigator.tab = .today }
        }
        .onOpenURL { _ in navigator.open(model.currentKey, isCurrent: true) }
    }
}

/// Made-up values always say so, on every screen.
private struct SampleNotice: ViewModifier {
    var isShown: Bool
    var end: () -> Void

    func body(content: Content) -> some View {
        content.tabViewBottomAccessory(isEnabled: isShown) {
            HStack {
                Label("Beispieldaten", systemImage: "theatermasks").font(.subheadline.weight(.medium))
                Spacer()
                Button("Demo beenden", action: end).font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 16)
        }
    }
}
