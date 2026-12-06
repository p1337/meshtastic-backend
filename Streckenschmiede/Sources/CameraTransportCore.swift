import Foundation

// Local camera transport primitives. No networking or UI dependencies.
enum CameraWireError: Error { case malformed, limit, unsupported }

extension Array where Element == UInt8 {
    func cameraBE24(_ i: Int) -> Int { (Int(self[i]) << 16) | (Int(self[i+1]) << 8) | Int(self[i+2]) }
    func cameraBE32(_ i: Int) -> UInt32 {
        (UInt32(self[i]) << 24) | (UInt32(self[i+1]) << 16) | (UInt32(self[i+2]) << 8) | UInt32(self[i+3])
    }
    func cameraLE32(_ i: Int) -> UInt32 {
        UInt32(self[i]) | (UInt32(self[i+1]) << 8) | (UInt32(self[i+2]) << 16) | (UInt32(self[i+3]) << 24)
    }
    func cameraLE16(_ i: Int) -> UInt16 { UInt16(self[i]) | (UInt16(self[i+1]) << 8) }
    static func cameraBE32(_ v: UInt32) -> [UInt8] {
        [UInt8(truncatingIfNeeded: v >> 24), UInt8(truncatingIfNeeded: v >> 16),
         UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)]
    }
    static func cameraLE32(_ v: UInt32) -> [UInt8] { Array(cameraBE32(v).reversed()) }
    static func cameraBE24(_ v: Int) -> [UInt8] {
        [UInt8(truncatingIfNeeded: v >> 16), UInt8(truncatingIfNeeded: v >> 8), UInt8(truncatingIfNeeded: v)]
    }
    static func cameraLE16(_ v: UInt16) -> [UInt8] {
        [UInt8(truncatingIfNeeded: v), UInt8(truncatingIfNeeded: v >> 8)]
    }
}

struct CameraRTMPMessage {
    let timestamp: UInt32
    let type: UInt8
    let stream: UInt32
    let body: Data
}

/// RTMP chunk framing, including fragmented/interleaved messages, delta
/// headers and extended timestamps. Memory and stream count are bounded.
struct CameraRTMPDecoder {
    private struct Header {
        var timestamp: UInt32
        var delta: UInt32
        var length: Int
        var type: UInt8
        var stream: UInt32
        var extended: Bool
    }
    private struct State {
        var header: Header
        var body: Data
        var receiving: Bool
    }
    private var bytes: [UInt8] = []
    private var states: [Int: State] = [:]
    private(set) var chunkSize = 128
    static let maxMessage = 4 * 1024 * 1024

    mutating func receive(_ data: Data) throws -> [CameraRTMPMessage] {
        guard bytes.count + data.count <= 8 * 1024 * 1024 else { throw CameraWireError.limit }
        bytes.append(contentsOf: data)
        var cursor = 0
        var output: [CameraRTMPMessage] = []
        while cursor < bytes.count {
            var p = cursor
            let basic = bytes[p]; p += 1
            let fmt = Int(basic >> 6)
            var csid = Int(basic & 0x3f)
            if csid == 0 {
                guard p < bytes.count else { break }
                csid = 64 + Int(bytes[p]); p += 1
            } else if csid == 1 {
                guard p + 1 < bytes.count else { break }
                csid = 64 + Int(bytes[p]) + 256 * Int(bytes[p+1]); p += 2
            }
            let previous = states[csid]
            if previous == nil && fmt != 0 { throw CameraWireError.malformed }
            if previous == nil && states.count >= 32 { throw CameraWireError.limit }
            let continuation = fmt == 3 && previous?.receiving == true
            if fmt != 3 && previous?.receiving == true { throw CameraWireError.malformed }
            let headerSize = [11,7,3,0][fmt]
            guard bytes.count - p >= headerSize else { break }
            var h = previous?.header ?? Header(timestamp: 0, delta: 0, length: 0, type: 0, stream: 0, extended: false)
            var time: UInt32 = 0
            if fmt < 3 {
                time = UInt32(bytes.cameraBE24(p))
                h.extended = time == 0xffffff
                if fmt < 2 { h.length = bytes.cameraBE24(p+3); h.type = bytes[p+6] }
                if fmt == 0 { h.stream = bytes.cameraLE32(p+7) }
                p += headerSize
            }
            if h.extended {
                guard bytes.count - p >= 4 else { break }
                time = bytes.cameraBE32(p); p += 4
            }
            if fmt == 0 { h.timestamp = time; h.delta = 0 }
            else if fmt < 3 { h.delta = time; h.timestamp &+= time }
            else if !continuation { h.timestamp &+= h.delta }
            guard h.length <= Self.maxMessage else { throw CameraWireError.limit }
            var body = continuation ? (previous?.body ?? Data()) : Data()
            let remaining = h.length - body.count
            guard remaining >= 0 else { throw CameraWireError.malformed }
            let take = min(chunkSize, remaining)
            guard bytes.count - p >= take else { break }
            body.append(contentsOf: bytes[p..<p+take])
            p += take; cursor = p
            let complete = body.count == h.length
            states[csid] = State(header: h, body: complete ? Data() : body, receiving: !complete)
            // Bound the sum of all in-progress messages as well as each message.
            if states.values.reduce(0, { $0 + $1.body.count }) > 12 * 1024 * 1024 { throw CameraWireError.limit }
            if complete {
                if h.type == 1 {
                    let control = [UInt8](body)
                    guard control.count == 4 else { throw CameraWireError.malformed }
                    let size = Int(control.cameraBE32(0) & 0x7fffffff)
                    guard (1...Self.maxMessage).contains(size) else { throw CameraWireError.limit }
                    chunkSize = size
                } else if h.type == 2, body.count == 4 {
                    let id = Int([UInt8](body).cameraBE32(0))
                    if var aborted = states[id] {
                        aborted.body = Data(); aborted.receiving = false; states[id] = aborted
                    }
                }
                output.append(CameraRTMPMessage(timestamp: h.timestamp, type: h.type, stream: h.stream, body: body))
            }
        }
        if cursor > 0 { bytes.removeFirst(cursor) }
        return output
    }

