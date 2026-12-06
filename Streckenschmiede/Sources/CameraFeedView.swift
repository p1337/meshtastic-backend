import SwiftUI
import Combine
import UIKit
import UniformTypeIdentifiers

enum CameraCockpitPresentation: String, Equatable {
    case compact, docked, floating
}

/// Keeps the same video transport and recording session in every layout.
struct CameraDashboardPreview: View {
    @ObservedObject var model: CameraLiveModel
    @ObservedObject var remote: OsmoCameraRemote
    let presentation: CameraCockpitPresentation
    let onPresentation: (CameraCockpitPresentation) -> Void
    let openSettings: () -> Void

    var body: some View {
        ZStack {
            Color.black
            if model.isLive {
                CameraStreamPreview(model: model, mirrored: model.mirrorPreview, orientation: model.pictureOrientation)
                    .allowsHitTesting(false)
            } else {
                Button(action: openSettings) {
                    Label("Kamera verbinden", systemImage: "video.slash")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if model.isLive { onPresentation(presentation == .docked ? .compact : .docked) }
        }
        .overlay(alignment: .bottomLeading) {
            if model.isLive {
                let recording = model.phoneRecording == .writing || remote.recording == true
                Label(recording ? "REC" : "LIVE", systemImage: "circle.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(recording ? .red : .green)
                    .padding(5)
                    .background(.black.opacity(0.65), in: Capsule())
                    .padding(5)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if model.isLive && presentation == .docked {
                Menu {
                    CameraOrientationMenuItems(model: model)
                } label: {
                    Image(systemName: "rotate.right")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(RideHapticPlainButtonStyle())
                .accessibilityLabel("Kamerabild drehen")
                .padding(3)
            }
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 1) {
                if presentation == .docked {
                    control("arrow.up.and.down.and.arrow.left.and.right", "Kamerabild frei verschieben") {
                        onPresentation(.floating)
                    }
                } else {
                    control("rectangle.topthird.inset.filled", "Kamera oben andocken") {
                        onPresentation(.docked)
                    }
                }
                control("arrow.down.right.and.arrow.up.left", "Kamera verkleinern") {
                    onPresentation(.compact)
                }
                if presentation == .docked {
                    control("gearshape", "Kameraeinstellungen", action: openSettings)
                }
            }
            .padding(3)
        }
        .accessibilityLabel("Actioncam im Navigationscockpit")
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(RideHapticPlainButtonStyle())
        .accessibilityLabel(label)
    }
}

struct CameraOrientationMenuItems: View {
    @ObservedObject var model: CameraLiveModel

    var body: some View {
        Picker("Bildausrichtung", selection: $model.previewRotation) {
            ForEach(CameraPreviewRotation.allCases) { choice in
                Text(choice.title).tag(choice)
            }
        }
        Divider()
        Button {
            model.rotatePreview(by: -1)
        } label: { Label("90° nach links drehen", systemImage: "rotate.left") }
        Button {
            model.rotatePreview(by: 1)
        } label: { Label("90° nach rechts drehen", systemImage: "rotate.right") }
        Button {
            model.rotatePreview(by: 2)
        } label: { Label("Um 180° drehen", systemImage: "arrow.uturn.down") }
        Toggle("Spiegeln", isOn: $model.mirrorPreview)
    }
}

struct CameraStreamPreview: UIViewRepresentable {
    let model: CameraLiveModel
    let mirrored: Bool
    let orientation: CameraPictureOrientation

    final class Coordinator {
        var video: AnyCancellable?
        var reset: AnyCancellable?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> CameraSampleSurface {
        let surface = CameraSampleSurface(frame: .zero)
        surface.isUserInteractionEnabled = false
        surface.setPictureOrientation(orientation, mirrored: mirrored)
        context.coordinator.video = model.frames.sink { [weak surface, weak model] frame in
            guard let surface, let model else { return }
            surface.setPictureOrientation(model.pictureOrientation, mirrored: model.mirrorPreview)
            surface.show(frame)
        }
        context.coordinator.reset = model.resetPreview.sink { [weak surface] _ in
            surface?.reset()
        }
        return surface
    }
    func updateUIView(_ uiView: CameraSampleSurface, context: Context) {
        uiView.setPictureOrientation(orientation, mirrored: mirrored)
    }
    static func dismantleUIView(_ uiView: CameraSampleSurface, coordinator: Coordinator) {
        coordinator.video?.cancel()
        coordinator.reset?.cancel()
        uiView.reset()
    }
}

struct CameraCockpitCell: View {
    @ObservedObject var model: CameraLiveModel
    @ObservedObject var remote: OsmoCameraRemote
    let textSize: CockpitTextSize
    var expandedHeight: CGFloat? = nil

    private var height: CGFloat {
        if let expandedHeight { return expandedHeight }
        switch textSize {
        case .compact: return 46
        case .medium: return 62
        case .large: return 112
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if model.isLive {
                CameraStreamPreview(model: model, mirrored: model.mirrorPreview, orientation: model.pictureOrientation)
                    .allowsHitTesting(false)
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4))
                    .padding(3)
            } else {
                VStack(spacing: 2) {
                    Image(systemName: "video")
                        .font(.system(size: textSize == .large ? 22 : 12, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(remote.paired ? "WLAN-Livebild verbinden" : model.wantsDirectConnection ? "Kamera wird erneut verbunden" : model.streamReceived ? "Kein Livebild" : "Kamera verbinden")
                        .font(.system(size: textSize == .large ? 12 : 9, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if model.phoneRecording == .writing || remote.recording == true {
                HStack(spacing: 3) {
                    Circle().fill(.red).frame(width: 5, height: 5)
                    Text("REC").font(.system(size: 8, weight: .black))
                }
                .foregroundStyle(.white)
                .padding(3)
                .background(.black.opacity(0.7), in: Capsule())
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(3)
            }
        }
        .frame(maxWidth: .infinity, minHeight: height, maxHeight: height)
        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(.white.opacity(0.24), lineWidth: 0.75))
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityLabel(model.isLive ? "Kamera Livebild" : "Kamera verbinden")
        .accessibilityHint(model.isLive ? "Antippen zum Andocken, ziehen zum Platzieren, gedrückt halten für Größe und Einstellungen." : "Antippen zum Verbinden")
    }
}

private enum CameraConnectionStep: String, Identifiable {
    case automatic, choose, wifi, bluetooth
    var id: String { rawValue }
}

struct CameraFeedView: View {
    @ObservedObject var model: CameraLiveModel
    @ObservedObject var ride: RideTracker
    @ObservedObject private var remote: OsmoCameraRemote
    @ObservedObject private var direct: OsmoDirectLive
    @Environment(\.dismiss) private var dismiss
    let showInCockpit: () -> Void
    @State private var choosingFolder = false
    @State private var folderError: String?
    @State private var connectionRequest: CameraConnectionStep?
    @State private var settingsExpanded = false

    init(model: CameraLiveModel, ride: RideTracker, showInCockpit: @escaping () -> Void) {
        self.model = model
        self.ride = ride
        self.showInCockpit = showInCockpit
        self.remote = model.remote
        self.direct = model.direct
    }

    private var capabilities: CameraConnectionCapabilities {
        CameraConnectionCapabilities(live: model.isLive, bluetooth: remote.paired)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if capabilities.connected {
                        if capabilities.live {
                            preview
                        } else {
                            bluetoothOnlyHeader
                        }
                        connectionSummary
                        recordingPanel
                        cameraSettings
                    } else {
                        disconnectedContent
                    }
                }
                .padding(16)
            }
            .navigationTitle("Actioncam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { model.refreshAddresses() }
        .onChange(of: capabilities.connected) { _, connected in
            if !connected {
                settingsExpanded = false
            }
        }
        .sheet(item: $connectionRequest) { step in
            CameraConnectionAssistant(model: model, remote: remote, initialStep: step)
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            do { try model.setFolder(result.get()); folderError = nil }
            catch { folderError = "Ordner kann nicht verwendet werden: " + error.localizedDescription }
        }
    }

    private var disconnectedContent: some View {
        VStack(spacing: 20) {
            Image(systemName: "video.slash")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.orange)
                .padding(.top, 18)
            Text(model.wantsDirectConnection ? "Kamera wird verbunden" : "Keine Kamera verbunden")
                .font(.title2.bold())
            if model.wantsDirectConnection {
                Text(direct.status).font(.subheadline)
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Automatische Verbindung beenden", role: .destructive) {
                    model.stopReceiver()
                }.font(.subheadline)
            }
            Button {
                connectionRequest = .automatic
            } label: {
                Label("Kamera verbinden", systemImage: "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(RideGlassButtonStyle())
            .foregroundStyle(.orange)
            Text("Kamera einschalten. BikeXercise verbindet zuerst Bluetooth und anschließend das eigene Kamera-WLAN.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Andere Verbindungsmethode") { connectionRequest = .choose }
                .font(.subheadline)
            if model.phoneRecording == .finishing {
                HStack { ProgressView(); Text("Letzte Aufnahme wird gespeichert …") }
                    .font(.caption)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var bluetoothOnlyHeader: some View {
        VStack(spacing: 10) {
            Image(systemName: "video.fill").font(.system(size: 36)).foregroundStyle(.green)
            Text(remote.connectedName ?? "Kamera").font(.title2.bold())
            Label("Bluetooth verbunden", systemImage: "checkmark.circle.fill")
                .font(.subheadline).foregroundStyle(.green)
            Text("Für das Livebild und die iPhone-Aufnahme wird zusätzlich WLAN benötigt.")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                connectionRequest = .automatic
            } label: {
                Label("Livebild verbinden", systemImage: "wifi")
                    .frame(maxWidth: .infinity, minHeight: 42)
            }.buttonStyle(RideGlassButtonStyle())
        }.frame(maxWidth: .infinity).padding(.vertical, 12)
    }

    private var preview: some View {
        VStack(spacing: 10) {
            CameraStreamPreview(model: model, mirrored: model.mirrorPreview, orientation: model.pictureOrientation)
                .aspectRatio(16/9, contentMode: .fit)
                .background(.black)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) {
                        Circle().fill(.green).frame(width: 7, height: 7)
                        Text("LIVE" + (model.resolution.map { " · " + $0 } ?? ""))
                            .font(.caption2.bold())
                    }.padding(7).background(.black.opacity(0.7), in: Capsule()).padding(8)
                }
                .onTapGesture { showInCockpit() }
            VStack(alignment: .leading, spacing: 9) {
                Text("Bildausrichtung").font(.subheadline.bold())
                Picker("Bildausrichtung", selection: $model.previewRotation) {
                    Text("Auto").tag(CameraPreviewRotation.automatic)
                    Text("0°").tag(CameraPreviewRotation.normal)
                    Text("90°").tag(CameraPreviewRotation.right)
                    Text("180°").tag(CameraPreviewRotation.upsideDown)
                    Text("270°").tag(CameraPreviewRotation.left)
                }
                .pickerStyle(.segmented)
                HStack(spacing: 8) {
                    Button {
                        model.rotatePreview(by: -1)
                    } label: {
                        Label("90° links", systemImage: "rotate.left")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }.buttonStyle(RideGlassButtonStyle())
                    Button {
                        model.rotatePreview(by: 1)
                    } label: {
                        Label("90° rechts", systemImage: "rotate.right")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }.buttonStyle(RideGlassButtonStyle())
                }
                Toggle("Rückfahrkamera spiegeln", isOn: $model.mirrorPreview)
                    .font(.subheadline)
                if model.previewRotation == .automatic {
                    Text(model.reportedOrientation == nil ?
                         "Kamera meldet keine Ausrichtung. Bild wird wie übertragen angezeigt." :
                         "Kameraausrichtung aus dem Videostream übernommen.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Die Einstellung bleibt gespeichert und gilt für alle Livebild-Ansichten. Aufnahmedateien bleiben unverändert.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(10)
            .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 12)))
            Button(action: showInCockpit) {
                Label("Vollbild · oben auf der Karte", systemImage: "rectangle.topthird.inset.filled")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }.buttonStyle(RideGlassButtonStyle())
        }
    }

    private var connectionSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("WLAN", systemImage: "wifi")
                Spacer()
                if capabilities.live {
                    Label("Livebild", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Text("Nicht verbunden").foregroundStyle(.secondary)
                }
            }
            HStack {
                Label("Bluetooth", systemImage: "dot.radiowaves.left.and.right")
                Spacer()
                if capabilities.bluetooth {
                    Label("Verbunden", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else if direct.phase == .streaming || direct.phase == .connectingVideo {
                    Text("Für WLAN freigegeben").foregroundStyle(.secondary)
                } else {
                    Button("Verbinden") { connectionRequest = .bluetooth }
                        .foregroundStyle(.orange)
                }
            }
            if capabilities.bluetooth {
                if let battery = remote.battery { LabeledContent("Kameraakku", value: "\(battery) %") }
                if let storage = remote.storageMB {
                    LabeledContent("Kameraspeicher frei", value: String(format: "%.1f GB", Double(storage)/1000))
                }
            }
        }.font(.subheadline).padding(12)
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 16)))
    }

    private var recordingPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Aufnahme", systemImage: "record.circle").font(.headline)
            Toggle("Mit Fahrt automatisch aufnehmen", isOn: $model.autoRecordWithRide)
                .font(.subheadline)
            if capabilities.live && capabilities.bluetooth {
                Picker("Aufnahmeziel", selection: $model.storageTarget) {
                    ForEach(CameraLiveModel.StorageTarget.allCases) { target in
                        Text(target.title).tag(target)
                    }
                }.pickerStyle(.segmented)
            } else {
                LabeledContent("Aufnahmeziel", value: capabilities.live ? "iPhone / Dateien" : "Kamera")
            }
            CameraRecordingControl(model: model, ride: ride, remote: remote)
            if capabilities.live && !ride.active && !model.hasPhoneRecording {
                Text("Für die iPhone-Aufnahme zuerst eine Fahrtaufzeichnung starten.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if capabilities.bluetooth && !remote.canControlRecording && remote.recording != true {
                Text(remote.commandInFlight ? "Warte auf Kamerabestätigung …" :
                     remote.recording == nil ? "Warte auf aktuellen Kamerastatus." :
                     "Für die Kameraaufnahme einen unterstützten Videomodus wählen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if capabilities.live || model.phoneRecording != .idle || model.lastSavedURL != nil {
                Text(model.recordingStatus).font(.caption).foregroundStyle(.secondary)
            }
        }.padding(12)
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 16)))
    }

    /// The advanced controls are deliberately below preview, connection and
    /// record. They are never instantiated on the disconnected landing page.
    private var cameraSettings: some View {
        DisclosureGroup("Kameraeinstellungen", isExpanded: $settingsExpanded) {
            VStack(alignment: .leading, spacing: 12) {
                if capabilities.live {
                    LabeledContent("Videoformat", value: model.resolution.map { "MP4 · H.264 · " + $0 } ?? "MP4 · H.264")
                    LabeledContent("Freier iPhone-Speicher", value: String(format: "%.1f GB", model.availableGB))
                    Button {
                        choosingFolder = true
                    } label: {
                        Label(model.folderName.map { "Ordner: " + $0 } ?? "Zusätzlichen Dateien-Ordner wählen",
                              systemImage: "folder")
                    }
                    if model.folderName != nil {
                        Button("Nur in BikeXercise speichern") { model.clearFolder() }
                    }
                    if let folderError {
                        Text(folderError).font(.caption).foregroundStyle(.orange)
                    }
                    if let url = model.lastSavedURL {
                        ShareLink(item: url) {
                            Label("Letztes MP4 teilen", systemImage: "square.and.arrow.up")
                        }
                    }
                    Text("Videos werden lokal mit der Fahrt verknüpft. Ein zusätzlicher Ordner erhält nach Aufnahmeende eine Kopie. iPhone-Aufnahme ohne Ton; bei Sperrbildschirm oder Verbindungsverlust wird die MP4 abgeschlossen. Rückblick ersetzt nicht den direkten Blick nach hinten.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button(role: .destructive) {
                        model.stopReceiver()
                    } label: {
                        Label("WLAN-Livebild trennen", systemImage: "wifi.slash")
                    }
                }
                if capabilities.bluetooth {
                    LabeledContent("Kamera", value: remote.connectedName ?? "DJI Osmo")
                    LabeledContent("Kameramodus", value: remote.modeDescription)
                    if let resolution = remote.cameraResolution {
                        LabeledContent("Kameraauflösung", value: resolution)
                    }
                    Text("Die Kamera speichert entsprechend ihrer eigenen Auflösung und Speicherwahl. Bluetooth allein liefert kein Videobild.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button(role: .destructive) {
                        remote.disconnect()
                    } label: {
                        Label("Bluetooth trennen", systemImage: "xmark.circle")
                    }
                }
            }.font(.subheadline).padding(.top, 12)
        }
        .padding(12)
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 16)))
    }
}

