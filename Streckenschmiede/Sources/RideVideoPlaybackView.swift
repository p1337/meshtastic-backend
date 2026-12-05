import AVFoundation
import AVKit
import CoreLocation
import SwiftUI

enum RideVideoPlaybackControllerError: LocalizedError {
    case bookmarkResolutionFailed
    case fileAccessDenied
    case missingFile

    var errorDescription: String? {
        switch self {
        case .bookmarkResolutionFailed:
            return "Die gespeicherte Dateien-/iCloud-Freigabe ist nicht mehr gültig."
        case .fileAccessDenied:
            return "Das Video darf nicht mehr gelesen werden. Verknüpfe es im Kamera-Sync erneut."
        case .missingFile:
            return "Die verknüpfte Videodatei wurde verschoben, gelöscht oder noch nicht aus iCloud geladen."
        }
    }
}

final class RideVideoPlaybackController: ObservableObject {
    let player = AVPlayer()

    @Published private(set) var position: RideVideoPlaybackPosition?
    @Published private(set) var errorMessage: String?
    @Published private(set) var noticeMessage: String?
    @Published private(set) var manualOffsetCorrectionSeconds: Double
    @Published private(set) var isManualAdjustmentDirty = false
    @Published private(set) var manualAdjustmentMessage: String?
    @Published private(set) var manualAdjustmentErrorMessage: String?

    private var persistedLink: RideVideoLink
    private let timeline: RideVideoPlaybackTimeline
    private let onLinkUpdated: (RideVideoLink) -> Void
    private var savedManualOffsetCorrectionSeconds: Double
    private var playbackTimeObserver: Any?
    private var failureObserver: NSObjectProtocol?
    private var securityScopedURL: URL?
    private var holdsSecurityScope = false
    private var hasStarted = false

    init(
        link: RideVideoLink,
        timeline: RideVideoPlaybackTimeline,
        onLinkUpdated: @escaping (RideVideoLink) -> Void
    ) {
        persistedLink = link
        self.timeline = timeline
        self.onLinkUpdated = onLinkUpdated
        let correction = link.manualOffsetCorrectionSeconds ?? 0
        manualOffsetCorrectionSeconds = correction
        savedManualOffsetCorrectionSeconds = correction
    }

    deinit {
        if let playbackTimeObserver {
            player.removeTimeObserver(playbackTimeObserver)
        }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
        }
        if holdsSecurityScope, let securityScopedURL {
            securityScopedURL.stopAccessingSecurityScopedResource()
        }
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        errorMessage = nil
        noticeMessage = nil

