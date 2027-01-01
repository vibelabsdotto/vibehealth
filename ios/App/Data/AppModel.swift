import CoreMotion
import Foundation
import Observation
import SwiftUI

/// What the screens look at.
@Observable final class AppModel {
    enum Source: Equatable { case strap, sample }

    // Days
    private(set) var days: [DayKey: Day] = [:]
    private(set) var isLoaded = false
    private(set) var moods: [Mood] = []

    // Strap
    private(set) var phase = StrapPhase.idle
    private(set) var strapName: String?
    private(set) var heartbeat: Heartbeat?
    private(set) var lastHeartbeat: Date?
    private(set) var recentBeats: [(date: Date, rate: Int)] = []
    private(set) var battery: Double?
    private(set) var isCharging = false
    private(set) var isWorn = true
    private(set) var receiving: (from: Date, reached: Date)?
    /// Where the strap's memory begins, while it waits for a word on what should happen to it.
    private(set) var oldMemory: Date?
    /// How far unwanted old records have passed by.
    private(set) var skipping: Date?
    private(set) var isStorageFull = false
    /// False while the strap writes nothing to its memory. The live pulse is all there is then.
    private(set) var isSaving = true
    private(set) var lastSync: Date?

    let source: Source
    let server: ServerSync
    let alarm: AlarmKeeper
    private let store: Store
    private let analyst: Analyst
    private let session: StrapSession
    private let defaults: UserDefaults
    private var lastRefresh = Date.distantPast
    private var isForeground: Bool?
    private var transferTime = UIBackgroundTaskIdentifier.invalid
    private var rebuild: Task<Void, Never>?
    private var waiting: (since: Date, until: Date?)?
    private var backfill: Task<Void, Never>?

    var isMoodEnabled: Bool {
        didSet {
            defaults.set(isMoodEnabled, forKey: "mood")
            server.settingsChanged(moodEnabled: isMoodEnabled)
        }
    }
    /// Everything the strap sends goes straight to the owner's server, where it can be read along in a terminal.
    var isWatched: Bool {
        didSet {
            defaults.set(isWatched, forKey: "watched")
            Task { [isWatched] in await session.setWatched(isWatched) }
        }
    }
    var hasFinishedSetup: Bool { didSet { defaults.set(hasFinishedSetup, forKey: "setup") } }
    var body: DayBuilder.Body {
        didSet {
            defaults.set(try? JSONEncoder().encode(body), forKey: "body")
            refresh(since: DayKey.today.date)
        }
    }

    init(source: Source, store: Store, link: any StrapLink, defaults: UserDefaults, server: ServerSync, bell: any Bell) {
        self.source = source
        self.store = store
        self.defaults = defaults
        self.server = server
        analyst = Analyst(store: store)
        alarm = AlarmKeeper(bell: bell, defaults: defaults)
        session = StrapSession(link: link, store: store, wantedFrom: defaults.object(forKey: "wantedFrom") as? Date)
        server.diary = defaults.stringArray(forKey: "diary") ?? []
        isMoodEnabled = defaults.object(forKey: "mood") as? Bool ?? true
        isWatched = defaults.bool(forKey: "watched")
        hasFinishedSetup = defaults.bool(forKey: "setup")
        body = defaults.data(forKey: "body").flatMap { try? JSONDecoder().decode(DayBuilder.Body.self, from: $0) } ?? .init()
        strapName = defaults.string(forKey: "strapName")
        lastSync = defaults.object(forKey: "lastSync") as? Date
    }

    func start() async {
        if let stored = try? await store.days() { days = Dictionary(stored.map { ($0.key, $0) }, uniquingKeysWith: { $1 }) }
        moods = (try? await store.moods()) ?? []
        isLoaded = true
        alarm.tellStrap = { [session] in await session.setAlarm($0) }
        alarm.update(days: days)
        // The strap knows only an absolute moment. In another time zone it has to be told a new one.
        for change in [UIApplication.significantTimeChangeNotification, .NSSystemTimeZoneDidChange] {
            Task { [alarm] in for await _ in NotificationCenter.default.notifications(named: change).map({ _ in }) { alarm.update() } }
        }
        let isOutdated = defaults.integer(forKey: "analysis") < Analyst.version
        refresh(since: isOutdated ? DayKey.today.advanced(by: -45).date : DayKey.today.date)
        if isOutdated { Task { await rebuild?.value; defaults.set(Analyst.version, forKey: "analysis") } }
        let known = defaults.string(forKey: "strap").flatMap(UUID.init(uuidString:))
        // Opening Bluetooth asks for permission, so a first launch waits until the user wants it.
        if known != nil || hasFinishedSetup { startStrap() }
        server.onRestore = { [weak self] first in await self?.reload(from: first) }
        server.start(store: store, moodEnabled: isMoodEnabled)
    }

