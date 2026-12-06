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


/// A distance-driven indoor course for the part of a ride actually covered by
/// a saved video. Alignment is rideSeconds = videoSeconds * scale + offset.
/// Missing footage is never fabricated. Long GPS sampling gaps are marked
/// explicitly as approximate rather than implying frame-accurate telemetry.
struct RealVideoDistanceCourse {
    struct Knot: Equatable {
        let latitude: Double
        let longitude: Double
        let videoSeconds: Double
        let meters: Double
    }
    struct Position {
        let index: Int
        let fraction: Double
        let videoSeconds: Double
        let referenceMetersPerSecond: Double
    }
    let knots: [Knot]
    let hasGPSGaps: Bool
    var distanceMeters: Double { knots.last?.meters ?? 0 }
    var startVideoSeconds: Double { knots.first?.videoSeconds ?? 0 }
    var endVideoSeconds: Double { knots.last?.videoSeconds ?? 0 }

    init(timeline: RideVideoPlaybackTimeline, scale: Double, offset: Double, duration: Double) throws {
        guard scale.isFinite, scale > 0, offset.isFinite, duration.isFinite, duration > 0,
              let first = timeline.points.first, let last = timeline.points.last else {
            throw RideVideoPlaybackTimelineError.invalidAlignment
        }
        let start = max(first.rideElapsedSeconds, offset)
        let end = min(last.rideElapsedSeconds, offset + scale * duration)
        guard start.isFinite, end.isFinite, end > start else {
            throw RideVideoPlaybackTimelineError.insufficientTimedPoints
        }
        var source: [(latitude: Double, longitude: Double, time: Double)] = []
        func addBoundary(_ time: Double) {
            let videoTime = min(duration, max(0, (time-offset)/scale))
            if let position = try? timeline.position(videoPTSSeconds: videoTime, scale: scale, offsetSeconds: offset),
               let sample = position.sample {
                source.append((sample.latitude, sample.longitude, time))
            }
        }
        // Only interpolate boundaries when the existing GPS timeline permits
        // it. Otherwise start/end at the next actual recorded GPS point.
        addBoundary(start)
        for point in timeline.points where point.rideElapsedSeconds >= start && point.rideElapsedSeconds <= end {
            if let previous = source.last, point.rideElapsedSeconds <= previous.time + 0.000001 { continue }
            source.append((point.latitude, point.longitude, point.rideElapsedSeconds))
        }
        if let previous = source.last, end > previous.time + 0.000001 { addBoundary(end) }
        guard source.count >= 2 else { throw RideVideoPlaybackTimelineError.insufficientTimedPoints }
        var built: [Knot] = []
        var distance = 0.0
        var gaps = false
        for i in source.indices {
            let p = source[i]
            if i > 0 {
                let previous = source[i-1]
                let segment = Self.distance(lat1: previous.latitude, lon1: previous.longitude,
                                            lat2: p.latitude, lon2: p.longitude)
                // Suppress sub-meter stationary noise; duplicate distances
                // let the video clock skip standing time during a workout.
                if segment >= 0.5 { distance += segment }
                if p.time - previous.time > timeline.maximumInterpolationGapSeconds && segment > 5 {
                    gaps = true
                }
            }
            built.append(Knot(latitude: p.latitude, longitude: p.longitude,
                              videoSeconds: min(duration, max(0, (p.time-offset)/scale)), meters: distance))
        }
        guard distance >= 1, built.count >= 2 else {
            throw RideVideoPlaybackTimelineError.insufficientTimedPoints
        }
        knots = built
        hasGPSGaps = gaps
    }

    /// Find a local reference velocity in meters per original-video second.
    /// Equal-distance pause knots are skipped; faster pedaling advances the
    /// same recorded road further, not an unrelated fixed 20 km/h clock.
    func position(atMeters requested: Double) -> Position {
        let meters = requested.isFinite ? min(distanceMeters, max(0, requested)) : 0
        var lo = 0, hi = knots.count
        while lo < hi {
            let mid = lo + (hi-lo)/2
            if knots[mid].meters <= meters { lo = mid + 1 } else { hi = mid }
        }
        guard lo < knots.count else {
            let last = knots.count-1
            return Position(index: last, fraction: 0, videoSeconds: endVideoSeconds, referenceMetersPerSecond: 0)
        }
        let left = max(0, lo-1)
        let a = knots[left], b = knots[lo]
        let span = b.meters-a.meters
        let fraction = span > 0 ? min(1, max(0, (meters-a.meters)/span)) : 0
        let seconds = b.videoSeconds-a.videoSeconds
        return Position(index: left, fraction: fraction,
                        videoSeconds: a.videoSeconds + seconds*fraction,
                        referenceMetersPerSecond: seconds > 0 ? span/seconds : 0)
    }

    static func playbackRate(trainerMetersPerSecond: Double, referenceMetersPerSecond: Double) -> Double {
        guard trainerMetersPerSecond.isFinite, trainerMetersPerSecond > 0,
              referenceMetersPerSecond.isFinite, referenceMetersPerSecond > 0 else { return 0 }
        return min(4, max(0.05, trainerMetersPerSecond/referenceMetersPerSecond))
    }

    private static func distance(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let rad = Double.pi/180
        let dlat = (lat2-lat1)*rad, dlon = (lon2-lon1)*rad
        let a = sin(dlat/2)*sin(dlat/2) + cos(lat1*rad)*cos(lat2*rad)*sin(dlon/2)*sin(dlon/2)
        return 6_371_000*2*asin(sqrt(min(1,max(0,a))))
    }
}
