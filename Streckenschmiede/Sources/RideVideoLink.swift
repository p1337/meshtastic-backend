import Foundation

enum RideVideoSyncQuality: String, Codable, Equatable {
    case exact
    case simple
    case requiresManualReview

    var title: String {
        switch self {
        case .exact: return "Exakt"
        case .simple: return "Einfach"
        case .requiresManualReview: return "Manuell prüfen"
        }
    }
}

struct RideVideoAnchorRecord: Codable, Equatable {
    let sequence: Int
    let event: String
    let videoPTSSeconds: Double
    let rideElapsedMilliseconds: Int64

    var isValid: Bool {
        sequence >= 0
            && ["start", "checkpoint", "end"].contains(event)
            && videoPTSSeconds.isFinite
            && videoPTSSeconds >= 0
            && rideElapsedMilliseconds >= 0
    }
}

struct RideVideoMetadata: Codable, Equatable {
    let fileName: String
    let durationSeconds: Double
    let widthPixels: Int
    let heightPixels: Int
    let nominalFrameRate: Double
    let hasTimecodeTrack: Bool
    let creationDate: Date?
    let codec: String?
    let fileSizeBytes: Int64

    var isValid: Bool {
        !fileName.isEmpty
            && fileName.count <= 255
            && URL(fileURLWithPath: fileName).lastPathComponent == fileName
            && !fileName.contains("..")
            && durationSeconds.isFinite
            && durationSeconds > 0
            && durationSeconds <= 48 * 60 * 60
            && (1...16_384).contains(widthPixels)
            && (1...16_384).contains(heightPixels)
            && nominalFrameRate.isFinite
            && nominalFrameRate > 0
            && nominalFrameRate <= 240
            && fileSizeBytes >= 0
            && (codec?.count ?? 0) <= 32
    }

    var mediaFingerprint: String {
        let creation = creationDate.map { String(Int64($0.timeIntervalSince1970 * 1_000)) } ?? ""
        return [
            fileName,
            String(fileSizeBytes),
            String(Int64((durationSeconds * 1_000).rounded())),
            creation
        ].joined(separator: "|")
    }
}

struct RideVideoLink: Codable, Equatable, Identifiable {
    static let maximumBookmarkBytes = 1_048_576
    static let maximumAnchors = 128
    static let maximumManualOffsetCorrectionSeconds = 30.0

    let id: UUID
    let rideID: UUID
    let createdAt: Date
    let bookmarkData: Data
    let metadata: RideVideoMetadata
    let anchors: [RideVideoAnchorRecord]
    let scale: Double
    let offsetSeconds: Double
    let manualOffsetCorrectionSeconds: Double?
    let driftPPM: Double
    let rmsResidualSeconds: Double
    let quality: RideVideoSyncQuality

    var isValid: Bool {
        guard !bookmarkData.isEmpty,
              bookmarkData.count <= Self.maximumBookmarkBytes,
              metadata.isValid,
              (1...Self.maximumAnchors).contains(anchors.count),
              anchors.allSatisfy(\.isValid),
              scale.isFinite,
              scale > 0,
              offsetSeconds.isFinite,
              isValidManualOffsetCorrection,
              effectiveOffsetSeconds.isFinite,
              driftPPM.isFinite,
              rmsResidualSeconds.isFinite,
              rmsResidualSeconds >= 0 else { return false }

        for index in 1..<anchors.count {
            guard anchors[index].videoPTSSeconds > anchors[index - 1].videoPTSSeconds,
                  anchors[index].rideElapsedMilliseconds > anchors[index - 1].rideElapsedMilliseconds else {
                return false
            }
        }
        if anchors.count == 1 {
            return quality == .simple && scale == 1 && driftPPM == 0
        }
        return quality != .simple
    }

    var effectiveOffsetSeconds: Double {
        offsetSeconds + (manualOffsetCorrectionSeconds ?? 0)
    }

    private var isValidManualOffsetCorrection: Bool {
        guard let manualOffsetCorrectionSeconds else { return true }
        return manualOffsetCorrectionSeconds.isFinite
            && abs(manualOffsetCorrectionSeconds) <= Self.maximumManualOffsetCorrectionSeconds
    }

