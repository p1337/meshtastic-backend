import Charts
import CoreLocation
import SwiftUI

struct RideDetailView: View {
    @ObservedObject var ride: RideTracker
    let entry: RideArchiveEntry
    @State private var payload: RideDetailPayload?
    @State private var loadError: String?
    @State private var axis: RideDetailAxis = .time
    @State private var videoLinks: [RideVideoLink] = []
    @State private var videoLinkError: String?
    @State private var pendingVideoUnlink: RideVideoLink?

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
                        linkedVideos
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
        .confirmationDialog(
            "Videoverknüpfung lösen?",
            isPresented: Binding(
                get: { pendingVideoUnlink != nil },
                set: { if !$0 { pendingVideoUnlink = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let link = pendingVideoUnlink {
                Button("Verknüpfung lösen", role: .destructive) {
                    unlinkVideo(link)
                    pendingVideoUnlink = nil
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            if let link = pendingVideoUnlink {
                Text("Nur die Verknüpfung zu \(link.metadata.fileName) wird entfernt. Die Originaldatei wird nicht gelöscht oder verändert.")
            }
        }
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
                    .buttonStyle(RideGlassButtonStyle())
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
    private var linkedVideos: some View {
        if !videoLinks.isEmpty || videoLinkError != nil {
            VStack(alignment: .leading, spacing: 12) {
                Label("Verknüpfte Action-Videos", systemImage: "video.fill")
                    .font(.headline)

                ForEach(videoLinks) { link in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(link.metadata.fileName)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(formatLinkedVideoDuration(link.metadata.durationSeconds)) · \(link.anchors.count) QR-Anker · \(link.quality.title)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                pendingVideoUnlink = link
                            } label: {
                                Image(systemName: "link.badge.minus")
                                    .frame(width: 40, height: 40)
                            }
                            .buttonStyle(RideGlassButtonStyle())
                            .accessibilityLabel("Videoverknüpfung lösen")
                        }

                        Label(
                            link.metadata.hasTimecodeTrack ? "Timecode vorhanden" : "Ohne Timecode",
                            systemImage: link.metadata.hasTimecodeTrack ? "clock.badge.checkmark" : "clock.badge.exclamationmark"
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                        if let correction = link.manualOffsetCorrectionSeconds {
                            Label(
                                String(format: "Manuelle Zeitkorrektur %+.1f s", correction),
                                systemImage: "slider.horizontal.3"
                            )
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.orange)
                        }

                        if let payload, let timeline = payload.videoTimeline {
                            NavigationLink {
                                RideVideoPlaybackView(
                                    link: link,
                                    routeCoordinates: payload.coordinates,
                                    timeline: timeline,
                                    onLinkUpdated: { updatedLink in
                                        if let index = videoLinks.firstIndex(where: {
                                            $0.id == updatedLink.id
                                        }) {
                                            videoLinks[index] = updatedLink
                                        }
                                    }
                                )
                            } label: {
                                Label("Video mit Fahrt öffnen", systemImage: "play.rectangle.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(RideGlassButtonStyle())
                            .tint(.orange)
                        } else if let timelineError = payload?.videoTimelineError {
                            Label(timelineError, systemImage: "location.slash")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                    if link.id != videoLinks.last?.id {
                        Divider()
                    }
                }

                if let videoLinkError {
                    Label(videoLinkError, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            .padding(14)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.12)))
        }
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
                let videoTimeline: RideVideoPlaybackTimeline?
                let videoTimelineError: String?
                do {
                    videoTimeline = try RideVideoPlaybackTimeline.make(
                        from: document,
                        rideStartedAt: entry.startedAt
                    )
                    videoTimelineError = nil
                } catch {
                    videoTimeline = nil
                    videoTimelineError = (error as? LocalizedError)?.errorDescription
                        ?? error.localizedDescription
                }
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
                    videoTimeline: videoTimeline,
                    videoTimelineError: videoTimelineError,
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
            do {
                videoLinks = try RideVideoLinkStore.links(for: entry.rideID)
                videoLinkError = nil
            } catch {
                videoLinks = []
                videoLinkError = "Videoverknüpfungen konnten nicht geladen werden: \(error.localizedDescription)"
            }
        } catch {
            payload = nil
            loadError = error.localizedDescription
        }
    }

    private func unlinkVideo(_ link: RideVideoLink) {
        do {
            _ = try RideVideoLinkStore.delete(id: link.id)
            videoLinks.removeAll { $0.id == link.id }
            videoLinkError = nil
        } catch {
            videoLinkError = "Videoverknüpfung konnte nicht entfernt werden: \(error.localizedDescription)"
        }
    }
}

private struct RideDetailPayload {
    let coordinates: [CLLocationCoordinate2D]
    let series: RideDetailSeries
    let videoTimeline: RideVideoPlaybackTimeline?
    let videoTimelineError: String?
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

private func formatLinkedVideoDuration(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded()))
    let hours = total / 3_600
    let minutes = (total % 3_600) / 60
    let remainder = total % 60
    return String(format: "%02d:%02d:%02d", hours, minutes, remainder)
}
