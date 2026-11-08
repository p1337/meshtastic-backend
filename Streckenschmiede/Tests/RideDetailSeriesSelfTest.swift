import Foundation

private func detailExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Ride detail series test failed: \(message)\n".utf8))
        exit(1)
    }
}

private func point(
    latitude: Double,
    longitude: Double = 9,
    seconds: TimeInterval,
    elevation: Double? = nil,
    speed: Double? = nil,
    heartRate: Int? = nil,
    cadence: Int? = nil,
    power: Int? = nil
) -> GPXPoint {
    var extensions = GPXPointExtensions()
    extensions.speedMetersPerSecond = speed
    extensions.heartRateBpm = heartRate
    extensions.cadenceRpm = cadence
    extensions.powerWatts = power
    return GPXPoint(
        latitude: latitude,
        longitude: longitude,
        elevationMeters: elevation,
        timestamp: Date(timeIntervalSince1970: 2_000_000_000 + seconds),
        extensions: extensions
    )
}

@main
enum RideDetailSeriesSelfTest {
    static func main() {
        testMetricsAndDerivedSpeed()
        testSegmentBoundaryAndBadSamples()
        testDownsamplingPreservesEnds()
        print("Ride detail series self-test passed")
    }

    private static func testMetricsAndDerivedSpeed() {
        let document = GPXDocument(
            version: "1.1",
            creator: "test",
            waypoints: [],
            routes: [],
            tracks: [GPXTrack(name: nil, detail: nil, segments: [
                GPXTrackSegment(points: [
                    point(latitude: 48, seconds: 0, elevation: 250),
                    point(
                        latitude: 48.0001,
                        seconds: 2,
                        elevation: 252,
                        heartRate: 151,
                        cadence: 88,
                        power: 243
                    ),
                    point(latitude: 48.0002, seconds: 4, speed: 7.5)
                ])
            ])]
        )
        let series = RideDetailSeriesBuilder.make(from: document)
        detailExpect(series.samples.count == 3, "all points should be represented")
        detailExpect(series.totalDistanceMeters > 20, "distance should accumulate")
        detailExpect(series.totalElapsedSeconds == 4, "elapsed time should use GPX timestamps")
        detailExpect((series.samples[1].speedKmh ?? 0) > 15, "missing speed should be derived")
        detailExpect(
            abs((series.samples[2].speedKmh ?? 0) - 27) < 0.001,
            "explicit speed should take precedence"
        )
        detailExpect(series.samples[1].heartRateBpm == 151, "heart rate extension")
        detailExpect(series.samples[1].cadenceRpm == 88, "cadence extension")
        detailExpect(series.samples[1].powerWatts == 243, "power extension")
        detailExpect(series.hasElevation && series.hasSpeed, "availability flags")
    }

    private static func testSegmentBoundaryAndBadSamples() {
        var bad = point(latitude: 49, seconds: 1, speed: 99, heartRate: 999, cadence: -1, power: -5)
        bad.timestamp = Date(timeIntervalSince1970: 1_999_999_999)
        let document = GPXDocument(
            version: "1.1",
            creator: "test",
            waypoints: [],
            routes: [],
            tracks: [GPXTrack(name: nil, detail: nil, segments: [
                GPXTrackSegment(points: [point(latitude: 48, seconds: 0)]),
                GPXTrackSegment(points: [bad])
            ])]
        )
        let series = RideDetailSeriesBuilder.make(from: document)
        detailExpect(series.totalDistanceMeters == 0, "separate track segments must not be bridged")
        detailExpect(series.samples[1].elapsedSeconds == 0, "nonmonotone time must not move backwards")
        detailExpect(series.samples[1].speedKmh == nil, "implausible speed must be rejected")
        detailExpect(series.samples[1].heartRateBpm == nil, "implausible heart rate")
        detailExpect(series.samples[1].cadenceRpm == nil, "implausible cadence")
        detailExpect(series.samples[1].powerWatts == nil, "implausible power")
    }

    private static func testDownsamplingPreservesEnds() {
        let points = (0..<100).map { index in
            point(latitude: 48 + Double(index) * 0.00001, seconds: Double(index))
        }
        let document = GPXDocument(
            version: "1.1",
            creator: "test",
            waypoints: [],
            routes: [GPXRoute(name: nil, detail: nil, points: points)],
            tracks: []
        )
        let series = RideDetailSeriesBuilder.make(from: document, maximumSamples: 10)
        detailExpect(series.samples.count == 10, "chart sample limit")
        detailExpect(series.samples.first?.id == 0, "first sample preserved")
        detailExpect(series.samples.last?.id == 99, "last sample preserved")
        detailExpect(series.totalElapsedSeconds == 99, "summary must use all points")
    }
}
