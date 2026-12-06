import Foundation
import CoreGraphics

/// Keeps the rider visibly just above the lower map controls while preserving
/// useful route look-ahead. The screen anchor is calculated from the actual
/// map-view height, so 2D/3D projection and zoom no longer decide whether the
/// marker can collide with the bottom controls.
enum MapCameraPolicy {
    static let minimumZoomMeters = 250.0
    static let maximumZoomMeters = 10_000.0
    /// The original lower-third anchor plus the requested 15% screen-height
    /// lowering. `riderScreenY` still clamps this before the control hit areas.
    static let preferredRiderScreenFraction = (2.0 / 3.0) + 0.15
    static let minimumRiderControlGap = 15.0

    /// Keeps enough context at speed, but deliberately closes in before the
    /// next confirmed maneuver. The saved zoom remains the user's normal
    /// preference. Maneuver caps only narrow the view chosen by the existing
    /// speed policy.
    static func automaticZoomMeters(
        savedZoomMeters: Double,
        speedKmh: Double,
        distanceToNextManeuverMeters: Double?
    ) -> Double {
        let saved = min(max(
            savedZoomMeters.isFinite ? savedZoomMeters : minimumZoomMeters,
            minimumZoomMeters
        ), maximumZoomMeters)
        let safeSpeed = speedKmh.isFinite ? max(0, speedKmh) : 0
        var zoom = saved
        if safeSpeed >= 30 {
            zoom = max(zoom, 2_500)
        } else if safeSpeed >= 15 {
            zoom = max(zoom, 1_500)
        }

        guard let rawDistance = distanceToNextManeuverMeters,
              rawDistance.isFinite,
              rawDistance >= 0 else {
            return zoom
        }
        let maneuverCap: Double?
        switch rawDistance {
        case ...80:
            maneuverCap = 500
        case ...200:
            maneuverCap = 750
        case ...500:
            maneuverCap = 1_200
        case ...1_000:
            maneuverCap = 1_800
        default:
            maneuverCap = nil
        }
        guard let maneuverCap else { return zoom }
        return max(minimumZoomMeters, min(zoom, maneuverCap))
    }

    static func lookAheadDistance(zoomMeters: Double, is3D: Bool) -> Double {
        let safeZoom = min(max(zoomMeters, minimumZoomMeters), maximumZoomMeters)
        let safeFraction = 0.22
        return safeZoom * safeFraction
    }

    /// The setting is shown as a simple 0...30 degree rider-facing control.
    /// MapKit measures pitch from the overhead view, so the full 30 degree
    /// control range maps to a clearly inclined 60 degree camera.
    static func pitchDegrees(is3DEnabled: Bool, visualTiltDegrees: Double) -> Double {
        guard is3DEnabled else { return 0 }
        return min(max(visualTiltDegrees, 0), 30) * 2
    }

