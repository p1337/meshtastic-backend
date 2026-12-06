import Foundation

private func playbackExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    guard condition() else {
        fputs("Ride video playback self-test failed: \(message)\n", stderr)
        exit(1)
    }
}

private func playbackPoint(
    elapsed: Double,
    latitude: Double,
    longitude: Double = 9,
    speed: Double? = nil,
    heartRate: Double? = nil
) -> RideVideoTelemetryPoint {
    RideVideoTelemetryPoint(
        rideElapsedSeconds: elapsed,
        latitude: latitude,
        longitude: longitude,
        elevationMeters: 250 + elapsed,
        speedKmh: speed,
        heartRateBpm: heartRate,
        cadenceRpm: 88,
        powerWatts: 240,
        temperatureCelsius: 18
    )
}

@main
enum RideVideoPlaybackCoreSelfTest {
    static func main() throws {
        try testAlignmentAndInterpolation()
        try testVisibleGPSGap()
        try testBeforeAndAfterRide()
        try testGPXTimelineBuilder()
        testInvalidInputs()
        try testRealVideoDistanceCourse()
        print("Ride video playback and distance-driven course self-test passed")
    }

    private static func testAlignmentAndInterpolation() throws {
        let timeline = try RideVideoPlaybackTimeline(points: [
            playbackPoint(elapsed: 10, latitude: 48, speed: 18, heartRate: 120),
            playbackPoint(elapsed: 20, latitude: 48.01, speed: 28, heartRate: 140)
        ])
        let position = try timeline.position(
            videoPTSSeconds: 10,
            scale: 1.001,
            offsetSeconds: 4.99
        )
        playbackExpect(position.availability == .available, "aligned frame available")
        playbackExpect(abs(position.rideElapsedSeconds - 15) < 0.000_001, "scale and offset")
        playbackExpect(abs((position.sample?.latitude ?? 0) - 48.005) < 0.000_001, "GPS interpolation")
        playbackExpect(abs((position.sample?.speedKmh ?? 0) - 23) < 0.000_001, "speed interpolation")
        playbackExpect(position.sample?.heartRateBpm == 130, "sensor interpolation")
    }

    private static func testVisibleGPSGap() throws {
        let timeline = try RideVideoPlaybackTimeline(points: [
            playbackPoint(elapsed: 0, latitude: 48),
            playbackPoint(elapsed: 40, latitude: 48.04)
        ])
        let position = try timeline.position(videoPTSSeconds: 20, scale: 1, offsetSeconds: 0)
        playbackExpect(position.availability == .gpsGap, "large gap must be visible")
        playbackExpect(position.sample == nil, "large gap must not invent a position")
        playbackExpect(position.gpsGapSeconds == 40, "gap duration")
    }

    private static func testBeforeAndAfterRide() throws {
        let timeline = try RideVideoPlaybackTimeline(points: [
            playbackPoint(elapsed: 10, latitude: 48),
            playbackPoint(elapsed: 20, latitude: 48.01)
        ])
        let before = try timeline.position(videoPTSSeconds: 0, scale: 1, offsetSeconds: 5)
        let after = try timeline.position(videoPTSSeconds: 30, scale: 1, offsetSeconds: 0)
        playbackExpect(before.availability == .beforeRide && before.sample == nil, "video before ride")
        playbackExpect(after.availability == .afterRide && after.sample == nil, "video after ride")
    }

    private static func testGPXTimelineBuilder() throws {
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        var firstExtensions = GPXPointExtensions()
        firstExtensions.speedMetersPerSecond = 5
        firstExtensions.heartRateBpm = 130
        let document = GPXDocument(
            version: "1.1",
            creator: "test",
            waypoints: [],
            routes: [],
            tracks: [GPXTrack(name: nil, detail: nil, segments: [
                GPXTrackSegment(points: [
                    GPXPoint(
                        latitude: 48,
                        longitude: 9,
                        elevationMeters: 300,
                        timestamp: start.addingTimeInterval(2),
                        extensions: firstExtensions
                    ),
                    GPXPoint(
                        latitude: 48.0001,
                        longitude: 9,
                        elevationMeters: 301,
                        timestamp: start.addingTimeInterval(4)
                    )
                ])
            ])]
        )
        let timeline = try RideVideoPlaybackTimeline.make(from: document, rideStartedAt: start)
        playbackExpect(timeline.points.count == 2, "timed GPX points")
        playbackExpect(timeline.points[0].rideElapsedSeconds == 2, "ride start is time origin")
        playbackExpect(timeline.points[0].speedKmh == 18, "explicit GPX speed")
        playbackExpect((timeline.points[1].speedKmh ?? 0) > 15, "derived GPX speed")
        playbackExpect(timeline.points[0].heartRateBpm == 130, "GPX sensors")
    }

