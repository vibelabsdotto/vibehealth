import Foundation

nonisolated enum StrapPhase: Sendable, Equatable {
    /// No strap chosen yet.
    case idle
    case unsupported, bluetoothOff, bluetoothDenied
    case searching, notFound
    /// Found, but another app on this iPhone is talking to it.
    case shared(id: UUID, name: String)
    case found(id: UUID, name: String)
    case connecting
    /// The strap answered the first write with a refusal. It is still bound elsewhere.
    case refused
    /// Chosen strap is out of range. Reconnects on its own.
    case away
    case connected
}

nonisolated enum StrapUpdate: Sendable {
    case phase(StrapPhase)
    case chosen(id: UUID, name: String)
    case heartbeat(Heartbeat)
    case battery(Double)
    case charging(Bool)
    case worn(Bool)
    case doubleTap
    /// History is arriving. `reached` is the newest second stored so far.
    case receiving(from: Date, reached: Date, pace: TransferPace)
    case synced(records: Int)
    case syncFailed(String)
}

/// Where the time goes while history arrives. Holds no measurements.
nonisolated struct TransferPace: Codable, Sendable, Equatable {
    var records = 0
    var chunks = 0
    /// Seconds spent waiting for the strap, and working on the iPhone.
    var strap = 0.0
    var phone = 0.0
    var packetSize = 0
}

