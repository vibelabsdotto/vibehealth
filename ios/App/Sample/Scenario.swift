#if DEBUG
import Foundation

/// Launch arguments such as `-scenario noBluetooth` open the app in a state that is hard to reach by hand.
enum Scenario: String {
    case clear, haze, overcast, today, fresh, firstNights, noNight, noBluetooth, denied, away, shared, notFound, refused, imported, drawer, receiving, syncFailed, server, setup

    static var fromArguments: Scenario? { UserDefaults.standard.string(forKey: "scenario").flatMap(Scenario.init) }

    func makeModel() async -> AppModel? {
        var world = SampleWorld(), behavior = SimulatedLink.Behavior(backlog: 1800), days = 400
        switch self {
        case .clear: world.seed = Self.seed { $0 >= 74 }
        case .haze: world.seed = Self.seed { (42...60).contains($0) }
        case .overcast: world.seed = Self.seed { $0 < 30 }
        case .firstNights: days = 1
        case .noBluetooth: behavior.power = .off
        case .denied: behavior.power = .denied
        case .away: behavior.isInRange = false
        case .shared: behavior.isShared = true
        case .notFound: behavior.discovery = nil
        case .refused: behavior.refuses = true
        case .syncFailed: behavior.breaksOff = true
        case .receiving: behavior.backlog = 3 * 86400; behavior.pace = 0.05; days = 0
        default: break
        }
        switch self {
        case .fresh, .shared, .notFound, .refused, .setup, .server:
            // Behaves like a new iPhone, but with a strap made of software.
            let defaults = UserDefaults(suiteName: "scenario")!
            if !UserDefaults.standard.bool(forKey: "keep") {
                defaults.removePersistentDomain(forName: "scenario")
                Keychain.remove("server")
            }
            if let address = UserDefaults.standard.string(forKey: "serverAddress") { defaults.set(address, forKey: "server") }
            guard let store = try? Store.onDisk(named: "scenario") else { return nil }
            if !UserDefaults.standard.bool(forKey: "keep") { try? await store.erase() }
            behavior.backlog = 26 * 3600
            if self == .server { defaults.set(true, forKey: "setup") }
            return AppModel(source: .strap, store: store, link: SimulatedLink(behavior: behavior, world: world), defaults: defaults,
                            server: ServerSync(isAvailable: true, defaults: defaults))
        case .imported, .drawer:
            // Only what a WHOOP account hands out: no pulse over the day, no course of the night.
            behavior.isInRange = self == .drawer
            behavior.drawer = 333 * 86400
            // `-stubborn YES`: a strap that keeps its old memory although it was told to let go.
            if UserDefaults.standard.bool(forKey: "stubborn") { behavior.trim = .isIgnored }
            behavior.backlog = 900
            behavior.pace = 0.2
            guard let model = try? await Host.sample(world: world, days: 0, behavior: behavior), let store = try? Store.onDisk(named: "sample") else { return nil }
            let days = world.history(days: days, until: .now).days.map { day in
                var day = day
                day.origin = .whoop
                day.curve.values = []
                if let night = day.night {
                    day.night?.totals = [Stage.awake, .rem, .light, .deep].map(night.minutes)
                    day.night?.spans = []
                }
                return day
            }
            try? await store.save(days: days, sent: true)
            return model
        case .noNight:
            // The strap lay on the nightstand.
            behavior.isInRange = false
            guard let model = try? await Host.sample(world: world, days: days, behavior: behavior), let store = try? Store.onDisk(named: "sample") else { return nil }
            if var day = world.history(days: 40, until: .now).days.last {
                (day.night, day.score, day.hrv, day.restingRate, day.respiration, day.skinRaw) = (nil, nil, nil, nil, nil, nil)
                (day.sleepNeed, day.sleepPerformance) = (nil, nil)
                try? await store.save(days: [day], sent: true)
            }
            return model
        default:
            return try? await Host.sample(world: world, days: days, behavior: behavior)
        }
    }

    private static func seed(where matches: (Int) -> Bool) -> UInt64 {
        (1...80).first { seed in
            SampleWorld(seed: UInt64(seed)).history(days: 30, until: .now).days.last?.score.map(matches) ?? false
        }.map(UInt64.init) ?? 7
    }
}
#endif
