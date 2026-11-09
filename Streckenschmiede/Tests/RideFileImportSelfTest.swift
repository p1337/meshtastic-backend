import Foundation

private func importExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Ride file import test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum RideFileImportSelfTest {
    static func main() throws {
        try testTCXActivitySegmentsAndSensors()
        try testTCXCourseAndNamespacePrefix()
        try testCSVExportImportRoundtrip()
        try testCSVClosedFailures()
        try testFITExportImportRoundtrip()
        try testFITClosedFailures()
        try testFormatDispatch()
        print("Ride file import self-test passed")
    }

    private static func testTCXActivitySegmentsAndSensors() throws {
        let data = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2"
          xmlns:ns3="http://www.garmin.com/xmlschemas/ActivityExtension/v2">
          <Activities><Activity Sport="Biking"><Id>2026-11-09T08:00:00.000Z</Id><Lap StartTime="2026-11-09T08:00:00.000Z">
            <Track>
              <Trackpoint><Time>2026-11-09T08:00:00.000Z</Time><Position><LatitudeDegrees>48.83</LatitudeDegrees><LongitudeDegrees>9.32</LongitudeDegrees></Position><AltitudeMeters>251.5</AltitudeMeters><HeartRateBpm><Value>142</Value></HeartRateBpm><Cadence>87</Cadence><Extensions><ns3:TPX><ns3:Speed>7.25</ns3:Speed><ns3:Watts>236</ns3:Watts></ns3:TPX></Extensions></Trackpoint>
              <Trackpoint><Time>2026-11-09T08:00:10Z</Time><Position><LatitudeDegrees>48.831</LatitudeDegrees><LongitudeDegrees>9.321</LongitudeDegrees></Position></Trackpoint>
            </Track>
            <Track><Trackpoint><Time>2026-11-09T08:00:20Z</Time><Position><LatitudeDegrees>48.84</LatitudeDegrees><LongitudeDegrees>9.33</LongitudeDegrees></Position></Trackpoint></Track>
          </Lap></Activity></Activities>
        </TrainingCenterDatabase>
        """.utf8)
        let document = try RideFileImporter.decode(data, fileExtension: "tcx")
        importExpect(document.tracks.count == 1, "TCX creates one GPX track")
        importExpect(document.tracks[0].segments.count == 2, "TCX Track boundaries")
        importExpect(document.primaryRoutePoints.count == 3, "all TCX points")
        importExpect(document.primaryName == "2026-11-09T08:00:00.000Z", "activity id as name")
        let point = document.primaryRoutePoints[0]
        importExpect(point.timestamp != nil, "TCX timestamp")
        importExpect(point.elevationMeters == 251.5, "TCX elevation")
        importExpect(point.extensions.heartRateBpm == 142, "TCX heart rate")
        importExpect(point.extensions.cadenceRpm == 87, "TCX cadence")
        importExpect(point.extensions.speedMetersPerSecond == 7.25, "TCX speed")
        importExpect(point.extensions.powerWatts == 236, "TCX power")
    }

    private static func testTCXCourseAndNamespacePrefix() throws {
        let data = Data("""
        <tcx:TrainingCenterDatabase xmlns:tcx="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2">
          <tcx:Courses><tcx:Course><tcx:Name>Gravel &amp; Wald</tcx:Name><tcx:Track>
            <tcx:Trackpoint><tcx:Position><tcx:LatitudeDegrees>48.8</tcx:LatitudeDegrees><tcx:LongitudeDegrees>9.3</tcx:LongitudeDegrees></tcx:Position></tcx:Trackpoint>
            <tcx:Trackpoint><tcx:Position><tcx:LatitudeDegrees>999</tcx:LatitudeDegrees><tcx:LongitudeDegrees>9.4</tcx:LongitudeDegrees></tcx:Position></tcx:Trackpoint>
          </tcx:Track></tcx:Course></tcx:Courses>
        </tcx:TrainingCenterDatabase>
        """.utf8)
        let document = try RideFileImporter.decode(data, fileExtension: "xml")
        importExpect(document.primaryName == "Gravel & Wald", "course name and entity")
        importExpect(document.primaryRoutePoints.count == 1, "invalid TCX coordinate omitted")
    }

    private static func testCSVExportImportRoundtrip() throws {
        var extensions = GPXPointExtensions()
        extensions.heartRateBpm = 151
        extensions.cadenceRpm = 91
        extensions.temperatureCelsius = 7.5
        extensions.powerWatts = 285
        extensions.speedMetersPerSecond = 8.2
        let document = GPXDocument(
            version: "1.1",
            creator: "Test",
            waypoints: [],
            routes: [],
            tracks: [GPXTrack(name: "Roundtrip", detail: nil, segments: [
                GPXTrackSegment(points: [GPXPoint(
                    latitude: 48.83,
                    longitude: 9.32,
                    elevationMeters: 250,
                    timestamp: Date(timeIntervalSince1970: 100),
                    extensions: extensions
                )]),
                GPXTrackSegment(points: [GPXPoint(latitude: 48.84, longitude: 9.33)])
            ])]
        )
        let data = try RideFileExporter.encode(document, as: .csv)
        let imported = try RideFileImporter.decode(data, fileExtension: "CSV")
        importExpect(imported.tracks[0].segments.count == 2, "CSV segment roundtrip")
        importExpect(imported.primaryRoutePoints.count == 2, "CSV point roundtrip")
        let first = imported.primaryRoutePoints[0]
        importExpect(first.timestamp != nil, "CSV timestamp")
        importExpect(first.elevationMeters == 250, "CSV elevation")
        importExpect(first.extensions.heartRateBpm == 151, "CSV heart rate")
        importExpect(first.extensions.temperatureCelsius == 7.5, "CSV temperature")
        importExpect(first.extensions.powerWatts == 285, "CSV power")
    }

    private static func testCSVClosedFailures() throws {
        let badHeader = Data("latitude,longitude\n48.8,9.3\n".utf8)
        do {
            _ = try RideFileImporter.decode(badHeader, fileExtension: "csv")
            importExpect(false, "unknown CSV schema must fail")
        } catch RideFileImportError.invalidCSVHeader {
            // expected
        }

        let header = "segment_index,point_index,time_utc,latitude,longitude,elevation_m,speed_m_s,heart_rate_bpm,cadence_rpm,power_w,temperature_c\r\n"
        let invalid = Data((header + "1,1,,999,9.3,,,,,,\r\n").utf8)
        do {
            _ = try RideFileImporter.decode(invalid, fileExtension: "csv")
            importExpect(false, "invalid coordinate must fail")
        } catch RideFileImportError.invalidCoordinate {
            // expected
        }

        let malformed = Data((header + "1,1,,48.8,9.3,\"unterminated,,,,,\r\n").utf8)
        do {
            _ = try RideFileImporter.decode(malformed, fileExtension: "csv")
            importExpect(false, "unterminated CSV quote must fail")
        } catch RideFileImportError.malformedCSV {
            // expected
        }
    }

    private static func testFITExportImportRoundtrip() throws {
        var firstExtensions = GPXPointExtensions()
        firstExtensions.heartRateBpm = 148
        firstExtensions.cadenceRpm = 89
        firstExtensions.powerWatts = 274
        firstExtensions.temperatureCelsius = 12
        firstExtensions.speedMetersPerSecond = 8.75
        let start = Date(timeIntervalSince1970: 1_794_208_000)
        let source = GPXDocument(
            version: "1.1",
            creator: "FIT import test",
            waypoints: [],
            routes: [],
            tracks: [GPXTrack(name: "FIT Roundtrip", detail: nil, segments: [
                GPXTrackSegment(points: [
                    GPXPoint(
                        latitude: 48.8301,
                        longitude: 9.3201,
                        elevationMeters: 251.4,
                        timestamp: start,
                        extensions: firstExtensions
                    ),
                    GPXPoint(
                        latitude: 48.8312,
                        longitude: 9.3212,
                        elevationMeters: 254.0,
                        timestamp: start.addingTimeInterval(10)
                    )
                ]),
                GPXTrackSegment(points: [GPXPoint(
                    latitude: 48.8401,
                    longitude: 9.3301,
                    elevationMeters: 260,
                    timestamp: start.addingTimeInterval(20)
                )])
            ])]
        )
        let data = try RideFileExporter.encode(source, as: .fit)
        let imported = try RideFileImporter.decode(data, fileExtension: "FIT")
        importExpect(imported.tracks[0].segments.count == 2, "FIT lap boundaries become segments")
        importExpect(imported.primaryRoutePoints.count == 3, "FIT point roundtrip")
        let first = imported.primaryRoutePoints[0]
        importExpect(abs(first.latitude - 48.8301) < 0.000001, "FIT latitude")
        importExpect(abs(first.longitude - 9.3201) < 0.000001, "FIT longitude")
        importExpect(abs((first.elevationMeters ?? 0) - 251.4) < 0.01, "FIT elevation")
        importExpect(first.timestamp == start, "FIT timestamp")
        importExpect(first.extensions.heartRateBpm == 148, "FIT heart rate")
        importExpect(first.extensions.cadenceRpm == 89, "FIT cadence")
        importExpect(first.extensions.powerWatts == 274, "FIT power")
        importExpect(first.extensions.temperatureCelsius == 12, "FIT temperature")
        importExpect(first.extensions.speedMetersPerSecond == 8.75, "FIT speed")

        if let fixturePath = ProcessInfo.processInfo.environment["FIT_FIXTURE_PATH"] {
            let fixture = try Data(contentsOf: URL(fileURLWithPath: fixturePath))
            let decodedFixture = try RideFileImporter.decode(fixture, fileExtension: "fit")
            importExpect(
                decodedFixture.primaryRoutePoints.count == 3,
                "officially validated FIT fixture imports"
            )
        }
    }

    private static func testFITClosedFailures() throws {
        let source = GPXDocument(
            version: "1.1",
            creator: "FIT CRC test",
            waypoints: [],
            routes: [],
            tracks: [GPXTrack(name: nil, detail: nil, segments: [GPXTrackSegment(points: [
                GPXPoint(
                    latitude: 48.8,
                    longitude: 9.3,
                    timestamp: Date(timeIntervalSince1970: 1_794_208_000)
                )
            ])])]
        )
        var corrupted = try RideFileExporter.encode(source, as: .fit)
        corrupted[corrupted.count - 1] ^= 0x01
        do {
            _ = try RideFileImporter.decode(corrupted, fileExtension: "fit")
            importExpect(false, "invalid FIT checksum must fail")
        } catch RideFileImportError.invalidFITChecksum {
            // expected
        }

        var malformed = Data([14, 0x20, 0, 0, 1, 0, 0, 0, 0x2E, 0x46, 0x49, 0x54, 0, 0, 0])
        appendFITCRC(to: &malformed)
        do {
            _ = try RideFileImporter.decode(malformed, fileExtension: "fit")
            importExpect(false, "undefined FIT local message must fail")
        } catch RideFileImportError.malformedFIT {
            // expected
        }
    }

    private static func appendFITCRC(to data: inout Data) {
        var crc: UInt16 = 0
        for byte in data {
            var value = UInt16(byte)
            for _ in 0..<8 {
                let carry = (crc ^ value) & 1
                crc >>= 1
                if carry != 0 { crc ^= 0xA001 }
                value >>= 1
            }
        }
        data.append(UInt8(crc & 0xFF))
        data.append(UInt8(crc >> 8))
    }

    private static func testFormatDispatch() throws {
        let gpx = Data("<gpx version=\"1.1\" creator=\"x\"><trk><trkseg><trkpt lat=\"48.8\" lon=\"9.3\"/></trkseg></trk></gpx>".utf8)
        let document = try RideFileImporter.decode(gpx, fileExtension: "gpx")
        importExpect(document.primaryRoutePoints.count == 1, "GPX dispatch uses existing codec")
        do {
            _ = try RideFileImporter.decode(gpx, fileExtension: "unknown")
            importExpect(false, "unsupported extension must fail")
        } catch RideFileImportError.unsupportedFormat {
            // expected
        }
    }
}
