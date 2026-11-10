import Foundation

struct RideVideoTelemetryPoint: Equatable {
    let rideElapsedSeconds: Double
    let latitude: Double
    let longitude: Double
    let elevationMeters: Double?
    let speedKmh: Double?
    let heartRateBpm: Double?
    let cadenceRpm: Double?
    let powerWatts: Double?
    let temperatureCelsius: Double?

    var isValid: Bool {
        rideElapsedSeconds.isFinite
            && rideElapsedSeconds >= 0
            && latitude.isFinite
            && longitude.isFinite
            && (-90...90).contains(latitude)
            && (-180...180).contains(longitude)
            && valid(elevationMeters, range: -1_000...10_000)
            && valid(speedKmh, range: 0...126)
            && valid(heartRateBpm, range: 20...250)
            && valid(cadenceRpm, range: 0...300)
            && valid(powerWatts, range: 0...5_000)
            && valid(temperatureCelsius, range: -80...80)
    }

    private func valid(_ value: Double?, range: ClosedRange<Double>) -> Bool {
        guard let value else { return true }
        return value.isFinite && range.contains(value)
    }
}

struct RideVideoTelemetrySample: Equatable {
    let rideElapsedSeconds: Double
    let latitude: Double
    let longitude: Double
    let elevationMeters: Double?
    let speedKmh: Double?
    let heartRateBpm: Double?
    let cadenceRpm: Double?
    let powerWatts: Double?
    let temperatureCelsius: Double?
}

enum RideVideoPlaybackAvailability: Equatable {
    case available
    case beforeRide
    case afterRide
    case gpsGap
}

struct RideVideoPlaybackPosition: Equatable {
    let videoPTSSeconds: Double
    let rideElapsedSeconds: Double
    let availability: RideVideoPlaybackAvailability
    let sample: RideVideoTelemetrySample?
    let gpsGapSeconds: Double?
}

enum RideVideoPlaybackTimelineError: LocalizedError {
    case invalidAlignment
    case insufficientTimedPoints
    case invalidPointSequence

    var errorDescription: String? {
        switch self {
        case .invalidAlignment:
            return "Die gespeicherte Videoausrichtung ist ungültig."
        case .insufficientTimedPoints:
            return "Die Fahrt enthält keine zeitlich zuordenbaren GPS-Punkte."
        case .invalidPointSequence:
            return "Die zeitliche GPS-Reihenfolge der Fahrt ist ungültig."
        }
    }
}

struct RideVideoPlaybackTimeline: Equatable {
    static let defaultMaximumInterpolationGapSeconds = 15.0

    let points: [RideVideoTelemetryPoint]
    let maximumInterpolationGapSeconds: Double

    init(
        points: [RideVideoTelemetryPoint],
        maximumInterpolationGapSeconds: Double = RideVideoPlaybackTimeline.defaultMaximumInterpolationGapSeconds
    ) throws {
        guard !points.isEmpty else {
            throw RideVideoPlaybackTimelineError.insufficientTimedPoints
        }
        guard maximumInterpolationGapSeconds.isFinite,
              maximumInterpolationGapSeconds > 0,
              points.allSatisfy(\.isValid) else {
            throw RideVideoPlaybackTimelineError.invalidPointSequence
        }
        for index in 1..<points.count where
            points[index].rideElapsedSeconds <= points[index - 1].rideElapsedSeconds {
            throw RideVideoPlaybackTimelineError.invalidPointSequence
        }
        self.points = points
        self.maximumInterpolationGapSeconds = maximumInterpolationGapSeconds
    }

