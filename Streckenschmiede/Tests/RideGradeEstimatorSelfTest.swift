import Foundation

private func gradeExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(
            Data("Ride grade estimator test failed: \(message)\n".utf8)
        )
        exit(1)
    }
}

private func gradeSample(
    index: Int,
    base: Date,
    gradePercent: Double,
    verticalAccuracy: Double = 4,
    timeOffset: TimeInterval? = nil
) -> RideSample {
    let latitudeStep = 0.00005
    let metersPerStep = 5.55975
    return RideSample(
        latitude: 48 + Double(index) * latitudeStep,
        longitude: 9,
        altitude: 250 + Double(index) * metersPerStep * gradePercent / 100,
        horizontalAccuracy: 4,
        verticalAccuracy: verticalAccuracy,
        speedMetersPerSecond: 5,
        courseDegrees: 0,
        timestamp: base.addingTimeInterval(timeOffset ?? Double(index) * 2)
    )
}

private func populatedEstimator(
    gradePercent: Double,
    base: Date
) -> RideGradeEstimator {
    var estimator = RideGradeEstimator()
    for index in 0...7 {
        estimator.append(
            gradeSample(index: index, base: base, gradePercent: gradePercent)
        )
    }
    return estimator
}

@main
enum RideGradeEstimatorSelfTest {
    static func main() {
        let base = Date(timeIntervalSince1970: 2_000_000_000)

        var climb = RideGradeEstimator()
        for index in 0...5 {
            climb.append(gradeSample(index: index, base: base, gradePercent: 10))
        }
        gradeExpect(climb.gradePercent == nil, "short GPS baselines must stay unavailable")
        climb.append(gradeSample(index: 6, base: base, gradePercent: 10))
        gradeExpect(
            abs((climb.gradePercent ?? 0) - 10) < 0.2,
            "a stable climb should produce its fitted grade"
        )

        let descent = populatedEstimator(gradePercent: -6, base: base)
        gradeExpect(
            abs((descent.gradePercent ?? 0) + 6) < 0.2,
            "negative grade must remain distinguishable from ascent"
        )

        var inaccurate = populatedEstimator(gradePercent: 12, base: base)
        gradeExpect(inaccurate.gradePercent != nil, "precondition: grade available")
        inaccurate.append(
            gradeSample(
                index: 8,
                base: base,
                gradePercent: 12,
                verticalAccuracy: 25
            )
        )
        gradeExpect(
            inaccurate.gradePercent == nil,
            "inaccurate altitude samples must not claim a live grade"
        )

        var implausible = RideGradeEstimator()
        for index in 0...7 {
            implausible.append(
                gradeSample(index: index, base: base, gradePercent: 50)
            )
        }
        gradeExpect(
            implausible.gradePercent == nil,
            "implausible GPS altitude jumps must fail closed"
        )

        var stale = populatedEstimator(gradePercent: 5, base: base)
        gradeExpect(stale.gradePercent != nil, "precondition: grade available")
        stale.append(
            gradeSample(
                index: 8,
                base: base,
                gradePercent: 5,
                timeOffset: 60
            )
        )
        gradeExpect(
            stale.gradePercent == nil,
            "a long GPS gap must reset the previous grade"
        )

        print("RideGradeEstimator self-test passed")
    }
}