    /// Keep the real GPS marker clear of the video and the controls by
    /// choosing a nearby visible screen anchor, not moving the GPS point.
    static func unobscuredRiderPoint(preferred: CGPoint, mapSize: CGSize,
                                    overlay: CGRect?, cockpitBottom: CGFloat) -> CGPoint {
        guard let overlay, !overlay.isEmpty, !overlay.isNull,
              mapSize.width > 0, mapSize.height > 0 else { return preferred }
        let clearance: CGFloat = 32
        let blocked = overlay.insetBy(dx: -clearance, dy: -clearance)
        guard blocked.contains(preferred) else { return preferred }
        let minX = min(clearance, mapSize.width / 2)
        // The dashboard's right-hand action rail is itself an occlusion.
        let maxX = max(minX, mapSize.width - 86 - clearance)
        let maxY = max(clearance, min(mapSize.height - clearance, preferred.y))
        let minY = min(maxY, max(clearance, cockpitBottom + clearance))
        func clamped(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(maxX, max(minX, p.x)), y: min(maxY, max(minY, p.y)))
        }
        let candidates = [
            CGPoint(x: blocked.minX - 1, y: preferred.y),
            CGPoint(x: blocked.maxX + 1, y: preferred.y),
            CGPoint(x: preferred.x, y: blocked.minY - 1),
            CGPoint(x: minX, y: minY),
            CGPoint(x: maxX, y: minY),
            CGPoint(x: minX, y: maxY),
            CGPoint(x: maxX, y: maxY)
        ].map(clamped).filter { !blocked.contains($0) }
        var nearest = preferred
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for candidate in candidates {
            let dx: CGFloat = candidate.x - preferred.x
            let dy: CGFloat = candidate.y - preferred.y
            let distance: CGFloat = dx * dx + dy * dy
            if distance < bestDistance {
                bestDistance = distance
                nearest = candidate
            }
        }
        return nearest
    }

    static func riderScreenY(
        viewHeight: Double,
        controlHitSize: Double,
        controlsBottomPadding: Double,
        markerDiameter: Double,
        additionalBottomReservedHeight: Double = 0,
        measuredControlsTop: Double? = nil
    ) -> Double {
        let safeHeight = max(0, viewHeight)
        let safeControlSize = max(0, controlHitSize)
        let safeBottomPadding = max(0, controlsBottomPadding)
        let safeMarkerDiameter = max(0, markerDiameter)
        let safeAdditionalReserve = max(0, additionalBottomReservedHeight)
        let markerRadius = safeMarkerDiameter / 2
        let preferredY = safeHeight * preferredRiderScreenFraction
        let estimatedTop = safeHeight - safeBottomPadding - safeControlSize
        let measuredTop = measuredControlsTop.flatMap { value in
            value.isFinite && value >= 0 && value <= safeHeight ? value : nil
        }
        // Prefer the actual SwiftUI hit-area edge. UIKit safe-area estimates
        // alone cannot describe where a full-screen overlay really starts.
        let controlsTop = (measuredTop ?? estimatedTop) - safeAdditionalReserve
        let maximumSafeY = controlsTop - minimumRiderControlGap - markerRadius
        return max(markerRadius, min(preferredY, maximumSafeY))
    }
}


/// Indoor chase camera: no heading jitter inside a three-degree deadband,
/// a bounded turn rate, and the central half of the actual screen as a
/// horizontal tracking corridor. No marker coordinates are ever modified.
enum IndoorCameraMotionPolicy {
    static let minimumX = 0.25
    static let maximumX = 0.75
    static let minimumY = 0.42
    static let maximumY = 0.78

    static func angleDelta(_ from: Double, _ to: Double) -> Double {
        let d = (to - from + 180).truncatingRemainder(dividingBy: 360)
        return (d < 0 ? d + 360 : d) - 180
    }

    static func stepHeading(current: Double, target: Double, angularVelocity: Double, dt: Double) -> (heading: Double, velocity: Double) {
        guard current.isFinite, target.isFinite, angularVelocity.isFinite, dt.isFinite else { return (0, 0) }
        let time = max(0, min(0.15, dt))
        let delta = angleDelta(current, target)
        let deadband = 3.0
        let error = max(0, abs(delta) - deadband) * (delta < 0 ? -1 : 1)
        let requestedRate = min(24, max(-24, error / 1.25))
        let rateChange = min(40 * time, max(-40 * time, requestedRate - angularVelocity))
        var rate = min(24, max(-24, angularVelocity + rateChange))
        var change = rate * time
        if delta * change > 0 && abs(change) >= abs(delta) {
            change = delta
            rate = 0
        }
        let heading = (current + change).truncatingRemainder(dividingBy: 360)
        return (heading < 0 ? heading + 360 : heading, rate)
    }

    struct GroundRig {
        let clearance: Double
        let reach: Double
        let forward: Double
        let lateral: Double
    }

    /// The intended viewing angle is fixed near the horizon. MapKit applies
    /// its own pitch limits. Zoom scales the ground clearance and horizontal
    /// reach together; the eye cannot move ahead of the actual rider.
    static func groundRig(distance: Double, forwardOffset: Double, lateralOffset: Double) -> GroundRig {
        let d = min(12_000, max(60, distance.isFinite ? distance : 112))
        let clearance = max(3.5, d * cos(89 * .pi / 180))
        let reach = sqrt(max(1, d * d - clearance * clearance))
        let f = forwardOffset.isFinite ? forwardOffset : 0
        let l = lateralOffset.isFinite ? lateralOffset : 0
        return GroundRig(clearance: clearance, reach: reach,
                         forward: min(reach * 0.35, max(-reach * 0.25, f)),
                         lateral: min(reach * 0.38, max(-reach * 0.38, l)))
    }

