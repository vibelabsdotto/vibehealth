import Foundation
import Network
import Observation
import UIKit

/// Keeps a copy on your own server. The iPhone stays the original.
@Observable final class ServerSync {
    enum State: Equatable {
        case signedOut
        case upToDate, syncing
        case offline, unreachable
        /// The server no longer accepts this iPhone's key.
        case expired
    }

    struct Client: Codable, Identifiable, Equatable {
        var id: String
        var name: String
        var created: Double
        var used: Double?
    }

    struct Failure: LocalizedError {
        var status: Int
        var message: String
        var errorDescription: String? { message }
    }

    private struct Problem: Decodable { var error: String }

    static let standard = URL(string: "https://vibehealth.vibelabs.to")!

    private(set) var state = State.signedOut
    private(set) var lastSuccess: Date?
    var address: URL { didSet { defaults.set(address.absoluteString, forKey: "server") } }
    /// False for sample data. It never leaves the iPhone.
    let isAvailable: Bool
    var isSignedIn: Bool { state != .signedOut && state != .expired }

    /// Called with the first day that arrived from the server.
    @ObservationIgnored var onRestore: (DayKey?) async -> Void = { _ in }
    private let defaults: UserDefaults
    private let session: URLSession
    private var store: Store?
    private var moodEnabled = true
    private var token: String?
    /// What happened between iPhone and strap, without any measurements. The server writes it to its log.
    @ObservationIgnored var diary: [String] = []
    /// What passes between app and strap, on its way to whoever reads along.
    private var passed: [String] = []
    private var passing: Task<Void, Never>?
    private var task: Task<Void, Never>?
    private var isRepeatNeeded = false
    private let monitor = NWPathMonitor()

    init(isAvailable: Bool, defaults: UserDefaults) {
        self.isAvailable = isAvailable
        self.defaults = defaults
        address = defaults.string(forKey: "server").flatMap(URL.init(string:)) ?? Self.standard
        lastSuccess = defaults.object(forKey: "serverSuccess") as? Date
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
        if isAvailable, let token = Keychain.read("server") {
            self.token = token
            state = .upToDate
        }
    }

