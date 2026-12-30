import Foundation

/// The parts of the WHOOP 4.0 vocabulary this app speaks.
/// Facts documented by the NOOP project, see README.
nonisolated enum PacketType {
    static let command: UInt8 = 35
    static let response: UInt8 = 36
    static let realtime: UInt8 = 40
    static let history: UInt8 = 47
    static let event: UInt8 = 48
    static let metadata: UInt8 = 49
    static let console: UInt8 = 50
}

nonisolated enum Command: UInt8, Sendable {
    case versionInfo = 7
    case setClock = 10
    case getClock = 11
    case abortHistory = 20
    case sendHistory = 22
    case historyResult = 23
    case battery = 26
    case dataRange = 34
    case hello = 35
    case rawRealtime = 63
    case setAlarm = 66
    case getAlarm = 67
    case runAlarm = 68
    case disableAlarm = 69
    case haptics = 79
}

nonisolated enum BandEvent: UInt8, Sendable {
    case batteryLevel = 3
    case chargingOn = 7
    case chargingOff = 8
    case wristOn = 9
    case wristOff = 10
    case doubleTap = 14
    case bonded = 23
    /// The strap's own alarm went off.
    case alarmRang = 57
}

/// What the strap's own alarm should be. It rings from its own clock, with or without the iPhone, and only once.
nonisolated enum AlarmOrder: Sendable, Equatable {
    case off, ring(Date)

    var command: Command { self == .off ? .disableAlarm : .setAlarm }
    /// Revision, seconds, fraction of a second. The two zeros at the end are how the strap has been seen to accept it.
    var payload: [UInt8] {
        switch self {
        case .off: [1]
        case let .ring(date): [1] + UInt32(date.timeIntervalSince1970).littleEndianBytes + [0, 0, 0, 0]
        }
    }
}

/// What the strap is known to have in its memory.
nonisolated struct StrapAlarm: Codable, Sendable, Equatable {
    /// `accepted` is its word for it, `confirmed` means that it was read back.
    enum Proof: String, Codable, Sendable { case sent, accepted, confirmed, refused }
    /// `nil` is off.
    var time: Date?
    var proof: Proof
}

nonisolated enum HistoryMarker: UInt8, Sendable { case start = 1, end, complete }

/// One second as stored by the strap.
nonisolated struct Sample: Sendable, Equatable {
    var time: Int
    var heartRate: Int?
    var rr: [Int] = []
    var gravity: SIMD3<Float>?
    var worn = true
    /// Tenths of a degree, most likely. Only the difference to other nights is used.
    var skinTemperatureRaw: Int?
    /// The strap's own running count since some unknown moment. Only differences mean anything.
    var stepCounter: Int?
    /// Blood oxygen in percent as the strap itself puts it. About every twenty minutes it measures for half a minute.
    var oxygen: Int?
    /// Raw light values of the pulse oximeter. Kept because the strap forgets them; there is no public formula for a percentage.
    var redRaw: Int?
    var infraredRaw: Int?

    /// Time, pulse, beat intervals, gravity, temperature, oxygen and steps, for reading along.
    var line: String {
        let posture = gravity.map { [$0.x, $0.y, $0.z].map { String(format: "%.3f", $0) } } ?? ["", "", ""]
        return ([String(time), heartRate.map(String.init) ?? "", rr.map(String.init).joined(separator: "|")] + posture
            + [skinTemperatureRaw, oxygen, stepCounter].map { $0.map(String.init) ?? "" }).joined(separator: ",")
    }
}

nonisolated enum HistoryRecord: Sendable {
    case sample(Sample)
    /// Intact frame in a layout this app cannot read. Kept as raw bytes before the strap may drop it.
    case unknown(Frame)

    init(_ frame: Frame) {
        self = Self.decode(frame).map(HistoryRecord.sample) ?? .unknown(frame)
    }

    var date: Date? {
        guard case let .sample(sample) = self else { return nil }
        return Date(timeIntervalSince1970: Double(sample.time))
    }

    /// The record layout is selected by the version byte, never guessed.
    private static func decode(_ frame: Frame) -> Sample? {
        guard let time = frame.u32(11), (1_500_000_000...4_000_000_000).contains(time) else { return nil }
        switch frame.sequence {
        case 12, 24:
            guard let rate = frame.u8(21), let count = frame.u8(22) else { return nil }
            var sample = Sample(time: Int(time))
            sample.heartRate = (25...230).contains(rate) ? Int(rate) : nil
            // At most five intervals fit before the optical block at 33.
            sample.rr = (0..<Int(min(count, 5))).compactMap { frame.u16(23 + 2 * $0) }.map(Int.init).filter { $0 > 0 }
            sample.gravity = gravity(frame.f32(40), frame.f32(44), frame.f32(48))
            // There is no reliable field for skin contact. Without it, the strap finds no pulse.
            sample.worn = rate != 0
            sample.skinTemperatureRaw = frame.u16(76).map(Int.init)
            sample.stepCounter = frame.u32(92).map(Int.init).flatMap { $0 < 1_000_000 ? $0 : nil }
            sample.redRaw = frame.u16(68).map(Int.init)
            sample.infraredRaw = frame.u16(70).map(Int.init)
            sample.oxygen = oxygen(frame)
            return sample
        case 25:
            let axes = [73, 75, 77].map { frame.i16($0).map { Float($0) / 16384 } }
            guard let vector = gravity(axes[0], axes[1], axes[2]) else { return nil }
            return Sample(time: Int(time), gravity: vector)
        default:
            return nil
        }
    }

    /// The byte also carries status codes. It is a percentage only while the red and infrared light run at the settings of a measurement.
    private static func oxygen(_ frame: Frame) -> Int? {
        guard let value = frame.u8(86), (77...100).contains(value), let red = frame.u8(81), let infrared = frame.u8(83),
              red & 0xF == 11, (6...11).contains(infrared & 0xF) else { return nil }
        return Int(value)
    }

    private static func gravity(_ x: Float?, _ y: Float?, _ z: Float?) -> SIMD3<Float>? {
        guard let x, let y, let z else { return nil }
        let vector = SIMD3(x, y, z)
        let length = (vector * vector).sum().squareRoot()
        return length.isFinite && (0.2...4).contains(length) ? vector : nil
    }
}

nonisolated struct Heartbeat: Sendable, Equatable {
    var rate: Int
    var rr: [Int] = []
    var worn = true

    init(rate: Int, rr: [Int] = [], worn: Bool = true) {
        self.rate = rate
        self.rr = rr
        self.worn = worn
    }

    /// Standard Bluetooth Heart Rate Measurement (0x2A37). R-R intervals arrive in 1/1024 s.
    init?(measurement data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return nil }
        let flags = bytes[0]
        var offset = 2
        rate = Int(bytes[1])
        if flags & 0x01 != 0 {
            guard bytes.count >= 3 else { return nil }
            rate |= Int(bytes[2]) << 8
            offset = 3
        }
        let supportsContact = flags & 0x04 != 0
        worn = !supportsContact || flags & 0x02 != 0
        if flags & 0x08 != 0 { offset += 2 }
        if flags & 0x10 != 0 {
            while offset + 1 < bytes.count {
                let raw = Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
                rr.append(raw * 1000 / 1024)
                offset += 2
            }
        }
    }
}
