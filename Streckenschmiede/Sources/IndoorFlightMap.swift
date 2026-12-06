import SwiftUI
import MapKit
import UIKit

struct IndoorFlightPose {
    let center: CLLocationCoordinate2D
    let distance: Double
    let heading: Double
}

/// Immutable simulation geometry. A renderer never replaces it with a
/// different road just to obtain Apple's private native route format.
struct IndoorFlightRoute {
    let id = UUID()
    let coordinates: [CLLocationCoordinate2D]
    let distances: [Double]

    func coordinate(at meters: Double) -> CLLocationCoordinate2D? {
        guard coordinates.count == distances.count, !coordinates.isEmpty,
              let last = distances.last, meters.isFinite else { return nil }
        let d = min(last, max(0, meters))
        var lo = 0, hi = distances.count - 1
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if distances[mid] < d { lo = mid + 1 } else { hi = mid }
        }
        guard lo > 0 else { return coordinates[0] }
        let span = distances[lo] - distances[lo - 1]
        let t = span > 0 ? (d - distances[lo - 1]) / span : 0
        let a = coordinates[lo - 1], b = coordinates[lo]
        let delta = (b.longitude - a.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
        return CLLocationCoordinate2D(
            latitude: a.latitude + (b.latitude - a.latitude) * t,
            longitude: (a.longitude + delta * t + 540).truncatingRemainder(dividingBy: 360) - 180)
    }
}

