import Foundation

struct RideSensorSnapshot: Equatable {
    var heartRateBpm: Int?
    var cadenceRpm: Int?
    var powerWatts: Int?
    var temperatureCelsius: Double?

    static let empty = RideSensorSnapshot(
        heartRateBpm: nil,
        cadenceRpm: nil,
        powerWatts: nil,
        temperatureCelsius: nil
    )
}

/// Keeps asynchronous BLE values from being copied indefinitely into the GPS
/// timeline. Fast-changing values expire quickly; temperature may update much
/// less often but is still bounded. A one-second receive-order tolerance lets
/// a sensor callback and its matching GPS callback arrive in either order.
enum RideSensorSnapshotPolicy {
    static let fastMetricMaximumAge: TimeInterval = 5
    static let temperatureMaximumAge: TimeInterval = 300
    static let futureTolerance: TimeInterval = 1

    static func snapshot(
        at timestamp: Date,
        heartRateBpm: Int?,
        heartRateUpdatedAt: Date?,
        cadenceRpm: Double?,
        cadenceUpdatedAt: Date?,
        powerWatts: Int?,
        powerUpdatedAt: Date?,
        temperatureCelsius: Double?,
        temperatureUpdatedAt: Date?
    ) -> RideSensorSnapshot {
        RideSensorSnapshot(
            heartRateBpm: freshInteger(
                heartRateBpm,
                updatedAt: heartRateUpdatedAt,
                timestamp: timestamp,
                maximumAge: fastMetricMaximumAge,
                range: 20...250
            ),
            cadenceRpm: freshCadence(
                cadenceRpm,
                updatedAt: cadenceUpdatedAt,
                timestamp: timestamp
            ),
            powerWatts: freshInteger(
                powerWatts,
                updatedAt: powerUpdatedAt,
                timestamp: timestamp,
                maximumAge: fastMetricMaximumAge,
                range: 0...5_000
            ),
            temperatureCelsius: freshDouble(
                temperatureCelsius,
                updatedAt: temperatureUpdatedAt,
                timestamp: timestamp,
                maximumAge: temperatureMaximumAge,
                range: -80...80
            )
        )
    }

    private static func freshCadence(
        _ value: Double?,
        updatedAt: Date?,
        timestamp: Date
    ) -> Int? {
        guard let value,
              value.isFinite,
              (0...255).contains(value),
              isFresh(updatedAt, at: timestamp, maximumAge: fastMetricMaximumAge) else {
            return nil
        }
        return Int(value.rounded())
    }

    private static func freshInteger(
        _ value: Int?,
        updatedAt: Date?,
        timestamp: Date,
        maximumAge: TimeInterval,
        range: ClosedRange<Int>
    ) -> Int? {
        guard let value,
              range.contains(value),
              isFresh(updatedAt, at: timestamp, maximumAge: maximumAge) else {
            return nil
        }
        return value
    }

    private static func freshDouble(
        _ value: Double?,
        updatedAt: Date?,
        timestamp: Date,
        maximumAge: TimeInterval,
        range: ClosedRange<Double>
    ) -> Double? {
        guard let value,
              value.isFinite,
              range.contains(value),
              isFresh(updatedAt, at: timestamp, maximumAge: maximumAge) else {
            return nil
        }
        return value
    }

    private static func isFresh(
        _ updatedAt: Date?,
        at timestamp: Date,
        maximumAge: TimeInterval
    ) -> Bool {
        guard let updatedAt else { return false }
        let age = timestamp.timeIntervalSince(updatedAt)
        return age >= -futureTolerance && age <= maximumAge
    }
}

enum RideSampleGPXMapper {
    static func point(from sample: RideSample) -> GPXPoint {
        var extensions = GPXPointExtensions()
        if sample.speedMetersPerSecond.isFinite,
           (0...35).contains(sample.speedMetersPerSecond) {
            extensions.speedMetersPerSecond = sample.speedMetersPerSecond
        }
        if let heartRate = sample.heartRateBpm, (20...250).contains(heartRate) {
            extensions.heartRateBpm = heartRate
        }
        if let cadence = sample.cadenceRpm, (0...255).contains(cadence) {
            extensions.cadenceRpm = cadence
        }
        if let power = sample.powerWatts, (0...5_000).contains(power) {
            extensions.powerWatts = power
        }
        if let temperature = sample.temperatureCelsius,
           temperature.isFinite,
           (-80...80).contains(temperature) {
            extensions.temperatureCelsius = temperature
        }
        return GPXPoint(
            latitude: sample.latitude,
            longitude: sample.longitude,
            elevationMeters: sample.verticalAccuracy >= 0 ? sample.altitude : nil,
            timestamp: sample.timestamp,
            extensions: extensions
        )
    }
}
