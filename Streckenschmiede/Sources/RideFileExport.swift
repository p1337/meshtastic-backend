import Foundation

enum RideFileExportFormat: String, CaseIterable, Hashable {
    case tcx
    case csv
    case fit

    var title: String { rawValue.uppercased() }
    var fileExtension: String { rawValue }
}

enum RideFileExportError: LocalizedError {
    case noTrackPoints
    case invalidCoordinate
    case tooManyPoints
    case missingTimestamp
    case nonMonotonicTimestamp
    case timestampOutsideFITRange
    case fitValueOutOfRange
    case fileTooLarge

    var errorDescription: String? {
        switch self {
        case .noTrackPoints:
            "Die Fahrt enthält keine exportierbaren Streckenpunkte."
        case .invalidCoordinate:
            "Die Fahrt enthält eine ungültige Koordinate."
        case .tooManyPoints:
            "Die Fahrt enthält zu viele Punkte für einen sicheren Export."
        case .missingTimestamp:
            "TCX und FIT benötigen für jeden Streckenpunkt einen Zeitstempel."
        case .nonMonotonicTimestamp:
            "TCX und FIT können zeitlich rückwärts laufende Streckenpunkte nicht sicher exportieren."
        case .timestampOutsideFITRange:
            "Ein Zeitstempel liegt außerhalb des von FIT darstellbaren Bereichs."
        case .fitValueOutOfRange:
            "Die Fahrt ist für einen sicheren FIT-Export zu lang oder enthält einen nicht darstellbaren Wert."
        case .fileTooLarge:
            "Die Exportdatei ist größer als 50 MB."
        }
    }
}

enum RideFileExporter {
    static let maximumByteCount = 50 * 1_024 * 1_024
    static let maximumPointCount = 250_000

    static func encode(_ document: GPXDocument, as format: RideFileExportFormat) throws -> Data {
        let segments = try exportSegments(from: document)
        let data: Data
        switch format {
        case .tcx:
            data = try encodeTCX(segments: segments)
        case .csv:
            data = encodeCSV(segments: segments)
        case .fit:
            data = try FITActivityEncoder.encode(segments: segments)
        }
        guard data.count <= maximumByteCount else { throw RideFileExportError.fileTooLarge }
        return data
    }

    static func write(
        _ document: GPXDocument,
        as format: RideFileExportFormat,
        baseName: String,
        directory: URL = FileManager.default.temporaryDirectory
    ) throws -> URL {
        let safeBaseName = sanitizedBaseName(baseName)
        let exportDirectory = directory.appendingPathComponent("Streckenschmiede-Exporte", isDirectory: true)
        try FileManager.default.createDirectory(
            at: exportDirectory,
            withIntermediateDirectories: true
        )
        let url = exportDirectory
            .appendingPathComponent(safeBaseName)
            .appendingPathExtension(format.fileExtension)
        try encode(document, as: format).write(to: url, options: .atomic)
        return url
    }

    private static func exportSegments(from document: GPXDocument) throws -> [[GPXPoint]] {
        var segments = document.tracks.flatMap(\.segments).map(\.points).filter { !$0.isEmpty }
        if segments.isEmpty {
            segments = document.routes.map(\.points).filter { !$0.isEmpty }
        }
        guard !segments.isEmpty else { throw RideFileExportError.noTrackPoints }
        let points = segments.flatMap { $0 }
        guard points.count <= maximumPointCount else { throw RideFileExportError.tooManyPoints }
        guard points.allSatisfy({ point in
            point.latitude.isFinite && point.longitude.isFinite
                && (-90...90).contains(point.latitude)
                && (-180...180).contains(point.longitude)
        }) else {
            throw RideFileExportError.invalidCoordinate
        }
        return segments
    }

