import Foundation

// Reused from the MIT-licensed ClickBridge implementation in this repository.
// Protocol facts and two reference vectors originate from TrainerHUD (MIT).
// See ../THIRD_PARTY_NOTICES.md. No BikeControl or GPL implementation is used.

enum ClickGATT {
    static let service = "FC82"
    static let legacyService = "00000001-19CA-4651-86E5-FA29DCDD09D1"
    static let notify = "00000002-19CA-4651-86E5-FA29DCDD09D1"
    static let write = "00000003-19CA-4651-86E5-FA29DCDD09D1"
    static let indicate = "00000004-19CA-4651-86E5-FA29DCDD09D1"
    static let battery = "2A19"
    static let firmware = "2A26"
    static let hardware = "2A27"

    // Complete source-backed write allowlist. Transport code must not invent
    // reset, unlock, haptic, DFU, or trainer commands.
    static let initialize = Data([0x52, 0x69, 0x64, 0x65, 0x4F, 0x6E])
    static let readDeviceInfo = Data([0x00, 0x08, 0x00])
}

enum ClickPacketError: Error, Equatable {
    case empty
    case tooLarge
    case truncated
    case varintOverflow
    case invalidField
    case unsupportedWire
    case missingBitmap
    case duplicateBitmap
    case invalidValue
}

enum ClickControllerSide: String, Codable, CaseIterable, Sendable {
    case left
    case right

    var label: String { self == .left ? "Links" : "Rechts" }
}

enum ClickButton: UInt32, Codable, CaseIterable, Sendable {
    case left = 1
    case up = 2
    case right = 4
    case down = 8
    case a = 16
    case b = 32
    case y = 64
    case z = 128
    case minus = 256
    case plus = 4096

    var side: ClickControllerSide {
        switch self {
        case .left, .up, .right, .down, .minus: return .left
        default: return .right
        }
    }
}

enum ClickPacket: Equatable, Sendable {
    case handshake
    case encryptionRequired
    case buttons(Set<ClickButton>, bitmap: UInt32)
    case battery(Int)
    case idle
    case stopped
    case lostControl
    case unknown(UInt8, Data)
}

private struct ClickWireField {
    let number: UInt64
    let wire: UInt8
    let value: UInt64?
}

private enum ClickWire {
    static func fields(_ data: Data) throws -> [ClickWireField] {
        let bytes = Array(data)
        var index = 0

        func varint() throws -> UInt64 {
            var value: UInt64 = 0
            for byteIndex in 0..<10 {
                guard index < bytes.count else { throw ClickPacketError.truncated }
                let byte = bytes[index]
                index += 1
                if byteIndex == 9, byte > 1 { throw ClickPacketError.varintOverflow }
                value |= UInt64(byte & 0x7F) << UInt64(byteIndex * 7)
                if byte & 0x80 == 0 { return value }
            }
            throw ClickPacketError.varintOverflow
        }

        func skip(_ count: Int) throws {
            guard count <= bytes.count - index else { throw ClickPacketError.truncated }
            index += count
        }

        var result: [ClickWireField] = []
        while index < bytes.count {
            let tag = try varint()
            let number = tag >> 3
            guard number > 0, number <= 536_870_911 else {
                throw ClickPacketError.invalidField
            }
            let wire = UInt8(tag & 7)
            var value: UInt64?
            switch wire {
            case 0:
                value = try varint()
            case 1:
                try skip(8)
            case 2:
                let count = try varint()
                guard count <= UInt64(bytes.count - index) else {
                    throw ClickPacketError.truncated
                }
                try skip(Int(count))
            case 5:
                try skip(4)
            default:
                throw ClickPacketError.unsupportedWire
            }
            result.append(ClickWireField(number: number, wire: wire, value: value))
        }
        return result
    }
}

enum ClickPacketDecoder {
    static func decode(_ data: Data) throws -> ClickPacket {
        guard !data.isEmpty else { throw ClickPacketError.empty }
        guard data.count <= 512 else { throw ClickPacketError.tooLarge }

        if data.starts(with: ClickGATT.initialize) {
            if data.count > 8 { return .encryptionRequired }
            if data == ClickGATT.initialize
                || data == ClickGATT.initialize + Data([0x02, 0x03]) {
                return .handshake
            }
            throw ClickPacketError.invalidValue
        }

        let opcode = data[data.startIndex]
        let payload = Data(data.dropFirst())
        switch opcode {
        case 0x23:
            let fields = try ClickWire.fields(payload)
            let bitmaps = fields.filter { $0.number == 1 }
            guard !bitmaps.isEmpty else { throw ClickPacketError.missingBitmap }
            guard bitmaps.count == 1 else { throw ClickPacketError.duplicateBitmap }
            guard let raw = bitmaps[0].value, raw <= UInt64(UInt32.max) else {
                throw ClickPacketError.invalidValue
            }
            let bitmap = UInt32(raw)
            let pressed = Set(ClickButton.allCases.filter { bitmap & $0.rawValue == 0 })
            return .buttons(pressed, bitmap: bitmap)
        case 0x19:
            let fields = try ClickWire.fields(payload).filter { $0.number == 2 }
            guard fields.count == 1, let percent = fields[0].value, percent <= 100 else {
                throw ClickPacketError.invalidValue
            }
            return .battery(Int(percent))
        case 0x15:
            return .idle
        case 0xFE:
            return .lostControl
        case 0xFF:
            if data == Data([0xFF, 0x05, 0x00, 0xEA, 0x05])
                || data == Data([0xFF, 0x05, 0x00, 0xFA, 0x05]) {
                return .stopped
            }
            return .unknown(opcode, payload)
        default:
            return .unknown(opcode, payload)
        }
    }
}

