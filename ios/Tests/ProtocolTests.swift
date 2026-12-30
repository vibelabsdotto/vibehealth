import Foundation
import Testing
@testable import VibeHealth

@Suite struct ProtocolTests {
    @Test func checksumsMatchReferenceValues() {
        let text = Array("123456789".utf8)
        #expect(Checksum.crc8(text[...]) == 0xF4)
        #expect(Checksum.crc32(text[...]) == 0xCBF4_3926)
    }

    @Test func frameSurvivesTheWire() throws {
        let frame = Frame(type: 35, sequence: 9, command: 26, payload: [0])
        #expect(frame.bytes.count == 12)
        #expect(Frame(frame.bytes) == frame)
        var broken = frame.bytes
        broken[7] ^= 1
        #expect(Frame(broken) == nil)
    }

    @Test func reassemblerHandlesNoiseAndAnySplit() {
        let frames = (0..<20).map { Frame(type: 47, sequence: 24, command: 0, payload: Array(repeating: UInt8($0), count: 40)) }
        let bytes: [UInt8] = [1, 2, 0xAA, 3] + frames.flatMap(\.bytes)
        for size in [1, 7, 20, 180, 1000] {
            var reassembler = Reassembler()
            var received: [Frame] = []
            for start in stride(from: 0, to: bytes.count, by: size) {
                received += reassembler.feed(Data(bytes[start..<min(start + size, bytes.count)]))
            }
            #expect(received == frames, "split into \(size)")
        }
    }

    @Test func historyRecordRoundTrip() {
        let sample = Sample(time: 1_798_000_000, heartRate: 58, rr: [1030, 1051], gravity: SIMD3(0.1, 0.2, 0.97), skinTemperatureRaw: 331, stepCounter: 5210, oxygen: 96, redRaw: 0, infraredRaw: 0)
        guard case let .sample(decoded) = HistoryRecord(SimulatedLink.record(sample)) else { Issue.record("not decoded"); return }
        #expect(decoded == sample)
    }