    static func encode(_ message: CameraRTMPMessage, channel: UInt8 = 3, chunkSize: Int = 128) -> Data {
        guard (2...63).contains(channel), chunkSize > 0, message.body.count <= maxMessage else { return Data() }
        var result = Data([channel])
        let extended = message.timestamp >= 0xffffff
        result.append(contentsOf: [UInt8].cameraBE24(extended ? 0xffffff : Int(message.timestamp)))
        result.append(contentsOf: [UInt8].cameraBE24(message.body.count))
        result.append(message.type)
        result.append(contentsOf: [UInt8].cameraLE32(message.stream))
        if extended { result.append(contentsOf: [UInt8].cameraBE32(message.timestamp)) }
        let body = [UInt8](message.body)
        var offset = 0
        while offset < body.count {
            if offset > 0 {
                result.append(0xc0 | channel)
                if extended { result.append(contentsOf: [UInt8].cameraBE32(message.timestamp)) }
            }
            let count = min(chunkSize, body.count - offset)
            result.append(contentsOf: body[offset..<offset+count])
            offset += count
        }
        return result
    }
}

indirect enum CameraAMF {
    case string(String), number(Double), bool(Bool), null, object([String: CameraAMF]), array([CameraAMF])
    var string: String? { if case .string(let value) = self { return value }; return nil }
    var number: Double? { if case .number(let value) = self { return value }; return nil }
    var fields: [String: CameraAMF]? { if case .object(let value) = self { return value }; return nil }
    static func encode(_ values: [Self]) -> Data {
        var data = Data()
        for value in values { value.write(to: &data) }
        return data
    }
    private func write(to data: inout Data) {
        func text(_ s: String, into d: inout Data) {
            let bytes = Array(s.utf8.prefix(65535))
            d.append(UInt8(bytes.count >> 8)); d.append(UInt8(truncatingIfNeeded: bytes.count))
            d.append(contentsOf: bytes)
        }
        switch self {
        case .string(let s): data.append(2); text(s, into: &data)
        case .number(let n):
            data.append(0); let bits = n.bitPattern
            for shift in stride(from: 56, through: 0, by: -8) { data.append(UInt8(truncatingIfNeeded: bits >> shift)) }
        case .bool(let v): data.append(contentsOf: [1, v ? 1 : 0])
        case .null: data.append(5)
        case .object(let fields):
            data.append(3)
            for key in fields.keys.sorted() { text(key, into: &data); fields[key]?.write(to: &data) }
            data.append(contentsOf: [0,0,9])
        case .array(let array):
            data.append(10); data.append(contentsOf: [UInt8].cameraBE32(UInt32(array.count)))
            for value in array { value.write(to: &data) }
        }
    }
    static func decode(_ data: Data) throws -> [Self] {
        var reader = Reader(bytes: [UInt8](data))
        var result: [Self] = []
        while reader.offset < reader.bytes.count {
            guard result.count < 64 else { throw CameraWireError.limit }
            result.append(try reader.value(depth: 0))
        }
        return result
    }
    private struct Reader {
        let bytes: [UInt8]
        var offset = 0
        mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
            guard n >= 0, n <= bytes.count - offset else { throw CameraWireError.malformed }
            let start = offset; offset += n; return bytes[start..<offset]
        }
        mutating func byte() throws -> UInt8 { try take(1).first! }
        mutating func text(_ n: Int) throws -> String {
            guard n <= 65536, let s = String(bytes: try take(n), encoding: .utf8) else { throw CameraWireError.malformed }
            return s
        }
        mutating func shortText() throws -> String {
            let n = Array(try take(2)); return try text(Int(n[0]) * 256 + Int(n[1]))
        }
        mutating func value(depth: Int) throws -> CameraAMF {
            guard depth < 8 else { throw CameraWireError.limit }
            switch try byte() {
            case 0:
                let b = try take(8); let bits = b.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                return .number(Double(bitPattern: bits))
            case 1: return .bool(try byte() != 0)
            case 2: return .string(try shortText())
            case 3: return try object(depth: depth)
            case 5,6: return .null
            case 8: _ = try take(4); return try object(depth: depth)
            case 10:
                let count = Int(Array(try take(4)).cameraBE32(0))
                guard count <= 256 else { throw CameraWireError.limit }
                var values: [CameraAMF] = []
                for _ in 0..<count { values.append(try value(depth: depth+1)) }
                return .array(values)
            case 11: _ = try take(10); return .null
            case 12: return .string(try text(Int(Array(try take(4)).cameraBE32(0))))
            default: throw CameraWireError.unsupported
            }
        }
        mutating func object(depth: Int) throws -> CameraAMF {
            var fields: [String: CameraAMF] = [:]
            for _ in 0..<256 {
                let key = try shortText()
                if key.isEmpty && offset < bytes.count && bytes[offset] == 9 { offset += 1; return .object(fields) }
                fields[key] = try value(depth: depth+1)
            }
            throw CameraWireError.limit
        }
    }
}

