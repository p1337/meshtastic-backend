import SwiftUI
import MapKit
import UIKit

struct IndoorFlightPose {
    let center: CLLocationCoordinate2D
    let distance: Double
    let heading: Double
}

/// The actual route and rider share ONE geographic projection above the map.
/// Apple does not expose a depth-test toggle for its photogrammetry renderer.
/// Drawing in the viewport avoids terrain occlusion, without changing any
/// geographic positions or drawing a second native polyline.
struct IndoorFlightMap: UIViewRepresentable {
    let pose: IndoorFlightPose?
    let rider: CLLocationCoordinate2D?
    let riderHeading: Double
    let future: [CLLocationCoordinate2D]
    let past: [CLLocationCoordinate2D]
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
    }

    final class Surface: UIView {
        let map = MKMapView(frame: .zero)
        let ink = RouteInk(frame: .zero)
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
            addSubview(ink)
            ink.isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func layoutSubviews() {
            super.layoutSubviews()
            map.frame = bounds
            ink.frame = bounds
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
            render()
        }

        private func checkAfterMapChange(_ mapView: MKMapView) {
            guard !applyingCamera else { return }
            render()
            guard let surface, let rider = parent.rider, parent.pose != nil,
                  mapView.bounds.width > 0, mapView.bounds.height > 0,
                  !correctionQueued,
                  Date().timeIntervalSince(lastRescueAt) >= 0.25 else { return }
            let point = mapView.convert(rider, toPointTo: mapView)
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

        private func render() {
            guard let surface else { return }
            let map = surface.map
            guard map.bounds.width > 0, map.bounds.height > 0 else { return }
            surface.ink.render(
                on: map, rider: parent.rider, heading: parent.riderHeading,
                future: parent.future, past: parent.past, freeRide: parent.freeRide
            )
        }
    }

    final class RouteInk: UIView {
        private let aheadLayer = CAShapeLayer()
        private let pastLayer = CAShapeLayer()
        private let arrowLayer = CAShapeLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            clipsToBounds = true // viewport only, never scene geometry
            isOpaque = false
            for line in [pastLayer, aheadLayer] {
                line.fillColor = nil
                line.lineCap = .round
                line.lineJoin = .round
                layer.addSublayer(line)
            }
            pastLayer.strokeColor = UIColor.systemOrange.cgColor
            pastLayer.lineWidth = 3.5
            aheadLayer.lineWidth = 4.5
            arrowLayer.fillColor = UIColor.systemOrange.cgColor
            arrowLayer.strokeColor = UIColor.black.withAlphaComponent(0.8).cgColor
            arrowLayer.lineWidth = 0.75
            arrowLayer.lineJoin = .round
            arrowLayer.shadowColor = UIColor.black.cgColor
            arrowLayer.shadowOpacity = 0.65
            arrowLayer.shadowRadius = 1
            arrowLayer.shadowOffset = CGSize(width: 0, height: 0.5)
            layer.addSublayer(arrowLayer)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            aheadLayer.frame = bounds
            pastLayer.frame = bounds
            arrowLayer.frame = bounds
            CATransaction.commit()
        }

        func render(on map: MKMapView, rider: CLLocationCoordinate2D?, heading: Double,
                    future: [CLLocationCoordinate2D], past: [CLLocationCoordinate2D], freeRide: Bool) {
            let extent = max(bounds.width, bounds.height)
            guard extent > 0 else { return }
            func project(_ coordinate: CLLocationCoordinate2D) -> CGPoint? {
                guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
                let p = map.convert(coordinate, toPointTo: map)
                guard p.x.isFinite, p.y.isFinite, abs(p.x) < extent * 20, abs(p.y) < extent * 20 else { return nil }
                return p
            }
            // Avoid joining points across the camera's near-plane singularity.
            func line(_ coordinates: [CLLocationCoordinate2D]) -> CGPath {
                let path = CGMutablePath()
                var previous: CGPoint?
                for coordinate in coordinates {
                    guard let point = project(coordinate) else { previous = nil; continue }
                    if let previous,
                       hypot(point.x - previous.x, point.y - previous.y) < extent * 2 {
                        path.addLine(to: point)
                    } else { path.move(to: point) }
                    previous = point
                }
                return path
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            aheadLayer.strokeColor = (freeRide ? UIColor.systemCyan : UIColor(red: 0.03, green: 0.53, blue: 1, alpha: 1)).cgColor
            aheadLayer.path = line(future)
            pastLayer.path = line(past)
            guard let rider, let center = project(rider) else {
                arrowLayer.path = nil
                return
            }
            // Use the same projected route geometry for orientation; the
            // center is the true rider coordinate, not a fixed HUD pixel.
            var rotation = CGFloat((heading - map.camera.heading) * .pi / 180)
            if let next = future.dropFirst().prefix(12).compactMap(project).first(where: {
                hypot($0.x - center.x, $0.y - center.y) >= 3
            }) {
                rotation = atan2(next.x - center.x, -(next.y - center.y))
            }
            let shape = CGMutablePath()
            let vertices: [CGPoint] = [
                CGPoint(x: 0, y: -8), CGPoint(x: -5, y: 6),
                CGPoint(x: 0, y: 3), CGPoint(x: 5, y: 6)
            ]
            for (index, v) in vertices.enumerated() {
                let p = CGPoint(x: center.x + v.x * cos(rotation) - v.y * sin(rotation),
                                y: center.y + v.x * sin(rotation) + v.y * cos(rotation))
                if index == 0 { shape.move(to: p) } else { shape.addLine(to: p) }
            }
            shape.closeSubpath()
            arrowLayer.path = shape
        }
    }
}