    static func make(
        from document: GPXDocument,
        rideStartedAt: Date,
        maximumInterpolationGapSeconds: Double = RideVideoPlaybackTimeline.defaultMaximumInterpolationGapSeconds
    ) throws -> RideVideoPlaybackTimeline {
        var timelinePoints: [RideVideoTelemetryPoint] = []
        timelinePoints.reserveCapacity(document.primaryRoutePoints.count)
        var previousSourcePoint: GPXPoint?
        var previousElapsedSeconds: Double?

        for point in document.primaryRoutePoints {
            guard let timestamp = point.timestamp,
                  point.latitude.isFinite,
                  point.longitude.isFinite,
                  (-90...90).contains(point.latitude),
                  (-180...180).contains(point.longitude) else { continue }
            let elapsed = timestamp.timeIntervalSince(rideStartedAt)
            guard elapsed.isFinite, elapsed >= 0 else { continue }
            if let previousElapsedSeconds, elapsed <= previousElapsedSeconds {
                continue
            }

            let extensions = point.extensions
            let speedKmh = validatedSpeed(
                point: point,
                elapsedSeconds: elapsed,
                previousPoint: previousSourcePoint,
                previousElapsedSeconds: previousElapsedSeconds
            )
            let timelinePoint = RideVideoTelemetryPoint(
                rideElapsedSeconds: elapsed,
                latitude: point.latitude,
                longitude: point.longitude,
                elevationMeters: bounded(point.elevationMeters, range: -1_000...10_000),
                speedKmh: speedKmh,
                heartRateBpm: bounded(extensions.heartRateBpm.map { Double($0) }, range: 20...250),
                cadenceRpm: bounded(extensions.cadenceRpm.map { Double($0) }, range: 0...300),
                powerWatts: bounded(extensions.powerWatts.map { Double($0) }, range: 0...5_000),
                temperatureCelsius: bounded(extensions.temperatureCelsius, range: -80...80)
            )
            guard timelinePoint.isValid else { continue }
            timelinePoints.append(timelinePoint)
            previousSourcePoint = point
            previousElapsedSeconds = elapsed
        }

        return try RideVideoPlaybackTimeline(
            points: timelinePoints,
            maximumInterpolationGapSeconds: maximumInterpolationGapSeconds
        )
    }