    private var isRunning = false
    func startStrap() {
        guard !isRunning else { return }
        isRunning = true
        let known = defaults.string(forKey: "strap").flatMap(UUID.init(uuidString:))
        Task { [isWatched] in
            await session.setWatched(isWatched)
            await session.run(known: known)
        }
        Task { for await update in session.updates { apply(update) } }
    }

    // MARK: Days

    /// Before four in the morning without a new night, yesterday is still going on.
    var currentKey: DayKey {
        let today = DayKey.today
        let hour = Calendar.current.component(.hour, from: .now)
        return hour < 4 && days[today]?.night == nil && days[today.advanced(by: -1)] != nil ? today.advanced(by: -1) : today
    }

    /// Only today has a night ahead of it.
    var tonight: SleepPlan.Tonight? { alarm.plan?.night }

    var knownKeys: [DayKey] { days.values.filter { !$0.isEmpty }.map(\.key).sorted() }
    func day(_ key: DayKey) -> Day { days[key] ?? Day(key: key) }
    var hasHistory: Bool { days.values.contains { !$0.isEmpty } }

    /// Days from the server arrive as plain values. Scores follow once their neighbours are known.
    private func reload(from first: DayKey?) async {
        if let stored = try? await store.days() { days = Dictionary(stored.map { ($0.key, $0) }, uniquingKeysWith: { $1 }) }
        moods = (try? await store.moods()) ?? []
        refresh(since: (first ?? .today).date)
    }

    /// Requests that come in while one is being worked on are joined into the next one, so they never pile up.
    private func refresh(since date: Date, until last: Date? = nil) {
        if let waiting {
            self.waiting = (min(waiting.since, date), waiting.until.flatMap { until in last.map { max(until, $0) } })
        } else {
            waiting = (date, last)
        }
        guard rebuild == nil else { return }
        rebuild = Task {
            while let next = waiting {
                waiting = nil
                guard let changed = try? await analyst.rebuild(since: next.since, until: next.until, known: Array(days.values), body: body) else { continue }
                merge(changed)
            }
            rebuild = nil
        }
    }

    private func merge(_ changed: [Day]) {
        for day in changed where days[day.key] != day { days[day.key] = day }
        alarm.update(days: days)
        publishSnapshot()
        server.push()
    }

    func publishSnapshot() { Snapshot.publish(day(currentKey), line: line(currentKey), isSample: source == .sample) }

    /// The strap knows that you moved, not what you did. Without a name only what the strap found by itself remains.
    func name(_ activity: Activity, on key: DayKey, _ name: String?) {
        Task {
            await settle()
            var day = day(key)
            guard let index = day.activities.firstIndex(where: activity.overlaps) else { return }
            day.activities[index].name = name
            await keep([day])
            if name == nil { refresh(since: key.date, until: key.date) }
        }
    }

    /// You know best when you slept. Everything that follows from the night is worked out again, `nil` goes back to what the strap says.
    func setSleep(_ times: Range<Date>?, on key: DayKey) {
        Task {
            await settle()
            var day = day(key)
            if let times { day.editSleep(from: times.lowerBound, to: times.upperBound) } else { day.undoSleepEdit() }
            days[key] = day
            refresh(since: key.date, until: key.date)
        }
    }

    /// A running calculation would put back the values it began with.
    private func settle() async { while let rebuild { await rebuild.value } }

    private func keep(_ changed: [Day]) async {
        for day in changed { days[day.key] = day }
        try? await store.save(days: changed.filter { !$0.isEmpty })
        publishSnapshot()
        server.push()
    }

    // MARK: Strap

    func search() { startStrap(); Task { await session.search() } }
    func stopSearching() { Task { await session.stopSearching() } }
    func choose(_ id: UUID) { Task { await session.choose(id) } }
    func sync() { Task { await session.sync() } }
    /// Fetch the strap's old memory after all, or let go of it for good and start with now.
    func decideOldMemory(fetch: Bool) {
        let from = fetch ? Date.distantPast : .now
        defaults.set(from, forKey: "wantedFrom")
        oldMemory = nil
        receiving = nil
        Task { await session.decide(wantedFrom: from) }
    }
    func stopTransfer() { Task { await session.hold() } }
    func buzz() { Task { await session.buzz() } }
    func setForeground(_ active: Bool) {
        if active != isForeground { note(active ? "foreground" : "background") }
        isForeground = active
        Task { await session.setForeground(active) }
        alarm.update()
        guard active else { return }
        alarm.isNightShown = alarm.bedtime != nil
        refresh(since: DayKey.today.date)
        server.push()
        if CMPedometer.authorizationStatus() == .authorized { enableSteps() }
    }

