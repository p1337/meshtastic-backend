import Foundation

struct RoutePoint: Codable, Equatable, Sendable {
    let latitude: Double
    let longitude: Double
}

struct RouteManeuver: Codable, Equatable, Sendable {
    let instruction: String
    let distanceAlongRouteMeters: Double

    var kind: RouteManeuverKind {
        RouteManeuverClassifier.classify(instruction)
    }
}

enum RouteManeuverKind: String, Equatable, Sendable {
    case straight
    case slightLeft
    case left
    case sharpLeft
    case uTurnLeft
    case slightRight
    case right
    case sharpRight
    case uTurnRight
    case roundabout
    case merge
    case arrive
    case unknown

    var systemImageName: String {
        switch self {
        case .straight: "arrow.up"
        case .slightLeft: "arrow.up.left"
        case .left: "arrow.turn.up.left"
        case .sharpLeft: "arrow.turn.down.left"
        case .uTurnLeft: "arrow.uturn.left"
        case .slightRight: "arrow.up.right"
        case .right: "arrow.turn.up.right"
        case .sharpRight: "arrow.turn.down.right"
        case .uTurnRight: "arrow.uturn.right"
        case .roundabout: "arrow.clockwise.circle"
        case .merge: "arrow.merge"
        case .arrive: "flag.checkered"
        case .unknown: "location.north.fill"
        }
    }
}

/// Converts MapKit's localized instruction text into a conservative visual
/// direction. MapKit exposes no public maneuver enum, so unknown wording must
/// keep a neutral navigation arrow instead of guessing a turn.
enum RouteManeuverClassifier {
    static func classify(_ instruction: String) -> RouteManeuverKind {
        let normalized = instruction
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: Locale(identifier: "de_DE")
            )
            .lowercased()
            .replacingOccurrences(of: "-", with: " ")

        if containsAny(normalized, [
            "kreisverkehr", "verkehrskreisel", "roundabout", "traffic circle", "rotary"
        ]) {
            return .roundabout
        }
        if containsAny(normalized, [
            "am ziel", "das ziel", "ziel erreicht", "ankunft", "destination",
            "arrive", "arrival"
        ]) {
            return .arrive
        }

