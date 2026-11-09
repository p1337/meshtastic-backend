import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

enum RideFileImportError: LocalizedError {
    case fileTooLarge
    case unsupportedFormat
    case malformedTCX
    case invalidTCXRoot
    case malformedCSV
    case invalidCSVHeader
    case invalidCSVValue(String)
    case invalidCoordinate
    case noRoutePoints
    case tooManyPoints

    var errorDescription: String? {
        switch self {
        case .fileTooLarge:
            "Die Importdatei ist größer als 50 MB."
        case .unsupportedFormat:
            "Unterstützt werden GPX-, TCX- und Streckenschmiede-CSV-Dateien."
        case .malformedTCX:
            "TCX-Datei enthält ungültiges XML."
        case .invalidTCXRoot:
            "Die Auswahl ist keine TCX-Datei."
        case .malformedCSV:
            "CSV-Datei ist nicht korrekt aufgebaut."
        case .invalidCSVHeader:
            "CSV verwendet nicht das dokumentierte Streckenschmiede-Spaltenformat."
        case .invalidCSVValue(let field):
            "CSV enthält einen ungültigen Wert in \(field)."
        case .invalidCoordinate:
            "Die Importdatei enthält eine ungültige Koordinate."
        case .noRoutePoints:
            "Die Importdatei enthält keine gültigen Streckenpunkte."
        case .tooManyPoints:
            "Die Importdatei enthält mehr als 250.000 Streckenpunkte."
        }
    }
}

enum RideFileImporter {
    static let maximumByteCount = 50 * 1_024 * 1_024
    static let maximumPointCount = 250_000

    static func decode(_ data: Data, fileExtension: String) throws -> GPXDocument {
        guard data.count <= maximumByteCount else { throw RideFileImportError.fileTooLarge }
        switch fileExtension.lowercased() {
        case "gpx":
            return try GPXCodec.parse(data: data)
        case "tcx":
            return try decodeTCX(data)
        case "csv":
            return try decodeCSV(data)
        case "xml":
            if looksLikeTCX(data) { return try decodeTCX(data) }
            return try GPXCodec.parse(data: data)
        default:
            throw RideFileImportError.unsupportedFormat
        }
    }

    private static func looksLikeTCX(_ data: Data) -> Bool {
        let prefix = data.prefix(8_192)
        guard let text = String(data: prefix, encoding: .utf8) else { return false }
        return text.localizedCaseInsensitiveContains("TrainingCenterDatabase")
    }

