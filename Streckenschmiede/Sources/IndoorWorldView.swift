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
    var initialRouteURL: URL? = nil
    @State private var initialRouteLoaded = false
    enum VisualMode: String, CaseIterable { case automatic = "Automatisch", aerial3D = "3D-Luftbild", panorama = "Look Around" }
    @State private var visualMode: VisualMode = .aerial3D
    @State private var points: [CLLocationCoordinate2D] = []
    private struct NativeDirectionsLine {
        let coordinates: [CLLocationCoordinate2D]
        let polyline: MKPolyline
    }
    @State private var nativeDirectionsLines: [NativeDirectionsLine] = []
    @State private var terrainRoute: MKPolyline?
    @State private var terrainRouteUnits: [CGFloat] = []
    @State private var terrainRouteDistances: [Double] = []
    @State private var terrainMatchTask: Task<Void, Never>?
    @State private var terrainMatchGeneration = UUID()
    @State private var lastTerrainMatchAt = Date.distantPast
    @State private var shortTerrainMatch = false
    @State private var flightCamera: IndoorFlightPose?
    @State private var smoothedCameraCenter: CLLocationCoordinate2D?
    @State private var scene: MKLookAroundScene?
    @State private var index = 0
    @State private var message = ""
    @State private var importer = false
    @State private var videoImporter = false
    @State private var player: AVPlayer?
    @State private var videoURL: URL?
    @State private var query = ""
    @State private var destinationQuery = ""
    @State private var routeQueryDebounce: Task<Void, Never>?
    @StateObject private var startSearch = IndoorAddressSearch()
    @StateObject private var endSearch = IndoorAddressSearch()
    @State private var addressFocus: AddressField?
    private enum AddressField: Hashable { case start, end }
    @State private var selectedStart: MKLocalSearchCompletion?
    @State private var selectedEnd: MKLocalSearchCompletion?
    @State private var previewCamera: MapCameraPosition = .automatic
    @State private var routeReady = false
    @State private var routeError = false
    @State private var guided = false
    @State private var guidedDestination: CLLocationCoordinate2D?
    @State private var lastTurnRequest: Date = .distantPast
    @State private var routing = false
    @State private var routeTask: Task<Void, Never>?
    @State private var roadOptions: [[CLLocationCoordinate2D]] = []
    @State private var localRoadNetwork: IndoorRoadNetwork?
    @State private var roadNetworkTask: Task<Void, Never>?
    @State private var roadNetworkGeneration = UUID()
    @State private var lastRoadNetworkRequest = Date.distantPast
    @State private var lastJunctionCheck = Date.distantPast
    @State private var wantsWideTurn = false
    @State private var continuationTask: Task<Void, Never>?
    @State private var continuationGeneration = UUID()
    @State private var continuationPending = false
    @State private var continuationDestination: CLLocationCoordinate2D?
    @State private var continuationSide = 0.0
    @State private var continuationWide = false
    @State private var lastContinuationAttempt = Date.distantPast
    @AppStorage("valhallaEndpoint") private var localValhallaEndpoint = ValhallaEndpointPolicy.publicTestEndpoint
    @AppStorage("rideRoutingProfile") private var localRoutingProfile = BicycleRoutingProfile.preferCycleways.rawValue
    @State private var selectedRoad: [CLLocationCoordinate2D] = []
    @State private var running = false
    @State private var demo = false
    @State private var demoSpeed = 20.0
    @State private var trainerSpeedFactor = 1.0
    @State private var speedDragOrigin: Double?
    @State private var speedDragMoved = false
    @State private var speedDragOffset: CGFloat = 0
    @State private var speedDragHapticValue: Int?
    @State private var chaseDistance = 28.0
    @State private var cameraHeading: Double?
    @State private var cameraLastUpdate: Date?
    @State private var smoothedZoom = 112.0
    @State private var lastTick: Date?
    @State private var traveledLine: [CLLocationCoordinate2D] = []
    @State private var lastLineIndex = -1
    private enum DemoKey: Hashable { case left, right, minus, plus, zoomIn, zoomOut }
    @State private var fullscreen = false
    @State private var pendingTurn: Double?
    @State private var originalGuidedPath: [CLLocationCoordinate2D] = []
    @State private var originalProgressIndex = 0
    @State private var detourHistory: [CLLocationCoordinate2D] = []
    private struct DetourChoice { let path: [CLLocationCoordinate2D]; let turn: CLLocationCoordinate2D; let rejoin: Int; let extra: Double }
    @State private var detourChoices: [DetourChoice] = []
    @State private var detourSelection = 0
    @State private var detourSide: Double?
    @State private var detourScale = 1.0
    @State private var detourLoading = false
    @State private var detourTask: Task<Void, Never>?
    @State private var detourGeneration = UUID()
    @State private var turnCompletionIndex: Int?
    @State private var turnReferenceHeading: Double?
    @State private var panoramaTask: Task<Void, Never>?
    @State private var preloadTask: Task<Void, Never>?
    @State private var panoramaGeneration = UUID()
    @State private var panoramaCache: [Int: UIImage] = [:]
    @State private var unavailableSlots: Set<Int> = []
    @State private var currentSlot = 0
    @State private var routeBaseMeters = 0.0
    @State private var routeDistances: [Double] = []
    @State private var lastPresentedSlot: Int?
    private let panoramaSpacing = 30.0
    private let panoramaHorizon = 10
    @State private var miniCamera: MapCameraPosition = .automatic
    @State private var panoramaImage: UIImage?
    @State private var previousPanorama: UIImage?
    @State private var panoramaBlend = 1.0
    @State private var panoramaZoom = 1.0
    @State private var riderPosition: CLLocationCoordinate2D?
    @State private var blinkUntil = Date.distantPast
    @State private var blinkDirection = 0.0
    @State private var accumulated = 0.0
    @State private var lastPanoramaIndex = -100
    @State private var heading = 0.0
    @State private var freeCoordinate: CLLocationCoordinate2D?
    private let tick = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()
    private var speed: Double {
        if demo { return demoSpeed }
        guard let id = sensors.trainerDeviceID,
              let device = sensors.devices.first(where: { $0.id == id }) else { return 0 }
        let measured = (device.speedKmh ?? 0) * trainerSpeedFactor
        return measured.isFinite ? max(0, measured) : 0
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if mode == .free { addressSetup }
                if points.count > 1 || (mode == .free && freeCoordinate != nil) { routePreview }
                if mode != .free {
                    Button { importer = true } label: { Label("GPX auswählen", systemImage: "doc.badge.plus") }
                    if mode == .video { Button { videoImporter = true } label: { Label("Video auswählen", systemImage: "film") } }
                }
                if mode != .video {
                    Picker("Darstellung", selection: $visualMode) {
                        ForEach(VisualMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.menu)
                }
                Toggle("Demomodus (ohne Trainer)", isOn: $demo)
                if routing {
                    HStack { ProgressView(); Text(message.isEmpty ? "Route wird berechnet …" : message) }
                        .font(.subheadline)
                } else if !message.isEmpty {
                    Label(message, systemImage: routeError ? "exclamationmark.triangle.fill" : "info.circle")
                        .foregroundStyle(routeError ? Color.orange : Color.secondary)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                Button {
                    addressFocus = nil
                    running = true
                    fullscreen = true
                    if let p = riderPosition ?? current {
                        refreshRoadNetwork(at: p)
                        if mode == .free && !guided && points.isEmpty { extendRoad(from: p) }
                        else { requestPanorama(p) }
                    }
                } label: {
                    Label("Fahrt starten", systemImage: "play.fill")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                }.buttonStyle(RideGlassButtonStyle())
                    .disabled(current == nil || routing || (mode == .video && player == nil) || (mode == .free && !routeReady))
            }.padding()
        }.scrollDismissesKeyboard(.interactively)
        .navigationTitle(mode.rawValue)
        .fullScreenCover(isPresented: $fullscreen) { fullscreenRide }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.xml, .data]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                try loadIndoorRoute(url)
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
        .onAppear {
            if let initialRouteURL, !initialRouteLoaded {
                initialRouteLoaded = true
                do { try loadIndoorRoute(initialRouteURL) }
                catch { message = error.localizedDescription; routeError = true }
            }
        }
        .onReceive(tick) { now in advance(now: now) }
        .onReceive(sensors.indoorClickEvents) { button in
            guard fullscreen, mode != .video else { return }
            switch button {
            case .left: signalTurn(-90)
            case .right: signalTurn(90)
            case .z: signalTurn(-90, wide: true)
            case .a: signalTurn(90, wide: true)
            case .minus: pressDemo(.minus)
            case .plus: pressDemo(.plus)
            case .up: pressDemo(.zoomIn)
            case .down: pressDemo(.zoomOut)
            case .y: signalTurn(0)
            case .b: if demo { toggleRidePlayback() }
            }
        }
        .onChange(of: visualMode) { _, _ in
            resetPanoramaBuffer()
            if let p = riderPosition ?? current { updateCamera(p); requestPanorama(p) }
        }
        .onDisappear { routeQueryDebounce?.cancel(); if !fullscreen { stopLocalRoadTasks(); running = false; player?.pause(); resetPanoramaBuffer(); videoURL?.stopAccessingSecurityScopedResource() } }
    }
    private func loadIndoorRoute(_ url: URL) throws {
        let doc = try RideRouteFileLoader.loadDocument(url)
        stopLocalRoadTasks()
        nativeDirectionsLines = []
        points = doc.primaryRoutePoints.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        originalGuidedPath = points; originalProgressIndex = 0; detourHistory = []
        index = 0; carry = 0; accumulated = 0; running = false; lastPanoramaIndex = -100; message = ""; routeError = false; riderPosition = nil
        resetRoutePanoramas(base: 0)
        cameraHeading = nil; cameraLastUpdate = nil; smoothedCameraCenter = nil; flightCamera = nil; traveledLine = []; lastLineIndex = -1
        if let p = current { updateCamera(p); fitPreview(); requestPanorama(p); refreshRoadNetwork(at: p, allowBeforeStart: true) }
    }
    private var addressSetup: some View {
        VStack(alignment: .leading, spacing: 12) {
            addressEntry(.start)
            Toggle("Zielfahrt", isOn: $guided)
                .onChange(of: guided) { _, _ in if !routing { invalidateRoute() } }
            if guided { addressEntry(.end) }
            Button {
                routeQueryDebounce?.cancel()
                _ = splitRouteQuery(query)
                addressFocus = nil
                Task { await findStart() }
            } label: {
                HStack {
                    if routing { ProgressView().tint(.black) }
                    else { Image(systemName: guided ? "point.topleft.down.to.point.bottomright.curvepath" : "location.magnifyingglass") }
                    Text(routing ? "Wird berechnet …" : (guided ? "Route berechnen" : "Startpunkt suchen"))
                }.font(.headline).frame(maxWidth: .infinity, minHeight: 46)
            }.buttonStyle(RideGlassButtonStyle())
                .disabled(routing || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                          (guided && destinationQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }.disabled(routing)
    }
    private func addressEntry(_ field: AddressField) -> some View {
        let start = field == .start
        let text = start ? $query : $destinationQuery
        let search = start ? startSearch : endSearch
        return VStack(alignment: .leading, spacing: 6) {
            Label(start ? "Start" : "Ziel", systemImage: start ? "circle.fill" : "flag.checkered")
                .font(.caption.bold()).foregroundStyle(start ? Color.green : Color.orange)
            SelectAllAddressField(
                text: text,
                placeholder: start ? "Ort, Straße, Hausnummer" : "Zieladresse",
                focused: Binding(
                    get: { addressFocus == field },
                    set: { value in
                        if value { addressFocus = field }
                        else if addressFocus == field { addressFocus = nil }
                    }
                ),
                returnKey: start && guided ? .next : .search,
                onSubmit: {
                    if start {
                        routeQueryDebounce?.cancel()
                        if splitRouteQuery(query) { Task { await findStart() }; return }
                    }
                    if start && guided { addressFocus = .end }
                    else { addressFocus = nil; Task { await findStart() } }
                }
            )
                .frame(minHeight: 40)
                .padding(.horizontal, 10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8))
                .onChange(of: text.wrappedValue) { _, value in
                    guard !routing else { return }
                    let chosen = start ? selectedStart : selectedEnd
                    if let chosen, value == IndoorAddressSearch.label(chosen) { return }
                    if start {
                        routeQueryDebounce?.cancel()
                        if routeQueryParts(value) != nil {
                            startSearch.clear()
                            selectedStart = nil
                            invalidateRoute()
                            routeQueryDebounce = Task { @MainActor in
                                do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                                catch { return }
                                guard !Task.isCancelled, query == value, addressFocus == .start else { return }
                                if splitRouteQuery(value) { await findStart() }
                            }
                            return
                        }
                        // A separator without a destination is still unfinished dictation.
                        if value.range(of: #"\s+nach\s*$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                            startSearch.clear()
                            selectedStart = nil
                            invalidateRoute()
                            return
                        }
                    }
                    if start { selectedStart = nil } else { selectedEnd = nil }
                    invalidateRoute()
                    if addressFocus == field { search.update(value) }
                }
            if addressFocus == field {
                if search.loading {
                    HStack { ProgressView(); Text("Adressen werden gesucht …") }.font(.caption)
                }
                ForEach(Array(search.results.prefix(5).enumerated()), id: \.offset) { _, suggestion in
                    Button {
                        invalidateRoute()
                        if start { selectedStart = suggestion } else { selectedEnd = suggestion }
                        text.wrappedValue = IndoorAddressSearch.label(suggestion)
                        search.clear()
                        addressFocus = start && guided ? .end : nil
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "mappin.circle.fill").foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(suggestion.title).font(.subheadline.bold()).foregroundStyle(.primary)
                                if !suggestion.subtitle.isEmpty {
                                    Text(suggestion.subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(RideHapticPlainButtonStyle())
                }
                if let error = search.error { Text(error).font(.caption).foregroundStyle(.orange) }
            }
        }
    }
    private func routeQueryParts(_ value: String) -> (origin: String, destination: String)? {
        guard let separator = value.range(of: #"\s+nach\s+"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let origin = String(value[..<separator.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let destination = String(value[separator.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !origin.isEmpty, !destination.isEmpty else { return nil }
        return (origin, destination)
    }

    // Keep the entire dictated phrase in the first field until it settles.
    @discardableResult
    private func splitRouteQuery(_ value: String) -> Bool {
        guard let parts = routeQueryParts(value) else { return false }
        routeQueryDebounce?.cancel()
        routeQueryDebounce = nil
        addressFocus = nil
        selectedStart = nil
        selectedEnd = nil
        invalidateRoute()
        guided = true
        query = parts.origin
        destinationQuery = parts.destination
        startSearch.clear()
        endSearch.clear()
        return true
    }

    private func invalidateRoute() {
        guard mode == .free else { return }
        if !fullscreen { stopLocalRoadTasks() }
        routeReady = false
        points = []
        clearTerrainRoute(); nativeDirectionsLines = []
        freeCoordinate = nil
        guidedDestination = nil
        riderPosition = nil
        message = ""
        routeError = false
        resetPanoramaBuffer()
    }
    private var routePreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Map(position: $previewCamera, interactionModes: [.pan, .zoom]) {
                if mode != .free || guided { MapPolyline(coordinates: points).stroke(.blue, lineWidth: 5) }
                if let start = points.first ?? freeCoordinate { Marker("Start", systemImage: "circle.fill", coordinate: start).tint(.green) }
                if (mode != .free || guided), let finish = points.last { Marker("Ziel", systemImage: "flag.checkered", coordinate: finish).tint(.orange) }
            }.frame(height: 245).clipShape(RoundedRectangle(cornerRadius: 16))
            HStack {
                Label(mode == .free && !guided ? "Startpunkt bereit" : "Route bereit", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Spacer()
                if mode != .free || guided { Text(String(format: "%.2f km", (routeDistances.last ?? 0) / 1000)).font(.headline.monospacedDigit()) }
            }.font(.subheadline)
        }
    }
    private var fullscreenRide: some View {
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    GeometryReader { surface in
                        rideSurface
                            .frame(width: surface.size.width, height: surface.size.height)
                            .clipped()
                    }.ignoresSafeArea()
                    if pendingTurn != nil || Date() < blinkUntil {
                        HStack {
                            if blinkDirection < 0 { Image(systemName: "arrow.left.circle.fill").foregroundStyle(.green).font(.system(size: 48)) }
                            Spacer()
                            if blinkDirection == 0, pendingTurn != nil {
                                Image(systemName: "arrow.up.circle.fill").foregroundStyle(.green).font(.system(size: 48))
                                Spacer()
                            }
                            if blinkDirection > 0 { Image(systemName: "arrow.right.circle.fill").foregroundStyle(.green).font(.system(size: 48)) }
                        }.padding(12).frame(maxHeight: .infinity).allowsHitTesting(false)
                    }
                    VStack {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                speedPauseControl
                                Text(String(format: "%.2f km", accumulated / 1000))
                                if demo { Text("DEMO").font(.caption.bold()).foregroundStyle(.orange) }
                                else if abs(trainerSpeedFactor - 1) > 0.001 { Text("Virtuelles Tempo").font(.caption.bold()).foregroundStyle(.orange) }
                                if mode != .video && (visualMode == .automatic || visualMode == .panorama) {
                                    Text("Puffer: \(panoramaCache.keys.filter { $0 > currentSlot }.count)/10").font(.caption2)
                                }
                            }.padding(10).background(.black.opacity(0.30), in: RoundedRectangle(cornerRadius: 16))
                                .layoutPriority(1)
                            Spacer(minLength: 4)
                            if mode != .video {
                                Menu {
                                    ForEach(VisualMode.allCases, id: \.self) { style in
                                        Button(style.rawValue) { visualMode = style }
                                    }
                                } label: {
                                    Image(systemName: "map").font(.system(size: 19, weight: .semibold)).foregroundStyle(.orange).frame(width: 46, height: 46).modifier(RideGlassControl())
                                }.buttonStyle(RideHapticPlainButtonStyle())
                            }
                            Button { cancelDetourSelection(); stopLocalRoadTasks(); fullscreen = false; running = false; player?.pause(); resetPanoramaBuffer() } label: {
                                Image(systemName: "xmark").font(.system(size: 19, weight: .semibold)).foregroundStyle(.orange).frame(width: 46, height: 46).modifier(RideGlassControl())
                            }.buttonStyle(RideHapticPlainButtonStyle())

                        }
                        Spacer(minLength: 0)
                        HStack(alignment: .bottom, spacing: 6) {
                            if let p = riderPosition ?? current {
                                VStack(alignment: .leading, spacing: 4) {
                                    routeHUD(at: p)
                                        .frame(width: detourSide == nil ? min(geo.size.width * 0.30, 150) : max(90, geo.size.width - 156),
                                               height: detourSide == nil ? 112 : 200)
                                    if detourSide != nil {
                                        Text(detourLoading ? "Alternativen werden gesucht …" :
                                             detourChoices.indices.contains(detourSelection) ?
                                             String(format: "%d/%d · %+.1f km", detourSelection + 1, detourChoices.count, detourChoices[detourSelection].extra / 1000) :
                                             "Keine passende Alternative")
                                            .font(.caption.bold())
                                        HStack(spacing: 4) {
                                            Button { changeDetourScale(larger: false) } label: {
                                                Image(systemName: "minus.magnifyingglass").frame(width: 38, height: 38).modifier(RideGlassControl())
                                            }.buttonStyle(RideHapticPlainButtonStyle()).accessibilityLabel("Kleinere Umfahrung")
                                            Button { changeDetourScale(larger: true) } label: {
                                                Image(systemName: "plus.magnifyingglass").frame(width: 38, height: 38).modifier(RideGlassControl())
                                            }.buttonStyle(RideHapticPlainButtonStyle()).accessibilityLabel("Größere Umfahrung")
                                        }.foregroundStyle(Color.orange)
                                        HStack(spacing: 4) {
                                            Button { cancelDetourSelection() } label: {
                                                Image(systemName: "xmark").frame(width: 38, height: 38).modifier(RideGlassControl())
                                            }.buttonStyle(RideHapticPlainButtonStyle()).accessibilityLabel("Abbrechen")
                                            Button { confirmDetourSelection() } label: {
                                                Image(systemName: "checkmark").frame(width: 38, height: 38).modifier(RideGlassControl())
                                            }.buttonStyle(RideHapticPlainButtonStyle()).accessibilityLabel("Übernehmen")
                                                .disabled(detourLoading || detourChoices.isEmpty)
                                        }.foregroundStyle(Color.orange)
                                    }
                                    if localRoadNetwork != nil {
                                        Text("© OpenStreetMap")
                                            .font(.system(size: 8, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.8))
                                    }
                                }.padding(4).background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
                            }
                            Spacer(minLength: 0)
                            VStack(spacing: 4) {
                                if mode != .video && !demo {
                                    HStack {
                                        Button { signalTurn(-90) } label: { Image(systemName: "arrow.turn.up.left") }
                                        Button { signalTurn(90) } label: { Image(systemName: "arrow.turn.up.right") }
                                    }
                                }
                                if demo { demoControls }
                            }.buttonStyle(RideGlassButtonStyle()).tint(.orange)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }.padding(10)
                        .frame(maxWidth: geo.size.width, maxHeight: geo.size.height)
                }
            }.preferredColorScheme(.dark)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)

    }
    @ViewBuilder private var rideSurface: some View {
        if mode == .video, let player {
            IndoorFullBleedVideo(player: player)
        } else if (visualMode == .automatic || visualMode == .panorama), let panoramaImage {
            GeometryReader { geo in
                ZStack {
                    if let previousPanorama {
                        Image(uiImage: previousPanorama).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .scaleEffect(panoramaZoom)
                    }
                    Image(uiImage: panoramaImage).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .opacity(panoramaBlend)
                }.clipped()
            }
        } else {
            indoorGroundMap
        }
    }

    // A native map route uses MapKit's own terrain renderer. Keep its object
    // stable while riding; only the progress color changes.
    private var indoorGroundMap: some View {
        IndoorFlightMap(pose: flightCamera,
                        rider: riderPosition ?? current,
                        riderHeading: heading,
                        route: displayedTerrainRoute,
                        routeProgress: terrainProgress,
                        freeRide: mode == .free && !guided)
            .allowsHitTesting(false)
    }

    private var terrainAlong: Double {
        guard routeDistances.indices.contains(index) else { return 0 }
        return min(routeDistances.last ?? 0, routeDistances[index] + max(0, carry))
    }

    private var displayedTerrainRoute: MKPolyline? {
        guard let start = terrainRouteDistances.first, let end = terrainRouteDistances.last,
              terrainAlong >= start - 5, terrainAlong <= end + 5 else { return nil }
        return terrainRoute
    }

    private var terrainProgress: CGFloat {
        guard terrainRouteUnits.count == terrainRouteDistances.count,
              terrainRouteDistances.count > 1, let start = terrainRouteDistances.first,
              let end = terrainRouteDistances.last else { return 0 }
        let along = terrainAlong
        if along <= start { return 0 }
        if along >= end { return 1 }
        var lo = 1, hi = terrainRouteDistances.count - 1
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if terrainRouteDistances[mid] < along { lo = mid + 1 } else { hi = mid }
        }
        let span = terrainRouteDistances[lo] - terrainRouteDistances[lo - 1]
        let t = CGFloat(span > 0 ? min(1, max(0, (along - terrainRouteDistances[lo - 1]) / span)) : 0)
        return terrainRouteUnits[lo - 1] + (terrainRouteUnits[lo] - terrainRouteUnits[lo - 1]) * t
    }

    private func cancelTerrainMatching() {
        terrainMatchGeneration = UUID()
        terrainMatchTask?.cancel()
        terrainMatchTask = nil
        lastTerrainMatchAt = .distantPast
        shortTerrainMatch = false
    }

    private func clearTerrainRoute() {
        cancelTerrainMatching()
        terrainRoute = nil
        terrainRouteUnits = []
        terrainRouteDistances = []
    }

    private func rebuildTerrainRoute() {
        clearTerrainRoute()
        guard mode != .video, points.count > 1, points.count == routeDistances.count else { return }
        // Reuse the actual Apple Directions object, including its terrain data.
        // Never reconstruct the 3D display line from latitude/longitude alone.
        let along = terrainAlong
        for candidate in nativeDirectionsLines.sorted(by: { $0.coordinates.count > $1.coordinates.count }) {
            let count = candidate.coordinates.count
            guard count > 1, count <= points.count else { continue }
            for start in 0...(points.count - count) {
                let end = start + count - 1
                guard routeDistances[start] <= along + 1, routeDistances[end] > along + 1,
                      abs(points[start].latitude - candidate.coordinates[0].latitude) < 0.00000001,
                      abs(points[start].longitude - candidate.coordinates[0].longitude) < 0.00000001 else { continue }
                let exact = zip(candidate.coordinates, points[start...end]).allSatisfy { pair in
                    abs(pair.0.latitude - pair.1.latitude) < 0.00000001 &&
                    abs(pair.0.longitude - pair.1.longitude) < 0.00000001
                }
                guard exact else { continue }
                let units = candidate.polyline.locations(at: IndexSet(integersIn: 0..<candidate.polyline.pointCount))
                guard units.count == count else { continue }
                terrainRoute = candidate.polyline
                terrainRouteUnits = units
                terrainRouteDistances = Array(routeDistances[start...end])
                break
            }
            if terrainRoute != nil { break }
        }
        requestTerrainMatch(allowBeforeStart: true)
    }

    private func terrainSlice(from start: Double, to end: Double) -> [CLLocationCoordinate2D] {
        guard end > start, let first = coordinateAtDistance(start),
              let last = coordinateAtDistance(end) else { return [] }
        var line = [first]
        for i in routeDistances.indices where routeDistances[i] > start && routeDistances[i] < end {
            line.append(points[i])
        }
        line.append(last)
        return line
    }

    // Reject routes with a different road, reversal or skipped GPX section.
    // The simulation's position and original GPX coordinates never change.
    private func terrainMatchIsClose(_ apple: [CLLocationCoordinate2D],
                                     to reference: [CLLocationCoordinate2D]) -> Bool {
        guard let origin = reference.first, let finish = reference.last,
              let a = apple.first, let b = apple.last,
              meterDistance(a, origin) <= 8, meterDistance(b, finish) <= 8 else { return false }
        let scale = 111_320 * max(0.01, cos(origin.latitude * .pi / 180))
        func xy(_ p: CLLocationCoordinate2D) -> (Double, Double) {
            let longitude = (p.longitude - origin.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
            return (longitude * scale, (p.latitude - origin.latitude) * 111_320)
        }
        func length(_ road: [CLLocationCoordinate2D]) -> Double {
            zip(road, road.dropFirst()).reduce(0) { $0 + meterDistance($1.0, $1.1) }
        }
        let expected = length(reference)
        guard expected >= 20, abs(length(apple) - expected) <= max(12, expected * 0.10) else { return false }
        func matches(_ source: [CLLocationCoordinate2D], _ target: [CLLocationCoordinate2D]) -> Bool {
            let geometry = target.map(xy)
            let samples = sampledRoad(source, spacing: 6).map(xy)
            var previous = 0
            for point in samples {
                var best = Double.infinity
                var bestIndex = previous
                let begin = max(0, previous - 1)
                guard begin + 1 < geometry.count else { return false }
                for j in begin..<(geometry.count - 1) {
                    let a = geometry[j], b = geometry[j + 1]
                    let dx = b.0 - a.0, dy = b.1 - a.1
                    let squared = dx * dx + dy * dy
                    let u = squared > 0 ? min(1, max(0, ((point.0 - a.0) * dx + (point.1 - a.1) * dy) / squared)) : 0
                    let error = hypot(point.0 - a.0 - u * dx, point.1 - a.1 - u * dy)
                    if error < best { best = error; bestIndex = j }
                }
                guard best <= 6 else { return false }
                previous = max(previous, bestIndex)
            }
            return true
        }
        return matches(apple, reference) && matches(reference, apple)
    }

    private func requestTerrainMatch(allowBeforeStart: Bool = false) {
        guard (fullscreen || allowBeforeStart), mode != .video,
              terrainMatchTask == nil, points.count == routeDistances.count,
              let total = routeDistances.last, total > 20 else { return }
        let along = terrainAlong
        let lookahead = max(300, min(800, speed / 3.6 * 15))
        if let start = terrainRouteDistances.first, let end = terrainRouteDistances.last,
           start <= along + 1, end >= min(total, along + lookahead) - 1 { return }
        guard Date().timeIntervalSince(lastTerrainMatchAt) >= 12 else { return }
        let start = max(0, along - max(70, min(240, speed / 3.6 * 12)))
        let span = shortTerrainMatch ? max(260, lookahead) : max(650, lookahead * 2)
        let end = min(total, along + span)
        let reference = terrainSlice(from: start, to: end)
        guard reference.count > 1, let from = reference.first, let to = reference.last,
              meterDistance(from, to) > 15 else { return }
        lastTerrainMatchAt = Date()
        let generation = terrainMatchGeneration
        terrainMatchTask = Task { @MainActor in
            defer { if terrainMatchGeneration == generation { terrainMatchTask = nil } }
            guard let native = try? await fetchNativeCyclingLine(from: from, to: to),
                  !Task.isCancelled, terrainMatchGeneration == generation else { return }
            guard terrainMatchIsClose(native.coordinates, to: reference),
                  terrainAlong <= end - 5 || end == total else {
                shortTerrainMatch = true
                return
            }
            terrainRoute = native.polyline
            terrainRouteDistances = [start, end]
            terrainRouteUnits = [0, 1]
            shortTerrainMatch = false
        }
    }

    @State private var riddenHUD: [CLLocationCoordinate2D] = []
    private func routeHUD(at position: CLLocationCoordinate2D) -> some View {
        Canvas { context, size in
            let angle = heading * .pi / 180
            let previewExtent = detourChoices.flatMap { $0.path }.map { meterDistance(position, $0) }.max() ?? 0
            let scale = Double(size.height) * 0.60 / (detourSide == nil ? 250 : max(700, previewExtent))
            func screen(_ p: CLLocationCoordinate2D) -> CGPoint {
                let east = (p.longitude - position.longitude) * 111320 * cos(position.latitude * .pi / 180)
                let north = (p.latitude - position.latitude) * 111320
                let x = Double(size.width) / 2 + (east * cos(angle) - north * sin(angle)) * scale
                let y = Double(size.height) * 0.72 - (east * sin(angle) + north * cos(angle)) * scale
                return CGPoint(x: x, y: y)
            }
            func draw(_ coordinates: [CLLocationCoordinate2D], color: Color, width: CGFloat) {
                guard let first = coordinates.first else { return }
                var path = Path()
                path.move(to: screen(first))
                for p in coordinates.dropFirst() { path.addLine(to: screen(p)) }
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            // Real OSM roads, including neighboring streets; route is drawn on top.
            for road in localRoadNetwork?.roads ?? [] {
                draw(road, color: .gray.opacity(0.9), width: 2)
            }
            if mode != .free || guided {
                draw(Array(points.dropFirst(max(0, index - 30)).prefix(250)), color: .gray, width: 5)
                draw([position] + Array(points.dropFirst(index + 1).prefix(250)), color: .blue, width: 3)
                draw(Array(points.prefix(index + 1).suffix(120)) + [position], color: .orange, width: 3)
            } else {
                for road in roadOptions { draw(road, color: .gray, width: 5) }
                draw([position] + Array(points.dropFirst(index + 1)), color: .blue, width: 3)
                draw(riddenHUD + [position], color: .orange, width: 3)
            }
            if detourSide != nil {
                for (i, option) in detourChoices.enumerated() {
                    if i != detourSelection { draw(option.path, color: .gray.opacity(0.85), width: 3) }
                }
                if detourChoices.indices.contains(detourSelection) {
                    draw(detourChoices[detourSelection].path, color: .orange, width: 5)
                }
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
    private func stopLocalRoadTasks() {
        cancelTerrainMatching()
        roadNetworkGeneration = UUID()
        roadNetworkTask?.cancel(); roadNetworkTask = nil
        localRoadNetwork = nil; lastRoadNetworkRequest = .distantPast
        continuationGeneration = UUID()
        continuationTask?.cancel(); continuationTask = nil
        continuationPending = false; continuationDestination = nil
        lastContinuationAttempt = .distantPast
        pendingTurn = nil; turnCompletionIndex = nil
        blinkDirection = 0; blinkUntil = .distantPast
    }

    private func refreshRoadNetwork(at p: CLLocationCoordinate2D, allowBeforeStart: Bool = false) {
        guard (fullscreen || allowBeforeStart), mode != .video, roadNetworkTask == nil else { return }
        // Prefetch a full circular OSM road graph, not just the current heading.
        // Leave at least 300 m plus a speed-dependent download margin around
        // the rider; keep the old graph until the next request has succeeded.
        let margin = 300 + speed / 3.6 * 35
        let radius = min(1800, max(1200, margin + 350))
        if let network = localRoadNetwork {
            let moved = meterDistance(network.center, p)
            let refreshAfter = max(80, min(300, network.coverageRadius - margin))
            if moved < refreshAfter && network.coverageRadius + 100 >= radius { return }
        }
        guard Date().timeIntervalSince(lastRoadNetworkRequest) >= 20 else { return }
        lastRoadNetworkRequest = Date()
        let generation = UUID()
        roadNetworkGeneration = generation
        roadNetworkTask = Task { @MainActor in
            defer { if roadNetworkGeneration == generation { roadNetworkTask = nil } }
            let network = try? await IndoorRoadNetwork.fetch(around: p, radius: radius)
            guard !Task.isCancelled, roadNetworkGeneration == generation else { return }
            if let network { localRoadNetwork = network }
            if fullscreen, let live = riderPosition ?? current { tryPendingRoadTurn(at: live) }
        }
    }

    private func signalTurn(_ direction: Double, wide: Bool = false) {
        guard mode != .video, fullscreen else { return }
        cancelDetourSelection()
        // Y is a new explicit decision to skip a planned turn. It can replace
        // a pending branch; the actual current coordinate is never changed.
        if direction == 0 { turnCompletionIndex = nil }
        else if turnCompletionIndex != nil { return }
        pendingTurn = direction == 0 ? 0 : (pendingTurn == direction && wantsWideTurn == wide ? nil : direction)
        lastJunctionCheck = .distantPast
        wantsWideTurn = wide
        turnReferenceHeading = pendingTurn == nil ? nil : heading
        blinkDirection = pendingTurn ?? 0
        blinkUntil = pendingTurn == nil ? .distantPast : Date().addingTimeInterval(2)
        if let p = riderPosition ?? current {
            refreshRoadNetwork(at: p)
            tryPendingRoadTurn(at: p)
        }
    }

    private func tryPendingRoadTurn(at rider: CLLocationCoordinate2D) {
        guard let side = pendingTurn, turnCompletionIndex == nil,
              !routing, let network = localRoadNetwork,
              meterDistance(network.center, rider) < network.coverageRadius - 100,
              index + 1 < points.count else { return }
        let now = Date()
        guard now.timeIntervalSince(lastJunctionCheck) >= 0.5 else { return }
        lastJunctionCheck = now
        // Search only along the current *future* road. The branch must be
        // connected at an actual OSM junction, never a screen-space crossing.
        var future = [rider]
        var total = 0.0
        for q in points.dropFirst(index + 1) {
            if let last = future.last { total += meterDistance(last, q) }
            future.append(q)
            if total >= 300 { break }
        }
        guard let branch = network.nextBranch(on: future, side: side,
                maximumAhead: 260, branchLength: wantsWideTurn ? 340 : 160),
              branch.coordinates.count > 1 else { return }
        let initialDestination = continuationDestination ??
            ((guided || mode == .route) ? (originalGuidedPath.last ?? points.last) : nil)
        // Retain every original vertex up to the chosen junction. Then
        // append the road graph geometry, which determines actual movement.
        var path = [rider]
        var traveled = 0.0
        for (start, end) in zip(future, future.dropFirst()) {
            let segment = meterDistance(start, end)
            if traveled + segment >= branch.distanceAhead { break }
            path.append(end)
            traveled += segment
        }
        if let last = path.last, meterDistance(last, branch.junction) > 0.3 {
            path.append(branch.junction)
        }
        let turnIndex = path.count
        path.append(contentsOf: branch.coordinates.dropFirst())
        guard path.count > turnIndex else { return }
        let wide = wantsWideTurn
        continuationTask?.cancel()
        continuationTask = nil
        continuationGeneration = UUID()
        continuationDestination = initialDestination
        continuationSide = side
        continuationWide = wide
        continuationPending = initialDestination != nil
        lastContinuationAttempt = .distantPast
        points = path
        index = 0; carry = 0
        turnCompletionIndex = turnIndex
        traveledLine = []; lastLineIndex = -1
        resetRoutePanoramas(base: accumulated)
        if let endpoint = path.last, let destination = initialDestination {
            prepareRoadContinuation(from: endpoint, to: destination)
        }
    }

    // Only the simulated route is rerouted. The actual choice to turn has
    // already been made on the local street graph; no modal confirmation.
    private func prepareRoadContinuation(from endpoint: CLLocationCoordinate2D,
                                         to destination: CLLocationCoordinate2D) {
        guard continuationTask == nil, continuationPending, points.count > 1 else { return }
        let now = Date()
        guard now.timeIntervalSince(lastContinuationAttempt) >= 8 else { return }
        lastContinuationAttempt = now
        let generation = continuationGeneration
        let routeAtRequest = points
        let exitHeading = bearing(routeAtRequest[routeAtRequest.count - 2], endpoint)
        let forbidden = Array(detourHistory.suffix(6000)) + sampledRoad(routeAtRequest)
        let side = continuationSide
        let wide = continuationWide
        let remainingDistance = meterDistance(endpoint, destination)
        continuationTask = Task { @MainActor in
            defer { if continuationGeneration == generation { continuationTask = nil } }
            var stopLists: [[CLLocationCoordinate2D]] = []
            let goalBearing = bearing(endpoint, destination)
            if remainingDistance > 400, abs(side) > 1 {
                let middle = projected(endpoint, meters: remainingDistance * 0.5, bearing: goalBearing)
                let offset = min(3000, max(180, remainingDistance * (wide ? 0.22 : 0.08)))
                for factor in [1.0, 0.55] {
                    stopLists.append([endpoint, projected(middle, meters: offset * factor,
                                                          bearing: goalBearing + side), destination])
                }
            }
            if !wide { stopLists.insert([endpoint, destination], at: 0) }
            else { stopLists.append([endpoint, destination]) }
            // Try the existing Valhalla provider with a hidden waypoint, then
            // Apple's regular bicycle routing if OSM is unavailable.
            for stops in stopLists {
                guard !Task.isCancelled, continuationGeneration == generation else { return }
                var alternatives: [[CLLocationCoordinate2D]] = []
                if let provider = try? ValhallaRouteProvider(endpointString: localValhallaEndpoint),
                   let plans = try? await provider.routes(
                    stops: stops.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) },
                    destinationName: "Ziel", profile: BicycleRoutingProfile(rawValue: localRoutingProfile) ?? .balanced,
                    bikeKind: nil, alternateCount: stops.count == 2 ? 2 : 0
                   ) {
                    alternatives = plans.map { plan in
                        plan.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                    }
                }
                guard !Task.isCancelled, continuationGeneration == generation else { return }
                func isValid(_ road: [CLLocationCoordinate2D]) -> Bool {
                    guard let first = road.first, let last = road.last,
                          road.count > 1, meterDistance(first, endpoint) <= 25,
                          meterDistance(last, destination) <= 35 else { return false }
                    return detourIsForward([endpoint] + road, initialHeading: exitHeading, forbidden: forbidden)
                }
                var accepted = alternatives.first(where: isValid)
                if accepted == nil {
                    var apple: [CLLocationCoordinate2D] = []
                    var valid = true
                    for (start, end) in zip(stops, stops.dropFirst()) {
                        guard !Task.isCancelled, continuationGeneration == generation else { return }
                        guard let leg = try? await cyclingPath(from: start, to: end),
                              let first = leg.first, let last = leg.last,
                              meterDistance(start, first) <= 25, meterDistance(last, end) <= 35 else {
                            valid = false; break
                        }
                        if apple.isEmpty { apple = leg }
                        else { apple.append(contentsOf: leg) }
                    }
                    if valid, isValid(apple) { accepted = apple }
                }
                guard !Task.isCancelled, continuationGeneration == generation else { return }
                if let accepted {
                    var joined = points
                    // Preserve current index, carry and traveled distance.
                    for q in accepted {
                        if let last = joined.last, meterDistance(last, q) < 0.3 { continue }
                        joined.append(q)
                    }
                    points = joined
                    continuationPending = false
                    resetRoutePanoramas(base: routeBaseMeters)
                    message = ""
                    return
                }
            }
            // Do not force a U-turn when no provider finds a safe forward route.
            message = "Weiterfahrt zum Ziel wird erneut gesucht"
        }
    }

    private func changeRideSpeed(by delta: Double) {
        if demo {
            demoSpeed = max(0, demoSpeed + delta)
        } else {
            // FTMS speed is measured, not commanded. Only the virtual world
            // playback multiplier is adjusted; no resistance command is sent.
            trainerSpeedFactor = min(2, max(0.5, trainerSpeedFactor + delta / 50))
        }
    }

    private func changeDetourScale(larger: Bool) {
        guard detourSide != nil else { return }
        detourScale = min(4, max(0.5, detourScale * (larger ? 1.5 : 1 / 1.5)))
        if let p = riderPosition ?? current { extendGuidedDetour(from: p) }
    }

    private func pressDemo(_ key: DemoKey) {
        switch key {
        case .left: signalTurn(-90)
        case .right: signalTurn(90)
        case .minus:
            if detourSide != nil { cancelDetourSelection() }
            else { changeRideSpeed(by: -5) }
            return
        case .plus:
            if detourSide != nil {
                if !detourLoading, detourChoices.indices.contains(detourSelection) { confirmDetourSelection() }
            } else { changeRideSpeed(by: 5) }
            return
        case .zoomIn: chaseDistance = max(12, chaseDistance * 0.8)
        case .zoomOut: chaseDistance = min(1500, chaseDistance * 1.25)
        }
        if let p = riderPosition ?? current { updateCamera(p) }
    }
    private func demoKey(_ key: DemoKey, symbol: String, color: Color = .orange, label: String) -> some View {
        Button { pressDemo(key) } label: {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 46, height: 46)
                .modifier(RideGlassControl())
        }
        .buttonStyle(RideHapticPlainButtonStyle())
        .accessibilityLabel(label)
    }

    private func toggleRidePlayback() {
        running.toggle()
        if !running { player?.pause() }
    }

    private var speedPauseControl: some View {
        Text(String(format: "%.0f km/h", speed))
            .font(.title.bold().monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                if speedDragOrigin != nil || !running {
                    Capsule()
                        .fill(Color.white.opacity(speedDragOrigin != nil ? 0.13 : 0.04))
                        .modifier(RideClearGlass(shape: Capsule()))
                }
            }
            .offset(x: speedDragOffset)
            .scaleEffect(speedDragOrigin == nil ? 1 : 0.97)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { event in
                    if speedDragOrigin == nil {
                        speedDragOrigin = demo ? demoSpeed : trainerSpeedFactor
                        speedDragMoved = false
                        speedDragHapticValue = Int(speed.rounded())
                        RideHaptics.tap()
                    }
                    if abs(event.translation.width) > 5 || abs(event.translation.height) > 10 {
                        speedDragMoved = true
                    }
                    guard speedDragMoved, let origin = speedDragOrigin else { return }
                    speedDragOffset = min(22, max(-22, event.translation.width * 0.22))
                    if demo {
                        demoSpeed = max(0, origin + Double(event.translation.width) / 4)
                    } else {
                        trainerSpeedFactor = min(2, max(0.5, origin + Double(event.translation.width) / 200))
                    }
                    let next = Int(speed.rounded())
                    if let previous = speedDragHapticValue, next != previous {
                        RideHaptics.speedStep(increasing: next > previous)
                    }
                    speedDragHapticValue = next
                }
                .onEnded { _ in
                    if !speedDragMoved { toggleRidePlayback() }
                    speedDragOrigin = nil
                    speedDragMoved = false
                    speedDragHapticValue = nil
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.72)) {
                        speedDragOffset = 0
                    }
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Geschwindigkeit, Pause und Weiter")
            .accessibilityValue(String(format: "%.0f km/h, %@", speed, running ? "Fahrt läuft" : "Pausiert"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { RideHaptics.tap(); toggleRidePlayback() }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: changeRideSpeed(by: 5); RideHaptics.speedStep(increasing: true)
                case .decrement: changeRideSpeed(by: -5); RideHaptics.speedStep(increasing: false)
                @unknown default: break
                }
            }
    }

    private var demoControls: some View {
        VStack(spacing: 4) {
            HStack(spacing: 7) {
                demoKey(.minus, symbol: "minus", label: "Langsamer")
                demoKey(.plus, symbol: "plus", label: "Schneller")
            }
            ZStack {
                demoKey(.zoomIn, symbol: "chevron.up", label: "Hineinzoomen")
                    .offset(y: -32)
                demoKey(.left, symbol: "chevron.left", label: "Links")
                    .offset(x: -32)
                demoKey(.right, symbol: "chevron.right", label: "Rechts")
                    .offset(x: 32)
                demoKey(.zoomOut, symbol: "chevron.down", label: "Herauszoomen")
                    .offset(y: 32)
            }
            .frame(width: 110, height: 110)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
    private func resetPanoramaBuffer() {
        panoramaGeneration = UUID()
        panoramaTask?.cancel()
        preloadTask?.cancel()
        panoramaTask = nil
        preloadTask = nil
        panoramaCache.removeAll()
        unavailableSlots.removeAll()
        lastPresentedSlot = nil
        panoramaImage = nil
        previousPanorama = nil
    }
    private func resetRoutePanoramas(base: Double) {
        resetPanoramaBuffer()
        routeBaseMeters = base
        currentSlot = 0
        routeDistances = []
        var total = 0.0
        for i in points.indices {
            if i > 0 {
                let a = points[i - 1], b = points[i]
                total += CLLocation(latitude: a.latitude, longitude: a.longitude)
                    .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
            }
            routeDistances.append(total)
        }
        rebuildTerrainRoute()
    }
    private func coordinateAtDistance(_ distance: Double) -> CLLocationCoordinate2D? {
        guard points.count == routeDistances.count, let total = routeDistances.last,
              distance >= 0, distance <= total else { return nil }
        var low = 0, high = routeDistances.count - 1
        while low < high {
            let mid = low + (high - low) / 2
            if routeDistances[mid] < distance { low = mid + 1 } else { high = mid }
        }
        let end = low
        if end == 0 { return points.first }
        let start = end - 1
        let span = routeDistances[end] - routeDistances[start]
        let t = span > 0 ? (distance - routeDistances[start]) / span : 0
        let a = points[start], b = points[end]
        return CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                      longitude: a.longitude + (b.longitude - a.longitude) * t)
    }
    private func requestPanorama(_ p: CLLocationCoordinate2D) {
        guard mode != .video, fullscreen || running,
              visualMode == .automatic || visualMode == .panorama else { return }
        let slot = max(0, Int((accumulated - routeBaseMeters) / panoramaSpacing))
        currentSlot = slot
        panoramaCache = panoramaCache.filter { $0.key >= slot && $0.key <= slot + panoramaHorizon }
        unavailableSlots = unavailableSlots.filter { $0 >= slot && $0 <= slot + panoramaHorizon }
        if let image = panoramaCache[slot], lastPresentedSlot != slot {
            presentPanorama(image, slot: slot)
        } else if unavailableSlots.contains(slot), visualMode == .automatic {
            panoramaImage = nil
            previousPanorama = nil
        }
        let generation = panoramaGeneration
        // Current image has priority; at most one current request plus one sequential preloader.
        if panoramaCache[slot] == nil, !unavailableSlots.contains(slot), panoramaTask == nil {
            panoramaTask = Task { @MainActor in
                let image = await loadPanorama(coordinateAtDistance(Double(slot) * panoramaSpacing) ?? p)
                guard !Task.isCancelled, panoramaGeneration == generation else { return }
                panoramaTask = nil
                guard slot >= currentSlot, slot <= currentSlot + panoramaHorizon else { return }
                if let image {
                    panoramaCache[slot] = image
                    if slot == currentSlot { presentPanorama(image, slot: slot) }
                } else {
                    unavailableSlots.insert(slot)
                    if slot == currentSlot && visualMode == .automatic {
                        panoramaImage = nil
                        previousPanorama = nil
                    }
                }
            }
        }
        guard preloadTask == nil else { return }
        preloadTask = Task { @MainActor in
            defer { if panoramaGeneration == generation { preloadTask = nil } }
            for next in (slot + 1)...(slot + panoramaHorizon) {
                guard !Task.isCancelled, panoramaGeneration == generation else { return }
                guard next > currentSlot, next <= currentSlot + panoramaHorizon,
                      panoramaCache[next] == nil, !unavailableSlots.contains(next),
                      let coordinate = coordinateAtDistance(Double(next) * panoramaSpacing) else { continue }
                let image = await loadPanorama(coordinate)
                guard !Task.isCancelled, panoramaGeneration == generation else { return }
                if next >= currentSlot, next <= currentSlot + panoramaHorizon {
                    if let image {
                        panoramaCache[next] = image
                        if next == currentSlot { presentPanorama(image, slot: next) }
                    } else { unavailableSlots.insert(next) }
                }
                // Yield between requests rather than flooding the Apple service.
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
    }
    private func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let delta = (b.longitude - a.longitude) * .pi / 180
        return (atan2(sin(delta) * cos(lat2), cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(delta)) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
    private var current: CLLocationCoordinate2D? {
        points.indices.contains(index) ? points[index] : freeCoordinate
    }
    private func updateCamera(_ p: CLLocationCoordinate2D) {
        riderPosition = p
        if running && (mode == .route || guided) {
            if let last = detourHistory.last {
                if meterDistance(last, p) >= 5 { detourHistory.append(p) }
            } else { detourHistory.append(p) }
            if !originalGuidedPath.isEmpty {
                let upper = min(originalGuidedPath.count - 1, originalProgressIndex + 120)
                if originalProgressIndex <= upper,
                   let nearest = (originalProgressIndex...upper).min(by: { meterDistance(originalGuidedPath[$0], p) < meterDistance(originalGuidedPath[$1], p) }),
                   meterDistance(originalGuidedPath[nearest], p) < 15 { originalProgressIndex = nearest }
            }
        }
        if mode == .free, running {
            if let last = riddenHUD.last {
                if CLLocation(latitude: last.latitude, longitude: last.longitude).distance(from: CLLocation(latitude: p.latitude, longitude: p.longitude)) >= 3 { riddenHUD.append(p) }
            } else { riddenHUD.append(p) }
            if riddenHUD.count > 300 { riddenHUD.removeFirst(riddenHUD.count - 300) }
        }
        let now = Date()
        let dt = min(0.15, max(1.0 / 120, now.timeIntervalSince(cameraLastUpdate ?? now)))
        cameraLastUpdate = now
        let along = (routeDistances.indices.contains(index) ? routeDistances[index] : 0) + carry
        let total = routeDistances.last ?? along
        // Spatially average the road around the rider, then apply temporal
        // damping. No camera rotation follows a single noisy GPX segment.
        let velocity = running ? max(0, speed / 3.6) : 0
        let behind = max(14, min(45, velocity * 1.1))
        let aheadDistance = max(55, min(135, 45 + velocity * 3.0))
        let rear = coordinateAtDistance(max(0, along - behind)) ?? p
        let ahead = coordinateAtDistance(min(total, along + aheadDistance)) ?? p
        let near = coordinateAtDistance(min(total, along + 18)) ?? p
        let localDirection = meterDistance(p, near) > 2 ? bearing(p, near) : heading

        func angleDelta(_ a: Double, _ b: Double) -> Double {
            (b - a + 540).truncatingRemainder(dividingBy: 360) - 180
        }
        // A longer chord lets the camera glide across small bends.
        let desired = meterDistance(rear, ahead) > 8 ? bearing(rear, ahead) : (cameraHeading ?? localDirection)
        let previous = cameraHeading ?? desired
        let error = angleDelta(previous, desired)
        let damping = 1 - exp(-dt / 1.05)
        let maxRotation = 32.0 * dt
        let change = abs(error) < 1.2 ? 0 : min(maxRotation, max(-maxRotation, error * damping))
        let smooth = (previous + change + 360).truncatingRemainder(dividingBy: 360)
        cameraHeading = smooth

        let curvature = abs(angleDelta(localDirection, desired))
        let minimumDistance = 70.0 + min(45.0, curvature * 0.5)
        let requestedDistance = max(minimumDistance, chaseDistance * 4)
        smoothedZoom += (requestedDistance - smoothedZoom) * (1 - exp(-dt / 0.85))

        // Smooth a camera rail independently of the actual rider. A small
        // forward lead compensates for the translation filter's delay.
        let lead = min(18, velocity * 0.55)
        let span = max(9, min(26, velocity * 0.8 + 8))
        let sampleOffsets = [-span, -span * 0.5, 0, span * 0.5, span]
        let weights = [1.0, 2.0, 3.0, 2.0, 1.0]
        var east = 0.0, north = 0.0, weightSum = 0.0
        let longitudeScale = 111_320 * max(0.01, cos(p.latitude * .pi / 180))
        for (offset, weight) in zip(sampleOffsets, weights) {
            if let q = coordinateAtDistance(max(0, min(total, along + lead + offset))) {
                let longitudeDelta = (q.longitude - p.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
                east += longitudeDelta * longitudeScale * weight
                north += (q.latitude - p.latitude) * 111_320 * weight
                weightSum += weight
            }
        }
        if weightSum > 0 { east /= weightSum; north /= weightSum }
        let target = CLLocationCoordinate2D(latitude: p.latitude + north / 111_320,
            longitude: (p.longitude + east / longitudeScale + 540).truncatingRemainder(dividingBy: 360) - 180)
        let oldCenter = smoothedCameraCenter ?? target
        let positionAlpha = 1 - exp(-dt / 0.65)
        let longitudeDelta = (target.longitude - oldCenter.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
        var center = CLLocationCoordinate2D(
            latitude: oldCenter.latitude + (target.latitude - oldCenter.latitude) * positionAlpha,
            longitude: (oldCenter.longitude + longitudeDelta * positionAlpha + 540).truncatingRemainder(dividingBy: 360) - 180
        )
        // Soft geographic guard. The native map additionally measures the
        // actual projected screen position against the 25%/75% boundaries.
        let offset = meterDistance(p, center)
        let maxOffset = max(5, smoothedZoom * 0.16)
        if offset > maxOffset {
            center = projected(p, meters: maxOffset, bearing: bearing(p, center))
        }
        smoothedCameraCenter = center
        // Pitch is fixed inside IndoorFlightMap; no input changes it.
        flightCamera = IndoorFlightPose(center: center, distance: smoothedZoom, heading: smooth)
    }
    private func projected(_ p: CLLocationCoordinate2D, meters: Double, bearing: Double) -> CLLocationCoordinate2D {
        let angle = bearing * .pi / 180
        return CLLocationCoordinate2D(latitude: p.latitude + meters * cos(angle) / 111320,
            longitude: p.longitude + meters * sin(angle) / (111320 * max(0.01, cos(p.latitude * .pi / 180))))
    }
    @MainActor private func loadPanorama(_ p: CLLocationCoordinate2D) async -> UIImage? {
        let request = MKLookAroundSceneRequest(coordinate: p)
        guard let next = try? await request.scene, !Task.isCancelled else { return nil }
        let options = MKLookAroundSnapshotter.Options()
        options.size = CGSize(width: 1280, height: 720)
        guard let snapshot = try? await MKLookAroundSnapshotter(scene: next, options: options).snapshot,
              !Task.isCancelled else { return nil }
        return snapshot.image
    }
    private func presentPanorama(_ image: UIImage, slot: Int) {
        guard lastPresentedSlot != slot else { return }
        lastPresentedSlot = slot
        if let old = panoramaImage {
            previousPanorama = old
            panoramaBlend = 0
            panoramaZoom = 1
            panoramaImage = image
            withAnimation(.easeInOut(duration: 0.35)) {
                panoramaZoom = 1.18
                panoramaBlend = 1
            }
        } else {
            panoramaImage = image
            panoramaBlend = 1
        }
    }
    private func searchCoordinate(_ text: String, completion: MKLocalSearchCompletion?) async throws -> CLLocationCoordinate2D {
        let request = completion.map { MKLocalSearch.Request(completion: $0) } ?? MKLocalSearch.Request()
        if completion == nil { request.naturalLanguageQuery = text }
        let result = try await MKLocalSearch(request: request).start()
        guard let coordinate = result.mapItems.first?.placemark.coordinate else { throw URLError(.resourceUnavailable) }
        return coordinate
    }
    private func fetchNativeCyclingLine(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) async throws -> NativeDirectionsLine {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: start))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: end))
        if #available(iOS 26.0, *) {
            request.transportType = MKDirectionsTransportType(rawValue: 8)
        } else {
            throw URLError(.unsupportedURL)
        }
        let response = try await MKDirections(request: request).calculate()
        guard let line = response.routes.first?.polyline, line.pointCount > 1 else { throw URLError(.resourceUnavailable) }
        var result = Array(repeating: CLLocationCoordinate2D(), count: line.pointCount)
        line.getCoordinates(&result, range: NSRange(location: 0, length: line.pointCount))
        // Preserve the actual Directions polyline. Copying its lat/lon points
        // into a new MKPolyline discards Apple's terrain-aware route data.
        return NativeDirectionsLine(coordinates: result, polyline: line)
    }

    private func cyclingPath(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) async throws -> [CLLocationCoordinate2D] {
        let native = try await fetchNativeCyclingLine(from: start, to: end)
        nativeDirectionsLines.append(native)
        if nativeDirectionsLines.count > 16 { nativeDirectionsLines.removeFirst(nativeDirectionsLines.count - 16) }
        return native.coordinates
    }
    private func findStart() async {
        guard !routing else { return }
        invalidateRoute()
        routing = true
        message = "Startadresse wird gesucht …"
        defer { routing = false }
        do {
            let p = try await searchCoordinate(query, completion: selectedStart)
            if !guided {
                points = []; routeDistances = []; index = 0; carry = 0; accumulated = 0
                riddenHUD = []; traveledLine = []; freeCoordinate = p; riderPosition = p
                cameraHeading = nil; cameraLastUpdate = nil; smoothedCameraCenter = nil; flightCamera = nil
                pendingTurn = nil; guidedDestination = nil; routeReady = true
                previewCamera = .region(MKCoordinateRegion(center: p, latitudinalMeters: 250, longitudinalMeters: 250))
                updateCamera(p)
                refreshRoadNetwork(at: p, allowBeforeStart: true)
                message = "Startpunkt gefunden. Prüfe die Karte und starte deine freie Fahrt."
                return
            }
            message = "Zieladresse wird gesucht …"
            let target = try await searchCoordinate(destinationQuery, completion: selectedEnd)
            guidedDestination = target
            message = "Fahrradroute wird berechnet …"
            let route = try await cyclingPath(from: p, to: target)
            originalGuidedPath = route; originalProgressIndex = 0; detourHistory = []
            points = route; index = 0; carry = 0; riddenHUD = []; accumulated = 0; cameraHeading = nil; cameraLastUpdate = nil; smoothedCameraCenter = nil; flightCamera = nil; resetRoutePanoramas(base: 0)
            freeCoordinate = route.first; pendingTurn = nil; blinkDirection = 0
            lastPanoramaIndex = -100
            heading = bearing(route[0], route[1])
            updateCamera(route[0]); requestPanorama(route[0])
            fitPreview()
            routeReady = true
            refreshRoadNetwork(at: route[0], allowBeforeStart: true)
            message = "Route berechnet. Du kannst jetzt losfahren."
        } catch { points = []; clearTerrainRoute(); freeCoordinate = nil; riderPosition = nil; routeReady = false; routeError = true; message = "Route nicht verfügbar: " + error.localizedDescription }
    }
    private func fitPreview() {
        guard points.count > 1 else { return }
        let rect = MKPolyline(coordinates: points, count: points.count).boundingMapRect
        previewCamera = .rect(rect.insetBy(dx: -max(rect.width * 0.18, 200), dy: -max(rect.height * 0.18, 200)))
    }
    private func meterDistance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    private func signedHeadingChange(_ a: Double, _ b: Double) -> Double {
        (b - a + 540).truncatingRemainder(dividingBy: 360) - 180
    }

    // Sample road geometry by distance, not by the provider's arbitrary vertex spacing.
    private func sampledRoad(_ path: [CLLocationCoordinate2D], spacing: Double = 10) -> [CLLocationCoordinate2D] {
        guard let first = path.first else { return [] }
        var result = [first]
        for (a, b) in zip(path, path.dropFirst()) {
            let length = meterDistance(a, b)
            let count = max(1, Int(ceil(length / spacing)))
            for n in 1...count {
                let t = Double(n) / Double(count)
                result.append(CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                    longitude: a.longitude + (b.longitude - a.longitude) * t))
            }
        }
        return result
    }

    // Reject retracing, including crossing the same bridge backwards. Allow
    // isolated intersections, but not a run of samples on already ridden road.
    private func detourIsForward(_ path: [CLLocationCoordinate2D], initialHeading: Double,
                                 forbidden: [CLLocationCoordinate2D]) -> Bool {
        let samples = sampledRoad(path)
        guard samples.count > 2 else { return false }
        var lastHeading = initialHeading
        var overlap = 0
        for i in 1..<samples.count {
            let a = samples[i - 1], b = samples[i]
            guard meterDistance(a, b) > 2 else { continue }
            let h = bearing(a, b)
            if abs(signedHeadingChange(lastHeading, h)) > 145 { return false }
            lastHeading = h
            if i > 2 && forbidden.contains(where: { meterDistance($0, b) < 13 }) {
                overlap += 1
                if overlap >= 3 { return false }
            } else { overlap = 0 }
        }
        return true
    }

    // A lateral waypoint ahead of the rider is a real two-leg bicycle route,
    // not a request for Apple's optional alternative-route feature.
    // Validate the onward leg BEFORE offering it, so the intermediate point
    // can never force a dead-end U-turn after confirmation.
    private func forwardWaypointChoices(
        side: Double, scale: Double, reference: [CLLocationCoordinate2D],
        generation: UUID, limit: Int
    ) async -> [DetourChoice] {
        guard limit > 0, let destination = reference.last,
              let rider = riderPosition ?? current,
              reference.count > 2, routeDistances.indices.contains(index),
              let total = routeDistances.last else { return [] }
        let along = min(total, routeDistances[index] + max(0, carry))
        // Preserve the currently travelled road for a short decision window,
        // so the rider can keep moving while network requests are in progress.
        let decisionDistance = min(total, along + max(120, speed / 3.6 * 15))
        guard decisionDistance > along + 20,
              let decisionPoint = coordinateAtDistance(decisionDistance),
              meterDistance(decisionPoint, destination) > 150 else { return [] }
        var prefix = [rider]
        for i in (index + 1)..<routeDistances.count {
            if routeDistances[i] >= decisionDistance { break }
            prefix.append(points[i])
        }
        prefix.append(decisionPoint)
        let next = coordinateAtDistance(min(total, decisionDistance + 20)) ?? decisionPoint
        let travelHeading = meterDistance(decisionPoint, next) > 2 ? bearing(decisionPoint, next) : heading
        let directHeading = bearing(decisionPoint, destination)
        let directDistance = meterDistance(decisionPoint, destination)
        let midpoint = projected(decisionPoint, meters: directDistance * 0.5, bearing: directHeading)
        let baseline = min(max(directDistance * 0.16 * scale, 180), 3500)
        let forbidden = Array(detourHistory.suffix(6000))
        var results: [DetourChoice] = []

        func length(_ road: [CLLocationCoordinate2D]) -> Double {
            zip(road, road.dropFirst()).reduce(0) { $0 + meterDistance($1.0, $1.1) }
        }

        for multiplier in [1.0, 0.55, 1.6] {
            guard !Task.isCancelled, detourGeneration == generation else { return [] }
            let waypoint = projected(midpoint, meters: baseline * multiplier, bearing: directHeading + side)
            guard CLLocationCoordinate2DIsValid(waypoint),
                  let raw = try? await cyclingPath(from: decisionPoint, to: waypoint),
                  raw.count > 1, meterDistance(decisionPoint, raw[0]) < 30,
                  let via = raw.last, meterDistance(via, waypoint) < max(100, baseline * 0.5) else { continue }
            let first = [decisionPoint] + raw
            guard detourIsForward(first, initialHeading: travelHeading, forbidden: forbidden) else { continue }
            // Find the actual first departure toward the requested side, not
            // merely a point geographically right/left of the final destination.
            let samples = sampledRoad(first, spacing: 10)
            var departure: CLLocationCoordinate2D?
            for q in samples.dropFirst() where meterDistance(decisionPoint, q) >= 25 {
                let angle = signedHeadingChange(travelHeading, bearing(decisionPoint, q))
                if abs(angle) >= 145 || (side * angle < 0 && abs(angle) > 65) { break }
                if side * angle > 0 && abs(angle) >= 30 && abs(angle) <= 135 {
                    departure = q
                    break
                }
                if meterDistance(decisionPoint, q) > max(900, min(2500, directDistance * 0.4)) { break }
            }
            guard let departure else { continue }
            let exitHeading = bearing(first[first.count - 2], via)
            guard !Task.isCancelled, detourGeneration == generation,
                  let tail = try? await cyclingPath(from: via, to: destination),
                  tail.count > 1, meterDistance(via, tail[0]) < 30,
                  let finish = tail.last, meterDistance(finish, destination) < 30,
                  detourIsForward([via] + tail, initialHeading: exitHeading,
                                  forbidden: forbidden + sampledRoad(first)) else { continue }
            guard !Task.isCancelled, detourGeneration == generation else { return [] }
            // Both legs are already road-routed; passing the hidden waypoint
            // seamlessly continues toward the unchanged original destination.
            var combined = prefix + Array(raw.dropFirst()) + Array(tail.dropFirst())
            if let last = combined.last, meterDistance(last, destination) > 0.5 { combined.append(destination) }
            let remainingOriginal = max(0, total - along)
            let extra = length(combined) - remainingOriginal
            guard !results.contains(where: { abs($0.extra - extra) < 100 &&
                meterDistance($0.turn, departure) < 70 }) else { continue }
            results.append(DetourChoice(path: combined, turn: departure,
                                        rejoin: reference.count - 1, extra: extra))
            if results.count >= limit { break }
        }
        return results.sorted { $0.extra < $1.extra }
    }

    private func extendGuidedDetour(from p: CLLocationCoordinate2D) {
        guard let desired = detourSide else { return }
        detourTask?.cancel()
        let generation = UUID()
        detourGeneration = generation
        detourChoices = []; detourSelection = 0; detourLoading = true
        let scale = detourScale
        let reference = originalGuidedPath.isEmpty ? points : originalGuidedPath
        guard reference.count > 2 else { detourLoading = false; return }
        let startIndex = min(originalProgressIndex, reference.count - 1)
        let initialHeading = heading
        let alreadyRidden = Array(detourHistory.suffix(6000))
        detourTask = Task {
            defer { if detourGeneration == generation { detourLoading = false } }
            var candidates: [DetourChoice] = []
            func length(_ road: [CLLocationCoordinate2D]) -> Double {
                zip(road, road.dropFirst()).reduce(0) { $0 + meterDistance($1.0, $1.1) }
            }
            // First take the requested side; then search only downstream
            // rejoin points, favouring a wide forward loop.
            var rejoinIndices: [Int] = []
            var distance = 0.0
            let thresholds = [500.0, 1000, 1800, 3000, 5000].map { $0 * scale }
            var threshold = 0
            if startIndex + 1 < reference.count {
                for i in (startIndex + 1)..<reference.count {
                    distance += meterDistance(reference[i - 1], reference[i])
                    if threshold < thresholds.count && distance >= thresholds[threshold] {
                        rejoinIndices.append(i); threshold += 1
                    }
                }
            }
            if distance >= 250 && rejoinIndices.last != reference.count - 1 {
                rejoinIndices.append(reference.count - 1)
            }
            // Try the forward-offset waypoint first: a probe directly sideways
            // often lands on a building, river or inaccessible road.
            let waypointOptions = await forwardWaypointChoices(
                side: desired, scale: scale, reference: reference, generation: generation, limit: 3
            )
            guard !Task.isCancelled, detourGeneration == generation else { return }
            candidates = waypointOptions
            if !candidates.isEmpty {
                detourChoices = candidates
                detourSelection = 0
                return
            }
            for sideDistance in [350.0, 700.0, 1200.0].map({ $0 * scale }) {
                guard !Task.isCancelled, detourGeneration == generation else { return }
                let probe = projected(p, meters: sideDistance, bearing: initialHeading + desired)
                guard let raw = try? await cyclingPath(from: p, to: probe), raw.count > 1,
                      meterDistance(p, raw[0]) < 30 else { continue }
                let first = [p] + raw
                let samples = sampledRoad(first)
                var turnAt: CLLocationCoordinate2D?
                for q in samples.dropFirst() where meterDistance(p, q) >= 20 {
                    let change = signedHeadingChange(initialHeading, bearing(p, q))
                    if desired * change > 0 && abs(change) >= 35 && abs(change) <= 135 {
                        turnAt = q; break
                    }
                    if abs(change) > 145 || (desired * change < 0 && abs(change) > 50) { break }
                }
                guard let turnAt, detourIsForward(first, initialHeading: initialHeading, forbidden: alreadyRidden),
                      let end = first.last, first.count >= 2 else { continue }
                let exitHeading = bearing(first[first.count - 2], end)
                let forbidden = alreadyRidden + sampledRoad(first)
                for targetIndex in rejoinIndices {
                    guard !Task.isCancelled, detourGeneration == generation else { return }
                    guard let tail = try? await cyclingPath(from: end, to: reference[targetIndex]),
                          tail.count > 1, meterDistance(end, tail[0]) < 30,
                          meterDistance(tail[tail.count - 1], reference[targetIndex]) < 30,
                          detourIsForward([end] + tail, initialHeading: exitHeading, forbidden: forbidden) else { continue }
                    guard !Task.isCancelled, detourGeneration == generation else { return }
                    let connector = first + Array(tail.dropFirst())
                    let extra = length(connector) - length(Array(reference[startIndex...targetIndex]))
                    guard !candidates.contains(where: { abs($0.extra - extra) < 80 && $0.rejoin == targetIndex }) else { continue }
                    candidates.append(DetourChoice(path: connector, turn: turnAt, rejoin: targetIndex, extra: extra))
                    candidates.sort { $0.extra < $1.extra }
                    detourChoices = Array(candidates.prefix(3))
                    detourSelection = min(detourSelection, detourChoices.count - 1)
                    if candidates.count >= 3 { return }
                }
            }
            // Retry from the latest position if the rider has moved while
            // the first set of requests was being evaluated.
            if candidates.isEmpty, let live = riderPosition, meterDistance(live, p) > 50,
               !Task.isCancelled, detourGeneration == generation {
                let refreshed = await forwardWaypointChoices(
                    side: desired, scale: scale, reference: reference, generation: generation, limit: 3
                )
                guard !Task.isCancelled, detourGeneration == generation else { return }
                detourChoices = refreshed
                candidates = refreshed
            }
            // Never replace a failed detour with a U-turn or the old road.
            if candidates.isEmpty && detourGeneration == generation { message = "Keine vorwärts führende Umfahrung gefunden" }
        }
    }

    private func cancelDetourSelection() {
        detourGeneration = UUID(); detourTask?.cancel(); detourTask = nil
        detourSide = nil; detourChoices = []; detourSelection = 0; detourLoading = false
    }

    private func confirmDetourSelection() {
        guard detourChoices.indices.contains(detourSelection), let p = riderPosition ?? current,
              let side = detourSide else { return }
        let choice = detourChoices[detourSelection]
        let reference = originalGuidedPath.isEmpty ? points : originalGuidedPath
        guard reference.indices.contains(choice.rejoin), choice.rejoin > originalProgressIndex else {
            extendGuidedDetour(from: p); return
        }
        let sampled = sampledRoad(choice.path, spacing: 5)
        guard let nearest = sampled.indices.min(by: { meterDistance(sampled[$0], p) < meterDistance(sampled[$1], p) }),
              meterDistance(sampled[nearest], p) <= 15,
              nearest + 1 < sampled.count else {
            extendGuidedDetour(from: p); return
        }
        let remaining = [p] + Array(sampled.dropFirst(nearest + 1))
        guard detourIsForward(remaining, initialHeading: heading, forbidden: Array(detourHistory.suffix(6000))) else {
            extendGuidedDetour(from: p); return
        }
        let combined = remaining + Array(reference.dropFirst(choice.rejoin))
        guard let completion = remaining.indices.min(by: { meterDistance(remaining[$0], choice.turn) < meterDistance(remaining[$1], choice.turn) }),
              completion > 0 else { extendGuidedDetour(from: p); return }
        points = combined; index = 0; carry = 0
        pendingTurn = side; blinkDirection = side; turnCompletionIndex = completion
        traveledLine = []; lastLineIndex = -1
        resetRoutePanoramas(base: accumulated)
        cancelDetourSelection()
        message = "Umfahrung übernommen"
    }

    private func extendRoad(from p: CLLocationCoordinate2D) {
        guard !routing else { return }
        routing = true
        let desired = pendingTurn
        let initialHeading = heading
        let direction = heading + (desired ?? 0)
        let destination = guided ? guidedDestination : nil
        routeTask = Task {
            defer { routing = false }
            do {
                // MapKit has no public road-network adjacency API. Use a hidden
                // short connector only after ride start, never as a free-ride itinerary.
                let probe = projected(p, meters: desired == nil ? 250 : 70, bearing: direction)
                var route = try await cyclingPath(from: p, to: probe)
                guard !Task.isCancelled, route.count > 1 else { return }
                if !guided {
                    // Only use a local road connector. Reject reversals and clip
                    // the geometry before a second significant heading change.
                    func delta(_ a: Double, _ b: Double) -> Double {
                        (b - a + 540).truncatingRemainder(dividingBy: 360) - 180
                    }
                    var clipped = [route[0]]
                    var reference = initialHeading
                    var turnFound = false
                    var completion: Int?
                    for q in route.dropFirst() {
                        guard let last = clipped.last else { break }
                        let distance = CLLocation(latitude: last.latitude, longitude: last.longitude)
                            .distance(from: CLLocation(latitude: q.latitude, longitude: q.longitude))
                        if distance < 3 { continue }
                        let h = bearing(last, q)
                        let change = delta(reference, h)
                        if abs(change) > 50 {
                            guard let desired, !turnFound, desired * change > 0, abs(change) < 145 else { break }
                            turnFound = true
                            reference = h
                            completion = clipped.count
                        }
                        clipped.append(q)
                    }
                    guard clipped.count > 1 else {
                        message = "Keine gerade Weiterfahrt gefunden"
                        if points.isEmpty || index + 1 >= points.count { running = false }
                        return
                    }
                    route = clipped
                    turnCompletionIndex = completion
                    if desired != nil && !turnFound {
                        message = "Blinker aktiv – nächste passende Abbiegung"
                    }
                }
                if let destination, let end = route.last {
                    let tail = try await cyclingPath(from: end, to: destination)
                    guard !Task.isCancelled else { return }
                    route.append(contentsOf: tail.dropFirst())
                }
                // Do not teleport to a new route's snapped start.
                if let first = route.first,
                   CLLocation(latitude: p.latitude, longitude: p.longitude).distance(from: CLLocation(latitude: first.latitude, longitude: first.longitude)) < 30 {
                    route.insert(p, at: 0)
                    if let completion = turnCompletionIndex { turnCompletionIndex = completion + 1 }
                }
                points = route; index = 0; carry = 0; resetRoutePanoramas(base: accumulated)
                traveledLine = []; lastLineIndex = -1; roadOptions = []
                if guided, desired != nil { pendingTurn = nil; blinkDirection = 0; blinkUntil = .distantPast }
                if guided { message = "Route zum Ziel neu berechnet" }
                else if pendingTurn == nil { message = "" }
            } catch {
                if guided { pendingTurn = nil; blinkDirection = 0; blinkUntil = .distantPast }
                if points.isEmpty || index + 1 >= points.count { running = false }
                message = "Keine passende Weiterfahrt verfügbar"
            }
        }
    }
    @State private var carry = 0.0
    private func advance(now: Date) {
        let dt = min(0.25, max(0, now.timeIntervalSince(lastTick ?? now)))
        lastTick = now
        if fullscreen, mode != .video, let rider = riderPosition ?? current {
            refreshRoadNetwork(at: rider)
            tryPendingRoadTurn(at: rider)
            requestTerrainMatch()
        }
        if fullscreen, continuationPending, let endpoint = points.last, let destination = continuationDestination {
            prepareRoadContinuation(from: endpoint, to: destination)
            if index + 1 >= points.count { return }
        }
        guard running, !routing, speed > 0 else {
            if player?.rate != 0 { player?.pause() }
            if fullscreen, mode != .video, let p = riderPosition ?? current { updateCamera(p) }
            return
        }
        let availableDistance = (routeDistances.last ?? 0) - (routeDistances.indices.contains(index) ? routeDistances[index] + carry : 0)
        let step = mode == .video ? speed / 3.6 * dt : min(speed / 3.6 * dt, max(0, availableDistance))
        accumulated += step
        if mode == .video { player?.rate = Float(min(2, max(0.25, speed / 20))) }
        do {
            carry += step
            while index + 1 < points.count {
                let a = points[index], b = points[index + 1]
                let d = CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
                if carry < d { break }
                carry -= d; index += 1
            }
            if let completion = turnCompletionIndex, index >= completion {
                pendingTurn = nil; turnCompletionIndex = nil; turnReferenceHeading = nil
                blinkDirection = 0; blinkUntil = .distantPast; message = ""
            }
            if index != lastLineIndex {
                traveledLine = Array(points.prefix(index + 1).suffix(250))
                lastLineIndex = index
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
                requestPanorama(position)
            }
            if index + 1 >= points.count {
                if continuationPending {
                    // Hold on the last known road point instead of teleporting.
                    carry = 0
                } else if mode == .free && !guided, let p = points.last ?? freeCoordinate {
                    extendRoad(from: p)
                } else {
                    running = false; player?.pause(); message = "Streckenende"
                }
            }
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

private final class IndoorAddressSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var results: [MKLocalSearchCompletion] = []
    @Published var loading = false
    @Published var error: String?
    private let completer = MKLocalSearchCompleter()
    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }
    static func label(_ value: MKLocalSearchCompletion) -> String {
        [value.title, value.subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    func update(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count >= 2 else { clear(); return }
        error = nil
        loading = true
        completer.queryFragment = value
    }
    func clear() {
        completer.cancel()
        results = []
        loading = false
        error = nil
    }
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = completer.results
        loading = false
        error = results.isEmpty ? "Keine passenden Adressen gefunden." : nil
    }
    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        results = []
        loading = false
        self.error = "Adresssuche derzeit nicht verfügbar."
    }
}
