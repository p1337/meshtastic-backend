import Foundation

private func navigationExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    guard condition() else {
        FileHandle.standardError.write(Data("NavigationCore test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum NavigationCoreSelfTest {
    static func main() {
        let route = [
            RoutePoint(latitude: 48, longitude: 9),
            RoutePoint(latitude: 48, longitude: 9.01),
            RoutePoint(latitude: 48.01, longitude: 9.01)
        ]
        let length = NavigationProgressEngine.routeLengthMeters(route)
        let turnDistance = NavigationProgressEngine.distanceAlongRoute(
            to: route[1],
            route: route
        ) ?? -1
        let plan = RideRoutePlan(
            destinationName: "Testziel",
            providerName: "Test",
            summary: "Teststrecke",
            distanceMeters: length,
            expectedTravelTime: 600,
            points: route,
            maneuvers: [RouteManeuver(
                instruction: "Links abbiegen",
                distanceAlongRouteMeters: turnDistance
            )]
        )

        let beforeTurn = NavigationProgressEngine.progress(
            position: RoutePoint(latitude: 48, longitude: 9.009),
            plan: plan
        )
        navigationExpect(beforeTurn != nil, "progress exists")
        navigationExpect(beforeTurn?.nextManeuver?.instruction == "Links abbiegen", "next maneuver")
        navigationExpect((beforeTurn?.distanceToNextManeuverMeters ?? 0) > 50, "distance to maneuver")
        navigationExpect((beforeTurn?.remainingDistanceMeters ?? 0) > 1_000, "remaining distance")
        navigationExpect((beforeTurn?.remainingTravelTime ?? 0) > 0, "remaining time")

        let offRoute = NavigationProgressEngine.progress(
            position: RoutePoint(latitude: 48.001, longitude: 9.005),
            plan: plan
        )
        navigationExpect((offRoute?.distanceFromRouteMeters ?? 0) > 100, "cross-track distance")

        let afterTurn = NavigationProgressEngine.progress(
            position: RoutePoint(latitude: 48.005, longitude: 9.01),
            plan: plan
        )
        navigationExpect(afterTurn?.nextManeuver == nil, "passed maneuver is removed")
        navigationExpect((afterTurn?.remainingDistanceMeters ?? .infinity) < length / 2, "remaining route shrinks")

        let start = Date(timeIntervalSince1970: 1_000)
        var deviation = RouteDeviationMonitor()
        navigationExpect(
            !deviation.observe(distanceFromRouteMeters: 75, at: start),
            "single off-route position does not warn"
        )
        navigationExpect(
            !deviation.observe(
                distanceFromRouteMeters: 72,
                at: start.addingTimeInterval(9)
            ),
            "warning waits for the full debounce interval"
        )
        navigationExpect(
            deviation.observe(
                distanceFromRouteMeters: 74,
                at: start.addingTimeInterval(10)
            ),
            "sustained deviation warns"
        )
        navigationExpect(
            deviation.observe(
                distanceFromRouteMeters: 50,
                at: start.addingTimeInterval(11)
            ),
            "warning remains active inside the hysteresis band"
        )
        navigationExpect(
            !deviation.observe(
                distanceFromRouteMeters: 39,
                at: start.addingTimeInterval(12)
            ),
            "warning clears only below the clear threshold"
        )

        deviation.reset()
        navigationExpect(
            !deviation.observe(distanceFromRouteMeters: 80, at: start),
            "reset starts a new observation window"
        )
        navigationExpect(
            !deviation.observe(
                distanceFromRouteMeters: 45,
                at: start.addingTimeInterval(5)
            ),
            "falling below the warning threshold cancels a pending warning"
        )
        navigationExpect(
            !deviation.observe(
                distanceFromRouteMeters: 80,
                at: start.addingTimeInterval(6)
            ),
            "a later deviation begins a fresh window"
        )
        navigationExpect(
            !deviation.observe(
                distanceFromRouteMeters: 80,
                at: start.addingTimeInterval(40)
            ),
            "a long GPS gap cannot complete the debounce interval"
        )
        navigationExpect(
            !deviation.observe(
                distanceFromRouteMeters: 80,
                at: start.addingTimeInterval(39)
            ),
            "non-monotone samples are ignored"
        )
        navigationExpect(
            deviation.observe(
                distanceFromRouteMeters: 80,
                at: start.addingTimeInterval(50)
            ),
            "fresh consecutive samples can warn after a long gap"
        )
        print("NavigationCore self-test passed")
    }
}
