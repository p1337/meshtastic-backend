import Foundation
import SwiftUI
import UIKit
#if canImport(FoundationXML)
import FoundationXML
#endif
import CoreLocation
import MapKit
import UniformTypeIdentifiers

extension UTType {
    static let gpx = UTType(importedAs: "com.topografix.gpx", conformingTo: .xml)
    static let tcx = UTType(importedAs: "com.garmin.tcx", conformingTo: .xml)
    static let fit = UTType(importedAs: "com.garmin.fit", conformingTo: .data)
}

private struct LiveRideViewportFrames: Equatable {
    var map: CGRect?
    var controls: CGRect?
}

private struct LiveRideViewportFramesKey: PreferenceKey {
    static var defaultValue = LiveRideViewportFrames()
    static func reduce(value: inout LiveRideViewportFrames, nextValue: () -> LiveRideViewportFrames) {
        let next = nextValue()
        if let map = next.map { value.map = map }
        if let controls = next.controls { value.controls = controls }
    }
}

struct LiveRideMap: View {
    let coordinates: [CLLocationCoordinate2D]
    let trackID: UUID
    let plannedRoute: [CLLocationCoordinate2D]
    let plannedRouteRevision: Int
    let savedMarkers: [SavedMapMarker]
    let allowsRouteEditing: Bool
    let currentCoordinate: CLLocationCoordinate2D?
    let speedKmh: Double
    let distanceToNextManeuverMeters: Double?
    let courseDegrees: Double?
    let bottomOverlayHeight: CGFloat
    let cameraPresentation: CameraCockpitPresentation
    let cameraOverlayFrame: CGRect?
    let cockpitFrame: CGRect?
    let activeBikeName: String?
    let openBikeProfiles: () -> Void
    let onLongPress: (CLLocationCoordinate2D) -> Void
    let onRouteLineMove: (CLLocationCoordinate2D, Int) -> Void
    let onRouteMarkerMove: (UUID, CLLocationCoordinate2D) -> Void

    @AppStorage("rideMapZoomMeters") private var rideMapZoomMeters = 1_500.0
    @AppStorage("rideMapAutoZoom") private var rideMapAutoZoom = true
    @AppStorage("rideMapHeadingUp") private var rideMapHeadingUp = true
    @AppStorage("rideMap3DEnabled") private var rideMap3DEnabled = true
    @AppStorage("rideMapTiltDegrees") private var rideMapTiltDegrees = 30.0
    @AppStorage("rideMapTrafficEnabled") private var rideMapTrafficEnabled = false
    @AppStorage("rideMapStickToRoute") private var rideMapStickToRoute = false
    @AppStorage("rideMapLayer") private var rideMapLayerRaw = RideMapLayer.appleStandard.rawValue
    @State private var cameraRevision = 0
    @State private var manualZoomRevision = 0
    @State private var followsPosition = true
    @State private var controlsTopFraction: Double?
    @State private var mapViewportFrame: CGRect?
    private let mapControlHitSize: CGFloat = 90
    private let mapControlVisualSize: CGFloat = 50

    // Leave room for the home indicator and, on OSM maps, the separate attribution link.
    private var mapControlsBottomPadding: CGFloat { selectedMapLayer.usesOSMData ? 28 : 18 }
    private let attributionBottomPadding: CGFloat = 4

    private var effectiveZoomMeters: Double {
        guard rideMapAutoZoom else { return rideMapZoomMeters }
        return MapCameraPolicy.automaticZoomMeters(
            savedZoomMeters: rideMapZoomMeters,
            speedKmh: speedKmh,
            distanceToNextManeuverMeters: distanceToNextManeuverMeters
        )
    }

    var body: some View {
        observedPreferences
            .accessibilityLabel("Live-Fahrtkarte mit aktueller Position und gefahrenem Track")
    }

