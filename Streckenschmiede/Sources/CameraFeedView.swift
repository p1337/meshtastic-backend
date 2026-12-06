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
                    Text(model.streamReceived ? "Kein Livebild" : "Bitte erst Kamera verbinden")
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
        .accessibilityLabel(model.isLive ? "Kamera Livebild" : "Bitte erst Kamera verbinden")
        .accessibilityHint("Antippen für großes Bild und Kameraeinstellungen")
    }
}

struct CameraFeedView: View {
    @ObservedObject var model: CameraLiveModel
    @ObservedObject var ride: RideTracker
    @Environment(\.dismiss) private var dismiss
    @State private var fullscreen = false
    @State private var choosingFolder = false
    @State private var folderError: String?
    @State private var didRequestDiscovery = false
    @AppStorage("cameraRecommendedBitrateMbps") private var recommendedBitrate = 3

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    preview
                    recordingPanel
                    wifiPanel
                    OsmoCameraControlPanel(remote: model.remote)
                    Text("Das GPS-Cockpit und die Sensordaten laufen unabhängig vom Kamerastream weiter. Rückblick nur als Ergänzung: Bei fehlendem oder verzögertem Bild immer direkt nach hinten schauen.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(14)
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
        .onAppear {
            model.refreshAddresses()
            if !didRequestDiscovery {
                didRequestDiscovery = true
                if !model.remote.paired && model.remote.connectedName == nil && model.remote.devices.isEmpty {
                    model.remote.scan()
                }
            }
        }
        .fullScreenCover(isPresented: $fullscreen) {
            CameraLargePreview(model: model, ride: ride, remote: model.remote)
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            do { try model.setFolder(result.get()); folderError = nil }
            catch { folderError = "Ordner kann nicht verwendet werden: " + error.localizedDescription }
        }
    }

