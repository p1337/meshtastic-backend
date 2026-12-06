import Foundation

enum SensorParseError: Error {
    case truncated
}

struct HeartRateMeasurement: Equatable {
    let beatsPerMinute: Int
    let contactDetected: Bool?
    let rrIntervalsSeconds: [Double]
}

struct RevolutionMeasurement: Equatable {
    let wheelRevolutions: UInt32?
    let wheelEventTime: UInt16?
    let crankRevolutions: UInt16?
    let crankEventTime: UInt16?
}

struct CyclingPowerMeasurement: Equatable {
    let watts: Int
    let pedalPowerBalancePercent: Double?
    let wheelRevolutions: UInt32?
    let wheelEventTime: UInt16?
    let crankRevolutions: UInt16?
    let crankEventTime: UInt16?
}

struct IndoorBikeMeasurement: Equatable {
    let speedKmh: Double?
    let cadenceRpm: Double?
    let resistanceLevel: Double?
    let powerWatts: Int?
    let heartRateBpm: Int?
    let totalEnergyKcal: Int?
    let energyPerHourKcal: Int?
    let energyPerMinuteKcal: Int?
    let metabolicEquivalent: Double?
    let elapsedSeconds: Int?
    let remainingSeconds: Int?
}

enum BikeSensorParser {
    static func heartRate(_ data: Data) throws -> HeartRateMeasurement {
        var cursor = ByteCursor(data)
        let flags = try cursor.readUInt8()
        let bpm = flags & 0x01 != 0
            ? Int(try cursor.readUInt16())
            : Int(try cursor.readUInt8())
        let contactBits = flags & 0x06
        let contact: Bool? = contactBits == 0x06 ? true : (contactBits == 0x04 ? false : nil)
        if flags & 0x08 != 0 { _ = try cursor.readUInt16() }
        var rrIntervals: [Double] = []
        if flags & 0x10 != 0 {
            while cursor.remaining >= 2 {
                rrIntervals.append(Double(try cursor.readUInt16()) / 1_024)
            }
        }
        return HeartRateMeasurement(
            beatsPerMinute: bpm,
            contactDetected: contact,
            rrIntervalsSeconds: rrIntervals
        )
    }

    static func cyclingSpeedAndCadence(_ data: Data) throws -> RevolutionMeasurement {
        var cursor = ByteCursor(data)
        let flags = try cursor.readUInt8()
        let wheelRevolutions = flags & 0x01 != 0 ? try cursor.readUInt32() : nil
        let wheelEventTime = flags & 0x01 != 0 ? try cursor.readUInt16() : nil
        let crankRevolutions = flags & 0x02 != 0 ? try cursor.readUInt16() : nil
        let crankEventTime = flags & 0x02 != 0 ? try cursor.readUInt16() : nil
        return RevolutionMeasurement(
            wheelRevolutions: wheelRevolutions,
            wheelEventTime: wheelEventTime,
            crankRevolutions: crankRevolutions,
            crankEventTime: crankEventTime
        )
    }

    static func cyclingPower(_ data: Data) throws -> CyclingPowerMeasurement {
        var cursor = ByteCursor(data)
        let flags = try cursor.readUInt16()
        let power = Int(Int16(bitPattern: try cursor.readUInt16()))
        let pedalBalance = flags & 0x0001 != 0
            ? Double(try cursor.readUInt8()) / 2
            : nil
        if flags & 0x0004 != 0 { _ = try cursor.readUInt16() }
        let wheelRevolutions = flags & 0x0010 != 0 ? try cursor.readUInt32() : nil
        let wheelEventTime = flags & 0x0010 != 0 ? try cursor.readUInt16() : nil
        let crankRevolutions = flags & 0x0020 != 0 ? try cursor.readUInt16() : nil
        let crankEventTime = flags & 0x0020 != 0 ? try cursor.readUInt16() : nil
        return CyclingPowerMeasurement(
            watts: power,
            pedalPowerBalancePercent: pedalBalance,
            wheelRevolutions: wheelRevolutions,
            wheelEventTime: wheelEventTime,
            crankRevolutions: crankRevolutions,
            crankEventTime: crankEventTime
        )
    }

