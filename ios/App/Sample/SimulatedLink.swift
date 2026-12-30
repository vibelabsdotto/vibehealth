import Foundation

/// A strap made of software. Speaks the real protocol frame by frame, so everything above the radio is the same code.
nonisolated final class SimulatedLink: StrapLink, @unchecked Sendable {
    struct Behavior: Sendable {
        var power = LinkEvent.Power.on
        /// Seconds until the strap is found. `nil` never finds one.
        var discovery: Double? = 2.5
        var isShared = false
        var refuses = false
        var isInRange = true
        /// Recorded time that waits on the strap.
        var backlog: TimeInterval = 10 * 3600
        /// Pause after each chunk, to make the transfer watchable.
        var pace: Double = 0.02
        /// Seconds since the strap was put into a drawer. Its memory then holds that afternoon, a while off the wrist, and today.
        var drawer: TimeInterval?
        /// So many transfers go silent in the middle.
        var stalls = 0
        /// The battery was empty. Without a clock the strap saves nothing, and it takes only the longer form of the command.
        var hasLostClock = false
        /// Without it the strap takes an alarm but does not say which one it has.
        var readsAlarmBack = true
    }

    static let id = UUID(uuidString: "00000000-0000-4000-8000-000000000040")!
    let events: AsyncStream<LinkEvent>
    private let output: AsyncStream<LinkEvent>.Continuation
    private let queue = DispatchQueue(label: "to.vibelabs.vibehealth.simulated")
    private let behavior: Behavior
    private let world: SampleWorld
    private var stored: [Sample] = []
    /// Everything before `acknowledged` is forgotten, `read` is where the running transfer stands.
    private var acknowledged = 0
    private var read = 0
    private var chunk = 0
    private var sent = 0
    private var hasClock: Bool
    private var isSending = false
    private var transfers = 0
    private var liveRate = true
    /// Seconds of its own alarm, 0 is off.
    private var alarm: UInt32 = 0
    private var timer: DispatchSourceTimer?

    init(behavior: Behavior = .init(), world: SampleWorld = .init()) {
        self.behavior = behavior
        self.world = world
        hasClock = !behavior.hasLostClock
        (events, output) = AsyncStream.makeStream()
    }

    func start(known: UUID?) {
        output.yield(.power(behavior.power))
        guard case .on = behavior.power, known != nil, behavior.isInRange else { return }
        after(0.4) { $0.attach() }
    }

    func search() {
        guard case .on = behavior.power, let delay = behavior.discovery else { return }
        after(delay) { link in
            link.output.yield(.found(id: Self.id, name: "WHOOP 4A0BEISPIEL", shared: link.behavior.isShared))
        }
    }

    func stopSearching() {}
    func connect(_ id: UUID) { after(0.8) { $0.attach() } }
    func setLiveHeartRate(_ enabled: Bool) {
        queue.async { [self] in
            // The real strap falls silent when this happens during a transfer.
            if enabled != liveRate { isSending = false }
            liveRate = enabled
        }
    }

    func disconnect() {
        queue.async { self.timer?.cancel() }
        output.yield(.disconnected)
    }

    func write(_ frame: Frame) {
        queue.async { [self] in
            output.yield(.written(accepted: !behavior.refuses))
            guard !behavior.refuses, let command = Command(rawValue: frame.command) else { return }
            let origin = frame.sequence
            switch command {
            case .battery:
                respond(command, origin, UInt16(740).littleEndianBytes)
                startLive()
            case .getClock: respond(command, origin, UInt32(hasClock ? Date.now.timeIntervalSince1970 : 0).littleEndianBytes)
            case .setClock:
                if frame.bytes.count == Frame(type: PacketType.command, sequence: 0, command: 0, payload: Array(repeating: 0, count: 9)).bytes.count { hasClock = true }
                respond(command, origin, [])
            case .sendHistory:
                guard hasClock else { return marker(.complete) }
                if stored.isEmpty {
                    if let drawer = behavior.drawer {
                        let left = Date.now.addingTimeInterval(-drawer)
                        stored = world.samples(from: left.addingTimeInterval(-9000), to: left)
                        stored += world.samples(from: left, to: left.addingTimeInterval(20 * 3600)).map { Sample(time: $0.time, gravity: SIMD3(0, 0, 1), worn: false) }
                    }
                    stored += world.samples(from: .now.addingTimeInterval(-behavior.backlog), to: .now)
                } else if let last = stored.last {
                    stored += world.samples(from: Date(timeIntervalSince1970: Double(last.time + 1)), to: .now)
                }
                read = acknowledged
                isSending = true
                transfers += 1
                sent = 0
                marker(.start)
                sendChunk()
            case .historyResult:
                guard isSending else { return }
                read += chunk
                acknowledged = read
                queue.asyncAfter(deadline: .now() + behavior.pace) { [self] in sendChunk() }
            case .abortHistory: isSending = false
            case .setAlarm:
                guard let time = frame.u32(8), Double(time) > Date.now.timeIntervalSince1970 else { return respond(command, origin, [], result: 0) }
                alarm = time
                respond(command, origin, [])
                queue.asyncAfter(deadline: .now() + Date(timeIntervalSince1970: Double(time)).timeIntervalSinceNow) { [weak self] in self?.ring(time) }
            case .getAlarm: respond(command, origin, [1] + (behavior.readsAlarmBack ? alarm : 0).littleEndianBytes + [0, 0])
            case .disableAlarm:
                alarm = 0
                respond(command, origin, [])
            default: respond(command, origin, [1])
            }
        }
    }

    private func after(_ seconds: Double, _ action: @escaping @Sendable (SimulatedLink) -> Void) {
        queue.asyncAfter(deadline: .now() + seconds) { [weak self] in if let self { action(self) } }
    }

    private func attach() {
        output.yield(.connected(id: Self.id, name: "WHOOP 4A0BEISPIEL"))
        after(0.6) { $0.output.yield(.ready) }
    }

    private func respond(_ command: Command, _ origin: UInt8, _ body: [UInt8], result: UInt8 = 1) {
        emit([Frame(type: PacketType.response, sequence: 0, command: command.rawValue, payload: [origin, result] + body)])
    }

    private func ring(_ time: UInt32) {
        guard alarm == time else { return }
        alarm = 0
        emit([Frame(type: PacketType.event, sequence: 0, command: BandEvent.alarmRang.rawValue, payload: time.littleEndianBytes)])
    }

    /// Sends through a real reassembler in radio-sized pieces.
    private func emit(_ frames: [Frame]) {
        var reassembler = Reassembler()
        let bytes = frames.flatMap(\.bytes)
        var result: [Frame] = []
        for start in stride(from: 0, to: bytes.count, by: 180) {
            result += reassembler.feed(Data(bytes[start..<min(start + 180, bytes.count)]))
        }
        output.yield(.frames(result))
    }

    private func marker(_ marker: HistoryMarker) {
        // Time, subseconds, reserved, trim cursor.
        let payload = UInt32(Date.now.timeIntervalSince1970).littleEndianBytes + [0, 0, 0, 0, 0, 0] + UInt32(read).littleEndianBytes
        emit([Frame(type: PacketType.metadata, sequence: 0, command: marker.rawValue, payload: payload)])
    }

    private func sendChunk() {
        guard isSending, transfers > behavior.stalls || sent == 0 else { return }
        sent += 1
        guard read < stored.count else {
            isSending = false
            return marker(.complete)
        }
        let batch = stored[read..<min(read + 600, stored.count)]
        chunk = batch.count
        emit(batch.map(Self.record))
        marker(.end)
    }

    /// A version 24 history record.
    static func record(_ sample: Sample) -> Frame {
        var payload = [UInt8](repeating: 0, count: 93)
        func put(_ bytes: [UInt8], at offset: Int) { payload.replaceSubrange((offset - 7)..<(offset - 7 + bytes.count), with: bytes) }
        put(UInt32(sample.time).littleEndianBytes, at: 11)
        put([UInt8(clamping: sample.heartRate ?? 0), UInt8(sample.rr.count)], at: 21)
        for (index, interval) in sample.rr.prefix(5).enumerated() { put(UInt16(interval).littleEndianBytes, at: 23 + 2 * index) }
        if let gravity = sample.gravity {
            for axis in 0..<3 { put(gravity[axis].bitPattern.littleEndianBytes, at: 40 + 4 * axis) }
        }
        put(UInt16(sample.skinTemperatureRaw ?? 334).littleEndianBytes, at: 76)
        put(sample.oxygen.map { [1, 11, 2, 8, 0, 0, UInt8($0)] } ?? [1, 12, 2, 12], at: 80)
        put((sample.stepCounter.map(UInt32.init) ?? .max).littleEndianBytes, at: 92)
        return Frame(type: PacketType.history, sequence: 24, command: 0, payload: payload)
    }

    private func startLive() {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.5, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self, liveRate else { return }
            let now = Date.now
            guard let sample = world.samples(from: now, to: now.addingTimeInterval(1.5)).first else { return }
            let rate = (sample.heartRate ?? 60) + Int.random(in: -1...1)
            output.yield(.heartbeat(Heartbeat(rate: rate, rr: [60_000 / max(rate, 30)])))
        }
        timer.resume()
        self.timer = timer
    }
}