    private static func testRealVideoDistanceCourse() throws {
        let timeline = try RideVideoPlaybackTimeline(points: [
            playbackPoint(elapsed: 0, latitude: 48),
            playbackPoint(elapsed: 10, latitude: 48.0005),
            playbackPoint(elapsed: 20, latitude: 48.0005),
            playbackPoint(elapsed: 30, latitude: 48.0015),
            playbackPoint(elapsed: 40, latitude: 48.002)
        ])
        let course = try RealVideoDistanceCourse(timeline: timeline, scale: 1, offset: 5, duration: 30)
        playbackExpect(abs(course.startVideoSeconds) < 0.001 && abs(course.endVideoSeconds-30) < 0.001,
                       "clip starts and ends at actual footage coverage")
        playbackExpect(abs(course.knots.first!.latitude-48.00025) < 0.000001, "clip start interpolates timed GPS")
        playbackExpect(abs(course.knots.last!.latitude-48.00175) < 0.000001, "clip end interpolates timed GPS")
        let midpoint = course.position(atMeters: course.distanceMeters*0.5)
        playbackExpect(midpoint.videoSeconds > 15 && midpoint.videoSeconds < 30, "distance selects variable source time")
        let stop = course.position(atMeters: course.knots[1].meters)
        playbackExpect(stop.videoSeconds >= 15, "stationary duplicate distance skips standing time")
        playbackExpect(course.position(atMeters: course.distanceMeters+100).videoSeconds == course.endVideoSeconds,
                       "never advance beyond available video")
        playbackExpect(RealVideoDistanceCourse.playbackRate(trainerMetersPerSecond: 5, referenceMetersPerSecond: 10) == 0.5,
                       "half reference speed plays at half speed")
        playbackExpect(RealVideoDistanceCourse.playbackRate(trainerMetersPerSecond: 0, referenceMetersPerSecond: 10) == 0,
                       "stop pauses playback")
        let late = try RealVideoDistanceCourse(timeline: timeline, scale: 1, offset: 15, duration: 100)
        playbackExpect(late.endVideoSeconds == 25, "video beyond route end is trimmed")
        do {
            _ = try RealVideoDistanceCourse(timeline: timeline, scale: 1, offset: 100, duration: 20)
            playbackExpect(false, "non-overlapping clips refused")
        } catch { }
        let sparse = try RideVideoPlaybackTimeline(points: [
            playbackPoint(elapsed: 0, latitude: 48),
            playbackPoint(elapsed: 40, latitude: 48.001)
        ])
        let sparseCourse = try RealVideoDistanceCourse(timeline: sparse, scale: 1, offset: 0, duration: 40)
        playbackExpect(sparseCourse.hasGPSGaps, "long gaps explicitly marked approximate")
    }

    private static func testInvalidInputs() {
        do {
            _ = try RideVideoPlaybackTimeline(points: [
                playbackPoint(elapsed: 10, latitude: 48),
                playbackPoint(elapsed: 10, latitude: 48.01)
            ])
            playbackExpect(false, "nonmonotone timeline rejected")
        } catch {
            playbackExpect(true, "nonmonotone timeline closes safely")
        }

        do {
            let timeline = try RideVideoPlaybackTimeline(points: [
                playbackPoint(elapsed: 0, latitude: 48)
            ])
            _ = try timeline.position(videoPTSSeconds: .nan, scale: 1, offsetSeconds: 0)
            playbackExpect(false, "invalid PTS rejected")
        } catch {
            playbackExpect(true, "invalid alignment closes safely")
        }
    }
}