        let turnsLeft = containsAny(normalized, [" links", "links ", "left"])
        let turnsRight = containsAny(normalized, [" rechts", "rechts ", "right"])
        if containsAny(normalized, ["wenden", "kehrtwende", "umkehren", "u turn"]) {
            return turnsRight ? .uTurnRight : .uTurnLeft
        }
        if containsAny(normalized, ["scharf links", "sharp left", "hard left"]) {
            return .sharpLeft
        }
        if containsAny(normalized, ["scharf rechts", "sharp right", "hard right"]) {
            return .sharpRight
        }
        if containsAny(normalized, [
            "leicht links", "halb links", "links halten", "slight left", "bear left", "keep left"
        ]) {
            return .slightLeft
        }
        if containsAny(normalized, [
            "leicht rechts", "halb rechts", "rechts halten", "slight right", "bear right", "keep right"
        ]) {
            return .slightRight
        }
        if turnsLeft { return .left }
        if turnsRight { return .right }
        if containsAny(normalized, [
            "einfadeln", "einfaedeln", "auffadeln", "auffahren",
            "zusammenfuhr", "zusammenfuehr", "merge", "join"
        ]) {
            return .merge
        }
        if containsAny(normalized, [
            "geradeaus", "weiter", "folgen", "straight", "continue", "follow", "stay on"
        ]) {
            return .straight
        }
        return .unknown
    }

    private static func containsAny(_ value: String, _ needles: [String]) -> Bool {
        needles.contains { value.contains($0) }
    }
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
    let routingProviderID: String?
    let routingProfileID: String?

    init(
        destinationName: String,
        providerName: String,
        summary: String,
        distanceMeters: Double,
        expectedTravelTime: TimeInterval,
        points: [RoutePoint],
        maneuvers: [RouteManeuver],
        intermediatePoints: [RoutePoint] = [],
        routingProviderID: String? = nil,
        routingProfileID: String? = nil
    ) {
        self.destinationName = destinationName
        self.providerName = providerName
        self.summary = summary
        self.distanceMeters = distanceMeters
        self.expectedTravelTime = expectedTravelTime
        self.points = points
        self.maneuvers = maneuvers
        self.intermediatePoints = intermediatePoints
        self.routingProviderID = routingProviderID
        self.routingProfileID = routingProfileID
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
        case routingProviderID
        case routingProfileID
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
        routingProviderID = try container.decodeIfPresent(
            String.self,
            forKey: .routingProviderID
        )
        routingProfileID = try container.decodeIfPresent(
            String.self,
            forKey: .routingProfileID
        )
    }

    var supportsAutomaticRerouting: Bool {
        routingProviderID == "appleCycling"
            || routingProviderID == "osmValhalla"
            || providerName.hasPrefix("Apple Fahrrad")
            || providerName.hasPrefix("OSM Valhalla")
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

struct RouteProgressConfiguration: Equatable, Sendable {
    let backwardSearchMeters: Double
    let minimumForwardSearchMeters: Double
    let maximumForwardSpeedMetersPerSecond: Double
    let maximumSampleGapSeconds: TimeInterval

    static let rideDefault = RouteProgressConfiguration(
        backwardSearchMeters: 60,
        minimumForwardSearchMeters: 75,
        maximumForwardSpeedMetersPerSecond: 25,
        maximumSampleGapSeconds: 30
    )
}

/// Stateful route matching for a moving rider.
///
/// A globally nearest polyline segment is ambiguous where a route crosses or
/// doubles back. This tracker searches only a physically plausible corridor
/// around the previously accepted route distance. After a real GPS gap it
/// deliberately reacquires globally instead of keeping a stale position.
struct RouteProgressTracker: Equatable, Sendable {
    private struct PlanIdentity: Equatable, Sendable {
        let pointCount: Int
        let firstPoint: RoutePoint?
        let lastPoint: RoutePoint?
        let distanceMeters: Double
        let destinationName: String

        init(_ plan: RideRoutePlan) {
            pointCount = plan.points.count
            firstPoint = plan.points.first
            lastPoint = plan.points.last
            distanceMeters = plan.distanceMeters
            destinationName = plan.destinationName
        }
    }

    private let configuration: RouteProgressConfiguration
    private var trackedPlanIdentity: PlanIdentity?
    private var lastSampleAt: Date?
    private(set) var progress: NavigationProgress?

    init(configuration: RouteProgressConfiguration = .rideDefault) {
        precondition(configuration.backwardSearchMeters >= 0)
        precondition(configuration.minimumForwardSearchMeters > 0)
        precondition(configuration.maximumForwardSpeedMetersPerSecond > 0)
        precondition(configuration.maximumSampleGapSeconds > 0)
        self.configuration = configuration
    }

    mutating func observe(
        position: RoutePoint,
        plan: RideRoutePlan,
        at timestamp: Date
    ) -> NavigationProgress? {
        guard position.latitude.isFinite,
              position.longitude.isFinite,
              (-90...90).contains(position.latitude),
              (-180...180).contains(position.longitude) else {
            return progress
        }

        let planIdentity = PlanIdentity(plan)
        if trackedPlanIdentity != planIdentity {
            reset()
            trackedPlanIdentity = planIdentity
        }
        if let lastSampleAt, timestamp <= lastSampleAt {
            return progress
        }

        let elapsed = lastSampleAt.map { timestamp.timeIntervalSince($0) }
        let candidate: NavigationProgress?
        if let previous = progress,
           let elapsed,
           elapsed <= configuration.maximumSampleGapSeconds {
            let forwardSearch = max(
                configuration.minimumForwardSearchMeters,
                elapsed * configuration.maximumForwardSpeedMetersPerSecond
            )
            candidate = NavigationProgressEngine.progress(
                position: position,
                plan: plan,
                nearDistanceAlongRouteMeters: previous.distanceAlongRouteMeters,
                backwardSearchMeters: configuration.backwardSearchMeters,
                forwardSearchMeters: forwardSearch
            )
        } else {
            candidate = NavigationProgressEngine.progress(position: position, plan: plan)
        }

        lastSampleAt = timestamp
        guard var candidate else { return progress }
        if let previous = progress,
           elapsed.map({ $0 <= configuration.maximumSampleGapSeconds }) == true,
           candidate.distanceAlongRouteMeters < previous.distanceAlongRouteMeters {
            candidate = NavigationProgressEngine.progress(
                distanceAlongRouteMeters: previous.distanceAlongRouteMeters,
                distanceFromRouteMeters: candidate.distanceFromRouteMeters,
                plan: plan
            ) ?? candidate
        }
        progress = candidate
        return candidate
    }

    mutating func reset() {
        trackedPlanIdentity = nil
        lastSampleAt = nil
        progress = nil
    }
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

struct RouteRerouteConfiguration: Equatable, Sendable {
    let requestDelaySeconds: TimeInterval
    let retryCooldownSeconds: TimeInterval
    let maximumSampleGapSeconds: TimeInterval

    static let rideDefault = RouteRerouteConfiguration(
        requestDelaySeconds: 5,
        retryCooldownSeconds: 60,
        maximumSampleGapSeconds: 30
    )
}

/// Decides when a sustained route deviation may trigger a MapKit request.
///
/// The deviation monitor performs the first debounce. This second state
/// machine adds a deliberate delay, rejects stale/non-monotone samples and
/// throttles failed or repeated network requests. It has no MapKit dependency
/// so the safety behavior remains deterministically testable.
struct RouteReroutePolicy: Equatable, Sendable {
    private let configuration: RouteRerouteConfiguration
    private var pendingSince: Date?
    private var lastSampleAt: Date?
    private var lastRequestAt: Date?

    init(configuration: RouteRerouteConfiguration = .rideDefault) {
        precondition(configuration.requestDelaySeconds > 0)
        precondition(configuration.retryCooldownSeconds > 0)
        precondition(configuration.maximumSampleGapSeconds >= configuration.requestDelaySeconds)
        self.configuration = configuration
    }

    mutating func observe(
        warningActive: Bool,
        supportsRerouting: Bool,
        requestInFlight: Bool,
        at timestamp: Date
    ) -> Bool {
        if let lastSampleAt, timestamp <= lastSampleAt {
            return false
        }
        let sampleGap = lastSampleAt.map { timestamp.timeIntervalSince($0) }
        lastSampleAt = timestamp

        guard warningActive, supportsRerouting else {
            pendingSince = nil
            return false
        }
        guard !requestInFlight else {
            pendingSince = nil
            return false
        }
        if let lastRequestAt,
           timestamp.timeIntervalSince(lastRequestAt) < configuration.retryCooldownSeconds {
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
        guard timestamp.timeIntervalSince(pendingSince) >= configuration.requestDelaySeconds else {
            return false
        }
        lastRequestAt = timestamp
        self.pendingSince = nil
        return true
    }

    mutating func reset() {
        pendingSince = nil
        lastSampleAt = nil
        lastRequestAt = nil
    }
}

struct RouteWarningHapticConfiguration: Equatable, Sendable {
    let reminderIntervalSeconds: TimeInterval

    static let rideDefault = RouteWarningHapticConfiguration(
        reminderIntervalSeconds: 30
    )
}

/// Emits a bounded haptic cue for a visible route-deviation warning.
///
/// The UI owns the actual sensory feedback. Keeping the cadence here prevents
/// every GPS update from vibrating and makes reminders deterministic despite
/// delayed or non-monotone location samples.
struct RouteWarningHapticPolicy: Equatable, Sendable {
    private let configuration: RouteWarningHapticConfiguration
    private var lastSampleAt: Date?
    private var lastCueAt: Date?

    init(configuration: RouteWarningHapticConfiguration = .rideDefault) {
        precondition(configuration.reminderIntervalSeconds > 0)
        self.configuration = configuration
    }

    mutating func observe(
        warningActive: Bool,
        enabled: Bool,
        at timestamp: Date
    ) -> Bool {
        if let lastSampleAt, timestamp <= lastSampleAt {
            return false
        }
        lastSampleAt = timestamp

        guard enabled, warningActive else {
            lastCueAt = nil
            return false
        }
        guard let lastCueAt else {
            self.lastCueAt = timestamp
            return true
        }
        guard timestamp.timeIntervalSince(lastCueAt)
                >= configuration.reminderIntervalSeconds else {
            return false
        }
        self.lastCueAt = timestamp
        return true
    }

    mutating func reset() {
        lastSampleAt = nil
        lastCueAt = nil
    }
}

enum NavigationSpeechPhase: Equatable, Sendable {
    case approach
    case now
}

enum NavigationSpeechCue: Equatable, Sendable {
    case maneuver(instruction: String, distanceMeters: Int, phase: NavigationSpeechPhase)
    case routeDeviation

    var spokenText: String {
        switch self {
        case let .maneuver(instruction, distanceMeters, .approach):
            return "In \(distanceMeters) Metern. \(instruction)"
        case let .maneuver(instruction, _, .now):
            return "Jetzt. \(instruction)"
        case .routeDeviation:
            return "Route verlassen."
        }
    }
}

struct NavigationSpeechConfiguration: Equatable, Sendable {
    let approachDistanceMeters: Double
    let nowDistanceMeters: Double

    static let rideDefault = NavigationSpeechConfiguration(
        approachDistanceMeters: 250,
        nowDistanceMeters: 60
    )
}

/// Emits short, bounded spoken-navigation cues without an audio dependency.
///
/// MapKit remains the source of localized maneuver text. The policy announces
/// each maneuver at most once on approach and once immediately before it. A
/// confirmed route deviation preempts maneuver speech and is announced once
/// until the rider returns to the route. The UI owns speech synthesis and
/// temporary audio-session behavior.
struct NavigationSpeechPolicy: Equatable, Sendable {
    private struct ManeuverIdentity: Equatable, Sendable {
        let instruction: String
        let distanceAlongRouteMeters: Double

        init(_ maneuver: RouteManeuver) {
            instruction = maneuver.instruction
            distanceAlongRouteMeters = maneuver.distanceAlongRouteMeters
        }
    }

    private let configuration: NavigationSpeechConfiguration
    private var lastSampleAt: Date?
    private var maneuverIdentity: ManeuverIdentity?
    private var announcedApproach = false
    private var announcedNow = false
    private var announcedDeviation = false

    init(configuration: NavigationSpeechConfiguration = .rideDefault) {
        precondition(configuration.approachDistanceMeters > 0)
        precondition(configuration.nowDistanceMeters > 0)
        precondition(configuration.nowDistanceMeters < configuration.approachDistanceMeters)
        self.configuration = configuration
    }

    mutating func observe(
        progress: NavigationProgress,
        warningActive: Bool,
        enabled: Bool,
        at timestamp: Date
    ) -> NavigationSpeechCue? {
        if let lastSampleAt, timestamp <= lastSampleAt {
            return nil
        }
        lastSampleAt = timestamp

        guard enabled else {
            clearAnnouncementState()
            return nil
        }
        if warningActive {
            guard !announcedDeviation else { return nil }
            announcedDeviation = true
            return .routeDeviation
        }
        announcedDeviation = false

        guard let maneuver = progress.nextManeuver,
              let distance = progress.distanceToNextManeuverMeters,
              distance.isFinite,
              distance >= 0 else {
            maneuverIdentity = nil
            announcedApproach = false
            announcedNow = false
            return nil
        }

        let nextIdentity = ManeuverIdentity(maneuver)
        if maneuverIdentity != nextIdentity {
            maneuverIdentity = nextIdentity
            announcedApproach = false
            announcedNow = false
        }

        let instruction = maneuver.instruction
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !instruction.isEmpty else { return nil }

        if distance <= configuration.nowDistanceMeters, !announcedNow {
            announcedNow = true
            announcedApproach = true
            return .maneuver(
                instruction: instruction,
                distanceMeters: roundedDistanceMeters(distance),
                phase: .now
            )
        }
        if distance <= configuration.approachDistanceMeters, !announcedApproach {
            announcedApproach = true
            return .maneuver(
                instruction: instruction,
                distanceMeters: roundedDistanceMeters(distance),
                phase: .approach
            )
        }
        return nil
    }

    mutating func reset() {
        lastSampleAt = nil
        clearAnnouncementState()
    }

    private mutating func clearAnnouncementState() {
        maneuverIdentity = nil
        announcedApproach = false
        announcedNow = false
        announcedDeviation = false
    }

    private func roundedDistanceMeters(_ value: Double) -> Int {
        let step = value < 100 ? 10.0 : 50.0
        return max(Int(configuration.nowDistanceMeters), Int((value / step).rounded() * step))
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

    static func inserting(
        _ intermediate: RoutePoint,
        at insertionIndex: Int,
        in intermediates: [RoutePoint]
    ) -> [RoutePoint]? {
        guard intermediates.count < RideRoutePlan.maximumIntermediatePoints,
              (0...intermediates.count).contains(insertionIndex) else {
            return nil
        }
        var updated = intermediates
        updated.insert(intermediate, at: insertionIndex)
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

    static func remainingIntermediates(
        in plan: RideRoutePlan,
        afterDistanceAlongRouteMeters distance: Double,
        toleranceMeters: Double = 50
    ) -> [RoutePoint] {
        guard distance.isFinite, toleranceMeters.isFinite, toleranceMeters >= 0 else {
            return plan.intermediatePoints
        }
        return plan.intermediatePoints.filter { point in
            guard let pointDistance = NavigationProgressEngine.distanceAlongRoute(
                to: point,
                route: plan.points
            ) else {
                // A stored mandatory stop must never disappear merely because
                // it cannot be projected onto a malformed legacy polyline.
                return true
            }
            return pointDistance + toleranceMeters >= distance
        }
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
        return progress(
            distanceAlongRouteMeters: match.alongMeters,
            distanceFromRouteMeters: match.crossTrackMeters,
            plan: plan
        )
    }

    static func progress(
        position: RoutePoint,
        plan: RideRoutePlan,
        nearDistanceAlongRouteMeters previousDistance: Double,
        backwardSearchMeters: Double,
        forwardSearchMeters: Double
    ) -> NavigationProgress? {
        guard previousDistance.isFinite,
              backwardSearchMeters.isFinite,
              forwardSearchMeters.isFinite,
              backwardSearchMeters >= 0,
              forwardSearchMeters > 0 else {
            return nil
        }
        let lowerBound = max(0, previousDistance - backwardSearchMeters)
        let upperBound = max(0, previousDistance + forwardSearchMeters)
        let range = lowerBound...upperBound
        guard let match = closestMatch(
            to: position,
            route: plan.points,
            allowedDistanceRange: range
        ) else {
            return nil
        }
        return progress(
            distanceAlongRouteMeters: match.alongMeters,
            distanceFromRouteMeters: match.crossTrackMeters,
            plan: plan
        )
    }

    static func progress(
        distanceAlongRouteMeters: Double,
        distanceFromRouteMeters: Double,
        plan: RideRoutePlan
    ) -> NavigationProgress? {
        guard distanceAlongRouteMeters.isFinite,
              distanceFromRouteMeters.isFinite,
              distanceFromRouteMeters >= 0 else {
            return nil
        }
        let geometryLength = routeLengthMeters(plan.points)
        guard geometryLength > 0 else { return nil }
        let along = min(geometryLength, max(0, distanceAlongRouteMeters))
        let reportedLength = plan.distanceMeters > 0 ? plan.distanceMeters : geometryLength
        let completedFraction = min(1, max(0, along / geometryLength))
        let remaining = reportedLength * (1 - completedFraction)
        let next = plan.maneuvers
            .sorted { $0.distanceAlongRouteMeters < $1.distanceAlongRouteMeters }
            .first { $0.distanceAlongRouteMeters >= along - 10 }
        let nextDistance = next.map {
            max(0, $0.distanceAlongRouteMeters - along)
        }
        let remainingTime: TimeInterval?
        if plan.expectedTravelTime > 0 {
            remainingTime = plan.expectedTravelTime * (1 - completedFraction)
        } else {
            remainingTime = nil
        }
        return NavigationProgress(
            distanceAlongRouteMeters: along,
            remainingDistanceMeters: remaining,
            remainingTravelTime: remainingTime,
            distanceFromRouteMeters: distanceFromRouteMeters,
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
        route: [RoutePoint],
        allowedDistanceRange: ClosedRange<Double>? = nil
    ) -> (alongMeters: Double, crossTrackMeters: Double)? {
        guard route.count >= 2 else { return nil }
        var cumulative = 0.0
        var best: (alongMeters: Double, crossTrackMeters: Double)?
        for index in 0..<(route.count - 1) {
            let start = route[index]
            let end = route[index + 1]
            let segmentLength = distanceMeters(from: start, to: end)
            guard segmentLength > 0 else { continue }
            let segmentEnd = cumulative + segmentLength
            if let allowedDistanceRange,
               segmentEnd < allowedDistanceRange.lowerBound
                || cumulative > allowedDistanceRange.upperBound {
                cumulative = segmentEnd
                continue
            }
            let startVector = localVector(from: position, to: start)
            let endVector = localVector(from: position, to: end)
            let dx = endVector.x - startVector.x
            let dy = endVector.y - startVector.y
            let squaredLength = dx * dx + dy * dy
            guard squaredLength > 0 else { continue }
            let unconstrainedProjection = min(1, max(0,
                -(startVector.x * dx + startVector.y * dy) / squaredLength
            ))
            let minimumProjection = allowedDistanceRange.map {
                min(1, max(0, ($0.lowerBound - cumulative) / segmentLength))
            } ?? 0
            let maximumProjection = allowedDistanceRange.map {
                min(1, max(0, ($0.upperBound - cumulative) / segmentLength))
            } ?? 1
            let projection = min(
                maximumProjection,
                max(minimumProjection, unconstrainedProjection)
            )
            let closestX = startVector.x + projection * dx
            let closestY = startVector.y + projection * dy
            let crossTrack = hypot(closestX, closestY)
            let along = cumulative + projection * segmentLength
            if best == nil || crossTrack < best!.crossTrackMeters {
                best = (along, crossTrack)
            }
            cumulative = segmentEnd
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
