import Foundation

struct RoutePoint: Codable, Equatable, Sendable {
    let latitude: Double
    let longitude: Double
}

struct RouteManeuver: Codable, Equatable, Sendable {
    let instruction: String
    let distanceAlongRouteMeters: Double
}

struct RideRoutePlan: Codable, Equatable, Sendable {
    static let maximumIntermediatePoints = 12

    let destinationName: String
    let providerName: String
    let summary: String
    let distanceMeters: Double
    let expectedTravelTime: TimeInterval
    let points: [RoutePoint]
    let maneuvers: [RouteManeuver]
    let intermediatePoints: [RoutePoint]

    init(
        destinationName: String,
        providerName: String,
        summary: String,
        distanceMeters: Double,
        expectedTravelTime: TimeInterval,
        points: [RoutePoint],
        maneuvers: [RouteManeuver],
        intermediatePoints: [RoutePoint] = []
    ) {
        self.destinationName = destinationName
        self.providerName = providerName
        self.summary = summary
        self.distanceMeters = distanceMeters
        self.expectedTravelTime = expectedTravelTime
        self.points = points
        self.maneuvers = maneuvers
        self.intermediatePoints = intermediatePoints
    }

    private enum CodingKeys: String, CodingKey {
        case destinationName
        case providerName
        case summary
        case distanceMeters
        case expectedTravelTime
        case points
        case maneuvers
        case intermediatePoints
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        destinationName = try container.decode(String.self, forKey: .destinationName)
        providerName = try container.decode(String.self, forKey: .providerName)
        summary = try container.decode(String.self, forKey: .summary)
        distanceMeters = try container.decode(Double.self, forKey: .distanceMeters)
        expectedTravelTime = try container.decode(
            TimeInterval.self,
            forKey: .expectedTravelTime
        )
        points = try container.decode([RoutePoint].self, forKey: .points)
        maneuvers = try container.decode([RouteManeuver].self, forKey: .maneuvers)
        intermediatePoints = try container.decodeIfPresent(
            [RoutePoint].self,
            forKey: .intermediatePoints
        ) ?? []
    }
}

struct NavigationProgress: Equatable, Sendable {
    let distanceAlongRouteMeters: Double
    let remainingDistanceMeters: Double
    let remainingTravelTime: TimeInterval?
    let distanceFromRouteMeters: Double
    let nextManeuver: RouteManeuver?
    let distanceToNextManeuverMeters: Double?
}

struct RouteDeviationConfiguration: Equatable, Sendable {
    let warningDistanceMeters: Double
    let clearDistanceMeters: Double
    let warningDelaySeconds: TimeInterval
    let maximumSampleGapSeconds: TimeInterval

    static let rideDefault = RouteDeviationConfiguration(
        warningDistanceMeters: 60,
        clearDistanceMeters: 40,
        warningDelaySeconds: 10,
        maximumSampleGapSeconds: 30
    )
}

struct RouteDeviationMonitor: Equatable, Sendable {
    private let configuration: RouteDeviationConfiguration
    private var pendingSince: Date?
    private var lastSampleAt: Date?
    private(set) var isWarningActive = false

    init(configuration: RouteDeviationConfiguration = .rideDefault) {
        precondition(configuration.warningDistanceMeters > 0)
        precondition(configuration.clearDistanceMeters >= 0)
        precondition(configuration.clearDistanceMeters < configuration.warningDistanceMeters)
        precondition(configuration.warningDelaySeconds > 0)
        precondition(configuration.maximumSampleGapSeconds >= configuration.warningDelaySeconds)
        self.configuration = configuration
    }

    mutating func observe(distanceFromRouteMeters: Double, at timestamp: Date) -> Bool {
        guard distanceFromRouteMeters.isFinite, distanceFromRouteMeters >= 0 else {
            return isWarningActive
        }
        if let lastSampleAt, timestamp <= lastSampleAt {
            return isWarningActive
        }

        let sampleGap = lastSampleAt.map { timestamp.timeIntervalSince($0) }
        lastSampleAt = timestamp

        if isWarningActive {
            if distanceFromRouteMeters <= configuration.clearDistanceMeters {
                isWarningActive = false
                pendingSince = nil
            }
            return isWarningActive
        }

        guard distanceFromRouteMeters >= configuration.warningDistanceMeters else {
            pendingSince = nil
            return false
        }

        if sampleGap.map({ $0 > configuration.maximumSampleGapSeconds }) == true {
            pendingSince = timestamp
            return false
        }
        guard let pendingSince else {
            self.pendingSince = timestamp
            return false
        }
        if timestamp.timeIntervalSince(pendingSince) >= configuration.warningDelaySeconds {
            isWarningActive = true
        }
        return isWarningActive
    }

    mutating func reset() {
        pendingSince = nil
        lastSampleAt = nil
        isWarningActive = false
    }
}

enum RouteIntermediatePlanner {
    static func orderedStops(
        origin: RoutePoint,
        intermediates: [RoutePoint],
        destination: RoutePoint
    ) -> [RoutePoint]? {
        guard intermediates.count <= RideRoutePlan.maximumIntermediatePoints else {
            return nil
        }
        return [origin] + intermediates + [destination]
    }

    static func orderedStops(
        origin: RoutePoint,
        existingIntermediates: [RoutePoint],
        appending newIntermediate: RoutePoint,
        destination: RoutePoint
    ) -> [RoutePoint]? {
        orderedStops(
            origin: origin,
            intermediates: existingIntermediates + [newIntermediate],
            destination: destination
        )
    }