    private var layeredMap: some View {
        mapSurface
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                GeometryReader { geo in
                    Color.clear.preference(
                        key: LiveRideViewportFramesKey.self,
                        value: LiveRideViewportFrames(map: geo.frame(in: .global))
                    )
                }
            }
            .overlay(alignment: .bottomTrailing) { mapAttribution }
            .overlay(alignment: .bottom) { bottomMapControls }
            .onPreferenceChange(LiveRideViewportFramesKey.self) { frames in
                guard let map = frames.map, let controls = frames.controls,
                      map.height > 0 else { return }
                if mapViewportFrame != map { mapViewportFrame = map }
                let fraction = Double((controls.minY - map.minY) / map.height)
                guard fraction.isFinite, fraction > 0, fraction < 1 else { return }
                if let previous = controlsTopFraction, abs(previous - fraction) < 0.001 { return }
                controlsTopFraction = fraction
                if followsPosition { recenter() }
            }
    }

    private var interactiveMap: some View {
        layeredMap
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in
                followsPosition = false
            })
            .simultaneousGesture(MagnifyGesture().onChanged { _ in
                followsPosition = false
            })
            .onAppear {
                if selectedMapLayer == .openCycleMap, RideMapLayer.openCycleMapKey == nil {
                    rideMapLayerRaw = RideMapLayer.appleStandard.rawValue
                }
                recenter()
            }
    }

    private var observedPreferences: some View {
        // The camera target is a value derived from the latest complete
        // location and preferences. Never set the native map camera once
        // each for latitude, longitude, speed, course and maneuver distance.
        interactiveMap
            .onChange(of: rideMapLayerRaw) { _, _ in recenter() }
            .onChange(of: cameraPresentation) { _, _ in
                followsPosition = true
                recenter()
            }
            .onChange(of: cameraOverlayFrame) { _, frame in
                if frame != nil && !followsPosition {
                    followsPosition = true
                    recenter()
                }
            }
    }

    @ViewBuilder private var mapAttribution: some View {
        if selectedMapLayer.usesOSMData, let url = URL(string: selectedMapLayer.attributionURL) {
            Link(destination: url) {
                Text(selectedMapLayer.attribution)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.black.opacity(0.78), in: Capsule())
            }
            .padding(.trailing, 4)
            .padding(.bottom, attributionBottomPadding)
        }
    }

    private var bottomMapControls: some View {
        VStack(spacing: 2) {
            HStack(spacing: 4) {
                mapButton(systemImage: "minus", accessibilityLabel: "Karte verkleinern") {
                    rideMapZoomMeters = min(10_000, rideMapZoomMeters * 1.5)
                    if followsPosition { recenter() }
                    else { requestManualZoom() }
                }
                mapButton(systemImage: "scope", accessibilityLabel: "Fahrrad auf der Karte zentrieren", foreground: followsPosition ? .orange : .white) {
                    followsPosition = true
                    recenter()
                }
                mapButton(systemImage: "plus", accessibilityLabel: "Karte vergrößern") {
                    rideMapZoomMeters = max(250, rideMapZoomMeters / 1.5)
                    if followsPosition { recenter() }
                    else { requestManualZoom() }
                }
            }
            Button(action: openBikeProfiles) {
                Text(activeBikeName ?? "Fahrrad wählen")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .truncationMode(.tail)
                    .modifier(RideGlyphContrast())
                    .padding(.horizontal, 12)
                    // Compact visible text, but a wide, independently tappable row.
                    .frame(minWidth: 140, maxWidth: 260, minHeight: 32, maxHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(RideHapticPlainButtonStyle())
            .accessibilityLabel("Aktives Fahrradprofil")
            .accessibilityValue(activeBikeName ?? "Keines")
            .accessibilityHint("Fahrradprofil auswählen")
        }
        .padding(.horizontal, 4)
        .background {
            GeometryReader { geo in
                Color.clear.preference(
                    key: LiveRideViewportFramesKey.self,
                    value: LiveRideViewportFrames(controls: geo.frame(in: .global))
                )
            }
        }
        .padding(.bottom, mapControlsBottomPadding)
    }

    @ViewBuilder
    private var mapSurface: some View {
        switch selectedMapLayer {
        case .openStreetMap:
            RasterRideMap(
                providerID: selectedMapLayer.rawValue,
                tileTemplate: "https://tile.openstreetmap.org/{z}/{x}/{y}.png",
                nativeStyle: .standard,
                coordinates: coordinates,
                trackID: trackID,
                plannedRoute: plannedRoute,
                plannedRouteRevision: plannedRouteRevision,
                savedMarkers: savedMarkers,
                allowsRouteEditing: allowsRouteEditing,
                currentCoordinate: currentCoordinate,
                courseDegrees: courseDegrees,
                cameraTarget: rasterCameraTarget,
                cameraDocked: cameraPresentation == .docked,
                cameraRevision: cameraRevision,
                manualZoomRevision: manualZoomRevision,
                manualZoomMeters: rideMapZoomMeters,
                showsTraffic: showsTrafficOnCurrentLayer,
                onLongPress: onLongPress,
                onRouteLineMove: onRouteLineMove,
                onRouteMarkerMove: onRouteMarkerMove,
                followsPosition: $followsPosition
            )
        case .cycleOSM:
            RasterRideMap(
                providerID: selectedMapLayer.rawValue,
                tileTemplate: "https://{s}.tile-cyclosm.openstreetmap.fr/cyclosm/{z}/{x}/{y}.png",
                nativeStyle: .standard,
                coordinates: coordinates,
                trackID: trackID,
                plannedRoute: plannedRoute,
                plannedRouteRevision: plannedRouteRevision,
                savedMarkers: savedMarkers,
                allowsRouteEditing: allowsRouteEditing,
                currentCoordinate: currentCoordinate,
                courseDegrees: courseDegrees,
                cameraTarget: rasterCameraTarget,
                cameraDocked: cameraPresentation == .docked,
                cameraRevision: cameraRevision,
                manualZoomRevision: manualZoomRevision,
                manualZoomMeters: rideMapZoomMeters,
                showsTraffic: showsTrafficOnCurrentLayer,
                onLongPress: onLongPress,
                onRouteLineMove: onRouteLineMove,
                onRouteMarkerMove: onRouteMarkerMove,
                followsPosition: $followsPosition
            )
        case .openCycleMap:
            if let openCycleMapKey = RideMapLayer.openCycleMapKey {
                RasterRideMap(
                    providerID: selectedMapLayer.rawValue,
                    tileTemplate: "https://tile.thunderforest.com/cycle/{z}/{x}/{y}.png?apikey=\(openCycleMapKey)",
                    nativeStyle: .standard,
                    coordinates: coordinates,
                    trackID: trackID,
                    plannedRoute: plannedRoute,
                    plannedRouteRevision: plannedRouteRevision,
                    savedMarkers: savedMarkers,
                    allowsRouteEditing: allowsRouteEditing,
                    currentCoordinate: currentCoordinate,
                    courseDegrees: courseDegrees,
                    cameraTarget: rasterCameraTarget,
                    cameraDocked: cameraPresentation == .docked,
                    cameraRevision: cameraRevision,
                manualZoomRevision: manualZoomRevision,
                manualZoomMeters: rideMapZoomMeters,
                    showsTraffic: showsTrafficOnCurrentLayer,
                    onLongPress: onLongPress,
                    onRouteLineMove: onRouteLineMove,
                    onRouteMarkerMove: onRouteMarkerMove,
                    followsPosition: $followsPosition
                )
            } else {
                appleMap
            }
        default:
            appleMap
        }
    }

    private var appleMap: some View {
        RasterRideMap(
            providerID: selectedMapLayer.rawValue,
            tileTemplate: nil,
            nativeStyle: nativeMapStyle,
            coordinates: coordinates,
            trackID: trackID,
            plannedRoute: plannedRoute,
            plannedRouteRevision: plannedRouteRevision,
            savedMarkers: savedMarkers,
            allowsRouteEditing: allowsRouteEditing,
            currentCoordinate: currentCoordinate,
            courseDegrees: courseDegrees,
            cameraTarget: rasterCameraTarget,
            cameraDocked: cameraPresentation == .docked,
            cameraRevision: cameraRevision,
                manualZoomRevision: manualZoomRevision,
                manualZoomMeters: rideMapZoomMeters,
            showsTraffic: showsTrafficOnCurrentLayer,
            onLongPress: onLongPress,
            onRouteLineMove: onRouteLineMove,
            onRouteMarkerMove: onRouteMarkerMove,
            followsPosition: $followsPosition
        )
    }

    private var nativeMapStyle: NativeRideMapStyle {
        switch selectedMapLayer {
        case .appleSatellite: .imagery
        case .appleHybrid: .hybrid
        default: .standard
        }
    }

    private var selectedMapLayer: RideMapLayer {
        RideMapLayer(rawValue: rideMapLayerRaw) ?? .appleStandard
    }

    private var showsTrafficOnCurrentLayer: Bool {
        rideMapTrafficEnabled && !selectedMapLayer.usesOSMData
    }

    @ViewBuilder
    private func mapButton(
        systemImage: String,
        accessibilityLabel: String,
        foreground: Color = .orange,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(foreground)
                .frame(maxWidth: .infinity)
                .frame(height: mapControlHitSize)
                .modifier(RideGlassPanel())
                .contentShape(Rectangle())
        }
        .buttonStyle(RideHapticPlainButtonStyle())
        .accessibilityLabel(accessibilityLabel)
    }

    private func requestManualZoom() { manualZoomRevision &+= 1 }

    private func recenter() { cameraRevision &+= 1 }

    private var normalizedCameraOcclusion: CGRect? {
        guard let map = mapViewportFrame, let overlay = cameraOverlayFrame,
              map.width > 0, map.height > 0 else { return nil }
        let visible = map.intersection(overlay)
        guard !visible.isNull, !visible.isEmpty else { return nil }
        return CGRect(x: (visible.minX - map.minX) / map.width,
                      y: (visible.minY - map.minY) / map.height,
                      width: visible.width / map.width,
                      height: visible.height / map.height)
    }

    private var cockpitBottomFraction: CGFloat? {
        guard let map = mapViewportFrame, let cockpit = cockpitFrame, map.height > 0 else { return nil }
        return min(1, max(0, (cockpit.maxY - map.minY) / map.height))
    }

    private var rasterCameraTarget: RasterCameraTarget? {
        guard followsPosition, let currentCoordinate else { return nil }
        let travelBearing = travelBearingDegrees
        let heading = rideMapHeadingUp ? travelBearing ?? 0 : 0
        let screenTopBearing = rideMapHeadingUp ? travelBearing ?? 0 : 0
        let center = coordinate(
            from: currentCoordinate,
            bearingDegrees: screenTopBearing,
            distanceMeters: MapCameraPolicy.lookAheadDistance(
                zoomMeters: effectiveZoomMeters,
                is3D: rideMap3DEnabled
            )
        )
        let pitch = CGFloat(MapCameraPolicy.pitchDegrees(
            is3DEnabled: rideMap3DEnabled,
            visualTiltDegrees: rideMapTiltDegrees
        ))
        return RasterCameraTarget(
            center: center,
            riderCoordinate: currentCoordinate,
            distance: effectiveZoomMeters,
            heading: heading,
            pitch: pitch,
            bottomOverlayHeight: bottomOverlayHeight,
            controlsTopFraction: controlsTopFraction,
            cameraOcclusion: normalizedCameraOcclusion,
            cockpitBottomFraction: cameraPresentation == .compact ? nil : cockpitBottomFraction
        )
    }

    private var travelBearingDegrees: Double? {
        if let courseDegrees, courseDegrees >= 0 { return courseDegrees }
        if coordinates.count >= 2,
           let previous = coordinates.dropLast().last,
           let current = coordinates.last {
            return bearing(from: previous, to: current)
        }
        guard let currentCoordinate, plannedRoute.count >= 2 else { return nil }
        let nearestIndex = plannedRoute.indices.min { left, right in
            squaredDistance(plannedRoute[left], currentCoordinate)
                < squaredDistance(plannedRoute[right], currentCoordinate)
        }
        guard let nearestIndex, nearestIndex + 1 < plannedRoute.count else { return nil }
        for nextIndex in (nearestIndex + 1)..<plannedRoute.count {
            let candidate = plannedRoute[nextIndex]
            if CLLocation(latitude: currentCoordinate.latitude, longitude: currentCoordinate.longitude)
                .distance(from: CLLocation(latitude: candidate.latitude, longitude: candidate.longitude)) >= 10 {
                return bearing(from: currentCoordinate, to: candidate)
            }
        }
        return nil
    }

    private var displayedCoordinate: CLLocationCoordinate2D? {
        guard let currentCoordinate else { return nil }
        guard rideMapStickToRoute, plannedRoute.count > 1 else {
            return currentCoordinate
        }
        return snappedCoordinate(
            currentCoordinate,
            to: plannedRoute,
            maximumDistanceMeters: 50
        ) ?? currentCoordinate
    }

    private func snappedCoordinate(
        _ position: CLLocationCoordinate2D,
        to route: [CLLocationCoordinate2D],
        maximumDistanceMeters: Double
    ) -> CLLocationCoordinate2D? {
        let earthRadius = 6_378_137.0
        let referenceLatitude = position.latitude * .pi / 180
        func local(_ coordinate: CLLocationCoordinate2D) -> (x: Double, y: Double) {
            (
                (coordinate.longitude - position.longitude) * .pi / 180
                    * earthRadius * cos(referenceLatitude),
                (coordinate.latitude - position.latitude) * .pi / 180 * earthRadius
            )
        }

        var nearest: (coordinate: CLLocationCoordinate2D, distance: Double)?
        for index in 0..<(route.count - 1) {
            let start = route[index]
            let end = route[index + 1]
            let a = local(start)
            let b = local(end)
            let dx = b.x - a.x
            let dy = b.y - a.y
            let squaredLength = dx * dx + dy * dy
            guard squaredLength > 0 else { continue }
            let fraction = max(0, min(1, -(a.x * dx + a.y * dy) / squaredLength))
            let x = a.x + fraction * dx
            let y = a.y + fraction * dy
            let distance = hypot(x, y)
            if nearest == nil || distance < nearest!.distance {
                nearest = (
                    CLLocationCoordinate2D(
                        latitude: start.latitude + fraction * (end.latitude - start.latitude),
                        longitude: start.longitude + fraction * (end.longitude - start.longitude)
                    ),
                    distance
                )
            }
        }
        guard let nearest, nearest.distance <= maximumDistanceMeters else { return nil }
        return nearest.coordinate
    }

    private func squaredDistance(
        _ left: CLLocationCoordinate2D,
        _ right: CLLocationCoordinate2D
    ) -> Double {
        let latitude = left.latitude - right.latitude
        let longitude = left.longitude - right.longitude
        return latitude * latitude + longitude * longitude
    }

    private func bearing(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) -> Double {
        let originLatitude = origin.latitude * .pi / 180
        let destinationLatitude = destination.latitude * .pi / 180
        let deltaLongitude = (destination.longitude - origin.longitude) * .pi / 180
        let y = sin(deltaLongitude) * cos(destinationLatitude)
        let x = cos(originLatitude) * sin(destinationLatitude)
            - sin(originLatitude) * cos(destinationLatitude) * cos(deltaLongitude)
        let degrees = atan2(y, x) * 180 / .pi
        return degrees < 0 ? degrees + 360 : degrees
    }

    private func coordinate(
        from origin: CLLocationCoordinate2D,
        bearingDegrees: Double,
        distanceMeters: Double
    ) -> CLLocationCoordinate2D {
        let earthRadius = 6_378_137.0
        let angularDistance = distanceMeters / earthRadius
        let bearing = bearingDegrees * .pi / 180
        let latitude = origin.latitude * .pi / 180
        let longitude = origin.longitude * .pi / 180
        let resultLatitude = asin(
            sin(latitude) * cos(angularDistance)
                + cos(latitude) * sin(angularDistance) * cos(bearing)
        )
        let resultLongitude = longitude + atan2(
            sin(bearing) * sin(angularDistance) * cos(latitude),
            cos(angularDistance) - sin(latitude) * sin(resultLatitude)
        )
        return CLLocationCoordinate2D(
            latitude: resultLatitude * 180 / .pi,
            longitude: resultLongitude * 180 / .pi
        )
    }
}