struct ClickManufacturerIdentity: Equatable, Sendable {
    let side: ClickControllerSide

    init?(data: Data) {
        let bytes = Array(data)
        guard bytes.count >= 3, bytes[0] == 0x4A, bytes[1] == 0x09 else { return nil }
        switch bytes[2] {
        case 0x0A: side = .right
        case 0x0B: side = .left
        default: return nil
        }
    }
}

enum ClickAssignmentError: Error, Equatable {
    case sideOccupied
    case deviceAlreadyAssigned
}

struct ClickControllerRegistry: Codable, Equatable, Sendable {
    private(set) var left: UUID?
    private(set) var right: UUID?

    func id(for side: ClickControllerSide) -> UUID? {
        side == .left ? left : right
    }

    func side(for id: UUID) -> ClickControllerSide? {
        if left == id { return .left }
        if right == id { return .right }
        return nil
    }

    mutating func assign(_ id: UUID, to side: ClickControllerSide) throws {
        if let current = self.side(for: id), current != side {
            throw ClickAssignmentError.deviceAlreadyAssigned
        }
        if let current = self.id(for: side), current != id {
            throw ClickAssignmentError.sideOccupied
        }
        if side == .left { left = id } else { right = id }
    }

    mutating func remove(_ side: ClickControllerSide) {
        if side == .left { left = nil } else { right = nil }
    }
}

enum ClickButtonPhase: String, Codable, Sendable {
    case down
    case up
    case longPress
}

struct ClickButtonEvent: Equatable, Sendable {
    let button: ClickButton
    let phase: ClickButtonPhase
    let duration: TimeInterval
}

struct ClickButtonTracker: Sendable {
    var debounce: TimeInterval = 0.08
    var longPress: TimeInterval = 0.6
    private var held: [ClickButton: TimeInterval] = [:]
    private var lastAccepted: [ClickButton: TimeInterval] = [:]
    private var previous: Set<ClickButton> = []

    mutating func update(_ pressed: Set<ClickButton>, at now: TimeInterval) -> [ClickButtonEvent] {
        var events: [ClickButtonEvent] = []
        for button in previous.subtracting(pressed).sorted(by: { $0.rawValue < $1.rawValue }) {
            if let start = held.removeValue(forKey: button) {
                let duration = max(0, now - start)
                events.append(.init(button: button, phase: .up, duration: duration))
                if duration >= longPress {
                    events.append(.init(button: button, phase: .longPress, duration: duration))
                }
            }
        }
        for button in pressed.subtracting(previous).sorted(by: { $0.rawValue < $1.rawValue }) {
            guard now - (lastAccepted[button] ?? -.infinity) >= debounce else { continue }
            held[button] = now
            lastAccepted[button] = now
            events.append(.init(button: button, phase: .down, duration: 0))
        }
        previous = pressed
        return events
    }

    mutating func reset() {
        held.removeAll()
        previous.removeAll()
        lastAccepted.removeAll()
    }
}

struct ClickReconnectPolicy: Equatable, Sendable {
    private(set) var failures = 0
    let maximumAttempts: Int

    init(maximumAttempts: Int = 8) {
        self.maximumAttempts = max(1, maximumAttempts)
    }

    mutating func nextDelay() -> TimeInterval? {
        guard failures < maximumAttempts else { return nil }
        let delay = min(60.0, pow(2.0, Double(failures)))
        failures += 1
        return delay
    }

    mutating func succeeded() { failures = 0 }
}

enum ClickSessionPhase: String, Codable, Sendable {
    case discovered
    case connecting
    case discovering
    case subscribing
    case initializing
    case awaitingInput
    case receiving
    case attention
    case disconnected
}

struct ClickSessionMachine: Sendable {
    private(set) var phase: ClickSessionPhase = .discovered
    private(set) var reason: String?

    @discardableResult
    mutating func advance(to next: ClickSessionPhase) -> Bool {
        let permitted: Bool
        switch (phase, next) {
        case (_, .disconnected), (_, .attention):
            permitted = true
        case (.discovered, .connecting), (.disconnected, .connecting),
             (.attention, .connecting), (.connecting, .discovering),
             (.discovering, .subscribing), (.subscribing, .initializing),
             (.initializing, .awaitingInput), (.awaitingInput, .receiving),
             (.receiving, .receiving):
            permitted = true
        default:
            permitted = false
        }
        if permitted {
            phase = next
            reason = nil
        }
        return permitted
    }