    @Test func sampleAsALine() {
        #expect(Sample(time: 1_798_000_000, heartRate: 58, rr: [1030, 1051], gravity: SIMD3(0.1, 0.2, 0.97), skinTemperatureRaw: 331, stepCounter: 5210).line
            == "1798000000,58,1030|1051,0.100,0.200,0.970,331,,5210")
        #expect(Sample(time: 1).line == "1,,,,,,,,")
    }

    @Test func motionOnlyRecordIsRead() {
        var payload = [UInt8](repeating: 0, count: 73)
        payload.replaceSubrange(4..<8, with: UInt32(1_798_000_000).littleEndianBytes)
        payload.replaceSubrange(70..<72, with: Int16(16384).littleEndianBytes)
        let frame = Frame(type: 47, sequence: 25, command: 0, payload: payload)
        #expect(frame.bytes.count == 84)
        guard case let .sample(sample) = HistoryRecord(frame) else { Issue.record("not decoded"); return }
        #expect(sample.heartRate == nil)
        #expect(sample.gravity == SIMD3(0, 0, 1))
    }

    @Test func unknownLayoutIsKept() {
        let frame = Frame(type: 47, sequence: 77, command: 0, payload: Array(repeating: 1, count: 60))
        guard case .unknown(frame) = HistoryRecord(frame) else { Issue.record("must stay raw"); return }
    }

    @Test func standardHeartRateMeasurement() {
        let beat = Heartbeat(measurement: Data([0x16, 64, 0x00, 0x04]))
        #expect(beat == Heartbeat(rate: 64, rr: [1000], worn: true))
        #expect(Heartbeat(measurement: Data([0x04, 0]))?.worn == false)
    }

    @Test func wholeSessionStoresBeforeItAcknowledges() async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite")
        let link = SimulatedLink(behavior: .init(discovery: 0, backlog: 3600, pace: 0))
        let session = StrapSession(link: link, store: store)
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        var records = 0
        for await update in session.updates {
            if case let .synced(count) = update { records = count; break }
            if case .stalled = update { Issue.record("stalled"); break }
        }
        #expect((3595...3605).contains(records))
        let now = Int(Date.now.timeIntervalSince1970)
        #expect(try await store.samples(in: (now - 4000)..<(now + 10)).count >= records)
        #expect(try await store.minutes(in: (now - 4000)..<(now + 10)).count >= 59)
    }

    /// A strap from a drawer: nothing is fetched before the user decides. Letting go drops the old and keeps the last days.
    @Test(.timeLimit(.minutes(1))) func oldMemoryIsLetGo() async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite")
        let link = SimulatedLink(behavior: .init(discovery: 0, backlog: 300, pace: 0, drawer: 300 * 86400))
        let session = StrapSession(link: link, store: store)
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        let now = Date.now, today = Int(now.timeIntervalSince1970) - 86400
        var asked = 0, skipped = false
        for await update in session.updates {
            switch update {
            case let .oldMemory(since):
                asked += 1
                #expect(now.timeIntervalSince(since) > 299 * 86400)
                #expect(try await store.samples(in: 0..<today).isEmpty)
                await session.decide(wantedFrom: now)
            case .skipping: skipped = true
            case .stalled: Issue.record("stalled")
            default: break
            }
            if case .synced = update { break }
        }
        #expect(asked == 1)
        #expect(skipped)
        #expect(try await store.samples(in: 0..<today).isEmpty)
        #expect(try await store.samples(in: today..<today + 90000).count > 290)
    }

    /// A strap whose battery was empty has lost its clock and saves nothing until it gets a new one.
    @Test(.timeLimit(.minutes(1))) func lostClockIsSet() async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite")
        let link = SimulatedLink(behavior: .init(discovery: 0, backlog: 300, pace: 0, hasLostClock: true))
        let session = StrapSession(link: link, store: store)
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        var records = 0
        for await update in session.updates {
            if case let .synced(count) = update { records = count; break }
        }
        #expect((295...310).contains(records))
    }

    /// Nobody has to press a button when the strap goes silent.
    @Test(.timeLimit(.minutes(1))) func silentTransferIsRepeated() async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite")
        let session = StrapSession(link: SimulatedLink(behavior: .init(discovery: 0, backlog: 3600, pace: 0, stalls: 2)), store: store, patience: 0.4)
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        var stalls = 0
        for await update in session.updates {
            if case .stalled = update { stalls += 1 }
            if case .synced = update { break }
        }
        #expect(stalls == 2)
        let now = Int(Date.now.timeIntervalSince1970)
        #expect((3595...3610).contains(try await store.samples(in: (now - 4000)..<(now + 10)).count))
    }

    /// Leaving the app switches the live pulse off, but only once the transfer is through.
    @Test(.timeLimit(.minutes(1))) func leavingTheAppDoesNotStopATransfer() async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite")
        let session = StrapSession(link: SimulatedLink(behavior: .init(discovery: 0, backlog: 6000, pace: 0.1)), store: store)
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        var hasLeft = false
        for await update in session.updates {
            if case .receiving = update, !hasLeft {
                hasLeft = true
                await session.setForeground(false)
            }
            if case .stalled = update { Issue.record("stalled"); break }
            if case .synced = update { break }
        }
        #expect(hasLeft)
    }

    /// Reading along shows what passes in both directions, but never the answer that holds the strap's keys.
    @Test(.timeLimit(.minutes(1))) func readingAlong() async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite")
        let session = StrapSession(link: SimulatedLink(behavior: .init(discovery: 0, backlog: 60, pace: 0)), store: store)
        await session.setWatched(true)
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        var lines: [[Substring]] = []
        for await update in session.updates {
            if case let .passed(line) = update { lines.append(line.split(separator: " ", maxSplits: 2)) }
            if case .synced = update { break }
        }
        func begins(_ direction: Substring, _ type: UInt8, _ command: Command? = nil) -> Int {
            lines.count { line in
                let hex = line[2]
                return line[1] == direction && hex.dropFirst(8).hasPrefix(String(format: "%02x", type))
                    && (command == nil || hex.dropFirst(12).hasPrefix(String(format: "%02x", command!.rawValue)))
            }
        }
        #expect(begins(">", PacketType.command, .hello) == 1)
        #expect(begins("<", PacketType.response, .hello) == 0)
        #expect(begins("<", PacketType.history) >= 60)
        #expect(lines.contains { $0[1] == "#" && $0[2].hasPrefix("complete") })
    }

    @Test(.timeLimit(.minutes(1))) func oldMemoryIsFetchedOnRequest() async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite")
        let link = SimulatedLink(behavior: .init(discovery: 0, backlog: 300, pace: 0, drawer: 300 * 86400))
        let session = StrapSession(link: link, store: store)
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        let past = Int(Date.now.timeIntervalSince1970) - 86400
        for await update in session.updates {
            if case .oldMemory = update { await session.decide(wantedFrom: .distantPast) }
            if case .caughtUp = update { break }
        }
        #expect(try await store.samples(in: 0..<past).count > 9000)
    }
}