/// Speaks the strap's protocol: bond, handshake, history, live heart rate.
actor StrapSession {
    private let link: any StrapLink
    private let store: Store
    private let clock: @Sendable () -> Date
    private let output: AsyncStream<StrapUpdate>.Continuation
    nonisolated let updates: AsyncStream<StrapUpdate>

    private enum Stage { case offline, bonding, handshake, ready }
    private var stage = Stage.offline
    private var sequence: UInt8 = 0
    private var hasChosen = false
    private var clockAttempts = 0

    private var isReceiving = false
    private var pending: [HistoryRecord] = []
    private var received = 0
    private var pace = TransferPace()
    private var chunkBegan = Date.distantPast
    private var firstRecord: Date?
    private var newestRecord: Date?
    /// Newest record when the last portion ended. Without progress there is no next one.
    private var drainedThrough = Date.distantPast
    private var lastActivity = Date.distantPast
    private var lastSync = Date.distantPast
    private var historyLacksHeartRate = false
    private var liveBuffer: [Sample] = []
    private var isForeground = true

    private var searchTimeout: Task<Void, Never>?
    private var bondTimeout: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?

    init(link: any StrapLink, store: Store, clock: @escaping @Sendable () -> Date = { .now }) {
        self.link = link
        self.store = store
        self.clock = clock
        (updates, output) = AsyncStream.makeStream()
    }

    func run(known: UUID?) async {
        hasChosen = known != nil
        link.start(known: known)
        for await event in link.events { await handle(event) }
    }

    // MARK: Requests from the app

    func search() {
        output.yield(.phase(.searching))
        link.search()
        searchTimeout?.cancel()
        searchTimeout = Task {
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { output.yield(.phase(.notFound)) }
        }
    }

    func stopSearching() {
        searchTimeout?.cancel()
        link.stopSearching()
        output.yield(.phase(.idle))
    }

    func choose(_ id: UUID) {
        searchTimeout?.cancel()
        hasChosen = true
        output.yield(.phase(.connecting))
        link.connect(id)
    }

    func forget() {
        hasChosen = false
        stage = .offline
        link.disconnect()
        output.yield(.phase(.idle))
    }

    /// Fetches history now, unless it is already running.
    func sync() {
        guard stage == .ready, !isReceiving else { return }
        beginHistory()
    }

    /// Two short pulses. The strap wants both commands for one reliable buzz.
    func buzz() {
        guard stage == .ready else { return }
        send(.haptics, [2, 3, 0, 0, 0])
        send(.runAlarm, [1])
    }

    func setForeground(_ active: Bool) async {
        isForeground = active
        // In the background the per-second stream would keep the phone awake for nothing,
        // unless this strap's history has no heart rate and the stream is the only source.
        link.setLiveHeartRate(active || historyLacksHeartRate)
        if active { syncIfDue(after: 60) } else { await flushLive() }
    }

    // MARK: Events

    private func handle(_ event: LinkEvent) async {
        switch event {
        case .power(.on): if hasChosen { output.yield(.phase(.away)) }
        case .power(.off): await wentOffline(.bluetoothOff)
        case .power(.denied): await wentOffline(.bluetoothDenied)
        case .power(.unsupported): await wentOffline(.unsupported)
        case .searching: break
        case let .found(id, name, shared):
            searchTimeout?.cancel()
            output.yield(.phase(shared ? .shared(id: id, name: name) : .found(id: id, name: name)))
        case let .connected(id, name):
            output.yield(.phase(.connecting))
            output.yield(.chosen(id: id, name: name))
        case .ready: beginBond()
        case let .written(accepted): written(accepted)
        case let .heartbeat(beat): await heard(beat)
        case let .frames(frames): for frame in frames { await handle(frame) }
        case let .packetSize(size): pace.packetSize = size
        case .disconnected: await wentOffline(hasChosen ? .away : .idle)
        }
    }

    private func wentOffline(_ phase: StrapPhase) async {
        // An unfinished chunk was never acknowledged, so the strap will send it again.
        pending.removeAll()
        isReceiving = false
        stage = .offline
        bondTimeout?.cancel()
        watchdog?.cancel()
        await flushLive()
        output.yield(.phase(phase))
    }

    /// The first confirmed write makes iOS ask for pairing. Nothing else works before it.
    private func beginBond() {
        guard stage == .offline else { return }
        stage = .bonding
        send(.battery, [0])
        bondTimeout?.cancel()
        bondTimeout = Task {
            try? await Task.sleep(for: .seconds(45))
            if !Task.isCancelled, stage == .bonding { refuse() }
        }
    }

    private func refuse() {
        stage = .offline
        output.yield(.phase(.refused))
    }

    private func written(_ accepted: Bool) {
        // Every later write lands here too, so the handshake must run only once per connection.
        guard stage == .bonding else { return }
        bondTimeout?.cancel()
        guard accepted else { return refuse() }
        stage = .handshake
        output.yield(.phase(.connected))
        clockAttempts = 0
        send(.hello, [0])
        send(.versionInfo, [0])
        send(.getClock, [])
        send(.rawRealtime, [0])
        send(.dataRange, [0])
        Task {
            // The link needs a moment before the first transfer.
            try? await Task.sleep(for: .milliseconds(1500))
            guard stage == .handshake else { return }
            stage = .ready
            beginHistory()
        }
    }

    private func handle(_ frame: Frame) async {
        switch frame.type {
        case PacketType.response: response(frame)
        case PacketType.event: event(frame)
        case PacketType.history:
            lastActivity = clock()
            guard isReceiving else { return }
            pending.append(HistoryRecord(frame))
        case PacketType.metadata:
            lastActivity = clock()
            await marker(frame)
        case PacketType.console: lastActivity = clock()
        default: break
        }
    }

    // MARK: History

    private func beginHistory() {
        isReceiving = true
        pending.removeAll(keepingCapacity: true)
        received = 0
        firstRecord = nil
        lastActivity = clock()
        pace = TransferPace(packetSize: pace.packetSize)
        chunkBegan = clock()
        send(.sendHistory, [0])
        watchdog?.cancel()
        watchdog = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled, isReceiving else { return }
                if clock().timeIntervalSince(lastActivity) > 60 {
                    isReceiving = false
                    pending.removeAll()
                    output.yield(.syncFailed("Das Band hat aufgehört zu senden."))
                    return
                }
            }
        }
    }

    private func marker(_ frame: Frame) async {
        guard isReceiving, let marker = HistoryMarker(rawValue: frame.command) else { return }
        switch marker {
        case .start: break
        case .end:
            guard frame.bytes.count >= 25 else { return }
            // Echoed byte for byte. On the wire the block runs into the checksum, that is how the strap sends it.
            let token = Array(frame.bytes[17..<25])
            let arrived = clock()
            pace.chunks += 1
            pace.records += pending.count
            pace.strap += arrived.timeIntervalSince(chunkBegan)
            guard await commit() else {
                isReceiving = false
                output.yield(.syncFailed("Auf dem iPhone ist kein Platz mehr."))
                return
            }
            // Only now may the strap forget these records.
            send(.historyResult, [1] + token)
            chunkBegan = clock()
            pace.phone += chunkBegan.timeIntervalSince(arrived)
        case .complete:
            guard await commit() else { return }
            isReceiving = false
            watchdog?.cancel()
            lastSync = clock()
            output.yield(.synced(records: received))
            // The strap may hand out a deep backlog in portions. Go on at once while there is more.
            if received > 0, let newestRecord, newestRecord > drainedThrough, clock().timeIntervalSince(newestRecord) > 600 {
                drainedThrough = newestRecord
                beginHistory()
            }
        }
    }

    private func commit() async -> Bool {
        guard !pending.isEmpty else { return true }
        var samples: [Sample] = []
        var unknown: [Frame] = []
        for record in pending {
            switch record {
            case let .sample(sample): samples.append(sample)
            case let .unknown(frame): unknown.append(frame)
            }
        }
        do { try await store.save(samples: samples, unknown: unknown) } catch { return false }
        pending.removeAll(keepingCapacity: true)
        received += samples.count
        if !samples.isEmpty, !samples.contains(where: { $0.heartRate != nil }), samples.contains(where: { $0.gravity != nil }) {
            historyLacksHeartRate = true
        }
        if let first = samples.first, let last = samples.last {
            let from = firstRecord ?? Date(timeIntervalSince1970: Double(first.time))
            firstRecord = from
            newestRecord = Date(timeIntervalSince1970: Double(last.time))
            output.yield(.receiving(from: from, reached: Date(timeIntervalSince1970: Double(last.time)), pace: pace))
        }
        return true
    }

    private func syncIfDue(after interval: TimeInterval) {
        guard stage == .ready, !isReceiving, clock().timeIntervalSince(lastSync) > interval else { return }
        beginHistory()
    }

    // MARK: Live

    private func heard(_ beat: Heartbeat) async {
        output.yield(.heartbeat(beat))
        guard beat.worn, (25...230).contains(beat.rate) else { return }
        liveBuffer.append(Sample(time: Int(clock().timeIntervalSince1970), heartRate: beat.rate, rr: beat.rr))
        if liveBuffer.count >= 30 { await flushLive() }
        syncIfDue(after: 15 * 60)
    }

    private func flushLive() async {
        guard !liveBuffer.isEmpty else { return }
        try? await store.save(live: liveBuffer)
        liveBuffer.removeAll(keepingCapacity: true)
    }

    // MARK: Responses and events

    private func response(_ frame: Frame) {
        guard let command = Command(rawValue: frame.command), frame.u8(8) != 0 else { return }
        switch command {
        case .battery:
            if let tenths = frame.u16(9), tenths <= 1000 { output.yield(.battery(Double(tenths) / 10)) }
        case .getClock: checkClock(frame)
        default: break
        }
    }

    /// The strap stamps its records itself. Two request forms exist and only one takes effect, so read back.
    private func checkClock(_ frame: Frame) {
        let now = clock().timeIntervalSince1970
        let candidates = [9, 10].compactMap { frame.u32($0) }.map(Double.init)
        guard let time = candidates.min(by: { abs($0 - now) < abs($1 - now) }) else { return }
        guard abs(time - now) > 30, clockAttempts < 2, !isReceiving else { return }
        clockAttempts += 1
        send(.setClock, UInt32(now).littleEndianBytes + Array(repeating: 0, count: clockAttempts == 1 ? 4 : 5))
        send(.getClock, [])
    }

    private func event(_ frame: Frame) {
        switch BandEvent(rawValue: frame.command) {
        case .batteryLevel:
            if let tenths = frame.u16(17), tenths <= 1000 { output.yield(.battery(Double(tenths) / 10)) }
            if let flags = frame.u8(26) { output.yield(.charging(flags & 1 == 1)) }
        case .chargingOn: output.yield(.charging(true))
        case .chargingOff: output.yield(.charging(false))
        case .wristOn: output.yield(.worn(true))
        case .wristOff: output.yield(.worn(false))
        case .doubleTap: output.yield(.doubleTap)
        case .bonded, nil: break
        }
        // Events are what wakes the app in the background, so they also carry the regular sync.
        syncIfDue(after: 15 * 60)
    }

    private func send(_ command: Command, _ payload: [UInt8]) {
        sequence &+= 1
        link.write(Frame(type: PacketType.command, sequence: sequence, command: command.rawValue, payload: payload))
    }
}
