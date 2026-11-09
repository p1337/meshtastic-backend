import Foundation

private func statisticsExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Ride statistics test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum RideStatisticsCoreSelfTest {
    static func main() {
        testRangesTotalsAndBuckets()
        testCustomInclusiveDays()
        testRecords()
        print("Ride statistics self-test passed")
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private static func date(_ value: String) -> Date {
        ISO8601DateFormatter().date(from: value)!
    }

    private static var entries: [RideArchiveEntry] {
        [
            entry(id: 1, start: "2026-11-02T09:00:00Z", distance: 10_000, riding: 1_800, maximum: 31, ascent: 120),
            entry(id: 2, start: "2026-11-07T09:00:00Z", distance: 20_000, riding: 3_600, maximum: 44, ascent: 410),
            entry(id: 3, start: "2026-11-08T23:30:00Z", distance: 30_000, riding: 7_200, maximum: 38, ascent: 260),
            entry(id: 4, start: "2026-11-09T00:00:00Z", distance: 40_000, riding: 7_200, maximum: 52, ascent: 800),
            entry(id: 5, start: "2026-10-15T12:00:00Z", distance: 5_000, riding: 1_800, maximum: 22, ascent: 40)
        ]
    }

    private static func entry(
        id: Int,
        start: String,
        distance: Double,
        riding: Int,
        maximum: Double,
        ascent: Double
    ) -> RideArchiveEntry {
        let startedAt = date(start)
        return RideArchiveEntry(
            dayIdentifier: String(start.prefix(10)),
            rideID: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", id))!,
            startedAt: startedAt,
            updatedAt: startedAt.addingTimeInterval(TimeInterval(riding)),
            distanceMeters: distance,
            totalSeconds: riding + 300,
            ridingSeconds: riding,
            pausedSeconds: 300,
            maximumSpeedKmh: maximum,
            ascentMeters: ascent,
            descentMeters: ascent - 10,
            pointCount: 100,
            gpxFileName: "Fahrt-2026-11-02-090000-\(id).gpx"
        )
    }

    private static func testRangesTotalsAndBuckets() {
        let range = RideStatisticsCore.range(
            for: .week,
            referenceDate: date("2026-11-08T12:00:00Z"),
            calendar: calendar
        )!
        statisticsExpect(range.start == date("2026-11-02T00:00:00Z"), "ISO week must start Monday")
        statisticsExpect(range.end == date("2026-11-09T00:00:00Z"), "week end must be exclusive")

        let summary = RideStatisticsCore.summary(entries: entries, range: range, calendar: calendar)
        statisticsExpect(summary.rideCount == 3, "exclusive week boundary")
        statisticsExpect(summary.distanceMeters == 60_000, "distance total")
        statisticsExpect(summary.ridingSeconds == 12_600, "riding time total")
        statisticsExpect(abs(summary.averageSpeedKmh - 17.142857) < 0.001, "weighted average speed")
        statisticsExpect(summary.maximumSpeedKmh == 44, "period maximum")
        statisticsExpect(summary.ascentMeters == 790, "ascent total")
        statisticsExpect(summary.bucketUnit == .day, "week should group by day")
        statisticsExpect(summary.buckets.count == 3, "three occupied day buckets")

        let yearRange = RideStatisticsCore.range(
            for: .year,
            referenceDate: date("2026-11-08T12:00:00Z"),
            calendar: calendar
        )!
        let year = RideStatisticsCore.summary(entries: entries, range: yearRange, calendar: calendar)
        statisticsExpect(year.bucketUnit == .month, "year should group by month")
        statisticsExpect(year.buckets.count == 2, "October and November buckets")
    }

    private static func testCustomInclusiveDays() {
        let range = RideStatisticsCore.customRange(
            startDay: date("2026-11-08T18:00:00Z"),
            endDay: date("2026-11-07T03:00:00Z"),
            calendar: calendar
        )!
        statisticsExpect(range.start == date("2026-11-07T00:00:00Z"), "custom range sorts dates")
        statisticsExpect(range.end == date("2026-11-09T00:00:00Z"), "custom end day is inclusive")
        let summary = RideStatisticsCore.summary(entries: entries, range: range, calendar: calendar)
        statisticsExpect(summary.rideCount == 2, "both custom days included")
        statisticsExpect(summary.distanceMeters == 50_000, "custom distance")
    }

    private static func testRecords() {
        let records = RideStatisticsCore.records(entries: entries)
        statisticsExpect(records.longestDistance?.distanceMeters == 40_000, "longest distance")
        statisticsExpect(records.longestDuration?.rideID == entries[3].rideID, "latest duration tie wins")
        statisticsExpect(records.fastestAverage?.rideID == entries[3].rideID, "fastest weighted ride")
        statisticsExpect(records.highestMaximumSpeed?.maximumSpeedKmh == 52, "top speed")
        statisticsExpect(records.highestAscent?.ascentMeters == 800, "highest ascent")
    }
}