enum RideMapLayer: String, CaseIterable, Identifiable {
    case appleStandard
    case appleSatellite
    case appleHybrid
    case openStreetMap
    case cycleOSM
    case openCycleMap

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleStandard: "Apple Karte"
        case .appleSatellite: "Apple Satellit"
        case .appleHybrid: "Apple Hybrid"
        case .openStreetMap: "OpenStreetMap"
        case .cycleOSM: "OSM Fahrrad · CyclOSM"
        case .openCycleMap: "OpenCycleMap"
        }
    }

    var systemImage: String {
        switch self {
        case .appleStandard: "map"
        case .appleSatellite: "globe.americas.fill"
        case .appleHybrid: "square.2.layers.3d"
        case .openStreetMap: "signpost.right.and.left"
        case .cycleOSM, .openCycleMap: "bicycle"
        }
    }

    var usesOSMData: Bool {
        self == .openStreetMap || self == .cycleOSM || self == .openCycleMap
    }

    var attribution: String {
        switch self {
        case .openStreetMap: "© OpenStreetMap contributors"
        case .cycleOSM: "CyclOSM · © OpenStreetMap contributors"
        case .openCycleMap: "Maps © Thunderforest · Data © OpenStreetMap contributors"
        default: ""
        }
    }

    var attributionURL: String {
        switch self {
        case .cycleOSM: "https://www.cyclosm.org/"
        case .openCycleMap: "https://www.thunderforest.com/terms/"
        default: "https://www.openstreetmap.org/copyright"
        }
    }

    static var openCycleMapKey: String? {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "THUNDERFOREST_API_KEY") as? String,
              key.count == 32,
              key.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return key
    }

    static var availableLayers: [RideMapLayer] {
        allCases.filter { layer in
            layer != .openCycleMap || openCycleMapKey != nil
        }
    }
}

