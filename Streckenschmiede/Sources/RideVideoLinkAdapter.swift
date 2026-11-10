import Foundation

enum RideVideoLinkAdapterError: LocalizedError {
    case inaccessibleFile
    case bookmarkCreationFailed
    case invalidAnchors

    var errorDescription: String? {
        switch self {
        case .inaccessibleFile:
            return "Die ausgewählte Videodatei ist nicht mehr lesbar."
        case .bookmarkCreationFailed:
            return "Die widerrufbare Dateien-/iCloud-Freigabe konnte nicht gespeichert werden."
        case .invalidAnchors:
            return "Die QR-Anker sind nicht plausibel genug für eine dauerhafte Verknüpfung."
        }
    }
}

enum RideVideoLinkAdapter {
    static func makeBookmark(for url: URL) throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard url.isFileURL,
              FileManager.default.isReadableFile(atPath: url.path) else {
            throw RideVideoLinkAdapterError.inaccessibleFile
        }
        let bookmark = try url.bookmarkData(
            options: [],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        guard !bookmark.isEmpty,
              bookmark.count <= RideVideoLink.maximumBookmarkBytes else {
            throw RideVideoLinkAdapterError.bookmarkCreationFailed
        }
        return bookmark
    }

    static func makeLink(
        bookmarkData: Data,
        inspection: CameraVideoInspection,
        rideResult: CameraVideoQRRideResult,
        id: UUID = UUID(),
        createdAt: Date = Date()
    ) throws -> RideVideoLink {
        let anchors = rideResult.anchors.map {
            RideVideoAnchorRecord(
                sequence: $0.sequence,
                event: $0.event.rawValue,
                videoPTSSeconds: $0.videoPTSSeconds,
                rideElapsedMilliseconds: $0.rideElapsedMilliseconds
            )
        }
        guard !anchors.isEmpty else { throw RideVideoLinkAdapterError.invalidAnchors }

        let scale: Double
        let offset: Double
        let drift: Double
        let rms: Double
        let quality: RideVideoSyncQuality
        if anchors.count == 1 {
            scale = 1
            offset = Double(anchors[0].rideElapsedMilliseconds) / 1_000
                - anchors[0].videoPTSSeconds
            drift = 0
            rms = 0
            quality = .simple
        } else {
            guard let alignment = rideResult.alignment else {
                throw RideVideoLinkAdapterError.invalidAnchors
            }
            scale = alignment.scale
            offset = alignment.offsetSeconds
            drift = alignment.driftPPM
            rms = alignment.rmsResidualSeconds
            quality = alignment.quality == .exact ? .exact : .requiresManualReview
        }

        let link = RideVideoLink(
            id: id,
            rideID: rideResult.rideID,
            createdAt: createdAt,
            bookmarkData: bookmarkData,
            metadata: RideVideoMetadata(
                fileName: inspection.fileName,
                durationSeconds: inspection.durationSeconds,
                widthPixels: inspection.widthPixels,
                heightPixels: inspection.heightPixels,
                nominalFrameRate: inspection.nominalFrameRate,
                hasTimecodeTrack: inspection.hasTimecodeTrack,
                creationDate: inspection.creationDate,
                codec: inspection.codec,
                fileSizeBytes: inspection.fileSizeBytes
            ),
            anchors: anchors,
            scale: scale,
            offsetSeconds: offset,
            manualOffsetCorrectionSeconds: nil,
            driftPPM: drift,
            rmsResidualSeconds: rms,
            quality: quality
        )
        guard link.isValid else { throw RideVideoLinkAdapterError.invalidAnchors }
        return link
    }
}