/// DJI public R SDK binary frame. CRC parameters and command layouts follow
/// DJI's Osmo-GPS-Controller-Demo documentation, independently implemented.
struct OsmoControlFrame {
    let commandType: UInt8
    let sequence: UInt16
    let commandSet: UInt8
    let commandID: UInt8
    let payload: [UInt8]
    var isResponse: Bool { commandType & 0x20 != 0 }

    static func crc16(_ data: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0x3aa3
        for b in data {
            crc ^= UInt16(b)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xa001 : crc >> 1 }
        }
        return crc
    }
    static func crc32(_ data: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0x3aa3
        for b in data {
            crc ^= UInt32(b)
            for _ in 0..<8 { crc = crc & 1 == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1 }
        }
        return crc
    }
    func encode() -> Data {
        let length = 18 + payload.count
        guard length <= 1023 else { return Data() }
        var data: [UInt8] = [0xaa]
        data += [UInt8].cameraLE16(UInt16(length))
        data += [commandType,0,0,0,0]
        data += [UInt8].cameraLE16(sequence)
        data += [UInt8].cameraLE16(Self.crc16(data))
        data += [commandSet,commandID] + payload
        data += [UInt8].cameraLE32(Self.crc32(data))
        return Data(data)
    }
    static func decode(_ data: [UInt8]) -> Self? {
        guard data.count >= 18, data[0] == 0xaa,
              data[4] == 0, Int(data.cameraLE16(1) & 0x3ff) == data.count,
              data.cameraLE16(10) == crc16(Array(data.prefix(10))),
              data.cameraLE32(data.count-4) == crc32(Array(data.dropLast(4))) else { return nil }
        return Self(commandType: data[3], sequence: data.cameraLE16(8),
                    commandSet: data[12], commandID: data[13], payload: Array(data[14..<data.count-4]))
    }
    static func pairingPayload(controller: UInt32, identity: [UInt8], verify: Bool, code: UInt16) -> [UInt8] {
        let mac = Array(identity.prefix(6))
        var payload: [UInt8] = [UInt8].cameraLE32(controller)
        payload.append(UInt8(mac.count))
        payload.append(contentsOf: mac)
        payload.append(contentsOf: Array(repeating: UInt8(0), count: 16 - mac.count))
        payload.append(contentsOf: [0, 0, 0, 0, 0, verify ? 1 : 0])
        payload.append(contentsOf: [UInt8].cameraLE16(code))
        payload.append(contentsOf: [0, 0, 0, 0])
        return payload
    }
    static func recordingPayload(device: UInt32, start: Bool) -> [UInt8] {
        [UInt8].cameraLE32(device) + [start ? 0 : 1,0,0,0,0]
    }
}
struct OsmoFrameDecoder {
    private var bytes: [UInt8] = []
    mutating func receive(_ data: Data) -> [OsmoControlFrame] {
        if bytes.count + data.count > 8192 { bytes.removeAll() }
        bytes.append(contentsOf: data)
        var result: [OsmoControlFrame] = []
        while let start = bytes.firstIndex(of: 0xaa) {
            if start > 0 { bytes.removeFirst(start) }
            guard bytes.count >= 12 else { return result }
            let length = Int(bytes.cameraLE16(1) & 0x3ff)
            guard length >= 18, bytes.cameraLE16(10) == OsmoControlFrame.crc16(Array(bytes.prefix(10))) else {
                bytes.removeFirst(); continue
            }
            guard bytes.count >= length else { return result }
            if let frame = OsmoControlFrame.decode(Array(bytes.prefix(length))) { result.append(frame) }
            bytes.removeFirst(length)
        }
        bytes.removeAll()
        return result
    }
}


