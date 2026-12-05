import SwiftUI
import MapKit
import CoreLocation
import UniformTypeIdentifiers
import AVKit

struct IndoorWorldView: View {
    enum Mode: String { case route = "GPX-Streckenfahrt", free = "Freie Welt", video = "Real Video" }
    let mode: Mode
    @ObservedObject var sensors: SensorHub
    @State private var points: [CLLocationCoordinate2D] = []
    @State private var camera: MapCameraPosition = .automatic
    @State private var scene: MKLookAroundScene?
    @State private var index = 0
    @State private var message = ""
    @State private var importer = false
    @State private var videoImporter = false
    @State private var player: AVPlayer?
    @State private var videoURL: URL?
    @State private var query = ""
    @State private var running = false
    @State private var accumulated = 0.0
    @State private var lastPanoramaIndex = -100
    @State private var heading = 0.0
    @State private var freeCoordinate: CLLocationCoordinate2D?
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private var speed: Double {
        guard let id = sensors.trainerDeviceID,
              let device = sensors.devices.first(where: { $0.id == id }) else { return 0 }
        return max(0, min(80, device.speedKmh ?? 0))
    }
    var body: some View {
        VStack(spacing: 12) {
            if mode == .video, let player {
                VideoPlayer(player: player).frame(height: 250)
            } else if let scene {
                LookAroundPreview(initialScene: scene).frame(height: 280)
            } else {
                Map(position: $camera) {
                    if points.count > 1 { MapPolyline(coordinates: points).stroke(.orange, lineWidth: 4) }
                    if let p = current { Marker("Position", coordinate: p) }
                }.mapStyle(.imagery).frame(height: 280)
            }
            HStack {
                Text(String(format: "%.1f km/h", speed)).font(.title2.monospacedDigit())
                Spacer()
                Text(String(format: "%.2f km", accumulated / 1000)).monospacedDigit()
            }
            if mode == .free {
                TextField("Ort oder Adresse", text: $query).textFieldStyle(.roundedBorder)
                Button("Startpunkt suchen") { Task { await findStart() } }
                HStack {
                    Button("Links") { heading -= 45 }
                    Spacer()
                    Button("Rechts") { heading += 45 }
                }
            } else {
                Button("GPX auswählen") { importer = true }
                if mode == .video { Button("Video auswählen") { videoImporter = true } }
            }
            Button(running ? "Pause" : "Fahrt starten") {
                running.toggle()
                if !running { player?.pause() }
            }.buttonStyle(.borderedProminent).disabled(current == nil || (mode == .video && player == nil))
            Text(message).font(.caption).foregroundStyle(.secondary)
            Text("Experimentell: Trainer-Geschwindigkeit erforderlich. Keine automatische Widerstandssteuerung. Freie Welt folgt einer Richtung, noch ohne Straßennetz-Navigation.").font(.caption2).foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
        .navigationTitle(mode.rawValue)
        .fileImporter(isPresented: $importer, allowedContentTypes: [.xml, .data]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let doc = try RideRouteFileLoader.loadDocument(url)
                points = doc.primaryRoutePoints.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                index = 0; accumulated = 0; running = false
                if let p = current { updateCamera(p); Task { await panorama(p) } }
            } catch { message = error.localizedDescription }
        }
        .fileImporter(isPresented: $videoImporter, allowedContentTypes: [.movie]) { result in
            do {
                let url = try result.get()
                videoURL?.stopAccessingSecurityScopedResource()
                _ = url.startAccessingSecurityScopedResource()
                videoURL = url
                player = AVPlayer(url: url)
                message = "Video geladen. Vorläufige Wiedergabe mit Referenztempo 20 km/h."
            } catch { message = error.localizedDescription }
        }
        .onReceive(tick) { _ in advance() }
        .onDisappear { running = false; player?.pause(); videoURL?.stopAccessingSecurityScopedResource() }
    }
    private var current: CLLocationCoordinate2D? {
        mode == .free ? freeCoordinate : (points.indices.contains(index) ? points[index] : nil)
    }
    private func updateCamera(_ p: CLLocationCoordinate2D) {
        camera = .region(MKCoordinateRegion(center: p, latitudinalMeters: 350, longitudinalMeters: 350))
    }
    private func panorama(_ p: CLLocationCoordinate2D) async {
        guard mode != .video else { return }
        let request = MKLookAroundSceneRequest(coordinate: p)
        scene = try? await request.scene
    }
    private func findStart() async {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        do {
            let response = try await MKLocalSearch(request: request).start()
            guard let p = response.mapItems.first?.placemark.coordinate else { return }
            freeCoordinate = p; accumulated = 0; updateCamera(p); await panorama(p)
        } catch { message = error.localizedDescription }
    }
    @State private var carry = 0.0
    private func advance() {
        guard running, speed > 0 else { player?.pause(); return }
        let step = speed / 3.6
        accumulated += step
        if mode == .video { player?.rate = Float(min(2, max(0.25, speed / 20))) }
        if mode == .free, let p = freeCoordinate {
            let angle = heading * .pi / 180
            let lat = p.latitude + step * cos(angle) / 111320
            let lon = p.longitude + step * sin(angle) / (111320 * max(0.01, cos(p.latitude * .pi / 180)))
            let next = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            freeCoordinate = next; updateCamera(next)
            if Int(accumulated / 30) > lastPanoramaIndex { lastPanoramaIndex = Int(accumulated / 30); Task { await panorama(next) } }
        } else {
            carry += step
            while index + 1 < points.count {
                let a = points[index], b = points[index + 1]
                let d = CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
                if carry < d { break }
                carry -= d; index += 1
            }
            if let p = current { updateCamera(p); if index - lastPanoramaIndex >= 3 { lastPanoramaIndex = index; Task { await panorama(p) } } }
            if index + 1 >= points.count { running = false; player?.pause(); message = "Streckenende" }
        }
    }
}