    /// One feedback update per displayed frame. The camera target remains
    /// close to the actual rider; hitting a correction boundary changes
    /// the zoom assistance gradually, never resets the accumulated offset.
    struct FollowController {
        struct Output {
            let distance: Double
            let forward: Double
            let lateral: Double
        }

        private(set) var distance: Double?
        private(set) var forward = 0.0
        private(set) var lateral = 0.0
        private(set) var zoomAssist = 1.0
        private(set) var recovery = 0.0
        private var forwardTrim = 0.0
        private var lateralTrim = 0.0
        private var stableTime = 0.0

        private func clamp(_ value: Double, _ lo: Double, _ hi: Double) -> Double {
            min(hi, max(lo, value))
        }

        private func approach(_ value: Double, _ target: Double, dt: Double,
                              timeConstant: Double, maxRate: Double) -> Double {
            let step = (target - value) * (1 - exp(-dt / timeConstant))
            return value + clamp(step, -maxRate * dt, maxRate * dt)
        }

        mutating func step(requestedDistance: Double, speedMps: Double,
                           railForward: Double, railLateral: Double,
                           markerX: Double?, markerY: Double?,
                           cameraBehind: Bool, dt: Double) -> Output {
            let time = clamp(dt.isFinite ? dt : 1.0 / 30, 1.0 / 120, 0.10)
            let speed = max(0, speedMps.isFinite ? speedMps : 0)
            let manual = clamp(requestedDistance.isFinite ? requestedDistance : 112, 60, 12_000)
            // Extreme demo speeds need enough distance for several motion
            // frames. Normal cycling speeds never override the user's zoom.
            let nominal = clamp(max(manual, speed * 1.25), 60, 12_000)
            let oldDistance = distance ?? nominal
            let valid = markerX.map(\.isFinite) == true && markerY.map(\.isFinite) == true
            let x = valid ? (markerX ?? 0.5) : 0.5
            let y = valid ? (markerY ?? 0.64) : 0.64
            let correction = valid ? IndoorCameraMotionPolicy.correctionTarget(x: x, y: y) : nil
            let severe = !valid || !cameraBehind ||
                x < 0.10 || x > 0.90 || y < 0.15 || y > 0.86

            let beforeForward = forwardTrim
            let beforeLateral = lateralTrim
            if let correction {
                // In a forward-facing camera, moving the look-at point
                // forward makes the rider move DOWN in the viewport.
                // A low marker therefore requires a NEGATIVE forward trim.
                forwardTrim = clamp(forwardTrim - (y - correction.y) * 1.8 * time, -0.48, 0.48)
                lateralTrim = clamp(lateralTrim + (x - correction.x) * 1.8 * time, -0.48, 0.48)
                stableTime = 0
            } else if valid && !severe {
                stableTime += time
                if stableTime > 0.9 && x > 0.34 && x < 0.66 && y > 0.53 && y < 0.72 {
                    forwardTrim = approach(forwardTrim, 0, dt: time, timeConstant: 3.5, maxRate: 0.12)
                    lateralTrim = approach(lateralTrim, 0, dt: time, timeConstant: 3.5, maxRate: 0.12)
                }
            } else {
                stableTime = 0
            }

            // Do not wind up the controller against a saturated offset.
            let saturated = correction != nil &&
                (abs(forwardTrim) >= 0.40 || abs(lateralTrim) >= 0.40 ||
                 (abs(forwardTrim - beforeForward) < 0.000001 && abs(forwardTrim) >= 0.47) ||
                 (abs(lateralTrim - beforeLateral) < 0.000001 && abs(lateralTrim) >= 0.47))
            let recoveryTarget = severe ? 1.0 : (saturated ? 0.65 : 0.0)
            recovery = approach(recovery, recoveryTarget, dt: time,
                                timeConstant: recoveryTarget > recovery ? 0.25 : 1.4,
                                maxRate: 2.8)
            if severe || saturated {
                let target = severe ? 2.5 : 1.65
                zoomAssist = approach(zoomAssist, max(zoomAssist, target), dt: time,
                                      timeConstant: 0.65, maxRate: 1.35)
            } else if stableTime > 1.25 {
                zoomAssist = approach(zoomAssist, 1, dt: time, timeConstant: 2.4, maxRate: 0.35)
            }
            let desiredDistance = clamp(nominal * zoomAssist, 60, 12_000)
            // Logarithmic distance limiting avoids a jump at ANY zoom level.
            let logDistance = approach(log(oldDistance), log(desiredDistance), dt: time,
                                       timeConstant: 0.42, maxRate: 1.25)
            let newDistance = exp(logDistance)
            distance = newDistance

            // Fade the predictive camera rail toward the actual rider as
            // visibility becomes critical. Never zero either applied offset.
            let railWeight = 1 - recovery
            let trimWeight = 1 - recovery * 0.72
            let lead = newDistance * 0.065
            let baseF = railForward.isFinite ? railForward : 0
            let baseL = railLateral.isFinite ? railLateral : 0
            let desiredF = clamp((baseF + lead) * railWeight +
                                 forwardTrim * newDistance * trimWeight,
                                 -newDistance * 0.25, newDistance * 0.25)
            let desiredL = clamp(baseL * railWeight + lateralTrim * newDistance * trimWeight,
                                 -newDistance * 0.32, newDistance * 0.32)
            let offsetRate = max(12, newDistance * (0.85 + recovery * 0.65))
            let tau = 0.35 - recovery * 0.13
            forward = clamp(approach(forward, desiredF, dt: time, timeConstant: tau, maxRate: offsetRate),
                            -newDistance * 0.25, newDistance * 0.25)
            lateral = clamp(approach(lateral, desiredL, dt: time, timeConstant: tau, maxRate: offsetRate),
                            -newDistance * 0.32, newDistance * 0.32)
            return Output(distance: newDistance, forward: forward, lateral: lateral)
        }
    }

