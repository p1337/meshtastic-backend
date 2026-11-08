import Foundation

private func alignmentExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    guard condition() else {
        FileHandle.standardError.write(Data("Camera sync alignment test failed: \(message)\n".utf8))
        exit(1)
    }
}

private func alignmentExpectNear(
    _ actual: Double,
    _ expected: Double,
    tolerance: Double,
    _ message: String
) {
    alignmentExpect(abs(actual - expected) <= tolerance, "\(message): \(actual) != \(expected)")
}

private func expectAlignmentError(
    _ expected: CameraSyncAlignmentError,
    _ operation: () throws -> Void,
    _ message: String
) {
    do {
        try operation()
        alignmentExpect(false, message)
    } catch let error as CameraSyncAlignmentError {
        alignmentExpect(error == expected, "\(message): received \(error)")
    } catch {
        alignmentExpect(false, "\(message): unexpected error \(error)")
    }
}

@main
enum CameraSyncAlignmentSelfTest {
    static func main() throws {
        let rideID = UUID(uuidString: "01234567-89ab-cdef-0123-456789abcdef")!
        let offsetAnchors = [
            anchor(rideID: rideID, sequence: 0, video: 10, ride: 12_500),
            anchor(rideID: rideID, sequence: 1, video: 70, ride: 72_500)
        ]
        let offset = try CameraSyncAlignment.fit(anchors: offsetAnchors)
        alignmentExpectNear(offset.scale, 1, tolerance: 0.000_000_1, "offset-only scale")
        alignmentExpectNear(offset.offsetSeconds, 2.5, tolerance: 0.000_000_1, "offset-only intercept")
        alignmentExpectNear(offset.driftPPM, 0, tolerance: 0.001, "offset-only drift")
        alignmentExpect(offset.quality == .exact, "offset-only quality")
        alignmentExpect(offset.inlierCount == 2 && offset.outlierCount == 0, "offset-only inliers")
        alignmentExpectNear(
            offset.rideElapsedSeconds(atVideoPTS: 20)!,
            22.5,
            tolerance: 0.000_000_1,
            "video to ride conversion"
        )
        alignmentExpectNear(
            offset.videoPTSSeconds(atRideElapsedMilliseconds: 22_500)!,
            20,
            tolerance: 0.000_000_1,
            "ride to video conversion"
        )

        let driftScale = 1.000_120
        let driftOffset = 1.75
        let driftAnchors = [0.0, 300.0, 900.0, 1_800.0].enumerated().map { index, video in
            anchor(
                rideID: rideID,
                sequence: index,
                video: video,
                ride: Int64(((driftScale * video + driftOffset) * 1_000).rounded())
            )
        }
        let drift = try CameraSyncAlignment.fit(anchors: driftAnchors)
        alignmentExpectNear(drift.scale, driftScale, tolerance: 0.000_001, "positive drift scale")
        alignmentExpectNear(drift.driftPPM, 120, tolerance: 1, "positive drift ppm")
        alignmentExpect(drift.quality == .exact, "plausible drift quality")

        let robustAnchors = [
            anchor(rideID: rideID, sequence: 0, video: 0, ride: 2_000),
            anchor(rideID: rideID, sequence: 1, video: 60, ride: 62_010),
            anchor(rideID: rideID, sequence: 2, video: 120, ride: 122_020),
            anchor(rideID: rideID, sequence: 3, video: 180, ride: 182_600),
            anchor(rideID: rideID, sequence: 4, video: 240, ride: 242_040)
        ]
        let robust = try CameraSyncAlignment.fit(anchors: robustAnchors)
        alignmentExpect(robust.inlierCount == 4, "one monotonic timing outlier is excluded")
        alignmentExpect(robust.outlierCount == 1, "outlier count")
        alignmentExpectNear(robust.scale, 1.000_166_7, tolerance: 0.000_01, "robust scale")
        alignmentExpect(robust.quality == .exact, "robust fit quality")

        let reviewAnchors = [
            anchor(rideID: rideID, sequence: 0, video: 0, ride: 0),
            anchor(rideID: rideID, sequence: 1, video: 100, ride: 101_000)
        ]
        let review = try CameraSyncAlignment.fit(anchors: reviewAnchors)
        alignmentExpectNear(review.driftPPM, 10_000, tolerance: 0.001, "large drift")
        alignmentExpect(review.quality == .requiresManualReview, "large drift requires review")

        expectAlignmentError(.tooFewAnchors, {
            _ = try CameraSyncAlignment.fit(anchors: [offsetAnchors[0]])
        }, "one anchor cannot estimate drift")
        expectAlignmentError(.duplicateVideoTime, {
            _ = try CameraSyncAlignment.fit(anchors: [
                anchor(rideID: rideID, sequence: 0, video: 10, ride: 10_000),
                anchor(rideID: rideID, sequence: 1, video: 10, ride: 20_000)
            ])
        }, "duplicate PTS must fail")
        expectAlignmentError(.nonMonotonicRideTime, {
            _ = try CameraSyncAlignment.fit(anchors: [
                anchor(rideID: rideID, sequence: 0, video: 10, ride: 20_000),
                anchor(rideID: rideID, sequence: 1, video: 20, ride: 10_000)
            ])
        }, "non-monotonic ride time must fail")
        expectAlignmentError(.mixedRideIDs, {
            _ = try CameraSyncAlignment.fit(anchors: [
                offsetAnchors[0],
                anchor(rideID: UUID(), sequence: 1, video: 20, ride: 20_000)
            ])
        }, "mixed rides must fail")
        expectAlignmentError(.noConsensus, {
            _ = try CameraSyncAlignment.fit(
                anchors: [
                    anchor(rideID: rideID, sequence: 0, video: 0, ride: 0),
                    anchor(rideID: rideID, sequence: 1, video: 10, ride: 25_000),
                    anchor(rideID: rideID, sequence: 2, video: 20, ride: 80_000),
                    anchor(rideID: rideID, sequence: 3, video: 30, ride: 160_000)
                ],
                configuration: CameraSyncAlignmentConfiguration(
                    inlierToleranceSeconds: 0.050,
                    minimumInlierFraction: 0.75
                )
            )
        }, "inconsistent anchors must not produce an automatic mapping")

        print("Camera sync alignment self-test passed")
    }

    private static func anchor(
        rideID: UUID,
        sequence: Int,
        video: Double,
        ride: Int64
    ) -> CameraSyncAnchor {
        CameraSyncAnchor(
            rideID: rideID,
            sequence: sequence,
            event: sequence == 0 ? .start : .checkpoint,
            videoPTSSeconds: video,
            rideElapsedMilliseconds: ride
        )
    }
}

private extension CameraSyncAlignmentConfiguration {
    init(
        inlierToleranceSeconds: Double,
        minimumInlierFraction: Double
    ) {
        self.init()
        self.inlierToleranceSeconds = inlierToleranceSeconds
        self.minimumInlierFraction = minimumInlierFraction
    }
}