    static func indoorBikeData(_ data: Data) throws -> IndoorBikeMeasurement {
        var cursor = ByteCursor(data)
        let flags = try cursor.readUInt16()
        let speed = flags & 0x0001 == 0 ? Double(try cursor.readUInt16()) / 100 : nil
        if flags & 0x0002 != 0 { _ = try cursor.readUInt16() }
        let cadence = flags & 0x0004 != 0 ? Double(try cursor.readUInt16()) / 2 : nil
        if flags & 0x0008 != 0 { _ = try cursor.readUInt16() }
        if flags & 0x0010 != 0 { _ = try cursor.readUInt24() }
        let resistance = flags & 0x0020 != 0
            ? Double(Int16(bitPattern: try cursor.readUInt16())) / 10
            : nil
        let power = flags & 0x0040 != 0
            ? Int(Int16(bitPattern: try cursor.readUInt16()))
            : nil
        if flags & 0x0080 != 0 { _ = try cursor.readUInt16() }
        let totalEnergy = flags & 0x0100 != 0
            ? validUInt16(try cursor.readUInt16())
            : nil
        let energyPerHour = flags & 0x0100 != 0
            ? validUInt16(try cursor.readUInt16())
            : nil
        let energyPerMinute = flags & 0x0100 != 0
            ? validUInt8(try cursor.readUInt8())
            : nil
        let heartRate = flags & 0x0200 != 0 ? Int(try cursor.readUInt8()) : nil
        let metabolicEquivalent = flags & 0x0400 != 0
            ? validUInt8(try cursor.readUInt8()).map { Double($0) / 10 }
            : nil
        let elapsedSeconds = flags & 0x0800 != 0
            ? validUInt16(try cursor.readUInt16())
            : nil
        let remainingSeconds = flags & 0x1000 != 0
            ? validUInt16(try cursor.readUInt16())
            : nil
        return IndoorBikeMeasurement(
            speedKmh: speed,
            cadenceRpm: cadence,
            resistanceLevel: resistance,
            powerWatts: power,
            heartRateBpm: heartRate,
            totalEnergyKcal: totalEnergy,
            energyPerHourKcal: energyPerHour,
            energyPerMinuteKcal: energyPerMinute,
            metabolicEquivalent: metabolicEquivalent,
            elapsedSeconds: elapsedSeconds,
            remainingSeconds: remainingSeconds
        )
    }

    private static func validUInt16(_ value: UInt16) -> Int? {
        value == .max ? nil : Int(value)
    }

    private static func validUInt8(_ value: UInt8) -> Int? {
        value == .max ? nil : Int(value)
    }

    static func batteryLevel(_ data: Data) throws -> Int {
        var cursor = ByteCursor(data)
        return min(100, Int(try cursor.readUInt8()))
    }

    static func temperatureCelsius(_ data: Data) throws -> Double {
        var cursor = ByteCursor(data)
        let rawValue = Int16(bitPattern: try cursor.readUInt16())
        return Double(rawValue) / 100
    }
}

private struct ByteCursor {
    private let bytes: [UInt8]
    private(set) var offset = 0

    init(_ data: Data) { bytes = Array(data) }
    var remaining: Int { bytes.count - offset }

    mutating func readUInt8() throws -> UInt8 {
        guard remaining >= 1 else { throw SensorParseError.truncated }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func readUInt16() throws -> UInt16 {
        let low = UInt16(try readUInt8())
        return low | (UInt16(try readUInt8()) << 8)
    }

    mutating func readUInt24() throws -> UInt32 {
        let low = UInt32(try readUInt16())
        return low | (UInt32(try readUInt8()) << 16)
    }

    mutating func readUInt32() throws -> UInt32 {
        let low = UInt32(try readUInt16())
        return low | (UInt32(try readUInt16()) << 16)
    }
}


/// Recognize standardized bicycle sensors by their GATT services, never
/// by manufacturer alone. Battery and Device Information are not evidence
/// that a device measures cycling data.
enum BikeSensorDiscoveryPolicy {
    static let measurementServices: Set<String> = ["180D", "1816", "1818", "1826", "181A"]

