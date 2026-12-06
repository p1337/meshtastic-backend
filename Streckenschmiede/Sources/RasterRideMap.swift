import Foundation
import MapKit
import SwiftUI
import UIKit
import QuartzCore

struct RasterCameraTarget: Equatable {
    let center: CLLocationCoordinate2D
    let riderCoordinate: CLLocationCoordinate2D
    let distance: CLLocationDistance
    let heading: CLLocationDirection
    let pitch: CGFloat
    let bottomOverlayHeight: CGFloat
    let controlsTopFraction: Double?
    let cameraOcclusion: CGRect?
    let cockpitBottomFraction: CGFloat?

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
            && left.cameraOcclusion == right.cameraOcclusion
            && left.cockpitBottomFraction == right.cockpitBottomFraction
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
    let trackID: UUID
    let plannedRoute: [CLLocationCoordinate2D]
    let plannedRouteRevision: Int
    let savedMarkers: [SavedMapMarker]
    let allowsRouteEditing: Bool
    let currentCoordinate: CLLocationCoordinate2D?
    let courseDegrees: Double?
    let cameraTarget: RasterCameraTarget?
    let cameraDocked: Bool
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
        let compassTop = compass.topAnchor.constraint(
            equalTo: mapView.safeAreaLayoutGuide.topAnchor,
            constant: cameraDocked ? 4 : -18
        )
        context.coordinator.compassTopConstraint = compassTop
        NSLayoutConstraint.activate([
            compass.leadingAnchor.constraint(equalTo: mapView.safeAreaLayoutGuide.leadingAnchor, constant: 10),
            compassTop
        ])
        context.coordinator.installMapStyle(on: mapView)
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.compassTopConstraint?.constant = cameraDocked ? 4 : -18
        if mapView.showsTraffic != showsTraffic { mapView.showsTraffic = showsTraffic }
        context.coordinator.installMapStyle(on: mapView)
        context.coordinator.updatePolylines(on: mapView)
        context.coordinator.updatePosition(on: mapView)
        context.coordinator.updateSavedMarkers(on: mapView)
        context.coordinator.applyCameraIfNeeded(on: mapView)
        context.coordinator.applyManualZoomIfNeeded(on: mapView)
    }

    static func dismantleUIView(_ mapView: MKMapView, coordinator: Coordinator) {
        coordinator.stopFollowMotion()
        mapView.delegate = nil
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: RasterRideMap
        var compassTopConstraint: NSLayoutConstraint?
        private var installedProviderID: String?
        private var tileOverlay: PolicyTileOverlay?
        private var routeOverlay: MKPolyline?
        private var trackTail: MKPolyline?
        private var trackChunks: [MKPolyline] = []
        private var committedTrackIndex = 0
        private var lastTrackID: UUID?
        private var positionAnnotation: RidePositionAnnotation?
        private var markerAnnotations: [MapMarkerAnnotation] = []
        private var routeDragAnnotation: RouteDragAnnotation?
        private var isDraggingRouteLine = false
        private var routeDragInsertionIndex = 0
        private var lastRouteRevision: Int?
        private var lastTrackCount = -1
        private var lastMarkerSignature: Int?
        private var lastCameraRevision = -1
        private var lastManualZoomRevision = 0
        private var lastCameraBounds: CGSize = .zero
        private var lastCameraTarget: RasterCameraTarget?
        private var isApplyingFollowCamera = false
        private weak var followedMap: MKMapView?
        private var frameLink: CADisplayLink?
        private var frameTarget: FrameTarget?
        private var lastFixTime: CFTimeInterval?
        private var lastFrameTime: CFTimeInterval?
        private var lastInputTime: CFTimeInterval = 0
        private var lastAnchorTime: CFTimeInterval = 0
        private var presented: RasterCameraTarget?
        private var presentedCourse: Double?
        private var lastCourse: Double?
        private var motion: Motion?
        private var lastAppliedCamera: AppliedCamera?
        private var anchorOffsetX = 0.0
        private var anchorOffsetY = 0.0
        private var anchorGoalX = 0.0
        private var anchorGoalY = 0.0

        private struct Motion {
            let from: RasterCameraTarget
            let to: RasterCameraTarget
            let courseFrom: Double
            let courseTo: Double
            let started: CFTimeInterval
            let duration: Double
        }

        private struct AppliedCamera {
            let center: CLLocationCoordinate2D
            let distance: Double
            let heading: Double
            let pitch: CGFloat
        }

        private final class FrameTarget: NSObject {
            weak var owner: Coordinator?
            init(_ owner: Coordinator) { self.owner = owner }
            @objc func tick(_ link: CADisplayLink) { owner?.renderFollowFrame(at: link.timestamp) }
        }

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
            if lastRouteRevision != parent.plannedRouteRevision {
                if let routeOverlay { mapView.removeOverlay(routeOverlay) }
                routeOverlay = parent.plannedRoute.count > 1
                    ? MKPolyline(coordinates: parent.plannedRoute, count: parent.plannedRoute.count)
                    : nil
                if let routeOverlay { mapView.addOverlay(routeOverlay, level: .aboveLabels) }
                lastRouteRevision = parent.plannedRouteRevision
            }
            // Immutable completed chunks are never rebuilt for another GPS
            // fix. Only the small tail is replaced, with shared endpoints.
            let count = parent.coordinates.count
            if lastTrackID != parent.trackID || count < lastTrackCount {
                mapView.removeOverlays(trackChunks)
                trackChunks.removeAll()
                if let trackTail { mapView.removeOverlay(trackTail) }
                trackTail = nil
                committedTrackIndex = 0
                lastTrackCount = -1
                lastTrackID = parent.trackID
            }
            guard lastTrackCount != count else { return }
            if let trackTail { mapView.removeOverlay(trackTail) }
            trackTail = nil
            let span = 256
            while count - 1 - committedTrackIndex >= span {
                let end = committedTrackIndex + span
                let coordinates = Array(parent.coordinates[committedTrackIndex...end])
                let chunk = MKPolyline(coordinates: coordinates, count: coordinates.count)
                trackChunks.append(chunk)
                mapView.addOverlay(chunk, level: .aboveLabels)
                committedTrackIndex = end
            }
            if count > committedTrackIndex + 1 {
                let coordinates = Array(parent.coordinates[committedTrackIndex..<count])
                let tail = MKPolyline(coordinates: coordinates, count: coordinates.count)
                trackTail = tail
                mapView.addOverlay(tail, level: .aboveLabels)
            }
            lastTrackCount = count
        }

        func updatePosition(on mapView: MKMapView) {
            guard let coordinate = parent.currentCoordinate else {
                if let positionAnnotation { mapView.removeAnnotation(positionAnnotation) }
                positionAnnotation = nil
                return
            }
            // The follow animation owns the annotation while following.
            // Timer/sensor changes cannot jump it to an intermediate GPS fix.
            if positionAnnotation == nil {
                let annotation = RidePositionAnnotation(coordinate: coordinate, courseDegrees: parent.courseDegrees)
                positionAnnotation = annotation
                mapView.addAnnotation(annotation)
            } else if !parent.followsPosition || presented == nil {
                setDisplayedPosition(coordinate, course: parent.courseDegrees, on: mapView)
            }
        }

        private func setDisplayedPosition(_ coordinate: CLLocationCoordinate2D, course: Double?, on mapView: MKMapView) {
            guard let annotation = positionAnnotation else { return }
            if annotation.coordinate.latitude != coordinate.latitude ||
                annotation.coordinate.longitude != coordinate.longitude {
                annotation.coordinate = coordinate
            }
            if annotation.courseDegrees != course { annotation.courseDegrees = course }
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

        private func meterDistance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
            let x = OutdoorMapMotionPolicy.angleDelta(a.longitude, b.longitude) *
                111_320 * cos((a.latitude + b.latitude) * .pi / 360)
            let y = (b.latitude - a.latitude) * 111_320
            return hypot(x, y)
        }

        func applyCameraIfNeeded(on mapView: MKMapView) {
            guard parent.followsPosition, let target = parent.cameraTarget else {
                if frameLink != nil || presented != nil { stopFollowMotion() }
                return
            }
            guard mapView.bounds.width > 0, mapView.bounds.height > 0 else { return }
            let course = parent.courseDegrees ?? target.heading
            let geometryChanged = lastCameraBounds != mapView.bounds.size
            let explicit = lastCameraRevision != parent.cameraRevision
            guard geometryChanged || explicit || lastCameraTarget != target || lastCourse != course else { return }

            let now = CACurrentMediaTime()
            let oldTarget = lastCameraTarget
            let old = presented ?? target
            let moved = oldTarget.map { meterDistance($0.riderCoordinate, target.riderCoordinate) >= 0.15 } ?? true
            let fixInterval = lastFixTime.map { now - $0 } ?? 0.8
            if moved { lastFixTime = now }
            lastCameraRevision = parent.cameraRevision
            lastCameraBounds = mapView.bounds.size
            lastCameraTarget = target
            lastCourse = course
            lastInputTime = now
            followedMap = mapView

            let isFirst = presented == nil
            let discontinuity = meterDistance(old.riderCoordinate, target.riderCoordinate) > 400
            if isFirst || discontinuity {
                // Initial placement and genuine large GPS discontinuities
                // must not animate across a fictitious intervening route.
                motion = nil
                presented = target
                presentedCourse = course
                anchorOffsetX = 0; anchorOffsetY = 0
                anchorGoalX = 0; anchorGoalY = 0
                lastAppliedCamera = nil
                lastAnchorTime = now
                setDisplayedPosition(target.riderCoordinate, course: course, on: mapView)
                applyPresentedCamera(target, on: mapView, force: true)
            } else {
                let duration = moved ? OutdoorMapMotionPolicy.duration(fixInterval: fixInterval) : 0.40
                motion = Motion(from: old, to: target,
                    courseFrom: presentedCourse ?? old.heading, courseTo: course,
                    started: now, duration: duration)
            }
            beginFollowMotion()
        }

        private func beginFollowMotion() {
            if frameLink == nil {
                let proxy = FrameTarget(self)
                let link = CADisplayLink(target: proxy, selector: #selector(FrameTarget.tick(_:)))
                link.preferredFramesPerSecond = 30
                link.add(to: .main, forMode: .common)
                frameTarget = proxy
                frameLink = link
            }
            frameLink?.isPaused = false
            lastFrameTime = nil
        }

        func stopFollowMotion() {
            frameLink?.invalidate(); frameLink = nil; frameTarget = nil
            followedMap = nil; motion = nil; presented = nil
            presentedCourse = nil; lastCameraTarget = nil; lastCourse = nil
            lastFixTime = nil; lastFrameTime = nil; lastAppliedCamera = nil
            anchorOffsetX = 0; anchorOffsetY = 0; anchorGoalX = 0; anchorGoalY = 0
        }

        private func interpolate(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D, fraction: Double) -> CLLocationCoordinate2D {
            CLLocationCoordinate2D(
                latitude: OutdoorMapMotionPolicy.linear(a.latitude, b.latitude, fraction: fraction),
                longitude: OutdoorMapMotionPolicy.longitude(a.longitude, b.longitude, fraction: fraction))
        }

        private func renderFollowFrame(at now: CFTimeInterval) {
            guard let mapView = followedMap, parent.followsPosition else {
                stopFollowMotion(); return
            }
            guard mapView.window != nil, UIApplication.shared.applicationState == .active else {
                frameLink?.isPaused = true
                return
            }
            let dt = min(0.10, max(1.0 / 120, now - (lastFrameTime ?? now - 1.0 / 30)))
            lastFrameTime = now

            // Re-evaluate the viewport anchor at most twice a second. The
            // correction is blended into the SAME camera pose, never a
            // second setCamera call or an asynchronous correction burst.
            if let previous = presented, now - lastAnchorTime >= 0.45 {
                lastAnchorTime = now
                calibrateAnchor(previous, on: mapView)
            }
            if let motion {
                let f = OutdoorMapMotionPolicy.fraction(elapsed: now - motion.started, duration: motion.duration)
                let a = motion.from, b = motion.to
                presented = RasterCameraTarget(
                    center: interpolate(a.center, b.center, fraction: f),
                    riderCoordinate: interpolate(a.riderCoordinate, b.riderCoordinate, fraction: f),
                    distance: OutdoorMapMotionPolicy.zoom(a.distance, b.distance, fraction: f),
                    heading: OutdoorMapMotionPolicy.heading(a.heading, b.heading, fraction: f),
                    pitch: CGFloat(OutdoorMapMotionPolicy.linear(Double(a.pitch), Double(b.pitch), fraction: f)),
                    bottomOverlayHeight: b.bottomOverlayHeight,
                    controlsTopFraction: b.controlsTopFraction,
                    cameraOcclusion: b.cameraOcclusion,
                    cockpitBottomFraction: b.cockpitBottomFraction)
                presentedCourse = OutdoorMapMotionPolicy.heading(motion.courseFrom, motion.courseTo, fraction: f)
                if f >= 1 { self.motion = nil }
            }
            guard let pose = presented else { frameLink?.isPaused = true; return }
            let units = MKMapPointsPerMeterAtLatitude(pose.center.latitude)
            let bound = max(1, pose.distance * units * 0.65)
            anchorOffsetX = OutdoorMapMotionPolicy.anchorStep(current: anchorOffsetX, target: anchorGoalX, dt: dt, bound: bound)
            anchorOffsetY = OutdoorMapMotionPolicy.anchorStep(current: anchorOffsetY, target: anchorGoalY, dt: dt, bound: bound)
            setDisplayedPosition(pose.riderCoordinate, course: presentedCourse, on: mapView)
            applyPresentedCamera(pose, on: mapView)

            // Stop the render loop after settling. No continuous camera work
            // while stopped or after a lost GPS fix; never extrapolate GPS.
            if motion == nil && now - lastInputTime > 2.2 {
                frameLink?.isPaused = true
            }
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
            let fallback = measuredTop == nil ? height * 0.70 : height
            let preferred = CGPoint(x: mapView.bounds.midX, y: CGFloat(max(21, min(fallback, safeY - 10))))
            let size = mapView.bounds.size
            let occlusion = target.cameraOcclusion.map {
                CGRect(x: $0.minX * size.width, y: $0.minY * size.height,
                       width: $0.width * size.width, height: $0.height * size.height)
            }
            return MapCameraPolicy.unobscuredRiderPoint(
                preferred: preferred, mapSize: size, overlay: occlusion,
                cockpitBottom: (target.cockpitBottomFraction ?? 0) * size.height
            )
        }

        private func calibrateAnchor(_ pose: RasterCameraTarget, on mapView: MKMapView) {
            let desired = desiredRiderPoint(pose, on: mapView)
            let actual = mapView.convert(pose.riderCoordinate, toPointTo: mapView)
            guard actual.x.isFinite, actual.y.isFinite else { return }
            let dx = actual.x - desired.x, dy = actual.y - desired.y
            guard abs(dx) > 9 || abs(dy) > 7 else { return }
            let clamped = CGPoint(x: min(mapView.bounds.maxX-2, max(2,actual.x)),
                                  y: min(mapView.bounds.maxY-2, max(2,actual.y)))
            let desiredCoordinate = mapView.convert(desired, toCoordinateFrom: mapView)
            let actualCoordinate = mapView.convert(clamped, toCoordinateFrom: mapView)
            guard CLLocationCoordinate2DIsValid(desiredCoordinate),
                  CLLocationCoordinate2DIsValid(actualCoordinate) else { return }
            let from = MKMapPoint(desiredCoordinate), to = MKMapPoint(actualCoordinate)
            let units = MKMapPointsPerMeterAtLatitude(pose.center.latitude)
            guard units.isFinite, units > 0 else { return }
            let bound = pose.distance * units * 0.65
            let shift = hypot(to.x-from.x, to.y-from.y)
            guard shift.isFinite, shift > 0.1 else { return }
            let factor = min(0.65, bound * 0.5 / shift)
            anchorGoalX = min(bound, max(-bound, anchorOffsetX + (to.x-from.x)*factor))
            anchorGoalY = min(bound, max(-bound, anchorOffsetY + (to.y-from.y)*factor))
        }

        private func applyPresentedCamera(_ pose: RasterCameraTarget, on mapView: MKMapView, force: Bool = false) {
            let point = MKMapPoint(pose.center)
            let candidate = MKMapPoint(x: point.x + anchorOffsetX, y: point.y + anchorOffsetY).coordinate
            let center = CLLocationCoordinate2DIsValid(candidate) ? candidate : pose.center
            if !force, let previous = lastAppliedCamera,
               !OutdoorMapMotionPolicy.needsCameraUpdate(
                    movementMeters: meterDistance(previous.center, center),
                    headingDelta: OutdoorMapMotionPolicy.angleDelta(previous.heading, pose.heading),
                    distanceDelta: pose.distance - previous.distance,
                    pitchDelta: Double(pose.pitch - previous.pitch)) { return }
            guard CLLocationCoordinate2DIsValid(center), pose.distance.isFinite, pose.distance > 0 else { return }
            lastAppliedCamera = AppliedCamera(center: center, distance: pose.distance, heading: pose.heading, pitch: pose.pitch)
            isApplyingFollowCamera = true
            defer { isApplyingFollowCamera = false }
            mapView.setCamera(MKMapCamera(lookingAtCenter: center, fromDistance: pose.distance,
                                         pitch: pose.pitch, heading: pose.heading), animated: false)
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            guard !isApplyingFollowCamera else { return }
            let userGesture = mapView.subviews.compactMap(\.gestureRecognizers).flatMap { $0 }
                .contains { $0.state == .began || $0.state == .changed }
            if userGesture {
                parent.followsPosition = false
                stopFollowMotion()
            }
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            updatePositionRotation(on: mapView)
        }

        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
            // Layout changes may arrive after the initial UIView update.
            if parent.followsPosition && lastCameraBounds != mapView.bounds.size {
                applyCameraIfNeeded(on: mapView)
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
            let transform = CGAffineTransform(rotationAngle: rotation)
            if arrow.transform != transform { arrow.transform = transform }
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
