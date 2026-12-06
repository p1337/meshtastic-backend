import Foundation

enum RideDataField: String, CaseIterable, Identifiable {
    case speed
    case distance
    case averageSpeed
    case maximumSpeed
    case ridingTime
    case totalTime
    case pausedTime
    case elevation
    case grade
    case ascent
    case descent
    case heartRate
    case cadence
    case power
    case powerBalance
    case temperature
    case sensorBattery
    case calories
    case cameraFeed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .speed: "Tempo"
        case .distance: "Distanz"
        case .averageSpeed: "Ø Tempo"
        case .maximumSpeed: "Maximum"
        case .ridingTime: "Fahrtzeit"
        case .totalTime: "Gesamtzeit"
        case .pausedTime: "Pausenzeit"
        case .elevation: "Höhe"
        case .grade: "Steigung"
        case .ascent: "Aufstieg"
        case .descent: "Abstieg"
        case .heartRate: "Puls"
        case .cadence: "Kadenz"
        case .power: "Leistung"
        case .powerBalance: "Balance"
        case .temperature: "Temperatur"
        case .sensorBattery: "Sensorakku"
        case .calories: "Kalorien"
        case .cameraFeed: "Kamera / Livebild"
        }
    }

    var sourceKind: RideMetricSourceKind {
        switch self {
        case .speed, .distance, .averageSpeed, .maximumSpeed,
             .elevation, .grade, .ascent, .descent:
            .gps
        case .ridingTime, .totalTime, .pausedTime:
            .rideSession
        case .heartRate, .cadence, .power, .powerBalance,
             .temperature, .sensorBattery:
            .bluetooth
        case .calories:
            .ftms
        case .cameraFeed:
            .wifi
        }
    }
}

enum RideMetricSourceKind: String, Equatable {
    case gps
    case rideSession
    case bluetooth
    case ftms
    case wifi
    case appleWatch
    case estimate
    case unavailable

    var compactLabel: String {
        switch self {
        case .gps: "GPS"
        case .rideSession: "FAHRT"
        case .bluetooth: "BLE"
        case .ftms: "FTMS"
        case .wifi: "WLAN"
        case .appleWatch: "WATCH"
        case .estimate: "SCHÄTZUNG"
        case .unavailable: "–"
        }
    }

    var title: String {
        switch self {
        case .gps: "iPhone-GPS"
        case .rideSession: "Fahrtsitzung"
        case .bluetooth: "Bluetooth-Sensor"
        case .ftms: "FTMS-Trainer"
        case .wifi: "Kamera-Livestream"
        case .appleWatch: "Apple Watch"
        case .estimate: "Schätzung"
        case .unavailable: "Keine Quelle"
        }
    }
}

struct RideMetricSource: Equatable {
    let kind: RideMetricSourceKind
    let deviceName: String?

    static func builtIn(_ kind: RideMetricSourceKind) -> RideMetricSource {
        RideMetricSource(kind: kind, deviceName: nil)
    }

    static func connectedSensor(name: String?, isFTMS: Bool) -> RideMetricSource {
        RideMetricSource(
            kind: isFTMS ? .ftms : .bluetooth,
            deviceName: normalizedDeviceName(name)
        )
    }

    static let unavailable = RideMetricSource(kind: .unavailable, deviceName: nil)

    var compactLabel: String { kind.compactLabel }

    var accessibilityLabel: String {
        guard let deviceName else { return kind.title }
        return "\(kind.title), \(deviceName)"
    }

    private static func normalizedDeviceName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return String(trimmed.prefix(80))
    }
}

enum CockpitTextSize: String, CaseIterable, Identifiable {
    case compact
    case medium
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: "Klein"
        case .medium: "Mittel"
        case .large: "Groß"
        }
    }
}

enum CockpitConfiguration {
    static let allowedFieldCounts = [1, 2, 4, 6, 8]
    static let maximumFieldCount = 8
    static let defaultFields: [RideDataField] = [
        .speed,
        .distance,
        .averageSpeed,
        .maximumSpeed,
        .ridingTime,
        .elevation,
        .heartRate,
        .power
    ]

    static func normalizedFieldCount(_ count: Int) -> Int {
        allowedFieldCounts.contains(count) ? count : 6
    }

    static func field(rawValue: String, slot: Int) -> RideDataField {
        if let field = RideDataField(rawValue: rawValue) { return field }
        let safeSlot = min(max(slot, 0), defaultFields.count - 1)
        return defaultFields[safeSlot]
    }

    static func suggestedTextSize(fieldCount: Int) -> CockpitTextSize {
        switch normalizedFieldCount(fieldCount) {
        case 1: .large
        case 2, 4: .medium
        default: .compact
        }
    }

    static func textSize(rawValue: String, fieldCount: Int) -> CockpitTextSize {
        CockpitTextSize(rawValue: rawValue) ?? suggestedTextSize(fieldCount: fieldCount)
    }
}


/// A rectangular camera tile uses actual cockpit slots. Values of covered
/// fields stay configured and reappear when the camera is shrunk or detached.
struct CameraCockpitBlock: Equatable {
    let anchor: Int
    let width: Int
    let height: Int
    let columns: Int
    var slots: [Int] {
        (0..<height).flatMap { row in
            (0..<width).map { col in anchor + row * columns + col }
        }
    }
}

enum CameraCockpitGridPolicy {
    static func columns(for count: Int) -> Int {
        switch CockpitConfiguration.normalizedFieldCount(count) {
        case 1: return 1
        case 2, 4: return 2
        case 6: return 3
        default: return 4
        }
    }

    static func block(slot: Int, fieldCount: Int, requestedSpan: Int) -> CameraCockpitBlock? {
        let count = CockpitConfiguration.normalizedFieldCount(fieldCount)
        guard (0..<count).contains(slot) else { return nil }
        let columns = columns(for: count)
        let rows = count / columns
        let width = requestedSpan >= 2 ? min(2, columns) : 1
        let height = requestedSpan >= 4 && width == 2 ? min(2, rows) : 1
        let row = min(slot / columns, rows - height)
        let col = min(slot % columns, columns - width)
        return CameraCockpitBlock(anchor: row * columns + col, width: width,
                                  height: height, columns: columns)
    }
}