enum GPXParser {
    static func loadDocument(_ url: URL) throws -> GPXDocument {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile != false else {
            throw NSError(domain: "Streckenschmiede", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Die Auswahl ist keine GPX-Datei"])
        }
        if let fileSize = values.fileSize, fileSize > GPXCodec.maximumByteCount {
            throw NSError(domain: "Streckenschmiede", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "GPX-Datei ist größer als 50 MB"])
        }
        let data = try Data(contentsOf: url)
        return try GPXCodec.parse(data: data)
    }

    static func load(_ url: URL) throws -> [CLLocationCoordinate2D] {
        try loadDocument(url).primaryRoutePoints.map {
            CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
        }
    }
}

enum RideRouteFileLoader {
    static func loadDocument(_ url: URL) throws -> GPXDocument {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile != false else {
            throw RideFileImportError.unsupportedFormat
        }
        if let fileSize = values.fileSize, fileSize > RideFileImporter.maximumByteCount {
            throw RideFileImportError.fileTooLarge
        }
        let data = try Data(contentsOf: url)
        return try RideFileImporter.decode(data, fileExtension: url.pathExtension)
    }
}

struct RouteMap: View {
    let coordinates: [CLLocationCoordinate2D]
    var activeCoordinate: CLLocationCoordinate2D? = nil
    var height: CGFloat = 300
    var isInteractive = true