    func position(
        videoPTSSeconds: Double,
        scale: Double,
        offsetSeconds: Double
    ) throws -> RideVideoPlaybackPosition {
        guard videoPTSSeconds.isFinite,
              videoPTSSeconds >= 0,
              scale.isFinite,
              scale > 0,
              offsetSeconds.isFinite else {
            throw RideVideoPlaybackTimelineError.invalidAlignment
        }
        let elapsed = scale * videoPTSSeconds + offsetSeconds
        guard elapsed.isFinite else {
            throw RideVideoPlaybackTimelineError.invalidAlignment
        }

        guard let first = points.first, let last = points.last else {
            throw RideVideoPlaybackTimelineError.insufficientTimedPoints
        }
        if elapsed < first.rideElapsedSeconds {
            return position(
                videoPTSSeconds: videoPTSSeconds,
                rideElapsedSeconds: elapsed,
                availability: .beforeRide
            )
        }
        if elapsed > last.rideElapsedSeconds {
            return position(
                videoPTSSeconds: videoPTSSeconds,
                rideElapsedSeconds: elapsed,
                availability: .afterRide
            )
        }

        var lower = 0
        var upper = points.count - 1
        while lower < upper {
            let middle = (lower + upper) / 2
            if points[middle].rideElapsedSeconds < elapsed {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        let right = points[lower]
        if right.rideElapsedSeconds == elapsed || lower == 0 {
            return position(videoPTSSeconds: videoPTSSeconds, point: right)
        }
        let left = points[lower - 1]
        let gap = right.rideElapsedSeconds - left.rideElapsedSeconds
        guard gap <= maximumInterpolationGapSeconds else {
            return RideVideoPlaybackPosition(
                videoPTSSeconds: videoPTSSeconds,
                rideElapsedSeconds: elapsed,
                availability: .gpsGap,
                sample: nil,
                gpsGapSeconds: gap
            )
        }
        let fraction = max(0, min(1, (elapsed - left.rideElapsedSeconds) / gap))
        return RideVideoPlaybackPosition(
            videoPTSSeconds: videoPTSSeconds,
            rideElapsedSeconds: elapsed,
            availability: .available,
            sample: RideVideoTelemetrySample(
                rideElapsedSeconds: elapsed,
                latitude: interpolate(left.latitude, right.latitude, fraction: fraction),
                longitude: interpolateLongitude(left.longitude, right.longitude, fraction: fraction),
                elevationMeters: interpolate(left.elevationMeters, right.elevationMeters, fraction: fraction),
                speedKmh: interpolate(left.speedKmh, right.speedKmh, fraction: fraction),
                heartRateBpm: interpolate(left.heartRateBpm, right.heartRateBpm, fraction: fraction),
                cadenceRpm: interpolate(left.cadenceRpm, right.cadenceRpm, fraction: fraction),
                powerWatts: interpolate(left.powerWatts, right.powerWatts, fraction: fraction),
                temperatureCelsius: interpolate(left.temperatureCelsius, right.temperatureCelsius, fraction: fraction)
            ),
            gpsGapSeconds: nil
        )
    }

    private func position(
        videoPTSSeconds: Double,
        point: RideVideoTelemetryPoint
    ) -> RideVideoPlaybackPosition {
        RideVideoPlaybackPosition(
            videoPTSSeconds: videoPTSSeconds,
            rideElapsedSeconds: point.rideElapsedSeconds,
            availability: .available,
            sample: RideVideoTelemetrySample(
                rideElapsedSeconds: point.rideElapsedSeconds,
                latitude: point.latitude,
                longitude: point.longitude,
                elevationMeters: point.elevationMeters,
                speedKmh: point.speedKmh,
                heartRateBpm: point.heartRateBpm,
                cadenceRpm: point.cadenceRpm,
                powerWatts: point.powerWatts,
                temperatureCelsius: point.temperatureCelsius
            ),
            gpsGapSeconds: nil
        )
    }

    private func position(
        videoPTSSeconds: Double,
        rideElapsedSeconds: Double,
        availability: RideVideoPlaybackAvailability
    ) -> RideVideoPlaybackPosition {
        RideVideoPlaybackPosition(
            videoPTSSeconds: videoPTSSeconds,
            rideElapsedSeconds: rideElapsedSeconds,
            availability: availability,
            sample: nil,
            gpsGapSeconds: nil
        )
    }

    private static func validatedSpeed(
        point: GPXPoint,
        elapsedSeconds: Double,
        previousPoint: GPXPoint?,
        previousElapsedSeconds: Double?
    ) -> Double? {
        if let speed = bounded(point.extensions.speedMetersPerSecond, range: 0...35) {
            return speed * 3.6
        }
        guard let previousPoint, let previousElapsedSeconds else { return nil }
        let delta = elapsedSeconds - previousElapsedSeconds
        guard delta > 0, delta <= 300 else { return nil }
        let metersPerSecond = haversineMeters(previousPoint, point) / delta
        guard metersPerSecond.isFinite, (0...35).contains(metersPerSecond) else { return nil }
        return metersPerSecond * 3.6
    }

    private static func bounded(
        _ value: Double?,
        range: ClosedRange<Double>
    ) -> Double? {
        guard let value, value.isFinite, range.contains(value) else { return nil }
        return value
    }

    private static func haversineMeters(_ first: GPXPoint, _ second: GPXPoint) -> Double {
        let earthRadius = 6_371_000.0
        let latitude1 = first.latitude * .pi / 180
        let latitude2 = second.latitude * .pi / 180
        let latitudeDelta = (second.latitude - first.latitude) * .pi / 180
        let longitudeDelta = (second.longitude - first.longitude) * .pi / 180
        let a = sin(latitudeDelta / 2) * sin(latitudeDelta / 2)
            + cos(latitude1) * cos(latitude2)
            * sin(longitudeDelta / 2) * sin(longitudeDelta / 2)
        return earthRadius * 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }

    private func interpolate(_ first: Double, _ second: Double, fraction: Double) -> Double {
        first + (second - first) * fraction
    }

    private func interpolate(
        _ first: Double?,
        _ second: Double?,
        fraction: Double
    ) -> Double? {
        switch (first, second) {
        case let (first?, second?):
            return interpolate(first, second, fraction: fraction)
        case let (first?, nil):
            return fraction < 0.5 ? first : nil
        case let (nil, second?):
            return fraction >= 0.5 ? second : nil
        case (nil, nil):
            return nil
        }
    }

    private func interpolateLongitude(
        _ first: Double,
        _ second: Double,
        fraction: Double
    ) -> Double {
        var delta = second - first
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        let value = first + delta * fraction
        if value > 180 { return value - 360 }
        if value < -180 { return value + 360 }
        return value
    }
}
