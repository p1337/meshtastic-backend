import Foundation

enum RideStatisticsPeriod: String, CaseIterable, Identifiable {
    case week
    case month
    case year
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week: return "Woche"
        case .month: return "Monat"
        case .year: return "Jahr"
        case .custom: return "Frei"
        }
    }
}

struct RideStatisticsRange: Equatable {
    let start: Date
    let end: Date

    init?(start: Date, end: Date) {
        guard start < end else { return nil }
        self.start = start
        self.end = end
    }

    func contains(_ date: Date) -> Bool {
        date >= start && date < end
    }
}

enum RideStatisticsBucketUnit: Equatable {
    case day
    case month
}

struct RideStatisticsBucket: Equatable, Identifiable {
    let start: Date
    let rideCount: Int
    let distanceMeters: Double
    let ridingSeconds: Int
    let ascentMeters: Double

    var id: Date { start }
}

struct RideStatisticsSummary: Equatable {
    let rideCount: Int
    let distanceMeters: Double
    let totalSeconds: Int
    let ridingSeconds: Int
    let pausedSeconds: Int
    let ascentMeters: Double
    let descentMeters: Double
    let maximumSpeedKmh: Double
    let buckets: [RideStatisticsBucket]
    let bucketUnit: RideStatisticsBucketUnit

    var averageSpeedKmh: Double {
        ridingSeconds > 0 ? distanceMeters / Double(ridingSeconds) * 3.6 : 0
    }
}

struct RideStatisticsRecords: Equatable {
    let longestDistance: RideArchiveEntry?
    let longestDuration: RideArchiveEntry?
    let fastestAverage: RideArchiveEntry?
    let highestMaximumSpeed: RideArchiveEntry?
    let highestAscent: RideArchiveEntry?
}

enum RideStatisticsCore {
    static func range(
        for period: RideStatisticsPeriod,
        referenceDate: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent
    ) -> RideStatisticsRange? {
        let component: Calendar.Component
        switch period {
        case .week:
            component = .weekOfYear
        case .month:
            component = .month
        case .year:
            component = .year
        case .custom:
            return nil
        }
        guard let interval = calendar.dateInterval(of: component, for: referenceDate) else {
            return nil
        }
        return RideStatisticsRange(start: interval.start, end: interval.end)
    }

    static func customRange(
        startDay: Date,
        endDay: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> RideStatisticsRange? {
        let firstDay = min(startDay, endDay)
        let lastDay = max(startDay, endDay)
        let start = calendar.startOfDay(for: firstDay)
        guard let inclusiveEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: lastDay)) else {
            return nil
        }
        return RideStatisticsRange(start: start, end: inclusiveEnd)
    }

    static func summary(
        entries: [RideArchiveEntry],
        range: RideStatisticsRange,
        calendar: Calendar = .autoupdatingCurrent
    ) -> RideStatisticsSummary {
        let filtered = entries.filter { $0.isValid && range.contains($0.startedAt) }
        let bucketUnit: RideStatisticsBucketUnit = range.end.timeIntervalSince(range.start) > 62 * 86_400
            ? .month
            : .day
        let grouped = Dictionary(grouping: filtered) { entry in
            bucketStart(for: entry.startedAt, unit: bucketUnit, calendar: calendar)
        }
        let buckets = grouped.keys.sorted().map { start in
            let rides = grouped[start] ?? []
            return RideStatisticsBucket(
                start: start,
                rideCount: rides.count,
                distanceMeters: rides.reduce(0) { $0 + $1.distanceMeters },
                ridingSeconds: rides.reduce(0) { $0 + $1.ridingSeconds },
                ascentMeters: rides.reduce(0) { $0 + $1.ascentMeters }
            )
        }
        return RideStatisticsSummary(
            rideCount: filtered.count,
            distanceMeters: filtered.reduce(0) { $0 + $1.distanceMeters },
            totalSeconds: filtered.reduce(0) { $0 + $1.totalSeconds },
            ridingSeconds: filtered.reduce(0) { $0 + $1.ridingSeconds },
            pausedSeconds: filtered.reduce(0) { $0 + $1.pausedSeconds },
            ascentMeters: filtered.reduce(0) { $0 + $1.ascentMeters },
            descentMeters: filtered.reduce(0) { $0 + $1.descentMeters },
            maximumSpeedKmh: filtered.map(\.maximumSpeedKmh).max() ?? 0,
            buckets: buckets,
            bucketUnit: bucketUnit
        )
    }

    static func records(entries: [RideArchiveEntry]) -> RideStatisticsRecords {
        let valid = entries.filter(\.isValid)
        return RideStatisticsRecords(
            longestDistance: maximumEntry(in: valid, value: { $0.distanceMeters }),
            longestDuration: maximumEntry(in: valid, value: { Double($0.ridingSeconds) }),
            fastestAverage: maximumEntry(
                in: valid.filter { $0.ridingSeconds > 0 && $0.distanceMeters > 0 },
                value: { $0.averageSpeedKmh }
            ),
            highestMaximumSpeed: maximumEntry(in: valid, value: { $0.maximumSpeedKmh }),
            highestAscent: maximumEntry(in: valid, value: { $0.ascentMeters })
        )
    }

    private static func bucketStart(
        for date: Date,
        unit: RideStatisticsBucketUnit,
        calendar: Calendar
    ) -> Date {
        switch unit {
        case .day:
            return calendar.startOfDay(for: date)
        case .month:
            return calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
        }
    }

    private static func maximumEntry(
        in entries: [RideArchiveEntry],
        value: (RideArchiveEntry) -> Double
    ) -> RideArchiveEntry? {
        entries.max { lhs, rhs in
            let left = value(lhs)
            let right = value(rhs)
            if left == right {
                return lhs.startedAt < rhs.startedAt
            }
            return left < right
        }
    }
}
