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
    var recordedVideo: RecordedVideoTrainingSelection? = nil
    @State private var initialRouteLoaded = false
    @State private var realVideoCourse: RealVideoDistanceCourse?
    @State private var holdsVideoAccess = false
    @State private var videoSeekInFlight = false
    @State private var videoSeekGeneration = UUID()
    @State private var lastVideoSync = Date.distantPast
    enum VisualMode: String, CaseIterable { case automatic = "Automatisch", aerial3D = "3D-Luftbild", panorama = "Look Around" }
    @State private var visualMode: VisualMode = .aerial3D
    @State private var points: [CLLocationCoordinate2D] = []
    @State private var flightRoute: IndoorFlightRoute?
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
    @StateObject private var positionPicker = CurrentPositionPicker()
    @State private var selectedStartCoordinate: CLLocationCoordinate2D?
    @State private var selectedEndCoordinate: CLLocationCoordinate2D?
    private let currentPositionLabel = "Aktuelle Position"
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
    @State private var roadNetworkError: String?
    @State private var roadNetworkFailures = 0
    @State private var minimapRoads: [[CLLocationCoordinate2D]] = []
    @State private var minimapLastPosition: CLLocationCoordinate2D?
    @State private var lastMinimapRefresh = Date.distantPast
    @State private var lastJunctionCheck = Date.distantPast
    @State private var lastPassedJunction: Int64?
    @State private var activeTurnJunction: Int64?
    @State private var activeTurnDistance: Double?
    private struct PreparedJunctionBranch {
        let coordinates: [CLLocationCoordinate2D]
        let reachesDestination: Bool
    }
    @State private var preparedJunctionID: Int64?
    @State private var preparedJunctionHeading: Double?
    @State private var preparedJunctionBranches: [IndoorTurnDirection: PreparedJunctionBranch] = [:]
    @State private var junctionPreloadTask: Task<Void, Never>?
    @State private var junctionPreloadGeneration = UUID()
    @State private var junctionWarning = false
    @State private var signalPaths: [[CLLocationCoordinate2D]] = []
    @State private var turnCompletionDistance: Double?
    @State private var turnHoldDistance: Double?
    @State private var turnFallbackTask: Task<Void, Never>?
    @State private var turnFallbackGeneration = UUID()
    @State private var lastTurnFallback = Date.distantPast
    @State private var freeRouteGeneration = UUID()
    @State private var lastFreeRouteAttempt = Date.distantPast
    @State private var wantsWideTurn = false
    @State private var continuationTask: Task<Void, Never>?
    @State private var continuationGeneration = UUID()
    @State private var continuationPending = false
    @State private var continuationDestination: CLLocationCoordinate2D?
    @State private var continuationSide = 0.0
    @State private var continuationWide = false
    @State private var lastContinuationAttempt = Date.distantPast
    private struct TurnOption: Identifiable {
        let junction: IndoorRoadNetwork.Junction
        let branch: IndoorRoadNetwork.Branch
        var id: IndoorTurnChoiceID {
            IndoorTurnChoiceID(junction: junction.id, entry: branch.entryNodeID ?? 0)
        }
    }
    private struct BranchRecovery {
        let junctionIndex: Int
        let junction: CLLocationCoordinate2D
        let first: CLLocationCoordinate2D
        let onward: [CLLocationCoordinate2D]
        let junctionID: Int64?
        let onwardReachesGoal: Bool
    }
    private struct RejectedBranch {
        let junction: CLLocationCoordinate2D
        let first: CLLocationCoordinate2D
    }
    @State private var nearbyTurns: [TurnOption] = []
    @State private var selectedTurnID: IndoorTurnChoiceID?
    @State private var straightRequested = false
    @State private var branchRecovery: BranchRecovery?
    @State private var rejectedBranches: [RejectedBranch] = []
    @State private var recoveryUntil: Double?
    @State private var recoveryJunctionID: Int64?
    @State private var lastRecoveryAttempt = Date.distantPast
    @State private var traveledRoadHistory: [CLLocationCoordinate2D] = []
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
    @State private var cameraAngularVelocity = 0.0
    @State private var cameraLastUpdate: Date?
    @State private var smoothedZoom = 112.0
    @State private var lastTick: Date?
    @State private var traveledLine: [CLLocationCoordinate2D] = []
    @State private var lastLineIndex = -1
    private enum DemoKey: Hashable { case left, right, straight, uTurn, minus, plus, zoomIn, zoomOut }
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
    private var canStartRide: Bool {
        current != nil && !routing && !positionPicker.isLocating &&
            (mode != .video || player != nil) && (mode != .free || routeReady)
    }

    private var turnChoiceLabel: String? {
        guard let selectedTurnID,
              let selected = nearbyTurns.first(where: { $0.id == selectedTurnID }) else { return nil }
        let matching = nearbyTurns.filter { $0.branch.direction == selected.branch.direction }
        guard let index = matching.firstIndex(where: { $0.id == selectedTurnID }) else { return nil }
        return "\(index + 1)/\(matching.count) · \(Int(max(0, selected.branch.distanceAhead).rounded())) m"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if mode == .free { addressSetup }
                if points.count > 1 || (mode == .free && freeCoordinate != nil) { routePreview }
                if mode != .video, let p = riderPosition ?? current {
                    roadNetworkStatus(at: p, showCounts: false)
                }
                if let recordedVideo {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("Deine aufgezeichnete Fahrt", systemImage: "video.fill")
                            .font(.headline).foregroundStyle(.orange)
                        Text(recordedVideo.entry.startedAt, format: .dateTime.day().month(.wide).year())
                        if let course = realVideoCourse {
                            Text(String(format: "%.2f km gefilmte Strecke", course.distanceMeters / 1000))
                                .font(.headline.monospacedDigit())
                            Text("Videotempo folgt deinem gefahrenen Tempo.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if routeError && !routing {
                            Button("Erneut laden") { Task { await loadRecordedVideo(recordedVideo) } }
                                .buttonStyle(RideGlassButtonStyle())
                        }
                    }
                } else if mode != .free {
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
                    if let course = realVideoCourse { prepareRealVideoStart(course) }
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
                    .overlay { RideStartBorderPulse(active: canStartRide && !fullscreen) }
                    .disabled(!canStartRide)
            }.padding()
        }.scrollDismissesKeyboard(.interactively)
        .navigationTitle(mode.rawValue)
        .fullScreenCover(isPresented: $fullscreen, onDismiss: {
            running = false
            player?.pause()
        }) { fullscreenRide }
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
                releaseVideoAccess()
                let access = url.startAccessingSecurityScopedResource()
                guard access || FileManager.default.isReadableFile(atPath: url.path) else {
                    throw RideVideoPlaybackControllerError.fileAccessDenied
                }
                holdsVideoAccess = access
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
        .task {
            if let recordedVideo, player == nil && !routing {
                await loadRecordedVideo(recordedVideo)
            }
        }
        .onReceive(tick) { now in advance(now: now) }
        .onReceive(sensors.indoorClickEvents) { button in
            guard fullscreen else { return }
            if mode == .video {
                switch button {
                case .minus: changeRideSpeed(by: -5)
                case .plus: changeRideSpeed(by: 5)
                default: break
                }
                return
            }
            switch button {
            case .left, .z: signalTurn(-90)
            case .right, .a: signalTurn(90)
            case .up: signalTurn(0)
            case .down: manualUTurn()
            case .y: pressDemo(.zoomIn)
            case .b: pressDemo(.zoomOut)
            case .minus: pressDemo(.minus)
            case .plus: pressDemo(.plus)
            }
        }
        .onChange(of: visualMode) { _, _ in
            resetPanoramaBuffer()
            if let p = riderPosition ?? current { updateCamera(p); requestPanorama(p) }
        }
        .onDisappear {
            positionPicker.cancel()
            routeQueryDebounce?.cancel()
            if !fullscreen {
                stopLocalRoadTasks()
                running = false
                resetPanoramaBuffer()
                releaseVideoAccess()
            }
        }
    }
    private func releaseVideoAccess() {
        videoSeekGeneration = UUID()
        videoSeekInFlight = false
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        if holdsVideoAccess, let videoURL { videoURL.stopAccessingSecurityScopedResource() }
        holdsVideoAccess = false
        videoURL = nil
    }

    /// The stored ride ID, GPX timestamps and video alignment are the
    /// authoritative pairing. Never ask the user to select those files again.
    @MainActor private func loadRecordedVideo(_ selection: RecordedVideoTrainingSelection) async {
        guard !routing else { return }
        routing = true
        routeError = false
        message = "Gespeicherte Videofahrt wird geladen …"
        defer { routing = false }
        releaseVideoAccess()
        realVideoCourse = nil
        points = []
        do {
            guard let gpx = RideArchiveStore.gpxURL(for: selection.entry),
                  FileManager.default.isReadableFile(atPath: gpx.path) else {
                throw RideVideoPlaybackControllerError.missingFile
            }
            let url = try selection.resolveVideoURL()
            let access = url.startAccessingSecurityScopedResource()
            guard access || FileManager.default.isReadableFile(atPath: url.path) else {
                throw RideVideoPlaybackControllerError.fileAccessDenied
            }
            holdsVideoAccess = access
            videoURL = url
            if (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            }
            let asset = AVURLAsset(url: url)
            let duration = CMTimeGetSeconds(try await asset.load(.duration))
            guard !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
                throw CameraVideoInspectorError.noVideoTrack
            }
            let start = selection.entry.startedAt
            let timeline = try await Task.detached(priority: .utility) {
                let document = try GPXParser.loadDocument(gpx)
                return try RideVideoPlaybackTimeline.make(from: document, rideStartedAt: start)
            }.value
            try Task.checkCancellation()
            let course = try RealVideoDistanceCourse(timeline: timeline, scale: selection.scale,
                offset: selection.offset, duration: duration)
            stopLocalRoadTasks()
            resetPanoramaBuffer()
            points = course.knots.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            routeDistances = course.knots.map(\.meters)
            realVideoCourse = course
            originalGuidedPath = points
            originalProgressIndex = 0
            index = 0; carry = 0; accumulated = 0; running = false
            traveledLine = []; lastLineIndex = -1; riderPosition = points.first
            if points.count > 1 { heading = bearing(points[0], points[1]) }
            player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
            fitPreview()
            message = course.hasGPSGaps ?
                "Video und GPX verbunden. GPS-Zeitlücken werden näherungsweise interpoliert." :
                "Video und GPS-Strecke automatisch geladen."
        } catch {
            releaseVideoAccess()
            realVideoCourse = nil; points = []; routeDistances = []; riderPosition = nil
            routeError = true
            message = "Videofahrt konnte nicht geladen werden: " + error.localizedDescription
        }
    }

    private func prepareRealVideoStart(_ course: RealVideoDistanceCourse) {
        accumulated = 0; index = 0; carry = 0
        traveledLine = []; lastLineIndex = -1
        riderPosition = points.first
        if points.count > 1 { heading = bearing(points[0], points[1]) }
        routeError = false
        lastTick = nil
        lastVideoSync = .distantPast
        seekRealVideo(to: course.position(atMeters: 0).videoSeconds)
    }

    private func seekRealVideo(to seconds: Double) {
        guard let player, seconds.isFinite, seconds >= 0 else { return }
        let generation = UUID()
        videoSeekGeneration = generation
        videoSeekInFlight = true
        player.pause()
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            DispatchQueue.main.async {
                guard videoSeekGeneration == generation else { return }
                videoSeekInFlight = false
                lastTick = Date()
                if !finished {
                    running = false
                    routeError = true
                    message = "Videoposition nicht verfügbar. Fahrt erneut starten."
                }
            }
        }
    }

    /// The trainer drives distance; a bounded playback rate and occasional
    /// correction drive the video to the time recorded for that distance.
    private func advanceRealVideo(course: RealVideoDistanceCourse, now: Date, dt: Double) {
        guard fullscreen, let player else { return }
        if player.currentItem?.status == .failed {
            running = false
            player.pause()
            routeError = true
            message = player.currentItem?.error?.localizedDescription ?? "Video konnte nicht abgespielt werden."
            return
        }
        guard running, speed > 0, !videoSeekInFlight,
              player.currentItem?.status == .readyToPlay else {
            if player.rate != 0 { player.pause() }
            return
        }
        if player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            // Buffering must not silently move the route marker ahead.
            return
        }
        let distance = min(course.distanceMeters, accumulated + speed / 3.6 * dt)
        let position = course.position(atMeters: distance)
        let target = position.videoSeconds
        accumulated = distance
        index = position.index
        carry = max(0, distance - course.knots[index].meters)
        if index+1 < points.count {
            let a = points[index], b = points[index+1]
            let f = position.fraction
            riderPosition = CLLocationCoordinate2D(latitude: a.latitude+(b.latitude-a.latitude)*f,
                longitude: a.longitude+(b.longitude-a.longitude)*f)
            if meterDistance(a,b) > 0.5 { heading = bearing(a,b) }
        } else { riderPosition = points.last }
        if index != lastLineIndex {
            traveledLine = Array(points.prefix(index+1).suffix(250))
            lastLineIndex = index
        }
        if distance >= course.distanceMeters - 0.001 {
            running = false
            player.pause()
            message = "Gefilmtes Streckenende erreicht"
            return
        }
        guard now.timeIntervalSince(lastVideoSync) >= 0.20 || player.rate == 0 else { return }
        lastVideoSync = now
        let actual = player.currentTime().seconds
        if actual.isFinite, abs(target-actual) > 1.0 {
            seekRealVideo(to: target)
            return
        }
        let rate = RealVideoDistanceCourse.playbackRate(trainerMetersPerSecond: speed / 3.6,
            referenceMetersPerSecond: position.referenceMetersPerSecond)
        let error = actual.isFinite ? target-actual : 0
        let adjusted = min(4, max(0.05, rate + error * 0.25))
        if abs(Double(player.rate)-adjusted) > 0.025 { player.rate = Float(adjusted) }
    }

    private func loadIndoorRoute(_ url: URL) throws {
        let doc = try RideRouteFileLoader.loadDocument(url)
        stopLocalRoadTasks()
        points = doc.primaryRoutePoints.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        originalGuidedPath = points; originalProgressIndex = 0; detourHistory = []
        traveledRoadHistory = []
        index = 0; carry = 0; accumulated = 0; running = false; lastPanoramaIndex = -100; message = ""; routeError = false; riderPosition = nil
        resetRoutePanoramas(base: 0)
        cameraHeading = nil; cameraAngularVelocity = 0; cameraLastUpdate = nil; smoothedCameraCenter = nil; flightCamera = nil; traveledLine = []; lastLineIndex = -1
        if points.count > 1 { heading = bearing(points[0], points[1]) }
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
                .disabled(routing || positionPicker.isLocating || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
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
            HStack(spacing: 8) {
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
                Button {
                    pickCurrentPosition(for: field)
                } label: {
                    if positionPicker.isLocating {
                        ProgressView().frame(width: 44, height: 44)
                    } else {
                        Image(systemName: "scope")
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(.blue)
                            .frame(width: 44, height: 44)
                    }
                }
                .buttonStyle(RideHapticPlainButtonStyle())
                .disabled(positionPicker.isLocating || routing)
                .accessibilityLabel(start ? "Aktuelle GPS-Position als Start übernehmen" : "Aktuelle GPS-Position als Ziel übernehmen")
            }
                .onChange(of: text.wrappedValue) { _, value in
                    guard !routing else { return }
                    let coordinate = start ? selectedStartCoordinate : selectedEndCoordinate
                    if coordinate != nil && value == currentPositionLabel { return }
                    if start { selectedStartCoordinate = nil } else { selectedEndCoordinate = nil }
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
                        if start {
                            selectedStartCoordinate = nil
                            selectedStart = suggestion
                        } else {
                            selectedEndCoordinate = nil
                            selectedEnd = suggestion
                        }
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
    private func pickCurrentPosition(for field: AddressField) {
        routeQueryDebounce?.cancel()
        addressFocus = nil
        positionPicker.request { result in
            switch result {
            case .success(let coordinate):
                invalidateRoute()
                if field == .start {
                    selectedStart = nil
                    selectedStartCoordinate = coordinate
                    query = currentPositionLabel
                    startSearch.clear()
                } else {
                    selectedEnd = nil
                    selectedEndCoordinate = coordinate
                    destinationQuery = currentPositionLabel
                    endSearch.clear()
                }
            case .failure(let error):
                routeError = true
                message = error.localizedDescription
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
        selectedStartCoordinate = nil
        selectedEndCoordinate = nil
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
        traveledRoadHistory = []
        points = []
        flightRoute = nil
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
                    if pendingTurn != nil || junctionWarning {
                        turnIndicatorOverlay
                    }
                    VStack {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                speedPauseControl
                                Text(String(format: "%.2f km", accumulated / 1000))
                                if mode == .video && videoSeekInFlight {
                                    Label("Video synchronisiert …", systemImage: "arrow.triangle.2.circlepath")
                                        .font(.caption2)
                                }
                                if mode == .video && (routeError || (!running && accumulated >= (realVideoCourse?.distanceMeters ?? .infinity))) {
                                    Text(message).font(.caption2).foregroundStyle(routeError ? .orange : .green)
                                }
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
                                        .frame(width: detourSide == nil ? min(geo.size.width * 0.35, 180) : max(90, geo.size.width - 156),
                                               height: detourSide == nil ? 136 : 200)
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
                                    if let turnChoiceLabel {
                                        Text(turnChoiceLabel)
                                            .font(.caption2.monospacedDigit().bold())
                                            .foregroundStyle(.green)
                                    }
                                    if recoveryUntil != nil {
                                        Label("Wende", systemImage: "arrow.uturn.down")
                                            .font(.caption2.bold()).foregroundStyle(.orange)
                                    }
                                    if mode != .video {
                                        roadNetworkStatus(at: p, showCounts: true)
                                        Text("© OpenStreetMap")
                                            .font(.system(size: 8, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.8))
                                    }
                                }.padding(5).background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 16))
                            }
                            Spacer(minLength: 0)
                            VStack(spacing: 4) {
                                if mode != .video && !demo {
                                    HStack {
                                        Button { signalTurn(-90) } label: { Image(systemName: "arrow.turn.up.left") }
                                        Button { signalTurn(0) } label: { Image(systemName: "arrow.up") }
                                        Button { signalTurn(90) } label: { Image(systemName: "arrow.turn.up.right") }
                                        Button { manualUTurn() } label: { Image(systemName: "arrow.uturn.down") }
                                    }
                                }
                                if demo {
                                    if mode == .video {
                                        HStack {
                                            demoKey(.minus, symbol: "minus", label: "Langsamer")
                                            demoKey(.plus, symbol: "plus", label: "Schneller")
                                        }
                                    } else { demoControls }
                                }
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
    private var turnIndicatorOverlay: some View {
        TimelineView(.animation(minimumInterval: 0.05)) { timeline in
            HStack {
                if junctionWarning || (pendingTurn != nil && blinkDirection < 0) {
                    turnIndicator("arrow.left", at: timeline.date)
                }
                Spacer()
                if pendingTurn != nil && blinkDirection == 0 && !junctionWarning {
                    turnIndicator("arrow.up", at: timeline.date)
                    Spacer()
                }
                if junctionWarning || (pendingTurn != nil && blinkDirection > 0) {
                    turnIndicator("arrow.right", at: timeline.date)
                }
            }
            .padding(12)
            .frame(maxHeight: .infinity)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func turnIndicator(_ symbol: String, at date: Date) -> some View {
        let pulse = IndoorTurnDirection.blinkOpacity(at: date)
        let glyph = Image(systemName: symbol)
            .font(.system(size: 32, weight: .heavy))
            .foregroundStyle(Color.green)
            .shadow(color: .green.opacity(0.95 * pulse), radius: 11)
            .frame(width: 62, height: 62)
            .opacity(pulse)
        // Xcode 16.x cannot type-check APIs from the iOS 26 SDK even
        // inside an availability check. Keep the existing clear glass style
        // on older SDKs, and native Liquid Glass when compiled with Xcode 26.
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            glyph.glassEffect(.clear.tint(Color.green.opacity(0.10)), in: .circle)
        } else {
            glyph.modifier(RideClearGlass(shape: Circle()))
        }
        #else
        glyph.modifier(RideClearGlass(shape: Circle()))
        #endif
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

    private var indoorGroundMap: some View {
        IndoorFlightMap(pose: flightCamera,
                        rider: riderPosition ?? current,
                        riderHeading: heading,
                        riderSpeedMps: running ? max(0, speed / 3.6) : 0,
                        route: flightRoute,
                        routeAlong: flightRouteAlong,
                        freeRide: mode == .free && !guided,
                        signalPaths: signalPaths)
            .allowsHitTesting(false)
    }

    private var flightRouteAlong: Double {
        guard routeDistances.indices.contains(index) else { return 0 }
        return min(routeDistances.last ?? 0, routeDistances[index] + max(0, carry))
    }

    @State private var riddenHUD: [CLLocationCoordinate2D] = []
    private func hasLocalOSMCoverage(at position: CLLocationCoordinate2D) -> Bool {
        guard let network = localRoadNetwork else { return false }
        return meterDistance(network.center, position) < network.coverageRadius - 70
    }

    /// Show loading and failure explicitly; an empty map is never presented
    /// as proof that no turn exists.
    @ViewBuilder private func roadNetworkStatus(at position: CLLocationCoordinate2D, showCounts: Bool) -> some View {
        let covered = hasLocalOSMCoverage(at: position)
        let loaded = covered
        let left = nearbyTurns.filter { $0.branch.direction == .left }.count
        let right = nearbyTurns.filter { $0.branch.direction == .right }.count
        VStack(alignment: .leading, spacing: 3) {
            if roadNetworkTask != nil && !loaded {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text("OSM lädt …")
                }
                .foregroundStyle(.white)
            } else if loaded {
                HStack(spacing: 4) {
                    Circle().fill(roadNetworkError == nil ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                    Text(roadNetworkError == nil ? "OSM · \(minimapRoads.count) Wege" : "OSM · letzter Abruf")
                        .foregroundStyle(.white)
                    if roadNetworkTask != nil { ProgressView().controlSize(.mini) }
                }
                if showCounts {
                    Text("← \(left)   → \(right)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .accessibilityLabel("\(left) mögliche Links- und \(right) Rechtsabbiegungen")
                    if left + right == 0 {
                        Text("Keine Abzweige erkannt")
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text(roadNetworkError == nil ? "OSM-Kartendaten fehlen" : "OSM nicht erreichbar")
                    .foregroundStyle(.orange)
            }
            if roadNetworkError != nil || (!loaded && roadNetworkTask == nil) {
                Button {
                    refreshRoadNetwork(at: position, allowBeforeStart: true, retry: true)
                } label: {
                    Label("Erneut laden", systemImage: "arrow.clockwise")
                        .frame(minHeight: 26)
                }
                .buttonStyle(RideHapticPlainButtonStyle())
                .foregroundStyle(.orange)
                .accessibilityHint(roadNetworkError ?? "OpenStreetMap erneut abrufen")
            }
        }
        .font(.system(size: showCounts ? 10 : 12, weight: .medium))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Update the independent OSM neighborhood layer only after moving a
    /// few meters, not for every 30 Hz camera frame.
    private func refreshMinimapRoads(at position: CLLocationCoordinate2D, force: Bool = false) {
        guard let network = localRoadNetwork, hasLocalOSMCoverage(at: position) else {
            if !minimapRoads.isEmpty { minimapRoads = [] }
            minimapLastPosition = nil
            return
        }
        let now = Date()
        if !force {
            guard now.timeIntervalSince(lastMinimapRefresh) >= 0.5 else { return }
            if let last = minimapLastPosition, meterDistance(last, position) < 8 { return }
        }
        lastMinimapRefresh = now
        minimapLastPosition = position
        minimapRoads = network.displayRoads(around: position, radius: 650)
    }

    private func routeHUD(at position: CLLocationCoordinate2D) -> some View {
        Canvas { context, size in
            let angle = heading * .pi / 180
            let previewExtent = detourChoices.flatMap { $0.path }.map { meterDistance(position, $0) }.max() ?? 0
            let branchLines = nearbyTurns.map { ($0.id, signalGeometry($0.branch.coordinates)) }
            var scale = Double(size.height) * 0.70 / (detourSide == nil ? 300 : max(700, previewExtent))
            // The mini-map is a neighborhood map even when no active-route
            // intersection has been matched yet.
            scale = min(scale, Double(size.width) / 280)
            // Fit every displayed branch, not merely the route centerline.
            if detourSide == nil {
                for p in branchLines.flatMap({ $0.1 }) {
                    let east = (p.longitude - position.longitude) * 111320 * cos(position.latitude * .pi / 180)
                    let north = (p.latitude - position.latitude) * 111320
                    let x = east * cos(angle) - north * sin(angle)
                    let y = east * sin(angle) + north * cos(angle)
                    if abs(x) > 1 { scale = min(scale, max(1, Double(size.width) / 2 - 7) / abs(x)) }
                    if y > 1 { scale = min(scale, max(1, Double(size.height) * 0.72 - 7) / y) }
                    if y < -1 { scale = min(scale, max(1, Double(size.height) * 0.28 - 7) / -y) }
                }
            }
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
            // All downloaded bicycle-filtered OSM roads are visible in
            // light gray. They do not depend on route matching or controller input.
            for road in minimapRoads {
                draw(road, color: Color(white: 0.65), width: 2.2)
            }
            for (id, line) in branchLines where id != selectedTurnID {
                draw(line, color: Color(white: 0.82), width: 3.5)
            }
            // The planned and ridden route must remain legible on top of
            // the neighborhood layer, not be overpainted by gray branches.
            draw(futureRoad(from: position, horizon: 750), color: .blue, width: 3.6)
            if mode != .free || guided {
                draw(Array(points.prefix(index + 1).suffix(120)) + [position], color: .orange, width: 3)
            } else {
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
            // A dot marks actual connected, selectable intersections, not
            // every geometric crossing in the background road drawing.
            var markedJunctions = Set<Int64>()
            for option in nearbyTurns where markedJunctions.insert(option.junction.id).inserted {
                let p = screen(option.junction.coordinate)
                let rect = CGRect(x: p.x-2.5, y: p.y-2.5, width: 5, height: 5)
                context.fill(Path(ellipseIn: rect), with: .color(Color(white: 0.88)))
            }
            if let selected = branchLines.first(where: { $0.0 == selectedTurnID }) {
                draw(selected.1, color: .green, width: 4.5)
            }
            for branch in signalPaths {
                draw(branch, color: .green.opacity(IndoorTurnDirection.blinkOpacity()), width: 3)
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
        roadNetworkGeneration = UUID()
        roadNetworkTask?.cancel(); roadNetworkTask = nil
        localRoadNetwork = nil; lastRoadNetworkRequest = .distantPast
        roadNetworkError = nil; roadNetworkFailures = 0
        minimapRoads = []; minimapLastPosition = nil; lastMinimapRefresh = .distantPast
        continuationGeneration = UUID()
        continuationTask?.cancel(); continuationTask = nil
        continuationPending = false; continuationDestination = nil
        branchRecovery = nil; rejectedBranches = []
        nearbyTurns = []; selectedTurnID = nil; straightRequested = false
        recoveryUntil = nil; recoveryJunctionID = nil
        lastRecoveryAttempt = .distantPast
        lastContinuationAttempt = .distantPast
        cancelTurnFallback()
        cancelFreeRoute()
        cancelJunctionPreload()
        pendingTurn = nil; turnCompletionIndex = nil
        turnCompletionDistance = nil; turnHoldDistance = nil
        lastPassedJunction = nil; activeTurnJunction = nil; activeTurnDistance = nil
        junctionWarning = false; signalPaths = []
        blinkDirection = 0; blinkUntil = .distantPast
    }

    private func refreshRoadNetwork(at p: CLLocationCoordinate2D,
                                    allowBeforeStart: Bool = false,
                                    retry: Bool = false) {
        guard (fullscreen || allowBeforeStart), mode != .video, roadNetworkTask == nil else { return }
        // Fast first load from a smaller bbox, then rolling downloads well
        // before leaving coverage. Keep the last usable graph while loading.
        let radius = min(1500, max(950, 850 + speed / 3.6 * 35))
        if !retry, let network = localRoadNetwork {
            let moved = meterDistance(network.center, p)
            let refreshAfter = max(120, min(320, network.coverageRadius - 550 - speed / 3.6 * 15))
            if moved < refreshAfter && network.coverageRadius + 150 >= radius { return }
        }
        let cooldown: Double = retry ? 8 : (roadNetworkFailures == 0 ? 20 : min(90, 15 * pow(2, Double(min(roadNetworkFailures-1, 3)))))
        guard Date().timeIntervalSince(lastRoadNetworkRequest) >= cooldown else { return }
        lastRoadNetworkRequest = Date()
        let generation = UUID()
        roadNetworkGeneration = generation
        roadNetworkTask = Task { @MainActor in
            defer { if roadNetworkGeneration == generation { roadNetworkTask = nil } }
            do {
                let network = try await IndoorRoadNetwork.fetch(around: p, radius: radius)
                guard !Task.isCancelled, roadNetworkGeneration == generation else { return }
                localRoadNetwork = network
                roadNetworkError = nil
                roadNetworkFailures = 0
                let live = riderPosition ?? current ?? p
                refreshMinimapRoads(at: live, force: true)
                lastJunctionCheck = .distantPast
                if fullscreen { tryPendingRoadTurn(at: live) }
            } catch {
                guard !Task.isCancelled, roadNetworkGeneration == generation else { return }
                roadNetworkFailures += 1
                roadNetworkError = error.localizedDescription
                refreshMinimapRoads(at: riderPosition ?? current ?? p, force: true)
            }
        }
    }

    private var hasRideDestination: Bool { mode == .route || guided }

    private var activeRideDestination: CLLocationCoordinate2D? {
        continuationDestination ??
            (hasRideDestination ? (guidedDestination ?? originalGuidedPath.last ?? points.last) : nil)
    }

    private func cancelJunctionPreload() {
        junctionPreloadGeneration = UUID()
        junctionPreloadTask?.cancel(); junctionPreloadTask = nil
        preparedJunctionID = nil; preparedJunctionHeading = nil
        preparedJunctionBranches = [:]
    }

    private func roadLength(_ path: [CLLocationCoordinate2D]) -> Double {
        zip(path, path.dropFirst()).reduce(0.0) { $0 + meterDistance($1.0, $1.1) }
    }

    private func appendRoad(_ continuation: [CLLocationCoordinate2D],
                            to prefix: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        var path = prefix
        for q in continuation {
            if let last = path.last, meterDistance(last, q) < 0.3 { continue }
            path.append(q)
        }
        return path
    }

    /// Preload both sides as soon as a T junction is visible to the controller.
    /// Local graph geometry is ready immediately. Only request a route server
    /// when a side lacks enough forward road or needs a new path to the goal.
    private func prepareJunctionBranches(_ junction: IndoorRoadNetwork.Junction,
                                         network: IndoorRoadNetwork) {
        guard junction.isT else { return }
        if preparedJunctionID == junction.id, let oldHeading = preparedJunctionHeading,
           abs(signedHeadingChange(oldHeading, junction.approachHeading)) < 25 {
            return
        }
        cancelJunctionPreload()
        preparedJunctionID = junction.id
        preparedJunctionHeading = junction.approachHeading
        let destination = activeRideDestination
        let targetLength = destination == nil ? 1_150.0 : 260.0
        for direction in [IndoorTurnDirection.left, .right] {
            guard let local = network.bufferedBranch(at: junction, direction: direction,
                                                     length: targetLength) else { continue }
            preparedJunctionBranches[direction] = PreparedJunctionBranch(
                coordinates: local.coordinates, reachesDestination: false)
        }
        let initial = preparedJunctionBranches
        let generation = junctionPreloadGeneration
        let ridden = Array(detourHistory.suffix(300)) + Array(riddenHUD.suffix(100))
        let needsRouting = [IndoorTurnDirection.left, .right].filter { direction in
            guard let branch = initial[direction] else { return false }
            if destination != nil { return direction != junction.planned }
            return roadLength(branch.coordinates) < 1_000
        }
        guard !needsRouting.isEmpty else { return }
        junctionPreloadTask = Task { @MainActor in
            defer { if junctionPreloadGeneration == generation { junctionPreloadTask = nil } }
            // Only one speculative server request at a time; the already
            // downloaded left/right prefixes are both rideable in the meantime.
            for direction in needsRouting {
                guard !Task.isCancelled, junctionPreloadGeneration == generation,
                      let branch = initial[direction], branch.coordinates.count > 1,
                      let endpoint = branch.coordinates.last else { return }
                let exitHeading = bearing(branch.coordinates[branch.coordinates.count - 2], endpoint)
                let forbidden = ridden + sampledRoad(branch.coordinates)
                if let destination {
                    let direct = try? await openWorldBikePath(from: endpoint, to: destination)
                    guard !Task.isCancelled, junctionPreloadGeneration == generation else { return }
                    if let direct, let first = direct.first, let last = direct.last,
                       meterDistance(first, endpoint) <= 15, meterDistance(last, destination) <= 35,
                       detourIsForward([endpoint] + direct, initialHeading: exitHeading, forbidden: forbidden) {
                        preparedJunctionBranches[direction] = PreparedJunctionBranch(
                            coordinates: appendRoad(direct, to: branch.coordinates), reachesDestination: true)
                    }
                } else {
                    // Fill the missing kilometre buffer from the exact end
                    // of this branch, not from the current rider position.
                    let missing = max(300, 1_150 - roadLength(branch.coordinates))
                    for offset in [0.0, -30.0, 30.0] {
                        guard !Task.isCancelled, junctionPreloadGeneration == generation else { return }
                        let goal = projected(endpoint, meters: missing, bearing: exitHeading + offset)
                        guard let tail = try? await openWorldBikePath(from: endpoint, to: goal),
                              let first = tail.first, tail.count > 1,
                              meterDistance(first, endpoint) <= 12,
                              detourIsForward([endpoint] + tail, initialHeading: exitHeading, forbidden: forbidden)
                              else { continue }
                        guard !Task.isCancelled, junctionPreloadGeneration == generation else { return }
                        preparedJunctionBranches[direction] = PreparedJunctionBranch(
                            coordinates: appendRoad(tail, to: branch.coordinates), reachesDestination: false)
                        break
                    }
                }
            }
        }
    }

    /// A buffered branch must still start with the actual connected edge
    /// identified by the current graph. A wide destination detour keeps
    /// its own routing strategy rather than silently using a normal route.
    private func preparedBranch(for branch: IndoorRoadNetwork.Branch,
                                junctionID: Int64?) -> PreparedJunctionBranch? {
        guard let junctionID, preparedJunctionID == junctionID,
              let prepared = preparedJunctionBranches[branch.direction],
              prepared.coordinates.count > 1, branch.coordinates.count > 1,
              meterDistance(prepared.coordinates[0], branch.coordinates[0]) < 1,
              meterDistance(prepared.coordinates[1], branch.coordinates[1]) < 1 else { return nil }
        if wantsWideTurn && hasRideDestination && prepared.reachesDestination { return nil }
        return prepared
    }

    private func cancelTurnFallback() {
        turnFallbackGeneration = UUID()
        turnFallbackTask?.cancel(); turnFallbackTask = nil
        lastTurnFallback = .distantPast
    }

    private func cancelFreeRoute() {
        freeRouteGeneration = UUID()
        routeTask?.cancel(); routeTask = nil
        lastFreeRouteAttempt = .distantPast
    }

    private func clearTurnSignal() {
        if let activeTurnJunction { lastPassedJunction = activeTurnJunction }
        activeTurnJunction = nil; activeTurnDistance = nil
        pendingTurn = nil; turnCompletionIndex = nil
        selectedTurnID = nil; straightRequested = false
        turnCompletionDistance = nil; turnHoldDistance = nil
        turnReferenceHeading = nil
        junctionWarning = false; signalPaths = []
        blinkDirection = 0; blinkUntil = .distantPast
        cancelTurnFallback()
    }

    private func signalTurn(_ direction: Double, wide: Bool = false) {
        guard mode != .video, fullscreen, recoveryUntil == nil else { return }
        let input = IndoorTurnDirection(command: direction)
        let previous = pendingTurn.map { IndoorTurnDirection(command: $0) }
        cancelDetourSelection()
        cancelTurnFallback()
        guard turnCompletionDistance == nil, turnCompletionIndex == nil else { return }
        if IndoorTurnSelection.shouldCancel(current: previous, input: input) {
            clearTurnSignal()
            straightRequested = true
            message = "Abbiegung abgebrochen – geradeaus, wenn möglich."
            lastJunctionCheck = .distantPast
            if let p = riderPosition ?? current { tryPendingRoadTurn(at: p) }
            return
        }
        straightRequested = false
        pendingTurn = input.command
        wantsWideTurn = false
        turnHoldDistance = nil
        junctionWarning = false
        blinkDirection = input.command
        blinkUntil = Date().addingTimeInterval(2)
        turnReferenceHeading = heading
        let options = nearbyTurns.filter { $0.branch.direction == input }
        selectedTurnID = IndoorTurnSelection.next(
            current: previous == input ? selectedTurnID : nil,
            candidates: options.map(\.id))
        lastJunctionCheck = .distantPast
        if let p = riderPosition ?? current {
            refreshRoadNetwork(at: p)
            tryPendingRoadTurn(at: p)
        }
    }

    private func isRejected(_ branch: IndoorRoadNetwork.Branch) -> Bool {
        guard branch.coordinates.count > 1 else { return true }
        return rejectedBranches.contains {
            meterDistance($0.junction, branch.junction) <= 12 &&
            abs(signedHeadingChange(bearing($0.junction, $0.first),
                                    bearing(branch.junction, branch.coordinates[1]))) < 30
        }
    }

    private func rememberRejected(_ junction: CLLocationCoordinate2D, first: CLLocationCoordinate2D) {
        rejectedBranches.append(RejectedBranch(junction: junction, first: first))
        if rejectedBranches.count > 128 { rejectedBranches.removeFirst(rejectedBranches.count - 128) }
    }

    private func manualUTurn() {
        guard fullscreen, mode != .video, let rider = riderPosition ?? current else { return }
        var reverse = [rider]
        if points.indices.contains(index) {
            reverse = appendRoad(Array(points.prefix(index + 1).reversed()), to: reverse)
        }
        if let anchor = reverse.last,
           let nearest = traveledRoadHistory.indices.reversed().first(where: {
               meterDistance(traveledRoadHistory[$0], anchor) <= 6
           }) {
            reverse = appendRoad(Array(traveledRoadHistory.prefix(nearest + 1).reversed()), to: reverse)
        }
        if roadLength(reverse) < 8,
           let local = localRoadNetwork?.forwardPath(from: rider, heading: heading + 180, length: 350) {
            reverse = appendRoad(local, to: [rider])
        }
        guard reverse.count > 1, roadLength(reverse) >= 3 else {
            message = "Noch kein bekannter Rückweg verfügbar."
            return
        }
        cancelDetourSelection()
        clearTurnSignal()
        cancelJunctionPreload()
        cancelFreeRoute()
        continuationGeneration = UUID()
        continuationTask?.cancel(); continuationTask = nil
        continuationPending = false
        branchRecovery = nil
        recoveryUntil = nil; recoveryJunctionID = nil
        nearbyTurns = []; selectedTurnID = nil
        lastPassedJunction = nil
        // Explicit reversal changes the destination of a guided ride.
        // Automatic dead-end recovery leaves the destination unchanged.
        if hasRideDestination {
            guidedDestination = reverse.last
            originalGuidedPath = reverse
            originalProgressIndex = 0
            continuationDestination = reverse.last
            detourHistory = []
        } else {
            continuationDestination = nil
        }
        points = reverse
        index = 0; carry = 0
        heading = bearing(reverse[0], reverse[1])
        traveledLine = []; lastLineIndex = -1
        resetRoutePanoramas(base: accumulated)
        lastJunctionCheck = .distantPast
        message = "180°-Wende – zurück auf der gefahrenen Strecke"
        updateCamera(rider)
    }

    private func futureRoad(from rider: CLLocationCoordinate2D, horizon: Double = 320) -> [CLLocationCoordinate2D] {
        var future = [rider]
        var total = 0.0
        for q in points.dropFirst(index + 1) {
            if let last = future.last {
                let length = meterDistance(last, q)
                if length < 0.2 { continue }
                total += length
            }
            future.append(q)
            if total >= horizon { break }
        }
        return future
    }

    private func signalGeometry(_ branch: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        let samples = sampledRoad(branch, spacing: 5)
        return Array(samples.prefix(22))
    }

    /// Identify a conflicting corner before it is crossed, even when the
    /// downloaded street graph is temporarily missing. This is a guard only:
    /// an actual alternative still has to be provided by a routing service.
    private func firstConflictingCorner(desired: IndoorTurnDirection) -> (Double, CLLocationCoordinate2D, Double)? {
        let along = flightRouteAlong
        guard let total = routeDistances.last, points.count > 2,
              points.count == routeDistances.count else { return nil }
        for i in max(1, index)..<(points.count - 1) {
            let d = routeDistances[i]
            if d < along - 0.5 { continue }
            if d > along + 260 { break }
            guard let before = coordinateAtDistance(max(0, d - 14)),
                  let after = coordinateAtDistance(min(total, d + 14)),
                  meterDistance(before, points[i]) > 4,
                  meterDistance(points[i], after) > 4 else { continue }
            let approach = bearing(before, points[i])
            let change = signedHeadingChange(approach, bearing(points[i], after))
            if let planned = IndoorTurnDirection.classify(change), planned != .straight,
               planned != desired {
                return (d, points[i], approach)
            }
        }
        return nil
    }

    private func tryPendingRoadTurn(at rider: CLLocationCoordinate2D) {
        guard !routing else { return }
        let now = Date()
        guard now.timeIntervalSince(lastJunctionCheck) >= 0.30 else { return }
        lastJunctionCheck = now
        let future = futureRoad(from: rider, horizon: 450)
        let along = flightRouteAlong
        let decisionRange = min(380, max(260, speed / 3.6 * 15))
        let network = localRoadNetwork.flatMap {
            meterDistance($0.center, rider) < $0.coverageRadius - 70 ? $0 : nil
        }
        let junctions = network?.junctions(on: future, approachHeading: heading,
                            maximumAhead: decisionRange, branchLength: 200) ?? []
        let upcoming = junctions.filter {
            $0.id != lastPassedJunction || $0.distanceAhead > 40
        }
        let choices = upcoming.flatMap { junction in
            junction.allBranches.filter { !isRejected($0) }.map {
                TurnOption(junction: junction, branch: $0)
            }
        }
        // Update the visible neighborhood and branch list even while a
        // previously selected turn or a recovery maneuver is being ridden.
        nearbyTurns = choices
        guard network != nil, recoveryUntil == nil,
              turnCompletionIndex == nil, turnCompletionDistance == nil else { return }
        if let network, let nextT = upcoming.first(where: { $0.isT }) {
            prepareJunctionBranches(nextT, network: network)
        }

        let decisionDistance = max(4, speed / 3.6 * 0.6)
        if straightRequested {
            if let junction = upcoming.first {
                let straight = junction.allBranches.first { $0.direction == .straight && !isRejected($0) }
                if let straight { signalPaths = [signalGeometry(straight.coordinates)] }
                else { signalPaths = [] }
                guard junction.distanceAhead <= decisionDistance else { return }
                straightRequested = false
                if let straight, junction.planned != .straight {
                    pendingTurn = 0
                    blinkDirection = 0
                    let branch = network?.bufferedBranch(at: junction, branch: straight,
                        length: hasRideDestination ? 260 : 1150) ?? straight
                    if commitRoadBranch(branch, junctionID: junction.id, from: rider) { return }
                    clearTurnSignal()
                }
                lastPassedJunction = junction.id
                signalPaths = []
                return
            }
            if let total = routeDistances.last, total - along < 12 { straightRequested = false }
        }
        if let side = pendingTurn {
            let desired = IndoorTurnDirection(command: side)
            junctionWarning = false
            let matching = choices.filter { $0.branch.direction == desired }
            if let selectedTurnID, !matching.contains(where: { $0.id == selectedTurnID }) {
                clearTurnSignal()
                message = "Abbiegung nicht mehr verfügbar – weiter auf der Route."
                return
            }
            if selectedTurnID == nil { selectedTurnID = matching.first?.id }
            if let selected = matching.first(where: { $0.id == selectedTurnID }) {
                signalPaths = [signalGeometry(selected.branch.coordinates)]
                guard selected.branch.distanceAhead <= decisionDistance else { return }
                // If this exact exit is already on the active route, do not
                // replace a valid forward route with a provisional detour.
                if let total = routeDistances.last,
                   let after = coordinateAtDistance(min(total, along + selected.branch.distanceAhead + 8)),
                   selected.branch.coordinates.count > 1,
                   meterDistance(after, selected.branch.junction) >= 3,
                   abs(signedHeadingChange(bearing(selected.branch.junction, after),
                       bearing(selected.branch.junction, selected.branch.coordinates[1]))) < 20,
                   sampledRoad(selected.branch.coordinates, spacing: 3).contains(where: { meterDistance($0, after) < 4 }) {
                    activeTurnJunction = selected.junction.id
                    activeTurnDistance = along + selected.branch.distanceAhead
                    turnCompletionDistance = along + selected.branch.distanceAhead + 8
                    selectedTurnID = nil
                    return
                }
                let branch = network?.bufferedBranch(at: selected.junction,
                    branch: selected.branch, length: hasRideDestination ? 260 : 1150) ?? selected.branch
                if commitRoadBranch(branch, junctionID: selected.junction.id, from: rider) {
                    selectedTurnID = nil
                } else {
                    clearTurnSignal()
                    message = "Abbiegung momentan nicht verfügbar – weiterfahren."
                }
                return
            }
            signalPaths = []
            // Arm the request for the next known intersection. Do not send
            // the rider into unchecked roads or brake to await a server.
            if let total = routeDistances.last, total - along < 12 { clearTurnSignal() }
            return
        }

        turnHoldDistance = nil
        guard let junction = upcoming.first else {
            junctionWarning = false; signalPaths = []
            return
        }
        let valid = junction.allBranches.filter { !isRejected($0) }
        let available = Set(valid.map(\.direction))
        junctionWarning = junction.isT && available.contains(.left) && available.contains(.right)
        signalPaths = []
        guard junction.distanceAhead <= decisionDistance else { return }
        if hasRideDestination { lastPassedJunction = junction.id; return }
        guard let direction = IndoorTurnDirection.automatic(
            available: available, hasDestination: false,
            planned: junction.planned, randomRight: Bool.random()),
            let branch = valid.first(where: { $0.direction == direction }) else { return }
        if direction == junction.planned && valid.filter({ $0.direction == direction }).count == 1 {
            lastPassedJunction = junction.id
            return
        }
        pendingTurn = direction.command
        wantsWideTurn = false
        blinkDirection = direction.command
        let buffered = network?.bufferedBranch(at: junction, branch: branch, length: 1150) ?? branch
        if !commitRoadBranch(buffered, junctionID: junction.id, from: rider) { clearTurnSignal() }
    }

    @discardableResult
    private func commitRoadBranch(_ branch: IndoorRoadNetwork.Branch, junctionID: Int64?,
                                  from rider: CLLocationCoordinate2D) -> Bool {
        guard branch.coordinates.count > 1, !isRejected(branch),
              recoveryUntil == nil,
              let direction = pendingTurn, IndoorTurnDirection(command: direction) == branch.direction else { return false }
        if continuationPending && branchRecovery != nil { return false }
        let prepared = preparedBranch(for: branch, junctionID: junctionID)
        let chosenGeometry = prepared?.coordinates ?? branch.coordinates
        let junctionAlong = flightRouteAlong + max(0, branch.distanceAhead)
        var onward = [branch.junction]
        if points.count == routeDistances.count {
            for i in points.indices where routeDistances[i] > junctionAlong + 0.2 {
                if let last = onward.last, meterDistance(last, points[i]) > 0.2 { onward.append(points[i]) }
            }
        }
        var path = [rider]
        if points.count == routeDistances.count, index + 1 < points.count {
            for i in (index + 1)..<points.count {
                if routeDistances[i] >= junctionAlong - 0.2 { break }
                if let last = path.last, meterDistance(last, points[i]) > 0.2 { path.append(points[i]) }
            }
        }
        if let last = path.last, meterDistance(last, branch.junction) > 0.2 { path.append(branch.junction) }
        let junctionDistance = zip(path, path.dropFirst()).reduce(0.0) { $0 + meterDistance($1.0, $1.1) }
        let firstBranchIndex = path.count
        for q in chosenGeometry.dropFirst() {
            if let last = path.last, meterDistance(last, q) > 0.2 { path.append(q) }
        }
        guard path.count > firstBranchIndex else { return false }

        let destination = activeRideDestination
        let alreadyRoutedToGoal: Bool
        if let destination, let end = path.last, prepared?.reachesDestination == true {
            alreadyRoutedToGoal = meterDistance(end, destination) <= 35
        } else {
            alreadyRoutedToGoal = false
        }
        let onwardReachesGoal = destination.map { goal in
            !continuationPending && onward.last.map { meterDistance($0, goal) <= 35 } == true
        } ?? false
        branchRecovery = alreadyRoutedToGoal ? nil : BranchRecovery(
            junctionIndex: firstBranchIndex - 1, junction: branch.junction,
            first: branch.coordinates[1], onward: onward, junctionID: junctionID,
            onwardReachesGoal: onwardReachesGoal)
        let wide = wantsWideTurn
        cancelTurnFallback()
        cancelFreeRoute()
        // The rejected branch and every in-flight speculative response are
        // discarded only AFTER the chosen geometry has been copied.
        cancelJunctionPreload()
        continuationGeneration = UUID()
        continuationTask?.cancel(); continuationTask = nil
        continuationDestination = destination
        continuationSide = direction
        continuationWide = wide
        continuationPending = destination != nil && !alreadyRoutedToGoal
        lastContinuationAttempt = .distantPast
        points = path
        index = 0; carry = 0
        turnCompletionIndex = nil
        turnCompletionDistance = junctionDistance + min(8, meterDistance(branch.coordinates[0], branch.coordinates[1]))
        turnHoldDistance = nil
        activeTurnJunction = junctionID
        activeTurnDistance = junctionDistance
        junctionWarning = false
        blinkDirection = direction
        signalPaths = [signalGeometry(branch.coordinates)]
        traveledLine = []; lastLineIndex = -1
        resetRoutePanoramas(base: accumulated)
        if let endpoint = path.last {
            if let destination {
                if continuationPending { prepareRoadContinuation(from: endpoint, to: destination) }
            } else {
                extendRoad(from: endpoint)
            }
        }
        return true
    }

    private func requestTurnFallback(anchorDistance: Double, anchor: CLLocationCoordinate2D,
                                     approach: Double, direction: IndoorTurnDirection,
                                     strictDeparture: Bool = true) {
        guard turnFallbackTask == nil, Date().timeIntervalSince(lastTurnFallback) >= 4 else { return }
        lastTurnFallback = Date()
        let generation = turnFallbackGeneration
        turnFallbackTask = Task { @MainActor in
            defer { if turnFallbackGeneration == generation { turnFallbackTask = nil } }
            for length in [90.0, 170.0, 320.0] {
                guard !Task.isCancelled, turnFallbackGeneration == generation,
                      pendingTurn == direction.command else { return }
                let probe = projected(anchor, meters: length, bearing: approach + direction.command)
                guard let raw = try? await openWorldBikePath(from: anchor, to: probe),
                      let first = raw.first, raw.count > 1, meterDistance(first, anchor) <= 12 else { continue }
                let road = [anchor] + raw
                let samples = sampledRoad(road, spacing: 6)
                var observed: IndoorTurnDirection?
                for q in samples.dropFirst() where meterDistance(anchor, q) >= 8 {
                    let change = signedHeadingChange(approach, bearing(anchor, q))
                    guard let detected = IndoorTurnDirection.classify(change) else { break }
                    if strictDeparture || direction == .straight || detected != .straight {
                        observed = detected
                        break
                    }
                    if meterDistance(anchor, q) > 140 { break }
                }
                guard observed == direction,
                      detourIsForward(road, initialHeading: approach,
                                     forbidden: Array(detourHistory.suffix(300))),
                      !Task.isCancelled, turnFallbackGeneration == generation,
                      let rider = riderPosition ?? current,
                      flightRouteAlong <= anchorDistance + 1 else { continue }
                let branch = IndoorRoadNetwork.Branch(junction: anchor,
                    distanceAhead: max(0, anchorDistance - flightRouteAlong), coordinates: road,
                    direction: direction)
                if commitRoadBranch(branch, junctionID: nil, from: rider) {
                    message = ""
                    return
                }
            }
            if turnFallbackGeneration == generation, turnHoldDistance != nil {
                message = "Gewählte Abbiegung nicht verfügbar"
            }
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
                    branchRecovery = nil
                    resetRoutePanoramas(base: routeBaseMeters)
                    message = ""
                    return
                }
            }
            message = "Weiterfahrt zum Ziel wird geprüft"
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
        case .straight: signalTurn(0)
        case .uTurn: manualUTurn()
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
            HStack(spacing: 7) {
                demoKey(.straight, symbol: "arrow.up", label: "Geradeaus / Abbiegung abbrechen")
                demoKey(.uTurn, symbol: "arrow.uturn.down", label: "180 Grad wenden")
            }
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
        rebuildFlightRouteGeometry()
    }

    private func rebuildFlightRouteGeometry() {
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
        flightRoute = mode != .video && points.count > 1 ?
            IndoorFlightRoute(coordinates: points, distances: routeDistances) : nil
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
        if running && mode != .video {
            if let last = traveledRoadHistory.last {
                if meterDistance(last, p) >= 3 { traveledRoadHistory.append(p) }
            } else { traveledRoadHistory.append(p) }
            if traveledRoadHistory.count > 18000 {
                traveledRoadHistory.removeFirst(traveledRoadHistory.count - 18000)
            }
        }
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
        let behind = max(20, min(55, velocity * 1.5))
        let aheadDistance = max(65, min(150, 55 + velocity * 3.0))
        let rear = coordinateAtDistance(max(0, along - behind)) ?? p
        let ahead = coordinateAtDistance(min(total, along + aheadDistance)) ?? p
        let near = coordinateAtDistance(min(total, along + 18)) ?? p
        let localDirection = meterDistance(p, near) > 2 ? bearing(p, near) : heading

        func angleDelta(_ a: Double, _ b: Double) -> Double {
            (b - a + 540).truncatingRemainder(dividingBy: 360) - 180
        }
        // A longer chord lets the camera glide across small bends.
        let desired = meterDistance(rear, ahead) > 8 ? bearing(rear, ahead) : localDirection
        let previous = cameraHeading ?? desired
        let turn = IndoorCameraMotionPolicy.stepHeading(current: previous, target: desired,
            angularVelocity: cameraAngularVelocity, dt: dt)
        let smooth = turn.heading
        cameraHeading = smooth
        cameraAngularVelocity = turn.velocity

        // Keep the user's requested zoom independent of visibility assistance.
        // IndoorFlightMap can temporarily adjust the effective distance and
        // returns smoothly to this baseline when the rider is back in view.
        let requestedDistance = max(60, chaseDistance * 4)
        smoothedZoom += (requestedDistance - smoothedZoom) * (1 - exp(-dt / 0.85))

        // Smooth a camera rail independently of the actual rider. A small
        // forward lead compensates for the translation filter's delay.
        let lead = min(30, velocity * 0.85)
        let span = max(16, min(45, velocity * 1.2 + 15))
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
        let positionAlpha = 1 - exp(-dt / 0.95)
        let longitudeDelta = (target.longitude - oldCenter.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
        var center = CLLocationCoordinate2D(
            latitude: oldCenter.latitude + (target.latitude - oldCenter.latitude) * positionAlpha,
            longitude: (oldCenter.longitude + longitudeDelta * positionAlpha + 540).truncatingRemainder(dividingBy: 360) - 180
        )
        // Soft geographic guard. The native map additionally measures the
        // actual projected screen position against the 25%/75% boundaries.
        let offset = meterDistance(p, center)
        let maxOffset = max(5, smoothedZoom * 0.34)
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
    private func cyclingPath(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) async throws -> [CLLocationCoordinate2D] {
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
        return result
    }
    private func findStart() async {
        guard !routing else { return }
        invalidateRoute()
        routing = true
        message = "Startadresse wird gesucht …"
        defer { routing = false }
        do {
            let p: CLLocationCoordinate2D
            if let selectedStartCoordinate { p = selectedStartCoordinate }
            else { p = try await searchCoordinate(query, completion: selectedStart) }
            if !guided {
                points = []; routeDistances = []; index = 0; carry = 0; accumulated = 0
                riddenHUD = []; traveledLine = []; freeCoordinate = p; riderPosition = p
                cameraHeading = nil; cameraAngularVelocity = 0; cameraLastUpdate = nil; smoothedCameraCenter = nil; flightCamera = nil
                pendingTurn = nil; guidedDestination = nil; routeReady = true
                previewCamera = .region(MKCoordinateRegion(center: p, latitudinalMeters: 250, longitudinalMeters: 250))
                updateCamera(p)
                refreshRoadNetwork(at: p, allowBeforeStart: true)
                message = "Startpunkt gefunden. Prüfe die Karte und starte deine freie Fahrt."
                return
            }
            message = "Zieladresse wird gesucht …"
            let target: CLLocationCoordinate2D
            if let selectedEndCoordinate { target = selectedEndCoordinate }
            else { target = try await searchCoordinate(destinationQuery, completion: selectedEnd) }
            guard CLLocation(latitude: p.latitude, longitude: p.longitude).distance(
                from: CLLocation(latitude: target.latitude, longitude: target.longitude)) >= 5 else {
                throw NSError(domain: "BikeXercise.Route", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Start und Ziel liegen am selben Ort."
                ])
            }
            guidedDestination = target
            message = "Fahrradroute wird berechnet …"
            let route = try await cyclingPath(from: p, to: target)
            originalGuidedPath = route; originalProgressIndex = 0; detourHistory = []
            points = route; index = 0; carry = 0; riddenHUD = []; accumulated = 0; cameraHeading = nil; cameraAngularVelocity = 0; cameraLastUpdate = nil; smoothedCameraCenter = nil; flightCamera = nil; resetRoutePanoramas(base: 0)
            freeCoordinate = route.first; pendingTurn = nil; blinkDirection = 0
            lastPanoramaIndex = -100
            heading = bearing(route[0], route[1])
            updateCamera(route[0]); requestPanorama(route[0])
            fitPreview()
            routeReady = true
            refreshRoadNetwork(at: route[0], allowBeforeStart: true)
            message = "Route berechnet. Du kannst jetzt losfahren."
        } catch { points = []; flightRoute = nil; freeCoordinate = nil; riderPosition = nil; routeReady = false; routeError = true; message = "Route nicht verfügbar: " + error.localizedDescription }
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

    /// Normal bike routing with a fallback to the already configured OSM
    /// provider, so free-world travel is not limited to Apple cycling coverage.
    private func openWorldBikePath(from start: CLLocationCoordinate2D,
                                   to end: CLLocationCoordinate2D) async throws -> [CLLocationCoordinate2D] {
        if let apple = try? await cyclingPath(from: start, to: end), apple.count > 1 { return apple }
        try Task.checkCancellation()
        let provider = try ValhallaRouteProvider(endpointString: localValhallaEndpoint)
        let plans = try await provider.routes(
            stops: [start, end].map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) },
            destinationName: "Freie Fahrt", profile: BicycleRoutingProfile(rawValue: localRoutingProfile) ?? .balanced,
            bikeKind: nil, alternateCount: 0)
        guard let plan = plans.first, plan.points.count > 1 else { throw URLError(.resourceUnavailable) }
        return plan.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    }

    private func extendRoad(from p: CLLocationCoordinate2D) {
        guard fullscreen, mode == .free, !guided, routeTask == nil,
              Date().timeIntervalSince(lastFreeRouteAttempt) >= 4 else { return }
        lastFreeRouteAttempt = Date()
        let generation = freeRouteGeneration
        let initialHeading = points.count >= 2 ? bearing(points[points.count - 2], points[points.count - 1]) : heading
        let network = localRoadNetwork
        routeTask = Task { @MainActor in
            defer { if freeRouteGeneration == generation { routeTask = nil } }
            var selected: [CLLocationCoordinate2D]?
            // The local graph is the quickest way to extend the current road
            // without a network round-trip or an invented coordinate jump.
            if let local = network?.forwardPath(from: p, heading: initialHeading, length: 1_150),
               zip(local, local.dropFirst()).reduce(0.0, { $0 + meterDistance($1.0, $1.1) }) >= 250 {
                selected = local
            }
            if selected == nil {
                // Around 1 km in the current travel direction. Prefer straight;
                // use nearby forward probes if the first target is inaccessible.
                for offset in [0.0, -30.0, 30.0, -65.0, 65.0, -90.0, 90.0] {
                    guard !Task.isCancelled, freeRouteGeneration == generation else { return }
                    let probe = projected(p, meters: abs(offset) > 60 ? 750 : 1_150,
                                          bearing: initialHeading + offset)
                    guard let road = try? await openWorldBikePath(from: p, to: probe),
                          road.count > 1, let first = road.first,
                          meterDistance(first, p) <= 15 else { continue }
                    let sampled = sampledRoad([p] + road, spacing: 12)
                    guard let ahead = sampled.first(where: { meterDistance($0, p) >= 12 }),
                          abs(signedHeadingChange(initialHeading, bearing(p, ahead))) < 145,
                          detourIsForward([p] + road, initialHeading: initialHeading,
                                         forbidden: Array(riddenHUD.suffix(100))) else { continue }
                    selected = [p] + road
                    break
                }
            }
            guard !Task.isCancelled, freeRouteGeneration == generation, fullscreen else { return }
            guard let selected, selected.count > 1 else {
                if points.isEmpty || index + 1 >= points.count { message = "Weiterfahrt wird gesucht …" }
                return
            }
            if let endpoint = points.last, meterDistance(endpoint, p) > 1 { return }
            if points.isEmpty {
                points = [p]; index = 0; carry = 0; routeBaseMeters = accumulated
                freeCoordinate = p; riderPosition = p
            }
            var joined = points
            for q in selected {
                if let last = joined.last, meterDistance(last, q) < 0.3 { continue }
                joined.append(q)
            }
            guard joined.count > points.count else { return }
            points = joined
            if index == 0, points.count > 1 { heading = bearing(points[0], points[1]) }
            // Keep the live index, partial segment and distance. No pause and
            // no teleport when the next kilometre arrives.
            rebuildFlightRouteGeometry()
            message = ""
        }
    }

    /// Extend the known road with a return leg before reaching its end.
    /// No teleport, no reset of accumulated meters, and no new training.
    private func recoverAtRoadEndIfNeeded() {
        guard fullscreen, running, mode != .video, recoveryUntil == nil,
              points.count > 1, let endpoint = points.last,
              let total = routeDistances.last, routeDistances.count == points.count else { return }
        let remaining = max(0, total - flightRouteAlong)
        guard remaining <= max(18, speed / 3.6 * 2.5),
              Date().timeIntervalSince(lastRecoveryAttempt) >= 1.5 else { return }
        let destination = activeRideDestination
        if let destination, !continuationPending, meterDistance(endpoint, destination) <= 20 { return }
        let exitHeading = bearing(points[points.count - 2], endpoint)
        let knownDeadEnd = localRoadNetwork?.isDeadEnd(at: endpoint, heading: exitHeading) == true
        let exhaustedFreeBuffer = !hasRideDestination && remaining <= 3 &&
            Date().timeIntervalSince(lastFreeRouteAttempt) >= 0.8
        guard continuationPending || knownDeadEnd || exhaustedFreeBuffer else { return }
        lastRecoveryAttempt = Date()

        var junctionIndex: Int?
        var onward: [CLLocationCoordinate2D] = []
        var junctionID: Int64?
        var onwardReachesGoal = false
        if let saved = branchRecovery, points.indices.contains(saved.junctionIndex),
           saved.junctionIndex + 1 < points.count,
           meterDistance(points[saved.junctionIndex], saved.junction) < 1 {
            junctionIndex = saved.junctionIndex
            onward = saved.onward
            junctionID = saved.junctionID
            onwardReachesGoal = saved.onwardReachesGoal
            rememberRejected(saved.junction, first: saved.first)
        } else if !hasRideDestination {
            let reversed = Array(points.reversed())
            if let network = localRoadNetwork {
                let junctions = network.junctions(on: reversed,
                    approachHeading: bearing(endpoint, points[points.count - 2]),
                    maximumAhead: min(1200, total), branchLength: 300)
                for junction in junctions {
                    let alternatives = junction.allBranches.filter {
                        $0.direction != junction.planned && !isRejected($0)
                    }.sorted { roadLength($0.coordinates) > roadLength($1.coordinates) }
                    guard let alternative = alternatives.first,
                          let match = points.indices.dropLast().min(by: {
                            meterDistance(points[$0], junction.coordinate) <
                                meterDistance(points[$1], junction.coordinate)
                          }), meterDistance(points[match], junction.coordinate) <= 2 else { continue }
                    junctionIndex = match
                    junctionID = junction.id
                    onward = [points[match]] + Array(alternative.coordinates.dropFirst())
                    rememberRejected(points[match], first: points[match + 1])
                    break
                }
            }
            if junctionIndex == nil {
                var fallback = points.count - 2
                while fallback > 0 && total - routeDistances[fallback] < 180 { fallback -= 1 }
                junctionIndex = fallback
            }
        } else {
            let lower = min(originalProgressIndex, max(0, originalGuidedPath.count - 1))
            if lower < originalGuidedPath.count {
                for candidate in points.indices.dropLast().reversed() {
                    let p = points[candidate]
                    if let rejoin = (lower..<originalGuidedPath.count).first(where: {
                        meterDistance(originalGuidedPath[$0], p) <= 1
                    }), rejoin + 1 < originalGuidedPath.count {
                        junctionIndex = candidate
                        onward = [p] + Array(originalGuidedPath.dropFirst(rejoin + 1))
                        onwardReachesGoal = true
                        break
                    }
                }
            }
        }
        if junctionIndex == nil {
            // Even when the original route could not be matched to this
            // buffer, keep riding on verified geometry and retry the unchanged
            // destination from a known earlier road point.
            var fallback = points.count - 2
            while fallback > 0 && total - routeDistances[fallback] < 180 { fallback -= 1 }
            junctionIndex = fallback
        }
        guard let junctionIndex, junctionIndex + 1 < points.count else { return }
        let branch = Array(points.dropFirst(junctionIndex))
        let returnLeg = IndoorDeadEndRecovery.returnLeg(branch: branch, onward: onward)
        guard returnLeg.count > 1 else { return }
        let retreatDistance = roadLength(branch)
        let joined = appendRoad(Array(returnLeg.dropFirst()), to: points)
        guard joined.count > points.count else { return }
        cancelDetourSelection()
        clearTurnSignal()
        cancelJunctionPreload()
        cancelFreeRoute()
        continuationGeneration = UUID()
        continuationTask?.cancel(); continuationTask = nil
        continuationPending = destination != nil && !onwardReachesGoal
        continuationDestination = destination
        continuationWide = false
        continuationSide = 0
        lastContinuationAttempt = .distantPast
        branchRecovery = nil
        recoveryJunctionID = junctionID
        nearbyTurns = []
        recoveryUntil = total + retreatDistance
        points = joined
        resetRoutePanoramas(base: routeBaseMeters)
        message = "Sackgasse – automatische Wende"
    }

    @State private var carry = 0.0
    private func advance(now: Date) {
        let dt = min(0.25, max(0, now.timeIntervalSince(lastTick ?? now)))
        lastTick = now
        if mode == .video, let course = realVideoCourse {
            advanceRealVideo(course: course, now: now, dt: dt)
            return
        }
        if fullscreen, mode != .video, let rider = riderPosition ?? current {
            refreshRoadNetwork(at: rider)
            refreshMinimapRoads(at: rider)
            if let until = recoveryUntil, flightRouteAlong >= until - 0.5 {
                recoveryUntil = nil
                lastPassedJunction = recoveryJunctionID
                recoveryJunctionID = nil
                message = hasRideDestination ? "Weiter in Richtung Ziel" : "Weiterfahrt"
                lastJunctionCheck = .distantPast
            }
            recoverAtRoadEndIfNeeded()
            tryPendingRoadTurn(at: rider)
            if mode == .free && !guided && !continuationPending &&
                (routeDistances.last ?? 0) - flightRouteAlong < max(1_000, speed / 3.6 * 30) {
                extendRoad(from: points.last ?? rider)
            }
        }
        if fullscreen, continuationPending, let endpoint = points.last, let destination = continuationDestination {
            prepareRoadContinuation(from: endpoint, to: destination)
        }
        guard running, !routing, speed > 0 else {
            if player?.rate != 0 { player?.pause() }
            if fullscreen, mode != .video, let p = riderPosition ?? current { updateCamera(p) }
            return
        }
        let availableDistance = (routeDistances.last ?? 0) - (routeDistances.indices.contains(index) ? routeDistances[index] + carry : 0)
        let step = mode == .video ? speed / 3.6 * dt : min(speed / 3.6 * dt, max(0, availableDistance))
        // A selected turn never brakes the trainer at a junction.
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
            if (turnCompletionIndex.map { index >= $0 } ?? false) ||
                (turnCompletionDistance.map { flightRouteAlong >= $0 } ?? false) {
                clearTurnSignal()
                message = ""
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
                if pendingTurn != nil, turnHoldDistance != nil {
                    carry = 0
                } else if continuationPending {
                    recoverAtRoadEndIfNeeded()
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
        view.videoLayer.videoGravity = .resizeAspect
        view.videoLayer.player = player
        return view
    }
    func updateUIView(_ uiView: Surface, context: Context) {
        uiView.videoLayer.player = player
        uiView.videoLayer.videoGravity = .resizeAspect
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
