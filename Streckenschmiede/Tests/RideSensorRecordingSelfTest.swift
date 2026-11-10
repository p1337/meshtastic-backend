import Foundation

private func sensorRecordingExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    guard condition() else {
        FileHandle.standardError.write(Data("Ride sensor recording test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum RideSensorRecordingSelfTest {
    static func main() throws {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let snapshot = RideSensorSnapshotPolicy.snapshot(
            at: now,
            heartRateBpm: 148,
            heartRateUpdatedAt: now.addingTimeInterval(-2),
            cadenceRpm: 89.6,
            cadenceUpdatedAt: now.addingTimeInterval(-5),
            powerWatts: 274,
            powerUpdatedAt: now.addingTimeInterval(0.5),
            temperatureCelsius: 12.5,
            temperatureUpdatedAt: now.addingTimeInterval(-299)
        )
        sensorRecordingExpect(snapshot.heartRateBpm == 148, "fresh heart rate")
        sensorRecordingExpect(snapshot.cadenceRpm == 90, "rounded fresh cadence")
        sensorRecordingExpect(snapshot.powerWatts == 274, "receive-order tolerance")
        sensorRecordingExpect(snapshot.temperatureCelsius == 12.5, "slow temperature cadence")

        let stale = RideSensorSnapshotPolicy.snapshot(
            at: now,
            heartRateBpm: 148,
            heartRateUpdatedAt: now.addingTimeInterval(-5.01),
            cadenceRpm: 90,
            cadenceUpdatedAt: now.addingTimeInterval(-20),
            powerWatts: 274,
            powerUpdatedAt: now.addingTimeInterval(2),
            temperatureCelsius: 12.5,
            temperatureUpdatedAt: now.addingTimeInterval(-301)
        )
        sensorRecordingExpect(stale == .empty, "stale and future values omitted")

        let invalid = RideSensorSnapshotPolicy.snapshot(
            at: now,
            heartRateBpm: 999,
            heartRateUpdatedAt: now,
            cadenceRpm: .infinity,
            cadenceUpdatedAt: now,
            powerWatts: -1,
            powerUpdatedAt: now,
            temperatureCelsius: 120,
            temperatureUpdatedAt: now
        )
        sensorRecordingExpect(invalid == .empty, "implausible values omitted")

        let sample = RideSample(
            latitude: 48,
            longitude: 9,
            altitude: 312,
            horizontalAccuracy: 5,
            verticalAccuracy: 7,
            speedMetersPerSecond: 8.25,
            courseDegrees: 90,
            timestamp: now,
            heartRateBpm: snapshot.heartRateBpm,
            cadenceRpm: snapshot.cadenceRpm,
            powerWatts: snapshot.powerWatts,
            temperatureCelsius: snapshot.temperatureCelsius
        )
        let point = RideSampleGPXMapper.point(from: sample)
        sensorRecordingExpect(point.extensions.speedMetersPerSecond == 8.25, "GPS speed mapped")
        sensorRecordingExpect(point.extensions.heartRateBpm == 148, "heart rate mapped")
        sensorRecordingExpect(point.extensions.cadenceRpm == 90, "cadence mapped")
        sensorRecordingExpect(point.extensions.powerWatts == 274, "power mapped")
        sensorRecordingExpect(point.extensions.temperatureCelsius == 12.5, "temperature mapped")

        let encoded = try GPXCodec.encode(GPXDocument(
            version: "1.1",
            creator: "Streckenschmiede-Test",
            waypoints: [],
            routes: [],
            tracks: [GPXTrack(
                name: "Telemetry",
                detail: nil,
                segments: [GPXTrackSegment(points: [point])]
            )]
        ))
        let roundTrip = try GPXCodec.parse(data: encoded)
            .tracks[0].segments[0].points[0].extensions
        sensorRecordingExpect(roundTrip == point.extensions, "GPX telemetry roundtrip")
        print("Ride sensor recording self-test passed")
    }
}
