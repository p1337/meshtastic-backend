import Foundation

enum CameraVideoSyncReadiness: String, Codable, Equatable, Sendable {
    case timecodeAndQR
    case qrRequiredNoTimecode
    case qrRequiredHighFrameRate

    var title: String {
        switch self {
        case .timecodeAndQR:
            return "Timecode und QR nutzbar"
        case .qrRequiredNoTimecode:
            return "QR-Anker erforderlich"
        case .qrRequiredHighFrameRate:
            return "Über 60 fps: QR erforderlich"
        }
    }

    var detail: String {
        switch self {
        case .timecodeAndQR:
            return "Ein Timecode-Track ist vorhanden. QR-Anker bleiben die unabhängige Referenz für Offset und Drift."
        case .qrRequiredNoTimecode:
            return "Die Datei enthält keinen lesbaren Timecode-Track. Offset und Drift müssen aus gefilmten QR-Ankern bestimmt werden."
        case .qrRequiredHighFrameRate:
            return "Bei mehr als 60 fps unterstützt die Action 5 Pro keinen Timecode. Verwende Start- und End-QR."
        }
    }
}

enum CameraVideoInspectionValidationError: Error, Equatable {
    case invalidDuration
    case invalidFrameRate
    case invalidDimensions
    case invalidFileSize
}

struct CameraVideoInspection: Equatable, Sendable {
    let fileName: String
    let durationSeconds: Double
    let widthPixels: Int
    let heightPixels: Int
    let nominalFrameRate: Double
    let hasTimecodeTrack: Bool
    let creationDate: Date?
    let codec: String?
    let fileSizeBytes: Int64

    init(
        fileName: String,
        durationSeconds: Double,
        widthPixels: Int,
        heightPixels: Int,
        nominalFrameRate: Double,
        hasTimecodeTrack: Bool,
        creationDate: Date?,
        codec: String?,
        fileSizeBytes: Int64
    ) throws {
        guard durationSeconds.isFinite,
              durationSeconds > 0,
              durationSeconds <= 48 * 60 * 60 else {
            throw CameraVideoInspectionValidationError.invalidDuration
        }
        guard nominalFrameRate.isFinite,
              nominalFrameRate > 0,
              nominalFrameRate <= 240 else {
            throw CameraVideoInspectionValidationError.invalidFrameRate
        }
        guard (1...16_384).contains(widthPixels),
              (1...16_384).contains(heightPixels) else {
            throw CameraVideoInspectionValidationError.invalidDimensions
        }
        guard fileSizeBytes >= 0 else {
            throw CameraVideoInspectionValidationError.invalidFileSize
        }

        self.fileName = String(fileName.prefix(255))
        self.durationSeconds = durationSeconds
        self.widthPixels = widthPixels
        self.heightPixels = heightPixels
        self.nominalFrameRate = nominalFrameRate
        self.hasTimecodeTrack = hasTimecodeTrack
        self.creationDate = creationDate
        self.codec = codec.map { String($0.prefix(32)) }
        self.fileSizeBytes = fileSizeBytes
    }

    var syncReadiness: CameraVideoSyncReadiness {
        if nominalFrameRate > 60.01 {
            return .qrRequiredHighFrameRate
        }
        return hasTimecodeTrack ? .timecodeAndQR : .qrRequiredNoTimecode
    }
}
