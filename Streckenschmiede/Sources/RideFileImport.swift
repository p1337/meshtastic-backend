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
    case malformedFIT
    case invalidFITChecksum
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
            "Unterstützt werden GPX-, TCX-, FIT- und Streckenschmiede-CSV-Dateien."
        case .malformedTCX:
            "TCX-Datei enthält ungültiges XML."
        case .invalidTCXRoot:
            "Die Auswahl ist keine TCX-Datei."
        case .malformedCSV:
            "CSV-Datei ist nicht korrekt aufgebaut."
        case .malformedFIT:
            "FIT-Datei ist nicht korrekt aufgebaut oder enthält keine lesbare Activity."
        case .invalidFITChecksum:
            "FIT-Datei ist beschädigt (Prüfsumme stimmt nicht)."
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
        case "fit":
            return try FITActivityDecoder.decode(data)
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

// Geschlossener FIT-Activity-Decoder nach dem offiziellen Garmin-FIT-Protokoll.
// Unbekannte Nachrichten und Developer-Felder werden anhand ihrer Definition
// sicher übersprungen; importiert werden ausschließlich standardisierte
// Record-Felder, die ohne Herstellerprofil eindeutig interpretierbar sind.
private enum FITActivityDecoder {
    private static let fitEpochFromUnix = 631_065_600.0

    private struct FieldDefinition {
        let number: UInt8
        let size: Int
        let baseType: UInt8
    }

    private struct MessageDefinition {
        let globalNumber: UInt16
        let bigEndian: Bool
        let fields: [FieldDefinition]
        let developerFieldSizes: [Int]
    }

    private struct RawField {
        let definition: FieldDefinition
        let bytes: ArraySlice<UInt8>
        let bigEndian: Bool
    }

    static func decode(_ data: Data) throws -> GPXDocument {
        let bytes = [UInt8](data)
        guard bytes.count >= 14 else { throw RideFileImportError.malformedFIT }

        var fileOffset = 0
        var definitions: [Int: MessageDefinition] = [:]
        var previousTimestamp: UInt32?
        var segments: [GPXTrackSegment] = []
        var currentPoints: [GPXPoint] = []
        var pointCount = 0

        while fileOffset < bytes.count {
            guard fileOffset + 12 <= bytes.count else { throw RideFileImportError.malformedFIT }
            let headerSize = Int(bytes[fileOffset])
            guard headerSize >= 12, fileOffset + headerSize + 2 <= bytes.count,
                  bytes[fileOffset + 8...fileOffset + 11].elementsEqual([0x2E, 0x46, 0x49, 0x54]) else {
                throw RideFileImportError.malformedFIT
            }
            guard let rawDataSize = unsigned(
                bytes[fileOffset + 4..<fileOffset + 8],
                bigEndian: false
            ), let dataSize = Int(exactly: rawDataSize) else {
                throw RideFileImportError.malformedFIT
            }
            let recordsStart = fileOffset + headerSize
            let recordsEnd = recordsStart + dataSize
            guard recordsEnd >= recordsStart, recordsEnd + 2 <= bytes.count else {
                throw RideFileImportError.malformedFIT
            }

            if headerSize >= 14 {
                let expected = UInt16(bytes[fileOffset + headerSize - 2])
                    | (UInt16(bytes[fileOffset + headerSize - 1]) << 8)
                if expected != 0,
                   crc16(bytes[fileOffset..<fileOffset + headerSize - 2]) != expected {
                    throw RideFileImportError.invalidFITChecksum
                }
            }
            let expectedFileCRC = UInt16(bytes[recordsEnd]) | (UInt16(bytes[recordsEnd + 1]) << 8)
            guard crc16(bytes[fileOffset..<recordsEnd]) == expectedFileCRC else {
                throw RideFileImportError.invalidFITChecksum
            }

            var cursor = recordsStart
            while cursor < recordsEnd {
                let recordHeader = bytes[cursor]
                cursor += 1
                if recordHeader & 0x80 != 0 {
                    let local = Int((recordHeader >> 5) & 0x03)
                    let offset = UInt32(recordHeader & 0x1F)
                    guard let definition = definitions[local], let prior = previousTimestamp else {
                        throw RideFileImportError.malformedFIT
                    }
                    var timestamp = (prior & 0xFFFF_FFE0) | offset
                    if offset < (prior & 0x1F) { timestamp &+= 0x20 }
                    previousTimestamp = timestamp
                    let decoded = try readMessage(
                        bytes: bytes,
                        cursor: &cursor,
                        end: recordsEnd,
                        definition: definition,
                        compressedTimestamp: timestamp
                    )
                    try consume(
                        decoded,
                        definition: definition,
                        segments: &segments,
                        currentPoints: &currentPoints,
                        pointCount: &pointCount
                    )
                } else if recordHeader & 0x40 != 0 {
                    let local = Int(recordHeader & 0x0F)
                    let hasDeveloperFields = recordHeader & 0x20 != 0
                    definitions[local] = try readDefinition(
                        bytes: bytes,
                        cursor: &cursor,
                        end: recordsEnd,
                        hasDeveloperFields: hasDeveloperFields
                    )
                } else {
                    let local = Int(recordHeader & 0x0F)
                    guard let definition = definitions[local] else {
                        throw RideFileImportError.malformedFIT
                    }
                    let decoded = try readMessage(
                        bytes: bytes,
                        cursor: &cursor,
                        end: recordsEnd,
                        definition: definition,
                        compressedTimestamp: nil
                    )
                    if let timestamp = decoded[253].flatMap(uint32) {
                        previousTimestamp = timestamp
                    }
                    try consume(
                        decoded,
                        definition: definition,
                        segments: &segments,
                        currentPoints: &currentPoints,
                        pointCount: &pointCount
                    )
                }
            }
            guard cursor == recordsEnd else { throw RideFileImportError.malformedFIT }
            if !currentPoints.isEmpty {
                segments.append(GPXTrackSegment(points: currentPoints))
                currentPoints = []
            }
            fileOffset = recordsEnd + 2
            definitions.removeAll(keepingCapacity: true)
            previousTimestamp = nil
        }

        guard fileOffset == bytes.count, !segments.isEmpty else {
            throw RideFileImportError.noRoutePoints
        }
        return GPXDocument(
            version: "1.1",
            creator: "FIT-Import",
            waypoints: [],
            routes: [],
            tracks: [GPXTrack(name: "FIT-Fahrradfahrt", detail: nil, segments: segments)]
        )
    }