    mutating func fail(_ message: String) {
        phase = .attention
        reason = message
    }
}

enum ClickShiftDirection: Int, Codable, CaseIterable, Sendable {
    case down = -1
    case up = 1
}

struct ClickButtonBinding: Codable, Equatable, Sendable {
    var button: ClickButton
    var direction: ClickShiftDirection
}

enum ClickGearError: Error, Equatable {
    case invalidCount
    case invalidRatios
    case invalidStart
    case invalidTiming
    case invalidBindings
    case noTrainerOwner
    case busy
    case rateLimited
    case boundary
    case staleAcknowledgement
}

struct ClickGearConfiguration: Codable, Equatable, Sendable {
    var ratios: [Double]
    var startGear: Int
    var shiftInterval: TimeInterval
    var debounce: TimeInterval
    var longPress: TimeInterval
    var bindings: [ClickButtonBinding]
    var count: Int { ratios.count }

    static var standard: ClickGearConfiguration {
        ClickGearConfiguration(
            ratios: (0..<24).map { 0.75 * pow(6.0, Double($0) / 23.0) },
            startGear: 12,
            shiftInterval: 0.12,
            debounce: 0.08,
            longPress: 0.6,
            bindings: [
                .init(button: .minus, direction: .down),
                .init(button: .plus, direction: .up)
            ]
        )
    }

    func validate() throws {
        guard (2...64).contains(count) else { throw ClickGearError.invalidCount }
        guard ratios.allSatisfy({ $0.isFinite && (0.05...20).contains($0) }),
              zip(ratios, ratios.dropFirst()).allSatisfy({ $0.0 < $0.1 }) else {
            throw ClickGearError.invalidRatios
        }
        guard (1...count).contains(startGear) else { throw ClickGearError.invalidStart }
        guard shiftInterval.isFinite, (0...2).contains(shiftInterval),
              debounce.isFinite, (0.01...0.5).contains(debounce),
              longPress.isFinite, (0.3...3).contains(longPress) else {
            throw ClickGearError.invalidTiming
        }
        guard Set(bindings.map(\.button)).count == bindings.count else {
            throw ClickGearError.invalidBindings
        }
    }

    func direction(for event: ClickButtonEvent) -> ClickShiftDirection? {
        guard event.phase == .down else { return nil }
        return bindings.first { $0.button == event.button }?.direction
    }

    mutating func resize(_ count: Int) throws {
        guard (2...64).contains(count), let low = ratios.first, let high = ratios.last else {
            throw ClickGearError.invalidCount
        }
        ratios = (0..<count).map { low * pow(high / low, Double($0) / Double(count - 1)) }
        startGear = min(count, max(1, startGear))
        try validate()
    }
}

struct ClickGearIntent: Equatable, Sendable {
    let id: UUID
    let gear: Int
    let ratio: Double
    let direction: ClickShiftDirection
}

enum ClickGearEvidence: String, Codable, Sendable {
    case trainerCoreAccepted
}

// This state machine only emits a gear intent. It has no BLE dependency and
// cannot send a trainer command; TrainerCore remains the sole FTMS owner.
struct ClickGearEngine: Sendable {
    let configuration: ClickGearConfiguration
    private(set) var acceptedGear: Int?
    private(set) var pending: ClickGearIntent?
    private var lastAcceptedAt: TimeInterval?

    init(
        configuration: ClickGearConfiguration = .standard,
        lastAcceptedGear: Int? = nil
    ) throws {
        try configuration.validate()
        self.configuration = configuration
        acceptedGear = lastAcceptedGear.flatMap {
            (1...configuration.count).contains($0) ? $0 : nil
        }
    }

    mutating func request(
        _ direction: ClickShiftDirection,
        at now: TimeInterval,
        trainerOwnerAvailable: Bool
    ) throws -> ClickGearIntent {
        guard trainerOwnerAvailable else { throw ClickGearError.noTrainerOwner }
        guard pending == nil else { throw ClickGearError.busy }
        if let lastAcceptedAt, now - lastAcceptedAt < configuration.shiftInterval {
            throw ClickGearError.rateLimited
        }
        let gear = (acceptedGear ?? configuration.startGear) + direction.rawValue
        guard (1...configuration.count).contains(gear) else {
            throw ClickGearError.boundary
        }
        let intent = ClickGearIntent(
            id: UUID(),
            gear: gear,
            ratio: configuration.ratios[gear - 1],
            direction: direction
        )
        pending = intent
        return intent
    }

    mutating func acknowledge(
        _ intent: ClickGearIntent,
        evidence: ClickGearEvidence,
        at now: TimeInterval
    ) throws {
        guard pending == intent else { throw ClickGearError.staleAcknowledgement }
        acceptedGear = intent.gear
        lastAcceptedAt = now
        pending = nil
    }

    mutating func reject(_ intent: ClickGearIntent) {
        if pending?.id == intent.id { pending = nil }
    }
}