        do {
            var stale = false
            let url: URL
            do {
                url = try URL(
                    resolvingBookmarkData: persistedLink.bookmarkData,
                    options: [],
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale
                )
            } catch {
                throw RideVideoPlaybackControllerError.bookmarkResolutionFailed
            }
            guard url.isFileURL else {
                throw RideVideoPlaybackControllerError.bookmarkResolutionFailed
            }

            let access = url.startAccessingSecurityScopedResource()
            guard access || FileManager.default.isReadableFile(atPath: url.path) else {
                throw RideVideoPlaybackControllerError.fileAccessDenied
            }
            securityScopedURL = url
            holdsSecurityScope = access

            if (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true {
                do {
                    try FileManager.default.startDownloadingUbiquitousItem(at: url)
                    noticeMessage = "iCloud lädt das Original bei Bedarf. Die Wiedergabe startet, sobald genügend Daten verfügbar sind."
                } catch {
                    releaseFileAccess()
                    throw RideVideoPlaybackControllerError.missingFile
                }
            }
            guard FileManager.default.fileExists(atPath: url.path) else {
                releaseFileAccess()
                throw RideVideoPlaybackControllerError.missingFile
            }

            if stale {
                do {
                    let refreshedBookmark = try url.bookmarkData(
                        options: [],
                        includingResourceValuesForKeys: nil,
                        relativeTo: nil
                    )
                    let refreshedLink = persistedLink.replacingBookmarkData(refreshedBookmark)
                    _ = try RideVideoLinkStore.upsert(refreshedLink)
                    persistedLink = refreshedLink
                    onLinkUpdated(refreshedLink)
                } catch {
                    noticeMessage = "Das Video ist jetzt lesbar, aber die erneuerte Dateien-Freigabe konnte nicht gespeichert werden."
                }
            }

            let item = AVPlayerItem(url: url)
            player.replaceCurrentItem(with: item)
            failureObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemFailedToPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] notification in
                let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                self?.errorMessage = error?.localizedDescription
                    ?? "Das Video konnte nicht wiedergegeben werden."
            }
            playbackTimeObserver = player.addPeriodicTimeObserver(
                forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
                queue: .main
            ) { [weak self] time in
                self?.updatePosition(videoPTSSeconds: time.seconds)
            }
            updatePosition(videoPTSSeconds: 0)
        } catch {
            hasStarted = false
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    func stop() {
        guard hasStarted || securityScopedURL != nil else { return }
        player.pause()
        if let playbackTimeObserver {
            player.removeTimeObserver(playbackTimeObserver)
            self.playbackTimeObserver = nil
        }
        if let failureObserver {
            NotificationCenter.default.removeObserver(failureObserver)
            self.failureObserver = nil
        }
        player.replaceCurrentItem(with: nil)
        releaseFileAccess()
        hasStarted = false
    }

    func setManualOffsetCorrectionSeconds(_ seconds: Double) {
        guard seconds.isFinite else { return }
        let limit = RideVideoLink.maximumManualOffsetCorrectionSeconds
        let clamped = min(limit, max(-limit, seconds))
        manualOffsetCorrectionSeconds = (clamped * 10).rounded() / 10
        isManualAdjustmentDirty = abs(
            manualOffsetCorrectionSeconds - savedManualOffsetCorrectionSeconds
        ) >= 0.05
        manualAdjustmentMessage = nil
        manualAdjustmentErrorMessage = nil
        refreshCurrentPosition()
    }

    func shiftManualOffsetCorrectionSeconds(by delta: Double) {
        setManualOffsetCorrectionSeconds(manualOffsetCorrectionSeconds + delta)
    }

    func saveManualOffsetCorrection() {
        let correction: Double? = abs(manualOffsetCorrectionSeconds) < 0.05
            ? nil
            : manualOffsetCorrectionSeconds
        let updatedLink = persistedLink.replacingManualOffsetCorrectionSeconds(correction)
        guard updatedLink.isValid else {
            manualAdjustmentErrorMessage = "Die Feinjustierung liegt außerhalb des erlaubten Bereichs."
            return
        }
        do {
            _ = try RideVideoLinkStore.upsert(updatedLink)
            persistedLink = updatedLink
            onLinkUpdated(updatedLink)
            savedManualOffsetCorrectionSeconds = correction ?? 0
            manualOffsetCorrectionSeconds = savedManualOffsetCorrectionSeconds
            isManualAdjustmentDirty = false
            manualAdjustmentErrorMessage = nil
            manualAdjustmentMessage = correction == nil
                ? "Manuelle Korrektur entfernt."
                : "Feinjustierung dauerhaft gespeichert."
            refreshCurrentPosition()
        } catch {
            manualAdjustmentMessage = nil
            manualAdjustmentErrorMessage = error.localizedDescription
        }
    }

    func resetManualOffsetCorrection() {
        setManualOffsetCorrectionSeconds(0)
        saveManualOffsetCorrection()
    }

    private func updatePosition(videoPTSSeconds: Double) {
        guard videoPTSSeconds.isFinite, videoPTSSeconds >= 0 else { return }
        do {
            position = try timeline.position(
                videoPTSSeconds: videoPTSSeconds,
                scale: persistedLink.scale,
                offsetSeconds: persistedLink.offsetSeconds + manualOffsetCorrectionSeconds
            )
            if let itemError = player.currentItem?.error {
                errorMessage = itemError.localizedDescription
            }
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
        }
    }

    private func refreshCurrentPosition() {
        let seconds = player.currentTime().seconds
        guard seconds.isFinite, seconds >= 0 else { return }
        updatePosition(videoPTSSeconds: seconds)
    }

    private func releaseFileAccess() {
        if holdsSecurityScope, let securityScopedURL {
            securityScopedURL.stopAccessingSecurityScopedResource()
        }
        holdsSecurityScope = false
        securityScopedURL = nil
    }
}

