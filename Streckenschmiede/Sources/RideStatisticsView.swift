import SwiftUI
import Charts

struct RideStatisticsView: View {
    @ObservedObject var ride: RideTracker
    @State private var period: RideStatisticsPeriod = .month
    @State private var customStart = Calendar.autoupdatingCurrent.date(
        byAdding: .day,
        value: -29,
        to: Date()
    ) ?? Date()
    @State private var customEnd = Date()

    private var selectedRange: RideStatisticsRange? {
        if period == .custom {
            return RideStatisticsCore.customRange(startDay: customStart, endDay: customEnd)
        }
        return RideStatisticsCore.range(for: period)
    }

    private var summary: RideStatisticsSummary? {
        selectedRange.map { RideStatisticsCore.summary(entries: ride.rideHistory, range: $0) }
    }

    private var records: RideStatisticsRecords {
        RideStatisticsCore.records(entries: ride.rideHistory)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("Zeitraum", selection: $period) {
                    ForEach(RideStatisticsPeriod.allCases) { period in
                        Text(period.title).tag(period)
                    }
                }
                .pickerStyle(.segmented)

                if period == .custom {
                    HStack(spacing: 14) {
                        DatePicker("Von", selection: $customStart, displayedComponents: .date)
                        DatePicker("Bis", selection: $customEnd, displayedComponents: .date)
                    }
                    .labelsHidden()
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Freier Zeitraum")
                }

                if let summary, summary.rideCount > 0 {
                    summarySection(summary)
                    distanceChart(summary)
                } else {
                    ContentUnavailableView(
                        "Keine Fahrten in diesem Zeitraum",
                        systemImage: "calendar.badge.exclamationmark",
                        description: Text("Wähle einen anderen Zeitraum oder zeichne eine Fahrt auf.")
                    )
                    .frame(maxWidth: .infinity, minHeight: 240)
                }

                if ride.rideHistory.isEmpty == false {
                    recordsSection
                }
            }
            .padding(16)
        }
        .background(Color.black)
        .navigationTitle("Statistik & Rekorde")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { ride.refreshRideHistory(includeCurrentDay: true) }
    }

    private func summarySection(_ summary: RideStatisticsSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Zusammenfassung")
                .font(.title3.weight(.bold))
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                statisticCard("\(summary.rideCount)", label: summary.rideCount == 1 ? "Fahrt" : "Fahrten", icon: "bicycle")
                statisticCard(String(format: "%.1f km", summary.distanceMeters / 1_000), label: "Distanz", icon: "point.topleft.down.to.point.bottomright.curvepath")
                statisticCard(formatStatisticsDuration(summary.ridingSeconds), label: "Fahrzeit", icon: "timer")
                statisticCard(String(format: "%.1f km/h", summary.averageSpeedKmh), label: "Ø Tempo", icon: "gauge.with.dots.needle.50percent")
                statisticCard(String(format: "↑ %.0f m", summary.ascentMeters), label: "Aufstieg", icon: "mountain.2")
                statisticCard(String(format: "%.1f km/h", summary.maximumSpeedKmh), label: "Maximum", icon: "speedometer")
            }
        }
    }

    private func statisticCard(_ value: String, label: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(label, systemImage: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .minimumScaleFactor(0.72)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    private func distanceChart(_ summary: RideStatisticsSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(summary.bucketUnit == .month ? "Distanz pro Monat" : "Distanz pro Tag")
                .font(.title3.weight(.bold))
            Chart(summary.buckets) { bucket in
                BarMark(
                    x: .value("Zeitraum", bucket.start),
                    y: .value("Kilometer", bucket.distanceMeters / 1_000)
                )
                .foregroundStyle(.orange.gradient)
                .cornerRadius(4)
            }
            .chartYAxisLabel("km")
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { value in
                    AxisGridLine().foregroundStyle(.white.opacity(0.08))
                    AxisValueLabel(format: summary.bucketUnit == .month ? .dateTime.month(.abbreviated) : .dateTime.day().month(.abbreviated))
                }
            }
            .frame(height: 210)
            .padding(12)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var recordsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Persönliche Rekorde")
                .font(.title3.weight(.bold))
            recordRow("Längste Fahrt", entry: records.longestDistance) {
                String(format: "%.1f km", $0.distanceMeters / 1_000)
            }
            recordRow("Längste Fahrzeit", entry: records.longestDuration) {
                formatStatisticsDuration($0.ridingSeconds)
            }
            recordRow("Schnellster Schnitt", entry: records.fastestAverage) {
                String(format: "%.1f km/h", $0.averageSpeedKmh)
            }
            recordRow("Höchstes Tempo", entry: records.highestMaximumSpeed) {
                String(format: "%.1f km/h", $0.maximumSpeedKmh)
            }
            recordRow("Meiste Höhenmeter", entry: records.highestAscent) {
                String(format: "%.0f m", $0.ascentMeters)
            }
        }
    }

    private func recordRow(
        _ title: String,
        entry: RideArchiveEntry?,
        value: (RideArchiveEntry) -> String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "trophy.fill")
                .foregroundStyle(.orange)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                if let entry {
                    Text(entry.startedAt, format: .dateTime.day().month(.abbreviated).year())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(entry.map(value) ?? "–")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
        }
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }
}

private func formatStatisticsDuration(_ seconds: Int) -> String {
    let hours = seconds / 3_600
    let minutes = (seconds % 3_600) / 60
    return hours > 0 ? String(format: "%d:%02d h", hours, minutes) : "\(minutes) min"
}
