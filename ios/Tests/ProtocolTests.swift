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
        let sample = Sample(time: 1_798_000_000, heartRate: 58, rr: [1030, 1051], gravity: SIMD3(0.1, 0.2, 0.97), skinTemperatureRaw: 812, redRaw: 0, infraredRaw: 0)
        guard case let .sample(decoded) = HistoryRecord(SimulatedLink.record(sample)) else { Issue.record("not decoded"); return }
        #expect(decoded == sample)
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
            if case let .syncFailed(reason) = update { Issue.record("\(reason)"); break }
        }
        #expect((3595...3605).contains(records))
        let now = Int(Date.now.timeIntervalSince1970)
        #expect(try await store.samples(in: (now - 4000)..<(now + 10)).count >= records)
        #expect(try await store.minutes(in: (now - 4000)..<(now + 10)).count >= 59)
    }

    /// A strap from a drawer: nothing is fetched before the user decides, and letting go works however the strap reacts.
    @Test(.timeLimit(.minutes(1)), arguments: [SimulatedLink.Trimming.works, .isIgnored, .returnsOnRelease])
    func oldMemoryIsLetGo(trim: SimulatedLink.Trimming) async throws {
        let store = try Store(path: NSTemporaryDirectory() + UUID().uuidString + ".sqlite")
        let link = SimulatedLink(behavior: .init(discovery: 0, backlog: 300, pace: 0, drawer: 300 * 86400, trim: trim))
        let session = StrapSession(link: link, store: store)
        let run = Task { await session.run(known: SimulatedLink.id) }
        defer { run.cancel() }
        let now = Date.now
        var asked = 0, skipped = false, finished = 0
        for await update in session.updates {
            switch update {
            case let .oldMemory(since):
                asked += 1
                #expect(now.timeIntervalSince(since) > 299 * 86400)
                #expect(try await store.samples(in: 0..<Int(now.timeIntervalSince1970) - 86400).isEmpty)
                await session.decide(wantedFrom: now)
            case .skipping: skipped = true
            case .synced: finished += 1
            case let .syncFailed(reason): Issue.record("\(reason)")
            default: break
            }
            if finished == (trim == .works ? 2 : 1) { break }
        }
        #expect(asked == 1)
        #expect(skipped == (trim == .isIgnored))
        #expect(try await store.samples(in: 0..<Int(now.timeIntervalSince1970) - 86400).isEmpty)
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