    private var preview: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(.black)
                if model.isLive {
                    CameraStreamPreview(model: model, mirrored: model.mirrorPreview)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "video.slash").font(.system(size: 36))
                            .foregroundStyle(.orange)
                        Text("Bitte erst Kamera verbinden").font(.headline)
                        Text(model.streamStatus).font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }.padding()
                }
            }
            .aspectRatio(16/9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(alignment: .topLeading) {
                if model.isLive {
                    HStack(spacing: 4) {
                        Circle().fill(.green).frame(width: 7, height: 7)
                        Text("LIVE" + (model.resolution.map { " · " + $0 } ?? ""))
                            .font(.caption2.bold())
                    }.padding(7).background(.black.opacity(0.7), in: Capsule()).padding(8)
                }
            }
            .onTapGesture { fullscreen = true }
            HStack {
                Button {
                    fullscreen = true
                } label: {
                    Label("Vollbild", systemImage: "arrow.up.left.and.arrow.down.right")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(RideGlassButtonStyle())
                Button {
                    model.mirrorPreview.toggle()
                } label: {
                    Label(model.mirrorPreview ? "Gespiegelt" : "Spiegeln", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                        .frame(maxWidth: .infinity)
                }.buttonStyle(RideGlassButtonStyle())
                .tint(model.mirrorPreview ? .green : .orange)
            }.font(.subheadline)
            Toggle("Rückfahrkamera spiegeln", isOn: $model.mirrorPreview)
                .font(.subheadline)
        }
    }

    private var recordingPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Aufnahme", systemImage: "record.circle")
                .font(.headline)
            Picker("Aufnahmeziel", selection: $model.storageTarget) {
                ForEach(CameraLiveModel.StorageTarget.allCases) { target in
                    Text(target.title).tag(target)
                }
            }.pickerStyle(.segmented)
            CameraRecordingControl(model: model, ride: ride, remote: model.remote)
            if model.storageTarget == .phone || model.hasPhoneRecording {
                LabeledContent("Videoformat", value: "MP4 · H.264 · bis 1080p")
                LabeledContent("Freier iPhone-Speicher", value: String(format: "%.1f GB", model.availableGB))
                    .font(.caption)
                Button {
                    choosingFolder = true
                } label: {
                    Label(model.folderName.map { "Ordner: " + $0 } ?? "Zusätzlichen Dateien-Ordner wählen",
                          systemImage: "folder")
                }
                if model.folderName != nil {
                    Button("Nur in BikeXercise speichern") { model.clearFolder() }
                        .font(.caption)
                }
                Text("Die lokale Datei bleibt für die Fahrthistorie erhalten. Ein ausgewählter Dateien- oder iCloud-Ordner erhält nach Aufnahmeende eine Kopie. Die erste Version speichert das Kamerabild ohne Ton.")
                    .font(.caption).foregroundStyle(.secondary)
                if let folderError {
                    Text(folderError).font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text("Die DJI speichert gemäß ihrer eigenen Einstellung auf microSD oder im internen Kameraspeicher. Aufnahmeformat und Auflösung werden zunächst an der Kamera eingestellt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(model.recordingStatus).font(.caption).foregroundStyle(.secondary)
            if let url = model.lastSavedURL {
                ShareLink(item: url) {
                    Label("Letztes MP4 teilen / in Dateien sichern", systemImage: "square.and.arrow.up")
                }
            }
            Text("Lokale Aufnahme nur bei aktiver Fahrt und sichtbarer App. Bei Verbindungsverlust oder Sperrbildschirm wird die MP4-Datei abgeschlossen; die GPS-Aufzeichnung bleibt unabhängig.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(12)
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 16)))
    }

    private var wifiPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("WLAN · Livebild", systemImage: "wifi")
                .font(.headline)
            Text(model.streamStatus).font(.subheadline)
                .foregroundStyle(model.isLive ? Color.green : Color.secondary)
            if model.listening || model.starting {
                Button {
                    model.stopReceiver()
                } label: {
                    Label("WLAN-Empfänger beenden", systemImage: "stop.circle")
                }.buttonStyle(RideGlassButtonStyle())
                Button {
                    model.refreshAddresses()
                } label: {
                    Label("Lokale WLAN-Adressen aktualisieren", systemImage: "arrow.clockwise")
                }
                if model.streamURLs.isEmpty {
                    Text("Kein erreichbarer WLAN-/Hotspot-IPv4-Anschluss erkannt. Mit einem gemeinsamen WLAN verbinden und aktualisieren.")
                        .font(.caption).foregroundStyle(.orange)
                }
                ForEach(model.streamURLs, id: \.self) { url in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(url).font(.caption.monospaced()).textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = url
                        } label: {
                            Label("RTMP-Adresse kopieren", systemImage: "doc.on.doc")
                        }.font(.subheadline)
                    }.padding(8).background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                }
            } else {
                Button {
                    model.startReceiver()
                } label: {
                    Label("WLAN-Empfänger starten", systemImage: "wifi.circle")
                        .frame(maxWidth: .infinity, minHeight: 34)
                }.buttonStyle(RideGlassButtonStyle())
            }
            Picker("Empfohlene Bitrate", selection: $recommendedBitrate) {
                Text("3 Mbit/s").tag(3)
                Text("6 Mbit/s").tag(6)
            }.pickerStyle(.segmented)
            Text(String(format: "1080p · %.2f GB pro Stunde (ohne Ton)", Double(recommendedBitrate) * 0.45))
                .font(.caption.monospacedDigit())
            Text("DJI-Mimo-Einrichtung: Beide Geräte in dasselbe WLAN oder einen erreichbaren Hotspot bringen. In Mimo RTMP wählen, die obige Adresse vollständig einsetzen, 1080p / \(recommendedBitrate) Mbit/s wählen und den Stream starten. BikeXercise im Vordergrund lassen; für die Ersteinrichtung ist ein zweites Gerät am zuverlässigsten. Die Kamera kann je nach Modus eine eigene Aufnahme speichern.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Die Bitratenwahl hier ist eine Einstellhilfe, kein fernübertragener Kamerabefehl. Die direkte DJI-WLAN-Kopplung ist noch nicht verfügbar.")
                .font(.caption).foregroundStyle(.secondary)
            if let url = URL(string: "https://support.dji.com/help/content?customId=01700006728&lang=de&paperDocType=ARTICLE&re=DE&spaceId=17") {
                Link("DJI-Anleitung zum Livestreaming", destination: url).font(.caption)
            }
            Text("Nur lokal im eigenen Netz verwenden, keinen Router-Port ins Internet freigeben. Der Empfänger verwendet einen zufälligen Stream-Schlüssel und nimmt genau einen Sender an.")
                .font(.caption2).foregroundStyle(.secondary)
        }.padding(12)
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 16)))
    }
}

private struct CameraRecordingControl: View {
    @ObservedObject var model: CameraLiveModel
    @ObservedObject var ride: RideTracker
    @ObservedObject var remote: OsmoCameraRemote