    private var initialCamera: MapCameraPosition {
        guard let first = coordinates.first else { return .automatic }
        if coordinates.count == 1 {
            return .region(MKCoordinateRegion(
                center: first,
                latitudinalMeters: 1_000,
                longitudinalMeters: 1_000
            ))
        }
        // Fit the imported route, not the user's current GPS position.
        let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
        return .rect(line.boundingMapRect)
    }

    var body: some View {
        Map(
            initialPosition: initialCamera,
            interactionModes: isInteractive ? .all : []
        ) {
            if coordinates.count > 1 {
                MapPolyline(coordinates: coordinates)
                    .stroke(.orange, lineWidth: 5)
            }
            if let start = coordinates.first {
                Annotation("Start", coordinate: start) {
                    Image(systemName: "flag.fill")
                        .foregroundStyle(.orange)
                        .padding(7)
                        .background(.black.opacity(0.85), in: Circle())
                }
            }
            if coordinates.count > 1, let finish = coordinates.last {
                Annotation("Ziel", coordinate: finish) {
                    Image(systemName: "flag.checkered")
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(.black.opacity(0.85), in: Circle())
                }
            }
            if let activeCoordinate {
                Annotation("Videoposition", coordinate: activeCoordinate, anchor: .center) {
                    ZStack {
                        Circle()
                            .fill(.black.opacity(0.82))
                            .frame(width: 34, height: 34)
                        Circle()
                            .fill(.cyan)
                            .frame(width: 18, height: 18)
                        Circle()
                            .stroke(.white, lineWidth: 3)
                            .frame(width: 18, height: 18)
                    }
                    .shadow(radius: 4)
                    .accessibilityLabel("Position im Video")
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic))
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityLabel(
            activeCoordinate == nil
                ? "Streckenkarte mit Start und Ziel"
                : "Streckenkarte mit Start, Ziel und aktueller Videoposition"
        )
    }
}

// Shared clear-glass design: only the rim reflects light; the map stays sharp.
struct RideClearGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    var interactive = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content
            .background(reduceTransparency ? Color.black.opacity(0.75) : Color.clear, in: shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.90), .white.opacity(0.22), .black.opacity(0.40), .white.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1.5
                )
                .overlay(shape.inset(by: 2).strokeBorder(.white.opacity(0.16), lineWidth: 0.75))
                .allowsHitTesting(false)
            }
            .contentShape(shape)
    }
}