    static func canonicalUUID(_ value: String) -> String {
        let id = value.uppercased()
        if id.count == 36 && id.hasPrefix("0000") &&
            id.hasSuffix("-0000-1000-8000-00805F9B34FB") {
            return String(id.dropFirst(4).prefix(4))
        }
        return id
    }

    static func hasMeasurementService(_ services: [String]) -> Bool {
        services.contains { measurementServices.contains(canonicalUUID($0)) }
    }

    static func shouldDisplay(services: [String], name: String?,
                              known: Bool, click: Bool,
                              manualScan: Bool, connectable: Bool) -> Bool {
        if known || click || hasMeasurementService(services) { return true }
        guard manualScan, connectable, let name,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let lower = name.lowercased()
        let hints = ["cadence", "speed", "heart rate", "heartrate", "hrm", "puls",
                     "trittfrequenz", "powermeter", "power meter", "polar h", "wahoo",
                     "tickr", "garmin", "magene", "coospo", "favero", "assioma",
                     "quarq", "stages", "4iiii", "igpsport", "van rysel", "vanrysel",
                     "saris", "tacx", "elite", "ciclosport", "bryton", "sigma",
                     "suunto", "trainer", "cycling", "bike sensor"]
        return services.isEmpty || hints.contains { lower.contains($0) }
    }
}

enum BikeRevolutionProfile: Hashable {
    case csc, cyclingPower
    var wheelTicksPerSecond: Double { self == .csc ? 1024 : 2048 }
    var crankTicksPerSecond: Double { 1024 }
}

/// Independent baseline per sensor and measurement profile. A reconnect
/// cannot reuse the previous session's revolution counters.
struct BikeRevolutionTracker {
    private var wheelCount: UInt32?
    private var wheelTime: UInt16?
    private var crankCount: UInt16?
    private var crankTime: UInt16?
    private var wheelMotion: Date?
    private var crankMotion: Date?
    private var wheelPacket: Date?
    private var crankPacket: Date?

    struct Values {
        var speedKmh: Double?
        var cadenceRpm: Double?
    }

    mutating func update(_ measurement: RevolutionMeasurement, profile: BikeRevolutionProfile,
                         circumference: Double, at now: Date) -> Values {
        var result = Values()
        if let count = measurement.wheelRevolutions, let ticks = measurement.wheelEventTime {
            if let old = wheelCount, let previous = wheelTime,
               let packet = wheelPacket, now.timeIntervalSince(packet) < 20 {
                let elapsed = ticks &- previous
                if count > old && elapsed > 0 {
                    let speed = Double(count - old) * circumference *
                        profile.wheelTicksPerSecond * 3.6 / Double(elapsed)
                    if speed.isFinite && (0...200).contains(speed) { result.speedKmh = speed }
                    wheelMotion = now
                } else if count == old {
                    if now.timeIntervalSince(wheelMotion ?? packet) >= 5 { result.speedKmh = 0 }
                } else { wheelMotion = now }
            } else { wheelMotion = now }
            wheelCount = count; wheelTime = ticks; wheelPacket = now
        }
        if let count = measurement.crankRevolutions, let ticks = measurement.crankEventTime {
            if let old = crankCount, let previous = crankTime,
               let packet = crankPacket, now.timeIntervalSince(packet) < 20 {
                let elapsed = ticks &- previous
                let revolutions = count &- old
                if revolutions > 0 && elapsed > 0 {
                    let rpm = Double(revolutions) * 60 * profile.crankTicksPerSecond / Double(elapsed)
                    if rpm.isFinite && (0...300).contains(rpm) { result.cadenceRpm = rpm }
                    crankMotion = now
                } else if revolutions == 0 {
                    if now.timeIntervalSince(crankMotion ?? packet) >= 4 { result.cadenceRpm = 0 }
                } else { crankMotion = now }
            } else { crankMotion = now }
            crankCount = count; crankTime = ticks; crankPacket = now
        }
        return result
    }
}