/// Plays back what a strap does after a transfer was stopped inside a chunk: it finishes the chunk first.
private nonisolated final class StubbornLink: StrapLink, @unchecked Sendable {
    let events: AsyncStream<LinkEvent>
    private let output: AsyncStream<LinkEvent>.Continuation
    private let queue = DispatchQueue(label: "stubborn")
    private let samples: [Sample]
    private var transfers = 0, acknowledged = 0
    private(set) var answers = 0

    init(samples: [Sample]) {
        self.samples = samples
        (events, output) = AsyncStream.makeStream()
    }

    func start(known: UUID?) {
        output.yield(.connected(id: SimulatedLink.id, name: "WHOOP"))
        output.yield(.ready)
    }
    func search() {}
    func stopSearching() {}
    func connect(_ id: UUID) {}
    func setLiveHeartRate(_ enabled: Bool) {}
    func disconnect() {}

    func write(_ frame: Frame) {
        queue.async { [self] in
            output.yield(.written(accepted: true))
            switch Command(rawValue: frame.command) {
            case .sendHistory:
                transfers += 1
                if transfers == 1 {
                    marker(.start); records(0..<100); marker(.end)
                } else {
                    records(150..<200); marker(.end)
                    marker(.start); records(acknowledged..<200); marker(.end)
                }
            case .historyResult:
                answers += 1
                acknowledged = answers == 1 ? 100 : 200
                if answers == 1 { records(100..<150) } else { marker(.complete) }
            default: break
            }
        }
    }

    private func records(_ range: Range<Int>) { output.yield(.frames(samples[range].map(SimulatedLink.record))) }
    private func marker(_ marker: HistoryMarker) {
        output.yield(.frames([Frame(type: PacketType.metadata, sequence: 0, command: marker.rawValue, payload: [UInt8](repeating: 0, count: 18))]))
    }
}

extension ProtocolTests {
    @Test(.timeLimit(.minutes(1))) func halfAChunkIsNeverAcknowledged() async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite")
        let now = Int(Date.now.timeIntervalSince1970), link = StubbornLink(samples: (0..<200).map { Sample(time: now - 1000 + $0, heartRate: 60) })
        let session = StrapSession(link: link, store: store)
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        for await update in session.updates {
            if case .receiving(_, let reached) = update, link.answers == 0 || Int(reached.timeIntervalSince1970) < now - 850 {
                try await Task.sleep(for: .milliseconds(300))
                await session.decide(wantedFrom: .distantPast)
            }
            if case .synced = update { break }
        }
        #expect(link.answers == 2)
        #expect(try await store.samples(in: (now - 1000)..<(now - 800)).count == 200)
    }
}