    private static func readDefinition(
        bytes: [UInt8],
        cursor: inout Int,
        end: Int,
        hasDeveloperFields: Bool
    ) throws -> MessageDefinition {
        guard cursor + 5 <= end else { throw RideFileImportError.malformedFIT }
        cursor += 1 // reserved
        let architecture = bytes[cursor]
        cursor += 1
        guard architecture == 0 || architecture == 1 else { throw RideFileImportError.malformedFIT }
        let bigEndian = architecture == 1
        guard let global = unsigned(bytes[cursor..<cursor + 2], bigEndian: bigEndian) else {
            throw RideFileImportError.malformedFIT
        }
        cursor += 2
        let fieldCount = Int(bytes[cursor])
        cursor += 1
        guard cursor + fieldCount * 3 <= end else { throw RideFileImportError.malformedFIT }
        var fields: [FieldDefinition] = []
        fields.reserveCapacity(fieldCount)
        for _ in 0..<fieldCount {
            let field = FieldDefinition(
                number: bytes[cursor],
                size: Int(bytes[cursor + 1]),
                baseType: bytes[cursor + 2] & 0x1F
            )
            guard field.size > 0 else { throw RideFileImportError.malformedFIT }
            fields.append(field)
            cursor += 3
        }
        var developerFieldSizes: [Int] = []
        if hasDeveloperFields {
            guard cursor < end else { throw RideFileImportError.malformedFIT }
            let count = Int(bytes[cursor])
            cursor += 1
            guard cursor + count * 3 <= end else { throw RideFileImportError.malformedFIT }
            developerFieldSizes.reserveCapacity(count)
            for _ in 0..<count {
                let size = Int(bytes[cursor + 1])
                guard size > 0 else { throw RideFileImportError.malformedFIT }
                developerFieldSizes.append(size)
                cursor += 3
            }
        }
        return MessageDefinition(
            globalNumber: UInt16(global),
            bigEndian: bigEndian,
            fields: fields,
            developerFieldSizes: developerFieldSizes
        )
    }

    private static func readMessage(
        bytes: [UInt8],
        cursor: inout Int,
        end: Int,
        definition: MessageDefinition,
        compressedTimestamp: UInt32?
    ) throws -> [UInt8: RawField] {
        var result: [UInt8: RawField] = [:]
        for field in definition.fields {
            if compressedTimestamp != nil, field.number == 253 { continue }
            guard cursor + field.size <= end else { throw RideFileImportError.malformedFIT }
            result[field.number] = RawField(
                definition: field,
                bytes: bytes[cursor..<cursor + field.size],
                bigEndian: definition.bigEndian
            )
            cursor += field.size
        }
        let developerSize = definition.developerFieldSizes.reduce(0, +)
        guard cursor + developerSize <= end else { throw RideFileImportError.malformedFIT }
        cursor += developerSize
        if let compressedTimestamp {
            let virtual = withUnsafeBytes(of: compressedTimestamp.littleEndian) { Array($0) }
            result[253] = RawField(
                definition: FieldDefinition(number: 253, size: 4, baseType: 6),
                bytes: virtual[0..<4],
                bigEndian: false
            )
        }
        return result
    }

