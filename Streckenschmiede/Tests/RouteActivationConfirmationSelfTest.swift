import Foundation

private func routeActivationExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    guard condition() else {
        FileHandle.standardError.write(Data("Route activation test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum RouteActivationConfirmationSelfTest {
    static func main() throws {
        let firstPlan = makePlan(name: "Erstes Ziel", latitude: 48.01)
        let replacementPlan = makePlan(name: "Neues Ziel", latitude: 48.02)
        var confirmation = RouteActivationConfirmation()

        routeActivationExpect(!confirmation.needsMapChoice, "idle has no map choice")
        routeActivationExpect(!confirmation.needsFinalConfirmation, "idle has no final confirmation")
        do {
            _ = try confirmation.confirm()
            routeActivationExpect(false, "idle confirmation must fail")
        } catch RouteActivationConfirmationError.noPendingRoute {
            // Expected.
        }

        confirmation.begin(with: firstPlan)
        routeActivationExpect(confirmation.needsMapChoice, "plan requires map choice")
        routeActivationExpect(!confirmation.needsFinalConfirmation, "map choice alone is not skipped")
        do {
            _ = try confirmation.confirm()
            routeActivationExpect(false, "confirmation without map must fail")
        } catch RouteActivationConfirmationError.noSelectedMapLayer {
            // Expected.
        }
        do {
            try confirmation.selectMapLayer(rawValue: "   ")
            routeActivationExpect(false, "blank map layer must fail")
        } catch RouteActivationConfirmationError.invalidMapLayer {
            // Expected.
        }

        try confirmation.selectMapLayer(rawValue: "cycleOSM")
        routeActivationExpect(!confirmation.needsMapChoice, "chosen map clears map step")
        routeActivationExpect(confirmation.needsFinalConfirmation, "chosen map requires explicit start")
        routeActivationExpect(confirmation.pendingPlan == firstPlan, "map choice does not replace route")

        let confirmed = try confirmation.confirm()
        routeActivationExpect(confirmed.plan == firstPlan, "confirmation returns exact route")
        routeActivationExpect(confirmed.mapLayerRawValue == "cycleOSM", "confirmation returns exact map")
        routeActivationExpect(confirmation.pendingPlan == nil, "confirmation consumes pending route")
        routeActivationExpect(confirmation.pendingMapLayerRawValue == nil, "confirmation consumes pending map")

        confirmation.begin(with: firstPlan)
        try confirmation.selectMapLayer(rawValue: "appleStandard")
        confirmation.cancel()
        routeActivationExpect(confirmation.pendingPlan == nil, "cancel clears route")
        routeActivationExpect(confirmation.pendingMapLayerRawValue == nil, "cancel clears map")

        confirmation.begin(with: firstPlan)
        try confirmation.selectMapLayer(rawValue: "appleHybrid")
        confirmation.begin(with: replacementPlan)
        routeActivationExpect(confirmation.pendingPlan == replacementPlan, "new selection replaces stale draft")
        routeActivationExpect(confirmation.pendingMapLayerRawValue == nil, "new selection requires a fresh map choice")

        print("Route activation confirmation self-test passed")
    }

    private static func makePlan(name: String, latitude: Double) -> RideRoutePlan {
        RideRoutePlan(
            destinationName: name,
            providerName: "OSM / Valhalla",
            summary: "\(name) · Radwege bevorzugt",
            distanceMeters: 2_400,
            expectedTravelTime: 720,
            points: [
                RoutePoint(latitude: 48, longitude: 9),
                RoutePoint(latitude: latitude, longitude: 9.01)
            ],
            maneuvers: [],
            intermediatePoints: [RoutePoint(latitude: 48.005, longitude: 9.005)],
            routingProviderID: "osmValhalla",
            routingProfileID: "preferCycleways"
        )
    }
}
