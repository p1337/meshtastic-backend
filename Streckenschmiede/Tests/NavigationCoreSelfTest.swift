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

        let crossingRoute = [
            RoutePoint(latitude: 48, longitude: 9),
            RoutePoint(latitude: 48, longitude: 9.001),
            RoutePoint(latitude: 48.001, longitude: 9.001),
            RoutePoint(latitude: 48.001, longitude: 9),
            RoutePoint(latitude: 48, longitude: 9),
            RoutePoint(latitude: 48, longitude: 8.999)
        ]
        let crossingPlan = RideRoutePlan(
            destinationName: "Kreuzungsziel",
            providerName: "Test",
            summary: "Route mit Rückkehr zum Startpunkt",
            distanceMeters: NavigationProgressEngine.routeLengthMeters(crossingRoute),
            expectedTravelTime: 300,
            points: crossingRoute,
            maneuvers: []
        )
        var routeTracker = RouteProgressTracker()
        let trackerStart = start.addingTimeInterval(100)
        let earlyProgress = routeTracker.observe(
            position: RoutePoint(latitude: 48, longitude: 9.0005),
            plan: crossingPlan,
            at: trackerStart
        )
        navigationExpect(earlyProgress != nil, "stateful route progress starts")

        let ambiguousPosition = RoutePoint(latitude: 47.99999, longitude: 8.99995)
        let globalAmbiguousProgress = NavigationProgressEngine.progress(
            position: ambiguousPosition,
            plan: crossingPlan
        )
        let guardedAmbiguousProgress = routeTracker.observe(
            position: ambiguousPosition,
            plan: crossingPlan,
            at: trackerStart.addingTimeInterval(1)
        )
        navigationExpect(
            (globalAmbiguousProgress?.distanceAlongRouteMeters ?? 0)
                > (guardedAmbiguousProgress?.distanceAlongRouteMeters ?? .infinity) + 100,
            "a globally nearer later crossing would jump forward"
        )
        navigationExpect(
            abs((guardedAmbiguousProgress?.distanceAlongRouteMeters ?? 0)
                - (earlyProgress?.distanceAlongRouteMeters ?? 0)) < 1,
            "stateful matching rejects an implausible crossing jump"
        )

        let orderedSamples = Array(crossingRoute.dropFirst())
        var lastOrderedDistance = guardedAmbiguousProgress?.distanceAlongRouteMeters ?? 0
        for (index, point) in orderedSamples.enumerated() {
            let orderedProgress = routeTracker.observe(
                position: point,
                plan: crossingPlan,
                at: trackerStart.addingTimeInterval(Double(index + 2) * 5)
            )
            navigationExpect(
                (orderedProgress?.distanceAlongRouteMeters ?? -1) >= lastOrderedDistance,
                "normal traversal remains monotone through a later crossing"
            )
            lastOrderedDistance = orderedProgress?.distanceAlongRouteMeters ?? lastOrderedDistance
        }
        navigationExpect(
            lastOrderedDistance > crossingPlan.distanceMeters - 1,
            "stateful matching can still reach the route end"
        )

        let maneuverCases: [(String, RouteManeuverKind, String)] = [
            ("Geradeaus auf der Hauptstraße", .straight, "arrow.up"),
            ("Leicht links abbiegen", .slightLeft, "arrow.up.left"),
            ("Links abbiegen", .left, "arrow.turn.up.left"),
            ("Scharf links abbiegen", .sharpLeft, "arrow.turn.down.left"),
            ("Wenden und rechts halten", .uTurnRight, "arrow.uturn.right"),
            ("Bear right onto Oak Road", .slightRight, "arrow.up.right"),
            ("Turn right", .right, "arrow.turn.up.right"),
            ("Sharp right", .sharpRight, "arrow.turn.down.right"),
            ("Wenden", .uTurnLeft, "arrow.uturn.left"),
            ("Im Kreisverkehr die zweite Ausfahrt nehmen", .roundabout, "arrow.clockwise.circle"),
            ("Auf die B14 auffädeln", .merge, "arrow.merge"),
            ("Sie haben das Ziel erreicht", .arrive, "flag.checkered"),
            ("Unbekannte Anweisung", .unknown, "location.north.fill")
        ]
        for (instruction, expectedKind, expectedSymbol) in maneuverCases {
            let maneuver = RouteManeuver(
                instruction: instruction,
                distanceAlongRouteMeters: 0
            )
            navigationExpect(
                maneuver.kind == expectedKind,
                "maneuver classification for \(instruction)"
            )
            navigationExpect(
                maneuver.kind.systemImageName == expectedSymbol,
                "maneuver symbol for \(instruction)"
            )
        }
        navigationExpect(
            RouteManeuverClassifier.classify("Im Kreisverkehr rechts halten") == .roundabout,
            "roundabout takes precedence over a contained turn direction"
        )
        navigationExpect(
            RouteManeuverClassifier.classify("Dem Straßenverlauf links folgen") == .left,
            "explicit direction takes precedence over follow wording"
        )

        let progressBeforeOldSample = routeTracker.progress
        _ = routeTracker.observe(
            position: crossingRoute[0],
            plan: crossingPlan,
            at: trackerStart
        )
        navigationExpect(
            routeTracker.progress == progressBeforeOldSample,
            "non-monotone GPS timestamps cannot rewind route progress"
        )

        var gapTracker = RouteProgressTracker()
        _ = gapTracker.observe(
            position: crossingRoute[0],
            plan: crossingPlan,
            at: trackerStart
        )
        let reacquiredProgress = gapTracker.observe(
            position: RoutePoint(latitude: 48, longitude: 8.9995),
            plan: crossingPlan,
            at: trackerStart.addingTimeInterval(31)
        )
        navigationExpect(
            (reacquiredProgress?.distanceAlongRouteMeters ?? 0) > 300,
            "a genuine GPS gap deliberately permits global reacquisition"
        )

        let firstIntermediate = RoutePoint(latitude: 48.001, longitude: 9.001)
        let secondIntermediate = RoutePoint(latitude: 48.002, longitude: 9.002)
        let destination = RoutePoint(latitude: 48.003, longitude: 9.003)
        let orderedStops = RouteIntermediatePlanner.orderedStops(
            origin: route[0],
            existingIntermediates: [firstIntermediate],
            appending: secondIntermediate,
            destination: destination
        )
        navigationExpect(
            orderedStops == [route[0], firstIntermediate, secondIntermediate, destination],
            "appending a waypoint preserves every earlier waypoint in order"
        )
        let draggedIntermediate = RoutePoint(latitude: 48.0015, longitude: 9.0015)
        navigationExpect(
            RouteIntermediatePlanner.inserting(
                draggedIntermediate,
                at: 1,
                in: [firstIntermediate, secondIntermediate]
            ) == [firstIntermediate, draggedIntermediate, secondIntermediate],
            "dragging a route segment inserts the point in that segment's route order"
        )
        let replacementDestination = RoutePoint(latitude: 48.004, longitude: 9.004)
        navigationExpect(
            RouteIntermediatePlanner.orderedStops(
                origin: route[0],
                intermediates: [firstIntermediate, secondIntermediate],
                destination: replacementDestination
            ) == [route[0], firstIntermediate, secondIntermediate, replacementDestination],
            "replacing the destination keeps every intermediate and removes the old destination"
        )
        let maximumIntermediates = Array(
            repeating: firstIntermediate,
            count: RideRoutePlan.maximumIntermediatePoints
        )
        navigationExpect(
            RouteIntermediatePlanner.orderedStops(
                origin: route[0],
                existingIntermediates: maximumIntermediates,
                appending: secondIntermediate,
                destination: destination
            ) == nil,
            "intermediate waypoint count is bounded"
        )
        navigationExpect(
            RouteIntermediatePlanner.moving(
                [firstIntermediate, secondIntermediate, destination],
                from: 0,
                to: 2
            ) == [secondIntermediate, destination, firstIntermediate],
            "intermediate waypoints can be reordered without loss"
        )
        navigationExpect(
            RouteIntermediatePlanner.removing(
                [firstIntermediate, secondIntermediate],
                at: 0
            ) == [secondIntermediate],
            "one intermediate waypoint can be removed without changing the others"
        )
        navigationExpect(
            RouteIntermediatePlanner.moving(
                [firstIntermediate],
                from: 0,
                to: 1
            ) == nil,
            "invalid reorder indices fail closed"
        )
        navigationExpect(
            RouteIntermediatePlanner.removing(
                [firstIntermediate],
                at: 1
            ) == nil,
            "invalid removal indices fail closed"
        )

        var reroutePolicy = RouteReroutePolicy(configuration: RouteRerouteConfiguration(
            requestDelaySeconds: 2,
            retryCooldownSeconds: 10,
            maximumSampleGapSeconds: 5
        ))
        navigationExpect(
            !reroutePolicy.observe(
                warningActive: true,
                supportsRerouting: true,
                requestInFlight: false,
                at: start
            ),
            "rerouting has its own request delay after the deviation warning"
        )
        navigationExpect(
            reroutePolicy.observe(
                warningActive: true,
                supportsRerouting: true,
                requestInFlight: false,
                at: start.addingTimeInterval(2)
            ),
            "sustained warning triggers one reroute request"
        )
        navigationExpect(
            !reroutePolicy.observe(
                warningActive: true,
                supportsRerouting: true,
                requestInFlight: false,
                at: start.addingTimeInterval(4)
            ),
            "request cooldown prevents a reroute storm"
        )
        navigationExpect(
            !reroutePolicy.observe(
                warningActive: true,
                supportsRerouting: true,
                requestInFlight: false,
                at: start.addingTimeInterval(12)
            ),
            "a retry starts a new deliberate delay after cooldown"
        )
        navigationExpect(
            reroutePolicy.observe(
                warningActive: true,
                supportsRerouting: true,
                requestInFlight: false,
                at: start.addingTimeInterval(14)
            ),
            "a failed request may be retried after cooldown and delay"
        )
        navigationExpect(
            !reroutePolicy.observe(
                warningActive: true,
                supportsRerouting: true,
                requestInFlight: false,
                at: start.addingTimeInterval(13)
            ),
            "non-monotone reroute samples are ignored"
        )

        reroutePolicy.reset()
        navigationExpect(
            !reroutePolicy.observe(
                warningActive: true,
                supportsRerouting: false,
                requestInFlight: false,
                at: start
            ),
            "an imported route is never silently replaced"
        )
        navigationExpect(
            !reroutePolicy.observe(
                warningActive: true,
                supportsRerouting: true,
                requestInFlight: true,
                at: start.addingTimeInterval(1)
            ),
            "an in-flight request cannot be duplicated"
        )
        navigationExpect(
            !reroutePolicy.observe(
                warningActive: true,
                supportsRerouting: true,
                requestInFlight: false,
                at: start.addingTimeInterval(2)
            ),
            "a request begins a fresh delay after in-flight work"
        )
        navigationExpect(
            !reroutePolicy.observe(
                warningActive: true,
                supportsRerouting: true,
                requestInFlight: false,
                at: start.addingTimeInterval(20)
            ),
            "a GPS gap cannot complete the reroute delay"
        )

        let stopRoute = [
            RoutePoint(latitude: 48, longitude: 9),
            RoutePoint(latitude: 48, longitude: 9.001),
            RoutePoint(latitude: 48, longitude: 9.002),
            RoutePoint(latitude: 48, longitude: 9.003)
        ]
        let stopPlan = RideRoutePlan(
            destinationName: "Ziel",
            providerName: "Apple Fahrrad · 2 Zwischenziele",
            summary: "Test",
            distanceMeters: NavigationProgressEngine.routeLengthMeters(stopRoute),
            expectedTravelTime: 120,
            points: stopRoute,
            maneuvers: [],
            intermediatePoints: [stopRoute[1], stopRoute[2]]
        )
        let firstStopDistance = NavigationProgressEngine.distanceAlongRoute(
            to: stopRoute[1],
            route: stopRoute
        ) ?? 0
        navigationExpect(
            RouteIntermediatePlanner.remainingIntermediates(
                in: stopPlan,
                afterDistanceAlongRouteMeters: firstStopDistance + 60,
                toleranceMeters: 20
            ) == [stopRoute[2]],
            "rerouting keeps future stops without sending the rider back to a passed stop"
        )
        navigationExpect(
            stopPlan.supportsAutomaticRerouting,
            "Apple bicycle routes declare rerouting support"
        )
        let osmPlan = RideRoutePlan(
            destinationName: "OSM-Ziel",
            providerName: "OSM Valhalla · Radwege bevorzugt",
            summary: "OSM-Test",
            distanceMeters: 100,
            expectedTravelTime: 30,
            points: Array(stopRoute.prefix(2)),
            maneuvers: [],
            routingProviderID: "osmValhalla",
            routingProfileID: "preferCycleways"
        )
        navigationExpect(
            osmPlan.supportsAutomaticRerouting,
            "OSM Valhalla routes declare controlled rerouting support"
        )
        navigationExpect(
            !plan.supportsAutomaticRerouting,
            "other providers fail closed"
        )

        var hapticPolicy = RouteWarningHapticPolicy(configuration:
            RouteWarningHapticConfiguration(reminderIntervalSeconds: 30)
        )
        navigationExpect(
            !hapticPolicy.observe(
                warningActive: false,
                enabled: true,
                at: start
            ),
            "an inactive route warning never vibrates"
        )
        navigationExpect(
            hapticPolicy.observe(
                warningActive: true,
                enabled: true,
                at: start.addingTimeInterval(1)
            ),
            "the first confirmed route warning emits an immediate haptic"
        )
        navigationExpect(
            !hapticPolicy.observe(
                warningActive: true,
                enabled: true,
                at: start.addingTimeInterval(20)
            ),
            "GPS updates cannot cause a haptic storm"
        )
        navigationExpect(
            hapticPolicy.observe(
                warningActive: true,
                enabled: true,
                at: start.addingTimeInterval(31)
            ),
            "a sustained warning may remind after the bounded interval"
        )
        navigationExpect(
            !hapticPolicy.observe(
                warningActive: true,
                enabled: true,
                at: start.addingTimeInterval(30)
            ),
            "non-monotone samples cannot retrigger feedback"
        )
        navigationExpect(
            !hapticPolicy.observe(
                warningActive: false,
                enabled: true,
                at: start.addingTimeInterval(32)
            ),
            "returning to the route clears the reminder cadence"
        )
        navigationExpect(
            hapticPolicy.observe(
                warningActive: true,
                enabled: true,
                at: start.addingTimeInterval(33)
            ),
            "a later distinct deviation warns immediately again"
        )
        navigationExpect(
            !hapticPolicy.observe(
                warningActive: true,
                enabled: false,
                at: start.addingTimeInterval(34)
            ),
            "the explicit user setting disables route-warning haptics"
        )
        navigationExpect(
            hapticPolicy.observe(
                warningActive: true,
                enabled: true,
                at: start.addingTimeInterval(35)
            ),
            "re-enabling during a warning emits one bounded cue"
        )

        let firstSpeechManeuver = RouteManeuver(
            instruction: "Rechts abbiegen",
            distanceAlongRouteMeters: 500
        )
        let secondSpeechManeuver = RouteManeuver(
            instruction: "Links abbiegen",
            distanceAlongRouteMeters: 900
        )
        func speechProgress(
            _ maneuver: RouteManeuver?,
            distance: Double?
        ) -> NavigationProgress {
            NavigationProgress(
                distanceAlongRouteMeters: 0,
                remainingDistanceMeters: 1_000,
                remainingTravelTime: 300,
                distanceFromRouteMeters: 0,
                nextManeuver: maneuver,
                distanceToNextManeuverMeters: distance
            )
        }
        var speechPolicy = NavigationSpeechPolicy(configuration:
            NavigationSpeechConfiguration(
                approachDistanceMeters: 250,
                nowDistanceMeters: 60
            )
        )
        let speechStart = start.addingTimeInterval(100)
        navigationExpect(
            speechPolicy.observe(
                progress: speechProgress(firstSpeechManeuver, distance: 260),
                warningActive: false,
                enabled: true,
                at: speechStart
            ) == nil,
            "far-away maneuvers do not speak prematurely"
        )
        let approachCue = speechPolicy.observe(
            progress: speechProgress(firstSpeechManeuver, distance: 240),
            warningActive: false,
            enabled: true,
            at: speechStart.addingTimeInterval(1)
        )
        navigationExpect(
            approachCue == .maneuver(
                instruction: "Rechts abbiegen",
                distanceMeters: 250,
                phase: .approach
            ),
            "entering the approach range emits one rounded maneuver cue"
        )
        navigationExpect(
            approachCue?.spokenText == "In 250 Metern. Rechts abbiegen",
            "approach speech remains short and deterministic"
        )
        navigationExpect(
            speechPolicy.observe(
                progress: speechProgress(firstSpeechManeuver, distance: 180),
                warningActive: false,
                enabled: true,
                at: speechStart.addingTimeInterval(2)
            ) == nil,
            "GPS updates cannot repeat the approach announcement"
        )
        let nowCue = speechPolicy.observe(
            progress: speechProgress(firstSpeechManeuver, distance: 59),
            warningActive: false,
            enabled: true,
            at: speechStart.addingTimeInterval(3)
        )
        navigationExpect(
            nowCue == .maneuver(
                instruction: "Rechts abbiegen",
                distanceMeters: 60,
                phase: .now
            ),
            "crossing the near threshold emits one immediate cue"
        )
        navigationExpect(
            speechPolicy.observe(
                progress: speechProgress(firstSpeechManeuver, distance: 40),
                warningActive: false,
                enabled: true,
                at: speechStart.addingTimeInterval(2)
            ) == nil,
            "non-monotone speech samples are ignored"
        )
        navigationExpect(
            speechPolicy.observe(
                progress: speechProgress(secondSpeechManeuver, distance: 200),
                warningActive: false,
                enabled: true,
                at: speechStart.addingTimeInterval(4)
            ) == .maneuver(
                instruction: "Links abbiegen",
                distanceMeters: 200,
                phase: .approach
            ),
            "a distinct next maneuver gets its own approach announcement"
        )
        navigationExpect(
            speechPolicy.observe(
                progress: speechProgress(secondSpeechManeuver, distance: 180),
                warningActive: true,
                enabled: true,
                at: speechStart.addingTimeInterval(5)
            ) == .routeDeviation,
            "a confirmed route deviation preempts maneuver speech once"
        )
        navigationExpect(
            speechPolicy.observe(
                progress: speechProgress(secondSpeechManeuver, distance: 170),
                warningActive: true,
                enabled: true,
                at: speechStart.addingTimeInterval(6)
            ) == nil,
            "a sustained deviation cannot create a speech storm"
        )
        navigationExpect(
            speechPolicy.observe(
                progress: speechProgress(secondSpeechManeuver, distance: 50),
                warningActive: false,
                enabled: false,
                at: speechStart.addingTimeInterval(7)
            ) == nil,
            "the explicit user setting disables every spoken cue"
        )
        navigationExpect(
            speechPolicy.observe(
                progress: speechProgress(secondSpeechManeuver, distance: 50),
                warningActive: false,
                enabled: true,
                at: speechStart.addingTimeInterval(8)
            ) == .maneuver(
                instruction: "Links abbiegen",
                distanceMeters: 60,
                phase: .now
            ),
            "re-enabling guidance may speak the currently imminent maneuver"
        )
        print("NavigationCore self-test passed")
    }
}
