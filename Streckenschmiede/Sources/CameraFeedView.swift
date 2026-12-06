import SwiftUI
import Combine
import UIKit
import UniformTypeIdentifiers

struct CameraStreamPreview: UIViewRepresentable {
    let model: CameraLiveModel
    let mirrored: Bool

    final class Coordinator {
        var video: AnyCancellable?
        var reset: AnyCancellable?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> CameraSampleSurface {
        let surface = CameraSampleSurface(frame: .zero)
        surface.isUserInteractionEnabled = false
        context.coordinator.video = model.frames.sink { [weak surface] frame in
            surface?.show(frame)
        }
        context.coordinator.reset = model.resetPreview.sink { [weak surface] _ in
            surface?.reset()
        }
        return surface
    }
    func updateUIView(_ uiView: CameraSampleSurface, context: Context) {
        uiView.transform = mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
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

    private var height: CGFloat {
        switch textSize {
        case .compact: return 46
        case .medium: return 62
        case .large: return 112
        }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if model.isLive {
                CameraStreamPreview(model: model, mirrored: model.mirrorPreview)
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
                    Text(remote.paired ? "WLAN-Livebild verbinden" : model.streamReceived ? "Kein Livebild" : "Kamera verbinden")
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
        .accessibilityHint("Antippen für großes Bild und Kameraeinstellungen")
    }
}

private enum CameraConnectionStep: String, Identifiable {
    case choose, wifi, bluetooth
    var id: String { rawValue }
}

struct CameraFeedView: View {
    @ObservedObject var model: CameraLiveModel
    @ObservedObject var ride: RideTracker
    @ObservedObject private var remote: OsmoCameraRemote
    @ObservedObject private var directWiFi: OsmoDirectWiFi
    @Environment(\.dismiss) private var dismiss
    @State private var fullscreen = false
    @State private var choosingFolder = false
    @State private var folderError: String?
    @State private var connectionRequest: CameraConnectionStep?
    @State private var settingsExpanded = false

    init(model: CameraLiveModel, ride: RideTracker) {
        self.model = model
        self.ride = ride
        self.remote = model.remote
        self.directWiFi = model.remote.directWiFi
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
                fullscreen = false
            }
        }
        .sheet(item: $connectionRequest) { step in
            CameraConnectionAssistant(model: model, remote: remote, initialStep: step)
        }
        .fullScreenCover(isPresented: $fullscreen) {
            CameraLargePreview(model: model, ride: ride, remote: remote)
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
            Text("Keine Kamera verbunden")
                .font(.title2.bold())
            Button {
                connectionRequest = .choose
            } label: {
                Label("Kamera verbinden", systemImage: "plus.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(RideGlassButtonStyle())
            .foregroundStyle(.orange)
            Text("Kamera einschalten. Bluetooth und WLAN werden automatisch eingerichtet, soweit die Kamera es unterstützt.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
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
            Text(directWiFi.phase == .connected ? model.streamStatus : directWiFi.status)
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                connectionRequest = .choose
            } label: {
                Label("Kamera-WLAN einrichten", systemImage: "wifi")
                    .frame(maxWidth: .infinity, minHeight: 42)
            }.buttonStyle(RideGlassButtonStyle())
        }.frame(maxWidth: .infinity).padding(.vertical, 12)
    }

    private var preview: some View {
        VStack(spacing: 10) {
            CameraStreamPreview(model: model, mirrored: model.mirrorPreview)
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
                .onTapGesture { fullscreen = true }
            Button {
                fullscreen = true
            } label: {
                Label("Vollbild", systemImage: "arrow.up.left.and.arrow.down.right")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }.buttonStyle(RideGlassButtonStyle())
        }
    }

    private var connectionSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Bluetooth", systemImage: "dot.radiowaves.left.and.right")
                Spacer()
                if capabilities.bluetooth {
                    Label("Verbunden", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Verbinden") { connectionRequest = .choose }
                        .foregroundStyle(.orange)
                }
            }
            HStack {
                Label("WLAN", systemImage: "wifi")
                Spacer()
                if capabilities.live {
                    Label("Livebild", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else if directWiFi.phase == .connected {
                    Text("Erreicht · kein Livebild").foregroundStyle(.secondary)
                } else if directWiFi.phase.busy {
                    ProgressView()
                } else {
                    Text("Nicht verbunden").foregroundStyle(.secondary)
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
                    Toggle("Rückfahrkamera spiegeln", isOn: $model.mirrorPreview)
                    LabeledContent("Videoformat", value: "MP4 · H.264 · bis 1080p")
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
                if !capabilities.live {
                    Button("Erweiterte WLAN-Einrichtung (RTMP)") { connectionRequest = .wifi }
                        .foregroundStyle(.orange)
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
    @ObservedObject var directWiFi: OsmoDirectWiFi
    @Environment(\.dismiss) private var dismiss
    @State private var step: CameraConnectionStep
    @State private var ownsReceiver = false
    @State private var ownsBluetoothAttempt = false
    @State private var didStart = false
    @State private var copiedAddress: String?
    private let refresh = Timer.publish(every: 3, on: .main, in: .common).autoconnect()

    init(model: CameraLiveModel, remote: OsmoCameraRemote, initialStep: CameraConnectionStep) {
        self.model = model
        self.remote = remote
        self.directWiFi = remote.directWiFi
        _step = State(initialValue: initialStep)
    }

    private var completed: Bool {
        switch step {
        case .wifi: return model.isLive
        case .bluetooth: return remote.paired
        case .choose: return model.isLive || (remote.paired && !directWiFi.phase.busy && directWiFi.phase != .connected)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch step {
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
                        Button("Automatisch") { changeStep(.choose) }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if !didStart { didStart = true; beginStep() }
        }
        .onDisappear { abandonIncompleteAttempts() }
        .onChange(of: model.isLive) { _, live in
            if live && step == .choose { dismiss() }
        }
        .onChange(of: remote.paired) { _, paired in
            if paired && step == .choose { attemptDirectWiFi() }
        }
        .onChange(of: remote.recording) { _, _ in
            if step == .choose { attemptDirectWiFi() }
        }
        .onReceive(refresh) { _ in
            if step == .wifi && (model.listening || model.starting) && !model.isLive {
                model.refreshAddresses()
            }
        }
    }

    private var chooseConnection: some View {
        VStack(alignment: .leading, spacing: 18) {
            Image(systemName: model.isLive ? "checkmark.circle.fill" : "video.fill")
                .font(.system(size: 44)).foregroundStyle(model.isLive ? .green : .orange)
                .frame(maxWidth: .infinity)
            Text(model.isLive ? "Kamera einsatzbereit" : directWiFi.phase == .failed ? "Bluetooth bereit · WLAN prüfen" : "Kamera wird verbunden")
                .font(.title2.bold()).frame(maxWidth: .infinity)
            if let name = remote.connectedName {
                Text(name).font(.headline).frame(maxWidth: .infinity)
            }
            HStack(spacing: 12) {
                Image(systemName: remote.paired ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right")
                    .foregroundStyle(remote.paired ? .green : .orange).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Bluetooth").font(.headline)
                    Text(remote.paired ? "Verbunden" : remote.status)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if !remote.paired && (remote.scanning || remote.connectedName != nil) { ProgressView() }
            }
            if let code = remote.pairingCode, !remote.paired {
                VStack(spacing: 6) {
                    Text(code).font(.system(.largeTitle, design: .monospaced).bold())
                    Text("Bitte den Kopplungscode auf der Kamera bestätigen.")
                        .font(.subheadline).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity)
            }
            if !remote.paired && remote.connectedName == nil {
                if remote.devices.count > 1 {
                    Text("Mehrere Kameras gefunden – bitte deine auswählen.").font(.subheadline)
                    ForEach(remote.devices.sorted(by: { $0.rssi > $1.rssi })) { device in
                        Button {
                            ownsBluetoothAttempt = true
                            remote.connect(device.id)
                        } label: {
                            Label(device.name, systemImage: "video")
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }.buttonStyle(RideGlassButtonStyle())
                    }
                }
                if !remote.scanning {
                    Button("Erneut suchen", action: startBluetooth)
                        .buttonStyle(RideGlassButtonStyle())
                }
            }
            Divider()
            HStack(spacing: 12) {
                Image(systemName: directWiFi.phase == .connected || model.isLive ? "checkmark.circle.fill" : "wifi")
                    .foregroundStyle(directWiFi.phase == .connected || model.isLive ? .green : .orange)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text("WLAN").font(.headline)
                    Text(model.isLive ? "Verbunden" : !remote.paired && directWiFi.phase == .idle ?
                         "Wird nach Bluetooth automatisch eingerichtet" : remote.recording == true && directWiFi.phase == .idle ?
                         "Aktive Aufnahme wird nicht unterbrochen" : directWiFi.status)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if directWiFi.phase.busy { ProgressView() }
            }
            Divider()
            HStack(spacing: 12) {
                Image(systemName: model.isLive ? "checkmark.circle.fill" : "video")
                    .foregroundStyle(model.isLive ? .green : .secondary).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Livebild").font(.headline)
                    Text(model.isLive ? "Videobild empfangen" :
                         directWiFi.phase == .connected ? model.streamStatus :
                         "Noch kein Videosignal")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if directWiFi.phase == .connected && !model.isLive { ProgressView() }
            }
            if model.isLive || (remote.paired && !directWiFi.phase.busy && directWiFi.phase != .connected) {
                Button(model.isLive ? "Fertig" : "Mit Bluetooth weiter") { dismiss() }
                    .buttonStyle(RideGlassButtonStyle())
                    .frame(maxWidth: .infinity)
            }
            if directWiFi.phase == .failed {
                Button("WLAN erneut versuchen") {
                    remote.requestDirectWiFi()
                }.buttonStyle(RideGlassButtonStyle())
            }
            if directWiFi.phase == .failed {
                Button("Erweiterte Verbindung (RTMP)") { changeStep(.wifi) }
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !remote.paired && !remote.scanning && remote.connectedName == nil {
                Button("iPhone-App-Einstellungen öffnen", action: openAppSettings)
                    .font(.caption)
            }
        }
    }

    private func attemptDirectWiFi() {
        guard remote.paired, remote.recording == false, !model.isLive,
              directWiFi.phase == .idle else { return }
        remote.requestDirectWiFi()
    }

    private func changeStep(_ next: CameraConnectionStep) {
        abandonIncompleteAttempts()
        copiedAddress = nil
        step = next
        beginStep()
    }

    private func beginStep() {
        switch step {
        case .choose:
            if remote.paired {
                if directWiFi.phase == .failed && remote.recording == false { remote.requestDirectWiFi() }
                else { attemptDirectWiFi() }
            } else { startBluetooth() }
        case .wifi: startWiFi()
        case .bluetooth: startBluetooth()
        }
    }

    private func startWiFi() {
        if directWiFi.phase.busy || directWiFi.phase == .connected { directWiFi.cancel() }
        if !model.isLive && !model.listening && !model.starting {
            ownsReceiver = true
            model.startReceiver()
        }
        model.refreshAddresses()
    }

    private func startBluetooth() {
        guard !remote.paired, remote.connectedName == nil, !remote.scanning else { return }
        ownsBluetoothAttempt = true
        remote.scan(automaticallyConnect: step == .choose)
    }

    private func abandonIncompleteAttempts() {
        if ownsBluetoothAttempt && !remote.paired {
            if remote.connectedName != nil { remote.disconnect(reason: "Kopplung abgebrochen") }
            else { remote.stopScan() }
        }
        if step == .choose && directWiFi.phase.busy { directWiFi.cancel() }
        if ownsReceiver && !model.isLive { model.stopReceiver() }
        ownsReceiver = false
        ownsBluetoothAttempt = false
    }

    private var wifiSetup: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.isLive {
                successHeader("Livebild verbunden", detail: model.resolution ?? "Videobild empfangen")
                CameraStreamPreview(model: model, mirrored: model.mirrorPreview)
                    .aspectRatio(16/9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                Button("Fertig") { dismiss() }
                    .buttonStyle(RideGlassButtonStyle()).frame(maxWidth: .infinity)
                if !remote.paired {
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
                                 "iPhone und Kamera mit demselben WLAN oder erreichbaren Hotspot verbinden. WLAN in den iPhone-Einstellungen prüfen.")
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
                Text("Diese manuelle Verbindung ist nur für erweiterte Nutzung vorgesehen. Nur im eigenen lokalen Netz verwenden, keinen Port ins Internet freigeben.")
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
                        changeStep(.choose)
                    } label: {
                        Label("Kamera-WLAN einrichten", systemImage: "wifi")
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
                    if model.hasPhoneRecording { model.stopPhoneRecording() }
                    else { model.startPhoneRecording(ride) }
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
                    if let recording = remote.recording { remote.setRecording(!recording) }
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

private struct CameraLargePreview: View {
    @ObservedObject var model: CameraLiveModel
    @ObservedObject var ride: RideTracker
    @ObservedObject var remote: OsmoCameraRemote
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.isLive {
                CameraStreamPreview(model: model, mirrored: model.mirrorPreview)
                    .ignoresSafeArea()
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "video.slash").font(.largeTitle).foregroundStyle(.orange)
                    Text("Kein aktuelles Kamerabild").font(.headline)
                    Text(model.streamStatus).font(.caption).foregroundStyle(.secondary)
                }.padding()
            }
            VStack {
                HStack {
                    if model.isLive {
                        Label("LIVE", systemImage: "circle.fill")
                            .foregroundStyle(.green).font(.caption.bold())
                            .padding(10).background(.black.opacity(0.65), in: Capsule())
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 20, weight: .bold))
                            .frame(width: 50, height: 50)
                            .background(.black.opacity(0.65), in: Circle())
                    }.buttonStyle(RideHapticPlainButtonStyle())
                    .accessibilityLabel("Kamera-Vollbild schließen")
                }
                Spacer()
                CameraRecordingControl(model: model, ride: ride, remote: remote)
                    .frame(maxWidth: 380)
                    .padding(10)
                    .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 16))
            }.padding(14)
        }.preferredColorScheme(.dark)
    }
}