    private static func encodeTCX(segments: [[GPXPoint]]) throws -> Data {
        let points = segments.flatMap { $0 }
        guard let firstTime = points.first?.timestamp else { throw RideFileExportError.missingTimestamp }
        var previousTime: Date?
        for point in points {
            guard let timestamp = point.timestamp else { throw RideFileExportError.missingTimestamp }
            if let previousTime, timestamp < previousTime {
                throw RideFileExportError.nonMonotonicTimestamp
            }
            previousTime = timestamp
        }
        guard let lastTime = points.last?.timestamp else { throw RideFileExportError.missingTimestamp }

        var cumulativeDistance = 0.0
        var maximumSpeed = 0.0
        var trackXML = ""
        for segment in segments {
            trackXML += "<Track>"
            var previousPoint: GPXPoint?
            for point in segment {
                if let previousPoint {
                    cumulativeDistance += haversineDistance(from: previousPoint, to: point)
                }
                if let speed = point.extensions.speedMetersPerSecond,
                   speed.isFinite, speed >= 0, speed <= 100 {
                    maximumSpeed = max(maximumSpeed, speed)
                }
                trackXML += tcxTrackpoint(point, distanceMeters: cumulativeDistance)
                previousPoint = point
            }
            trackXML += "</Track>"
        }

        let totalSeconds = max(0, lastTime.timeIntervalSince(firstTime))
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        xml += "<TrainingCenterDatabase xmlns=\"http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2\""
        xml += " xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\""
        xml += " xmlns:ns3=\"http://www.garmin.com/xmlschemas/ActivityExtension/v2\""
        xml += " xsi:schemaLocation=\"http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2 http://www.garmin.com/xmlschemas/TrainingCenterDatabasev2.xsd\">"
        xml += "<Activities><Activity Sport=\"Biking\"><Id>\(timestamp(firstTime))</Id>"
        xml += "<Lap StartTime=\"\(timestamp(firstTime))\">"
        xml += "<TotalTimeSeconds>\(decimal(totalSeconds, places: 3))</TotalTimeSeconds>"
        xml += "<DistanceMeters>\(decimal(cumulativeDistance, places: 3))</DistanceMeters>"
        if maximumSpeed > 0 {
            xml += "<MaximumSpeed>\(decimal(maximumSpeed, places: 3))</MaximumSpeed>"
        }
        // ActivityLap_t requires Calories even when the source contains no
        // energy samples. Zero is the TCX schema's neutral placeholder; it is
        // not promoted back into Streckenschmiede's ride metrics.
        xml += "<Calories>0</Calories><Intensity>Active</Intensity>"
        xml += "<TriggerMethod>Manual</TriggerMethod>\(trackXML)"
        xml += "<Notes>Kalorien nicht aufgezeichnet</Notes>"
        xml += "</Lap><Creator xsi:type=\"Device_t\"><Name>Streckenschmiede</Name>"
        xml += "<UnitId>0</UnitId><ProductID>0</ProductID><Version>"
        xml += "<VersionMajor>1</VersionMajor><VersionMinor>0</VersionMinor>"
        xml += "<BuildMajor>0</BuildMajor><BuildMinor>0</BuildMinor>"
        xml += "</Version></Creator></Activity></Activities>"
        xml += "<Author xsi:type=\"Application_t\"><Name>Streckenschmiede</Name>"
        xml += "<Build><Version><VersionMajor>1</VersionMajor><VersionMinor>0</VersionMinor>"
        xml += "<BuildMajor>0</BuildMajor><BuildMinor>0</BuildMinor></Version></Build>"
        xml += "<LangID>DE</LangID><PartNumber>000-00000-00</PartNumber></Author>"
        xml += "</TrainingCenterDatabase>"
        return Data(xml.utf8)
    }