    var body: some View {
        VStack(spacing: 8) {
            if model.storageTarget == .phone || model.phoneRecording != .idle {
                Button {
                    if model.hasPhoneRecording { model.stopPhoneRecording() }
                    else { model.startPhoneRecording(ride) }
                } label: {
                    HStack {
                        Image(systemName: model.hasPhoneRecording ? "stop.circle.fill" : "record.circle")
                        Text(model.phoneRecording == .finishing ? "iPhone-Video wird gesichert …" :
                             model.phoneRecording == .armed ? "iPhone-Aufnahme abbrechen" :
                             model.phoneRecording == .writing ? "iPhone-Aufnahme stoppen" : "Auf iPhone aufnehmen")
                    }.frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(RideGlassButtonStyle())
                .foregroundStyle(.red)
                .disabled(model.phoneRecording == .finishing ||
                    (!model.hasPhoneRecording && (!model.isLive || !ride.active)))
            }
            if model.storageTarget == .camera || remote.recording == true {
                Button {
                    if let recording = remote.recording { remote.setRecording(!recording) }
                } label: {
                    Label(remote.commandInFlight ? "Warte auf Kamera …" :
                            remote.recording == true ? "Kamera-Aufnahme stoppen" : "Auf Kamera aufnehmen",
                          systemImage: remote.recording == true ? "stop.circle.fill" : "record.circle")
                        .frame(maxWidth: .infinity, minHeight: 32)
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

private struct OsmoCameraControlPanel: View {
    @ObservedObject var remote: OsmoCameraRemote

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Bluetooth · DJI-Steuerung", systemImage: "dot.radiowaves.left.and.right")
                .font(.headline)
            Text(remote.status)
                .font(.subheadline)
                .foregroundStyle(remote.paired ? Color.green : Color.secondary)
            if let code = remote.pairingCode {
                Text("Kopplungscode \(code)").font(.title2.monospacedDigit().bold())
                Text("Vergleiche den Code auf der Kamera und bestätige dort die Verbindung.")
                    .font(.caption)
            }
            if let name = remote.connectedName {
                LabeledContent("Kamera", value: name)
                LabeledContent("Modus", value: remote.modeDescription)
                if let value = remote.cameraResolution { LabeledContent("Kameraauflösung", value: value) }
                if let battery = remote.battery { LabeledContent("Akku", value: "\(battery) %") }
                if let storage = remote.storageMB { LabeledContent("Kameraspeicher frei", value: String(format: "%.1f GB", Double(storage)/1000)) }
                if remote.recording == true {
                    Label("Kamera nimmt auf · \(remote.recordSeconds ?? 0) s", systemImage: "record.circle.fill")
                        .foregroundStyle(.red).font(.subheadline.bold())
                }
                if !remote.canControlRecording && remote.paired {
                    Text("Start/Stopp ist nur bei bestätigtem Status in einem Aufnahmemodus verfügbar. Ein laufender WLAN-Livestream wird nicht ungewollt beendet.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Bluetooth trennen") { remote.disconnect() }
                    .buttonStyle(RideGlassButtonStyle())
            } else {
                Button {
                    if remote.scanning { remote.stopScan() }
                    else { remote.scan() }
                } label: {
                    HStack {
                        if remote.scanning { ProgressView() }
                        Label(remote.scanning ? "Suche beenden" : "DJI-Kameras suchen", systemImage: "magnifyingglass")
                    }.frame(maxWidth: .infinity, minHeight: 32)
                }.buttonStyle(RideGlassButtonStyle())
                ForEach(remote.devices.sorted(by: { $0.rssi > $1.rssi })) { device in
                    Button {
                        remote.connect(device.id)
                    } label: {
                        HStack {
                            Image(systemName: "video")
                            VStack(alignment: .leading) {
                                Text(device.name).font(.headline)
                                Text("\(device.rssi) dBm").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("Verbinden").font(.subheadline)
                        }
                    }.buttonStyle(RideGlassButtonStyle())
                }
            }
            Text("DJI Action 4/5 Pro/6 und Osmo 360 über DJIs öffentliches R SDK. Bluetooth allein überträgt kein Livebild. Mimo und die Fernsteuerung können je nach Kameramodus um die Bluetooth-Verbindung konkurrieren.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(12)
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 16)))
    }
}
