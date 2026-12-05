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
    let controlsTopFraction: Double?

    static func == (left: RasterCameraTarget, right: RasterCameraTarget) -> Bool {
        left.center.latitude == right.center.latitude
            && left.center.longitude == right.center.longitude
            && left.riderCoordinate.latitude == right.riderCoordinate.latitude
            && left.riderCoordinate.longitude == right.riderCoordinate.longitude
            && left.distance == right.distance
            && left.heading == right.heading
            && left.pitch == right.pitch
            && left.bottomOverlayHeight == right.bottomOverlayHeight
            && left.controlsTopFraction == right.controlsTopFraction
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
    let manualZoomRevision: Int
    let manualZoomMeters: Double
    let showsTraffic: Bool
    let onLongPress: (CLLocationCoordinate2D) -> Void
    let onRouteLineMove: (CLLocationCoordinate2D, Int) -> Void
    let onRouteMarkerMove: (UUID, CLLocationCoordinate2D) -> Void
    @Binding var followsPosition: Bool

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
        context.coordinator.applyManualZoomIfNeeded(on: mapView)
    }

    static func dismantleUIView(_ mapView: MKMapView, coordinator: Coordinator) {
        coordinator.cancelAnchorCheck()
        mapView.delegate = nil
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
        private var lastManualZoomRevision = 0
        private var lastCameraBounds: CGSize = .zero
        private var lastCameraTarget: RasterCameraTarget?
        private var isApplyingFollowCamera = false
        private var anchorCheck: DispatchWorkItem?
        private var anchorPassesRemaining = 0
        private var lastRecoveryAt = Date.distantPast
        private var anchorOffsetX = 0.0
        private var anchorOffsetY = 0.0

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
            guard parent.followsPosition else {
                cancelAnchorCheck()
                return
            }
            guard (lastCameraRevision != parent.cameraRevision || lastCameraBounds != mapView.bounds.size),
                  let target = parent.cameraTarget,
                  mapView.bounds.width > 0, mapView.bounds.height > 0 else { return }
            if let previous = lastCameraTarget {
                let rotation = abs((target.heading - previous.heading + 540).truncatingRemainder(dividingBy: 360) - 180)
                if abs(target.distance - previous.distance) > previous.distance * 0.1 ||
                    rotation > 10 || abs(target.pitch - previous.pitch) > 2 ||
                    lastCameraBounds != mapView.bounds.size {
                    anchorOffsetX = 0
                    anchorOffsetY = 0
                }
            }
            let point = MKMapPoint(target.center)
            let corrected = MKMapPoint(x: point.x + anchorOffsetX, y: point.y + anchorOffsetY).coordinate
            lastCameraRevision = parent.cameraRevision
            lastCameraBounds = mapView.bounds.size
            lastCameraTarget = target
            anchorPassesRemaining = 8
            setFollowCamera(on: mapView, center: CLLocationCoordinate2DIsValid(corrected) ? corrected : target.center,
                            distance: target.distance, pitch: target.pitch, heading: target.heading)
            // MapKit's camera and annotation layout settle asynchronously. Do
            // not consume all correction attempts in the same rendering tick.
            scheduleAnchorCheck(on: mapView)
        }

        private func setFollowCamera(on mapView: MKMapView, center: CLLocationCoordinate2D,
                                     distance: Double, pitch: CGFloat, heading: Double) {
            guard CLLocationCoordinate2DIsValid(center), distance.isFinite, distance > 0 else { return }
            isApplyingFollowCamera = true
            defer { isApplyingFollowCamera = false }
            let camera = MKMapCamera(lookingAtCenter: center, fromDistance: distance,
                                     pitch: pitch, heading: heading)
            mapView.setCamera(camera, animated: false)
        }

        private func desiredRiderPoint(_ target: RasterCameraTarget, on mapView: MKMapView) -> CGPoint {
            let height = Double(mapView.bounds.height)
            let measuredTop = target.controlsTopFraction.map { $0 * height }
            let safeY = MapCameraPolicy.riderScreenY(
                viewHeight: height,
                controlHitSize: 90,
                controlsBottomPadding: 34 + Double(mapView.safeAreaInsets.bottom),
                markerDiameter: 42,
                additionalBottomReservedHeight: Double(target.bottomOverlayHeight),
                measuredControlsTop: measuredTop
            )
            // Additional settling margin, including the marker's shadow.
            let fallback = measuredTop == nil ? height * 0.70 : height
            return CGPoint(x: mapView.bounds.midX, y: CGFloat(max(21, min(fallback, safeY - 10))))
        }

        private func displayedRiderPoint(_ coordinate: CLLocationCoordinate2D, on mapView: MKMapView) -> CGPoint {
            if let annotation = positionAnnotation, let view = mapView.view(for: annotation),
               view.superview != nil, !view.isHidden {
                // In 3D the actual annotation can be vertically displaced
                // from the raw latitude/longitude screen projection.
                let rect = view.convert(view.bounds, to: mapView)
                if rect.midX.isFinite && rect.midY.isFinite {
                    return CGPoint(x: rect.midX, y: rect.midY)
                }
            }
            return mapView.convert(coordinate, toPointTo: mapView)
        }

        private func anchorRider(_ target: RasterCameraTarget, on mapView: MKMapView, lastAttempt: Bool) -> Bool {
            let desired = desiredRiderPoint(target, on: mapView)
            let actual = displayedRiderPoint(target.riderCoordinate, on: mapView)
            let dx = actual.x - desired.x
            let dy = actual.y - desired.y
            if actual.x.isFinite && actual.y.isFinite && abs(dx) <= 10 && abs(dy) <= 6 {
                return false
            }
            let old = mapView.camera
            let oldCenter = MKMapPoint(old.centerCoordinate)
            var adjusted: CLLocationCoordinate2D?
            if actual.x.isFinite && actual.y.isFinite && !lastAttempt {
                // Use a local inverse projection around the displayed marker,
                // rather than assuming a tilted map has a linear screen scale.
                let sample = CGPoint(x: min(mapView.bounds.maxX - 2, max(2, actual.x)),
                                     y: min(mapView.bounds.maxY - 2, max(2, actual.y)))
                let desiredCoordinate = mapView.convert(desired, toCoordinateFrom: mapView)
                let actualCoordinate = mapView.convert(sample, toCoordinateFrom: mapView)
                if CLLocationCoordinate2DIsValid(desiredCoordinate),
                   CLLocationCoordinate2DIsValid(actualCoordinate) {
                    let from = MKMapPoint(desiredCoordinate)
                    let to = MKMapPoint(actualCoordinate)
                    let units = MKMapPointsPerMeterAtLatitude(old.centerCoordinate.latitude)
                    let length = hypot(to.x - from.x, to.y - from.y)
                    if length.isFinite, units.isFinite, units > 0, length > 0.01 {
                        let factor = min(0.85, old.centerCoordinateDistance * 0.55 * units / length)
                        let candidate = MKMapPoint(x: oldCenter.x + (to.x - from.x) * factor,
                                                   y: oldCenter.y + (to.y - from.y) * factor).coordinate
                        if CLLocationCoordinate2DIsValid(candidate) { adjusted = candidate }
                    }
                }
            }
            // If perspective or annotation layout defeats the normal anchor,
            // prefer the center of the map over a marker under the controls.
            // Never change the actual GPS coordinate or the chosen zoom/tilt.
            let center = adjusted ?? target.riderCoordinate
            if lastAttempt && actual.y.isFinite && actual.x.isFinite &&
                actual.y >= mapView.bounds.height * 0.28 && actual.y <= desired.y + 6 &&
                actual.x >= 25 && actual.x <= mapView.bounds.width - 25 {
                return false
            }
            setFollowCamera(on: mapView, center: center,
                            distance: old.centerCoordinateDistance, pitch: old.pitch, heading: old.heading)
            let base = MKMapPoint(target.center)
            let corrected = MKMapPoint(center)
            anchorOffsetX = corrected.x - base.x
            anchorOffsetY = corrected.y - base.y
            return true
        }

        func cancelAnchorCheck() {
            anchorCheck?.cancel()
            anchorCheck = nil
            anchorPassesRemaining = 0
        }

        private func scheduleAnchorCheck(on mapView: MKMapView) {
            guard parent.followsPosition, anchorCheck == nil,
                  anchorPassesRemaining > 0 else { return }
            let work = DispatchWorkItem { [weak self, weak mapView] in
                guard let self, let mapView else { return }
                self.anchorCheck = nil
                guard self.parent.followsPosition, self.anchorPassesRemaining > 0,
                      let target = self.parent.cameraTarget,
                      self.lastCameraRevision == self.parent.cameraRevision else { return }
                self.anchorPassesRemaining -= 1
                let changed = self.anchorRider(target, on: mapView,
                                               lastAttempt: self.anchorPassesRemaining == 0)
                if changed { self.scheduleAnchorCheck(on: mapView) }
                else { self.anchorPassesRemaining = 0 }
            }
            anchorCheck = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
        }

        private func checkSettledMarker(on mapView: MKMapView) {
            guard parent.followsPosition, !isApplyingFollowCamera,
                  let target = parent.cameraTarget,
                  mapView.bounds.width > 0, mapView.bounds.height > 0 else { return }
            let actual = displayedRiderPoint(target.riderCoordinate, on: mapView)
            let desired = desiredRiderPoint(target, on: mapView)
            // Only recover from a genuine visibility problem after a later
            // terrain/annotation update. Do not constantly re-center harmless
            // small deviations, and never run while the user is panning.
            let unsafe = !actual.x.isFinite || !actual.y.isFinite ||
                actual.x < 24 || actual.x > mapView.bounds.width - 24 ||
                actual.y < 24 || actual.y > desired.y + 8
            guard unsafe else { return }
            if anchorPassesRemaining == 0 {
                guard Date().timeIntervalSince(lastRecoveryAt) >= 1.5 else { return }
                lastRecoveryAt = Date()
                anchorPassesRemaining = 4
            }
            scheduleAnchorCheck(on: mapView)
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            guard !isApplyingFollowCamera else { return }
            let userGesture = mapView.subviews
                .compactMap(\.gestureRecognizers)
                .flatMap { $0 }
                .contains { $0.state == .began || $0.state == .changed }
            if userGesture {
                parent.followsPosition = false
                cancelAnchorCheck()
            }
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            updatePositionRotation(on: mapView)
            if !isApplyingFollowCamera { scheduleAnchorCheck(on: mapView) }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            checkSettledMarker(on: mapView)
        }

        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
            if fullyRendered { checkSettledMarker(on: mapView) }
        }

        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            if views.contains(where: { $0.annotation is RidePositionAnnotation }) {
                checkSettledMarker(on: mapView)
            }
        }

        func applyManualZoomIfNeeded(on mapView: MKMapView) {
            guard lastManualZoomRevision != parent.manualZoomRevision else { return }
            lastManualZoomRevision = parent.manualZoomRevision
            guard !parent.followsPosition else { return }
            let old = mapView.camera
            let camera = MKMapCamera(lookingAtCenter: old.centerCoordinate,
                                     fromDistance: parent.manualZoomMeters,
                                     pitch: old.pitch, heading: old.heading)
            mapView.setCamera(camera, animated: false)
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
            view.isHidden = false
            view.displayPriority = .required
            view.collisionMode = .none
            view.centerOffset = .zero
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
