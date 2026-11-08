import Foundation

struct RideDetailSample: Equatable, Identifiable {
    let id: Int
    let elapsedSeconds: Double
    let distanceMeters: Double
    let elevationMeters: Double?
    let speedKmh: Double?
    let heartRateBpm: Double?
    let cadenceRpm: Double?
    let powerWatts: Double?
}

struct RideDetailSeries: Equatable {
    let samples: [RideDetailSample]
    let totalDistanceMeters: Double
    let totalElapsedSeconds: Double

    var hasElevation: Bool { samples.contains { $0.elevationMeters != nil } }
    var hasSpeed: Bool { samples.contains { $0.speedKmh != nil } }
    var hasHeartRate: Bool { samples.contains { $0.heartRateBpm != nil } }
    var hasCadence: Bool { samples.contains { $0.cadenceRpm != nil } }
    var hasPower: Bool { samples.contains { $0.powerWatts != nil } }
}

enum RideDetailSeriesBuilder {
    static let defaultMaximumSamples = 1_800

    static func make(
        from document: GPXDocument,
        maximumSamples: Int = defaultMaximumSamples
    ) -> RideDetailSeries {
        let segments = sourceSegments(document)
        let originTimestamp = segments
            .lazy
            .flatMap { $0 }
            .compactMap(\.timestamp)
            .first
        var samples: [RideDetailSample] = []
        samples.reserveCapacity(min(document.primaryRoutePoints.count, maximumSamples * 2))
        var distanceMeters = 0.0
        var lastElapsedSeconds = 0.0
        var identifier = 0

        for segment in segments {
            var previousPoint: GPXPoint?
            for point in segment where validCoordinate(point) {
                let elapsedSeconds = elapsed(
                    timestamp: point.timestamp,
                    origin: originTimestamp,
                    previous: lastElapsedSeconds
                )
                if let previousPoint {
                    distanceMeters += haversineMeters(previousPoint, point)
                }
                let speedKmh = validatedSpeed(
                    point: point,
                    previousPoint: previousPoint,
                    elapsedSeconds: elapsedSeconds,
                    previousElapsedSeconds: lastElapsedSeconds
                )
                let values = point.extensions
                samples.append(RideDetailSample(
                    id: identifier,
                    elapsedSeconds: elapsedSeconds,
                    distanceMeters: distanceMeters,
                    elevationMeters: finite(point.elevationMeters),
                    speedKmh: speedKmh,
                    heartRateBpm: bounded(values.heartRateBpm, range: 20...250),
                    cadenceRpm: bounded(values.cadenceRpm, range: 0...300),
                    powerWatts: bounded(values.powerWatts, range: 0...5_000)
                ))
                identifier += 1
                lastElapsedSeconds = max(lastElapsedSeconds, elapsedSeconds)
                previousPoint = point
            }
        }

        let reduced = evenlyDownsample(samples, maximumCount: maximumSamples)
        return RideDetailSeries(
            samples: reduced,
            totalDistanceMeters: distanceMeters,
            totalElapsedSeconds: lastElapsedSeconds
        )
    }

    private static func sourceSegments(_ document: GPXDocument) -> [[GPXPoint]] {
        let trackSegments = document.tracks.flatMap { track in
            track.segments.map(\.points)
        }.filter { !$0.isEmpty }
        if !trackSegments.isEmpty { return trackSegments }
        return document.routes.map(\.points).filter { !$0.isEmpty }
    }

    private static func elapsed(
        timestamp: Date?,
        origin: Date?,
        previous: Double
    ) -> Double {
        guard let timestamp, let origin else { return previous }
        let candidate = timestamp.timeIntervalSince(origin)
        guard candidate.isFinite, candidate >= previous else { return previous }
        return candidate
    }

    private static func validatedSpeed(
        point: GPXPoint,
        previousPoint: GPXPoint?,
        elapsedSeconds: Double,
        previousElapsedSeconds: Double
    ) -> Double? {
        if let metersPerSecond = finite(point.extensions.speedMetersPerSecond),
           (0...35).contains(metersPerSecond) {
            return metersPerSecond * 3.6
        }
        guard let previousPoint,
              point.timestamp != nil,
              previousPoint.timestamp != nil else { return nil }
        let delta = elapsedSeconds - previousElapsedSeconds
        guard delta > 0, delta <= 300 else { return nil }
        let metersPerSecond = haversineMeters(previousPoint, point) / delta
        guard metersPerSecond.isFinite, (0...35).contains(metersPerSecond) else { return nil }
        return metersPerSecond * 3.6
    }

    private static func bounded(_ value: Int?, range: ClosedRange<Int>) -> Double? {
        guard let value, range.contains(value) else { return nil }
        return Double(value)
    }

    private static func finite(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }

    private static func validCoordinate(_ point: GPXPoint) -> Bool {
        point.latitude.isFinite && point.longitude.isFinite
            && (-90...90).contains(point.latitude)
            && (-180...180).contains(point.longitude)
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

    private static func evenlyDownsample(
        _ samples: [RideDetailSample],
        maximumCount: Int
    ) -> [RideDetailSample] {
        let limit = max(2, maximumCount)
        guard samples.count > limit else { return samples }
        let scale = Double(samples.count - 1) / Double(limit - 1)
        return (0..<limit).map { offset in
            samples[Int((Double(offset) * scale).rounded())]
        }
    }
}