    func replacingBookmarkData(_ data: Data) -> RideVideoLink {
        RideVideoLink(
            id: id,
            rideID: rideID,
            createdAt: createdAt,
            bookmarkData: data,
            metadata: metadata,
            anchors: anchors,
            scale: scale,
            offsetSeconds: offsetSeconds,
            manualOffsetCorrectionSeconds: manualOffsetCorrectionSeconds,
            driftPPM: driftPPM,
            rmsResidualSeconds: rmsResidualSeconds,
            quality: quality
        )
    }

    func replacingManualOffsetCorrectionSeconds(_ seconds: Double?) -> RideVideoLink {
        RideVideoLink(
            id: id,
            rideID: rideID,
            createdAt: createdAt,
            bookmarkData: bookmarkData,
            metadata: metadata,
            anchors: anchors,
            scale: scale,
            offsetSeconds: offsetSeconds,
            manualOffsetCorrectionSeconds: seconds,
            driftPPM: driftPPM,
            rmsResidualSeconds: rmsResidualSeconds,
            quality: quality
        )
    }
}

private struct RideVideoLinkEnvelope: Codable {
    let schemaVersion: Int
    let links: [RideVideoLink]
}

enum RideVideoLinkStore {
    static let maximumLinks = 500
    static let maximumStoreBytes = 8 * 1_024 * 1_024

    static func load(storeURL: URL? = nil) throws -> [RideVideoLink] {
        let url = storeURL ?? defaultStoreURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard size <= maximumStoreBytes else { throw storeError("Videoverknüpfungen sind zu groß") }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let envelope = try decoder.decode(
            RideVideoLinkEnvelope.self,
            from: Data(contentsOf: url)
        )
        guard envelope.schemaVersion == 1,
              envelope.links.count <= maximumLinks,
              envelope.links.allSatisfy(\.isValid),
              Set(envelope.links.map(\.id)).count == envelope.links.count else {
            throw storeError("Ungültige Videoverknüpfungen")
        }
        return envelope.links.sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    static func upsert(
        _ link: RideVideoLink,
        storeURL: URL? = nil
    ) throws -> [RideVideoLink] {
        guard link.isValid else { throw storeError("Ungültige Videoverknüpfung") }
        let url = storeURL ?? defaultStoreURL()
        var links = try load(storeURL: url)
        links.removeAll {
            $0.id == link.id
                || ($0.rideID == link.rideID
                    && $0.metadata.mediaFingerprint == link.metadata.mediaFingerprint)
        }
        links.append(link)
        links.sort { $0.createdAt > $1.createdAt }
        if links.count > maximumLinks {
            links.removeLast(links.count - maximumLinks)
        }
        try persist(links, to: url)
        return links
    }

    @discardableResult
    static func delete(
        id: UUID,
        storeURL: URL? = nil
    ) throws -> [RideVideoLink] {
        let url = storeURL ?? defaultStoreURL()
        var links = try load(storeURL: url)
        guard links.contains(where: { $0.id == id }) else {
            throw storeError("Videoverknüpfung wurde nicht gefunden")
        }
        links.removeAll { $0.id == id }
        try persist(links, to: url)
        return links
    }

    static func links(
        for rideID: UUID,
        storeURL: URL? = nil
    ) throws -> [RideVideoLink] {
        try load(storeURL: storeURL).filter { $0.rideID == rideID }
    }

    private static func persist(_ links: [RideVideoLink], to url: URL) throws {
        guard links.count <= maximumLinks,
              links.allSatisfy(\.isValid),
              Set(links.map(\.id)).count == links.count else {
            throw storeError("Ungültige Videoverknüpfungen")
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(RideVideoLinkEnvelope(schemaVersion: 1, links: links))
        guard data.count <= maximumStoreBytes else {
            throw storeError("Videoverknüpfungen sind zu groß")
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    private static func defaultStoreURL() -> URL {
        let root = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return root
            .appendingPathComponent("Streckenschmiede", isDirectory: true)
            .appendingPathComponent("ride-video-links-v1.json", isDirectory: false)
    }

    private static func storeError(_ message: String) -> NSError {
        NSError(
            domain: "Streckenschmiede.RideVideoLink",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}
