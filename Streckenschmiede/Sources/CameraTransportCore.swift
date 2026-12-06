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


/// Independently implemented Mimo-compatible DUML framing. The official
/// accessory R SDK (0xAA) and the camera's media protocol (0x55) are distinct.
/// Reference: RB14/dji-vcam, docs/protocol-notes.md sections a.3, a.5 and 4.
struct OsmoMediaFrame: Equatable {
    let sender: UInt8
    let receiver: UInt8
    let sequence: UInt16
    let flags: UInt8
    let commandSet: UInt8
    let commandID: UInt8
    let payload: [UInt8]

    var set: UInt8 { commandSet }
    var id: UInt8 { commandID }

    init(sender: UInt8, receiver: UInt8, sequence: UInt16, flags: UInt8,
         commandSet: UInt8, commandID: UInt8, payload: [UInt8]) {
        self.sender = sender; self.receiver = receiver; self.sequence = sequence
        self.flags = flags; self.commandSet = commandSet; self.commandID = commandID
        self.payload = payload
    }

    init(sender: UInt8, receiver: UInt8, sequence: UInt16, flags: UInt8,
         set: UInt8, id: UInt8, payload: [UInt8]) {
        self.init(sender: sender, receiver: receiver, sequence: sequence, flags: flags,
                  commandSet: set, commandID: id, payload: payload)
    }

    static func pack(_ text: String) -> [UInt8]? { try? OsmoMediaCommands.packed(text) }
    static func unpackReply(_ bytes: [UInt8]) -> String? { OsmoMediaCommands.credential(bytes) }

    static func crc8(_ data: [UInt8]) -> UInt8 {
        var c: UInt8 = 0x77
        for b in data {
            c ^= b
            for _ in 0..<8 { c = c & 1 == 1 ? (c >> 1) ^ 0x8c : c >> 1 }
        }
        return c
    }
    static func crc16(_ data: [UInt8]) -> UInt16 {
        var c: UInt16 = 0x3692
        for b in data {
            c ^= UInt16(b)
            for _ in 0..<8 { c = c & 1 == 1 ? (c >> 1) ^ 0x8408 : c >> 1 }
        }
        return c
    }
    func encode() -> Data {
        let length = 13 + payload.count
        guard length <= 1023 else { return Data() }
        var b: [UInt8] = [0x55]
        b += [UInt8].cameraLE16(UInt16(length) | 0x0400)
        b.append(Self.crc8(b))
        b += [sender, receiver]
        b += [UInt8].cameraLE16(sequence)
        b += [flags, commandSet, commandID]
        b += payload
        b += [UInt8].cameraLE16(Self.crc16(b))
        return Data(b)
    }
    static func decode(_ b: [UInt8]) -> Self? {
        guard b.count >= 13, b[0] == 0x55,
              b.cameraLE16(1) & 0x03ff == b.count,
              b.cameraLE16(1) >> 10 == 1,
              crc8(Array(b.prefix(3))) == b[3],
              crc16(Array(b.dropLast(2))) == b.cameraLE16(b.count - 2) else { return nil }
        return Self(sender: b[4], receiver: b[5], sequence: b.cameraLE16(6),
                    flags: b[8], commandSet: b[9], commandID: b[10],
                    payload: Array(b[11..<(b.count - 2)]))
    }
    func acknowledgement(_ body: [UInt8]? = nil) -> Self {
        Self(sender: receiver, receiver: sender, sequence: sequence, flags: 0xc0,
             commandSet: commandSet, commandID: commandID, payload: body ?? payload)
    }
}

