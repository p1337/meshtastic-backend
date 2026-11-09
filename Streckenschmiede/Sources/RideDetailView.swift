import Charts
import CoreLocation
import SwiftUI

struct RideDetailView: View {
    @ObservedObject var ride: RideTracker
    let entry: RideArchiveEntry
    @State private var payload: RideDetailPayload?
    @State private var loadError: String?
    @State private var axis: RideDetailAxis = .time

    var body: some View {
        Group {
            if let payload {
                ScrollView {
                    VStack(spacing: 16) {
                        RouteMap(
                            coordinates: payload.coordinates,
                            height: 270,
                            isInteractive: true
                        )
                        overview
                        axisPicker
                        charts(payload.series)
                    }
                    .padding(14)
                }
                .background(Color.black)
            } else if let loadError {
                ContentUnavailableView(
                    "Fahrtdetails nicht verfügbar",
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
            } else {
                ProgressView("Fahrt wird ausgewertet")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Fahrtdetails")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: entry.id) { await load() }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.startedAt, format: .dateTime.weekday(.wide).day().month(.wide).year())
                        .font(.headline)
                    Text(entry.startedAt, format: .dateTime.hour().minute())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let url = ride.historyGPXURL(for: entry) {
                    Menu {
                        ShareLink(item: url) {
                            Label("GPX teilen", systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                        }
                        ForEach(payload?.exports ?? []) { export in
                            ShareLink(item: export.url) {
                                Label("\(export.format.title) teilen", systemImage: "doc")
                            }
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                    .accessibilityLabel("Fahrt exportieren und teilen")
                }
            }
            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                spacing: 10
            ) {
                detailMetric(String(format: "%.1f km", entry.distanceMeters / 1_000), "Distanz")
                detailMetric(formatDetailDuration(entry.ridingSeconds), "Fahrt")
                detailMetric(formatDetailDuration(entry.pausedSeconds), "Pause")
                detailMetric(String(format: "%.1f km/h", entry.averageSpeedKmh), "Ø Tempo")
                detailMetric(String(format: "%.1f km/h", entry.maximumSpeedKmh), "Maximum")
                detailMetric(String(format: "↑%.0f · ↓%.0f m", entry.ascentMeters, entry.descentMeters), "Höhe")
            }
        }
        .padding(14)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.12)))
    }

    private var axisPicker: some View {
        Picker("Diagrammachse", selection: $axis) {
            ForEach(RideDetailAxis.allCases) { value in
                Text(value.title).tag(value)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityHint("Schaltet alle Diagramme zwischen Fahrtzeit und Distanz um")
    }

    @ViewBuilder
    private func charts(_ series: RideDetailSeries) -> some View {
        if series.hasElevation {
            metricChart("Höhenprofil", unit: "m", color: .orange, samples: series.samples) {
                $0.elevationMeters
            }
        }
        if series.hasSpeed {
            metricChart("Geschwindigkeit", unit: "km/h", color: .cyan, samples: series.samples) {
                $0.speedKmh
            }
        }
        if series.hasHeartRate {
            metricChart("Herzfrequenz", unit: "bpm", color: .red, samples: series.samples) {
                $0.heartRateBpm
            }
        }
        if series.hasCadence {
            metricChart("Trittfrequenz", unit: "rpm", color: .green, samples: series.samples) {
                $0.cadenceRpm
            }
        }
        if series.hasPower {
            metricChart("Leistung", unit: "W", color: .purple, samples: series.samples) {
                $0.powerWatts
            }
        }
        if !series.hasElevation && !series.hasSpeed
            && !series.hasHeartRate && !series.hasCadence && !series.hasPower {
            ContentUnavailableView(
                "Keine Diagrammdaten",
                systemImage: "chart.xyaxis.line",
                description: Text("Diese GPX enthält keine zeitbezogenen Fahrt- oder Sensorwerte.")
            )
            .padding(.vertical, 24)
        }
    }

    private func metricChart(
        _ title: String,
        unit: String,
        color: Color,
        samples: [RideDetailSample],
        value: @escaping (RideDetailSample) -> Double?
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            Chart(samples) { sample in
                if let metric = value(sample) {
                    LineMark(
                        x: .value(axis.title, axis.value(for: sample)),
                        y: .value(unit, metric)
                    )
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            .chartXAxisLabel(axis.unitTitle)
            .chartYAxisLabel(unit)
            .frame(height: 180)
        }
        .padding(14)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.12)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title) über \(axis.title)")
    }

    private func detailMetric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @MainActor
    private func load() async {
        guard let url = ride.historyGPXURL(for: entry) else {
            loadError = "Die lokale GPX-Datei fehlt."
            return
        }
        do {
            let loaded = try await Task.detached(priority: .utility) {
                let document = try GPXParser.loadDocument(url)
                let coordinates = downsampleDetailCoordinates(
                    document.primaryRoutePoints.map {
                        CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                    },
                    maximumCount: 4_000
                )
                let baseName = entry.gpxFileName
                let exports = RideFileExportFormat.allCases.compactMap { format -> RideDetailExport? in
                    guard let url = try? RideFileExporter.write(
                        document,
                        as: format,
                        baseName: baseName
                    ) else { return nil }
                    return RideDetailExport(format: format, url: url)
                }
                return RideDetailPayload(
                    coordinates: coordinates,
                    series: RideDetailSeriesBuilder.make(from: document),
                    exports: exports
                )
            }.value
            guard loaded.coordinates.count >= 2 else {
                throw NSError(
                    domain: "Streckenschmiede.RideDetail",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Die GPX enthält keine darstellbare Strecke."]
                )
            }
            payload = loaded
            loadError = nil
        } catch {
            payload = nil
            loadError = error.localizedDescription
        }
    }
}

private struct RideDetailPayload {
    let coordinates: [CLLocationCoordinate2D]
    let series: RideDetailSeries
    let exports: [RideDetailExport]
}

private struct RideDetailExport: Identifiable {
    let format: RideFileExportFormat
    let url: URL
    var id: RideFileExportFormat { format }
}

private enum RideDetailAxis: String, CaseIterable, Identifiable {
    case time
    case distance

    var id: String { rawValue }
    var title: String { self == .time ? "Zeit" : "Distanz" }
    var unitTitle: String { self == .time ? "min" : "km" }

    func value(for sample: RideDetailSample) -> Double {
        self == .time ? sample.elapsedSeconds / 60 : sample.distanceMeters / 1_000
    }
}

private func downsampleDetailCoordinates(
    _ coordinates: [CLLocationCoordinate2D],
    maximumCount: Int
) -> [CLLocationCoordinate2D] {
    let limit = max(2, maximumCount)
    guard coordinates.count > limit else { return coordinates }
    let scale = Double(coordinates.count - 1) / Double(limit - 1)
    return (0..<limit).map { offset in
        coordinates[Int((Double(offset) * scale).rounded())]
    }
}

private func formatDetailDuration(_ seconds: Int) -> String {
    let hours = seconds / 3_600
    let minutes = (seconds % 3_600) / 60
    return hours > 0 ? String(format: "%d:%02d h", hours, minutes) : "\(minutes) min"
}