struct RideGlyphContrast: ViewModifier {
    func body(content: Content) -> some View {
        content
            .shadow(color: .black, radius: 1, x: 1, y: 1)
            .shadow(color: .black, radius: 1, x: -1, y: -1)
            .shadow(color: .black.opacity(0.95), radius: 3, x: 0, y: 2)
            .shadow(color: .black.opacity(0.85), radius: 5, x: 0, y: 0)
    }
}

@MainActor
enum RideHaptics {
    private static let tapGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let increaseGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let decreaseGenerator = UIImpactFeedbackGenerator(style: .soft)
    static func tap() {
        tapGenerator.impactOccurred(intensity: 0.65)
        tapGenerator.prepare()
    }
    private static var lastSpeedStep = Date.distantPast
    static func speedStep(increasing: Bool) {
        let now = Date()
        guard now.timeIntervalSince(lastSpeedStep) >= 0.045 else { return }
        lastSpeedStep = now
        let generator = increasing ? increaseGenerator : decreaseGenerator
        generator.impactOccurred(intensity: increasing ? 0.85 : 0.45)
        generator.prepare()
    }
}

struct RidePressFeedback: ViewModifier {
    let pressed: Bool
    func body(content: Content) -> some View {
        content.onChange(of: pressed) { _, value in
            if value { RideHaptics.tap() }
        }
    }
}