struct OsmoMediaDecoder {
    private var bytes: [UInt8] = []
    mutating func receive(_ data: Data) -> [OsmoMediaFrame] {
        if bytes.count + data.count > 8192 { bytes.removeAll() }
        bytes.append(contentsOf: data)
        var frames: [OsmoMediaFrame] = []
        while !bytes.isEmpty {
            // Both protocols can share a notification characteristic.
            // Skip a complete valid R SDK frame, not its embedded 0x55 bytes.
            if bytes[0] == 0xaa {
                guard bytes.count >= 12 else { break }
                let length = Int(bytes.cameraLE16(1) & 0x03ff)
                if length >= 18, bytes.cameraLE16(10) == OsmoControlFrame.crc16(Array(bytes.prefix(10))) {
                    guard bytes.count >= length else { break }
                    bytes.removeFirst(length); continue
                }
                bytes.removeFirst(); continue
            }
            if bytes[0] != 0x55 { bytes.removeFirst(); continue }
            guard bytes.count >= 4 else { break }
            let length = Int(bytes.cameraLE16(1) & 0x03ff)
            guard length >= 13, OsmoMediaFrame.crc8(Array(bytes.prefix(3))) == bytes[3] else {
                bytes.removeFirst(); continue
            }
            guard bytes.count >= length else { break }
            if let frame = OsmoMediaFrame.decode(Array(bytes.prefix(length))) { frames.append(frame) }
            bytes.removeFirst(length)
        }
        return frames
    }
}

enum OsmoMediaCommands {
    static func packed(_ value: String) throws -> [UInt8] {
        let b = Array(value.utf8)
        guard b.count <= 255 else { throw CameraWireError.limit }
        return [UInt8(b.count)] + b
    }
    static func pairing(identifier: String) throws -> [UInt8] {
        try packed(identifier) + packed("osmo")
    }
    /// Credentials returned by the camera over the approved Bluetooth link.
    static func credential(_ bytes: [UInt8]) -> String? {
        guard bytes.count >= 2, bytes[0] == 0 else { return nil }
        let length = Int(bytes[1])
        guard length > 0, bytes.count >= length + 2 else { return nil }
        return String(bytes: bytes[2..<length+2], encoding: .utf8)
    }
}

/// Transport framing for the direct camera access-point video connection.
/// No RTMP publishing, shared network password, or live-streaming mode.
struct OsmoAPDatagram {
    let session: UInt16
    let sequence: UInt16
    let type: UInt8
    let payload: Data

    func encode() -> Data {
        guard payload.count <= 0x3fff - 8 else { return Data() }
        var header = [UInt8].cameraLE16(0x8000 | UInt16(payload.count + 8))
        header += [UInt8].cameraLE16(session)
        header += [UInt8].cameraLE16(sequence)
        header.append(type)
        header.append(header.reduce(0, ^))
        var data = Data(header)
        data.append(payload)
        return data
    }

    static func decode(_ data: Data) -> Self? {
        let bytes = [UInt8](data)
        guard bytes.count >= 8, bytes.count <= 0x3fff,
              bytes.cameraLE16(0) & 0x8000 != 0,
              Int(bytes.cameraLE16(0) & 0x3fff) == bytes.count,
              bytes.prefix(7).reduce(UInt8(0), ^) == bytes[7] else { return nil }
        return Self(session: bytes.cameraLE16(2), sequence: bytes.cameraLE16(4),
                    type: bytes[6], payload: Data(bytes.dropFirst(8)))
    }

    static func ahead(_ new: UInt16, of old: UInt16) -> Bool {
        let difference = new &- old
        return difference > 0 && difference < 0x8000
    }

    static func near(_ a: UInt16, _ b: UInt16) -> Bool {
        min(a &- b, b &- a) < 1024
    }

    static func handshake(base: UInt16) -> Data {
        let tail: [UInt8] = [0x64,0,0x64,0,0xc0,5,0x14,0,0,0x64,0,0,1,0x90,1,0xc0,5,0x14,0,
                             0,0x64,0,0x14,0,0x64,0,0xc0,5,0x14,0,0,0x64,0,1,1,4,1,2]
        return Data([UInt8].cameraLE16(base) + tail)
    }

    static func command(sequence: UInt16, counter: UInt8, frame: OsmoMediaFrame) -> Data {
        var b = [UInt8].cameraLE16(sequence &- 8)
        b += [UInt8].cameraLE16(sequence)
        b += [0,0,0,0,counter,1,0,0]
        var result = Data(b)
        result.append(frame.encode())
        return result
    }

