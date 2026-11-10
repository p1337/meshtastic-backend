import AVFoundation
import CoreMedia
import Foundation
import Vision

enum CameraVideoQRScannerError: LocalizedError {
    case inaccessibleFile
    case noReadableFrames

    var errorDescription: String? {
        switch self {
        case .inaccessibleFile:
            return "Die ausgewählte Videodatei kann nicht für die QR-Suche gelesen werden."
        case .noReadableFrames:
            return "Aus der Videodatei konnten keine Bilder für die QR-Suche gelesen werden."
        }
    }
}

enum CameraVideoQRScanner {
    static func scan(url: URL, durationSeconds: Double) async throws -> CameraVideoQRScanResult {
        let plan = try CameraVideoScanPlan.make(durationSeconds: durationSeconds)
        return try await Task.detached(priority: .userInitiated) {
            try scanSynchronously(url: url, plan: plan)
        }.value
    }

    private static func scanSynchronously(
        url: URL,
        plan: CameraVideoScanPlan
    ) throws -> CameraVideoQRScanResult {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        guard url.isFileURL,
              FileManager.default.isReadableFile(atPath: url.path) else {
            throw CameraVideoQRScannerError.inaccessibleFile
        }

        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1_920, height: 1_920)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)

        var detections: [CameraVideoQRDetection] = []
        var ignoredQRCodeCount = 0
        var scannedFrameCount = 0

        for timestamp in plan.timestamps {
            try Task.checkCancellation()
            var actualTime = CMTime.invalid
            guard let image = try? generator.copyCGImage(
                at: CMTime(seconds: timestamp, preferredTimescale: 600),
                actualTime: &actualTime
            ) else { continue }
            scannedFrameCount += 1

            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            guard (try? handler.perform([request])) != nil else { continue }
            let actualSeconds = CMTimeGetSeconds(actualTime)
            let pts = actualSeconds.isFinite ? actualSeconds : timestamp

            for observation in request.results ?? [] {
                guard let text = observation.payloadStringValue,
                      let data = text.data(using: .utf8),
                      let payload = try? CameraSyncPayload.decodeValidated(from: data) else {
                    ignoredQRCodeCount += 1
                    continue
                }
                detections.append(
                    CameraVideoQRDetection(payload: payload, videoPTSSeconds: pts)
                )
            }
        }

        guard scannedFrameCount > 0 else {
            throw CameraVideoQRScannerError.noReadableFrames
        }
        return CameraVideoQRScanResult.make(
            detections: detections,
            scannedFrameCount: scannedFrameCount,
            ignoredQRCodeCount: ignoredQRCodeCount
        )
    }
}
