import Foundation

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
    static let minimumY = 0.38
    static let maximumY = 0.66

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

    static func insideViewport(x: Double, y: Double) -> Bool {
        x.isFinite && y.isFinite && x >= minimumX && x <= maximumX && y >= minimumY && y <= maximumY
    }

    static func correctionTarget(x: Double, y: Double) -> (x: Double, y: Double)? {
        guard x.isFinite, y.isFinite, !insideViewport(x: x, y: y) else { return nil }
        let tx = x < minimumX ? 0.28 : (x > maximumX ? 0.72 : x)
        let ty = y < minimumY ? 0.41 : (y > maximumY ? 0.63 : y)
        return (tx, ty)
    }
}