struct RideHapticPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(RidePressFeedback(pressed: configuration.isPressed))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}

struct RideGlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(RideGlyphContrast())
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true))
            .modifier(RidePressFeedback(pressed: configuration.isPressed))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}

struct RideGlassControl: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(RideGlyphContrast())
            .modifier(RideClearGlass(shape: Circle(), interactive: true))
    }
}

private struct RideGlassPanel: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(RideGlyphContrast())
            .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 19, style: .continuous), interactive: true))
    }
}


// One consistent outline, no nested glass layers. Native accessibility
// semantics are retained for switches and adjustable sliders.
struct RideGlassToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 10)
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().strokeBorder(configuration.isOn ? Color.orange : Color.white.opacity(0.55), lineWidth: 1.5)
                Circle()
                    .fill(configuration.isOn ? Color.orange : Color.white.opacity(0.75))
                    .frame(width: 24, height: 24)
                    .modifier(RideGlyphContrast())
                    .padding(4)
            }
            .frame(width: 58, height: 34)
        }
        .contentShape(Rectangle())
        .onTapGesture { RideHaptics.tap(); withAnimation(.easeInOut(duration: 0.15)) { configuration.isOn.toggle() } }
        .accessibilityElement(children: .combine)
        .accessibilityValue(configuration.isOn ? "Ein" : "Aus")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { RideHaptics.tap(); configuration.isOn.toggle() }
    }
}

