import SwiftUI
import MapKit
import UIKit

struct IndoorFlightPose {
    let center: CLLocationCoordinate2D
    let distance: Double
    let heading: Double
}

/// Keep the actual MKDirections polyline intact. Its terrain-aware geometry
/// is lost when the coordinates are copied into a new screen-space path.
struct IndoorFlightMap: UIViewRepresentable {
    let pose: IndoorFlightPose?
    let rider: CLLocationCoordinate2D?
    let riderHeading: Double
    let route: MKPolyline?
    let routeProgress: CGFloat
    let freeRide: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface(frame: .zero)
        surface.map.delegate = context.coordinator
        surface.onLayout = { [weak coordinator = context.coordinator, weak surface] in
            guard let coordinator, let surface else { return }
            coordinator.apply(to: surface, force: true)
        }
        return surface
    }

    func updateUIView(_ surface: Surface, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(to: surface)
    }

    static func dismantleUIView(_ surface: Surface, coordinator: Coordinator) {
        surface.map.delegate = nil
        surface.onLayout = nil
        coordinator.detach()
    }

    final class Surface: UIView {
        let map = MKMapView(frame: .zero)
        var onLayout: (() -> Void)?
        private var laidOutSize: CGSize = .zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            map.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .realistic)
            map.showsCompass = false
            map.showsScale = false
            map.showsTraffic = false
            map.isUserInteractionEnabled = false
            addSubview(map)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func layoutSubviews() {
            super.layoutSubviews()
            map.frame = bounds
            if laidOutSize != bounds.size {
                laidOutSize = bounds.size
                onLayout?()
            }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: IndoorFlightMap
        private weak var surface: Surface?
        private var lastPose: IndoorFlightPose?
        private var correctionEast = 0.0
        private var correctionNorth = 0.0
        private var applyingCamera = false
        private var previousRider: CLLocationCoordinate2D?
        private var correctionQueued = false
        private var lastRescueAt = Date.distantPast
        private var installedRoute: MKPolyline?
        private var routeRenderer: MKGradientPolylineRenderer?
        private var marker: MKPointAnnotation?
        private var lastProgress: CGFloat = -1
        private var lastPaint = Date.distantPast
        private var lastFreeRide: Bool?

        init(_ parent: IndoorFlightMap) { self.parent = parent }

        private func local(_ point: CLLocationCoordinate2D, origin: CLLocationCoordinate2D) -> (east: Double, north: Double) {
            let longitudeScale = 111_320 * max(0.01, cos(origin.latitude * .pi / 180))
            let lon = (point.longitude - origin.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
            return (lon * longitudeScale, (point.latitude - origin.latitude) * 111_320)
        }

        private func shifted(_ origin: CLLocationCoordinate2D, east: Double, north: Double) -> CLLocationCoordinate2D {
            let longitudeScale = 111_320 * max(0.01, cos(origin.latitude * .pi / 180))
            return CLLocationCoordinate2D(
                latitude: origin.latitude + north / 111_320,
                longitude: (origin.longitude + east / longitudeScale + 540).truncatingRemainder(dividingBy: 360) - 180
            )
        }

        // The camera is allowed to glide laterally but its eye must remain
        // behind the rider. Limit the target's forward offset to a fraction
        // of the camera's horizontal reach, even after screen corrections.
        private func boundedCenter(_ candidate: CLLocationCoordinate2D,
                                   rider: CLLocationCoordinate2D,
                                   heading: Double, distance: Double,
                                   horizontalReach: Double? = nil) -> CLLocationCoordinate2D {
            let offset = local(candidate, origin: rider)
            let angle = heading * .pi / 180
            let forward = offset.east * sin(angle) + offset.north * cos(angle)
            let lateral = offset.east * cos(angle) - offset.north * sin(angle)
            let reach = max(1, horizontalReach ?? distance * 0.9)
            let ahead = min(reach * 0.55, max(-distance * 0.32, forward))
            let side = min(distance * 0.34, max(-distance * 0.34, lateral))
            return shifted(rider, east: ahead * sin(angle) + side * cos(angle),
                           north: ahead * cos(angle) - side * sin(angle))
        }

        private func setCamera(_ map: MKMapView, center: CLLocationCoordinate2D,
                               pose: IndoorFlightPose, distance: Double? = nil) {
            guard CLLocationCoordinate2DIsValid(center) else { return }
            let camera = MKMapCamera(lookingAtCenter: center,
                                     fromDistance: distance ?? pose.distance,
                                     pitch: 89, heading: pose.heading)
            map.setCamera(camera, animated: false)
        }

        private func insideViewport(_ point: CGPoint, size: CGSize) -> Bool {
            point.x.isFinite && point.y.isFinite &&
                point.x >= size.width * 0.25 && point.x <= size.width * 0.75 &&
                point.y >= size.height * 0.42 && point.y <= size.height * 0.81
        }

        private func eyeIsBehind(_ map: MKMapView, rider: CLLocationCoordinate2D) -> Bool {
            let camera = map.camera
            let angle = camera.heading * .pi / 180
            let reach = camera.centerCoordinateDistance * sin(Double(camera.pitch) * .pi / 180)
            let centerOffset = local(camera.centerCoordinate, origin: rider)
            let forward = centerOffset.east * sin(angle) + centerOffset.north * cos(angle)
            return reach.isFinite && forward.isFinite && reach - forward >= max(1, reach * 0.15)
        }

        func apply(to surface: Surface, force: Bool = false) {
            self.surface = surface
            let map = surface.map
            guard map.bounds.width > 0, map.bounds.height > 0 else { return }
            synchronizeRoute(on: map)
            synchronizeMarker(on: map)
            if let pose = parent.pose, let rider = parent.rider {
                if let previousRider {
                    let movement = local(rider, origin: previousRider)
                    if hypot(movement.east, movement.north) > max(250, pose.distance * 2) {
                        correctionEast = 0; correctionNorth = 0; lastPose = nil
                    }
                }
                previousRider = rider
                let currentPoint = map.convert(rider, toPointTo: map)
                let outside = !insideViewport(currentPoint, size: map.bounds.size) ||
                    !eyeIsBehind(map, rider: rider)
                let poseChanged = lastPose.map {
                    let shift = local(pose.center, origin: $0.center)
                    return hypot(shift.east, shift.north) > 0.08 ||
                        abs(pose.heading - $0.heading) > 0.04 ||
                        abs(pose.distance - $0.distance) > 0.15
                } ?? true
                if force || poseChanged || outside {
                    applyingCamera = true
                    defer { applyingCamera = false }
                    let width = map.bounds.width, height = map.bounds.height
                    let mid = CGPoint(x: width / 2, y: height / 2)
                    let angle = pose.heading * .pi / 180
                    // Aim slightly ahead to give the rider room in the lower
                    // third. Keep the existing horizontal 25%/75% play.
                    let lead = pose.distance * 0.12
                    let base = shifted(pose.center, east: lead * sin(angle), north: lead * cos(angle))
                    correctionEast *= 0.995
                    correctionNorth *= 0.995
                    var center = boundedCenter(
                        shifted(base, east: correctionEast, north: correctionNorth),
                        rider: rider, heading: pose.heading, distance: pose.distance)
                    setCamera(map, center: center, pose: pose)

                    // Use the real projected coordinates, not a screen-fixed
                    // marker. Correct the camera rather than the rider.
                    for _ in 0..<3 {
                        let point = map.convert(rider, toPointTo: map)
                        guard point.x.isFinite, point.y.isFinite else { break }
                        let targetX = min(width * 0.69, max(width * 0.31, point.x))
                        let targetY = min(height * 0.75, max(height * 0.65, point.y))
                        let dx = point.x - targetX, dy = point.y - targetY
                        let reach = map.camera.centerCoordinateDistance *
                            sin(Double(map.camera.pitch) * .pi / 180)
                        if abs(dx) < 1 && abs(dy) < 1 && eyeIsBehind(map, rider: rider) { break }
                        let candidate = map.convert(CGPoint(x: mid.x + dx, y: mid.y + dy),
                                                    toCoordinateFrom: map)
                        guard CLLocationCoordinate2DIsValid(candidate) else { break }
                        let shift = local(candidate, origin: center)
                        let length = hypot(shift.east, shift.north)
                        guard length.isFinite else { break }
                        let limit = max(3, pose.distance * 0.35)
                        let factor = length > 0.03 ? min(1, limit / length) : 0
                        center = boundedCenter(
                            shifted(center, east: shift.east * factor, north: shift.north * factor),
                            rider: rider, heading: pose.heading, distance: pose.distance,
                            horizontalReach: reach.isFinite ? reach : nil)
                        setCamera(map, center: center, pose: pose)
                    }

                    // A genuine projection outside the safe area has priority
                    // over the smooth camera rail. Recenter, and if necessary
                    // widen the view without changing the fixed camera pitch.
                    let actual = map.convert(rider, toPointTo: map)
                    if !insideViewport(actual, size: map.bounds.size) || !eyeIsBehind(map, rider: rider) {
                        center = rider
                        setCamera(map, center: center, pose: pose)
                        let recovered = map.convert(rider, toPointTo: map)
                        if !insideViewport(recovered, size: map.bounds.size) || !eyeIsBehind(map, rider: rider) {
                            setCamera(map, center: center, pose: pose,
                                      distance: min(12_000, pose.distance * 1.5))
                        }
                    }
                    let correction = local(center, origin: base)
                    correctionEast = correction.east
                    correctionNorth = correction.north
                    lastPose = pose
                }
            }
            rotateMarker(on: map)
        }

        private func checkAfterMapChange(_ mapView: MKMapView) {
            guard !applyingCamera else { return }
            rotateMarker(on: mapView)
            guard let surface, let rider = parent.rider, parent.pose != nil,
                  mapView.bounds.width > 0, mapView.bounds.height > 0,
                  !correctionQueued,
                  Date().timeIntervalSince(lastRescueAt) >= 0.25 else { return }
            let point = visibleMarkerPoint(on: mapView) ?? mapView.convert(rider, toPointTo: mapView)
            guard !insideViewport(point, size: mapView.bounds.size) ||
                !eyeIsBehind(mapView, rider: rider) else { return }
            correctionQueued = true
            lastRescueAt = Date()
            DispatchQueue.main.async { [weak self, weak surface] in
                guard let self else { return }
                self.correctionQueued = false
                guard let surface else { return }
                self.apply(to: surface, force: true)
            }
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            checkAfterMapChange(mapView)
        }

        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
            checkAfterMapChange(mapView)
        }

        func detach() {
            surface = nil
            installedRoute = nil
            routeRenderer = nil
            marker = nil
        }

        private func synchronizeRoute(on map: MKMapView) {
            if installedRoute !== parent.route {
                if let installedRoute { map.removeOverlay(installedRoute) }
                installedRoute = parent.route
                routeRenderer = nil
                lastProgress = -1
                lastPaint = .distantPast
                if let route = installedRoute {
                    // This is the original object returned by MKDirections when
                    // available, not MKPolyline(coordinates:) rebuilt every tick.
                    map.addOverlay(route, level: .aboveRoads)
                }
            }
            guard let renderer = routeRenderer else { return }
            paint(renderer, force: false)
        }

        private func paint(_ renderer: MKGradientPolylineRenderer, force: Bool) {
            let progress = min(1, max(0, parent.routeProgress))
            let free = parent.freeRide
            let now = Date()
            guard force || lastFreeRide != free ||
                (abs(progress - lastProgress) > 0.0000001 && now.timeIntervalSince(lastPaint) >= 0.10)
                else { return }
            let blue = free ? UIColor.systemCyan : UIColor(red: 0.03, green: 0.53, blue: 1, alpha: 1)
            // Exactly one native renderer, one continuous route, no overlapping
            // blue/orange strokes and no projected line floating over a hill.
            let transition: CGFloat = 0.000001
            if free || progress <= transition {
                renderer.setColors([blue, blue], locations: [0, 1])
            } else if progress >= 1 - transition {
                renderer.setColors([.systemOrange, .systemOrange], locations: [0, 1])
            } else {
                renderer.setColors([.systemOrange, .systemOrange, blue, blue],
                    locations: [0, progress - transition, progress + transition, 1])
            }
            lastProgress = progress
            lastFreeRide = free
            lastPaint = now
            renderer.setNeedsDisplay()
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKGradientPolylineRenderer(polyline: line)
            renderer.lineWidth = 5
            renderer.lineCap = .round
            renderer.lineJoin = .round
            routeRenderer = renderer
            paint(renderer, force: true)
            return renderer
        }

        private func synchronizeMarker(on map: MKMapView) {
            guard let rider = parent.rider, CLLocationCoordinate2DIsValid(rider) else {
                if let marker { map.removeAnnotation(marker) }
                marker = nil
                return
            }
            if let marker {
                if marker.coordinate.latitude != rider.latitude || marker.coordinate.longitude != rider.longitude {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    marker.coordinate = rider
                    CATransaction.commit()
                }
            } else {
                let annotation = MKPointAnnotation()
                annotation.coordinate = rider
                marker = annotation
                map.addAnnotation(annotation)
            }
        }

        private func visibleMarkerPoint(on map: MKMapView) -> CGPoint? {
            guard let marker, let view = map.view(for: marker), view.window != nil,
                  !view.isHidden else { return nil }
            let p = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: map)
            return p.x.isFinite && p.y.isFinite ? p : nil
        }

        private func rotateMarker(on map: MKMapView) {
            guard let marker, let view = map.view(for: marker) else { return }
            let rotation = CGFloat((parent.riderHeading - map.camera.heading) * .pi / 180)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view.transform = CGAffineTransform(rotationAngle: rotation)
            CATransaction.commit()
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let marker, (annotation as AnyObject) === marker else { return nil }
            let identifier = "indoor-rider-arrow"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                ?? MKAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            view.image = Self.arrowImage
            view.centerOffset = .zero
            view.displayPriority = .required
            view.collisionMode = .none
            view.canShowCallout = false
            view.isEnabled = false
            view.accessibilityLabel = "Fahrradposition"
            return view
        }

        private static let arrowImage: UIImage = {
            let size = CGSize(width: 14, height: 18)
            return UIGraphicsImageRenderer(size: size).image { _ in
                let arrow = UIBezierPath()
                arrow.move(to: CGPoint(x: 7, y: 1))
                arrow.addLine(to: CGPoint(x: 2, y: 15))
                arrow.addLine(to: CGPoint(x: 7, y: 12))
                arrow.addLine(to: CGPoint(x: 12, y: 15))
                arrow.close()
                UIColor.systemOrange.setFill()
                arrow.fill()
                UIColor.black.withAlphaComponent(0.85).setStroke()
                arrow.lineWidth = 0.75
                arrow.lineJoinStyle = .round
                arrow.stroke()
            }
        }()
    }
}
