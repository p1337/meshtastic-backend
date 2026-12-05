import SwiftUI
import MapKit
import CoreLocation
import UniformTypeIdentifiers
import AVKit
import UIKit

struct IndoorWorldView: View {
    enum Mode: String { case route = "GPX-Streckenfahrt", free = "Freie Welt", video = "Real Video" }
    let mode: Mode
    @ObservedObject var sensors: SensorHub
    enum VisualMode: String, CaseIterable { case automatic = "Automatisch", aerial3D = "3D-Luftbild", overhead = "Satellit", panorama = "Look Around" }
    @State private var visualMode: VisualMode = .aerial3D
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
    @State private var demo = false
    @State private var demoSpeed = 20.0
    @State private var fullscreen = false
    @State private var pendingTurn: Double?
    @State private var panoramaTask: Task<Void, Never>?
    @State private var miniCamera: MapCameraPosition = .automatic
    @State private var panoramaImage: UIImage?
    @State private var riderPosition: CLLocationCoordinate2D?
    @State private var blinkUntil = Date.distantPast
    @State private var blinkDirection = 0.0
    @State private var accumulated = 0.0
    @State private var lastPanoramaIndex = -100
    @State private var heading = 0.0
    @State private var freeCoordinate: CLLocationCoordinate2D?
    private let tick = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()
    private var speed: Double {
        if demo { return demoSpeed }
        guard let id = sensors.trainerDeviceID,
              let device = sensors.devices.first(where: { $0.id == id }) else { return 0 }
        return max(0, min(80, device.speedKmh ?? 0))
    }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(String(format: "%.1f km/h", speed)).font(.title2.monospacedDigit())
                Spacer()
                Text(String(format: "%.2f km", accumulated / 1000)).monospacedDigit()
            }
            if mode != .video {
                Picker("Darstellung", selection: $visualMode) {
                    ForEach(VisualMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.menu)
            }
            Toggle("Demomodus (ohne Trainer)", isOn: $demo)
            if demo { demoControls }
            if mode == .free {
                TextField("Ort oder Adresse", text: $query).textFieldStyle(.roundedBorder)
                Button("Startpunkt suchen") { Task { await findStart() } }
                HStack {
                    Button("Links") { signalTurn(-90) }
                    Spacer()
                    Button("Rechts") { signalTurn(90) }
                }
            } else {
                Button("GPX auswählen") { importer = true }
                if mode == .video { Button("Video auswählen") { videoImporter = true } }
            }
            Button(running ? "Pause" : "Fahrt starten") {
                running.toggle()
                if running { fullscreen = true }
                else { player?.pause() }
            }.buttonStyle(.borderedProminent).disabled(current == nil || (mode == .video && player == nil))
            Text(message).font(.caption).foregroundStyle(.secondary)
            Text("Experimentell: Trainer-Geschwindigkeit erforderlich. Keine automatische Widerstandssteuerung. Freie Welt folgt einer Richtung, noch ohne Straßennetz-Navigation.").font(.caption2).foregroundStyle(.secondary)
            Spacer()
        }
        .padding()
        .navigationTitle(mode.rawValue)
        .fullScreenCover(isPresented: $fullscreen) {
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    GeometryReader { surface in
                        rideSurface
                            .frame(width: surface.size.width, height: surface.size.height)
                            .clipped()
                    }.ignoresSafeArea()
                    if mode != .video && visualMode != .overhead {
                        VStack { Spacer(); handlebar.frame(height: 90) }.allowsHitTesting(false)
                    }
                    if pendingTurn != nil || Date() < blinkUntil {
                        HStack {
                            if blinkDirection < 0 { Image(systemName: "arrow.left.circle.fill").foregroundStyle(.green).font(.system(size: 48)) }
                            Spacer()
                            if blinkDirection > 0 { Image(systemName: "arrow.right.circle.fill").foregroundStyle(.green).font(.system(size: 48)) }
                        }.padding(12).frame(maxHeight: .infinity).allowsHitTesting(false)
                    }
                    VStack {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading) {
                                Text(String(format: "%.1f km/h", speed)).font(.title.bold().monospacedDigit())
                                Text(String(format: "%.2f km", accumulated / 1000))
                                if demo { Text("DEMO").font(.caption.bold()).foregroundStyle(.orange) }
                            }.padding(12).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
                            Spacer()
                            if mode != .video {
                                Menu {
                                    ForEach(VisualMode.allCases, id: \.self) { style in
                                        Button(style.rawValue) { visualMode = style }
                                    }
                                } label: {
                                    Image(systemName: "map").padding(16).background(.black.opacity(0.75), in: Circle())
                                }
                            }
                            Button { fullscreen = false; running = false; player?.pause() } label: {
                                Image(systemName: "xmark").padding(16).background(.black.opacity(0.75), in: Circle())
                            }
                        }
                        Spacer()
                        HStack(alignment: .bottom) {
                            if let p = riderPosition ?? current {
                                routeHUD(at: p)
                                    .frame(width: min(geo.size.width * 0.40, 260), height: 150)
                                    .allowsHitTesting(false)
                            }
                            Spacer()
                            VStack {
                                if mode == .free {
                                    HStack {
                                        Button { signalTurn(-90) } label: { Image(systemName: "arrow.turn.up.left") }
                                        Button { signalTurn(90) } label: { Image(systemName: "arrow.turn.up.right") }
                                    }
                                }
                                if demo { demoControls }
                                Button(running ? "Pause" : "Weiter") {
                                    running.toggle()
                                    if !running { player?.pause() }
                                }
                            }.buttonStyle(.borderedProminent).tint(.orange)
                                .padding(10).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
                        }
                    }.padding()
                }
            }.preferredColorScheme(.dark)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
        }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.xml, .data]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let doc = try RideRouteFileLoader.loadDocument(url)
                points = doc.primaryRoutePoints.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                index = 0; carry = 0; accumulated = 0; running = false; lastPanoramaIndex = -100; message = ""; scene = nil; panoramaImage = nil
                if let p = current { updateCamera(p); miniCamera = .rect(MKPolyline(coordinates: points, count: points.count).boundingMapRect); requestPanorama(p) }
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
        .onChange(of: visualMode) { _, _ in
            if let p = current { updateCamera(p); requestPanorama(p) }
        }
        .onDisappear { if !fullscreen { running = false; player?.pause(); panoramaTask?.cancel(); videoURL?.stopAccessingSecurityScopedResource() } }
    }
    @ViewBuilder private var rideSurface: some View {
        if mode == .video, let player {
            IndoorFullBleedVideo(player: player)
        } else if (visualMode == .automatic || visualMode == .panorama), let panoramaImage {
            GeometryReader { geo in Image(uiImage: panoramaImage).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped() }
        } else {
            Map(position: $camera) {
                if visualMode == .overhead, points.count > 1 { MapPolyline(coordinates: points).stroke(.orange, lineWidth: 4) }
                if visualMode == .overhead, let p = riderPosition ?? current { Annotation("Fahrrad", coordinate: p) { Image(systemName: "location.north.fill").font(.title).foregroundStyle(.orange).padding(8).background(.black, in: Circle()) } }
            }.mapStyle(.imagery(elevation: .realistic))
        }
    }
    @State private var riddenHUD: [CLLocationCoordinate2D] = []
    private func routeHUD(at position: CLLocationCoordinate2D) -> some View {
        Canvas { context, size in
            let angle = heading * .pi / 180
            let scale = min(size.width, size.height) / 220
            func screen(_ p: CLLocationCoordinate2D) -> CGPoint {
                let east = (p.longitude - position.longitude) * 111320 * cos(position.latitude * .pi / 180)
                let north = (p.latitude - position.latitude) * 111320
                return CGPoint(x: size.width / 2 + (east * cos(angle) - north * sin(angle)) * scale,
                               y: size.height * 0.72 - (east * sin(angle) + north * cos(angle)) * scale)
            }
            func draw(_ coordinates: [CLLocationCoordinate2D], color: Color, width: CGFloat) {
                guard let first = coordinates.first else { return }
                var path = Path()
                path.move(to: screen(first))
                for p in coordinates.dropFirst() { path.addLine(to: screen(p)) }
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            if mode != .free {
                draw(Array(points.dropFirst(max(0, index - 30)).prefix(150)), color: .gray, width: 5)
                draw([position] + Array(points.dropFirst(index + 1).prefix(120)), color: .blue, width: 3)
                draw(Array(points.prefix(index + 1).suffix(120)) + [position], color: .orange, width: 3)
            } else {
                draw(riddenHUD + [position], color: .orange, width: 3)
            }
            let center = screen(position)
            var arrow = Path()
            arrow.move(to: CGPoint(x: center.x, y: center.y - 8))
            arrow.addLine(to: CGPoint(x: center.x - 6, y: center.y + 6))
            arrow.addLine(to: CGPoint(x: center.x, y: center.y + 3))
            arrow.addLine(to: CGPoint(x: center.x + 6, y: center.y + 6))
            arrow.closeSubpath()
            context.fill(arrow, with: .color(.white))
        }.clipped()
    }
    private func signalTurn(_ direction: Double) {
        pendingTurn = direction
        blinkDirection = direction
        blinkUntil = Date().addingTimeInterval(2)
    }
    private var handlebar: some View {
        Canvas { context, size in
            var bar = Path()
            bar.move(to: CGPoint(x: size.width * 0.16, y: size.height * 0.45))
            bar.addQuadCurve(to: CGPoint(x: size.width * 0.5, y: size.height * 0.75), control: CGPoint(x: size.width * 0.35, y: size.height * 0.25))
            bar.addQuadCurve(to: CGPoint(x: size.width * 0.84, y: size.height * 0.45), control: CGPoint(x: size.width * 0.65, y: size.height * 0.25))
            context.stroke(bar, with: .color(.black.opacity(0.85)), style: StrokeStyle(lineWidth: 13, lineCap: .round))
        }
    }
    private var demoControls: some View {
        HStack {
            Button { demoSpeed = max(0, demoSpeed - 5) } label: { Image(systemName: "minus").frame(minWidth: 44, minHeight: 44) }
            Text(String(format: "%.0f km/h", demoSpeed)).monospacedDigit()
            Button { demoSpeed = min(80, demoSpeed + 5) } label: { Image(systemName: "plus").frame(minWidth: 44, minHeight: 44) }
        }.buttonStyle(.bordered)
    }
    private func requestPanorama(_ p: CLLocationCoordinate2D) {
        guard visualMode == .automatic || visualMode == .panorama else { panoramaTask?.cancel(); panoramaTask = nil; return }
        guard panoramaTask == nil else { return }
        panoramaTask = Task { await panorama(p); panoramaTask = nil }
    }
    private func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let delta = (b.longitude - a.longitude) * .pi / 180
        return (atan2(sin(delta) * cos(lat2), cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(delta)) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
    private var current: CLLocationCoordinate2D? {
        mode == .free ? freeCoordinate : (points.indices.contains(index) ? points[index] : nil)
    }
    private func updateCamera(_ p: CLLocationCoordinate2D) {
        riderPosition = p
        if mode == .free, running {
            if let last = riddenHUD.last {
                if CLLocation(latitude: last.latitude, longitude: last.longitude).distance(from: CLLocation(latitude: p.latitude, longitude: p.longitude)) >= 3 { riddenHUD.append(p) }
            } else { riddenHUD.append(p) }
            if riddenHUD.count > 300 { riddenHUD.removeFirst(riddenHUD.count - 300) }
        }
        let overhead = visualMode == .overhead
        let target = overhead ? p : projected(p, meters: 22, bearing: heading)
        let next = MapCamera(centerCoordinate: target, distance: overhead ? 500 : 22, heading: heading, pitch: overhead ? 0 : 85)
        withAnimation(.linear(duration: 0.1)) { camera = .camera(next) }
    }
    private func projected(_ p: CLLocationCoordinate2D, meters: Double, bearing: Double) -> CLLocationCoordinate2D {
        let angle = bearing * .pi / 180
        return CLLocationCoordinate2D(latitude: p.latitude + meters * cos(angle) / 111320,
            longitude: p.longitude + meters * sin(angle) / (111320 * max(0.01, cos(p.latitude * .pi / 180))))
    }
    private func panorama(_ p: CLLocationCoordinate2D) async {
        guard mode != .video else { return }
        let request = MKLookAroundSceneRequest(coordinate: p)
        let next = try? await request.scene
        guard !Task.isCancelled else { return }
        guard let next else { panoramaImage = nil; return }
        let options = MKLookAroundSnapshotter.Options()
        options.size = CGSize(width: 1280, height: 720)
        guard let snapshot = try? await MKLookAroundSnapshotter(scene: next, options: options).snapshot, !Task.isCancelled else { return }
        panoramaImage = snapshot.image
    }
    private func findStart() async {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        do {
            let response = try await MKLocalSearch(request: request).start()
            guard let p = response.mapItems.first?.placemark.coordinate else { return }
            freeCoordinate = p; riddenHUD = []; accumulated = 0; lastPanoramaIndex = -100; updateCamera(p); requestPanorama(p)
        } catch { message = error.localizedDescription }
    }
    @State private var carry = 0.0
    private func advance() {
        guard running, speed > 0 else { player?.pause(); return }
        let step = speed / 36.0
        accumulated += step
        if mode == .video { player?.rate = Float(min(2, max(0.25, speed / 20))) }
        if mode == .free, let p = freeCoordinate {
            if let turn = pendingTurn, Int(accumulated / 30) > lastPanoramaIndex { heading += turn; pendingTurn = nil; blinkUntil = Date().addingTimeInterval(2) }
            let angle = heading * .pi / 180
            let lat = p.latitude + step * cos(angle) / 111320
            let lon = p.longitude + step * sin(angle) / (111320 * max(0.01, cos(p.latitude * .pi / 180)))
            let next = CLLocationCoordinate2D(latitude: lat, longitude: lon)
            freeCoordinate = next; updateCamera(next)
            if Int(accumulated / 30) > lastPanoramaIndex { lastPanoramaIndex = Int(accumulated / 30); requestPanorama(next) }
        } else {
            carry += step
            while index + 1 < points.count {
                let a = points[index], b = points[index + 1]
                let d = CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
                if carry < d { break }
                carry -= d; index += 1
            }
            if index + 1 < points.count { heading = bearing(points[index], points[index + 1]) }
            if let p = current {
                var position = p
                if index + 1 < points.count {
                    let b = points[index + 1]
                    let length = CLLocation(latitude: p.latitude, longitude: p.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
                    let fraction = length > 0 ? min(1, carry / length) : 0
                    position = CLLocationCoordinate2D(latitude: p.latitude + (b.latitude - p.latitude) * fraction, longitude: p.longitude + (b.longitude - p.longitude) * fraction)
                }
                updateCamera(position)
                if Int(accumulated / 30) > lastPanoramaIndex { lastPanoramaIndex = Int(accumulated / 30); requestPanorama(position) }
            }
            if index + 1 >= points.count { running = false; player?.pause(); message = "Streckenende" }
        }
    }
}

private struct IndoorFullBleedVideo: UIViewRepresentable {
    let player: AVPlayer
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .black
        view.videoLayer.videoGravity = .resizeAspectFill
        view.videoLayer.player = player
        return view
    }
    func updateUIView(_ uiView: Surface, context: Context) {
        uiView.videoLayer.player = player
        uiView.videoLayer.videoGravity = .resizeAspectFill
    }
}