    static func window(video: UInt16, download: UInt16, control: UInt16) -> Data {
        var b: [UInt8] = []
        for cursor in [video, download, control] {
            b += [UInt8].cameraLE16(cursor)
            b += [UInt8].cameraLE16(cursor)
            b += [0,0,0,0]
        }
        b += [0,0]
        return Data(b)
    }

    static var deviceInfo: [UInt8] {
        var b: [UInt8] = [0,65,80,80]
        b += Array(repeating: 0, count: 37)
        b.append(2)
        b += Array(repeating: 0, count: 8)
        b += [2,8]
        b += Array(repeating: 0, count: 10)
        return b
    }
    static let registration: [UInt8] = [0x17,0,0x46,0x23,0x7c,65,80,80,0,0,0,0,0,2]
}

/// Turn complete H.264 access units from the native DJI Annex-B preview into
/// AVC messages for the existing decoder/recorder. AUD boundaries are used
/// rather than assuming every UDP packet contains a whole frame.
struct OsmoAPVideoAssembler {
    private var bytes: [UInt8] = []
    private var scan = 0
    private var start: Int?
    private var unit: [[UInt8]] = []
    private var unitBytes = 0
    private var sps: [UInt8] = []
    private var pps: [UInt8] = []
    private var configured: Data?
    private var sawAUD = false
    private var synchronized = false
    private var lastSequence: UInt16?
    private var lastTimestamp: UInt32?
    private let limit = 2 * 1024 * 1024

    /// A loss never produces a fabricated complete frame. Wait for a new
    /// access-unit delimiter and IDR. Parameter sets are retained for recovery.
    mutating func receive(sequence: UInt16, payload: Data, timestamp: UInt32) -> [CameraRTMPMessage] {
        if let old = lastSequence {
            if sequence == old { return [] }
            if OsmoAPDatagram.near(sequence, old) && !OsmoAPDatagram.ahead(sequence, of: old) { return [] }
            if sequence != old &+ 8 { resetPartial() }
        }
        lastSequence = sequence
        guard !payload.isEmpty, bytes.count + payload.count <= limit else {
            resetPartial(); return []
        }
        bytes.append(contentsOf: payload)
        var messages: [CameraRTMPMessage] = []
        var consumed = 0
        while scan + 3 < bytes.count {
            if bytes[scan] == 0 && bytes[scan+1] == 0 && bytes[scan+2] == 1 {
                let boundary = scan > 0 && bytes[scan-1] == 0 ? scan-1 : scan
                if let start, boundary > start {
                    var end = boundary
                    while end > start && bytes[end-1] == 0 { end -= 1 }
                    if end > start {
                        process(Array(bytes[start..<end]), timestamp: timestamp, output: &messages)
                    }
                }
                start = scan+3
                consumed = boundary
                scan += 3
            } else {
                scan += 1
            }
        }
        if consumed > 0 {
            bytes.removeFirst(consumed)
            scan -= consumed
            if let start { self.start = start-consumed }
        } else if start == nil && bytes.count > 16 {
            // Retain a possible split Annex-B start code, not arbitrary junk.
            bytes = Array(bytes.suffix(4))
            scan = 0
        }
        return messages
    }

    private mutating func resetPartial() {
        bytes.removeAll(keepingCapacity: true)
        scan = 0; start = nil
        unit.removeAll(keepingCapacity: true); unitBytes = 0
        sawAUD = false; synchronized = false
    }

    private mutating func process(_ nal: [UInt8], timestamp: UInt32, output: inout [CameraRTMPMessage]) {
        guard let header = nal.first, header & 0x80 == 0 else { return }
        let type = header & 31
        if type == 9 {
            if sawAUD { flush(timestamp: timestamp, output: &output) }
            sawAUD = true
            unit.removeAll(keepingCapacity: true); unitBytes = 0
            return
        }
        if type == 7 {
            if sps != nal { sps = nal; synchronized = false; configured = nil }
            return
        }
        if type == 8 {
            if pps != nal { pps = nal; synchronized = false; configured = nil }
            return
        }
        guard sawAUD, (1...6).contains(type) else { return }
        guard unitBytes + nal.count <= limit else {
            unit.removeAll(); unitBytes = 0; synchronized = false; sawAUD = false
            return
        }
        unit.append(nal); unitBytes += nal.count
    }