    private static func tcxTrackpoint(_ point: GPXPoint, distanceMeters: Double) -> String {
        guard let pointTime = point.timestamp else { return "" }
        var xml = "<Trackpoint><Time>\(timestamp(pointTime))</Time>"
        xml += "<Position><LatitudeDegrees>\(decimal(point.latitude, places: 8))</LatitudeDegrees>"
        xml += "<LongitudeDegrees>\(decimal(point.longitude, places: 8))</LongitudeDegrees></Position>"
        if let elevation = point.elevationMeters, elevation.isFinite {
            xml += "<AltitudeMeters>\(decimal(elevation, places: 3))</AltitudeMeters>"
        }
        xml += "<DistanceMeters>\(decimal(distanceMeters, places: 3))</DistanceMeters>"
        if let heartRate = point.extensions.heartRateBpm, (1...255).contains(heartRate) {
            xml += "<HeartRateBpm><Value>\(heartRate)</Value></HeartRateBpm>"
        }
        if let cadence = point.extensions.cadenceRpm, (0...255).contains(cadence) {
            xml += "<Cadence>\(cadence)</Cadence>"
        }
        let speed = point.extensions.speedMetersPerSecond
        let power = point.extensions.powerWatts
        let validSpeed = speed.map { $0.isFinite && $0 >= 0 && $0 <= 100 } ?? false
        let validPower = power.map { (0...5_000).contains($0) } ?? false
        if validSpeed || validPower {
            xml += "<Extensions><ns3:TPX>"
            if let speed, speed.isFinite, speed >= 0, speed <= 100 {
                xml += "<ns3:Speed>\(decimal(speed, places: 3))</ns3:Speed>"
            }
            if let power, (0...5_000).contains(power) {
                xml += "<ns3:Watts>\(power)</ns3:Watts>"
            }
            xml += "</ns3:TPX></Extensions>"
        }
        xml += "</Trackpoint>"
        return xml
    }

    private static func encodeCSV(segments: [[GPXPoint]]) -> Data {
        var rows = [
            "segment_index,point_index,time_utc,latitude,longitude,elevation_m,speed_m_s,heart_rate_bpm,cadence_rpm,power_w,temperature_c"
        ]
        for (segmentIndex, segment) in segments.enumerated() {
            for (pointIndex, point) in segment.enumerated() {
                let time = point.timestamp.map(timestamp) ?? ""
                let elevation = finite(point.elevationMeters).map { decimal($0, places: 3) } ?? ""
                let speed = finite(point.extensions.speedMetersPerSecond)
                    .map { decimal($0, places: 3) } ?? ""
                let heartRate = point.extensions.heartRateBpm.map { String($0) } ?? ""
                let cadence = point.extensions.cadenceRpm.map { String($0) } ?? ""
                let power = point.extensions.powerWatts.map { String($0) } ?? ""
                let temperature = finite(point.extensions.temperatureCelsius)
                    .map { decimal($0, places: 2) } ?? ""
                let fields: [String] = [
                    String(segmentIndex + 1), String(pointIndex + 1), time,
                    decimal(point.latitude, places: 8), decimal(point.longitude, places: 8),
                    elevation, speed, heartRate, cadence, power, temperature
                ]
                rows.append(fields.map(csvField).joined(separator: ","))
            }
        }
        return Data((rows.joined(separator: "\r\n") + "\r\n").utf8)
    }

    private static func sanitizedBaseName(_ value: String) -> String {
        let base = URL(fileURLWithPath: value).deletingPathExtension().lastPathComponent
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let normalized = base.unicodeScalars.map { allowed.contains($0) ? String($0) : "-" }.joined()
        let result = normalized.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return result.isEmpty ? "Streckenschmiede-Fahrt" : String(result.prefix(100))
    }

