import Foundation

private func mapCameraExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Map camera policy test failed: \(message)\n".utf8))
        exit(1)
    }
}

private func mapCameraApproximatelyEqual(_ left: Double, _ right: Double) -> Bool {
    abs(left - right) < 0.000_001
}

@main
enum MapCameraPolicySelfTest {
    static func main() {
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: 500,
                speedKmh: 32,
                distanceToNextManeuverMeters: nil
            ) == 2_500,
            "high speed must preserve useful route context without a maneuver"
        )
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: 3_000,
                speedKmh: 32,
                distanceToNextManeuverMeters: 950
            ) == 1_800,
            "an upcoming maneuver must override a wide speed zoom"
        )
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: 3_000,
                speedKmh: 32,
                distanceToNextManeuverMeters: 180
            ) == 750,
            "the camera must close in progressively before the maneuver"
        )
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: 250,
                speedKmh: 18,
                distanceToNextManeuverMeters: 50
            ) == 500,
            "the closest maneuver band must remain readable at riding speed"
        )
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: 400,
                speedKmh: 5,
                distanceToNextManeuverMeters: 50
            ) == 400,
            "auto zoom must never widen an already closer user preference"
        )
        mapCameraExpect(
            MapCameraPolicy.automaticZoomMeters(
                savedZoomMeters: .nan,
                speedKmh: .infinity,
                distanceToNextManeuverMeters: -1
            ) == MapCameraPolicy.minimumZoomMeters,
            "invalid stored or live values must fail to bounded defaults"
        )
        let flat = MapCameraPolicy.lookAheadDistance(zoomMeters: 1_500, is3D: false)
        let pitched = MapCameraPolicy.lookAheadDistance(zoomMeters: 1_500, is3D: true)
        mapCameraExpect(
            mapCameraApproximatelyEqual(flat, 330),
            "flat look-ahead must hold the rider in the lower map third"
        )
        mapCameraExpect(
            mapCameraApproximatelyEqual(pitched, 330),
            "pitched look-ahead must hold the rider in the lower map third"
        )
        mapCameraExpect(
            mapCameraApproximatelyEqual(
                MapCameraPolicy.lookAheadDistance(zoomMeters: -1, is3D: false),
                55
            ),
            "invalid low zoom values must be clamped"
        )
        mapCameraExpect(
            mapCameraApproximatelyEqual(
                MapCameraPolicy.lookAheadDistance(zoomMeters: 50_000, is3D: true),
                2_200
            ),
            "invalid high zoom values must be clamped"
        )
        mapCameraExpect(
            MapCameraPolicy.pitchDegrees(is3DEnabled: true, visualTiltDegrees: 30) == 60,
            "the full rider-facing tilt must create a clearly inclined MapKit camera"
        )
        mapCameraExpect(
            MapCameraPolicy.pitchDegrees(is3DEnabled: false, visualTiltDegrees: 30) == 0,
            "disabled 3D must return to a flat map"
        )
        mapCameraExpect(
            MapCameraPolicy.pitchDegrees(is3DEnabled: true, visualTiltDegrees: 100) == 60
                && MapCameraPolicy.pitchDegrees(is3DEnabled: true, visualTiltDegrees: -10) == 0,
            "saved tilt values must remain inside the supported 0...30 degree range"
        )
        let phoneHeight = 844.0
        let controlTop = phoneHeight - 34 - 84
        let riderY = MapCameraPolicy.riderScreenY(
            viewHeight: phoneHeight,
            controlHitSize: 84,
            controlsBottomPadding: 34,
            markerDiameter: 42
        )
        mapCameraExpect(
            mapCameraApproximatelyEqual(
                MapCameraPolicy.preferredRiderScreenFraction,
                (2.0 / 3.0) + 0.15
            ),
            "the preferred rider anchor must move down by 15 percent of map height"
        )
        mapCameraExpect(
            mapCameraApproximatelyEqual(
                riderY,
                phoneHeight * MapCameraPolicy.preferredRiderScreenFraction
            ),
            "normal screens must apply the complete 15 percent lowering"
        )
        mapCameraExpect(
            riderY + 21 + MapCameraPolicy.minimumRiderControlGap <= controlTop,
            "the rider marker must never enter the bottom control hit area"
        )
        let compactRiderY = MapCameraPolicy.riderScreenY(
            viewHeight: 300,
            controlHitSize: 84,
            controlsBottomPadding: 34,
            markerDiameter: 42
        )
        mapCameraExpect(
            compactRiderY + 21 + MapCameraPolicy.minimumRiderControlGap <= 300 - 34 - 84,
            "compact screens must move the rider upward before controls overlap"
        )
        let navigationRiderY = MapCameraPolicy.riderScreenY(
            viewHeight: 568,
            controlHitSize: 84,
            controlsBottomPadding: 34,
            markerDiameter: 42,
            additionalBottomReservedHeight: 82
        )
        mapCameraExpect(
            navigationRiderY + 21 + MapCameraPolicy.minimumRiderControlGap
                <= 568 - 34 - 84 - 82,
            "an active navigation banner must also reserve space above the rider"
        )
        // The real glass control row can sit above the estimated safe-area
        // boundary, for example on a full-screen iPhone with a home indicator.
        let measuredTop = 635.0
        let measuredY = MapCameraPolicy.riderScreenY(
            viewHeight: 844, controlHitSize: 90, controlsBottomPadding: 34,
            markerDiameter: 42, measuredControlsTop: measuredTop
        )
        mapCameraExpect(measuredY + 21 + MapCameraPolicy.minimumRiderControlGap <= measuredTop,
            "measured control edge, rather than a fixed padding estimate, must determine clearance")
        mapCameraExpect(mapCameraApproximatelyEqual(measuredY, measuredTop - 36),
            "measured control edge must preserve the marker radius and gap")
        let measuredWithBanner = MapCameraPolicy.riderScreenY(
            viewHeight: 844, controlHitSize: 90, controlsBottomPadding: 34,
            markerDiameter: 42, additionalBottomReservedHeight: 82, measuredControlsTop: measuredTop
        )
        mapCameraExpect(mapCameraApproximatelyEqual(measuredWithBanner, measuredTop - 36 - 82),
            "navigation banner must be reserved above the measured control edge")
        let invalidMeasurement = MapCameraPolicy.riderScreenY(
            viewHeight: phoneHeight, controlHitSize: 84, controlsBottomPadding: 34,
            markerDiameter: 42, measuredControlsTop: .nan
        )
        mapCameraExpect(mapCameraApproximatelyEqual(invalidMeasurement, riderY),
            "invalid geometry must fall back to estimated bounds")
        let dt = 1.0 / 30
        var h = 0.0, v = 0.0
        for i in 0..<120 {
            let step = IndoorCameraMotionPolicy.stepHeading(current: h, target: i % 2 == 0 ? 2 : 358, angularVelocity: v, dt: dt)
            h = step.heading; v = step.velocity
        }
        mapCameraExpect(abs(h) < 0.000001 && v == 0, "minor route jitter must not rotate camera")
        h = 350; v = 0
        for _ in 0..<240 {
            let step = IndoorCameraMotionPolicy.stepHeading(current: h, target: 80, angularVelocity: v, dt: dt)
            mapCameraExpect(abs(step.velocity - v) <= 40 * dt + 0.000001, "angular acceleration limit")
            mapCameraExpect(abs(IndoorCameraMotionPolicy.angleDelta(h, step.heading)) <= 24 * dt + 0.000001, "angular velocity limit")
            h = step.heading; v = step.velocity
        }
        mapCameraExpect(abs(IndoorCameraMotionPolicy.angleDelta(h, 80)) <= 4, "camera must eventually turn across north")
        mapCameraExpect(IndoorCameraMotionPolicy.correctionTarget(x: 0.25, y: 0.5) == nil &&
            IndoorCameraMotionPolicy.correctionTarget(x: 0.75, y: 0.5) == nil, "entire central 50 percent must remain free of camera corrections")
        mapCameraExpect(IndoorCameraMotionPolicy.correctionTarget(x: 0.78, y: 0.5)?.x == 0.72, "correct toward right boundary, not center")
        mapCameraExpect(IndoorCameraMotionPolicy.correctionTarget(x: 0.22, y: 0.5)?.x == 0.28, "correct toward left boundary, not center")
        print("Map camera policy self-test passed")
    }
}