    private mutating func flush(timestamp: UInt32, output: inout [CameraRTMPMessage]) {
        let idr = unit.contains { ($0.first ?? 0) & 31 == 5 }
        guard unit.contains(where: { (1...5).contains(($0.first ?? 0) & 31) }),
              synchronized || idr, sps.count >= 4, sps.count <= 65535,
              !pps.isEmpty, pps.count <= 65535 else { return }
        if configured == nil {
            guard idr else { return }
            var b: [UInt8] = [0x17,0,0,0,0,1,sps[1],sps[2],sps[3],0xff,0xe1]
            let a = UInt16(sps.count)
            b += [UInt8(a >> 8),UInt8(truncatingIfNeeded: a)]
            b += sps
            b.append(1)
            let p = UInt16(pps.count)
            b += [UInt8(p >> 8),UInt8(truncatingIfNeeded: p)]
            b += pps
            let config = Data(b)
            configured = config
            output.append(CameraRTMPMessage(timestamp: timestamp, type: 9, stream: 1, body: config))
        }
        synchronized = true
        var time = timestamp
        if let lastTimestamp, time <= lastTimestamp { time = lastTimestamp &+ 1 }
        lastTimestamp = time
        var body = Data([idr ? 0x17 : 0x27,1,0,0,0])
        for nal in unit {
            body.append(contentsOf: [UInt8].cameraBE32(UInt32(nal.count)))
            body.append(contentsOf: nal)
        }
        output.append(CameraRTMPMessage(timestamp: time, type: 9, stream: 1, body: body))
    }
}

// Compatibility names for the existing DUML protocol reference tests.
typealias OsmoDumlFrame = OsmoMediaFrame
typealias OsmoDumlDecoder = OsmoMediaDecoder


/// Persisted rotation of the camera picture, independent of phone orientation.
/// Positive angles are clockwise as seen on screen.
enum CameraPreviewRotation: Int, CaseIterable, Identifiable {
    case automatic = -1
    case normal = 0
    case right = 90
    case upsideDown = 180
    case left = 270
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .automatic: return "Auto"
        case .normal: return "0°"
        case .right: return "90° rechts"
        case .upsideDown: return "180°"
        case .left: return "90° links"
        }
    }

    func resolved(_ detected: CameraPictureOrientation?) -> CameraPictureOrientation {
        if self == .automatic { return detected ?? .normal }
        return CameraPictureOrientation(quarterTurns: rawValue / 90)
    }

    func rotated(by turns: Int, detected: CameraPictureOrientation?) -> Self {
        let q = resolved(detected).quarterTurns
        let normalized = ((q + turns) % 4 + 4) % 4
        return Self(rawValue: normalized * 90) ?? .normal
    }
}

struct CameraPictureOrientation: Equatable {
    let quarterTurns: Int
    let horizontalFlip: Bool
    let verticalFlip: Bool

    init(quarterTurns: Int, horizontalFlip: Bool = false, verticalFlip: Bool = false) {
        self.quarterTurns = ((quarterTurns % 4) + 4) % 4
        self.horizontalFlip = horizontalFlip
        self.verticalFlip = verticalFlip
    }

    static let normal = Self(quarterTurns: 0)
    var swapsAxes: Bool { quarterTurns % 2 == 1 }
}

/// Recognize only explicit standardized H.264 display-orientation SEI
/// messages (payload type 47). Unknown/vendor SEI is never interpreted as an
/// orientation. Metadata is optional; the real camera may omit it entirely.
/// H.264 D.1.26/D.2.26: flip flags precede anticlockwise_rotation (16 bits).
struct CameraOrientationMetadata {
    enum Signal: Equatable {
        case clear
        case orientation(CameraPictureOrientation, persistent: Bool)
    }

    private var persistent: CameraPictureOrientation?

    mutating func apply(keyframe: Bool, signal: Signal?) -> CameraPictureOrientation? {
        // A new coded video sequence invalidates the previous SEI.
        if keyframe { persistent = nil }
        switch signal {
        case .clear:
            persistent = nil
            return nil
        case .orientation(let value, let keeps):
            persistent = keeps ? value : nil
            return value
        case nil:
            return persistent
        }
    }