    func forgetStrap() {
        defaults.removeObject(forKey: "strap")
        defaults.removeObject(forKey: "strapName")
        strapName = nil
        battery = nil
        heartbeat = nil
        oldMemory = nil
        defaults.removeObject(forKey: "wantedFrom")
        alarm.strapLeft()
        Task { await session.forget() }
    }

    /// Hands in what the strap brought while nobody read along, three days at most, one line a minute.
    private func showStored(through reached: Date) {
        guard isWatched, server.isSignedIn, backfill == nil else { return }
        backfill = Task {
            defer { backfill = nil }
            let end = Int(reached.timeIntervalSince1970) / 60 * 60
            var time = max(defaults.integer(forKey: "shownThrough"), end - 3 * 86400)
            while time < end, isWatched {
                let next = min(time + 3600, end)
                guard let samples = try? await store.samples(in: time..<next) else { return }
                for minute in Dictionary(grouping: samples, by: { $0.time / 60 }).sorted(by: { $0.key < $1.key }) {
                    server.show("\(minute.key * 60) = " + minute.value.map(\.line).joined(separator: ";"))
                }
                time = next
                defaults.set(time, forKey: "shownThrough")
            }
        }
    }

    private func note(_ line: String) {
        server.diary = (server.diary + ["\(Date.now.ISO8601Format()) \(line)"]).suffix(100)
        defaults.set(server.diary, forKey: "diary")
    }

    private func apply(_ update: StrapUpdate) {
        switch update {
        case let .phase(phase):
            self.phase = phase
            if phase != .connected { heartbeat = nil; receiving = nil; skipping = nil }
        case let .chosen(id, name):
            strapName = name
            defaults.set(id.uuidString, forKey: "strap")
            defaults.set(name, forKey: "strapName")
        case let .heartbeat(beat):
            heartbeat = beat
            lastHeartbeat = .now
            isWorn = beat.worn
            recentBeats.append((.now, beat.rate))
            recentBeats.removeAll { $0.date < .now.addingTimeInterval(-120) }
            // Nobody is looking in the background, so there it only has to be roughly current.
            if Date.now.timeIntervalSince(lastRefresh) > (isForeground == false ? 600 : 60), receiving == nil {
                lastRefresh = .now
                refreshLive()
            }
        case let .battery(level): battery = level
        case let .charging(charging): isCharging = charging
        case let .worn(worn):
            isWorn = worn
            if !worn { heartbeat = nil }
        case .doubleTap: break
        case let .transferring(isRunning): keepAwake(isRunning)
        case let .receiving(from, reached):
            skipping = nil
            let isFirst = receiving == nil
            receiving = (from, reached)
            // The landscape grows while history arrives.
            if isFirst || Date.now.timeIntervalSince(lastRefresh) > 2.5 {
                lastRefresh = .now
                refresh(since: max(from, reached.addingTimeInterval(-86400)), until: reached)
            }
        case let .oldMemory(since):
            oldMemory = since
            receiving = nil
        case let .skipping(reached): skipping = reached
        case let .saving(saves): isSaving = saves
        case let .alarm(state): alarm.strapSaid(state)
        // Watched in the foreground, a transfer runs every few seconds. That would push everything else out of the diary.
        case let .note(line): if !isWatched || isForeground == false { note(line) }
        case let .passed(line): server.show(line)
        case .caughtUp: defaults.removeObject(forKey: "wantedFrom")
        case .synced:
            skipping = nil
            let from = receiving?.from ?? DayKey.today.date
            if let receiving { showStored(through: receiving.reached) }
            receiving = nil
            isStorageFull = false
            lastSync = .now
            defaults.set(lastSync, forKey: "lastSync")
            refresh(since: from)
            // Old nights are worked out before their seconds are thrown away.
            Task { [rebuild] in
                await rebuild?.value
                try? await store.dropExpiredSamples()
            }
        case .stalled:
            // The next attempt begins later, so what this one brought is worked out now.
            if let receiving { refresh(since: receiving.from) }
            receiving = nil
            skipping = nil
        case .storageFull:
            receiving = nil
            skipping = nil
            isStorageFull = true
        }
    }

