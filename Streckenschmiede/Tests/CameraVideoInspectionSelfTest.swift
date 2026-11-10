import Foundation

private func inspectionExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    guard condition() else {
        fputs("Camera video inspection self-test failed: \(message)\n", stderr)
        exit(1)
    }
}

@main
enum CameraVideoInspectionSelfTest {
    static func main() throws {
        let timecode = try makeInspection(frameRate: 59.94, hasTimecode: true)
        inspectionExpect(timecode.syncReadiness == .timecodeAndQR, "timecode below 60 fps")

        let noTimecode = try makeInspection(frameRate: 50, hasTimecode: false)
        inspectionExpect(noTimecode.syncReadiness == .qrRequiredNoTimecode, "QR without timecode")

        let highFrameRate = try makeInspection(frameRate: 120, hasTimecode: true)
        inspectionExpect(
            highFrameRate.syncReadiness == .qrRequiredHighFrameRate,
            "high-frame-rate rule overrides advertised timecode"
        )

        do {
            _ = try makeInspection(frameRate: .nan, hasTimecode: false)
            inspectionExpect(false, "NaN frame rate rejected")
        } catch CameraVideoInspectionValidationError.invalidFrameRate {
            // Expected.
        }

        do {
            _ = try CameraVideoInspection(
                fileName: "broken.mp4",
                durationSeconds: 0,
                widthPixels: 3_840,
                heightPixels: 2_160,
                nominalFrameRate: 30,
                hasTimecodeTrack: false,
                creationDate: nil,
                codec: nil,
                fileSizeBytes: 1
            )
            inspectionExpect(false, "zero duration rejected")
        } catch CameraVideoInspectionValidationError.invalidDuration {
            // Expected.
        }

        print("Camera video inspection self-test passed")
    }

    private static func makeInspection(
        frameRate: Double,
        hasTimecode: Bool
    ) throws -> CameraVideoInspection {
        try CameraVideoInspection(
            fileName: "DJI_001.mp4",
            durationSeconds: 3_600,
            widthPixels: 3_840,
            heightPixels: 2_160,
            nominalFrameRate: frameRate,
            hasTimecodeTrack: hasTimecode,
            creationDate: Date(timeIntervalSince1970: 1_700_000_000),
            codec: "hvc1",
            fileSizeBytes: 4_000_000_000
        )
    }
}
