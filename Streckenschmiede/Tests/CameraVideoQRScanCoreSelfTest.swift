import Foundation

private func qrScanExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    guard condition() else {
        fputs("Camera video QR scan core self-test failed: \(message)\n", stderr)
        exit(1)
    }
}

@main
enum CameraVideoQRScanCoreSelfTest {
    static func main() throws {
        let short = try CameraVideoScanPlan.make(durationSeconds: 8)
        qrScanExpect(short.timestamps.first == 0, "short clip starts at zero")
        qrScanExpect(abs((short.timestamps.last ?? 0) - 7.999) < 0.001, "short clip includes end")
        qrScanExpect(short.timestamps == short.timestamps.sorted(), "timestamps sorted")
        qrScanExpect(Set(short.timestamps).count == short.timestamps.count, "timestamps unique")

        let long = try CameraVideoScanPlan.make(durationSeconds: 10_800)
        qrScanExpect(long.timestamps.count <= 240, "long clip frame budget")
        qrScanExpect(long.timestamps.contains(0.5), "dense leading window")
        qrScanExpect(long.timestamps.contains { $0 > 5_000 && $0 < 6_000 }, "interior sampling")
        qrScanExpect(long.timestamps.contains { $0 > 10_790 }, "dense trailing window")

        do {
            _ = try CameraVideoScanPlan.make(durationSeconds: .nan)
            qrScanExpect(false, "NaN duration rejected")
        } catch CameraVideoScanPlanError.invalidDuration {
            // Expected.
        }

        let rideID = UUID(uuidString: "123e4567-e89b-12d3-a456-426614174000")!
        let start = CameraSyncPayload.make(
            rideID: rideID,
            event: .start,
            sequence: 1,
            date: Date(timeIntervalSince1970: 1_700_000_000),
            rideElapsedMilliseconds: 10_000,
            latitude: nil,
            longitude: nil,
            horizontalAccuracy: nil,
            includeGPS: false
        )
        let end = CameraSyncPayload.make(
            rideID: rideID,
            event: .end,
            sequence: 2,
            date: Date(timeIntervalSince1970: 1_700_000_100),
            rideElapsedMilliseconds: 110_000,
            latitude: nil,
            longitude: nil,
            horizontalAccuracy: nil,
            includeGPS: false
        )
        let result = CameraVideoQRScanResult.make(
            detections: [
                CameraVideoQRDetection(payload: start, videoPTSSeconds: 10.4),
                CameraVideoQRDetection(payload: start, videoPTSSeconds: 10.0),
                CameraVideoQRDetection(payload: end, videoPTSSeconds: 110.0)
            ],
            scannedFrameCount: 23,
            ignoredQRCodeCount: 2
        )
        qrScanExpect(result.anchorCount == 2, "repeated filmed QR deduplicated")
        qrScanExpect(result.primaryRide?.anchors.first?.videoPTSSeconds == 10.0, "earliest frame retained")
        qrScanExpect(result.primaryRide?.alignment != nil, "two anchors align")
        qrScanExpect(result.scannedFrameCount == 23, "frame count retained")
        qrScanExpect(result.ignoredQRCodeCount == 2, "ignored QR count retained")

        print("Camera video QR scan core self-test passed")
    }
}