    private static func decodeTCX(_ data: Data) throws -> GPXDocument {
        let delegate = TCXImportParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), delegate.failure == nil else {
            throw delegate.failure ?? RideFileImportError.malformedTCX
        }
        guard delegate.sawRoot else { throw RideFileImportError.invalidTCXRoot }
        guard !delegate.segments.isEmpty else { throw RideFileImportError.noRoutePoints }
        return GPXDocument(
            version: "1.1",
            creator: "TCX-Import",
            waypoints: [],
            routes: [],
            tracks: [GPXTrack(
                name: delegate.primaryName,
                detail: nil,
                segments: delegate.segments
            )]
        )
    }

    private static let csvHeader = [
        "segment_index", "point_index", "time_utc", "latitude", "longitude",
        "elevation_m", "speed_m_s", "heart_rate_bpm", "cadence_rpm", "power_w",
        "temperature_c"
    ]

    private static func decodeCSV(_ data: Data) throws -> GPXDocument {
        guard var text = String(data: data, encoding: .utf8) else {
            throw RideFileImportError.malformedCSV
        }
        if text.unicodeScalars.first?.value == 0xFEFF { text.removeFirst() }
        // Swift treats CRLF as one extended grapheme cluster. Normalize line
        // endings before the Character-based RFC-4180 scanner so exported
        // Windows-style rows are recognized deterministically.
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let rows = try csvRows(text)
        guard let header = rows.first, header == csvHeader else {
            throw RideFileImportError.invalidCSVHeader
        }

        var segments: [GPXTrackSegment] = []
        var currentSegmentIndex = 0
        var previousPointIndex = 0
        var currentPoints: [GPXPoint] = []
        var importedPointCount = 0

        for fields in rows.dropFirst() where !fields.allSatisfy({ $0.isEmpty }) {
            guard fields.count == csvHeader.count else { throw RideFileImportError.malformedCSV }
            guard let segmentIndex = positiveInteger(fields[0]),
                  let pointIndex = positiveInteger(fields[1]) else {
                throw RideFileImportError.invalidCSVValue("segment_index/point_index")
            }
            if segmentIndex != currentSegmentIndex {
                guard segmentIndex > currentSegmentIndex else {
                    throw RideFileImportError.invalidCSVValue("segment_index")
                }
                if !currentPoints.isEmpty {
                    segments.append(GPXTrackSegment(points: currentPoints))
                }
                currentSegmentIndex = segmentIndex
                previousPointIndex = 0
                currentPoints = []
            }
            guard pointIndex > previousPointIndex else {
                throw RideFileImportError.invalidCSVValue("point_index")
            }
            previousPointIndex = pointIndex

            let latitude = try requiredDouble(fields[3], field: "latitude")
            let longitude = try requiredDouble(fields[4], field: "longitude")
            guard (-90...90).contains(latitude), (-180...180).contains(longitude) else {
                throw RideFileImportError.invalidCoordinate
            }
            var point = GPXPoint(latitude: latitude, longitude: longitude)
            point.timestamp = try optionalTimestamp(fields[2], field: "time_utc")
            point.elevationMeters = try optionalDouble(fields[5], field: "elevation_m")
            point.extensions.speedMetersPerSecond = try optionalBoundedDouble(
                fields[6], field: "speed_m_s", range: 0...100
            )
            point.extensions.heartRateBpm = try optionalBoundedInteger(
                fields[7], field: "heart_rate_bpm", range: 1...255
            )
            point.extensions.cadenceRpm = try optionalBoundedInteger(
                fields[8], field: "cadence_rpm", range: 0...255
            )
            point.extensions.powerWatts = try optionalBoundedInteger(
                fields[9], field: "power_w", range: 0...5_000
            )
            point.extensions.temperatureCelsius = try optionalBoundedDouble(
                fields[10], field: "temperature_c", range: -100...100
            )
            currentPoints.append(point)
            importedPointCount += 1
            guard importedPointCount <= maximumPointCount else {
                throw RideFileImportError.tooManyPoints
            }
        }
        if !currentPoints.isEmpty { segments.append(GPXTrackSegment(points: currentPoints)) }
        guard !segments.isEmpty else { throw RideFileImportError.noRoutePoints }
        return GPXDocument(
            version: "1.1",
            creator: "Streckenschmiede-CSV-Import",
            waypoints: [],
            routes: [],
            tracks: [GPXTrack(name: nil, detail: nil, segments: segments)]
        )
    }

    private static func csvRows(_ text: String) throws -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if quoted {
                if character == "\"" {
                    let next = text.index(after: index)
                    if next < text.endIndex, text[next] == "\"" {
                        field.append("\"")
                        index = next
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(character)
                }
            } else {
                switch character {
                case "\"" where field.isEmpty:
                    quoted = true
                case ",":
                    row.append(field)
                    field = ""
                case "\n":
                    if field.last == "\r" { field.removeLast() }
                    row.append(field)
                    rows.append(row)
                    field = ""
                    row = []
                    guard rows.count <= maximumPointCount + 2 else {
                        throw RideFileImportError.tooManyPoints
                    }
                default:
                    field.append(character)
                }
            }
            guard field.utf8.count <= 4_096 else { throw RideFileImportError.malformedCSV }
            index = text.index(after: index)
        }
        guard !quoted else { throw RideFileImportError.malformedCSV }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    private static func positiveInteger(_ value: String) -> Int? {
        guard let number = Int(value), number > 0 else { return nil }
        return number
    }

    private static func requiredDouble(_ value: String, field: String) throws -> Double {
        guard let number = Double(value), number.isFinite else {
            throw RideFileImportError.invalidCSVValue(field)
        }
        return number
    }

    private static func optionalDouble(_ value: String, field: String) throws -> Double? {
        guard !value.isEmpty else { return nil }
        guard let number = Double(value), number.isFinite else {
            throw RideFileImportError.invalidCSVValue(field)
        }
        return number
    }

    private static func optionalBoundedDouble(
        _ value: String,
        field: String,
        range: ClosedRange<Double>
    ) throws -> Double? {
        guard let number = try optionalDouble(value, field: field) else { return nil }
        guard range.contains(number) else { throw RideFileImportError.invalidCSVValue(field) }
        return number
    }

    private static func optionalBoundedInteger(
        _ value: String,
        field: String,
        range: ClosedRange<Int>
    ) throws -> Int? {
        guard !value.isEmpty else { return nil }
        guard let number = Int(value), range.contains(number) else {
            throw RideFileImportError.invalidCSVValue(field)
        }
        return number
    }

    private static func optionalTimestamp(_ value: String, field: String) throws -> Date? {
        guard !value.isEmpty else { return nil }
        guard let date = parseTimestamp(value) else {
            throw RideFileImportError.invalidCSVValue(field)
        }
        return date
    }

    fileprivate static func parseTimestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }
}