    private static func consume(
        _ fields: [UInt8: RawField],
        definition: MessageDefinition,
        segments: inout [GPXTrackSegment],
        currentPoints: inout [GPXPoint],
        pointCount: inout Int
    ) throws {
        if definition.globalNumber == 19 {
            if !currentPoints.isEmpty {
                segments.append(GPXTrackSegment(points: currentPoints))
                currentPoints = []
            }
            return
        }
        guard definition.globalNumber == 20,
              let latitudeRaw = fields[0].flatMap(sint32),
              let longitudeRaw = fields[1].flatMap(sint32) else { return }
        let latitude = Double(latitudeRaw) * 180.0 / 2_147_483_648.0
        let longitude = Double(longitudeRaw) * 180.0 / 2_147_483_648.0
        guard latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return }

        var point = GPXPoint(latitude: latitude, longitude: longitude)
        if let value = fields[253].flatMap(uint32) {
            point.timestamp = Date(timeIntervalSince1970: fitEpochFromUnix + Double(value))
        }
        if let enhanced = fields[78].flatMap(uint32) {
            point.elevationMeters = Double(enhanced) / 5.0 - 500.0
        } else if let standard = fields[2].flatMap(uint16) {
            point.elevationMeters = Double(standard) / 5.0 - 500.0
        }
        if let enhanced = fields[73].flatMap(uint32) {
            point.extensions.speedMetersPerSecond = Double(enhanced) / 1_000.0
        } else if let standard = fields[6].flatMap(uint16) {
            point.extensions.speedMetersPerSecond = Double(standard) / 1_000.0
        }
        point.extensions.heartRateBpm = fields[3].flatMap(uint8).map(Int.init)
        point.extensions.cadenceRpm = fields[4].flatMap(uint8).map(Int.init)
        point.extensions.powerWatts = fields[7].flatMap(uint16).map(Int.init)
        point.extensions.temperatureCelsius = fields[13].flatMap(sint8).map(Double.init)
        currentPoints.append(point)
        pointCount += 1
        guard pointCount <= RideFileImporter.maximumPointCount else {
            throw RideFileImportError.tooManyPoints
        }
    }

    private static func unsigned(_ bytes: ArraySlice<UInt8>, bigEndian: Bool) -> UInt64? {
        guard !bytes.isEmpty, bytes.count <= 8 else { return nil }
        var value: UInt64 = 0
        if bigEndian {
            for byte in bytes { value = (value << 8) | UInt64(byte) }
        } else {
            for (shift, byte) in bytes.enumerated() { value |= UInt64(byte) << UInt64(shift * 8) }
        }
        return value
    }

    private static func uint8(_ field: RawField) -> UInt8? {
        guard field.definition.baseType == 2 || field.definition.baseType == 10,
              let value = field.bytes.first, value != 0xFF else { return nil }
        return value
    }

    private static func sint8(_ field: RawField) -> Int8? {
        guard field.definition.baseType == 1, let value = field.bytes.first, value != 0x7F else {
            return nil
        }
        return Int8(bitPattern: value)
    }

    private static func uint16(_ field: RawField) -> UInt16? {
        guard field.definition.baseType == 4 || field.definition.baseType == 11,
              field.bytes.count >= 2,
              let raw = unsigned(field.bytes.prefix(2), bigEndian: field.bigEndian),
              raw != UInt64(UInt16.max) else { return nil }
        return UInt16(raw)
    }

    private static func uint32(_ field: RawField) -> UInt32? {
        guard field.definition.baseType == 6 || field.definition.baseType == 12,
              field.bytes.count >= 4,
              let raw = unsigned(field.bytes.prefix(4), bigEndian: field.bigEndian),
              raw != UInt64(UInt32.max) else { return nil }
        return UInt32(raw)
    }

    private static func sint32(_ field: RawField) -> Int32? {
        guard field.definition.baseType == 5, field.bytes.count >= 4,
              let raw = unsigned(field.bytes.prefix(4), bigEndian: field.bigEndian),
              raw != 0x7FFF_FFFF else { return nil }
        return Int32(bitPattern: UInt32(raw))
    }

    private static func crc16(_ bytes: ArraySlice<UInt8>) -> UInt16 {
        var crc: UInt16 = 0
        for byte in bytes {
            var value = UInt16(byte)
            for _ in 0..<8 {
                let carry = (crc ^ value) & 1
                crc >>= 1
                if carry != 0 { crc ^= 0xA001 }
                value >>= 1
            }
        }
        return crc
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