    /// Between two packets iOS may put the app to sleep. The strap then waits for an answer and gives up, so a transfer asks for time.
    private func keepAwake(_ isRunning: Bool) {
        if transferTime != .invalid { UIApplication.shared.endBackgroundTask(transferTime) }
        transferTime = isRunning ? UIApplication.shared.beginBackgroundTask { [weak self] in self?.keepAwake(false) } : .invalid
    }

    private func refreshLive() {
        guard rebuild == nil else { return }
        rebuild = Task {
            if let changed = try? await analyst.refreshToday(known: Array(days.values), body: body) { merge(changed) }
            rebuild = nil
            if let waiting { refresh(since: waiting.since, until: waiting.until) }
        }
    }

    /// Stress of the last two minutes. `nil` without enough pulse.
    var stressNow: Double? {
        guard phase == .connected, isWorn, recentBeats.count >= 20, let rate = Statistics.median(recentBeats.map { Double($0.rate) }) else { return nil }
        let day = day(currentKey), maximum = Double(day.maximumRate ?? Int(body.maximumRate))
        guard let resting = day.restingRate ?? values(.resting, through: currentKey, count: 14).compactMap(\.self).last else { return nil }
        let walking = Date.now.timeIntervalSince(day.curve.end) < 600 ? Double(day.curve.walking?.last ?? 0) : 0
        return Stress.level(rate - walking, resting: resting, maximum: maximum)
    }

    var isReceivingOldMemory: Bool { receiving.map { Date.now.timeIntervalSince($0.reached) > StrapSession.oldAfter } ?? false }

    /// Share of the backlog that has arrived. The strap does not announce how much is left, but its records carry a time.
    var receivingProgress: Double? {
        guard let receiving else { return nil }
        let total = Date.now.timeIntervalSince(receiving.from)
        // A strap that lay in a drawer has a hole in its memory. Its share would stand still and then jump.
        guard total < 21 * 86400 else { return nil }
        return total > 0 ? min(max(receiving.reached.timeIntervalSince(receiving.from) / total, 0), 1) : 1
    }

    // MARK: Steps

    private(set) var areStepsDenied = CMPedometer.authorizationStatus() == .denied || CMPedometer.authorizationStatus() == .restricted

    /// Asks for permission the first time.
    func enableSteps() { Task { await loadSteps() } }

    /// The iPhone remembers its steps of the last seven days.
    private func loadSteps() async {
        guard source == .strap, CMPedometer.isStepCountingAvailable() else { return }
        var counted: [(key: DayKey, steps: Int)] = []
        for offset in 0..<7 {
            let key = DayKey.today.advanced(by: -offset), end = min(key.advanced(by: 1).date, .now)
            if let steps = await Self.steps(from: key.date, to: end), steps > 0 { counted.append((key, steps)) }
        }
        areStepsDenied = CMPedometer.authorizationStatus() == .denied
        await settle()
        let changed = counted.compactMap { key, steps in
            var day = day(key)
            guard day.phoneSteps != steps, day.origin == .strap, !day.isEmpty || key == .today else { return nil as Day? }
            day.countSteps(phone: steps)
            return day
        }
        if !changed.isEmpty { await keep(changed) }
    }

    nonisolated private static func steps(from start: Date, to end: Date) async -> Int? {
        let pedometer = CMPedometer()
        return await withCheckedContinuation { continuation in
            pedometer.queryPedometerData(from: start, to: end) { data, _ in continuation.resume(returning: data?.numberOfSteps.intValue) }
        }
    }

    // MARK: Mood

    func moods(on key: DayKey) -> [Mood] {
        guard isMoodEnabled else { return [] }
        return moods.filter { DayKey($0.date) == key }
    }

    func save(_ mood: Mood) {
        var mood = mood
        mood.updated = .now
        moods.removeAll { $0.id == mood.id }
        if !mood.deleted { moods.append(mood) }
        moods.sort { $0.date < $1.date }
        Task {
            try? await store.save(moods: [mood])
            server.push()
        }
    }

    func delete(_ mood: Mood) {
        var mood = mood
        mood.deleted = true
        save(mood)
    }

    func eraseEverything() async {
        await alarm.erase()
        forgetStrap()
        try? await store.erase()
        days = [:]
        moods = []
        lastSync = nil
        for key in ["lastSync", "setup", "mood", "body", "diary", "watched", "shownThrough"] { defaults.removeObject(forKey: key) }
        hasFinishedSetup = false
        Snapshot.clear()
    }
}