    private static func csvField(_ value: String) -> String {
        guard value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") else {
            return value
        }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private static func finite(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return value
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func decimal(_ value: Double, places: Int) -> String {
        var result = String(
            format: "%.*f",
            locale: Locale(identifier: "en_US_POSIX"),
            places,
            value
        )
        while result.contains("."), result.last == "0" { result.removeLast() }
        if result.last == "." { result.removeLast() }
        return result == "-0" ? "0" : result
    }

    private static func haversineDistance(from lhs: GPXPoint, to rhs: GPXPoint) -> Double {
        let radius = 6_371_000.0
        let lhsLatitude = lhs.latitude * .pi / 180
        let rhsLatitude = rhs.latitude * .pi / 180
        let deltaLatitude = (rhs.latitude - lhs.latitude) * .pi / 180
        let deltaLongitude = (rhs.longitude - lhs.longitude) * .pi / 180
        let a = sin(deltaLatitude / 2) * sin(deltaLatitude / 2)
            + cos(lhsLatitude) * cos(rhsLatitude)
            * sin(deltaLongitude / 2) * sin(deltaLongitude / 2)
        return radius * 2 * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }
}

// Minimaler, bewusst abgeschlossener FIT-Activity-Encoder nach dem offiziellen
// Garmin-FIT-Protokoll. Er verwendet ausschließlich Standardfelder und hält
// das GPX-Dokument als einzige Rohdatenquelle. Die CI dekodiert jede
// Referenzdatei zusätzlich mit Garmins offiziellem FIT JavaScript SDK.
private enum FITActivityEncoder {
    private static let fitEpochFromUnix = 631_065_600.0
    private static let profileVersion: UInt16 = 21_217

    private enum BaseType: UInt8 {
        case enumeration = 0x00
        case sint8 = 0x01
        case uint8 = 0x02
        case uint16 = 0x84
        case sint32 = 0x85
        case uint32 = 0x86
    }

    private struct FieldDefinition {
        let number: UInt8
        let size: UInt8
        let baseType: BaseType
    }

    private struct TimedPoint {
        let point: GPXPoint
        let timestamp: UInt32
    }

    private struct TimedSegment {
        let points: [TimedPoint]
        let distanceMeters: Double
        let elapsedSeconds: Double
    }

