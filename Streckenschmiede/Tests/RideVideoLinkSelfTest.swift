import Foundation

private func videoLinkExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    guard condition() else {
        fputs("Ride video link self-test failed: \(message)\n", stderr)
        exit(1)
    }
}

@main
enum RideVideoLinkSelfTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ride-video-links-\(UUID().uuidString)", isDirectory: true)
        let storeURL = root.appendingPathComponent("links.json")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let rideID = UUID()
        let first = makeLink(rideID: rideID, fileName: "DJI_0001.MP4")
        let stored = try RideVideoLinkStore.upsert(first, storeURL: storeURL)
        videoLinkExpect(stored == [first], "atomic first roundtrip")
        let rideLinks = try RideVideoLinkStore.links(for: rideID, storeURL: storeURL)
        videoLinkExpect(rideLinks == [first], "ride lookup")

        let adjusted = first.replacingManualOffsetCorrectionSeconds(1.2)
        videoLinkExpect(adjusted.isValid, "bounded manual correction accepted")
        videoLinkExpect(
            abs(adjusted.effectiveOffsetSeconds - 11.2) < 0.000_001,
            "manual correction contributes to effective offset"
        )
        let adjustedRoundtrip = try RideVideoLinkStore.upsert(adjusted, storeURL: storeURL)
        videoLinkExpect(adjustedRoundtrip == [adjusted], "manual correction roundtrip")

        let excessiveCorrection = first.replacingManualOffsetCorrectionSeconds(30.1)
        videoLinkExpect(!excessiveCorrection.isValid, "excessive manual correction rejected")

        let replacement = makeLink(
            id: UUID(),
            rideID: rideID,
            fileName: "DJI_0001.MP4",
            createdAt: first.createdAt.addingTimeInterval(5)
        )
        let replaced = try RideVideoLinkStore.upsert(replacement, storeURL: storeURL)
        videoLinkExpect(replaced == [replacement], "same ride and media replace stale bookmark")

        let otherRide = makeLink(rideID: UUID(), fileName: "DJI_0001.MP4")
        let twoRides = try RideVideoLinkStore.upsert(otherRide, storeURL: storeURL)
        videoLinkExpect(twoRides.count == 2, "same file metadata may belong to separate ride")

        let afterDelete = try RideVideoLinkStore.delete(id: replacement.id, storeURL: storeURL)
        videoLinkExpect(afterDelete == [otherRide], "delete removes only metadata link")

        var invalid = makeLink(rideID: rideID, fileName: "DJI_0002.MP4")
        invalid = RideVideoLink(
            id: invalid.id,
            rideID: invalid.rideID,
            createdAt: invalid.createdAt,
            bookmarkData: Data(),
            metadata: invalid.metadata,
            anchors: invalid.anchors,
            scale: invalid.scale,
            offsetSeconds: invalid.offsetSeconds,
            manualOffsetCorrectionSeconds: invalid.manualOffsetCorrectionSeconds,
            driftPPM: invalid.driftPPM,
            rmsResidualSeconds: invalid.rmsResidualSeconds,
            quality: invalid.quality
        )
        videoLinkExpect(!invalid.isValid, "empty bookmark rejected")

        try Data("not-json".utf8).write(to: storeURL, options: .atomic)
        do {
            _ = try RideVideoLinkStore.load(storeURL: storeURL)
            videoLinkExpect(false, "corrupt store rejected")
        } catch {
            videoLinkExpect(true, "corrupt store closes safely")
        }

        print("Ride video link self-test passed")
    }

    private static func makeLink(
        id: UUID = UUID(),
        rideID: UUID,
        fileName: String,
        createdAt: Date = Date(timeIntervalSince1970: 1_800_000_000)
    ) -> RideVideoLink {
        RideVideoLink(
            id: id,
            rideID: rideID,
            createdAt: createdAt,
            bookmarkData: Data([1, 2, 3]),
            metadata: RideVideoMetadata(
                fileName: fileName,
                durationSeconds: 100,
                widthPixels: 3_840,
                heightPixels: 2_160,
                nominalFrameRate: 30,
                hasTimecodeTrack: true,
                creationDate: Date(timeIntervalSince1970: 1_799_999_900),
                codec: "hvc1",
                fileSizeBytes: 4_000_000_000
            ),
            anchors: [
                RideVideoAnchorRecord(
                    sequence: 1,
                    event: "start",
                    videoPTSSeconds: 5,
                    rideElapsedMilliseconds: 15_000
                ),
                RideVideoAnchorRecord(
                    sequence: 2,
                    event: "end",
                    videoPTSSeconds: 95,
                    rideElapsedMilliseconds: 105_000
                )
            ],
            scale: 1,
            offsetSeconds: 10,
            manualOffsetCorrectionSeconds: nil,
            driftPPM: 0,
            rmsResidualSeconds: 0,
            quality: .exact
        )
    }
}