    static func insideViewport(x: Double, y: Double) -> Bool {
        x.isFinite && y.isFinite && x >= minimumX && x <= maximumX && y >= minimumY && y <= maximumY
    }

    static func correctionTarget(x: Double, y: Double) -> (x: Double, y: Double)? {
        guard x.isFinite, y.isFinite, !insideViewport(x: x, y: y) else { return nil }
        let tx = x < minimumX ? 0.28 : (x > maximumX ? 0.72 : x)
        let ty = y < minimumY ? 0.52 : (y > maximumY ? 0.71 : y)
        return (tx, ty)
    }
}


/// Bounded, overlapping terrain probe windows. Dense near the rider and
/// progressively coarser far away; preserve original corner vertices.
enum IndoorTerrainSamplingPolicy {
    static let lineWidthPoints = 4.5
    static let maximumSamples = 360

    static func sampleDistances(routeDistances: [Double], along: Double, cameraDistance: Double) -> [Double] {
        guard routeDistances.count > 1, let total = routeDistances.last,
              total.isFinite, total > 0, along.isFinite else { return [] }
        let d = min(total, max(0, along))
        let zoom = min(12_000, max(60, cameraDistance.isFinite ? cameraDistance : 112))
        let nearStart = max(0, floor((d - 180) / 24) * 24)
        let nearEnd = min(total, ceil((d + 420) / 24) * 24)
        let start = max(0, floor((d - max(240, min(2400, zoom * 1.5))) / 24) * 24)
        let end = min(total, ceil((d + max(700, min(18_000, zoom * 5))) / 24) * 24)

        func lowerBound(_ value: Double) -> Int {
            var lo = 0, hi = routeDistances.count
            while lo < hi {
                let mid = lo + (hi - lo) / 2
                if routeDistances[mid] < value { lo = mid + 1 } else { hi = mid }
            }
            return lo
        }

        func band(_ lo: Double, _ hi: Double, step: Double, budget: Int) -> [Double] {
            guard hi >= lo, budget > 1 else { return [] }
            var values = [lo, hi]
            var sample = ceil(lo / step) * step
            while sample < hi {
                values.append(sample)
                sample += step
            }
            // Include original vertices, particularly turns. The minimum
            // separation avoids tens of thousands of nearly identical GPX points.
            let begin = lowerBound(lo)
            var previous = lo - step
            if begin < routeDistances.count {
                for i in begin..<routeDistances.count {
                    let v = routeDistances[i]
                    if v > hi { break }
                    if v.isFinite && v - previous >= max(0.75, step * 0.35) {
                        values.append(v); previous = v
                    }
                }
            }
            let keys = Set(values.map { Int64(($0 * 1000).rounded()) })
            let sorted = keys.sorted().map { Double($0) / 1000 }
            guard sorted.count > budget else { return sorted }
            return (0..<budget).map { i in
                sorted[Int((Double(i) * Double(sorted.count - 1) / Double(budget - 1)).rounded())]
            }
        }
        let near = band(nearStart, nearEnd, step: 5, budget: 230)
        let rear = band(start, nearStart, step: max(12, (nearStart - start) / 18), budget: 40)
        let far = band(nearEnd, end, step: max(12, (end - nearEnd) / 40), budget: 90)
        let unique = Set((rear + near + far).map { Int64(($0 * 1000).rounded()) })
        return unique.sorted().map { min(total, max(0, Double($0) / 1000)) }
    }
}


