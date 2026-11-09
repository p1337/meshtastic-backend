import Foundation

enum SavedMapMarkerKind: String, Codable, CaseIterable, Sendable {
    case destination
    case intermediate
    case waypoint
}

struct SavedMapMarker: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var title: String
    let latitude: Double
    let longitude: Double
    let kind: SavedMapMarkerKind
    let createdAt: Date
}

private struct StoredMapMarkerEnvelope: Codable {
    let schemaVersion: Int
    let markers: [SavedMapMarker]
}

enum MapMarkerStore {
    private static let schemaVersion = 1
    private static let maximumFileBytes = 1 * 1_024 * 1_024
    private static let maximumMarkers = 500

    static func load(from url: URL = defaultURL()) throws -> [SavedMapMarker] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= maximumFileBytes else {
            throw storeError("Ungültige oder zu große Markierungsdatei")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let envelope = try decoder.decode(
            StoredMapMarkerEnvelope.self,
            from: Data(contentsOf: url, options: [.mappedIfSafe])
        )
        guard envelope.schemaVersion == schemaVersion else {
            throw storeError("Unbekannte Markierungsdatei-Version")
        }
        try validate(envelope.markers)
        return envelope.markers.sorted { $0.createdAt < $1.createdAt }
    }

    static func save(
        _ markers: [SavedMapMarker],
        to url: URL = defaultURL()
    ) throws {
        try validate(markers)
        let envelope = StoredMapMarkerEnvelope(
            schemaVersion: schemaVersion,
            markers: markers
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(envelope)
        guard data.count <= maximumFileBytes else {
            throw storeError("Zu viele Markierungen zum sicheren Speichern")
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    static func preservingOnlyWaypoints(
        from markers: [SavedMapMarker]
    ) -> [SavedMapMarker] {
        markers.filter { $0.kind == .waypoint }
    }

    static func replacingIntermediateMarkers(
        with points: [RoutePoint],
        in markers: [SavedMapMarker],
        now: Date = Date()
    ) throws -> [SavedMapMarker] {
        guard points.count <= RideRoutePlan.maximumIntermediatePoints else {
            throw storeError("Es können höchstens \(RideRoutePlan.maximumIntermediatePoints) Zwischenziele gespeichert werden")
        }
        var available = markers
            .filter { $0.kind == .intermediate }
            .sorted { $0.createdAt < $1.createdAt }
        let replacements = points.enumerated().map { index, point in
            let matchingIndex = available.firstIndex {
                abs($0.latitude - point.latitude) < 0.000_000_1
                    && abs($0.longitude - point.longitude) < 0.000_000_1
            }
            let existing = matchingIndex.map { available.remove(at: $0) }
            return SavedMapMarker(
                id: existing?.id ?? UUID(),
                title: "Zwischenziel \(index + 1)",
                latitude: point.latitude,
                longitude: point.longitude,
                kind: .intermediate,
                createdAt: now.addingTimeInterval(Double(index) / 1_000)
            )
        }
        let updated = markers.filter { $0.kind != .intermediate } + replacements
        try validate(updated)
        return updated
    }

    static func replacingRouteMarkers(
        destination: RoutePoint,
        destinationTitle: String,
        intermediates: [RoutePoint],
        in markers: [SavedMapMarker],
        now: Date = Date()
    ) throws -> [SavedMapMarker] {
        guard destinationTitle.count <= 200,
              intermediates.count <= RideRoutePlan.maximumIntermediatePoints else {
            throw storeError("Ungültige Routenmarkierungen")
        }
        let existingDestination = markers
            .filter { $0.kind == .destination }
            .sorted { $0.createdAt < $1.createdAt }
            .first
        let destinationMarker = SavedMapMarker(
            id: existingDestination?.id ?? UUID(),
            title: destinationTitle,
            latitude: destination.latitude,
            longitude: destination.longitude,
            kind: .destination,
            createdAt: existingDestination?.createdAt ?? now
        )
        let withoutRouteMarkers = markers.filter { $0.kind == .waypoint }
        let withDestination = withoutRouteMarkers + [destinationMarker]
        let updated = try replacingIntermediateMarkers(
            with: intermediates,
            in: withDestination + markers.filter { $0.kind == .intermediate },
            now: now.addingTimeInterval(0.001)
        )
        try validate(updated)
        return updated
    }

    static func renamingWaypoint(
        id: UUID,
        to requestedTitle: String,
        in markers: [SavedMapMarker]
    ) throws -> [SavedMapMarker] {
        let title = requestedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 80 else {
            throw storeError("Der Wegpunktname muss 1 bis 80 Zeichen enthalten")
        }
        guard let index = markers.firstIndex(where: { $0.id == id }),
              markers[index].kind == .waypoint else {
            throw storeError("Wegpunkt wurde nicht gefunden")
        }
        var updated = markers
        updated[index].title = title
        try validate(updated)
        return updated
    }

    static func removingWaypoint(
        id: UUID,
        from markers: [SavedMapMarker]
    ) throws -> [SavedMapMarker] {
        guard let marker = markers.first(where: { $0.id == id }),
              marker.kind == .waypoint else {
            throw storeError("Wegpunkt wurde nicht gefunden")
        }
        let updated = markers.filter { $0.id != id }
        try validate(updated)
        return updated
    }

    static func defaultURL() -> URL {
        let root = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return root
            .appendingPathComponent("Streckenschmiede", isDirectory: true)
            .appendingPathComponent("map-markers-v1.json", isDirectory: false)
    }

    private static func validate(_ markers: [SavedMapMarker]) throws {
        guard markers.count <= maximumMarkers else {
            throw storeError("Es können höchstens \(maximumMarkers) Markierungen gespeichert werden")
        }
        guard Set(markers.map(\.id)).count == markers.count else {
            throw storeError("Markierungs-IDs müssen eindeutig sein")
        }
        for marker in markers {
            guard marker.title.count <= 200,
                  marker.latitude.isFinite,
                  marker.longitude.isFinite,
                  (-90...90).contains(marker.latitude),
                  (-180...180).contains(marker.longitude) else {
                throw storeError("Markierung enthält ungültige Daten")
            }
        }
    }

    private static func storeError(_ message: String) -> NSError {
        NSError(
            domain: "Streckenschmiede.MapMarkerStore",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}
