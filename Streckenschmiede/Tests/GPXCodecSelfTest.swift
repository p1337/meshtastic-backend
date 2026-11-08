import Foundation

private func gpxExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("GPXCodec test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum GPXCodecSelfTest {
    static func main() throws {
        try testNamespacedTrackAndKnownExtensions()
        try testGPX10RouteFallbackAndWaypoints()
        try testExportRoundTripAndEscaping()
        try testClosedFailures()
        print("GPXCodec self-test passed")
    }

    private static func testNamespacedTrackAndKnownExtensions() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Komoot &amp; Test" xmlns="http://www.topografix.com/GPX/1/1"
             xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1">
          <trk><name>Gravel &amp; Wald</name><trkseg>
            <trkpt lat="48.830000" lon="9.320000">
              <ele>251.25</ele><time>2026-11-08T10:00:00.125Z</time>
              <extensions><gpxtpx:TrackPointExtension>
                <gpxtpx:atemp>8.5</gpxtpx:atemp><gpxtpx:hr>142</gpxtpx:hr>
                <gpxtpx:cad>87</gpxtpx:cad><gpxtpx:speed>7.25</gpxtpx:speed>
              </gpxtpx:TrackPointExtension><power>236</power></extensions>
            </trkpt>
          </trkseg><trkseg>
            <trkpt lat="48.831000" lon="9.321000"><ele>254</ele><time>2026-11-08T10:00:10Z</time></trkpt>
          </trkseg></trk>
        </gpx>
        """
        let document = try GPXCodec.parse(data: Data(xml.utf8))
        gpxExpect(document.version == "1.1", "GPX 1.1 version")
        gpxExpect(document.creator == "Komoot & Test", "creator entity decoding")
        gpxExpect(document.tracks.count == 1, "one track")
        gpxExpect(document.tracks[0].segments.count == 2, "track segment boundaries")
        gpxExpect(document.primaryRoutePoints.count == 2, "flattened track route")
        gpxExpect(document.primaryName == "Gravel & Wald", "track name")
        let point = document.primaryRoutePoints[0]
        gpxExpect(point.elevationMeters == 251.25, "elevation")
        gpxExpect(point.timestamp != nil, "fractional timestamp")
        gpxExpect(point.extensions.heartRateBpm == 142, "heart rate extension")
        gpxExpect(point.extensions.cadenceRpm == 87, "cadence extension")
        gpxExpect(point.extensions.temperatureCelsius == 8.5, "temperature extension")
        gpxExpect(point.extensions.powerWatts == 236, "power extension")
        gpxExpect(point.extensions.speedMetersPerSecond == 7.25, "speed extension")
    }

    private static func testGPX10RouteFallbackAndWaypoints() throws {
        let xml = """
        <gpx:gpx version="1.0" creator="Legacy" xmlns:gpx="http://www.topografix.com/GPX/1/0">
          <gpx:wpt lat="48.8" lon="9.3"><gpx:name>Café &amp; Treff</gpx:name><gpx:sym>Flag</gpx:sym></gpx:wpt>
          <gpx:rte><gpx:name>Alte Route</gpx:name>
            <gpx:rtept lat="48.81" lon="9.31"><gpx:ele>210</gpx:ele></gpx:rtept>
            <gpx:rtept lat="48.82" lon="9.32"><gpx:time>2026-11-08T11:00:00+01:00</gpx:time></gpx:rtept>
            <gpx:rtept lat="999" lon="9.33" />
          </gpx:rte>
        </gpx:gpx>
        """
        let document = try GPXCodec.parse(data: Data(xml.utf8))
        gpxExpect(document.version == "1.0", "GPX 1.0 version")
        gpxExpect(document.waypoints.count == 1, "waypoint retained")
        gpxExpect(document.waypoints[0].name == "Café & Treff", "waypoint metadata")
        gpxExpect(document.routes.count == 1, "route retained")
        gpxExpect(document.primaryName == "Alte Route", "route fallback name")
        gpxExpect(document.primaryRoutePoints.count == 2, "invalid coordinate omitted")
        gpxExpect(document.primaryRoutePoints[1].timestamp != nil, "timezone timestamp")
    }

    private static func testExportRoundTripAndEscaping() throws {
        let time = Date(timeIntervalSince1970: 2_000_000_000.25)
        var extensions = GPXPointExtensions()
        extensions.heartRateBpm = 155
        extensions.cadenceRpm = 92
        extensions.powerWatts = 301
        let point = GPXPoint(
            latitude: 48.123456789,
            longitude: 9.987654321,
            elevationMeters: 345.125,
            timestamp: time,
            name: "A < B & C",
            detail: "\"Gravel\"",
            extensions: extensions
        )
        let original = GPXDocument(
            version: "1.1",
            creator: "Streckenschmiede & Test",
            waypoints: [point],
            routes: [],
            tracks: [GPXTrack(
                name: "Runde <1>",
                detail: nil,
                segments: [GPXTrackSegment(points: [point])]
            )]
        )
        let encoded = try GPXCodec.encode(original)
        let text = String(decoding: encoded, as: UTF8.self)
        gpxExpect(text.contains("Streckenschmiede &amp; Test"), "creator escaped")
        gpxExpect(text.contains("Runde &lt;1&gt;"), "name escaped")
        let decoded = try GPXCodec.parse(data: encoded)
        gpxExpect(decoded.primaryRoutePoints.count == 1, "roundtrip point")
        let roundTrip = decoded.primaryRoutePoints[0]
        gpxExpect(abs(roundTrip.latitude - point.latitude) < 0.00000001, "latitude precision")
        gpxExpect(abs((roundTrip.timestamp?.timeIntervalSince1970 ?? 0) - time.timeIntervalSince1970) < 0.001, "timestamp precision")
        gpxExpect(roundTrip.extensions.powerWatts == 301, "extension roundtrip")
    }

    private static func testClosedFailures() throws {
        do {
            _ = try GPXCodec.parse(data: Data("<not-gpx />".utf8))
            gpxExpect(false, "non-GPX root must fail")
        } catch GPXCodecError.invalidRoot {
            // expected
        }
        do {
            _ = try GPXCodec.parse(data: Data("<gpx version=\"1.2\" creator=\"x\"><trk><trkseg><trkpt lat=\"1\" lon=\"1\"/></trkseg></trk></gpx>".utf8))
            gpxExpect(false, "unsupported version must fail")
        } catch GPXCodecError.unsupportedVersion(_) {
            // expected
        }
        do {
            _ = try GPXCodec.parse(data: Data("<gpx version=\"1.1\" creator=\"x\"><wpt lat=\"1\" lon=\"1\"/></gpx>".utf8))
            gpxExpect(false, "waypoints alone are not a navigable route")
        } catch GPXCodecError.noRoutePoints {
            // expected
        }
        do {
            let invalid = GPXDocument(
                version: "1.1",
                creator: "x",
                waypoints: [],
                routes: [GPXRoute(
                    name: nil,
                    detail: nil,
                    points: [GPXPoint(latitude: 91, longitude: 1)]
                )],
                tracks: []
            )
            _ = try GPXCodec.encode(invalid)
            gpxExpect(false, "invalid export coordinate must fail")
        } catch GPXCodecError.invalidCoordinate {
            // expected
        }
    }
}