/// MapKit supplies the terrain-aware *annotation* placement. We read the
/// actual laid-out UIKit annotation views and connect their screen positions
/// in a single, constant-width layer above the map. No flat convert(lat/lon)
/// path, no second MKPolyline, no native gradient mesh and no scene depth test.
struct IndoorFlightMap: UIViewRepresentable {
    let pose: IndoorFlightPose?
    let rider: CLLocationCoordinate2D?
    let riderHeading: Double
    let route: IndoorFlightRoute?
    let routeAlong: Double
    let freeRide: Bool
    let signalPaths: [[CLLocationCoordinate2D]]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface(frame: .zero)
        surface.map.delegate = context.coordinator
        surface.onLayout = { [weak coordinator = context.coordinator, weak surface] in
            guard let coordinator, let surface else { return }
            coordinator.apply(to: surface, force: true)
        }
        surface.onFrame = { [weak coordinator = context.coordinator] in
            coordinator?.render()
        }
        return surface
    }

    func updateUIView(_ surface: Surface, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply(to: surface)
    }

    static func dismantleUIView(_ surface: Surface, coordinator: Coordinator) {
        surface.stopFrames()
        surface.map.delegate = nil
        surface.onLayout = nil
        surface.onFrame = nil
        coordinator.detach()
    }

    final class Surface: UIView {
        let map = MKMapView(frame: .zero)
        let ink = RouteInk(frame: .zero)
        var onLayout: (() -> Void)?
        var onFrame: (() -> Void)?
        private var laidOutSize: CGSize = .zero
        private var frameLink: CADisplayLink?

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
            ink.accessibilityElementsHidden = true
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { stopFrames(); return }
            guard frameLink == nil else { return }
            let link = CADisplayLink(target: self, selector: #selector(drawFrame))
            link.preferredFramesPerSecond = 30
            link.add(to: .main, forMode: .common)
            frameLink = link
        }

        @objc private func drawFrame() { onFrame?() }

        func stopFrames() {
            frameLink?.invalidate()
            frameLink = nil
        }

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

    final class TerrainAnchor: NSObject, MKAnnotation {
        let coordinate: CLLocationCoordinate2D
        let meters: Double
        init(coordinate: CLLocationCoordinate2D, meters: Double) {
            self.coordinate = coordinate
            self.meters = meters
        }
    }

    struct ProjectedSample {
        let meters: Double
        let point: CGPoint?
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: IndoorFlightMap
        private weak var surface: Surface?
        private var installedRouteID: UUID?
        private var anchors: [Int64: TerrainAnchor] = [:]
        private var orderedAnchors: [TerrainAnchor] = []
        private var branchAnchors: [[TerrainAnchor]] = []
        private var branchSignature: Int?
        private var lastSampleAlong = -Double.infinity
        private var lastSampleZoom = 0.0
        private var marker: MKPointAnnotation?
        private var lastPose: IndoorFlightPose?
        private var lastCameraRider: CLLocationCoordinate2D?
        private var correctionEast = 0.0
        private var correctionNorth = 0.0
        private var missingMarkerFrames = 0
        private var applyingCamera = false

        init(_ parent: IndoorFlightMap) { self.parent = parent }

        private func local(_ point: CLLocationCoordinate2D, origin: CLLocationCoordinate2D) -> (east: Double, north: Double) {
            let scale = 111_320 * max(0.01, cos(origin.latitude * .pi / 180))
            let lon = (point.longitude - origin.longitude + 540).truncatingRemainder(dividingBy: 360) - 180
            return (lon * scale, (point.latitude - origin.latitude) * 111_320)
        }

        private func shifted(_ origin: CLLocationCoordinate2D, east: Double, north: Double) -> CLLocationCoordinate2D {
            let scale = 111_320 * max(0.01, cos(origin.latitude * .pi / 180))
            return CLLocationCoordinate2D(
                latitude: origin.latitude + north / 111_320,
                longitude: (origin.longitude + east / scale + 540).truncatingRemainder(dividingBy: 360) - 180)
        }

        private func key(_ meters: Double) -> Int64 { Int64((meters * 1000).rounded()) }

        func apply(to surface: Surface, force: Bool = false) {
            self.surface = surface
            let map = surface.map
            guard map.bounds.width > 0, map.bounds.height > 0 else { return }
            synchronizeAnchors(on: map, force: force)
            synchronizeBranchAnchors(on: map)
            // Measure the terrain-adjusted marker before changing the camera.
            // Raw map.convert is not a reliable 3D screen anchor on slopes.
            let previousMarkerPoint = marker.flatMap { annotationPoint($0, on: map) }
            synchronizeMarker(on: map)
            updateCamera(on: map, actual: previousMarkerPoint, force: force)
            rotateMarker(on: map)
            render()
        }

        private func synchronizeAnchors(on map: MKMapView, force: Bool) {
            guard let route = parent.route, route.coordinates.count > 1,
                  route.distances.count == route.coordinates.count else {
                if !orderedAnchors.isEmpty { map.removeAnnotations(orderedAnchors) }
                anchors = [:]; orderedAnchors = []; installedRouteID = nil
                lastSampleAlong = -Double.infinity
                return
            }
            let zoom = parent.pose?.distance ?? 112
            let along = parent.routeAlong
            guard force || installedRouteID != route.id || abs(along - lastSampleAlong) >= 24 ||
                abs(zoom - lastSampleZoom) > max(10, lastSampleZoom * 0.18) else { return }
            let distances = IndoorTerrainSamplingPolicy.sampleDistances(
                routeDistances: route.distances, along: along, cameraDistance: zoom)
            var next: [Int64: TerrainAnchor] = [:]
            var added: [TerrainAnchor] = []
            for d in distances {
                guard let coordinate = route.coordinate(at: d),
                      CLLocationCoordinate2DIsValid(coordinate) else { continue }
                let k = key(d)
                if let existing = anchors[k],
                   abs(existing.coordinate.latitude - coordinate.latitude) < 0.00000001,
                   abs(existing.coordinate.longitude - coordinate.longitude) < 0.00000001 {
                    next[k] = existing
                } else {
                    let anchor = TerrainAnchor(coordinate: coordinate, meters: d)
                    next[k] = anchor
                    added.append(anchor)
                }
            }
            let removed = anchors.compactMap { item -> TerrainAnchor? in
                next[item.key] === item.value ? nil : item.value
            }
            if !added.isEmpty { map.addAnnotations(added) }
            if !removed.isEmpty { map.removeAnnotations(removed) }
            anchors = next
            orderedAnchors = next.values.sorted { $0.meters < $1.meters }
            installedRouteID = route.id
            lastSampleAlong = along
            lastSampleZoom = zoom
        }

        private func synchronizeBranchAnchors(on map: MKMapView) {
            var hasher = Hasher()
            for path in parent.signalPaths {
                hasher.combine(path.count)
                for q in path {
                    hasher.combine(Int64((q.latitude * 10_000_000).rounded()))
                    hasher.combine(Int64((q.longitude * 10_000_000).rounded()))
                }
            }
            let signature = hasher.finalize()
            guard signature != branchSignature else { return }
            map.removeAnnotations(branchAnchors.flatMap { $0 })
            branchAnchors = parent.signalPaths.prefix(3).map { path in
                path.prefix(40).enumerated().map {
                    TerrainAnchor(coordinate: $0.element, meters: Double($0.offset))
                }
            }
            map.addAnnotations(branchAnchors.flatMap { $0 })
            branchSignature = signature
        }

        private func synchronizeMarker(on map: MKMapView) {
            guard let rider = parent.rider, CLLocationCoordinate2DIsValid(rider) else {
                if let marker { map.removeAnnotation(marker) }
                marker = nil
                return
            }
            if let marker {
                if marker.coordinate.latitude != rider.latitude || marker.coordinate.longitude != rider.longitude {
                    UIView.performWithoutAnimation {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        marker.coordinate = rider
                        CATransaction.commit()
                    }
                }
            } else {
                let annotation = MKPointAnnotation()
                annotation.coordinate = rider
                marker = annotation
                map.addAnnotation(annotation)
            }
        }

        private func annotationPoint(_ annotation: MKAnnotation, on map: MKMapView) -> CGPoint? {
            guard let view = map.view(for: annotation), view.superview != nil,
                  view.window != nil, !view.isHidden else { return nil }
            let p = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: map)
            let extent = max(map.bounds.width, map.bounds.height)
            guard p.x.isFinite, p.y.isFinite, abs(p.x) < extent * 4, abs(p.y) < extent * 4 else { return nil }
            return p
        }

        private func updateCamera(on map: MKMapView, actual: CGPoint?, force: Bool) {
            guard let pose = parent.pose, let rider = parent.rider,
                  CLLocationCoordinate2DIsValid(rider), pose.distance.isFinite, pose.distance > 0 else { return }
            let width = Double(map.bounds.width), height = Double(map.bounds.height)
            let angle = pose.heading * .pi / 180
            let base = local(pose.center, origin: rider)
            // A small positive focus lead gives more room to see the next road.
            // The camera eye itself is explicitly placed behind the rider.
            let lead = pose.distance * 0.10
            let baseForward = base.east * sin(angle) + base.north * cos(angle) + lead
            let baseSide = base.east * cos(angle) - base.north * sin(angle)

            let moved = lastCameraRider.map { previous -> Double in
                let d = local(rider, origin: previous)
                return hypot(d.east, d.north)
            } ?? .infinity
            if moved > max(250, pose.distance * 2) {
                correctionEast = 0; correctionNorth = 0; missingMarkerFrames = 0
            }
            var corrective = false
            var rescue = false
            if let actual {
                missingMarkerFrames = 0
                let x = Double(actual.x) / width, y = Double(actual.y) / height
                if x < 0.06 || x > 0.94 || y < 0.10 || y > 0.90 {
                    rescue = true
                } else if let target = IndoorCameraMotionPolicy.correctionTarget(x: x, y: y) {
                    // Feedback from the real, terrain-adjusted marker. Bounded
                    // small steps avoid repeated setCamera calls and oscillation.
                    let limit = max(0.5, pose.distance * 0.035)
                    let side = min(limit, max(-limit, (x - target.x) * pose.distance * 0.55))
                    let forward = min(limit, max(-limit, (y - target.y) * pose.distance * 0.75))
                    correctionEast += forward * sin(angle) + side * cos(angle)
                    correctionNorth += forward * cos(angle) - side * sin(angle)
                    corrective = true
                } else if x > 0.34 && x < 0.66 && y > 0.52 && y < 0.74 {
                    correctionEast *= 0.995
                    correctionNorth *= 0.995
                }
            } else {
                missingMarkerFrames += 1
                // The native annotation can disappear when the camera is
                // inside terrain. Reacquire from the real rider coordinate;
                // never draw a screen-fixed fake arrow.
                if missingMarkerFrames >= 3 { rescue = true }
            }
            // Apple's actual pitch is clamped by the terrain and zoom. Check
            // that its effective eye still lies behind the current rider.
            if lastPose != nil {
                let c = map.camera
                let offset = local(c.centerCoordinate, origin: rider)
                let heading = c.heading * .pi / 180
                let reach = c.centerCoordinateDistance * sin(Double(c.pitch) * .pi / 180)
                let forward = offset.east * sin(heading) + offset.north * cos(heading)
                if reach.isFinite && forward.isFinite && reach - forward < max(1, reach * 0.12) {
                    rescue = true
                }
            }

            var forward = baseForward + correctionEast * sin(angle) + correctionNorth * cos(angle)
            var side = baseSide + correctionEast * cos(angle) - correctionNorth * sin(angle)
            if rescue {
                forward = 0
                side = 0
                corrective = true
            }
            let rig = IndoorCameraMotionPolicy.groundRig(distance: pose.distance,
                                                           forwardOffset: forward, lateralOffset: side)
            // Retain only the permitted correction; this prevents integral
            // windup while a hill or an unavailable tile affects projection.
            correctionEast = (rig.forward - baseForward) * sin(angle) + (rig.lateral - baseSide) * cos(angle)
            correctionNorth = (rig.forward - baseForward) * cos(angle) - (rig.lateral - baseSide) * sin(angle)
            let center = shifted(rider,
                east: rig.forward * sin(angle) + rig.lateral * cos(angle),
                north: rig.forward * cos(angle) - rig.lateral * sin(angle))
            let eye = shifted(rider,
                east: (rig.forward - rig.reach) * sin(angle) + rig.lateral * cos(angle),
                north: (rig.forward - rig.reach) * cos(angle) - rig.lateral * sin(angle))
            guard CLLocationCoordinate2DIsValid(center), CLLocationCoordinate2DIsValid(eye) else { return }
            let changed = lastPose.map { previous in
                let d = local(center, origin: previous.center)
                return hypot(d.east, d.north) > 0.04 ||
                    abs(IndoorCameraMotionPolicy.angleDelta(previous.heading, pose.heading)) > 0.04 ||
                    abs(previous.distance - pose.distance) > 0.12
            } ?? true
            guard force || changed || corrective || moved > 0.1 else { return }
            applyingCamera = true
            defer { applyingCamera = false }
            // Documented ground-relative altitude, not a constant absolute Z.
            // The actual annotation feedback above handles remaining relief
            // differences between the camera eye and its focus.
            let camera = MKMapCamera(lookingAtCenter: center, fromEyeCoordinate: eye,
                                     eyeAltitude: rig.clearance)
            map.setCamera(camera, animated: false)
            lastPose = IndoorFlightPose(center: center, distance: pose.distance, heading: pose.heading)
            lastCameraRider = rider
        }

        func render() {
            guard !applyingCamera, let surface, surface.window != nil else { return }
            let map = surface.map
            guard map.bounds.width > 0, map.bounds.height > 0 else { return }
            let markerPoint = marker.flatMap { annotationPoint($0, on: map) }
            let samples = orderedAnchors.map {
                ProjectedSample(meters: $0.meters, point: annotationPoint($0, on: map))
            }
            let branches = branchAnchors.map { path in path.map { annotationPoint($0, on: map) } }
            surface.ink.render(samples: samples, rider: markerPoint, along: parent.routeAlong,
                               freeRide: parent.freeRide, zoom: parent.pose?.distance ?? 112,
                               branches: branches)
            rotateMarker(on: map)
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
            if annotation is TerrainAnchor {
                let identifier = "terrain-route-anchor"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                    ?? MKAnnotationView(annotation: annotation, reuseIdentifier: identifier)
                view.annotation = annotation
                view.image = Self.anchorImage
                view.centerOffset = .zero
                view.displayPriority = .required
                view.collisionMode = .none
                view.zPriority = .min
                view.isHidden = false
                view.isEnabled = false
                view.isAccessibilityElement = false
                return view
            }
            guard let marker, (annotation as AnyObject) === marker else { return nil }
            let identifier = "indoor-rider-arrow"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                ?? MKAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            view.image = Self.arrowImage
            view.centerOffset = .zero
            view.displayPriority = .required
            view.collisionMode = .none
            view.zPriority = .max
            view.canShowCallout = false
            view.isHidden = false
            view.isEnabled = false
            view.accessibilityLabel = "Fahrradposition"
            return view
        }

        // Do not hide these views: MapKit must lay them out on the 3D terrain.
        // Their virtually transparent image only supplies a valid 2x2 view.
        private static let anchorImage: UIImage = {
            UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
                context.cgContext.setFillColor(UIColor.black.withAlphaComponent(0.01).cgColor)
                context.cgContext.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
            }
        }()

        // Restore the readable orange arrow before the excessive reduction.
        // No black disk, no world-space scaling, no depth-clipped polygon.
        private static let arrowImage: UIImage = {
            UIGraphicsImageRenderer(size: CGSize(width: 24, height: 30)).image { _ in
                let arrow = UIBezierPath()
                arrow.move(to: CGPoint(x: 12, y: 2))
                arrow.addLine(to: CGPoint(x: 3, y: 27))
                arrow.addLine(to: CGPoint(x: 12, y: 21))
                arrow.addLine(to: CGPoint(x: 21, y: 27))
                arrow.close()
                UIColor.systemOrange.setFill()
                arrow.fill()
                UIColor.black.withAlphaComponent(0.8).setStroke()
                arrow.lineWidth = 1.1
                arrow.lineJoinStyle = .round
                arrow.stroke()
            }
        }()

        func detach() {
            surface = nil
            anchors = [:]
            orderedAnchors = []
            branchAnchors = []
            branchSignature = nil
            marker = nil
        }
    }

    final class RouteInk: UIView {
        private let aheadLayer = CAShapeLayer()
        private let pastLayer = CAShapeLayer()
        private let signalLayer = CAShapeLayer()
        private let markerMask = CAShapeLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            clipsToBounds = true // only the screen boundary, never 3D objects
            isOpaque = false
            for line in [pastLayer, aheadLayer, signalLayer] {
                line.fillColor = nil
                line.lineCap = .round
                line.lineJoin = .round
                line.lineWidth = CGFloat(IndoorTerrainSamplingPolicy.lineWidthPoints)
                layer.addSublayer(line)
            }
            pastLayer.strokeColor = UIColor.systemOrange.cgColor
            signalLayer.strokeColor = UIColor.systemGreen.cgColor
            signalLayer.shadowColor = UIColor.systemGreen.cgColor
            signalLayer.shadowOpacity = 0.8
            signalLayer.shadowRadius = 4
            signalLayer.shadowOffset = .zero
            markerMask.fillRule = .evenOdd
            markerMask.fillColor = UIColor.black.cgColor
            layer.mask = markerMask
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            aheadLayer.frame = bounds
            pastLayer.frame = bounds
            signalLayer.frame = bounds
            markerMask.frame = bounds
            CATransaction.commit()
        }

        func render(samples: [ProjectedSample], rider: CGPoint?, along: Double,
                    freeRide: Bool, zoom: Double, branches: [[CGPoint?]]) {
            guard bounds.width > 0, bounds.height > 0 else { return }
            var projected = samples
            if let rider {
                // Both colors meet at the actual terrain-projected rider.
                projected.removeAll { abs($0.meters - along) < 0.001 }
                let insertion = projected.firstIndex { $0.meters > along } ?? projected.endIndex
                projected.insert(ProjectedSample(meters: along, point: rider), at: insertion)
            }
            let ahead = CGMutablePath(), past = CGMutablePath()
            var previous: (meters: Double, point: CGPoint)?
            var lastAhead: CGPoint?, lastPast: CGPoint?
            let extent = max(bounds.width, bounds.height)
            func append(_ path: CGMutablePath, last: inout CGPoint?, from: CGPoint, to: CGPoint) {
                if let last, hypot(last.x - from.x, last.y - from.y) < 0.1 {
                    path.addLine(to: to)
                } else {
                    path.move(to: from)
                    path.addLine(to: to)
                }
                last = to
            }
            for sample in projected {
                guard let point = sample.point else { continue }
                if let old = previous {
                    let gap = sample.meters - old.meters
                    let near = min(abs(sample.meters - along), abs(old.meters - along)) < 420
                    let allowedGap = near ? 24.0 : max(35, min(320, zoom * 0.17))
                    if gap > 0 && gap <= allowedGap &&
                        hypot(point.x - old.point.x, point.y - old.point.y) < extent * 1.8 {
                        if freeRide || old.meters >= along {
                            append(ahead, last: &lastAhead, from: old.point, to: point)
                        } else if sample.meters <= along {
                            append(past, last: &lastPast, from: old.point, to: point)
                        } else {
                            let fraction = CGFloat((along - old.meters) / gap)
                            let split = rider ?? CGPoint(x: old.point.x + (point.x - old.point.x) * fraction,
                                                        y: old.point.y + (point.y - old.point.y) * fraction)
                            append(past, last: &lastPast, from: old.point, to: split)
                            append(ahead, last: &lastAhead, from: split, to: point)
                        }
                    } else {
                        // Never bridge a missing terrain projection with a
                        // long, invented shortcut across the forest or hillside.
                        lastAhead = nil; lastPast = nil
                    }
                }
                previous = (sample.meters, point)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            aheadLayer.strokeColor = (freeRide ? UIColor.systemCyan :
                UIColor(red: 0.03, green: 0.53, blue: 1, alpha: 1)).cgColor
            aheadLayer.path = ahead
            pastLayer.path = past
            let signals = CGMutablePath()
            for branch in branches {
                var previous: CGPoint?
                for sample in branch {
                    guard let point = sample else { previous = nil; continue }
                    if let previous, hypot(point.x - previous.x, point.y - previous.y) < extent * 0.8 {
                        signals.addLine(to: point)
                    } else { signals.move(to: point) }
                    previous = point
                }
            }
            signalLayer.path = signals
            signalLayer.opacity = Float(IndoorTurnDirection.blinkOpacity())
            // The native orange arrow remains above the line visually. The
            // transparent cutout is a screen-space mask, not terrain clipping.
            let mask = CGMutablePath()
            mask.addRect(bounds)
            if let rider {
                mask.addEllipse(in: CGRect(x: rider.x - 12, y: rider.y - 12, width: 24, height: 24))
            }
            markerMask.path = mask
        }
    }
}
