import Foundation

enum SensorMetricKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case heartRate
    case cadence
    case power
    case speed
    case pedalBalance
    case temperature
    case battery
    case totalEnergy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heartRate: return "Puls"
        case .cadence: return "Trittfrequenz"
        case .power: return "Leistung"
        case .speed: return "Geschwindigkeit"
        case .pedalBalance: return "Balance"
        case .temperature: return "Temperatur"
        case .battery: return "Sensor-Akku"
        case .totalEnergy: return "Trainer-Kalorien"
        }
    }
}

struct SensorSourcePreferences: Codable, Equatable {
    private var deviceIDs: [String: UUID] = [:]

    func preferredDeviceID(for metric: SensorMetricKind) -> UUID? {
        deviceIDs[metric.rawValue]
    }

    mutating func setPreferredDeviceID(_ deviceID: UUID?, for metric: SensorMetricKind) {
        deviceIDs[metric.rawValue] = deviceID
    }

    private enum CodingKeys: String, CodingKey { case deviceIDs }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decoded = try container.decodeIfPresent([String: UUID].self, forKey: .deviceIDs) ?? [:]
        let allowed = Set(SensorMetricKind.allCases.map(\.rawValue))
        deviceIDs = decoded.filter { allowed.contains($0.key) }
    }
}

enum SensorSourcePreferenceStore {
    static let defaultsKey = "streckenschmiede.sensor-source-preferences.v1"

    static func load(from defaults: UserDefaults = .standard) -> SensorSourcePreferences {
        guard let data = defaults.data(forKey: defaultsKey),
              let preferences = try? JSONDecoder().decode(SensorSourcePreferences.self, from: data) else {
            return SensorSourcePreferences()
        }
        return preferences
    }

    static func save(_ preferences: SensorSourcePreferences, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(preferences) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}

struct SensorSourceCandidate: Equatable {
    let deviceID: UUID
    let isConnected: Bool
    let hasValue: Bool
    let updatedAt: Date
}

enum SensorSourceSelector {
    static func select(
        from candidates: [SensorSourceCandidate],
        preferredDeviceID: UUID?
    ) -> UUID? {
        let usable = candidates.filter { $0.isConnected && $0.hasValue }
        if let preferredDeviceID,
           usable.contains(where: { $0.deviceID == preferredDeviceID }) {
            return preferredDeviceID
        }
        return usable.sorted {
            if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
            return $0.deviceID.uuidString < $1.deviceID.uuidString
        }.first?.deviceID
    }
}
