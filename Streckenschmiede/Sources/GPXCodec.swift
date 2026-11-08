import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

struct GPXPointExtensions: Equatable {
    var heartRateBpm: Int?
    var cadenceRpm: Int?
    var temperatureCelsius: Double?
    var powerWatts: Int?
    var speedMetersPerSecond: Double?
}

struct GPXPoint: Equatable {
    let latitude: Double
    let longitude: Double
    var elevationMeters: Double?
    var timestamp: Date?
    var name: String?
    var detail: String?
    var symbol: String?
    var type: String?
    var extensions = GPXPointExtensions()
}

struct GPXTrackSegment: Equatable {
    var points: [GPXPoint]
}

struct GPXTrack: Equatable {
    var name: String?
    var detail: String?
    var segments: [GPXTrackSegment]
}

struct GPXRoute: Equatable {
    var name: String?
    var detail: String?
    var points: [GPXPoint]
}

struct GPXDocument: Equatable {
    var version: String
    var creator: String
    var waypoints: [GPXPoint]
    var routes: [GPXRoute]
    var tracks: [GPXTrack]

    var primaryRoutePoints: [GPXPoint] {
        let trackPoints = tracks.flatMap { track in
            track.segments.flatMap(\.points)
        }
        if !trackPoints.isEmpty { return trackPoints }
        return routes.flatMap(\.points)
    }

    var primaryName: String? {
        tracks.lazy.compactMap(\.name).first
            ?? routes.lazy.compactMap(\.name).first
    }
}

enum GPXCodecError: LocalizedError {
    case fileTooLarge
    case malformedXML
    case invalidRoot
    case invalidCoordinate
    case unsupportedVersion(String)
    case noRoutePoints
    case tooManyPoints

    var errorDescription: String? {
        switch self {
        case .fileTooLarge:
            "GPX-Datei ist größer als 50 MB"
        case .malformedXML:
            "GPX-Datei enthält ungültiges XML"
        case .invalidRoot:
            "Die Auswahl ist keine GPX-Datei"
        case .invalidCoordinate:
            "GPX enthält eine ungültige Koordinate"
        case .unsupportedVersion(let version):
            "GPX-Version \(version) wird nicht unterstützt"
        case .noRoutePoints:
            "GPX enthält keine gültigen Streckenpunkte"
        case .tooManyPoints:
            "GPX enthält zu viele Punkte"
        }
    }
}

enum GPXCodec {
    static let maximumByteCount = 50 * 1_024 * 1_024
    static let maximumPointCount = 250_000