private final class TCXImportParserDelegate: NSObject, XMLParserDelegate {
    var sawRoot = false
    var primaryName: String?
    var segments: [GPXTrackSegment] = []
    var failure: RideFileImportError?

    private var stack: [String] = []
    private var text = ""
    private var currentPoints: [GPXPoint]?
    private var currentPoint: GPXPoint?
    private var latitude: Double?
    private var longitude: Double?
    private var trackpointCount = 0

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = localName(elementName)
        stack.append(name)
        text = ""
        if name == "trainingcenterdatabase", stack.count == 1 {
            sawRoot = true
        } else if name == "track" {
            currentPoints = []
        } else if name == "trackpoint" {
            trackpointCount += 1
            guard trackpointCount <= RideFileImporter.maximumPointCount else {
                failure = .tooManyPoints
                parser.abortParsing()
                return
            }
            currentPoint = GPXPoint(latitude: 0, longitude: 0)
            latitude = nil
            longitude = nil
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if text.utf8.count < 4_096 { text += String(string.prefix(4_096 - text.utf8.count)) }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = localName(elementName)
        let parent = stack.dropLast().last
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if currentPoint != nil { applyPointValue(name, parent: parent, value: value) }
        if primaryName == nil, !value.isEmpty {
            if name == "id", parent == "activity" { primaryName = String(value.prefix(200)) }
            if name == "name", parent == "course" { primaryName = String(value.prefix(200)) }
        }

        if name == "trackpoint" {
            if var point = currentPoint,
               let latitude, let longitude,
               latitude.isFinite, longitude.isFinite,
               (-90...90).contains(latitude), (-180...180).contains(longitude) {
                point = GPXPoint(
                    latitude: latitude,
                    longitude: longitude,
                    elevationMeters: point.elevationMeters,
                    timestamp: point.timestamp,
                    name: point.name,
                    detail: point.detail,
                    symbol: point.symbol,
                    type: point.type,
                    extensions: point.extensions
                )
                currentPoints?.append(point)
            }
            currentPoint = nil
            self.latitude = nil
            self.longitude = nil
        } else if name == "track" {
            if let currentPoints, !currentPoints.isEmpty {
                segments.append(GPXTrackSegment(points: currentPoints))
            }
            currentPoints = nil
        }
        if !stack.isEmpty { stack.removeLast() }
        text = ""
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        if failure == nil { failure = .malformedTCX }
    }

    private func applyPointValue(_ name: String, parent: String?, value: String) {
        guard !value.isEmpty else { return }
        switch name {
        case "time" where parent == "trackpoint":
            currentPoint?.timestamp = RideFileImporter.parseTimestamp(value)
        case "latitudedegrees" where parent == "position":
            latitude = Double(value)
        case "longitudedegrees" where parent == "position":
            longitude = Double(value)
        case "altitudemeters" where parent == "trackpoint":
            if let number = Double(value), number.isFinite { currentPoint?.elevationMeters = number }
        case "value" where parent == "heartratebpm":
            if let number = Int(value), (1...255).contains(number) {
                currentPoint?.extensions.heartRateBpm = number
            }
        case "cadence" where parent == "trackpoint":
            if let number = Int(value), (0...255).contains(number) {
                currentPoint?.extensions.cadenceRpm = number
            }
        case "speed" where parent == "tpx":
            if let number = Double(value), number.isFinite, (0...100).contains(number) {
                currentPoint?.extensions.speedMetersPerSecond = number
            }
        case "watts" where parent == "tpx":
            if let number = Int(value), (0...5_000).contains(number) {
                currentPoint?.extensions.powerWatts = number
            }
        default:
            break
        }
    }

    private func localName(_ value: String) -> String {
        (value.split(separator: ":").last.map(String.init) ?? value).lowercased()
    }
}
