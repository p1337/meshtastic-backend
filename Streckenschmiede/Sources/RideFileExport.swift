import Foundation

enum RideFileExportFormat: String, CaseIterable, Hashable {
    case tcx
    case csv

    var title: String { rawValue.uppercased() }
    var fileExtension: String { rawValue }
}

enum RideFileExportError: LocalizedError {
    case noTrackPoints
    case invalidCoordinate
    case tooManyPoints
    case missingTimestamp
    case nonMonotonicTimestamp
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
            "TCX benötigt für jeden Streckenpunkt einen Zeitstempel."
        case .nonMonotonicTimestamp:
            "TCX kann zeitlich rückwärts laufende Streckenpunkte nicht sicher exportieren."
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
