import Foundation

enum RoutingProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case appleCycling
    case osmValhalla

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleCycling: "Apple Fahrrad"
        case .osmValhalla: "OSM · Valhalla"
        }
    }

    var systemImage: String {
        switch self {
        case .appleCycling: "apple.logo"
        case .osmValhalla: "bicycle"
        }
    }
}

enum BicycleRoutingProfile: String, Codable, CaseIterable, Identifiable, Sendable {
    case preferCycleways
    case balanced
    case fastRoad

    var id: String { rawValue }

    var title: String {
        switch self {
        case .preferCycleways: "Radwege bevorzugt"
        case .balanced: "Ausgewogen"
        case .fastRoad: "Straße / schnell"
        }
    }

    var detail: String {
        switch self {
        case .preferCycleways:
            "Meidet Hauptstraßen stark und bevorzugt Radwege sowie ruhige Wege."
        case .balanced:
            "Verbindet Radwege mit vernünftigen Straßenabschnitten."
        case .fastRoad:
            "Akzeptiert Hauptstraßen eher, wenn die Route dadurch schneller wird."
        }
    }

    var useRoads: Double {
        switch self {
        case .preferCycleways: 0.05
        case .balanced: 0.30
        case .fastRoad: 0.80
        }
    }

    var useHills: Double {
        switch self {
        case .preferCycleways: 0.35
        case .balanced: 0.50
        case .fastRoad: 0.70
        }
    }

    var avoidBadSurfaces: Double {
        switch self {
        case .preferCycleways: 0.45
        case .balanced: 0.60
        case .fastRoad: 0.85
        }
    }
}

enum ValhallaBicycleType: String, Codable, Sendable {
    case road
    case hybrid
    case cross
    case mountain

    static func from(_ kind: BikeKind?) -> Self {
        switch kind {
        case .road, .triathlon, .trackFixed, .electricRoad:
            .road
        case .gravel, .cyclocross, .electricGravel:
            .cross
        case .mountainHardtail, .mountainFullSuspension, .enduroDownhill,
             .dirtJump, .fatBike, .bmx, .electricMountain:
            .mountain
        default:
            .hybrid
        }
    }
}

enum ValhallaEndpointPolicy {
    static let publicTestEndpoint = "https://valhalla1.openstreetmap.de/route"