    static func encode(segments: [[GPXPoint]]) throws -> Data {
        let timedSegments = try prepare(segments: segments)
        guard let first = timedSegments.first?.points.first,
              let last = timedSegments.last?.points.last else {
            throw RideFileExportError.noTrackPoints
        }

        var records = Data()
        appendDefinition(
            to: &records,
            local: 0,
            global: 0,
            fields: [
                .init(number: 0, size: 1, baseType: .enumeration),
                .init(number: 1, size: 2, baseType: .uint16),
                .init(number: 2, size: 2, baseType: .uint16),
                .init(number: 4, size: 4, baseType: .uint32)
            ]
        )
        appendDefinition(
            to: &records,
            local: 1,
            global: 21,
            fields: [
                .init(number: 0, size: 1, baseType: .enumeration),
                .init(number: 1, size: 1, baseType: .enumeration),
                .init(number: 253, size: 4, baseType: .uint32)
            ]
        )
        appendDefinition(
            to: &records,
            local: 2,
            global: 20,
            fields: [
                .init(number: 0, size: 4, baseType: .sint32),
                .init(number: 1, size: 4, baseType: .sint32),
                .init(number: 3, size: 1, baseType: .uint8),
                .init(number: 4, size: 1, baseType: .uint8),
                .init(number: 5, size: 4, baseType: .uint32),
                .init(number: 7, size: 2, baseType: .uint16),
                .init(number: 13, size: 1, baseType: .sint8),
                .init(number: 73, size: 4, baseType: .uint32),
                .init(number: 78, size: 4, baseType: .uint32),
                .init(number: 253, size: 4, baseType: .uint32)
            ]
        )
        appendDefinition(
            to: &records,
            local: 3,
            global: 19,
            fields: [
                .init(number: 2, size: 4, baseType: .uint32),
                .init(number: 7, size: 4, baseType: .uint32),
                .init(number: 8, size: 4, baseType: .uint32),
                .init(number: 9, size: 4, baseType: .uint32),
                .init(number: 253, size: 4, baseType: .uint32),
                .init(number: 254, size: 2, baseType: .uint16)
            ]
        )
        appendDefinition(
            to: &records,
            local: 4,
            global: 18,
            fields: [
                .init(number: 2, size: 4, baseType: .uint32),
                .init(number: 5, size: 1, baseType: .enumeration),
                .init(number: 6, size: 1, baseType: .enumeration),
                .init(number: 7, size: 4, baseType: .uint32),
                .init(number: 8, size: 4, baseType: .uint32),
                .init(number: 9, size: 4, baseType: .uint32),
                .init(number: 25, size: 2, baseType: .uint16),
                .init(number: 26, size: 2, baseType: .uint16),
                .init(number: 253, size: 4, baseType: .uint32),
                .init(number: 254, size: 2, baseType: .uint16)
            ]
        )
        appendDefinition(
            to: &records,
            local: 5,
            global: 34,
            fields: [
                .init(number: 0, size: 4, baseType: .uint32),
                .init(number: 1, size: 2, baseType: .uint16),
                .init(number: 5, size: 4, baseType: .uint32),
                .init(number: 253, size: 4, baseType: .uint32)
            ]
        )

        // File ID: Activity, manufacturer "development", product 0.
        records.append(0)
        records.append(4)
        records.appendLE(UInt16(255))
        records.appendLE(UInt16(0))
        records.appendLE(first.timestamp)

        var cumulativeDistance = 0.0
        for (segmentIndex, segment) in timedSegments.enumerated() {
            guard let segmentFirst = segment.points.first,
                  let segmentLast = segment.points.last else { continue }

            appendEvent(to: &records, timestamp: segmentFirst.timestamp, type: 0)
            var previousPoint: GPXPoint?
            for timedPoint in segment.points {
                if let previousPoint {
                    cumulativeDistance += haversineDistance(from: previousPoint, to: timedPoint.point)
                }
                try appendRecord(
                    to: &records,
                    timedPoint: timedPoint,
                    distanceMeters: cumulativeDistance
                )
                previousPoint = timedPoint.point
            }
            appendEvent(to: &records, timestamp: segmentLast.timestamp, type: 4)
            try appendLap(
                to: &records,
                segment: segment,
                index: segmentIndex
            )
        }

        let totalElapsed = Double(last.timestamp - first.timestamp)
        let totalTimer = timedSegments.reduce(0) { $0 + $1.elapsedSeconds }
        try appendSession(
            to: &records,
            start: first.timestamp,
            end: last.timestamp,
            elapsedSeconds: totalElapsed,
            timerSeconds: totalTimer,
            distanceMeters: cumulativeDistance,
            lapCount: timedSegments.count
        )
        try appendActivity(
            to: &records,
            end: last.timestamp,
            endDate: last.point.timestamp,
            timerSeconds: totalTimer
        )

        guard records.count <= Int(UInt32.max) else { throw RideFileExportError.fileTooLarge }
        var header = Data()
        header.append(14)
        header.append(0x20)
        header.appendLE(profileVersion)
        header.appendLE(UInt32(records.count))
        header.append(contentsOf: [0x2E, 0x46, 0x49, 0x54])
        header.appendLE(crc16(header))

        var file = header
        file.append(records)
        file.appendLE(crc16(file))
        return file
    }

    private static func prepare(segments: [[GPXPoint]]) throws -> [TimedSegment] {
        var previousDate: Date?
        var prepared: [TimedSegment] = []
        for segment in segments {
            var timedPoints: [TimedPoint] = []
            var segmentDistance = 0.0
            var previousPoint: GPXPoint?
            for point in segment {
                guard let date = point.timestamp else { throw RideFileExportError.missingTimestamp }
                if let previousDate, date < previousDate {
                    throw RideFileExportError.nonMonotonicTimestamp
                }
                let fitSeconds = floor(date.timeIntervalSince1970 - fitEpochFromUnix)
                guard fitSeconds >= 0, fitSeconds < Double(UInt32.max) else {
                    throw RideFileExportError.timestampOutsideFITRange
                }
                if let previousPoint {
                    segmentDistance += haversineDistance(from: previousPoint, to: point)
                }
                timedPoints.append(TimedPoint(point: point, timestamp: UInt32(fitSeconds)))
                previousDate = date
                previousPoint = point
            }
            guard let first = timedPoints.first, let last = timedPoints.last else { continue }
            prepared.append(TimedSegment(
                points: timedPoints,
                distanceMeters: segmentDistance,
                elapsedSeconds: Double(last.timestamp - first.timestamp)
            ))
        }
        return prepared
    }