struct RideGlassSlider: View {
    @Binding var value: Double
    let bounds: ClosedRange<Double>
    let step: Double
    @Environment(\.isEnabled) private var isEnabled
    @State private var lastHapticStep: Int?

    init(value: Binding<Double>, in bounds: ClosedRange<Double>, step: Double = 0) {
        self._value = value
        self.bounds = bounds
        self.step = step
    }

    private var fraction: Double {
        min(1, max(0, (value - bounds.lowerBound) / max(bounds.upperBound - bounds.lowerBound, 0.000001)))
    }

    private func setFraction(_ input: Double) {
        let span = bounds.upperBound - bounds.lowerBound
        let raw = bounds.lowerBound + min(1, max(0, input)) * span
        let adjusted = step > 0 ? bounds.lowerBound + ((raw - bounds.lowerBound) / step).rounded() * step : raw
        value = min(bounds.upperBound, max(bounds.lowerBound, adjusted))
    }

    var body: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.width - 30)
            let offset = CGFloat(fraction) * travel
            ZStack(alignment: .leading) {
                Capsule()
                    .strokeBorder(Color.white.opacity(0.55), lineWidth: 1.3)
                    .frame(height: 8)
                    .padding(.horizontal, 15)
                Capsule()
                    .fill(Color.orange.opacity(0.85))
                    .frame(width: max(0, offset), height: 4)
                    .padding(.leading, 15)
                Circle()
                    .fill(Color.clear)
                    .frame(width: 30, height: 30)
                    .modifier(RideClearGlass(shape: Circle(), interactive: true))
                    .overlay {
                        Circle().fill(Color.orange).frame(width: 9, height: 9)
                            .modifier(RideGlyphContrast())
                    }
                    .offset(x: offset)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                guard isEnabled else { return }
                let position = Double((event.location.x - 15) / travel)
                setFraction(position)
                let tick = Int((fraction * 20).rounded())
                if lastHapticStep == nil { RideHaptics.tap() }
                else if lastHapticStep != tick { RideHaptics.speedStep(increasing: tick > (lastHapticStep ?? tick)) }
                lastHapticStep = tick
            }.onEnded { _ in lastHapticStep = nil })
        }
        .frame(height: 44)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(String(format: "%.2f", value))
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            let delta = step > 0 ? step : (bounds.upperBound - bounds.lowerBound) / 100
            let span = max(bounds.upperBound - bounds.lowerBound, 0.000001)
            switch direction {
            case .increment: setFraction(fraction + delta / span)
            case .decrement: setFraction(fraction - delta / span)
            @unknown default: break
            }
        }
    }
}
