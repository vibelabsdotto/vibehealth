import BackgroundTasks
import SwiftUI
import UserNotifications

@main
struct VibeHealthApp: App {
    @State private var host: Host
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let host = Host()
        _host = State(initialValue: host)
        Host.current = host
        UNUserNotificationCenter.current().delegate = host.evening
        // When the strap wakes the app in the background there is no window that could start anything.
        Task { await host.start() }
    }

    var body: some Scene {
        WindowGroup {
            RootView(host: host)
                .task { await host.start() }
                .onChange(of: scenePhase) { _, phase in
                    host.model?.setForeground(phase == .active)
                    if phase == .background { Task { await Host.scheduleRefresh() } }
                }
        }
        .backgroundTask(.appRefresh(Host.refreshTask)) {
            await Host.scheduleRefresh()
            await host.refreshInBackground()
        }
    }
}

/// Holds either the real life or the sample one. They never share a database.
@Observable final class Host {
    nonisolated static let refreshTask = "to.vibelabs.vibehealth.refresh"
    private(set) var model: AppModel?
    private(set) var failure: String?
    private var starting: Task<Void, Never>?
    /// For what iOS starts without a window: the alarm's stop button and answers to the evening's notification.
    static var current: Host?
    let evening = EveningAnswers()

    /// The app, its window and a background refresh may all ask. The first one starts, the others wait.
    func start() async {
        if starting == nil || failure != nil { starting = Task { await launch() } }
        await starting?.value
    }

    private func launch() async {
        guard model == nil else { return }
        #if DEBUG
        if let scenario = Scenario.fromArguments {
            let next = await scenario.makeModel()
            await next?.start()
            withAnimation(.easeInOut(duration: 0.35)) { model = next }
            return
        }
        #endif
        await open(UserDefaults.standard.bool(forKey: "sample") ? .sample : .strap)
    }

    func open(_ source: AppModel.Source) async {
        UserDefaults.standard.set(source == .sample, forKey: "sample")
        do {
            let next: AppModel
            switch source {
            case .strap:
                next = AppModel(source: .strap, store: try .onDisk(), link: BluetoothLink(), defaults: .standard,
                                server: ServerSync(isAvailable: true, defaults: .standard), bell: SystemBell())
            case .sample: next = try await Self.sample()
            }
            failure = nil
            await next.start()
            if UIApplication.shared.applicationState == .background { next.setForeground(false) }
            withAnimation(.easeInOut(duration: 0.35)) { model = next }
        } catch {
            failure = error.localizedDescription
        }
    }

    static func sample(world: SampleWorld = .init(), days: Int = 400, behavior: SimulatedLink.Behavior = .init(backlog: 1800),
                       alarm: AlarmSettings = .init(), bell: any Bell = SilentBell()) async throws -> AppModel {
        let defaults = UserDefaults(suiteName: "sample")!
        defaults.removePersistentDomain(forName: "sample")
        defaults.set(true, forKey: "setup")
        defaults.set(SimulatedLink.id.uuidString, forKey: "strap")
        defaults.set("WHOOP 4.0", forKey: "strapName")
        defaults.set(Analyst.version, forKey: "analysis")
        defaults.set(try? JSONEncoder().encode(SampleWorld.body), forKey: "body")
        defaults.set(try? JSONEncoder().encode(alarm), forKey: "alarm")
        let store = try Store.onDisk(named: "sample")
        try await store.erase()
        try await fill(store, world: world, days: days)
        return AppModel(source: .sample, store: store, link: SimulatedLink(behavior: behavior, world: world), defaults: defaults,
                        server: ServerSync(isAvailable: false, defaults: defaults), bell: bell)
    }

    @concurrent static func fill(_ store: Store, world: SampleWorld, days: Int) async throws {
        let now = Date.now
        let history = world.history(days: days, until: now.addingTimeInterval(-1800))
        try await store.save(minutes: history.minutes.suffix(60 * 1440), sent: true)
        try await store.save(days: history.days, sent: true)
        try await store.save(moods: world.moods(days: min(days, 120), until: now), sent: true)
    }

    nonisolated static func scheduleRefresh() async {
        let request = BGAppRefreshTaskRequest(identifier: refreshTask)
        request.earliestBeginDate = .now.addingTimeInterval(30 * 60)
        try? await BGTaskScheduler.shared.submitTaskRequest(request)
    }

    func refreshInBackground() async {
        await start()
        model?.sync()
        try? await Task.sleep(for: .seconds(20))
    }

    func wokenUp() async {
        await start()
        model?.alarm.woken()
        await model?.alarm.settle()
        model?.sync()
    }
}

/// What you say to the evening's notification. No answer is an answer too: the alarm rings.
final class EveningAnswers: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier == Reminder.category, let morning = response.notification.request.content.userInfo[Reminder.morning] as? String else { return }
        await Host.current?.start()
        guard let model = Host.current?.model, model.source == .strap else { return }
        switch Reminder.Answer(rawValue: response.actionIdentifier) {
        case .confirm: model.alarm.confirm(DayKey(string: morning))
        case .skip: model.alarm.skip(DayKey(string: morning))
        case nil: model.alarm.isPlanWanted = true
        }
        await model.alarm.settle()
    }
}
