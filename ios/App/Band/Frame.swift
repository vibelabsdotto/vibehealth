import Foundation

/// A complete, checksum-verified WHOOP 4.0 frame.
///
///     AA | length u16 LE | crc8(length) | type | seq | cmd | payload … | crc32 LE
///
/// `length` counts from the type byte through the CRC32, so the frame is `length + 4` bytes long
/// and the CRC32 starts at offset `length`.
nonisolated struct Frame: Sendable, Equatable {
    let bytes: [UInt8]

    static let minimumSize = 11
    static let maximumSize = 8192

    var type: UInt8 { bytes[4] }
    var sequence: UInt8 { bytes[5] }
    var command: UInt8 { bytes[6] }
    private var trailer: Int { bytes.count - 4 }

    init?(_ bytes: [UInt8]) {
        guard bytes.count >= Self.minimumSize, bytes[0] == 0xAA else { return nil }
        let length = Int(bytes[1]) | Int(bytes[2]) << 8
        guard length + 4 == bytes.count, Checksum.crc8(bytes[1...2]) == bytes[3] else { return nil }
        let expected = Checksum.crc32(bytes[4..<length])
        let actual = (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[length + $1]) << (8 * UInt32($1)) }
        guard expected == actual else { return nil }
        self.bytes = bytes
    }

    init(type: UInt8, sequence: UInt8, command: UInt8, payload: [UInt8]) {
        let inner = [type, sequence, command] + payload
        let length = UInt16(inner.count + 4)
        let header = [UInt8(length & 0xFF), UInt8(length >> 8)]
        bytes = [0xAA] + header + [Checksum.crc8(header[...])] + inner + Checksum.crc32(inner[...]).littleEndianBytes
    }

    func u8(_ offset: Int) -> UInt8? { offset + 1 <= trailer ? bytes[offset] : nil }

    func u16(_ offset: Int) -> UInt16? {
        guard offset + 2 <= trailer else { return nil }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    func i16(_ offset: Int) -> Int16? { u16(offset).map(Int16.init(bitPattern:)) }

    func u32(_ offset: Int) -> UInt32? {
        guard offset + 4 <= trailer else { return nil }
        return (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << (8 * UInt32($1)) }
    }

    func f32(_ offset: Int) -> Float? { u32(offset).map(Float.init(bitPattern:)) }
}

nonisolated enum Checksum {
    /// CRC-8, polynomial 0x07.
    static func crc8(_ bytes: ArraySlice<UInt8>) -> UInt8 {
        bytes.reduce(0) { crc, byte in
            (0..<8).reduce(crc ^ byte) { value, _ in value & 0x80 != 0 ? (value << 1) ^ 0x07 : value << 1 }
        }
    }

    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 != 0 ? (value >> 1) ^ 0xEDB8_8320 : value >> 1 }
    }

    /// Standard zlib CRC-32.
    static func crc32(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        ~bytes.reduce(UInt32.max) { crc, byte in table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
    }
}

/// Puts Bluetooth fragments back together. One instance per characteristic and connection.
nonisolated struct Reassembler: Sendable {
    private var buffer: [UInt8] = []
    private(set) var rejected = 0

    mutating func feed(_ data: Data) -> [Frame] {
        buffer.append(contentsOf: data)
        var frames: [Frame] = []
        var start = 0
        while let sof = buffer[start...].firstIndex(of: 0xAA) {
            start = sof
            guard buffer.count - start >= 4 else { break }
            let size = (Int(buffer[start + 1]) | Int(buffer[start + 2]) << 8) + 4
            let headerIsValid = Checksum.crc8(buffer[(start + 1)...(start + 2)]) == buffer[start + 3]
            guard headerIsValid, (Frame.minimumSize...Frame.maximumSize).contains(size) else {
                rejected += 1
                start += 1
                continue
            }
            guard buffer.count - start >= size else { break }
            if let frame = Frame(Array(buffer[start..<(start + size)])) {
                frames.append(frame)
                start += size
            } else {
                rejected += 1
                start += 1
            }
        }
        if start < buffer.count, buffer[start] != 0xAA { start = buffer.count }
        buffer.removeFirst(min(start, buffer.count))
        return frames
    }

    mutating func reset() { buffer.removeAll(keepingCapacity: true) }
}

extension FixedWidthInteger {
    nonisolated var littleEndianBytes: [UInt8] { withUnsafeBytes(of: littleEndian, Array.init) }
}