struct RideVideoPlaybackView: View {
    let link: RideVideoLink
    let routeCoordinates: [CLLocationCoordinate2D]
    @StateObject private var controller: RideVideoPlaybackController

    init(
        link: RideVideoLink,
        routeCoordinates: [CLLocationCoordinate2D],
        timeline: RideVideoPlaybackTimeline,
        onLinkUpdated: @escaping (RideVideoLink) -> Void = { _ in }
    ) {
        self.link = link
        self.routeCoordinates = routeCoordinates
        _controller = StateObject(
            wrappedValue: RideVideoPlaybackController(
                link: link,
                timeline: timeline,
                onLinkUpdated: onLinkUpdated
            )
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                VideoPlayer(player: controller.player)
                    .aspectRatio(
                        max(1, CGFloat(link.metadata.widthPixels))
                            / max(1, CGFloat(link.metadata.heightPixels)),
                        contentMode: .fit
                    )
                    .frame(maxWidth: .infinity)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.12)))

                syncSummary

                manualAdjustment

                RouteMap(
                    coordinates: routeCoordinates,
                    activeCoordinate: activeCoordinate,
                    height: 270,
                    isInteractive: true
                )

                telemetry

                Text("Das Action-5-Original bleibt unverändert. Streckenschmiede liest es nur über die von dir erteilte Dateien-/iCloud-Freigabe.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
        }
        .background(Color.black)
        .navigationTitle(link.metadata.fileName)
        .navigationBarTitleDisplayMode(.inline)
        .task { controller.start() }
        .onDisappear { controller.stop() }
    }

    private var manualAdjustment: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label("Synchronisation feinjustieren", systemImage: "slider.horizontal.3")
                    .font(.headline)
                Spacer()
                Text(String(format: "%+.1f s", controller.manualOffsetCorrectionSeconds))
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(.orange)
            }

            Text("Positive Werte zeigen am selben Videoframe einen späteren Punkt der Fahrt. Die QR-/Driftmessung bleibt unverändert und die Korrektur kann jederzeit zurückgesetzt werden.")
                .font(.caption)
                .foregroundStyle(.secondary)

            RideGlassSlider(
                value: Binding(
                    get: { controller.manualOffsetCorrectionSeconds },
                    set: { controller.setManualOffsetCorrectionSeconds($0) }
                ),
                in: (-RideVideoLink.maximumManualOffsetCorrectionSeconds)...RideVideoLink.maximumManualOffsetCorrectionSeconds,
                step: 0.1
            )
            .tint(.orange)
            .accessibilityLabel("Manuelle Zeitkorrektur")
            .accessibilityValue(String(format: "%+.1f Sekunden", controller.manualOffsetCorrectionSeconds))

            HStack(spacing: 8) {
                adjustmentButton("−1,0", delta: -1)
                adjustmentButton("−0,1", delta: -0.1)
                adjustmentButton("+0,1", delta: 0.1)
                adjustmentButton("+1,0", delta: 1)
            }

            HStack {
                Button("Zurücksetzen", role: .destructive) {
                    controller.resetManualOffsetCorrection()
                }
                .buttonStyle(RideGlassButtonStyle())

                Spacer()

                Button("Speichern") {
                    controller.saveManualOffsetCorrection()
                }
                .buttonStyle(RideGlassButtonStyle())
                .tint(.orange)
                .disabled(!controller.isManualAdjustmentDirty)
            }

            if let message = controller.manualAdjustmentMessage {
                Label(message, systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            if let error = controller.manualAdjustmentErrorMessage {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(14)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.12)))
    }

    private func adjustmentButton(_ title: String, delta: Double) -> some View {
        Button(title) {
            controller.shiftManualOffsetCorrectionSeconds(by: delta)
        }
        .buttonStyle(RideGlassButtonStyle())
        .frame(maxWidth: .infinity)
        .accessibilityLabel(
            delta < 0
                ? "Zeitkorrektur verringern"
                : "Zeitkorrektur erhöhen"
        )
        .accessibilityHint(String(format: "%.1f Sekunden", abs(delta)))
    }

    private var activeCoordinate: CLLocationCoordinate2D? {
        guard let sample = controller.position?.sample else { return nil }
        return CLLocationCoordinate2D(latitude: sample.latitude, longitude: sample.longitude)
    }

    private var syncSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(link.quality.title, systemImage: qualitySymbol)
                    .foregroundStyle(link.quality == .requiresManualReview ? .orange : .green)
                Spacer()
                if let position = controller.position {
                    Text("Video \(formatPlaybackTime(position.videoPTSSeconds)) · Fahrt \(formatSignedPlaybackTime(position.rideElapsedSeconds))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if link.quality == .requiresManualReview {
                Label(
                    "Offset oder Drift wurden als prüfbedürftig gespeichert. Vergleiche sichtbare Position und Video vor der Weiterverwendung.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }
            if let statusMessage {
                Label(statusMessage.text, systemImage: statusMessage.symbol)
                    .font(.caption)
                    .foregroundStyle(statusMessage.color)
            }
            if let notice = controller.noticeMessage {
                Label(notice, systemImage: "icloud.and.arrow.down")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = controller.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(14)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.12)))
    }

    @ViewBuilder
    private var telemetry: some View {
        if let sample = controller.position?.sample {
            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                spacing: 10
            ) {
                playbackMetric(formatMetric(sample.speedKmh, unit: "km/h", decimals: 1), "Tempo")
                playbackMetric(formatMetric(sample.elevationMeters, unit: "m", decimals: 0), "Höhe")
                playbackMetric(formatMetric(sample.heartRateBpm, unit: "bpm", decimals: 0), "Puls")
                playbackMetric(formatMetric(sample.cadenceRpm, unit: "rpm", decimals: 0), "Trittfrequenz")
                playbackMetric(formatMetric(sample.powerWatts, unit: "W", decimals: 0), "Leistung")
                playbackMetric(formatMetric(sample.temperatureCelsius, unit: "°C", decimals: 1), "Temperatur")
            }
            .padding(14)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.12)))
        } else {
            ContentUnavailableView(
                "Keine Fahrwerte an dieser Videostelle",
                systemImage: "location.slash",
                description: Text(statusMessage?.text ?? "Bewege das Video in den aufgezeichneten Fahrtzeitraum.")
            )
            .padding(.vertical, 18)
        }
    }

    private var qualitySymbol: String {
        switch link.quality {
        case .exact: return "checkmark.seal.fill"
        case .simple: return "link"
        case .requiresManualReview: return "exclamationmark.triangle.fill"
        }
    }

    private var statusMessage: (text: String, symbol: String, color: Color)? {
        guard let position = controller.position else { return nil }
        switch position.availability {
        case .available:
            return nil
        case .beforeRide:
            return (
                "Diese Videostelle liegt vor dem Beginn der aufgezeichneten Fahrt.",
                "backward.end",
                .secondary
            )
        case .afterRide:
            return (
                "Diese Videostelle liegt hinter dem Ende der aufgezeichneten Fahrt.",
                "forward.end",
                .secondary
            )
        case .gpsGap:
            let seconds = position.gpsGapSeconds.map { Int($0.rounded()) } ?? 0
            return (
                "GPS-Lücke von \(seconds) Sekunden: Position und Fahrwerte werden hier bewusst nicht erfunden.",
                "location.slash.fill",
                .orange
            )
        }
    }

    private func playbackMetric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.headline.monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private func formatPlaybackTime(_ seconds: Double) -> String {
    let total = max(0, Int(seconds.rounded()))
    return String(format: "%02d:%02d:%02d", total / 3_600, (total % 3_600) / 60, total % 60)
}

private func formatSignedPlaybackTime(_ seconds: Double) -> String {
    let prefix = seconds < 0 ? "−" : ""
    return prefix + formatPlaybackTime(abs(seconds))
}

private func formatMetric(_ value: Double?, unit: String, decimals: Int) -> String {
    guard let value else { return "—" }
    return String(format: "%.*f %@", decimals, value, unit)
}