    func start(store: Store, moodEnabled: Bool) {
        self.store = store
        self.moodEnabled = moodEnabled
        guard isAvailable else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            let isOnline = path.status == .satisfied
            Task { @MainActor in self?.connectionChanged(isOnline: isOnline) }
        }
        monitor.start(queue: .main)
        push()
    }

    private func connectionChanged(isOnline: Bool) {
        guard isSignedIn else { return }
        if isOnline { push() } else { state = .offline }
    }

    func settingsChanged(moodEnabled: Bool) {
        self.moodEnabled = moodEnabled
        push()
    }

    // MARK: Account

    func signIn(appleToken: String) async throws { try await signIn(path: "api/session/apple", body: ["identityToken": appleToken]) }
    func signIn(code: String) async throws { try await signIn(path: "api/session/code", body: ["code": code]) }

    private func signIn(path: String, body: [String: String]) async throws {
        struct Answer: Decodable { var token: String }
        var body = body
        body["device"] = UIDevice.current.model
        let answer: Answer = try await request("POST", path, body: body, authorized: false)
        token = answer.token
        Keychain.write(answer.token, "server")
        defaults.removeObject(forKey: "serverCursor")
        state = .upToDate
        try? await store?.markEverythingUnsent()
        push()
    }

    func signOut() async {
        struct Empty: Decodable {}
        let _: Empty? = try? await request("DELETE", "api/session", body: Optional<String>.none)
        forget()
    }

    func deleteServerData() async throws {
        struct Empty: Decodable {}
        let _: Empty = try await request("DELETE", "api/account", body: Optional<String>.none)
        forget()
    }

    private func forget() {
        task?.cancel()
        task = nil
        passing?.cancel()
        passed = []
        token = nil
        Keychain.remove("server")
        lastSuccess = nil
        defaults.removeObject(forKey: "serverSuccess")
        defaults.removeObject(forKey: "serverCursor")
        state = .signedOut
    }

    // MARK: AI clients

    struct ConnectCode: Decodable, Equatable { var code: String; var expires: Double }
    func connectCode() async throws -> ConnectCode { try await request("POST", "api/connect-code", body: [String: String]()) }
    func accessToken(name: String) async throws -> String {
        struct Answer: Decodable { var token: String }
        let answer: Answer = try await request("POST", "api/tokens", body: ["name": name])
        return answer.token
    }
    func clients() async throws -> [Client] { try await request("GET", "api/clients", body: Optional<String>.none) }
    func remove(_ client: Client) async throws {
        struct Empty: Decodable {}
        let _: Empty = try await request("DELETE", "api/clients/\(client.id)", body: Optional<String>.none)
    }

    // MARK: Sync

    func push() {
        guard isAvailable, token != nil, state != .expired, let store else { return }
        guard task == nil else { isRepeatNeeded = true; return }
        task = Task {
            await run(store)
            task = nil
            if isRepeatNeeded { isRepeatNeeded = false; push() }
        }
    }

    /// Sends a line within a second. Without a connection about eight hours wait, a night in flight mode.
    func show(_ line: String) {
        guard isAvailable, isSignedIn else { return }
        passed.append(line)
        if passed.count > 40_000 { passed.removeFirst(1000) }
        guard passing == nil else { return }
        passing = Task {
            struct Accepted: Decodable {}
            while !Task.isCancelled, isSignedIn, !passed.isEmpty {
                try? await Task.sleep(for: .seconds(1))
                let lines = Array(passed.prefix(1000))
                passed.removeFirst(lines.count)
                do { let _: Accepted = try await request("POST", "api/strap", body: ["lines": lines]) } catch {
                    guard !Task.isCancelled else { break }
                    passed = lines + passed
                    try? await Task.sleep(for: .seconds(10))
                }
            }
            passing = nil
        }
    }

    private struct Upload: Encodable {
        var days: [Day]
        /// `[time, average, lowest, highest]`, heart rate in tenths for the average.
        var minutes: [[Int]]
        var moods: [Mood]
        var moodEnabled: Bool
        var timeZone: String
        var diary: [String]
    }

    private struct Changes: Decodable {
        var days: [Day]
        var minutes: [[Int]]
        var moods: [Mood]
        var cursor: Int
        var isComplete: Bool
    }

    private func run(_ store: Store) async {
        do {
            // Days change every minute while the strap is live, which is no reason to talk about it.
            if lastSuccess == nil { state = .syncing }
            var isFirst = true
            while !Task.isCancelled {
                let outbox = try await store.outbox()
                guard isFirst || !outbox.isEmpty else { break }
                if outbox.minutes.count > 500 { state = .syncing }
                struct Accepted: Decodable {}
                let upload = Upload(days: outbox.days, minutes: outbox.minutes.map { [$0.time, Int(($0.rate * 10).rounded()), $0.low, $0.high] },
                                    moods: outbox.moods, moodEnabled: moodEnabled, timeZone: TimeZone.current.identifier, diary: diary)
                let _: Accepted = try await request("POST", "api/sync", body: upload)
                try await store.markSent(outbox)
                isFirst = false
                if outbox.minutes.count < 5000 && outbox.days.count < 60 { break }
            }
            var hasNews = false, first: DayKey?
            while !Task.isCancelled {
                let cursor = defaults.integer(forKey: "serverCursor")
                let changes: Changes = try await request("GET", "api/changes?since=\(cursor)", body: Optional<String>.none)
                if !(changes.days.isEmpty && changes.minutes.isEmpty && changes.moods.isEmpty) {
                    hasNews = true
                    first = ([first] + changes.days.map(\.key)).compactMap { $0 }.min()
                    try await store.save(minutes: changes.minutes.filter { $0.count == 4 }.map {
                        Minute(time: $0[0], rate: Double($0[1]) / 10, low: $0[2], high: $0[3], motion: 0)
                    }, sent: true)
                    try await store.merge(days: changes.days)
                    try await store.save(moods: changes.moods, sent: true)
                }
                defaults.set(changes.cursor, forKey: "serverCursor")
                if changes.isComplete { break }
            }
            guard !Task.isCancelled, token != nil else { return }
            lastSuccess = .now
            defaults.set(lastSuccess, forKey: "serverSuccess")
            state = .upToDate
            if hasNews { await onRestore(first) }
        } catch let failure as Failure where failure.status == 401 {
            state = .expired
        } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code) {
            state = .offline
        } catch is CancellationError {
        } catch {
            if token != nil { state = .unreachable }
        }
    }

    private func request<Answer: Decodable>(_ method: String, _ path: String, body: (some Encodable)?, authorized: Bool = true) async throws -> Answer {
        var request = URLRequest(url: URL(string: path, relativeTo: address.appending(path: "/"))!)
        request.httpMethod = method
        if authorized, let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try Coding.encoder.encode(body)
        }
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw Failure(status: status, message: (try? JSONDecoder().decode(Problem.self, from: data))?.error
                ?? String(localized: "Server gerade nicht erreichbar."))
        }
        return try Coding.decoder.decode(Answer.self, from: data)
    }
}