    static func moving(
        _ intermediates: [RoutePoint],
        from sourceIndex: Int,
        to destinationIndex: Int
    ) -> [RoutePoint]? {
        guard intermediates.indices.contains(sourceIndex),
              intermediates.indices.contains(destinationIndex) else {
            return nil
        }
        guard sourceIndex != destinationIndex else { return intermediates }
        var updated = intermediates
        let point = updated.remove(at: sourceIndex)
        updated.insert(point, at: destinationIndex)
        return updated
    }

    static func removing(
        _ intermediates: [RoutePoint],
        at index: Int
    ) -> [RoutePoint]? {
        guard intermediates.indices.contains(index) else { return nil }
        var updated = intermediates
        updated.remove(at: index)
        return updated
    }
}

enum NavigationProgressEngine {
    private static let earthRadiusMeters = 6_371_000.0

    static func progress(
        position: RoutePoint,
        plan: RideRoutePlan
    ) -> NavigationProgress? {
        guard plan.points.count >= 2,
              let match = closestMatch(to: position, route: plan.points) else {
            return nil
        }
        let geometryLength = routeLengthMeters(plan.points)
        guard geometryLength > 0 else { return nil }
        let reportedLength = plan.distanceMeters > 0 ? plan.distanceMeters : geometryLength
        let completedFraction = min(1, max(0, match.alongMeters / geometryLength))
        let remaining = reportedLength * (1 - completedFraction)
        let next = plan.maneuvers
            .sorted { $0.distanceAlongRouteMeters < $1.distanceAlongRouteMeters }
            .first { $0.distanceAlongRouteMeters >= match.alongMeters - 10 }
        let nextDistance = next.map {
            max(0, $0.distanceAlongRouteMeters - match.alongMeters)
        }
        let remainingTime: TimeInterval?
        if plan.expectedTravelTime > 0 {
            remainingTime = plan.expectedTravelTime * (1 - completedFraction)
        } else {
            remainingTime = nil
        }
        return NavigationProgress(
            distanceAlongRouteMeters: match.alongMeters,
            remainingDistanceMeters: remaining,
            remainingTravelTime: remainingTime,
            distanceFromRouteMeters: match.crossTrackMeters,
            nextManeuver: next,
            distanceToNextManeuverMeters: nextDistance
        )
    }

    static func distanceAlongRoute(
        to position: RoutePoint,
        route: [RoutePoint]
    ) -> Double? {
        closestMatch(to: position, route: route)?.alongMeters
    }

    static func routeLengthMeters(_ route: [RoutePoint]) -> Double {
        guard route.count >= 2 else { return 0 }
        return zip(route, route.dropFirst()).reduce(0) {
            $0 + distanceMeters(from: $1.0, to: $1.1)
        }
    }

    private static func closestMatch(
        to position: RoutePoint,
        route: [RoutePoint]
    ) -> (alongMeters: Double, crossTrackMeters: Double)? {
        guard route.count >= 2 else { return nil }
        var cumulative = 0.0
        var best: (alongMeters: Double, crossTrackMeters: Double)?
        for index in 0..<(route.count - 1) {
            let start = route[index]
            let end = route[index + 1]
            let segmentLength = distanceMeters(from: start, to: end)
            guard segmentLength > 0 else { continue }
            let startVector = localVector(from: position, to: start)
            let endVector = localVector(from: position, to: end)
            let dx = endVector.x - startVector.x
            let dy = endVector.y - startVector.y
            let squaredLength = dx * dx + dy * dy
            guard squaredLength > 0 else { continue }
            let projection = min(1, max(0,
                -(startVector.x * dx + startVector.y * dy) / squaredLength
            ))
            let closestX = startVector.x + projection * dx
            let closestY = startVector.y + projection * dy
            let crossTrack = hypot(closestX, closestY)
            let along = cumulative + projection * segmentLength
            if best == nil || crossTrack < best!.crossTrackMeters {
                best = (along, crossTrack)
            }
            cumulative += segmentLength
        }
        return best
    }

    private static func localVector(
        from origin: RoutePoint,
        to point: RoutePoint
    ) -> (x: Double, y: Double) {
        let originLatitude = origin.latitude * .pi / 180
        let pointLatitude = point.latitude * .pi / 180
        let deltaLatitude = pointLatitude - originLatitude
        let deltaLongitude = (point.longitude - origin.longitude) * .pi / 180
        let meanLatitude = (originLatitude + pointLatitude) / 2
        return (
            deltaLongitude * cos(meanLatitude) * earthRadiusMeters,
            deltaLatitude * earthRadiusMeters
        )
    }

    private static func distanceMeters(from start: RoutePoint, to end: RoutePoint) -> Double {
        let latitude1 = start.latitude * .pi / 180
        let latitude2 = end.latitude * .pi / 180
        let latitudeDelta = (end.latitude - start.latitude) * .pi / 180
        let longitudeDelta = (end.longitude - start.longitude) * .pi / 180
        let a = sin(latitudeDelta / 2) * sin(latitudeDelta / 2)
            + cos(latitude1) * cos(latitude2)
            * sin(longitudeDelta / 2) * sin(longitudeDelta / 2)
        return earthRadiusMeters * 2 * atan2(sqrt(a), sqrt(1 - a))
    }
}
