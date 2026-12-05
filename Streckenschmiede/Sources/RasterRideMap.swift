import Foundation
import MapKit
import SwiftUI

struct RasterCameraTarget: Equatable {
    let center: CLLocationCoordinate2D
    let riderCoordinate: CLLocationCoordinate2D
    let distance: CLLocationDistance
    let heading: CLLocationDirection
    let pitch: CGFloat
    let bottomOverlayHeight: CGFloat

    static func == (left: RasterCameraTarget, right: RasterCameraTarget) -> Bool {
        left.center.latitude == right.center.latitude
            && left.center.longitude == right.center.longitude
            && left.riderCoordinate.latitude == right.riderCoordinate.latitude
            && left.riderCoordinate.longitude == right.riderCoordinate.longitude
            && left.distance == right.distance
            && left.heading == right.heading
            && left.pitch == right.pitch
            && left.bottomOverlayHeight == right.bottomOverlayHeight
    }
}

enum NativeRideMapStyle {
    case standard
    case imagery
    case hybrid
}

struct RasterRideMap: UIViewRepresentable {
    let providerID: String
    let tileTemplate: String?
    let nativeStyle: NativeRideMapStyle
    let coordinates: [CLLocationCoordinate2D]
    let plannedRoute: [CLLocationCoordinate2D]
    let savedMarkers: [SavedMapMarker]
    let allowsRouteEditing: Bool
    let currentCoordinate: CLLocationCoordinate2D?
    let courseDegrees: Double?
    let cameraTarget: RasterCameraTarget?
    let cameraRevision: Int
    let showsTraffic: Bool
    let onLongPress: (CLLocationCoordinate2D) -> Void
    let onRouteLineMove: (CLLocationCoordinate2D, Int) -> Void
    let onRouteMarkerMove: (UUID, CLLocationCoordinate2D) -> Void
    @Binding var followsPosition: Bool
    @Binding var riderProjection: CGPoint?
    @Binding var riderRotation: Double

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.showsCompass = false
        mapView.showsScale = true
        mapView.showsTraffic = showsTraffic
        mapView.isRotateEnabled = true
        mapView.isPitchEnabled = true
        let longPress = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleLongPress(_:))
        )
        longPress.minimumPressDuration = 0.65
        longPress.allowableMovement = .greatestFiniteMagnitude
        longPress.cancelsTouchesInView = false
        longPress.delegate = context.coordinator
        mapView.addGestureRecognizer(longPress)
        let compass = MKCompassButton(mapView: mapView)
        compass.compassVisibility = .visible
        compass.translatesAutoresizingMaskIntoConstraints = false
        mapView.addSubview(compass)
        NSLayoutConstraint.activate([
            compass.leadingAnchor.constraint(equalTo: mapView.safeAreaLayoutGuide.leadingAnchor, constant: 10),
            compass.topAnchor.constraint(equalTo: mapView.safeAreaLayoutGuide.topAnchor, constant: -18)
        ])
        context.coordinator.installMapStyle(on: mapView)
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.parent = self
        mapView.showsTraffic = showsTraffic
        context.coordinator.installMapStyle(on: mapView)
        context.coordinator.updatePolylines(on: mapView)
        context.coordinator.updatePosition(on: mapView)
        context.coordinator.updateSavedMarkers(on: mapView)
        context.coordinator.applyCameraIfNeeded(on: mapView)
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: RasterRideMap
        private var installedProviderID: String?
        private var tileOverlay: PolicyTileOverlay?
        private var routeOverlay: MKPolyline?
        private var trackOverlay: MKPolyline?
        private var positionAnnotation: RidePositionAnnotation?
        private var markerAnnotations: [MapMarkerAnnotation] = []
        private var routeDragAnnotation: RouteDragAnnotation?
        private var isDraggingRouteLine = false
        private var routeDragInsertionIndex = 0
        private var lastRouteSignature: Int?
        private var lastTrackCount = -1
        private var lastMarkerSignature: Int?
        private var lastCameraRevision = -1
        private var lastCameraBounds: CGSize = .zero

        init(parent: RasterRideMap) {
            self.parent = parent
        }

        func installMapStyle(on mapView: MKMapView) {
            guard installedProviderID != parent.providerID else { return }
            if let tileOverlay { mapView.removeOverlay(tileOverlay) }
            tileOverlay = nil
            switch parent.nativeStyle {
            case .standard:
                mapView.preferredConfiguration = MKStandardMapConfiguration(
                    elevationStyle: .realistic
                )
            case .imagery:
                mapView.preferredConfiguration = MKImageryMapConfiguration(
                    elevationStyle: .realistic
                )
            case .hybrid:
                mapView.preferredConfiguration = MKHybridMapConfiguration(
                    elevationStyle: .realistic
                )
            }
            if let tileTemplate = parent.tileTemplate {
                let overlay = PolicyTileOverlay(urlTemplate: tileTemplate)
                overlay.canReplaceMapContent = true
                overlay.minimumZ = 0
                overlay.maximumZ = 19
                mapView.addOverlay(overlay, level: .aboveLabels)
                tileOverlay = overlay
            }
            installedProviderID = parent.providerID
        }

        func updatePolylines(on mapView: MKMapView) {
            let routeSignature = coordinateSignature(parent.plannedRoute)
            if lastRouteSignature != routeSignature {
                if let routeOverlay { mapView.removeOverlay(routeOverlay) }
                routeOverlay = parent.plannedRoute.count > 1
                    ? MKPolyline(coordinates: parent.plannedRoute, count: parent.plannedRoute.count)
                    : nil
                if let routeOverlay { mapView.addOverlay(routeOverlay, level: .aboveLabels) }
                lastRouteSignature = routeSignature
            }
            if lastTrackCount != parent.coordinates.count {
                if let trackOverlay { mapView.removeOverlay(trackOverlay) }
                trackOverlay = parent.coordinates.count > 1
                    ? MKPolyline(coordinates: parent.coordinates, count: parent.coordinates.count)
                    : nil
                if let trackOverlay { mapView.addOverlay(trackOverlay, level: .aboveLabels) }
                lastTrackCount = parent.coordinates.count
            }
        }

        private func coordinateSignature(_ coordinates: [CLLocationCoordinate2D]) -> Int {
            var hasher = Hasher()
            hasher.combine(coordinates.count)
            for coordinate in coordinates {
                hasher.combine(Int64((coordinate.latitude * 1_000_000).rounded()))
                hasher.combine(Int64((coordinate.longitude * 1_000_000).rounded()))
            }
            return hasher.finalize()
        }

        func updatePosition(on mapView: MKMapView) {
            guard let coordinate = parent.currentCoordinate else {
                if let positionAnnotation { mapView.removeAnnotation(positionAnnotation) }
                positionAnnotation = nil
                return
            }
            if let positionAnnotation {
                positionAnnotation.coordinate = coordinate
                positionAnnotation.courseDegrees = parent.courseDegrees
            } else {
                let annotation = RidePositionAnnotation(
                    coordinate: coordinate,
                    courseDegrees: parent.courseDegrees
                )
                positionAnnotation = annotation
                mapView.addAnnotation(annotation)
            }
            updatePositionRotation(on: mapView)
            publishRiderProjection(on: mapView)
        }

        func updateSavedMarkers(on mapView: MKMapView) {
            var hasher = Hasher()
            hasher.combine(parent.savedMarkers.count)
            for marker in parent.savedMarkers {
                hasher.combine(marker.id)
                hasher.combine(marker.title)
                hasher.combine(marker.kind.rawValue)
                hasher.combine(Int64((marker.latitude * 1_000_000).rounded()))
                hasher.combine(Int64((marker.longitude * 1_000_000).rounded()))
            }
            let signature = hasher.finalize()
            guard signature != lastMarkerSignature else { return }
            mapView.removeAnnotations(markerAnnotations)
            markerAnnotations = parent.savedMarkers.map {
                MapMarkerAnnotation(marker: $0)
            }
            mapView.addAnnotations(markerAnnotations)
            lastMarkerSignature = signature
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard let mapView = recognizer.view as? MKMapView else { return }
            let touchPoint = recognizer.location(in: mapView)
            let coordinate = mapView.convert(
                touchPoint,
                toCoordinateFrom: mapView
            )
            guard coordinate.latitude.isFinite,
                  coordinate.longitude.isFinite,
                  (-90...90).contains(coordinate.latitude),
                  (-180...180).contains(coordinate.longitude) else { return }
            switch recognizer.state {
            case .began:
                if let segmentIndex = plannedRouteSegment(near: touchPoint, on: mapView) {
                    isDraggingRouteLine = true
                    routeDragInsertionIndex = insertionIndex(
                        atRouteSegment: segmentIndex,
                        on: mapView
                    )
                    parent.followsPosition = false
                    let annotation = RouteDragAnnotation(coordinate: coordinate)
                    routeDragAnnotation = annotation
                    mapView.addAnnotation(annotation)
                } else {
                    parent.onLongPress(coordinate)
                }
            case .changed:
                routeDragAnnotation?.coordinate = coordinate
            case .ended:
                guard isDraggingRouteLine else { return }
                finishRouteLineDrag(on: mapView, coordinate: coordinate, commit: true)
            case .cancelled, .failed:
                finishRouteLineDrag(on: mapView, coordinate: coordinate, commit: false)
            default:
                break
            }
        }

        private func finishRouteLineDrag(
            on mapView: MKMapView,
            coordinate: CLLocationCoordinate2D,
            commit: Bool
        ) {
            if let routeDragAnnotation { mapView.removeAnnotation(routeDragAnnotation) }
            routeDragAnnotation = nil
            guard isDraggingRouteLine else { return }
            isDraggingRouteLine = false
            if commit { parent.onRouteLineMove(coordinate, routeDragInsertionIndex) }
        }

        private func plannedRouteSegment(
            near point: CGPoint,
            on mapView: MKMapView
        ) -> Int? {
            guard parent.allowsRouteEditing, parent.plannedRoute.count > 1 else { return nil }
            var previous = mapView.convert(parent.plannedRoute[0], toPointTo: mapView)
            var best: (index: Int, distance: CGFloat)?
            for (index, coordinate) in parent.plannedRoute.dropFirst().enumerated() {
                let current = mapView.convert(coordinate, toPointTo: mapView)
                let candidate = distance(point, toSegmentFrom: previous, to: current)
                if best == nil || candidate < best!.distance {
                    best = (index + 1, candidate)
                }
                previous = current
            }
            guard let best, best.distance <= 28 else { return nil }
            return best.index
        }

        private func insertionIndex(atRouteSegment segmentIndex: Int, on mapView: MKMapView) -> Int {
            let orderedIntermediates = parent.savedMarkers
                .filter { $0.kind == .intermediate }
                .sorted { $0.createdAt < $1.createdAt }
            let earlierCount = orderedIntermediates.reduce(into: 0) { count, marker in
                let coordinate = CLLocationCoordinate2D(
                    latitude: marker.latitude,
                    longitude: marker.longitude
                )
                let point = mapView.convert(coordinate, toPointTo: mapView)
                if let markerSegment = nearestPlannedRouteSegment(to: point, on: mapView),
                   markerSegment <= segmentIndex {
                    count += 1
                }
            }
            return min(earlierCount, orderedIntermediates.count)
        }

        private func nearestPlannedRouteSegment(to point: CGPoint, on mapView: MKMapView) -> Int? {
            guard parent.plannedRoute.count > 1 else { return nil }
            var previous = mapView.convert(parent.plannedRoute[0], toPointTo: mapView)
            var best: (index: Int, distance: CGFloat)?
            for (index, coordinate) in parent.plannedRoute.dropFirst().enumerated() {
                let current = mapView.convert(coordinate, toPointTo: mapView)
                let candidate = distance(point, toSegmentFrom: previous, to: current)
                if best == nil || candidate < best!.distance {
                    best = (index + 1, candidate)
                }
                previous = current
            }
            return best?.index
        }

        private func distance(_ point: CGPoint, toSegmentFrom start: CGPoint, to end: CGPoint) -> CGFloat {
            let dx = end.x - start.x
            let dy = end.y - start.y
            let lengthSquared = (dx * dx) + (dy * dy)
            guard lengthSquared > 0 else { return hypot(point.x - start.x, point.y - start.y) }
            let projection = max(
                0,
                min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared)
            )
            let nearest = CGPoint(x: start.x + projection * dx, y: start.y + projection * dy)
            return hypot(point.x - nearest.x, point.y - nearest.y)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            var touchedView: UIView? = touch.view
            while let view = touchedView {
                if view is MKAnnotationView { return false }
                touchedView = view.superview
            }
            return true
        }

        func applyCameraIfNeeded(on mapView: MKMapView) {
            guard (lastCameraRevision != parent.cameraRevision || lastCameraBounds != mapView.bounds.size),
                  let target = parent.cameraTarget,
                  mapView.bounds.width > 0,
                  mapView.bounds.height > 0 else { return }
            let camera = MKMapCamera(
                lookingAtCenter: target.center,
                fromDistance: target.distance,
                pitch: target.pitch,
                heading: target.heading
            )
            mapView.setCamera(camera, animated: false)
            anchorRider(
                target.riderCoordinate,
                bottomOverlayHeight: target.bottomOverlayHeight,
                on: mapView
            )
            lastCameraRevision = parent.cameraRevision
            lastCameraBounds = mapView.bounds.size
            publishRiderProjection(on: mapView)
        }

        private func anchorRider(
            _ coordinate: CLLocationCoordinate2D,
            bottomOverlayHeight: CGFloat,
            on mapView: MKMapView
        ) {
            let desiredPoint = CGPoint(
                x: mapView.bounds.midX,
                y: CGFloat(MapCameraPolicy.riderScreenY(
                    viewHeight: Double(mapView.bounds.height),
                    controlHitSize: 90,
                    controlsBottomPadding: 34,
                    markerDiameter: 42,
                    additionalBottomReservedHeight: Double(bottomOverlayHeight)
                ))
            )
            for _ in 0..<5 {
                let actualPoint = mapView.convert(coordinate, toPointTo: mapView)
                guard actualPoint.x.isFinite, actualPoint.y.isFinite else { return }
                if hypot(actualPoint.x - desiredPoint.x, actualPoint.y - desiredPoint.y) < 2 { break }
                let adjustedCenterPoint = CGPoint(
                    x: mapView.bounds.midX + actualPoint.x - desiredPoint.x,
                    y: mapView.bounds.midY + actualPoint.y - desiredPoint.y
                )
                let adjustedCenter = mapView.convert(
                    adjustedCenterPoint,
                    toCoordinateFrom: mapView
                )
                mapView.setCenter(adjustedCenter, animated: false)
            }
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            let userGesture = mapView.subviews
                .compactMap(\.gestureRecognizers)
                .flatMap { $0 }
                .contains { $0.state == .began || $0.state == .changed }
            if userGesture { parent.followsPosition = false }
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            publishRiderProjection(on: mapView)
        }

        private func publishRiderProjection(on mapView: MKMapView) {
            guard let coordinate = parent.currentCoordinate, mapView.bounds.width > 0 else { return }
            let point = mapView.convert(coordinate, toPointTo: mapView)
            guard point.x.isFinite, point.y.isFinite else { return }
            let rotation = (parent.courseDegrees ?? mapView.camera.heading) - mapView.camera.heading
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.parent.riderProjection.map({ hypot($0.x - point.x, $0.y - point.y) > 0.5 }) ?? true {
                    self.parent.riderProjection = point
                }
                if abs(self.parent.riderRotation - rotation) > 0.1 { self.parent.riderRotation = rotation }
            }
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tile)
            }
            guard let line = overlay as? MKPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.lineCap = .round
            renderer.lineJoin = .round
            if line === routeOverlay {
                renderer.strokeColor = UIColor(red: 0.82, green: 1.0, blue: 0.1, alpha: 1)
                renderer.lineWidth = 8
            } else {
                renderer.strokeColor = .systemOrange
                renderer.lineWidth = 6
            }
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is RouteDragAnnotation {
                let identifier = "route-drag-preview"
                let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: identifier
                ) as? MKMarkerAnnotationView ?? MKMarkerAnnotationView(
                    annotation: annotation,
                    reuseIdentifier: identifier
                )
                view.annotation = annotation
                view.canShowCallout = false
                view.markerTintColor = .systemOrange
                view.glyphImage = UIImage(
                    systemName: "point.topleft.down.to.point.bottomright.curvepath"
                )
                view.displayPriority = .required
                return view
            }
            if let mapMarker = annotation as? MapMarkerAnnotation {
                let identifier = "saved-map-marker"
                let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: identifier
                ) as? MKMarkerAnnotationView ?? MKMarkerAnnotationView(
                    annotation: annotation,
                    reuseIdentifier: identifier
                )
                view.annotation = annotation
                view.canShowCallout = true
                view.isDraggable = parent.allowsRouteEditing
                    && mapMarker.marker.kind != .waypoint
                switch mapMarker.marker.kind {
                case .destination:
                    view.markerTintColor = .systemGreen
                    view.glyphImage = UIImage(systemName: "flag.checkered")
                case .intermediate:
                    view.markerTintColor = .systemOrange
                    view.glyphImage = UIImage(systemName: "signpost.right.fill")
                case .waypoint:
                    view.markerTintColor = .systemOrange
                    view.glyphImage = UIImage(systemName: "mappin")
                }
                return view
            }
            guard annotation is RidePositionAnnotation else { return nil }
            let identifier = "ride-position"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                ?? MKAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            view.isHidden = true // The SwiftUI overlay is the only visible rider marker.
            view.frame = CGRect(x: 0, y: 0, width: 42, height: 42)
            view.backgroundColor = UIColor.black.withAlphaComponent(0.86)
            view.layer.cornerRadius = 21
            view.layer.borderWidth = 2
            view.layer.borderColor = UIColor.white.cgColor
            view.layer.shadowColor = UIColor.black.cgColor
            view.layer.shadowOpacity = 0.65
            view.layer.shadowRadius = 5
            view.layer.shadowOffset = CGSize(width: 0, height: 2)

            let arrow: UIImageView
            if let existing = view.viewWithTag(77) as? UIImageView {
                arrow = existing
            } else {
                arrow = UIImageView(image: UIImage(systemName: "location.north.fill"))
                arrow.tag = 77
                arrow.tintColor = .systemOrange
                arrow.contentMode = .scaleAspectFit
                arrow.frame = CGRect(x: 10, y: 9, width: 22, height: 24)
                view.addSubview(arrow)
            }
            updatePositionRotation(on: mapView, view: view)
            return view
        }

        func mapView(
            _ mapView: MKMapView,
            annotationView view: MKAnnotationView,
            didChange newState: MKAnnotationView.DragState,
            fromOldState oldState: MKAnnotationView.DragState
        ) {
            guard let annotation = view.annotation as? MapMarkerAnnotation,
                  annotation.marker.kind != .waypoint else { return }
            switch newState {
            case .starting:
                parent.followsPosition = false
                view.dragState = .dragging
            case .ending:
                let movedCoordinate = annotation.coordinate
                annotation.coordinate = annotation.originalCoordinate
                view.dragState = .none
                guard movedCoordinate.latitude.isFinite,
                      movedCoordinate.longitude.isFinite,
                      (-90...90).contains(movedCoordinate.latitude),
                      (-180...180).contains(movedCoordinate.longitude) else { return }
                parent.onRouteMarkerMove(annotation.marker.id, movedCoordinate)
            case .canceling:
                annotation.coordinate = annotation.originalCoordinate
                view.dragState = .none
            default:
                break
            }
        }

        private func updatePositionRotation(on mapView: MKMapView, view: MKAnnotationView? = nil) {
            guard let annotation = positionAnnotation,
                  let annotationView = view ?? mapView.view(for: annotation),
                  let arrow = annotationView.viewWithTag(77) else { return }
            let course = annotation.courseDegrees ?? mapView.camera.heading
            let rotation = (course - mapView.camera.heading) * .pi / 180
            arrow.transform = CGAffineTransform(rotationAngle: rotation)
        }
    }
}

