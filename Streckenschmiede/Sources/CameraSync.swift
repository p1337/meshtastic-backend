import CoreImage
import CoreImage.CIFilterBuiltins
import CoreLocation
import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum CameraQRCodeGenerator {
    static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func image(for data: Data) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "H"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cgImage = context.createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

struct CameraSyncView: View {
    @ObservedObject var ride: RideTracker
    @Environment(\.dismiss) private var dismiss
    @AppStorage("cameraSyncIncludeGPS") private var includeGPS = false
    @AppStorage("cameraSyncBoostBrightness") private var boostBrightness = true
    @State private var event: CameraSyncEvent = .start
    @State private var sequence = 0
    @State private var payload: CameraSyncPayload?
    @State private var qrImage: UIImage?
    @State private var showingFullscreenCode = false
    @State private var importingVideo = false
    @State private var inspectingVideo = false
    @State private var videoInspection: CameraVideoInspection?
    @State private var videoQRScanResult: CameraVideoQRScanResult?
    @State private var pendingVideoBookmark: Data?
    @State private var videoLinkStatus: String?
    @State private var videoInspectionError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Text("DJI OSMO ACTION 5 PRO")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.orange)

                    Picker("Sync-Punkt", selection: $event) {
                        ForEach(CameraSyncEvent.allCases) { event in
                            Text(event.title).tag(event)
                        }
                    }
                    .pickerStyle(.segmented)

                    if let qrImage {
                        Image(uiImage: qrImage)
                            .resizable()
                            .interpolation(.none)
                            .scaledToFit()
                            .frame(maxHeight: 320)
                            .padding(14)
                            .background(.white, in: RoundedRectangle(cornerRadius: 20))
                            .accessibilityLabel("QR-Code zur Synchronisierung der Action 5 Pro")
                    } else {
                        ContentUnavailableView("QR-Code nicht verfügbar", systemImage: "qrcode")
                            .frame(minHeight: 280)
                    }

                    if let payload {
                        VStack(spacing: 6) {
                            Text(event.title.uppercased())
                                .font(.title2.weight(.black))
                                .foregroundStyle(.orange)
                            Text(payload.utc)
                                .font(.subheadline.monospacedDigit())
                            Text("Fahrtzeit \(formatCameraDuration(payload.rideElapsedMilliseconds))")
                                .font(.headline.monospacedDigit())
                            Text("Fahrt \(payload.rideID.prefix(8)) · Code \(payload.sequence)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text("Diesen Bildschirm 4–5 Sekunden mit der Action 5 Pro filmen. Für genaue Driftkorrektur einmal am Anfang und einmal am Ende aufnehmen.")
                        .font(.callout)
                        .multilineTextAlignment(.center)

                    Toggle("Aktuelle GPS-Position in den QR-Code schreiben", isOn: $includeGPS)
                        .tint(.orange)

                    Toggle("Für den Vollbild-Code maximale Helligkeit", isOn: $boostBrightness)
                        .tint(.orange)

                    if includeGPS {
                        Label(
                            "Der gefilmte QR-Code enthält den genauen Standort und die Aufnahmezeit. Beim Teilen des Videos kann diese Information ausgelesen werden.",
                            systemImage: "exclamationmark.shield"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    } else {
                        Label(
                            "Datenschutzmodus: Der Code verknüpft über Fahrt-ID und Zeit mit der lokalen GPS-Spur, enthält aber keine Koordinaten.",
                            systemImage: "shield.checkered"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Button {
                        sequence += 1
                        refreshCode()
                        if qrImage != nil {
                            showingFullscreenCode = true
                        }
                    } label: {
                        Label("Vollbild-Code 5 Sekunden filmen", systemImage: "viewfinder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RideGlassButtonStyle())
                    .tint(.orange)

                    Divider()

                    VStack(alignment: .leading, spacing: 12) {
                        Label("Action-5-Pro-Video prüfen", systemImage: "video.badge.magnifyingglass")
                            .font(.headline)

                        Text("Liest Metadaten und sucht mit Apple Vision begrenzt in Anfang, Ende und Stichproben nach gültigen Streckenschmiede-QR-Ankern. Das Originalvideo wird nicht kopiert oder verändert.")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Button {
                            importingVideo = true
                        } label: {
                            Label("Video aus Fotos oder Dateien wählen", systemImage: "folder")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(RideGlassButtonStyle())
                        .tint(.orange)
                        .disabled(inspectingVideo)

                        if inspectingVideo {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .tint(.orange)
                                Text("Video und QR-Anker werden geprüft …")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if let videoInspection {
                            CameraVideoInspectionCard(inspection: videoInspection)
                        }

                        if let videoQRScanResult {
                            CameraVideoQRScanCard(result: videoQRScanResult)
                            videoLinkControls(result: videoQRScanResult)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
            }
            .background(.black)
            .preferredColorScheme(.dark)
            .navigationTitle("Kamera-Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Fertig") { dismiss() }
                }
            }
            .onAppear {
                if ride.active, ride.elapsedSeconds < 30 {
                    event = .start
                } else if ride.active {
                    event = .checkpoint
                } else {
                    event = .end
                }
                refreshCode()
            }
            .onChange(of: event) { _, _ in refreshCode() }
            .onChange(of: includeGPS) { _, _ in refreshCode() }
            .fullScreenCover(
                isPresented: $showingFullscreenCode,
                onDismiss: refreshCode
            ) {
                CameraSyncFullscreenView(
                    ride: ride,
                    event: event,
                    sequence: $sequence,
                    includeGPS: includeGPS,
                    boostBrightness: boostBrightness
                )
            }
            .fileImporter(
                isPresented: $importingVideo,
                allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie]
            ) { result in
                switch result {
                case let .success(url):
                    inspectVideo(at: url)
                case let .failure(error):
                    videoInspectionError = error.localizedDescription
                }
            }
            .alert(
                "Video konnte nicht geprüft werden",
                isPresented: Binding(
                    get: { videoInspectionError != nil },
                    set: { if !$0 { videoInspectionError = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(videoInspectionError ?? "Unbekannter Fehler")
            }
        }
    }

    private func inspectVideo(at url: URL) {
        inspectingVideo = true
        videoInspection = nil
        videoQRScanResult = nil
        pendingVideoBookmark = nil
        videoLinkStatus = nil
        Task {
            do {
                let bookmark = try RideVideoLinkAdapter.makeBookmark(for: url)
                let inspection = try await CameraVideoInspector.inspect(url: url)
                await MainActor.run {
                    pendingVideoBookmark = bookmark
                    videoInspection = inspection
                }
                let scanResult = try await CameraVideoQRScanner.scan(
                    url: url,
                    durationSeconds: inspection.durationSeconds
                )
                await MainActor.run {
                    videoQRScanResult = scanResult
                    inspectingVideo = false
                }
            } catch {
                await MainActor.run {
                    videoInspectionError = error.localizedDescription
                    inspectingVideo = false
                }
            }
        }
    }

    @ViewBuilder
    private func videoLinkControls(result: CameraVideoQRScanResult) -> some View {
        if result.rides.count == 1,
           let rideResult = result.primaryRide,
           let inspection = videoInspection,
           let bookmark = pendingVideoBookmark {
            let isLocalRide = rideResult.rideID == ride.rideID
                || ride.rideHistory.contains(where: { $0.rideID == rideResult.rideID })
            let isAlignable = rideResult.anchors.count == 1 || rideResult.alignment != nil

            VStack(alignment: .leading, spacing: 8) {
                if isLocalRide, isAlignable {
                    Button {
                        saveVideoLink(
                            bookmark: bookmark,
                            inspection: inspection,
                            rideResult: rideResult
                        )
                    } label: {
                        Label(
                            "Mit Fahrt \(rideResult.rideID.uuidString.lowercased().prefix(8)) verknüpfen",
                            systemImage: "link.badge.plus"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RideGlassButtonStyle())
                    .tint(.orange)

                    Text("Speichert nur Metadaten und eine widerrufbare Leseberechtigung. Das Originalvideo bleibt an seinem Ort unverändert.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if !isLocalRide {
                    Label(
                        "Die erkannte Fahrt ist auf diesem iPhone nicht vorhanden und kann nicht verknüpft werden.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                } else {
                    Label(
                        "Die QR-Anker sind nicht plausibel ausrichtbar. Eine Verknüpfung wurde nicht gespeichert.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }

                if let videoLinkStatus {
                    Label(videoLinkStatus, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
        } else if result.rides.count > 1 {
            Label(
                "Für eine dauerhafte Verknüpfung darf das Video nur Codes einer Fahrt enthalten.",
                systemImage: "link.badge.plus"
            )
            .font(.caption)
            .foregroundStyle(.orange)
        }
    }

    private func saveVideoLink(
        bookmark: Data,
        inspection: CameraVideoInspection,
        rideResult: CameraVideoQRRideResult
    ) {
        do {
            let link = try RideVideoLinkAdapter.makeLink(
                bookmarkData: bookmark,
                inspection: inspection,
                rideResult: rideResult
            )
            _ = try RideVideoLinkStore.upsert(link)
            videoLinkStatus = "Video dauerhaft mit der Fahrt verknüpft."
        } catch {
            videoLinkStatus = nil
            videoInspectionError = error.localizedDescription
        }
    }

    private func refreshCode() {
        let newPayload = CameraSyncPayload.make(
            rideID: ride.rideID,
            event: event,
            sequence: sequence,
            date: Date(),
            rideElapsedMilliseconds: ride.elapsedMilliseconds,
            latitude: ride.currentCoordinate?.latitude,
            longitude: ride.currentCoordinate?.longitude,
            horizontalAccuracy: ride.currentHorizontalAccuracy,
            includeGPS: includeGPS
        )
        payload = newPayload
        if let data = try? newPayload.encodedData() {
            qrImage = CameraQRCodeGenerator.image(for: data)
        } else {
            qrImage = nil
        }
    }
}

private struct CameraVideoInspectionCard: View {
    let inspection: CameraVideoInspection

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(inspection.fileName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                row("Dauer", formatVideoDuration(inspection.durationSeconds))
                row("Video", "\(inspection.widthPixels) × \(inspection.heightPixels) · \(formatFrameRate(inspection.nominalFrameRate)) fps")
                row("Codec", inspection.codec ?? "Unbekannt")
                row("Timecode", inspection.hasTimecodeTrack ? "Vorhanden" : "Nicht gefunden")
                row("Dateigröße", ByteCountFormatter.string(fromByteCount: inspection.fileSizeBytes, countStyle: .file))
                if let creationDate = inspection.creationDate {
                    row("Aufnahme", creationDate.formatted(date: .abbreviated, time: .standard))
                }
            }
            .font(.caption.monospacedDigit())

            Label(inspection.syncReadiness.title, systemImage: readinessIcon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(readinessColor)

            Text(inspection.syncReadiness.detail)
                .font(.caption2)
                .foregroundStyle(.secondary)

            Text("Die Metadaten ergänzen die optischen QR-Anker. Das Video bleibt unverändert und kann nach dem Scan mit einer lokalen Fahrt verknüpft werden.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.12)))
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
        }
    }

    private var readinessIcon: String {
        inspection.syncReadiness == .timecodeAndQR
            ? "checkmark.circle.fill"
            : "qrcode.viewfinder"
    }

    private var readinessColor: Color {
        inspection.syncReadiness == .timecodeAndQR ? .green : .orange
    }
}

private struct CameraVideoQRScanCard: View {
    let result: CameraVideoQRScanResult

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: result.anchorCount > 0 ? "qrcode.viewfinder" : "qrcode")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(result.anchorCount > 0 ? .green : .orange)

            Text("\(result.scannedFrameCount) begrenzte Videobilder geprüft")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            if let ride = result.primaryRide {
                Text("Fahrt \(ride.rideID.uuidString.lowercased().prefix(8)) · \(ride.anchors.count) eindeutige Anker")
                    .font(.caption.monospaced())

                ForEach(Array(ride.anchors.enumerated()), id: \.offset) { _, anchor in
                    HStack {
                        Text(anchor.event.title)
                        Spacer()
                        Text("Video \(formatVideoDuration(anchor.videoPTSSeconds))")
                            .monospacedDigit()
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }

                if let alignment = ride.alignment {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                        qrRow("Sync", alignment.quality == .exact ? "Exakt" : "Manuell prüfen")
                        qrRow("Offset", String(format: "%+.3f s", alignment.offsetSeconds))
                        qrRow("Drift", String(format: "%+.0f ppm", alignment.driftPPM))
                        qrRow("Restfehler", String(format: "%.3f s", alignment.rmsResidualSeconds))
                    }
                    .font(.caption2.monospacedDigit())
                } else if ride.anchors.count == 1 {
                    Text("Ein Anker bestimmt nur den Offset. Für Driftkorrektur auch den Endcode filmen.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                } else {
                    Text("Die erkannten Anker sind nicht plausibel ausrichtbar und müssen manuell geprüft werden.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            } else {
                Text("Kein gültiger Streckenschmiede-Code gefunden. Filme Start und Ende jeweils mindestens fünf Sekunden bildfüllend und wähle das Video erneut.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if result.rides.count > 1 {
                Label("Codes mehrerer Fahrten erkannt – keine automatische Verknüpfung.", systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            if result.ignoredQRCodeCount > 0 {
                Text("\(result.ignoredQRCodeCount) fremde oder ungültige QR-Codes ignoriert")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text("Lange Videos werden absichtlich nicht vollständig Bild für Bild dekodiert: Anfang und Ende sind dicht, dazwischen liegen begrenzte Stichproben.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.12)))
    }

    private var title: String {
        switch result.anchorCount {
        case 0:
            return "Keine gültigen QR-Anker gefunden"
        case 1:
            return "1 gültiger QR-Anker erkannt"
        default:
            return "\(result.anchorCount) gültige QR-Anker erkannt"
        }
    }

    @ViewBuilder
    private func qrRow(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value)
        }
    }
}

private struct CameraSyncFullscreenView: View {
    @ObservedObject var ride: RideTracker
    let event: CameraSyncEvent
    @Binding var sequence: Int
    let includeGPS: Bool
    let boostBrightness: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var elapsedSeconds = 0
    @State private var runID = UUID()
    @State private var payload: CameraSyncPayload?
    @State private var qrImage: UIImage?
    @State private var originalBrightness: CGFloat?
    @State private var originalIdleTimerDisabled: Bool?

    private var stage: CameraSyncCaptureStage {
        CameraSyncCaptureTimeline.stage(at: elapsedSeconds)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topTrailing) {
                Color.black

                VStack(spacing: 14) {
                    Spacer(minLength: 24)

                    switch stage {
                    case let .preparing(secondsRemaining):
                        Image(systemName: "viewfinder")
                            .font(.system(size: 72, weight: .ultraLight))
                            .foregroundStyle(.orange)
                        Text("KAMERA AUSRICHTEN")
                            .font(.headline.weight(.black))
                            .foregroundStyle(.orange)
                        Text("\(secondsRemaining)")
                            .font(.system(size: 120, weight: .black, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())

                    case let .exposing(secondsRemaining):
                        qrPanel(maximumSize: min(geometry.size.width - 24, geometry.size.height * 0.66))
                        Text("\(secondsRemaining) s RUHIG HALTEN")
                            .font(.headline.weight(.black))
                            .foregroundStyle(.orange)
                            .monospacedDigit()
                        ProgressView(
                            value: Double(elapsedSeconds - CameraSyncCaptureTimeline.preparationSeconds),
                            total: Double(CameraSyncCaptureTimeline.minimumExposureSeconds)
                        )
                        .tint(.orange)
                        .padding(.horizontal, 32)

                    case .complete:
                        qrPanel(maximumSize: min(geometry.size.width - 24, geometry.size.height * 0.66))
                        Label("Mindestens 5 Sekunden erfasst", systemImage: "checkmark.circle.fill")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.green)
                        Button {
                            sequence += 1
                            payload = nil
                            qrImage = nil
                            runID = UUID()
                        } label: {
                            Label("Noch einmal filmen", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(RideGlassButtonStyle())
                        .tint(.orange)
                    }

                    if let payload {
                        VStack(spacing: 4) {
                            Text(payload.event.title.uppercased())
                                .font(.headline.weight(.black))
                                .foregroundStyle(.orange)
                            Text("Fahrt \(payload.rideID.prefix(8)) · Code \(payload.sequence)")
                                .font(.caption.monospaced())
                            Text("\(payload.utc) · \(formatCameraDuration(payload.rideElapsedMilliseconds))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer(minLength: 16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 12)

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.title3.weight(.bold))
                        .frame(width: 52, height: 52)
                        .background(.black.opacity(0.72), in: Circle())
                }
                .tint(.white)
                .padding(12)
                .accessibilityLabel("Vollbild-Code schließen")
            }
        }
        .ignoresSafeArea()
        .background(.black)
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .task(id: runID) {
            elapsedSeconds = 0
            for nextSecond in 1...CameraSyncCaptureTimeline.totalSeconds {
                do {
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                } catch {
                    return
                }
                if CameraSyncCaptureTimeline.beginsExposure(at: nextSecond) {
                    refreshExposureCode()
                }
                elapsedSeconds = nextSecond
            }
        }
        .onAppear(perform: applyDisplayOverrides)
        .onDisappear(perform: restoreDisplayOverrides)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                applyDisplayOverrides()
                if elapsedSeconds > 0 {
                    if payload != nil {
                        sequence += 1
                    }
                    payload = nil
                    qrImage = nil
                    runID = UUID()
                }
            } else {
                restoreDisplayOverrides()
            }
        }
    }

    private func qrPanel(maximumSize: CGFloat) -> some View {
        Group {
            if let qrImage, let payload {
                Image(uiImage: qrImage)
                    .resizable()
                    .interpolation(.none)
                    .scaledToFit()
                    .accessibilityLabel("QR-Code \(payload.event.title) für die Kamera")
            } else {
                ProgressView()
                    .tint(.orange)
                    .accessibilityLabel("QR-Code wird erzeugt")
            }
        }
        .frame(width: maximumSize, height: maximumSize)
        .padding(12)
        .background(.white)
    }

    private func refreshExposureCode() {
        let newPayload = CameraSyncPayload.make(
            rideID: ride.rideID,
            event: event,
            sequence: sequence,
            date: Date(),
            rideElapsedMilliseconds: ride.elapsedMilliseconds,
            latitude: ride.currentCoordinate?.latitude,
            longitude: ride.currentCoordinate?.longitude,
            horizontalAccuracy: ride.currentHorizontalAccuracy,
            includeGPS: includeGPS
        )
        payload = newPayload
        if let data = try? newPayload.encodedData() {
            qrImage = CameraQRCodeGenerator.image(for: data)
        } else {
            qrImage = nil
        }
    }

    private func applyDisplayOverrides() {
        if originalIdleTimerDisabled == nil {
            originalIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
        }
        UIApplication.shared.isIdleTimerDisabled = true
        if boostBrightness {
            if originalBrightness == nil {
                originalBrightness = UIScreen.main.brightness
            }
            UIScreen.main.brightness = 1
        }
    }

    private func restoreDisplayOverrides() {
        if let originalIdleTimerDisabled {
            UIApplication.shared.isIdleTimerDisabled = originalIdleTimerDisabled
            self.originalIdleTimerDisabled = nil
        }
        if let originalBrightness {
            UIScreen.main.brightness = originalBrightness
            self.originalBrightness = nil
        }
    }
}

private func formatCameraDuration(_ milliseconds: Int64) -> String {
    let totalSeconds = max(0, milliseconds / 1_000)
    let hours = totalSeconds / 3_600
    let minutes = (totalSeconds % 3_600) / 60
    let seconds = totalSeconds % 60
    return String(format: "%02d:%02d:%02d", Int(hours), Int(minutes), Int(seconds))
}

private func formatVideoDuration(_ seconds: Double) -> String {
    let totalSeconds = max(0, Int(seconds.rounded()))
    let hours = totalSeconds / 3_600
    let minutes = (totalSeconds % 3_600) / 60
    let remainder = totalSeconds % 60
    return String(format: "%02d:%02d:%02d", hours, minutes, remainder)
}

private func formatFrameRate(_ frameRate: Double) -> String {
    if abs(frameRate.rounded() - frameRate) < 0.01 {
        return String(format: "%.0f", frameRate)
    }
    return String(format: "%.2f", frameRate)
}

