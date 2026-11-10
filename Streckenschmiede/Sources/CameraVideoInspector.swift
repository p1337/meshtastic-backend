import AVFoundation
import CoreMedia
import Foundation

enum CameraVideoInspectorError: LocalizedError {
    case noVideoTrack
    case inaccessibleFile
    case invalidMetadata

    var errorDescription: String? {
        switch self {
        case .noVideoTrack:
            return "Die ausgewählte Datei enthält keine lesbare Videospur."
        case .inaccessibleFile:
            return "Die ausgewählte Videodatei kann nicht gelesen werden."
        case .invalidMetadata:
            return "Dauer, Bildrate oder Bildgröße der Videodatei sind ungültig."
        }
    }
}

enum CameraVideoInspector {
    static func inspect(url: URL) async throws -> CameraVideoInspection {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        guard url.isFileURL,
              FileManager.default.isReadableFile(atPath: url.path) else {
            throw CameraVideoInspectorError.inaccessibleFile
        }

        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let durationSeconds = CMTimeGetSeconds(duration)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
            throw CameraVideoInspectorError.noVideoTrack
        }

        async let naturalSizeValue = videoTrack.load(.naturalSize)
        async let preferredTransformValue = videoTrack.load(.preferredTransform)
        async let frameRateValue = videoTrack.load(.nominalFrameRate)
        async let formatDescriptionsValue = videoTrack.load(.formatDescriptions)
        async let timecodeTracksValue = asset.loadTracks(withMediaType: .timecode)
        async let commonMetadataValue = asset.load(.commonMetadata)

        let naturalSize = try await naturalSizeValue
        let preferredTransform = try await preferredTransformValue
        let nominalFrameRate = Double(try await frameRateValue)
        let formatDescriptions = try await formatDescriptionsValue
        let timecodeTracks = try await timecodeTracksValue
        let commonMetadata = try await commonMetadataValue
        let transformedSize = naturalSize.applying(preferredTransform)
        let width = Int(abs(transformedSize.width).rounded())
        let height = Int(abs(transformedSize.height).rounded())

        do {
            return try CameraVideoInspection(
                fileName: url.lastPathComponent,
                durationSeconds: durationSeconds,
                widthPixels: width,
                heightPixels: height,
                nominalFrameRate: nominalFrameRate,
                hasTimecodeTrack: !timecodeTracks.isEmpty,
                creationDate: await creationDate(from: commonMetadata),
                codec: codecName(from: formatDescriptions.first),
                fileSizeBytes: fileSize
            )
        } catch is CameraVideoInspectionValidationError {
            throw CameraVideoInspectorError.invalidMetadata
        }
    }

    private static func creationDate(from metadata: [AVMetadataItem]) async -> Date? {
        guard let item = AVMetadataItem.metadataItems(
            from: metadata,
            filteredByIdentifier: .commonIdentifierCreationDate
        ).first else {
            return nil
        }
        if let date = try? await item.load(.dateValue) {
            return date
        }
        guard let text = try? await item.load(.stringValue) else {
            return nil
        }
        return ISO8601DateFormatter().date(from: text)
    }

    private static func codecName(from description: CMFormatDescription?) -> String? {
        guard let description else { return nil }
        let value = CMFormatDescriptionGetMediaSubType(description)
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xff),
            UInt8((value >> 16) & 0xff),
            UInt8((value >> 8) & 0xff),
            UInt8(value & 0xff)
        ]
        let printable = bytes.allSatisfy { (32...126).contains($0) }
        return printable ? String(bytes: bytes, encoding: .ascii) : String(format: "0x%08X", value)
    }
}