/// Display-only interpolation between real GPS fixes. It does not alter GPS,
/// statistics, route progress or exported track samples.
enum OutdoorMapMotionPolicy {
    static func duration(fixInterval: Double) -> Double {
        guard fixInterval.isFinite, fixInterval > 0 else { return 0.8 }
        return max(0.25, min(1.15, fixInterval * 0.98))
    }

    static func fraction(elapsed: Double, duration: Double) -> Double {
        guard elapsed.isFinite, duration.isFinite, duration > 0 else { return 1 }
        return min(1, max(0, elapsed / duration))
    }

    static func linear(_ start: Double, _ end: Double, fraction: Double) -> Double {
        start + (end - start) * min(1, max(0, fraction))
    }

    static func angleDelta(_ start: Double, _ end: Double) -> Double {
        let d = (end - start + 180).truncatingRemainder(dividingBy: 360)
        return (d < 0 ? d + 360 : d) - 180
    }

    static func heading(_ start: Double, _ end: Double, fraction: Double) -> Double {
        let angle = start + angleDelta(start, end) * min(1, max(0, fraction))
        let wrapped = angle.truncatingRemainder(dividingBy: 360)
        return wrapped < 0 ? wrapped + 360 : wrapped
    }

    static func longitude(_ start: Double, _ end: Double, fraction: Double) -> Double {
        let angle = heading(start, end, fraction: fraction)
        return angle > 180 ? angle - 360 : angle
    }

    static func zoom(_ start: Double, _ end: Double, fraction: Double) -> Double {
        let a = max(1, start), b = max(1, end)
        return exp(linear(log(a), log(b), fraction: fraction))
    }

    /// Avoid continuously changing a settled camera on repeated sensor and
    /// timer updates. Subpixel motion is accumulated against the last applied
    /// pose, never against the previous discarded request.
    static func needsCameraUpdate(movementMeters: Double, headingDelta: Double,
                                  distanceDelta: Double, pitchDelta: Double) -> Bool {
        movementMeters >= 0.18 || abs(headingDelta) >= 0.08 ||
            abs(distanceDelta) >= 0.5 || abs(pitchDelta) >= 0.1
    }

    static func anchorStep(current: Double, target: Double, dt: Double, bound: Double) -> Double {
        let safeBound = max(0, bound)
        let time = max(0, min(0.1, dt))
        let goal = min(safeBound, max(-safeBound, target))
        let value = current + (goal - current) * (1 - exp(-time / 0.38))
        return min(safeBound, max(-safeBound, value))
    }
}