/// Guided setup: a receiver listening on a port is not a camera connection.
/// Likewise a discovered BLE peripheral or pending pairing is not connected.
private struct CameraConnectionAssistant: View {
    @ObservedObject var model: CameraLiveModel
    @ObservedObject var remote: OsmoCameraRemote
    @ObservedObject private var direct: OsmoDirectLive
    @Environment(\.dismiss) private var dismiss
    @State private var step: CameraConnectionStep
    @State private var ownsDirect = false
    @State private var copiedCameraPassword = false
    @State private var ownsReceiver = false
    @State private var ownsBluetoothAttempt = false
    @State private var didStart = false
    @State private var copiedAddress: String?
    private let refresh = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    init(model: CameraLiveModel, remote: OsmoCameraRemote, initialStep: CameraConnectionStep) {
        self.model = model
        self.remote = remote
        self.direct = model.direct
        _step = State(initialValue: initialStep)
    }

    private var completed: Bool {
        switch step {
        case .automatic, .wifi: return model.isLive
        case .bluetooth: return remote.paired
        case .choose: return model.isLive || remote.paired
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch step {
                    case .automatic: automaticSetup
                    case .choose: chooseConnection
                    case .wifi: wifiSetup
                    case .bluetooth: bluetoothSetup
                    }
                }.padding(18)
            }
            .navigationTitle("Kamera verbinden")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(completed ? "Schließen" : "Abbrechen") { dismiss() }
                }
                if step != .choose {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Auswahl") { changeStep(.choose) }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if !didStart { didStart = true; beginStep() }
        }
        .onDisappear { abandonIncompleteAttempts() }
        .onReceive(refresh) { _ in
            if step == .automatic && direct.phase == .manualWiFi && direct.hasCameraSubnet {
                direct.continueAfterManualWiFi()
            }
            if step == .wifi && (model.listening || model.starting) && !model.isLive {
                model.refreshAddresses()
            }
        }
    }

    private var chooseConnection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Wie möchtest du deine Kamera nutzen?")
                .font(.title2.bold())
            Text("Kamera einschalten und in die Nähe des iPhones bringen.")
                .foregroundStyle(.secondary)
            Button {
                changeStep(.automatic)
            } label: {
                choice(icon: "video", title: "DJI automatisch verbinden",
                       detail: "Bluetooth und Kamera-WLAN werden automatisch eingerichtet.",
                       recommended: true)
            }.buttonStyle(RideHapticPlainButtonStyle())
            Button {
                changeStep(.wifi)
            } label: {
                choice(icon: "wifi", title: "Manuell über DJI Mimo (RTMP)",
                       detail: "Ausweichweg über ein gemeinsames WLAN. Nicht das eigene WLAN der Kamera.",
                       recommended: false)
            }.buttonStyle(RideHapticPlainButtonStyle())
            Button {
                changeStep(.bluetooth)
            } label: {
                choice(icon: "dot.radiowaves.left.and.right", title: "Bluetooth-Steuerung",
                       detail: "Nur Kameraaufnahme starten oder stoppen, Akku und Kamerastatus abfragen.",
                       recommended: false)
            }.buttonStyle(RideHapticPlainButtonStyle())
            Text("WLAN überträgt das Video. Bluetooth überträgt Steuerbefehle – kein Livebild.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func choice(icon: String, title: String, detail: String, recommended: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 25, weight: .semibold))
                .foregroundStyle(.orange).frame(width: 35)
            VStack(alignment: .leading, spacing: 6) {
                if recommended {
                    Text("EMPFOHLEN").font(.caption2.bold()).foregroundStyle(.orange)
                }
                Text(title).font(.headline).foregroundStyle(.white)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 16), interactive: true))
    }

    private func changeStep(_ next: CameraConnectionStep) {
        abandonIncompleteAttempts()
        copiedAddress = nil
        step = next
        beginStep()
    }

    private func beginStep() {
        switch step {
        case .choose: break
        case .automatic: startAutomatic()
        case .wifi: startWiFi()
        case .bluetooth: startBluetooth()
        }
    }

    private func startAutomatic() {
        guard !model.isLive, !remote.paired, remote.connectedName == nil, !remote.scanning else { return }
        ownsDirect = !model.wantsDirectConnection
        model.startDirect()
    }

    private func startWiFi() {
        if !model.isLive && !model.listening && !model.starting {
            ownsReceiver = true
            model.startReceiver()
        }
        model.refreshAddresses()
    }

    private func startBluetooth() {
        guard !remote.paired, remote.connectedName == nil, !remote.scanning,
              direct.phase == .idle || direct.phase == .failed else { return }
        if model.wantsDirectConnection { model.stopReceiver() }
        ownsBluetoothAttempt = true
        remote.scan()
    }

    private func abandonIncompleteAttempts() {
        if ownsDirect && !model.isLive &&
            !UserDefaults.standard.bool(forKey: "cameraKeepDirectConnection") { model.stopReceiver() }
        ownsDirect = false
        if ownsBluetoothAttempt && !remote.paired {
            if remote.connectedName != nil { remote.disconnect(reason: "Kopplung abgebrochen") }
            else { remote.stopScan() }
        }
        if ownsReceiver && !model.isLive { model.stopReceiver() }
        ownsReceiver = false
        ownsBluetoothAttempt = false
    }

    private var automaticSetup: some View {
        VStack(alignment: .leading, spacing: 18) {
            if model.isLive {
                successHeader("Kamera verbunden", detail: model.resolution.map { "Livebild · " + $0 } ?? "Livebild empfangen")
                CameraStreamPreview(model: model, mirrored: model.mirrorPreview, orientation: model.pictureOrientation)
                    .aspectRatio(16/9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Button {
                    dismiss()
                } label: {
                    Text("Fertig").frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(RideGlassButtonStyle())
            } else if remote.paired || remote.scanning || remote.connectedName != nil {
                Text("Bluetooth-Steuerung ist bereits aktiv.").font(.headline)
                Text("Für das direkte Livebild muss die Fernsteuerungsverbindung kurz freigegeben werden. Beende vorher eine laufende Kameraaufnahme.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button {
                    remote.disconnect()
                    startAutomatic()
                } label: {
                    Text("Livebild verbinden").frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(RideGlassButtonStyle())
                .disabled(remote.recording == true || remote.commandInFlight)
            } else {
                Image(systemName: direct.phase == .manualWiFi ? "wifi" : "video")
                    .font(.system(size: 40)).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity)
                Text("DJI Action 5 Pro").font(.title2.bold())
                    .frame(maxWidth: .infinity)
                HStack(spacing: 10) {
                    if direct.busy { ProgressView() }
                    Text(direct.status).font(.headline)
                }.frame(maxWidth: .infinity)
                if direct.phase == .chooseDevice {
                    ForEach(direct.devices) { device in
                        Button {
                            direct.connect(device.id)
                        } label: {
                            Label(device.name, systemImage: "video")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(RideGlassButtonStyle())
                    }
                } else if direct.phase == .approval {
                    Text("Bitte einmal die Kopplung direkt am Kameradisplay bestätigen.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else if direct.phase == .manualWiFi {
                    if let name = direct.networkName {
                        LabeledContent("Kamera-WLAN", value: name)
                    }
                    Text("Öffne iPhone-Einstellungen → WLAN und wähle das Kameranetz. Komm anschließend hierher zurück. BikeXercise prüft die Verbindung automatisch. Keine RTMP-Adresse und kein zweites Gerät nötig.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let password = direct.manualPassword {
                        Button {
                            UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: password]],
                                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(90)])
                            copiedCameraPassword = true
                        } label: {
                            Label(copiedCameraPassword ? "Passwort kopiert" : "Kamera-Passwort kopieren",
                                  systemImage: copiedCameraPassword ? "checkmark" : "doc.on.doc")
                        }.font(.subheadline)
                    }
                    Button {
                        direct.continueAfterManualWiFi()
                    } label: {
                        Label("WLAN verbunden – weiter", systemImage: "arrow.right.circle")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(RideGlassButtonStyle())
                    Button("Erneut automatisch verbinden") {
                        model.stopReceiver()
                        startAutomatic()
                    }.font(.subheadline)
                } else if direct.phase == .failed || direct.phase == .idle {
                    Button {
                        startAutomatic()
                    } label: {
                        Label("Erneut verbinden", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(RideGlassButtonStyle())
                    Button("Andere Verbindungsmethode") { changeStep(.choose) }
                        .font(.subheadline)
                } else {
                    Text("Kamera eingeschaltet lassen. Eine eventuelle Bluetooth- oder WLAN-Systemabfrage bestätigen. BikeXercise übernimmt den Rest.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Text("Direktes DJI-Livebild · experimentell. Kein Mimo, keine manuelle RTMP-Adresse erforderlich. Kamera muss bereits aktiviert sein. Die native Vorschau ist bei der Action 5 Pro typischerweise 720p, unabhängig von der Aufnahmeauflösung der Kamera.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var wifiSetup: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.isLive {
                successHeader("Livebild verbunden", detail: model.resolution ?? "Videobild empfangen")
                CameraStreamPreview(model: model, mirrored: model.mirrorPreview, orientation: model.pictureOrientation)
                    .aspectRatio(16/9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Button("Fertig") { dismiss() }
                    .buttonStyle(RideGlassButtonStyle()).frame(maxWidth: .infinity)
                if !remote.paired && (direct.phase == .idle || direct.phase == .failed) {
                    Button {
                        changeStep(.bluetooth)
                    } label: {
                        Label("Bluetooth-Steuerung ergänzen", systemImage: "dot.radiowaves.left.and.right")
                            .frame(maxWidth: .infinity, minHeight: 32)
                    }.buttonStyle(RideGlassButtonStyle())
                    Text("Optional. Je nach DJI-Modus können Mimo und Bluetooth-Fernsteuerung miteinander konkurrieren.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("WLAN-Livebild").font(.title2.bold())
                setupInstruction(1, "Gemeinsames WLAN herstellen",
                                 "Nur für den manuellen RTMP-Weg: iPhone und Kamera mit einem gemeinsamen WLAN oder Hotspot verbinden. Wenn das iPhone bereits mit dem Osmo-eigenen WLAN verbunden ist, stattdessen automatische DJI-Verbindung wählen.")
                Button("Zur automatischen DJI-Verbindung") { changeStep(.automatic) }
                    .buttonStyle(RideGlassButtonStyle())
                setupInstruction(2, "DJI Mimo: Livestream einrichten",
                                 "In Mimo RTMP wählen. Empfohlen: H.264, 1080p und 3 Mbit/s. Möglichst ein zweites Gerät für Mimo verwenden.")
                if model.starting {
                    HStack { ProgressView(); Text("Lokaler WLAN-Empfänger startet …") }
                        .font(.subheadline)
                } else if model.listening {
                    if model.streamURLs.isEmpty {
                        Label("Noch keine lokale WLAN-Adresse. Netzwerk prüfen.", systemImage: "exclamationmark.triangle")
                            .font(.subheadline).foregroundStyle(.orange)
                    } else {
                        ForEach(model.streamURLs, id: \.self) { address in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(address).font(.caption.monospaced()).textSelection(.enabled)
                                Button {
                                    UIPasteboard.general.string = address
                                    copiedAddress = address
                                } label: {
                                    Label(copiedAddress == address ? "Adresse kopiert" : "RTMP-Adresse kopieren",
                                          systemImage: copiedAddress == address ? "checkmark" : "doc.on.doc")
                                }.foregroundStyle(.orange)
                            }.padding(10).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    Button {
                        model.refreshAddresses()
                    } label: {
                        Label("WLAN-Adresse erneut prüfen", systemImage: "arrow.clockwise")
                    }.font(.subheadline)
                } else {
                    Button {
                        startWiFi()
                    } label: {
                        Label("WLAN-Empfänger erneut starten", systemImage: "wifi")
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }.buttonStyle(RideGlassButtonStyle())
                }
                setupInstruction(3, "Stream starten",
                                 "Die vollständige RTMP-Adresse in Mimo übernehmen und Livestream starten. BikeXercise zeigt erst bei tatsächlich empfangenem Video eine erfolgreiche Verbindung an.")
                HStack(spacing: 10) {
                    if model.starting || model.listening || model.streamReceived { ProgressView() }
                    Text(model.streamStatus).font(.subheadline)
                }.foregroundStyle(.secondary)
                Button("iPhone-App-Einstellungen öffnen", action: openAppSettings)
                    .font(.subheadline)
                if let url = URL(string: "https://support.dji.com/help/content?customId=01700006728&lang=de&paperDocType=ARTICLE&re=DE&spaceId=17") {
                    Link("DJI-Livestream-Anleitung", destination: url).font(.caption)
                }
                Text("Diese manuelle RTMP-Methode ist nur der Ausweichweg. Für deine Action 5 Pro ist die automatische DJI-Verbindung empfohlen. Nur im eigenen lokalen Netz verwenden, keinen Port ins Internet freigeben.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var bluetoothSetup: some View {
        VStack(alignment: .leading, spacing: 14) {
            if remote.paired {
                successHeader("Bluetooth verbunden", detail: remote.connectedName ?? "DJI-Kamera")
                Button {
                    dismiss()
                } label: {
                    Text("Fertig").frame(maxWidth: .infinity, minHeight: 38)
                }.buttonStyle(RideGlassButtonStyle())
                if !model.isLive {
                    Button {
                        changeStep(.wifi)
                    } label: {
                        Label("Zusätzlich Livebild verbinden", systemImage: "wifi")
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }.buttonStyle(RideGlassButtonStyle())
                }
            } else {
                Text("Bluetooth-Steuerung").font(.title2.bold())
                setupInstruction(1, "Kamera einschalten",
                                 "Bluetooth am iPhone aktivieren. Wenn die Kamera nicht gefunden wird, DJI Mimo trennen und die Suche wiederholen.")
                setupInstruction(2, "DJI-Kamera auswählen",
                                 "Die gewünschte Kamera aus der Geräteliste antippen.")
                HStack(spacing: 10) {
                    if remote.scanning || remote.connectedName != nil { ProgressView() }
                    Text(remote.status).font(.subheadline)
                }.foregroundStyle(.secondary)
                if let name = remote.connectedName {
                    Text(name).font(.headline)
                    if let code = remote.pairingCode {
                        Text(code).font(.system(.largeTitle, design: .monospaced).bold())
                        Text("Kopplungscode auf der Kamera vergleichen und dort bestätigen.")
                            .font(.subheadline)
                    } else {
                        Text("Warte auf Kamerafreigabe …").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Button("Kopplung abbrechen") {
                        remote.disconnect(reason: "Kopplung abgebrochen")
                    }.buttonStyle(RideGlassButtonStyle())
                } else {
                    ForEach(remote.devices.sorted(by: { $0.rssi > $1.rssi })) { device in
                        Button {
                            ownsBluetoothAttempt = true
                            remote.connect(device.id)
                        } label: {
                            HStack {
                                Image(systemName: "video")
                                Text(device.name).font(.headline)
                                Spacer()
                                Text("Verbinden").font(.subheadline)
                            }.frame(maxWidth: .infinity, minHeight: 42)
                        }.buttonStyle(RideGlassButtonStyle())
                    }
                    if !remote.scanning {
                        Button {
                            startBluetooth()
                        } label: {
                            Label("Bluetooth erneut suchen", systemImage: "magnifyingglass")
                                .frame(maxWidth: .infinity, minHeight: 36)
                        }.buttonStyle(RideGlassButtonStyle())
                    }
                }
                setupInstruction(3, "Kopplung bestätigen",
                                 "Die Verbindung gilt erst nach Bestätigung durch die Kamera als erfolgreich.")
                Button("iPhone-App-Einstellungen öffnen", action: openAppSettings)
                    .font(.subheadline)
            }
        }
    }

    private func setupInstruction(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(String(number)).font(.caption.bold()).foregroundStyle(.orange)
                .frame(width: 25, height: 25)
                .overlay(Circle().stroke(.orange.opacity(0.6)))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func successHeader(_ title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
            Text(title).font(.title2.bold())
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity).padding(.vertical, 12)
    }

    private func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

private struct CameraRecordingControl: View {
    @ObservedObject var model: CameraLiveModel
    @ObservedObject var ride: RideTracker
    @ObservedObject var remote: OsmoCameraRemote

    private var capabilities: CameraConnectionCapabilities {
        CameraConnectionCapabilities(live: model.isLive, bluetooth: remote.paired)
    }

    private var phoneSelected: Bool {
        capabilities.live && (!capabilities.bluetooth || model.storageTarget == .phone)
    }
    private var cameraSelected: Bool {
        capabilities.bluetooth && (!capabilities.live || model.storageTarget == .camera)
    }

    var body: some View {
        VStack(spacing: 8) {
            if phoneSelected || model.phoneRecording != .idle {
                Button {
                    model.userTogglePhoneRecording(ride)
                } label: {
                    HStack {
                        Image(systemName: model.hasPhoneRecording ? "stop.circle.fill" : "record.circle")
                        Text(model.phoneRecording == .finishing ? "iPhone-Video wird gesichert …" :
                             model.phoneRecording == .armed ? "iPhone-Aufnahme abbrechen" :
                             model.phoneRecording == .writing ? "iPhone-Aufnahme stoppen" : "Auf iPhone aufnehmen")
                    }.frame(maxWidth: .infinity, minHeight: 36)
                }.buttonStyle(RideGlassButtonStyle())
                .foregroundStyle(.red)
                .disabled(model.phoneRecording == .finishing ||
                    (!model.hasPhoneRecording && (!capabilities.live || !ride.active)))
            }
            if cameraSelected || (capabilities.bluetooth && remote.recording == true) {
                Button {
                    model.userToggleCameraRecording()
                } label: {
                    Label(remote.commandInFlight ? "Warte auf Kamera …" :
                            remote.recording == true ? "Kamera-Aufnahme stoppen" : "Auf Kamera aufnehmen",
                          systemImage: remote.recording == true ? "stop.circle.fill" : "record.circle")
                        .frame(maxWidth: .infinity, minHeight: 36)
                }.buttonStyle(RideGlassButtonStyle())
                .foregroundStyle(.red)
                .disabled(!remote.canControlRecording)
            }
        }
    }
}