    static func parse(data: Data) throws -> GPXDocument {
        guard data.count <= maximumByteCount else { throw GPXCodecError.fileTooLarge }
        let delegate = GPXParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = true
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), delegate.failure == nil else {
            throw delegate.failure ?? GPXCodecError.malformedXML
        }
        guard delegate.sawGPXRoot else { throw GPXCodecError.invalidRoot }
        guard delegate.document.version == "1.0" || delegate.document.version == "1.1" else {
            throw GPXCodecError.unsupportedVersion(delegate.document.version)
        }
        guard !delegate.document.primaryRoutePoints.isEmpty else {
            throw GPXCodecError.noRoutePoints
        }
        return delegate.document
    }

    static func encode(_ document: GPXDocument) throws -> Data {
        guard document.version == "1.0" || document.version == "1.1" else {
            throw GPXCodecError.unsupportedVersion(document.version)
        }
        guard !document.primaryRoutePoints.isEmpty else { throw GPXCodecError.noRoutePoints }
        guard allPoints(in: document).allSatisfy({ point in
            point.latitude.isFinite && point.longitude.isFinite
                && (-90...90).contains(point.latitude)
                && (-180...180).contains(point.longitude)
        }) else { throw GPXCodecError.invalidCoordinate }
        let pointCount = document.waypoints.count
            + document.routes.reduce(0) { $0 + $1.points.count }
            + document.tracks.reduce(0) { total, track in
                total + track.segments.reduce(0) { $0 + $1.points.count }
            }
        guard pointCount <= maximumPointCount else { throw GPXCodecError.tooManyPoints }

        let namespace = document.version == "1.0"
            ? "http://www.topografix.com/GPX/1/0"
            : "http://www.topografix.com/GPX/1/1"
        let usesExtensions = allPoints(in: document).contains { point in
            let values = point.extensions
            return values.heartRateBpm != nil
                || values.cadenceRpm != nil
                || values.temperatureCelsius != nil
                || values.powerWatts != nil
                || values.speedMetersPerSecond != nil
        }
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        xml += "<gpx version=\"\(document.version)\" creator=\"\(escape(document.creator))\" xmlns=\"\(namespace)\""
        if usesExtensions {
            xml += " xmlns:gpxtpx=\"http://www.garmin.com/xmlschemas/TrackPointExtension/v1\""
        }
        xml += ">"

        for waypoint in document.waypoints {
            xml += encode(point: waypoint, tag: "wpt")
        }
        for route in document.routes {
            xml += "<rte>"
            xml += optionalElement("name", route.name)
            xml += optionalElement("desc", route.detail)
            for point in route.points { xml += encode(point: point, tag: "rtept") }
            xml += "</rte>"
        }
        for track in document.tracks {
            xml += "<trk>"
            xml += optionalElement("name", track.name)
            xml += optionalElement("desc", track.detail)
            for segment in track.segments {
                xml += "<trkseg>"
                for point in segment.points { xml += encode(point: point, tag: "trkpt") }
                xml += "</trkseg>"
            }
            xml += "</trk>"
        }
        xml += "</gpx>"
        guard let data = xml.data(using: .utf8), data.count <= maximumByteCount else {
            throw GPXCodecError.fileTooLarge
        }
        return data
    }

    private static func encode(point: GPXPoint, tag: String) -> String {
        var xml = "<\(tag) lat=\"\(decimal(point.latitude, places: 8))\" lon=\"\(decimal(point.longitude, places: 8))\">"
        if let elevation = point.elevationMeters, elevation.isFinite {
            xml += "<ele>\(decimal(elevation, places: 3))</ele>"
        }
        if let timestamp = point.timestamp {
            xml += "<time>\(timestampString(timestamp))</time>"
        }
        xml += optionalElement("name", point.name)
        xml += optionalElement("desc", point.detail)
        xml += optionalElement("sym", point.symbol)
        xml += optionalElement("type", point.type)

        let values = point.extensions
        let hasTrackPointExtension = values.heartRateBpm != nil
            || values.cadenceRpm != nil
            || values.temperatureCelsius != nil
            || values.speedMetersPerSecond != nil
        if hasTrackPointExtension || values.powerWatts != nil {
            xml += "<extensions>"
            if hasTrackPointExtension {
                xml += "<gpxtpx:TrackPointExtension>"
                if let temperature = values.temperatureCelsius, temperature.isFinite {
                    xml += "<gpxtpx:atemp>\(decimal(temperature, places: 2))</gpxtpx:atemp>"
                }
                if let heartRate = values.heartRateBpm, (1...255).contains(heartRate) {
                    xml += "<gpxtpx:hr>\(heartRate)</gpxtpx:hr>"
                }
                if let cadence = values.cadenceRpm, (0...255).contains(cadence) {
                    xml += "<gpxtpx:cad>\(cadence)</gpxtpx:cad>"
                }
                if let speed = values.speedMetersPerSecond, speed.isFinite, speed >= 0 {
                    xml += "<gpxtpx:speed>\(decimal(speed, places: 3))</gpxtpx:speed>"
                }
                xml += "</gpxtpx:TrackPointExtension>"
            }
            if let power = values.powerWatts, (0...5_000).contains(power) {
                xml += "<power>\(power)</power>"
            }
            xml += "</extensions>"
        }
        xml += "</\(tag)>"
        return xml
    }

    private static func allPoints(in document: GPXDocument) -> [GPXPoint] {
        document.waypoints
            + document.routes.flatMap(\.points)
            + document.tracks.flatMap { $0.segments.flatMap(\.points) }
    }

    private static func optionalElement(_ name: String, _ value: String?) -> String {
        guard let value, !value.isEmpty else { return "" }
        return "<\(name)>\(escape(value))</\(name)>"
    }

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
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

    private static func timestampString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

private final class GPXParserDelegate: NSObject, XMLParserDelegate {
    enum PointKind { case waypoint, route, track }

    var document = GPXDocument(
        version: "",
        creator: "",
        waypoints: [],
        routes: [],
        tracks: []
    )
    var sawGPXRoot = false
    var failure: GPXCodecError?

