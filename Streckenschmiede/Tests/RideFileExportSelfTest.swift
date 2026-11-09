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
        try testFITActivityStructureAndSensors()
        try testClosedTCXFailures()
        try testClosedFITFailures()
        try testSafeFileName()
        if let fixturePath = ProcessInfo.processInfo.environment["FIT_FIXTURE_PATH"] {
            try RideFileExporter.encode(sampleDocument(), as: .fit)
                .write(to: URL(fileURLWithPath: fixturePath), options: .atomic)
        }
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
        let rows = csv.components(separatedBy: "\r\n").filter { !$0.isEmpty }
        exportExpect(rows.count == 4, "header plus three points")
        exportExpect(rows[0].hasPrefix("segment_index,point_index,time_utc,latitude,longitude"), "stable header")
        exportExpect(rows[1].contains(",142,87,236,8.5"), "known sensor values")
        exportExpect(rows[3].hasPrefix("2,1,"), "second segment index")
        exportExpect(rows[3].hasSuffix(",,,,,"), "missing values remain empty")
    }

    private static func testFITActivityStructureAndSensors() throws {
        let data = try RideFileExporter.encode(sampleDocument(), as: .fit)
        exportExpect(data.count > 16, "FIT file size")
        exportExpect(data[0] == 14, "FIT header size")
        exportExpect(String(decoding: data[8..<12], as: UTF8.self) == ".FIT", "FIT signature")
        exportExpect(Int(readUInt32ForFITTest(data, at: 4)) == data.count - 16, "FIT data size")
        exportExpect(
            readUInt16ForFITTest(data, at: 12) == fitTestCRC(data[0..<12]),
            "FIT header CRC"
        )
        exportExpect(
            readUInt16ForFITTest(data, at: data.count - 2) == fitTestCRC(data[0..<(data.count - 2)]),
            "FIT file CRC"
        )

        let messages = try decodeFITForTest(data)
        exportExpect(messages.filter { $0.globalMessage == 0 }.count == 1, "file_id count")
        exportExpect(messages.filter { $0.globalMessage == 21 }.count == 4, "timer event count")
        exportExpect(messages.filter { $0.globalMessage == 20 }.count == 3, "record count")
        exportExpect(messages.filter { $0.globalMessage == 19 }.count == 2, "lap count")
        exportExpect(messages.filter { $0.globalMessage == 18 }.count == 1, "session count")
        exportExpect(messages.filter { $0.globalMessage == 34 }.count == 1, "activity count")

        let fileID = try fitMessage(messages, global: 0, index: 0)
        exportExpect(fileID.uint8(0) == 4, "activity file type")
        exportExpect(fileID.uint16(1) == 255, "development manufacturer")

        let firstRecord = try fitMessage(messages, global: 20, index: 0)
        exportExpect(firstRecord.sint32(0) != nil && firstRecord.sint32(1) != nil, "FIT position")
        exportExpect(firstRecord.uint8(3) == 142, "FIT heart rate")
        exportExpect(firstRecord.uint8(4) == 87, "FIT cadence")
        exportExpect(firstRecord.uint16(7) == 236, "FIT power")
        exportExpect(firstRecord.sint8(13) == 9, "FIT temperature")
        exportExpect(firstRecord.uint32(73) == 7_250, "FIT enhanced speed")
        exportExpect(firstRecord.uint32(78) == 3_758, "FIT enhanced altitude")
        exportExpect(firstRecord.uint32(253) == 1_068_934_400, "FIT epoch timestamp")

        let session = try fitMessage(messages, global: 18, index: 0)
        exportExpect(session.uint8(5) == 2, "FIT cycling sport")
        exportExpect(session.uint16(26) == 2, "FIT session lap count")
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

    private static func testClosedFITFailures() throws {
        var missingTime = sampleDocument()
        missingTime.tracks[0].segments[0].points[1].timestamp = nil
        do {
            _ = try RideFileExporter.encode(missingTime, as: .fit)
            exportExpect(false, "FIT missing timestamp must fail")
        } catch RideFileExportError.missingTimestamp {
            // expected
        }

        var beforeFITEpoch = sampleDocument()
        beforeFITEpoch.tracks[0].segments[0].points[0].timestamp = Date(timeIntervalSince1970: 100)
        do {
            _ = try RideFileExporter.encode(beforeFITEpoch, as: .fit)
            exportExpect(false, "FIT timestamp before epoch must fail")
        } catch RideFileExportError.timestampOutsideFITRange {
            // expected
        }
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
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            extensions: sensors
        )
        let second = GPXPoint(
            latitude: 48.831,
            longitude: 9.321,
            elevationMeters: 253,
            timestamp: Date(timeIntervalSince1970: 1_700_000_010)
        )
        let third = GPXPoint(
            latitude: 48.84,
            longitude: 9.33,
            timestamp: Date(timeIntervalSince1970: 1_700_000_020)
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

private struct FITTestMessage {
    let globalMessage: UInt16
    let fields: [UInt8: Data]

    func uint8(_ field: UInt8) -> UInt8? {
        guard let data = fields[field], data.count == 1,
              let value = data.first, value != 0xFF else { return nil }
        return value
    }

    func sint8(_ field: UInt8) -> Int8? {
        guard let value = uint8(field), value != 0x7F else { return nil }
        return Int8(bitPattern: value)
    }

    func uint16(_ field: UInt8) -> UInt16? {
        guard let data = fields[field], data.count == 2 else { return nil }
        let value = readUInt16ForFITTest(data, at: 0)
        return value == UInt16.max ? nil : value
    }

    func uint32(_ field: UInt8) -> UInt32? {
        guard let data = fields[field], data.count == 4 else { return nil }
        let value = readUInt32ForFITTest(data, at: 0)
        return value == UInt32.max ? nil : value
    }

    func sint32(_ field: UInt8) -> Int32? {
        guard let value = uint32(field), value != 0x7FFF_FFFF else { return nil }
        return Int32(bitPattern: value)
    }
}

private struct FITTestDefinition {
    let globalMessage: UInt16
    let fields: [(number: UInt8, size: Int)]
}

private enum FITTestError: Error {
    case malformed(String)
}

private func fitMessage(_ messages: [FITTestMessage], global: UInt16, index: Int) throws -> FITTestMessage {
    let matching = messages.filter { $0.globalMessage == global }
    guard matching.indices.contains(index) else {
        throw FITTestError.malformed("missing global message \(global) at index \(index)")
    }
    return matching[index]
}

private func decodeFITForTest(_ data: Data) throws -> [FITTestMessage] {
    guard data.count >= 16, data[0] == 14 else {
        throw FITTestError.malformed("header")
    }
    let dataSize = Int(readUInt32ForFITTest(data, at: 4))
    let dataStart = Int(data[0])
    let dataEnd = dataStart + dataSize
    guard dataEnd + 2 == data.count else {
        throw FITTestError.malformed("data length")
    }

    var cursor = dataStart
    var definitions: [UInt8: FITTestDefinition] = [:]
    var messages: [FITTestMessage] = []
    while cursor < dataEnd {
        let header = data[cursor]
        cursor += 1
        guard header & 0x80 == 0 else {
            throw FITTestError.malformed("compressed timestamps are not used by this encoder")
        }
        let localMessage = header & 0x0F
        if header & 0x40 != 0 {
            guard cursor + 5 <= dataEnd else { throw FITTestError.malformed("definition") }
            cursor += 1 // reserved
            let architecture = data[cursor]
            cursor += 1
            guard architecture == 0 else { throw FITTestError.malformed("big-endian definition") }
            let globalMessage = readUInt16ForFITTest(data, at: cursor)
            cursor += 2
            let fieldCount = Int(data[cursor])
            cursor += 1
            guard cursor + (fieldCount * 3) <= dataEnd else {
                throw FITTestError.malformed("definition fields")
            }
            var fields: [(number: UInt8, size: Int)] = []
            for _ in 0..<fieldCount {
                fields.append((number: data[cursor], size: Int(data[cursor + 1])))
                cursor += 3
            }
            definitions[localMessage] = FITTestDefinition(globalMessage: globalMessage, fields: fields)
        } else {
            guard let definition = definitions[localMessage] else {
                throw FITTestError.malformed("undefined local message \(localMessage)")
            }
            var values: [UInt8: Data] = [:]
            for field in definition.fields {
                guard cursor + field.size <= dataEnd else {
                    throw FITTestError.malformed("data field")
                }
                values[field.number] = Data(data[cursor..<(cursor + field.size)])
                cursor += field.size
            }
            messages.append(FITTestMessage(globalMessage: definition.globalMessage, fields: values))
        }
    }
    return messages
}

private func readUInt16ForFITTest<T: DataProtocol>(_ data: T, at offset: Int) -> UInt16 {
    let bytes = Array(data)
    return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
}

private func readUInt32ForFITTest<T: DataProtocol>(_ data: T, at offset: Int) -> UInt32 {
    let bytes = Array(data)
    return UInt32(bytes[offset])
        | (UInt32(bytes[offset + 1]) << 8)
        | (UInt32(bytes[offset + 2]) << 16)
        | (UInt32(bytes[offset + 3]) << 24)
}

private func fitTestCRC<T: DataProtocol>(_ data: T) -> UInt16 {
    let table: [UInt16] = [
        0x0000, 0xCC01, 0xD801, 0x1400,
        0xF001, 0x3C00, 0x2800, 0xE401,
        0xA001, 0x6C00, 0x7800, 0xB401,
        0x5000, 0x9C01, 0x8801, 0x4400
    ]
    var crc: UInt16 = 0
    for byte in data {
        var temporary = table[Int(crc & 0x000F)]
        crc = (crc >> 4) & 0x0FFF
        crc = crc ^ temporary ^ table[Int(UInt16(byte) & 0x000F)]
        temporary = table[Int(crc & 0x000F)]
        crc = (crc >> 4) & 0x0FFF
        crc = crc ^ temporary ^ table[Int((UInt16(byte) >> 4) & 0x000F)]
    }
    return crc
}