    private static func appendDefinition(
        to data: inout Data,
        local: UInt8,
        global: UInt16,
        fields: [FieldDefinition]
    ) {
        data.append(0x40 | (local & 0x0F))
        data.append(0)
        data.append(0)
        data.appendLE(global)
        data.append(UInt8(fields.count))
        for field in fields {
            data.append(field.number)
            data.append(field.size)
            data.append(field.baseType.rawValue)
        }
    }

    private static func appendEvent(to data: inout Data, timestamp: UInt32, type: UInt8) {
        data.append(1)
        data.append(0) // Event.timer
        data.append(type) // start = 0, stopAll = 4
        data.appendLE(timestamp)
    }

    private static func appendRecord(
        to data: inout Data,
        timedPoint: TimedPoint,
        distanceMeters: Double
    ) throws {
        let point = timedPoint.point
        data.append(2)
        data.appendLE(semicircles(point.latitude))
        data.appendLE(semicircles(point.longitude))
        data.append(validUInt8(point.extensions.heartRateBpm, range: 1...254) ?? 0xFF)
        data.append(validUInt8(point.extensions.cadenceRpm, range: 0...254) ?? 0xFF)
        data.appendLE(try scaledUInt32(distanceMeters, scale: 100))
        data.appendLE(validUInt16(point.extensions.powerWatts, range: 0...65_534) ?? 0xFFFF)
        data.append(validTemperature(point.extensions.temperatureCelsius))
        data.appendLE(scaledOptionalUInt32(
            point.extensions.speedMetersPerSecond,
            scale: 1_000,
            allowed: 0...100
        ))
        data.appendLE(scaledOptionalUInt32(
            point.elevationMeters.map { $0 + 500 },
            scale: 5,
            allowed: 0...858_993_458
        ))
        data.appendLE(timedPoint.timestamp)
    }

    private static func appendLap(
        to data: inout Data,
        segment: TimedSegment,
        index: Int
    ) throws {
        guard let first = segment.points.first, let last = segment.points.last,
              index <= Int(UInt16.max) else {
            throw RideFileExportError.fitValueOutOfRange
        }
        data.append(3)
        data.appendLE(first.timestamp)
        data.appendLE(try scaledUInt32(segment.elapsedSeconds, scale: 1_000))
        data.appendLE(try scaledUInt32(segment.elapsedSeconds, scale: 1_000))
        data.appendLE(try scaledUInt32(segment.distanceMeters, scale: 100))
        data.appendLE(last.timestamp)
        data.appendLE(UInt16(index))
    }

    private static func appendSession(
        to data: inout Data,
        start: UInt32,
        end: UInt32,
        elapsedSeconds: Double,
        timerSeconds: Double,
        distanceMeters: Double,
        lapCount: Int
    ) throws {
        guard lapCount <= Int(UInt16.max) else { throw RideFileExportError.fitValueOutOfRange }
        data.append(4)
        data.appendLE(start)
        data.append(2) // Sport.cycling
        data.append(0) // SubSport.generic
        data.appendLE(try scaledUInt32(elapsedSeconds, scale: 1_000))
        data.appendLE(try scaledUInt32(timerSeconds, scale: 1_000))
        data.appendLE(try scaledUInt32(distanceMeters, scale: 100))
        data.appendLE(UInt16(0))
        data.appendLE(UInt16(lapCount))
        data.appendLE(end)
        data.appendLE(UInt16(0))
    }

    private static func appendActivity(
        to data: inout Data,
        end: UInt32,
        endDate: Date?,
        timerSeconds: Double
    ) throws {
        data.append(5)
        data.appendLE(try scaledUInt32(timerSeconds, scale: 1_000))
        data.appendLE(UInt16(1))
        let offset = endDate.map { TimeZone.current.secondsFromGMT(for: $0) } ?? 0
        let local = Int64(end) + Int64(offset)
        guard local >= 0, local < Int64(UInt32.max) else {
            throw RideFileExportError.fitValueOutOfRange
        }
        data.appendLE(UInt32(local))
        data.appendLE(end)
    }