    private var stack: [String] = []
    private var text = ""
    private var currentTrack: GPXTrack?
    private var currentSegment: GPXTrackSegment?
    private var currentRoute: GPXRoute?
    private var currentPoint: GPXPoint?
    private var currentPointKind: PointKind?
    private var pointCount = 0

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
        switch name {
        case "gpx" where stack.count == 1:
            sawGPXRoot = true
            document.version = attribute(attributeDict, named: "version") ?? ""
            document.creator = attribute(attributeDict, named: "creator") ?? "Unbekannt"
        case "trk":
            currentTrack = GPXTrack(name: nil, detail: nil, segments: [])
        case "trkseg":
            currentSegment = GPXTrackSegment(points: [])
        case "rte":
            currentRoute = GPXRoute(name: nil, detail: nil, points: [])
        case "wpt", "rtept", "trkpt":
            currentPointKind = name == "wpt" ? .waypoint : (name == "rtept" ? .route : .track)
            guard let latitude = attribute(attributeDict, named: "lat").flatMap(Double.init),
                  let longitude = attribute(attributeDict, named: "lon").flatMap(Double.init),
                  latitude.isFinite, longitude.isFinite,
                  (-90...90).contains(latitude), (-180...180).contains(longitude) else {
                currentPoint = nil
                return
            }
            currentPoint = GPXPoint(latitude: latitude, longitude: longitude)
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if text.count < 4_096 {
            text += String(string.prefix(4_096 - text.count))
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = localName(elementName)
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = stack.dropLast().last

        if currentPoint != nil {
            applyPointValue(name: name, value: value, parent: parent)
        } else if name == "name", parent == "trk" {
            currentTrack?.name = bounded(value)
        } else if name == "desc", parent == "trk" {
            currentTrack?.detail = bounded(value)
        } else if name == "name", parent == "rte" {
            currentRoute?.name = bounded(value)
        } else if name == "desc", parent == "rte" {
            currentRoute?.detail = bounded(value)
        }

        switch name {
        case "wpt", "rtept", "trkpt":
            finishPoint(parser)
        case "trkseg":
            if let currentSegment, !currentSegment.points.isEmpty {
                currentTrack?.segments.append(currentSegment)
            }
            currentSegment = nil
        case "trk":
            if let currentTrack, !currentTrack.segments.isEmpty {
                document.tracks.append(currentTrack)
            }
            currentTrack = nil
        case "rte":
            if let currentRoute, !currentRoute.points.isEmpty {
                document.routes.append(currentRoute)
            }
            currentRoute = nil
        default:
            break
        }

        if !stack.isEmpty { stack.removeLast() }
        text = ""
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        if failure == nil { failure = .malformedXML }
    }

    private func finishPoint(_ parser: XMLParser) {
        defer {
            currentPoint = nil
            currentPointKind = nil
        }
        guard let point = currentPoint, let currentPointKind else { return }
        pointCount += 1
        guard pointCount <= GPXCodec.maximumPointCount else {
            failure = .tooManyPoints
            parser.abortParsing()
            return
        }
        switch currentPointKind {
        case .waypoint:
            document.waypoints.append(point)
        case .route:
            if currentRoute == nil {
                currentRoute = GPXRoute(name: nil, detail: nil, points: [])
            }
            currentRoute?.points.append(point)
        case .track:
            if currentSegment == nil {
                currentSegment = GPXTrackSegment(points: [])
            }
            currentSegment?.points.append(point)
        }
    }

    private func applyPointValue(name: String, value: String, parent: String?) {
        guard !value.isEmpty else { return }
        switch name {
        case "ele" where isPointElement(parent):
            if let number = Double(value), number.isFinite { currentPoint?.elevationMeters = number }
        case "time" where isPointElement(parent):
            currentPoint?.timestamp = parseTimestamp(value)
        case "name" where isPointElement(parent):
            currentPoint?.name = bounded(value)
        case "desc" where isPointElement(parent):
            currentPoint?.detail = bounded(value)
        case "sym" where isPointElement(parent):
            currentPoint?.symbol = bounded(value)
        case "type" where isPointElement(parent):
            currentPoint?.type = bounded(value)
        case "hr" where isInsideExtensions:
            if let number = Int(value), (1...255).contains(number) {
                currentPoint?.extensions.heartRateBpm = number
            }
        case "cad" where isInsideExtensions:
            if let number = Int(value), (0...255).contains(number) {
                currentPoint?.extensions.cadenceRpm = number
            }
        case "atemp", "temp":
            guard isInsideExtensions else { break }
            if let number = Double(value), number.isFinite, (-100...100).contains(number) {
                currentPoint?.extensions.temperatureCelsius = number
            }
        case "power" where isInsideExtensions:
            if let number = Int(value), (0...5_000).contains(number) {
                currentPoint?.extensions.powerWatts = number
            }
        case "speed" where isInsideExtensions:
            if let number = Double(value), number.isFinite, number >= 0, number <= 100 {
                currentPoint?.extensions.speedMetersPerSecond = number
            }
        default:
            break
        }
    }

    private var isInsideExtensions: Bool { stack.contains("extensions") }

    private func isPointElement(_ name: String?) -> Bool {
        name == "wpt" || name == "rtept" || name == "trkpt"
    }

    private func localName(_ value: String) -> String {
        value.split(separator: ":").last.map(String.init) ?? value
    }

    private func attribute(_ attributes: [String: String], named name: String) -> String? {
        attributes.first { localName($0.key) == name }?.value
    }

    private func bounded(_ value: String) -> String? {
        guard !value.isEmpty else { return nil }
        return String(value.prefix(1_024))
    }

    private func parseTimestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let wholeSeconds = ISO8601DateFormatter()
        wholeSeconds.formatOptions = [.withInternetDateTime]
        return wholeSeconds.date(from: value)
    }
}
