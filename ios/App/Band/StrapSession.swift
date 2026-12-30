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
    /// A transfer has begun or ended, whatever it brought.
    case transferring(Bool)
    /// History is arriving. `reached` is the newest second stored so far.
    case receiving(from: Date, reached: Date)
    /// The strap's memory begins long ago. Nothing is fetched until `decide` says what should happen to it.
    case oldMemory(since: Date)
    /// Unwanted old records are passing by.
    case skipping(reached: Date)
    case synced(records: Int)
    /// All old memory has been fetched.
    case caughtUp
    /// The strap went silent in the middle. It has already been asked again.
    case stalled
    /// The iPhone could not store what arrived. The strap keeps it.
    case storageFull
    /// False when the strap reports that it writes nothing to its memory.
    case saving(Bool)
    /// How far the strap's own alarm has come.
    case alarm(StrapAlarm)
    /// One line for the strap's diary. Never holds measurements.
    case note(String)
    /// What just passed between app and strap, byte for byte. Only while someone reads along.
    case passed(String)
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

    /// Every new attempt counts as a beginning, because each one needs its own time in the background.
    private var isReceiving = false { didSet { if isReceiving || oldValue { output.yield(.transferring(isReceiving)) } } }
    private var pending: [HistoryRecord] = []
    /// The last transfer stopped inside a chunk. Its rest may still arrive and must not pass for a whole one.
    private var isTorn = false
    private var received = 0
    private var dropped = 0
    private var chunks = 0
    private var began = Date.distantPast
    private var packetSize = 0
    private var firstRecord: Date?
    private var newestRecord: Date?
    /// Newest record when the last portion ended. Without progress there is no next one.
    private var drainedThrough = Date.distantPast
    private var lastActivity = Date.distantPast
    private var lastSync = Date.distantPast
    /// Records from before this moment are not wanted. `nil` while nobody has decided, the distant past to fetch everything.
    private var wantedFrom: Date?
    private var isHeld = false
    /// Transfers in a row that went silent.
    private var stalls = 0
    private let patience: TimeInterval
    /// Transfers in a row that brought nothing at all.
    private var emptyTransfers = 0
    /// True once the strap's own memory has brought current heart rate. Until then the live stream is the only source.
    private var historyDelivers = false
    private var events: [UInt8] = []
    private var complaints: Set<String> = []
    private var liveBuffer: [Sample] = []
    private var isForeground = true
    /// Someone reads along in a terminal.
    private var isWatched = false
    /// What the alarm should be, and what the strap was last told on this connection. `nil` leaves it alone.
    private var alarm: AlarmOrder?
    private var toldAlarm: AlarmOrder?
    private var alarmSequence: UInt8 = 0

    private var searchTimeout: Task<Void, Never>?
    private var bondTimeout: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?

    /// Older than this means the strap lay in a drawer, not that its owner was away for a few days.
    static let oldAfter: TimeInterval = 7 * 86400

    init(link: any StrapLink, store: Store, wantedFrom: Date? = nil, patience: TimeInterval = 20, clock: @escaping @Sendable () -> Date = { .now }) {
        self.link = link
        self.store = store
        self.wantedFrom = wantedFrom
        self.patience = patience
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

    func forget() async {
        hasChosen = false
        if stage == .ready, case .ring = alarm {
            // A strap nobody looks after any more must not go on ringing.
            stopHistory()
            setAlarm(.off)
            try? await Task.sleep(for: .milliseconds(400))
        }
        alarm = nil
        stage = .offline
        wantedFrom = nil
        link.disconnect()
        output.yield(.phase(.idle))
    }

    /// Fetches history now, unless it is already running.
    func sync() {
        guard stage == .ready, !isReceiving, !isHeld else { return }
        beginHistory()
    }

    /// Stops a running transfer. What has not been acknowledged stays on the strap.
    func hold() {
        guard let since = firstRecord ?? newestRecord else { return }
        stopHistory()
        isHeld = true
        output.yield(.oldMemory(since: since))
    }

    /// What should happen to old memory: `.distantPast` fetches it all, any other moment lets go of everything before it.
    func decide(wantedFrom date: Date) {
        wantedFrom = date
        isHeld = false
        guard stage == .ready else { return }
        stopHistory()
        beginHistory()
    }

    /// Two short pulses. The strap wants both commands for one reliable buzz.
    func buzz() {
        guard stage == .ready else { return }
        send(.haptics, [2, 3, 0, 0, 0])
        send(.runAlarm, [1])
    }

    /// Told right away, or as soon as a running transfer is through.
    func setAlarm(_ order: AlarmOrder?) {
        alarm = order
        tellAlarm()
    }

    func setForeground(_ active: Bool) async {
        isForeground = active
        chooseSource()
        if active { syncIfDue(after: 60) } else { await flushLive() }
    }

    /// Shows everything that passes, and fetches the strap's memory every few seconds so that it can be compared with what its wearer does.
    func setWatched(_ watched: Bool) { isWatched = watched }

    /// In the background the per-second stream would keep the phone awake for nothing, unless it is the only source.
    /// Switched in the middle of a transfer, the strap stops sending, so that waits for the end.
    private func chooseSource() { if !isReceiving { link.setLiveHeartRate(isForeground || !historyDelivers) } }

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
        case let .frames(frames): for frame in frames { show(frame, "<"); await handle(frame) }
        case let .packetSize(size): packetSize = size
        case .disconnected: await wentOffline(hasChosen ? .away : .idle)
        }
    }

    private func wentOffline(_ phase: StrapPhase) async {
        // An unfinished chunk was never acknowledged, so the strap will send it again.
        pending.removeAll()
        isTorn = false
        isReceiving = false
        isHeld = false
        stalls = 0
        chooseSource()
        if stage != .offline { note("disconnected") }
        stage = .offline
        toldAlarm = nil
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
        note("connected")
        output.yield(.phase(.connected))
        send(.hello, [0])
        send(.versionInfo, [0])
        setClock()
        tellAlarm()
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
        case PacketType.console:
            lastActivity = clock()
            // Now and then the strap says in plain words why it does not save.
            let text = String(decoding: frame.bytes.dropFirst(7).filter { (32..<127).contains($0) }, as: UTF8.self)
            if ["RTC", "flash", "timestamp"].contains(where: text.contains), complaints.insert(text).inserted, complaints.count < 6 { note("strap says \(text.prefix(160))") }
        default: break
        }
    }

    // MARK: History

    private func beginHistory() {
        isReceiving = true
        pending.removeAll(keepingCapacity: true)
        received = 0
        dropped = 0
        chunks = 0
        firstRecord = nil
        lastActivity = clock()
        began = clock()
        note("history asked, events \(events)")
        events.removeAll()
        send(.sendHistory, [0])
        watchdog?.cancel()
        watchdog = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(patience / 4))
                guard !Task.isCancelled, isReceiving else { return }
                // A strap that needs longer gets longer, up to two minutes.
                if clock().timeIntervalSince(lastActivity) > min(patience * Double(stalls + 1), 120) { return askAgain() }
            }
        }
    }

    /// Nothing is lost when the strap goes silent. It still has everything that was not acknowledged.
    private func askAgain() {
        note("silent after \(chunks) chunks")
        stalls += 1
        if !pending.isEmpty { isTorn = true }
        output.yield(.stalled)
        send(.abortHistory, [0])
        isReceiving = false
        tellAlarm()
        beginHistory()
    }

    private func stopHistory() {
        watchdog?.cancel()
        if !pending.isEmpty { isTorn = true }
        pending.removeAll()
        guard isReceiving else { return }
        isReceiving = false
        send(.abortHistory, [0])
        chooseSource()
        tellAlarm()
    }

    // MARK: Old memory

    private enum Verdict { case keep, drop, stop }

    /// Decides about a complete chunk before anything of it is stored.
    private func judge(_ newest: Date) -> Verdict {
        // The days right before the decision belong to it.
        if let wantedFrom, newest < wantedFrom { return newest < wantedFrom.addingTimeInterval(-Self.oldAfter) ? .drop : .keep }
        if wantedFrom != .distantPast, clock().timeIntervalSince(newest) > Self.oldAfter {
            note("old memory, asked")
            stopHistory()
            isHeld = true
            output.yield(.oldMemory(since: newest))
            return .stop
        }
        return .keep
    }

    private func marker(_ frame: Frame) async {
        guard isReceiving, let marker = HistoryMarker(rawValue: frame.command) else { return }
        switch marker {
        case .start:
            guard isTorn else { return }
            isTorn = false
            pending.removeAll(keepingCapacity: true)
        case .end:
            guard frame.bytes.count >= 25 else { return }
            if isTorn {
                // Without an answer the strap keeps the whole chunk and sends it again.
                isTorn = false
                pending.removeAll(keepingCapacity: true)
                return
            }
            // Echoed byte for byte. On the wire the block runs into the checksum, that is how the strap sends it.
            let token = Array(frame.bytes[17..<25])
            chunks += 1
            if pending.isEmpty { note("empty chunk, token \(Self.hex(token))") }
            if let newest = pending.lazy.compactMap(\.date).max() {
                switch judge(newest) {
                case .keep: break
                case .stop: return
                case .drop:
                    dropped += pending.count
                    if chunks % 200 == 1 { note("skipping, at \(Self.stamp(newest))") }
                    pending.removeAll(keepingCapacity: true)
                    newestRecord = newest
                    output.yield(.skipping(reached: newest))
                }
            }
            guard await commit() else {
                stopHistory()
                // Tries again in a minute.
                lastSync = clock().addingTimeInterval(-14 * 60)
                output.yield(.storageFull)
                return
            }
            // Only now may the strap forget these records.
            send(.historyResult, [1] + token)
        case .complete:
            guard await commit() else { return }
            isReceiving = false
            stalls = 0
            watchdog?.cancel()
            let waited = clock().timeIntervalSince(lastSync)
            lastSync = clock()
            let seconds = Int(clock().timeIntervalSince(began))
            note("complete, \(received) kept, \(dropped) dropped, \(chunks) chunks, \(seconds) s, packets \(packetSize), newest \(newestRecord.map(Self.stamp) ?? "none")")
            if received + dropped > 0 { emptyTransfers = 0 } else if waited > 600 { emptyTransfers += 1 }
            if emptyTransfers > 1 {
                // A worn strap always has something after a quarter of an hour. This one saves nothing, most likely for want of a valid clock.
                historyDelivers = false
                setClock()
                // Set while the clock was wrong, the alarm is worth nothing.
                toldAlarm = nil
                output.yield(.saving(false))
            } else if emptyTransfers == 0 { output.yield(.saving(true)) }
            if emptyTransfers > 0 { send(.dataRange, [0]) }
            // The strap may hand out a deep backlog in portions. Go on at once while there is more.
            var goesOn = false
            if received + dropped > 0, let newestRecord, newestRecord > drainedThrough, clock().timeIntervalSince(newestRecord) > 600 {
                drainedThrough = newestRecord
                goesOn = true
            }
            if received > 0 || !goesOn { output.yield(.synced(records: received)) }
            if wantedFrom == .distantPast, let newestRecord, clock().timeIntervalSince(newestRecord) < 600 {
                // Everything old is here. The next drawer gets its own question.
                wantedFrom = nil
                output.yield(.caughtUp)
            }
            tellAlarm()
            if goesOn { beginHistory() } else { chooseSource() }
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
        if !historyDelivers, let last = samples.last(where: { $0.heartRate != nil }), clock().timeIntervalSince1970 - Double(last.time) < 3600 {
            historyDelivers = true
        }
        if let first = samples.first, let last = samples.last {
            let from = firstRecord ?? Date(timeIntervalSince1970: Double(first.time))
            firstRecord = from
            newestRecord = Date(timeIntervalSince1970: Double(last.time))
            output.yield(.receiving(from: from, reached: Date(timeIntervalSince1970: Double(last.time))))
        }
        return true
    }

    private func syncIfDue(after interval: TimeInterval) {
        guard stage == .ready, !isReceiving, !isHeld, !isRinging, clock().timeIntervalSince(lastSync) > interval else { return }
        beginHistory()
    }

    // MARK: Alarm

    /// Never during a transfer, the strap would fall silent.
    private func tellAlarm() {
        guard stage == .handshake || stage == .ready, !isReceiving, let alarm, alarm != toldAlarm else { return }
        if case let .ring(date) = alarm, date <= clock() { return }
        toldAlarm = alarm
        send(alarm.command, alarm.payload)
        alarmSequence = sequence
        reportAlarm(.sent)
        send(.getAlarm, [1])
    }

    private func reportAlarm(_ proof: StrapAlarm.Proof) {
        if case let .ring(date) = toldAlarm { output.yield(.alarm(StrapAlarm(time: date, proof: proof))) } else { output.yield(.alarm(StrapAlarm(proof: proof))) }
    }

    private func answered(_ command: Command, _ frame: Frame) {
        if command == .getAlarm {
            // Where the time stands in the answer is not known for sure, so it is looked for.
            var isThere = false
            if case let .ring(date) = toldAlarm { isThere = (9..<frame.bytes.count).contains { frame.u32($0) == UInt32(date.timeIntervalSince1970) } }
            note("alarm read back \(Self.hex(frame.bytes.dropFirst(7).dropLast(4))), \(isThere ? "as set" : toldAlarm == .off ? "should be off" : "not as set")")
            if isThere { reportAlarm(.confirmed) }
            return
        }
        let result = frame.u8(8)
        note("\(command) answered \(result.map(String.init) ?? "nothing")")
        guard frame.u8(7) == alarmSequence, command == toldAlarm?.command else { return }
        if result == 1 { reportAlarm(.accepted) } else if result != 2 { reportAlarm(.refused) }
    }

    /// Around the ring the strap has better things to do than to hand over history.
    private var isRinging: Bool {
        guard case let .ring(date) = toldAlarm else { return false }
        return (-60...120).contains(clock().timeIntervalSince(date))
    }

    // MARK: Live

    private func heard(_ beat: Heartbeat) async {
        output.yield(.heartbeat(beat))
        if isWatched { pass("# pulse \(beat.rate) rr \(beat.rr) worn \(beat.worn)") }
        guard beat.worn, (25...230).contains(beat.rate) else { return }
        liveBuffer.append(Sample(time: Int(clock().timeIntervalSince1970), heartRate: beat.rate, rr: beat.rr))
        if liveBuffer.count >= 30 { await flushLive() }
        syncIfDue(after: isWatched && isForeground ? 15 : 15 * 60)
    }

    private func flushLive() async {
        guard !liveBuffer.isEmpty else { return }
        try? await store.save(live: liveBuffer)
        liveBuffer.removeAll(keepingCapacity: true)
    }

    // MARK: Responses and events

    private func response(_ frame: Frame) {
        guard let command = Command(rawValue: frame.command) else { return }
        switch command {
        // The answer to `hello` holds key material and stays out of the diary.
        case .versionInfo, .dataRange, .getClock: note("\(command) \(Self.hex(frame.bytes.dropFirst(7).prefix(80)))")
        case .setAlarm, .getAlarm, .disableAlarm: answered(command, frame)
        case .setClock, .abortHistory, .sendHistory: note("\(command) answered \(frame.u8(8).map(String.init) ?? "nothing")")
        default: break
        }
        if command == .battery, frame.u8(8) != 0, let tenths = frame.u16(9), tenths <= 1000 { output.yield(.battery(Double(tenths) / 10)) }
    }

    /// The strap stamps its records itself, and without a valid clock it saves none at all. An empty battery loses the clock.
    /// Two forms of the command exist and a strap takes only one of them, so it gets both, every time.
    private func setClock() {
        let now = UInt32(clock().timeIntervalSince1970).littleEndianBytes
        send(.setClock, now + Array(repeating: 0, count: 4))
        send(.setClock, now + Array(repeating: 0, count: 5))
        send(.getClock, [0])
    }

    private func event(_ frame: Frame) {
        if events.count < 20 { events.append(frame.command) }
        switch BandEvent(rawValue: frame.command) {
        case .batteryLevel:
            if let tenths = frame.u16(17), tenths <= 1000 { output.yield(.battery(Double(tenths) / 10)) }
            if let flags = frame.u8(26) { output.yield(.charging(flags & 1 == 1)) }
        case .chargingOn: output.yield(.charging(true))
        case .chargingOff: output.yield(.charging(false))
        case .wristOn: output.yield(.worn(true))
        case .wristOff: output.yield(.worn(false))
        case .doubleTap: output.yield(.doubleTap)
        case .alarmRang: note("alarm rang")
        case .bonded, nil: break
        }
        // Events are what wakes the app in the background, so they also carry the regular sync.
        syncIfDue(after: 15 * 60)
    }

    private func note(_ line: String) {
        output.yield(.note(line))
        if isWatched { pass("# \(line)") }
    }

    private func show(_ frame: Frame, _ direction: String) {
        // The answer to `hello` holds key material and never leaves the iPhone.
        guard isWatched, frame.type != PacketType.response || frame.command != Command.hello.rawValue else { return }
        pass("\(direction) \(Self.hex(frame.bytes))")
    }

    private func pass(_ line: String) { output.yield(.passed("\(String(format: "%.3f", clock().timeIntervalSince1970)) \(line)")) }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
    private static func stamp(_ date: Date) -> String { date.ISO8601Format() }

    private func send(_ command: Command, _ payload: [UInt8]) {
        sequence &+= 1
        let frame = Frame(type: PacketType.command, sequence: sequence, command: command.rawValue, payload: payload)
        show(frame, ">")
        link.write(frame)
    }
}