    private static func semicircles(_ degrees: Double) -> Int32 {
        let scaled = (degrees * 2_147_483_648.0 / 180.0).rounded()
        if scaled >= 2_147_483_648.0 { return Int32.min }
        return Int32(scaled)
    }

    private static func validUInt8(_ value: Int?, range: ClosedRange<Int>) -> UInt8? {
        guard let value, range.contains(value) else { return nil }
        return UInt8(value)
    }

    private static func validUInt16(_ value: Int?, range: ClosedRange<Int>) -> UInt16? {
        guard let value, range.contains(value) else { return nil }
        return UInt16(value)
    }

    private static func validTemperature(_ value: Double?) -> UInt8 {
        guard let value, value.isFinite else { return UInt8(bitPattern: Int8(127)) }
        let rounded = value.rounded()
        guard rounded >= -128, rounded <= 126 else { return UInt8(bitPattern: Int8(127)) }
        return UInt8(bitPattern: Int8(rounded))
    }

    private static func scaledOptionalUInt32(
        _ value: Double?,
        scale: Double,
        allowed: ClosedRange<Double>
    ) -> UInt32 {
        guard let value, value.isFinite, allowed.contains(value) else { return UInt32.max }
        let scaled = (value * scale).rounded()
        guard scaled >= 0, scaled < Double(UInt32.max) else { return UInt32.max }
        return UInt32(scaled)
    }

    private static func scaledUInt32(_ value: Double, scale: Double) throws -> UInt32 {
        guard value.isFinite, value >= 0 else { throw RideFileExportError.fitValueOutOfRange }
        let scaled = (value * scale).rounded()
        guard scaled >= 0, scaled < Double(UInt32.max) else {
            throw RideFileExportError.fitValueOutOfRange
        }
        return UInt32(scaled)
    }

    private static func crc16(_ data: Data) -> UInt16 {
        let table: [UInt16] = [
            0x0000, 0xCC01, 0xD801, 0x1400,
            0xF001, 0x3C00, 0x2800, 0xE401,
            0xA001, 0x6C00, 0x7800, 0xB401,
            0x5000, 0x9C01, 0x8801, 0x4400
        ]
        var crc: UInt16 = 0
        for byte in data {
            var temporary = table[Int(crc & 0xF)]
            crc = (crc >> 4) ^ temporary ^ table[Int(byte & 0xF)]
            temporary = table[Int(crc & 0xF)]
            crc = (crc >> 4) ^ temporary ^ table[Int((byte >> 4) & 0xF)]
        }
        return crc
    }

    private static func haversineDistance(from lhs: GPXPoint, to rhs: GPXPoint) -> Double {
        let radius = 6_371_000.0
        let lhsLatitude = lhs.latitude * .pi / 180
        let rhsLatitude = rhs.latitude * .pi / 180
        let deltaLatitude = (rhs.latitude - lhs.latitude) * .pi / 180
        let deltaLongitude = (rhs.longitude - lhs.longitude) * .pi / 180
        let value = sin(deltaLatitude / 2) * sin(deltaLatitude / 2)
            + cos(lhsLatitude) * cos(rhsLatitude)
            * sin(deltaLongitude / 2) * sin(deltaLongitude / 2)
        return radius * 2 * atan2(sqrt(value), sqrt(max(0, 1 - value)))
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
    }

    mutating func appendLE(_ value: UInt32) {
        append(UInt8(truncatingIfNeeded: value))
        append(UInt8(truncatingIfNeeded: value >> 8))
        append(UInt8(truncatingIfNeeded: value >> 16))
        append(UInt8(truncatingIfNeeded: value >> 24))
    }

    mutating func appendLE(_ value: Int32) {
        appendLE(UInt32(bitPattern: value))
    }
}
