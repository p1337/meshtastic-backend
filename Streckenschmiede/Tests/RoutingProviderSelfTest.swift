import Foundation

private func routingExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private func routingExpectThrows(_ message: String, _ body: () throws -> Void) {
    do {
        try body()
        routingExpect(false, message)
    } catch {
        // Expected closed failure.
    }
}

private func encodePolyline6(_ points: [RoutePoint]) -> String {
    var previousLatitude = 0
    var previousLongitude = 0
    var bytes: [UInt8] = []

    func append(_ delta: Int) {
        var value = delta < 0 ? ~(delta << 1) : (delta << 1)
        while value >= 0x20 {
            bytes.append(UInt8((0x20 | (value & 0x1F)) + 63))
            value >>= 5
        }
        bytes.append(UInt8(value + 63))
    }

    for point in points {
        let latitude = Int((point.latitude * 1_000_000).rounded())
        let longitude = Int((point.longitude * 1_000_000).rounded())
        append(latitude - previousLatitude)
        append(longitude - previousLongitude)
        previousLatitude = latitude
        previousLongitude = longitude
    }
    return String(bytes: bytes, encoding: .utf8)!
}

@main
struct RoutingProviderSelfTest {
    static func main() throws {
        try profileRequestTest()
        try responseTest()
        try endpointTest()
        malformedResponseTest()
        print("Routing provider self-test passed")
    }

    private static func profileRequestTest() throws {
        let stops = [
            RoutePoint(latitude: 48.8327, longitude: 9.3168),
            RoutePoint(latitude: 48.8338, longitude: 9.2958)
        ]
        let data = try ValhallaRouteCodec.requestData(
            stops: stops,
            profile: .preferCycleways,
            bikeKind: .gravel,
            alternateCount: 2
        )
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let options = ((json?["costing_options"] as? [String: Any])?["bicycle"]
            as? [String: Any])
        routingExpect(json?["costing"] as? String == "bicycle", "bicycle costing")
        routingExpect(json?["language"] as? String == "de-DE", "German instructions")
        routingExpect(json?["alternates"] as? Int == 2, "two alternatives")
        routingExpect(options?["bicycle_type"] as? String == "cross", "gravel mapping")
        routingExpect(options?["use_roads"] as? Double == 0.05, "cycleway road weight")
        routingExpect(options?["use_primary"] == nil, "unsupported motor-scooter option must not be sent")

        let threeStops = stops + [RoutePoint(latitude: 48.84, longitude: 9.28)]
        let multipointData = try ValhallaRouteCodec.requestData(
            stops: threeStops,
            profile: .balanced,
            bikeKind: .mountainHardtail,
            alternateCount: 2
        )
        let multipointJSON = try JSONSerialization.jsonObject(with: multipointData)
            as? [String: Any]
        routingExpect(multipointJSON?["alternates"] as? Int == 0, "no unsupported multipoint alternatives")
    }

    private static func responseTest() throws {
        let points = [
            RoutePoint(latitude: 48.832700, longitude: 9.316800),
            RoutePoint(latitude: 48.833100, longitude: 9.310000),
            RoutePoint(latitude: 48.833800, longitude: 9.295800)
        ]
        let encoded = encodePolyline6(points)
        let decodedPoints = try ValhallaRouteCodec.decodePolyline6(encoded)
        routingExpect(decodedPoints == points, "polyline6 roundtrip")

        let response: [String: Any] = [
            "trip": [
                "status": 0,
                "status_message": "Found route between points",
                "summary": ["length": 2.149, "time": 510.0],
                "legs": [[
                    "shape": encoded,
                    "maneuvers": [
                        ["instruction": "Auf den Radweg fahren.", "begin_shape_index": 0],
                        ["instruction": "Rechts abbiegen.", "begin_shape_index": 1]
                    ]
                ]]
            ],
            "alternates": [[
                "trip": [
                    "status": 0,
                    "summary": ["length": 2.3, "time": 540.0],
                    "legs": [["shape": encoded, "maneuvers": []]]
                ]
            ]]
        ]
        let data = try JSONSerialization.data(withJSONObject: response)
        let plans = try ValhallaRouteCodec.decodeRoutes(
            data,
            destinationName: "Testziel",
            profile: .preferCycleways,
            stops: [points.first!, points.last!]
        )
        routingExpect(plans.count == 2, "primary plus alternate")
        routingExpect(abs(plans[0].distanceMeters - 2_149) < 0.001, "kilometers to meters")
        routingExpect(plans[0].maneuvers.count == 2, "maneuvers retained")
        routingExpect(plans[0].routingProviderID == RoutingProviderKind.osmValhalla.rawValue, "provider identity")
        routingExpect(plans[0].routingProfileID == BicycleRoutingProfile.preferCycleways.rawValue, "profile identity")
        routingExpect(plans[0].supportsAutomaticRerouting, "OSM routes support controlled rerouting")
        routingExpect(plans[0].summary.contains("Radwege bevorzugt"), "visible profile summary")
    }

    private static func endpointTest() throws {
        let normalized = try ValhallaEndpointPolicy.routeURL(from: "https://example.org")
        routingExpect(normalized.absoluteString == "https://example.org/route", "base endpoint normalization")
        let retained = try ValhallaEndpointPolicy.routeURL(from: "https://example.org/api/route")
        routingExpect(retained.absoluteString == "https://example.org/api/route", "route endpoint retained")
        routingExpectThrows("HTTP must be rejected") {
            _ = try ValhallaEndpointPolicy.routeURL(from: "http://example.org/route")
        }
        routingExpectThrows("credentials must be rejected") {
            _ = try ValhallaEndpointPolicy.routeURL(from: "https://user:pass@example.org/route")
        }
        routingExpectThrows("query must be rejected") {
            _ = try ValhallaEndpointPolicy.routeURL(from: "https://example.org/route?token=secret")
        }
    }

    private static func malformedResponseTest() {
        routingExpectThrows("empty response") {
            _ = try ValhallaRouteCodec.decodeRoutes(
                Data(),
                destinationName: "Ziel",
                profile: .balanced,
                stops: []
            )
        }
        routingExpectThrows("truncated polyline") {
            _ = try ValhallaRouteCodec.decodePolyline6("_")
        }
        routingExpectThrows("invalid coordinates") {
            _ = try ValhallaRouteCodec.requestData(
                stops: [
                    RoutePoint(latitude: 100, longitude: 9),
                    RoutePoint(latitude: 48, longitude: 9)
                ],
                profile: .balanced,
                bikeKind: nil,
                alternateCount: 0
            )
        }
    }
}