    static func parseSEI(_ nal: ArraySlice<UInt8>) -> Signal? {
        guard let header = nal.first, header & 0x9f == 6,
              nal.count > 2, nal.count <= 65_536 else { return nil }
        // Remove emulation-prevention bytes before reading SEI lengths.
        var rbsp: [UInt8] = []
        rbsp.reserveCapacity(nal.count - 1)
        var zeros = 0
        for byte in nal.dropFirst() {
            if zeros >= 2 && byte == 3 { zeros = 0; continue }
            rbsp.append(byte)
            zeros = byte == 0 ? zeros + 1 : 0
        }
        var p = 0
        func extendedValue() -> Int? {
            var n = 0
            while p < rbsp.count {
                let b = Int(rbsp[p]); p += 1
                n += b
                if b != 255 { return n }
            }
            return nil
        }
        var signal: Signal?
        while p < rbsp.count {
            if rbsp[p] == 0x80 && p == rbsp.count - 1 { break }
            guard let type = extendedValue(), let size = extendedValue(),
                  size <= rbsp.count - p else { return nil }
            if type == 47 {
                guard let value = parsePayload(Array(rbsp[p..<p+size])) else { return nil }
                signal = value
            }
            p += size
        }
        return signal
    }

    private static func parsePayload(_ payload: [UInt8]) -> Signal? {
        var index = 0
        func bits(_ n: Int) -> Int? {
            guard n >= 0, index + n <= payload.count * 8 else { return nil }
            var value = 0
            for _ in 0..<n {
                value = (value << 1) | Int((payload[index / 8] >> (7-index%8)) & 1)
                index += 1
            }
            return value
        }
        guard let cancel = bits(1) else { return nil }
        if cancel == 1 { return .clear }
        guard let h = bits(1), let v = bits(1), let rotation = bits(16) else { return nil }
        var leadingZeros = 0
        while true {
            guard let bit = bits(1) else { return nil }
            if bit == 1 { break }
            leadingZeros += 1
            guard leadingZeros <= 14 else { return nil }
        }
        guard let suffix = bits(leadingZeros), let extensionFlag = bits(1),
              extensionFlag == 0 else { return nil }
        let period = (1 << leadingZeros) - 1 + suffix
        guard period <= 16_384 else { return nil }
        // Only accept exact 90-degree camera mounting orientations. Do not
        // mistake arbitrary artistic rotation or camera motion for mounting.
        guard rotation % 16_384 == 0 else { return nil }
        let value = CameraPictureOrientation(quarterTurns: -(rotation / 16_384),
            horizontalFlip: h == 1, verticalFlip: v == 1)
        return .orientation(value, persistent: period != 0)
    }
}


/// A failed transport can be reopened without starting a second user session.
/// Back off indefinitely while the user still wants the same camera.
struct CameraReconnectPolicy {
    private(set) var failures = 0
    var preferWiFi: Bool { failures % 2 == 0 }
    var delay: Double { min(30, pow(2, Double(min(failures, 5)))) }
    mutating func failed() { failures = min(failures + 1, 1000) }
    mutating func succeeded() { failures = 0 }
}

/// Stop and start follow the ride ID, not pause/resume or dashboard changes.
/// A user stop persists until the next ride; a transport failure can reopen
/// a new clip when the same ride's live image returns.
struct CameraRideCapturePolicy {
    enum Target: Hashable { case phone, camera }
    private(set) var rideID: UUID?
    private var attempted = Set<Target>()
    private var suppressed = Set<Target>()
    mutating func updateRide(_ id: UUID?) {
        guard rideID != id else { return }
        rideID = id
        attempted.removeAll()
        suppressed.removeAll()
    }
    mutating func claim(_ target: Target, ready: Bool) -> Bool {
        guard rideID != nil, ready, !attempted.contains(target), !suppressed.contains(target) else { return false }
        attempted.insert(target)
        return true
    }
    mutating func suppress(_ target: Target) { suppressed.insert(target) }
    mutating func transportInterrupted() { attempted.remove(.phone) }
}
