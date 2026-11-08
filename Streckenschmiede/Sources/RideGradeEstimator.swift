import Foundation

/// Derives a stable live road grade from recent, accepted GPS samples.
///
/// A single altitude jump must never be presented as a climb. The estimator
/// therefore waits for a useful horizontal baseline, fits altitude over the
/// travelled path and rejects stale, inaccurate or implausible measurements.
struct RideGradeEstimator {
    private static let maximumGapSeconds: TimeInterval = 20
    private static let maximumWindowSeconds: TimeInterval = 45
    private static let maximumWindowDistanceMeters = 120.0
    private static let minimumBaselineMeters = 30.0
    private static let maximumVerticalAccuracyMeters = 15.0
    private static let maximumHorizontalAccuracyMeters = 30.0
    private static let maximumPlausibleGradePercent = 35.0
    private static let maximumSamples = 32
    private static let smoothingFactor = 0.35

    private var samples: [RideSample] = []
    private(set) var gradePercent: Double?

    mutating func reset() {
        samples.removeAll(keepingCapacity: true)
        gradePercent = nil
    }

    @discardableResult
    mutating func append(_ sample: RideSample) -> Double? {
        guard Self.isUsable(sample) else {
            gradePercent = nil
            if let last = samples.last,
               sample.timestamp.timeIntervalSince(last.timestamp)
                    > Self.maximumGapSeconds {
                reset()
            }
            return gradePercent
        }

        if let last = samples.last {
            let gap = sample.timestamp.timeIntervalSince(last.timestamp)
            guard gap > 0 else { return gradePercent }
            if gap > Self.maximumGapSeconds {
                reset()
            }
        }

        samples.append(sample)
        trimWindow()

        guard let rawGrade = fittedGradePercent() else {
            gradePercent = nil
            return nil
        }
        guard abs(rawGrade) <= Self.maximumPlausibleGradePercent else {
            reset()
            return nil
        }

        if let previous = gradePercent {
            gradePercent = previous * (1 - Self.smoothingFactor)
                + rawGrade * Self.smoothingFactor
        } else {
            gradePercent = rawGrade
        }
        return gradePercent
    }

    private mutating func trimWindow() {
        while samples.count > 1 {
            let elapsed = samples.last!.timestamp.timeIntervalSince(
                samples.first!.timestamp
            )
            let distance = Self.pathDistance(samples)
            if samples.count <= Self.maximumSamples,
               elapsed <= Self.maximumWindowSeconds,
               distance <= Self.maximumWindowDistanceMeters {
                break
            }
            samples.removeFirst()
        }
    }

    private func fittedGradePercent() -> Double? {
        guard samples.count >= 4 else { return nil }

        var distances = [Double](repeating: 0, count: samples.count)
        for index in 1..<samples.count {
            distances[index] = distances[index - 1]
                + Self.distanceMeters(from: samples[index - 1], to: samples[index])
        }
        guard let baseline = distances.last,
              baseline >= Self.minimumBaselineMeters else {
            return nil
        }

        let meanDistance = distances.reduce(0, +) / Double(distances.count)
        let meanAltitude = samples.map(\.altitude).reduce(0, +)
            / Double(samples.count)
        var covariance = 0.0
        var distanceVariance = 0.0
        for index in samples.indices {
            let centeredDistance = distances[index] - meanDistance
            covariance += centeredDistance * (samples[index].altitude - meanAltitude)
            distanceVariance += centeredDistance * centeredDistance
        }
        guard distanceVariance > 0 else { return nil }
        return covariance / distanceVariance * 100
    }

    private static func isUsable(_ sample: RideSample) -> Bool {
        sample.latitude.isFinite
            && sample.longitude.isFinite
            && sample.altitude.isFinite
            && (-90...90).contains(sample.latitude)
            && (-180...180).contains(sample.longitude)
            && sample.horizontalAccuracy >= 0
            && sample.horizontalAccuracy <= maximumHorizontalAccuracyMeters
            && sample.verticalAccuracy >= 0
            && sample.verticalAccuracy <= maximumVerticalAccuracyMeters
    }

    private static func pathDistance(_ samples: [RideSample]) -> Double {
        guard samples.count > 1 else { return 0 }
        return (1..<samples.count).reduce(0) { distance, index in
            distance + distanceMeters(from: samples[index - 1], to: samples[index])
        }
    }

    private static func distanceMeters(from start: RideSample, to end: RideSample) -> Double {
        let radius = 6_371_000.0
        let latitude1 = start.latitude * .pi / 180
        let latitude2 = end.latitude * .pi / 180
        let latitudeDelta = (end.latitude - start.latitude) * .pi / 180
        let longitudeDelta = (end.longitude - start.longitude) * .pi / 180
        let a = sin(latitudeDelta / 2) * sin(latitudeDelta / 2)
            + cos(latitude1) * cos(latitude2)
            * sin(longitudeDelta / 2) * sin(longitudeDelta / 2)
        return radius * 2 * atan2(sqrt(a), sqrt(1 - a))
    }
}