private final class RouteDragAnnotation: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D

    init(coordinate: CLLocationCoordinate2D) {
        self.coordinate = coordinate
    }
}

private final class MapMarkerAnnotation: NSObject, MKAnnotation {
    let marker: SavedMapMarker
    @objc dynamic var coordinate: CLLocationCoordinate2D
    let originalCoordinate: CLLocationCoordinate2D
    var title: String? { marker.title }

    init(marker: SavedMapMarker) {
        self.marker = marker
        let coordinate = CLLocationCoordinate2D(
            latitude: marker.latitude,
            longitude: marker.longitude
        )
        self.coordinate = coordinate
        originalCoordinate = coordinate
    }
}

private final class RidePositionAnnotation: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var courseDegrees: Double?

    init(coordinate: CLLocationCoordinate2D, courseDegrees: Double?) {
        self.coordinate = coordinate
        self.courseDegrees = courseDegrees
    }
}

private final class PolicyTileOverlay: MKTileOverlay {
    private let template: String
    private let session: URLSession

    init(urlTemplate: String) {
        template = urlTemplate
        let configuration = URLSessionConfiguration.default
        configuration.requestCachePolicy = .useProtocolCachePolicy
        configuration.urlCache = URLCache(
            memoryCapacity: 32 * 1_024 * 1_024,
            diskCapacity: 256 * 1_024 * 1_024,
            diskPath: "streckenschmiede-map-tiles"
        )
        session = URLSession(configuration: configuration)
        super.init(urlTemplate: nil)
    }

    override func loadTile(
        at path: MKTileOverlayPath,
        result: @escaping (Data?, (any Error)?) -> Void
    ) {
        guard let url = TileURLTemplate.url(
            template: template,
            x: path.x,
            y: path.y,
            z: path.z
        ) else {
            result(nil, URLError(.badURL))
            return
        }
        var request = URLRequest(url: url, cachePolicy: .useProtocolCachePolicy)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        request.setValue(
            "Streckenschmiede/\(version) (+https://p1337.github.io/meshtastic-backend/)",
            forHTTPHeaderField: "User-Agent"
        )
        session.dataTask(with: request) { data, response, error in
            if let error {
                result(nil, error)
                return
            }
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let data else {
                result(nil, URLError(.badServerResponse))
                return
            }
            result(data, nil)
        }.resume()
    }
}