    static func routeURL(from rawValue: String) throws -> URL {
        let clean = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 2_048,
              var components = URLComponents(string: clean),
              components.scheme?.lowercased() == "https",
              components.host?.isEmpty == false,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            throw routingError("Der Valhalla-Server muss eine vollständige HTTPS-Adresse ohne Zugangsdaten oder Abfrageparameter sein.")
        }
        let trimmedPath = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmedPath.isEmpty {
            components.path = "/route"
        } else if trimmedPath.split(separator: "/").last != "route" {
            components.path = "/" + trimmedPath + "/route"
        }
        guard let url = components.url else {
            throw routingError("Die Valhalla-Adresse ist ungültig.")
        }
        return url
    }

    static func routingError(_ message: String, code: Int = 1) -> NSError {
        NSError(
            domain: "Streckenschmiede.Valhalla",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}

private struct ValhallaRouteRequest: Encodable {
    struct Location: Encodable {
        let lat: Double
        let lon: Double
        let type = "break"
    }

    struct CostingOptions: Encodable {
        let bicycle: Bicycle
    }

    struct Bicycle: Encodable {
        let bicycleType: String
        let useRoads: Double
        let useHills: Double
        let avoidBadSurfaces: Double

        enum CodingKeys: String, CodingKey {
            case bicycleType = "bicycle_type"
            case useRoads = "use_roads"
            case useHills = "use_hills"
            case avoidBadSurfaces = "avoid_bad_surfaces"
        }
    }

    let locations: [Location]
    let costing = "bicycle"
    let costingOptions: CostingOptions
    let units = "kilometers"
    let language = "de-DE"
    let alternates: Int

    enum CodingKeys: String, CodingKey {
        case locations
        case costing
        case costingOptions = "costing_options"
        case units
        case language
        case alternates
    }
}

enum ValhallaRouteCodec {
    static let maximumResponseBytes = 8 * 1_024 * 1_024
    private static let maximumRoutePoints = 200_000
    private static let maximumManeuvers = 10_000

    static func requestData(
        stops: [RoutePoint],
        profile: BicycleRoutingProfile,
        bikeKind: BikeKind?,
        alternateCount: Int
    ) throws -> Data {
        guard (2...(RideRoutePlan.maximumIntermediatePoints + 2)).contains(stops.count),
              stops.allSatisfy(isValidPoint),
              (0...2).contains(alternateCount) else {
            throw ValhallaEndpointPolicy.routingError("Ungültige Routenpunkte oder Alternativen.", code: 2)
        }
        let request = ValhallaRouteRequest(
            locations: stops.map { .init(lat: $0.latitude, lon: $0.longitude) },
            costingOptions: .init(bicycle: .init(
                bicycleType: ValhallaBicycleType.from(bikeKind).rawValue,
                useRoads: profile.useRoads,
                useHills: profile.useHills,
                avoidBadSurfaces: profile.avoidBadSurfaces
            )),
            alternates: stops.count == 2 ? alternateCount : 0
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(request)
    }

    static func decodeRoutes(
        _ data: Data,
        destinationName: String,
        profile: BicycleRoutingProfile,
        stops: [RoutePoint]
    ) throws -> [RideRoutePlan] {
        guard !data.isEmpty, data.count <= maximumResponseBytes else {
            throw ValhallaEndpointPolicy.routingError("Die Routingantwort ist leer oder zu groß.", code: 3)
        }
        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            if let serviceError = try? JSONDecoder().decode(ServiceError.self, from: data) {
                throw ValhallaEndpointPolicy.routingError(
                    serviceError.error ?? serviceError.errorCode.map { "Valhalla-Fehler \($0)" }
                        ?? "Der Routingserver hat die Anfrage abgelehnt.",
                    code: 4
                )
            }
            throw ValhallaEndpointPolicy.routingError("Die Antwort des Routingservers ist ungültig.", code: 5)
        }

        let trips = [response.trip] + (response.alternates ?? []).map(\.trip)
        let intermediates = Array(stops.dropFirst().dropLast())
        let cleanDestination = destinationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let plans = try trips.prefix(3).map { trip in
            try makePlan(
                from: trip,
                destinationName: cleanDestination.isEmpty ? "Ziel" : String(cleanDestination.prefix(200)),
                profile: profile,
                intermediates: intermediates
            )
        }
        guard !plans.isEmpty else {
            throw ValhallaEndpointPolicy.routingError("Der Routingserver lieferte keine Route.", code: 6)
        }
        return plans
    }

    static func decodePolyline6(_ encoded: String) throws -> [RoutePoint] {
        guard !encoded.isEmpty, encoded.utf8.count <= maximumResponseBytes else {
            throw ValhallaEndpointPolicy.routingError("Ungültige Routengeometrie.", code: 7)
        }
        let bytes = Array(encoded.utf8)
        var index = 0
        var latitude = 0
        var longitude = 0
        var points: [RoutePoint] = []
        points.reserveCapacity(min(bytes.count / 2, 8_192))

        while index < bytes.count {
            latitude = try decodeComponent(bytes, index: &index, previous: latitude)
            longitude = try decodeComponent(bytes, index: &index, previous: longitude)
            let point = RoutePoint(
                latitude: Double(latitude) / 1_000_000,
                longitude: Double(longitude) / 1_000_000
            )
            guard isValidPoint(point), points.count < maximumRoutePoints else {
                throw ValhallaEndpointPolicy.routingError("Die Routengeometrie enthält ungültige oder zu viele Punkte.", code: 8)
            }
            points.append(point)
        }
        guard points.count >= 2 else {
            throw ValhallaEndpointPolicy.routingError("Die Routengeometrie ist unvollständig.", code: 9)
        }
        return points
    }

    private static func makePlan(
        from trip: Trip,
        destinationName: String,
        profile: BicycleRoutingProfile,
        intermediates: [RoutePoint]
    ) throws -> RideRoutePlan {
        guard trip.status == 0,
              trip.summary.length.isFinite, trip.summary.length > 0,
              trip.summary.time.isFinite, trip.summary.time > 0,
              !trip.legs.isEmpty,
              trip.legs.count <= RideRoutePlan.maximumIntermediatePoints + 1 else {
            throw ValhallaEndpointPolicy.routingError(
                trip.statusMessage ?? "Der Routingserver lieferte keine nutzbare Fahrt.",
                code: 10
            )
        }

        var combined: [RoutePoint] = []
        var maneuvers: [RouteManeuver] = []
        var accumulatedDistance = 0.0
        for leg in trip.legs {
            let legPoints = try decodePolyline6(leg.shape)
            let distances = cumulativeDistances(legPoints)
            for maneuver in leg.maneuvers ?? [] {
                let instruction = maneuver.instruction
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !instruction.isEmpty,
                      maneuver.beginShapeIndex >= 0,
                      maneuver.beginShapeIndex < distances.count,
                      maneuvers.count < maximumManeuvers else { continue }
                maneuvers.append(RouteManeuver(
                    instruction: String(instruction.prefix(500)),
                    distanceAlongRouteMeters: accumulatedDistance
                        + distances[maneuver.beginShapeIndex]
                ))
            }
            if let last = combined.last, let first = legPoints.first,
               nearlyEqual(last, first) {
                combined.append(contentsOf: legPoints.dropFirst())
            } else {
                combined.append(contentsOf: legPoints)
            }
            accumulatedDistance += distances.last ?? 0
        }
        guard combined.count >= 2, combined.count <= maximumRoutePoints else {
            throw ValhallaEndpointPolicy.routingError("Die zusammengesetzte OSM-Route ist ungültig.", code: 11)
        }

        let distance = trip.summary.length * 1_000
        let duration = trip.summary.time
        let count = intermediates.count
        let waypointText = count == 1 ? "1 Zwischenziel" : "\(count) Zwischenziele"
        let details = "\(formatDistance(distance)) · \(formatDuration(duration))"
        let summary = count == 0
            ? "\(destinationName) · OSM · \(profile.title) · \(details)"
            : "\(destinationName) · OSM · \(profile.title) · über \(waypointText) · \(details)"
        let provider = count == 0
            ? "OSM Valhalla · \(profile.title)"
            : "OSM Valhalla · \(profile.title) · \(waypointText)"
        return RideRoutePlan(
            destinationName: destinationName,
            providerName: provider,
            summary: summary,
            distanceMeters: distance,
            expectedTravelTime: duration,
            points: combined,
            maneuvers: maneuvers,
            intermediatePoints: intermediates,
            routingProviderID: RoutingProviderKind.osmValhalla.rawValue,
            routingProfileID: profile.rawValue
        )
    }

    private static func decodeComponent(
        _ bytes: [UInt8],
        index: inout Int,
        previous: Int
    ) throws -> Int {
        var result = 0
        var shift = 0
        while true {
            guard index < bytes.count else {
                throw ValhallaEndpointPolicy.routingError("Abgebrochene Routengeometrie.", code: 12)
            }
            let byte = Int(bytes[index]) - 63
            index += 1
            guard byte >= 0, shift <= 30 else {
                throw ValhallaEndpointPolicy.routingError("Beschädigte Routengeometrie.", code: 13)
            }
            result |= (byte & 0x1F) << shift
            if byte < 0x20 { break }
            shift += 5
        }
        let delta = (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
        let (value, overflow) = previous.addingReportingOverflow(delta)
        guard !overflow else {
            throw ValhallaEndpointPolicy.routingError("Überlauf in der Routengeometrie.", code: 14)
        }
        return value
    }

    private static func cumulativeDistances(_ points: [RoutePoint]) -> [Double] {
        guard !points.isEmpty else { return [] }
        var result = [0.0]
        result.reserveCapacity(points.count)
        for index in 1..<points.count {
            result.append(result[index - 1] + distance(points[index - 1], points[index]))
        }
        return result
    }

    private static func distance(_ start: RoutePoint, _ end: RoutePoint) -> Double {
        let radius = 6_371_000.0
        let latitude1 = start.latitude * .pi / 180
        let latitude2 = end.latitude * .pi / 180
        let latitudeDelta = (end.latitude - start.latitude) * .pi / 180
        let longitudeDelta = (end.longitude - start.longitude) * .pi / 180
        let value = sin(latitudeDelta / 2) * sin(latitudeDelta / 2)
            + cos(latitude1) * cos(latitude2)
            * sin(longitudeDelta / 2) * sin(longitudeDelta / 2)
        return radius * 2 * atan2(sqrt(value), sqrt(max(0, 1 - value)))
    }

    private static func nearlyEqual(_ lhs: RoutePoint, _ rhs: RoutePoint) -> Bool {
        abs(lhs.latitude - rhs.latitude) < 0.000_001
            && abs(lhs.longitude - rhs.longitude) < 0.000_001
    }

    private static func isValidPoint(_ point: RoutePoint) -> Bool {
        point.latitude.isFinite && point.longitude.isFinite
            && (-90...90).contains(point.latitude)
            && (-180...180).contains(point.longitude)
    }

    private static func formatDistance(_ meters: Double) -> String {
        meters >= 1_000
            ? String(format: "%.1f km", meters / 1_000)
            : String(format: "%.0f m", meters)
    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        return minutes >= 60 ? "\(minutes / 60) Std \(minutes % 60) Min" : "\(minutes) Min"
    }

    private struct Response: Decodable {
        let trip: Trip
        let alternates: [Alternate]?
    }

    private struct Alternate: Decodable {
        let trip: Trip
    }

    private struct Trip: Decodable {
        let status: Int
        let statusMessage: String?
        let summary: Summary
        let legs: [Leg]

        enum CodingKeys: String, CodingKey {
            case status
            case statusMessage = "status_message"
            case summary
            case legs
        }
    }

    private struct Summary: Decodable {
        let length: Double
        let time: TimeInterval
    }

    private struct Leg: Decodable {
        let shape: String
        let maneuvers: [Maneuver]?
    }

    private struct Maneuver: Decodable {
        let instruction: String
        let beginShapeIndex: Int

        enum CodingKeys: String, CodingKey {
            case instruction
            case beginShapeIndex = "begin_shape_index"
        }
    }

    private struct ServiceError: Decodable {
        let error: String?
        let errorCode: Int?

        enum CodingKeys: String, CodingKey {
            case error
            case errorCode = "error_code"
        }
    }
}
