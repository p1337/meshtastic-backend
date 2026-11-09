import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

private func exportExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Ride file export test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum RideFileExportSelfTest {
    static func main() throws {
        try testTCXPreservesSegmentsAndSensors()
        try testCSVStableColumnsAndMissingValues()
        try testClosedTCXFailures()
        try testSafeFileName()
        print("Ride file export self-test passed")
    }

    private static func testTCXPreservesSegmentsAndSensors() throws {
        let document = sampleDocument()
        let data = try RideFileExporter.encode(document, as: .tcx)
        let xml = String(decoding: data, as: UTF8.self)
        exportExpect(XMLParser(data: data).parse(), "TCX must be well-formed XML")
        exportExpect(xml.components(separatedBy: "<Track>").count - 1 == 2, "track boundaries")
        exportExpect(xml.contains("<HeartRateBpm><Value>142</Value>"), "heart rate")
        exportExpect(xml.contains("<Cadence>87</Cadence>"), "cadence")
        exportExpect(xml.contains("<ns3:Speed>7.25</ns3:Speed>"), "speed")
        exportExpect(xml.contains("<ns3:Watts>236</ns3:Watts>"), "power")
        exportExpect(xml.contains("<DistanceMeters>"), "cumulative distance")
        exportExpect(xml.contains("<Calories>0</Calories>"), "required neutral TCX calories placeholder")
        let triggerRange = xml.range(of: "<TriggerMethod>Manual</TriggerMethod>")
        let trackRange = xml.range(of: "<Track>")
        exportExpect(
            triggerRange != nil && trackRange != nil && triggerRange!.lowerBound < trackRange!.lowerBound,
            "TCX ActivityLap element order"
        )
        exportExpect(!xml.contains("Temperature"), "unsupported temperature must not be invented in TCX")
    }

    private static func testCSVStableColumnsAndMissingValues() throws {
        let data = try RideFileExporter.encode(sampleDocument(), as: .csv)
        let csv = String(decoding: data, as: UTF8.self)
        let rows = csv.split(separator: "\n", omittingEmptySubsequences: true)
        exportExpect(rows.count == 4, "header plus three points")
        exportExpect(rows[0].hasPrefix("segment_index,point_index,time_utc,latitude,longitude"), "stable header")
        exportExpect(rows[1].contains(",142,87,236,8.5"), "known sensor values")
        exportExpect(rows[3].hasPrefix("2,1,"), "second segment index")
        exportExpect(rows[3].hasSuffix(",,,,,"), "missing values remain empty")
    }

    private static func testClosedTCXFailures() throws {
        var missingTime = sampleDocument()
        missingTime.tracks[0].segments[0].points[1].timestamp = nil
        do {
            _ = try RideFileExporter.encode(missingTime, as: .tcx)
            exportExpect(false, "missing timestamp must fail")
        } catch RideFileExportError.missingTimestamp {
            // expected
        }

        var backwards = sampleDocument()
        backwards.tracks[0].segments[0].points[1].timestamp = Date(timeIntervalSince1970: 99)
        do {
            _ = try RideFileExporter.encode(backwards, as: .tcx)
            exportExpect(false, "backwards timestamp must fail")
        } catch RideFileExportError.nonMonotonicTimestamp {
            // expected
        }

        let routeOnly = GPXDocument(
            version: "1.1",
            creator: "Test",
            waypoints: [],
            routes: [GPXRoute(name: nil, detail: nil, points: sampleDocument().primaryRoutePoints)],
            tracks: []
        )
        let csv = try RideFileExporter.encode(routeOnly, as: .csv)
        exportExpect(!csv.isEmpty, "route-only documents export to CSV")
    }

    private static func testSafeFileName() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ride-export-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try RideFileExporter.write(
            sampleDocument(),
            as: .csv,
            baseName: "../../Meine Runde 1.gpx",
            directory: directory
        )
        exportExpect(url.lastPathComponent == "Meine-Runde-1.csv", "safe bounded export file name")
        exportExpect(FileManager.default.fileExists(atPath: url.path), "atomic export file")
    }

    private static func sampleDocument() -> GPXDocument {
        var sensors = GPXPointExtensions()
        sensors.heartRateBpm = 142
        sensors.cadenceRpm = 87
        sensors.temperatureCelsius = 8.5
        sensors.powerWatts = 236
        sensors.speedMetersPerSecond = 7.25
        let first = GPXPoint(
            latitude: 48.83,
            longitude: 9.32,
            elevationMeters: 251.5,
            timestamp: Date(timeIntervalSince1970: 100),
            extensions: sensors
        )
        let second = GPXPoint(
            latitude: 48.831,
            longitude: 9.321,
            elevationMeters: 253,
            timestamp: Date(timeIntervalSince1970: 110)
        )
        let third = GPXPoint(
            latitude: 48.84,
            longitude: 9.33,
            timestamp: Date(timeIntervalSince1970: 120)
        )
        return GPXDocument(
            version: "1.1",
            creator: "Streckenschmiede",
            waypoints: [],
            routes: [],
            tracks: [GPXTrack(
                name: "Testfahrt",
                detail: nil,
                segments: [
                    GPXTrackSegment(points: [first, second]),
                    GPXTrackSegment(points: [third])
                ]
            )]
        )
    }
}