/// UI capabilities must be based on confirmed links, not on scans,
/// listening ports or pending connection attempts.
struct CameraConnectionCapabilities: Equatable {
    let live: Bool
    let bluetooth: Bool

    var connected: Bool { live || bluetooth }
}


/// DJI Mimo-style DUML (0x55) is a different wire protocol from the public
/// Osmo R SDK (0xaa). Never encode Wi-Fi commands as R SDK messages.
/// Reference: https://github.com/KonradIT/osmosis/blob/main/docs/01-protocol-map.md
struct OsmoDumlFrame: Equatable {
    let sender: UInt8
    let receiver: UInt8
    let sequence: UInt16
    let flags: UInt8
    let set: UInt8
    let id: UInt8
    let payload: [UInt8]

    static func crc8(_ bytes: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0x77
        for byte in bytes {
            crc ^= byte
            for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0x8c : crc >> 1 }
        }
        return crc
    }

    static func crc16(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0x3692
        for byte in bytes {
            crc ^= UInt16(byte)
            for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0x8408 : crc >> 1 }
        }
        return crc
    }

    func encode() -> Data {
        let n = 13 + payload.count
        guard n <= 1023 else { return Data() }
        var b: [UInt8] = [0x55, UInt8(n & 255), UInt8(n >> 8) | 4]
        b.append(Self.crc8(b))
        b += [sender, receiver] + [UInt8].cameraLE16(sequence) + [flags,set,id] + payload
        b += [UInt8].cameraLE16(Self.crc16(b))
        return Data(b)
    }

    static func decode(_ b: [UInt8]) -> Self? {
        guard b.count >= 13, b[0] == 0x55,
              Int(b[1]) + (Int(b[2] & 3) << 8) == b.count,
              b[2] >> 2 == 1, crc8(Array(b.prefix(3))) == b[3],
              crc16(Array(b.dropLast(2))) == b.cameraLE16(b.count-2) else { return nil }
        return Self(sender:b[4], receiver:b[5], sequence:b.cameraLE16(6),
                    flags:b[8], set:b[9], id:b[10], payload:Array(b[11..<b.count-2]))
    }

    static func pack(_ text: String) -> [UInt8]? {
        let b = Array(text.utf8)
        guard b.count <= 255 else { return nil }
        return [UInt8(b.count)] + b
    }

    static func unpackReply(_ b: [UInt8]) -> String? {
        guard b.count >= 2, b[0] == 0, Int(b[1]) == b.count - 2 else { return nil }
        return String(bytes: b.dropFirst(2), encoding: .utf8)
    }
}

struct OsmoDumlDecoder {
    private var bytes: [UInt8] = []
    mutating func receive(_ data: Data) -> [OsmoDumlFrame] {
        if bytes.count + data.count > 8192 { bytes.removeAll() }
        bytes.append(contentsOf: data)
        var frames: [OsmoDumlFrame] = []
        while let start = bytes.firstIndex(of: 0x55) {
            if start > 0 { bytes.removeFirst(start) }
            guard bytes.count >= 4 else { return frames }
            let n = Int(bytes[1]) + (Int(bytes[2] & 3) << 8)
            guard n >= 13, bytes[2] >> 2 == 1,
                  OsmoDumlFrame.crc8(Array(bytes.prefix(3))) == bytes[3] else {
                bytes.removeFirst(); continue
            }
            guard bytes.count >= n else { return frames }
            if let frame = OsmoDumlFrame.decode(Array(bytes.prefix(n))) {
                frames.append(frame)
                bytes.removeFirst(n)
            } else { bytes.removeFirst() }
        }
        bytes.removeAll()
        return frames
    }
}
