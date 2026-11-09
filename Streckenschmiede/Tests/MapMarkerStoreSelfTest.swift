import Foundation

private func markerStoreExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    guard condition() else {
        FileHandle.standardError.write(Data("MapMarkerStore test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum MapMarkerStoreSelfTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("marker-store-test-\(UUID().uuidString)", isDirectory: true)
        let url = root.appendingPathComponent("markers.json")
        defer { try? FileManager.default.removeItem(at: root) }

        let missing = try MapMarkerStore.load(from: url)
        markerStoreExpect(missing.isEmpty, "missing file is empty")
        let first = SavedMapMarker(
            id: UUID(),
            title: "Wegpunkt 1",
            latitude: 48.8300,
            longitude: 9.3200,
            kind: .waypoint,
            createdAt: Date(timeIntervalSince1970: 2_000_000_000)
        )
        let second = SavedMapMarker(
            id: UUID(),
            title: "Ziel",
            latitude: 48.8400,
            longitude: 9.3300,
            kind: .destination,
            createdAt: Date(timeIntervalSince1970: 2_000_000_100)
        )
        try MapMarkerStore.save([second, first], to: url)
        let restored = try MapMarkerStore.load(from: url)
        markerStoreExpect(restored == [first, second], "atomic roundtrip is chronologically sorted")

        let intermediate = SavedMapMarker(
            id: UUID(),
            title: "Zwischenziel 1",
            latitude: 48.8350,
            longitude: 9.3250,
            kind: .intermediate,
            createdAt: Date(timeIntervalSince1970: 2_000_000_050)
        )
        let afterRouteEnd = MapMarkerStore.preservingOnlyWaypoints(
            from: [second, first, intermediate]
        )
        markerStoreExpect(
            afterRouteEnd == [first],
            "ending navigation removes destination and intermediate markers only"
        )
        try MapMarkerStore.save(afterRouteEnd, to: url)
        let persistedAfterRouteEnd = try MapMarkerStore.load(from: url)
        markerStoreExpect(
            persistedAfterRouteEnd == [first],
            "waypoints remain persisted after navigation ends"
        )

        let reorderedIntermediates = try MapMarkerStore.replacingIntermediateMarkers(
            with: [
                RoutePoint(latitude: 48.8360, longitude: 9.3260),
                RoutePoint(latitude: intermediate.latitude, longitude: intermediate.longitude)
            ],
            in: [first, second, intermediate],
            now: Date(timeIntervalSince1970: 2_100_000_000)
        )
        let orderedRouteMarkers = reorderedIntermediates
            .filter { $0.kind == .intermediate }
            .sorted { $0.createdAt < $1.createdAt }
        markerStoreExpect(
            orderedRouteMarkers.map(\.title) == ["Zwischenziel 1", "Zwischenziel 2"],
            "reordered intermediate markers are renumbered in route order"
        )
        markerStoreExpect(
            orderedRouteMarkers[1].id == intermediate.id,
            "an existing intermediate marker keeps its identity after reordering"
        )
        markerStoreExpect(
            reorderedIntermediates.contains(first) && reorderedIntermediates.contains(second),
            "replacing intermediate markers preserves waypoints and destinations"
        )
        let removedIntermediate = try MapMarkerStore.replacingIntermediateMarkers(
            with: [RoutePoint(latitude: 48.8360, longitude: 9.3260)],
            in: reorderedIntermediates,
            now: Date(timeIntervalSince1970: 2_100_000_100)
        )
        markerStoreExpect(
            removedIntermediate.filter { $0.kind == .intermediate }.count == 1,
            "removing one intermediate marker leaves the remaining route point"
        )

        let replacementDestination = RoutePoint(latitude: 48.8500, longitude: 9.3400)
        let replacedRoute = try MapMarkerStore.replacingRouteMarkers(
            destination: replacementDestination,
            destinationTitle: "Neues Ziel",
            intermediates: [
                RoutePoint(latitude: 48.8360, longitude: 9.3260),
                RoutePoint(latitude: 48.8420, longitude: 9.3320)
            ],
            in: reorderedIntermediates + [SavedMapMarker(
                id: UUID(),
                title: "Veraltetes Ziel 2",
                latitude: 48.8450,
                longitude: 9.3350,
                kind: .destination,
                createdAt: Date(timeIntervalSince1970: 2_000_000_200)
            )],
            now: Date(timeIntervalSince1970: 2_200_000_000)
        )
        let destinations = replacedRoute.filter { $0.kind == .destination }
        let replacementStops = replacedRoute
            .filter { $0.kind == .intermediate }
            .sorted { $0.createdAt < $1.createdAt }
        markerStoreExpect(
            destinations.count == 1
                && destinations[0].title == "Neues Ziel"
                && destinations[0].latitude == replacementDestination.latitude,
            "replacing a destination removes every old destination immediately"
        )
        markerStoreExpect(
            replacementStops.map(\.title) == ["Zwischenziel 1", "Zwischenziel 2"],
            "destination replacement preserves and renumbers ordered intermediate stops"
        )
        markerStoreExpect(
            replacedRoute.contains(first),
            "destination replacement preserves independent waypoints"
        )

        let renamed = try MapMarkerStore.renamingWaypoint(
            id: first.id,
            to: "  Aussichtspunkt  ",
            in: [first, second]
        )
        markerStoreExpect(
            renamed[0].title == "Aussichtspunkt" && renamed[0].id == first.id,
            "waypoint rename trims the title and preserves identity"
        )
        markerStoreExpect(
            renamed[1] == second,
            "waypoint rename does not alter route-bound markers"
        )
        try MapMarkerStore.save(renamed, to: url)
        let persistedRename = try MapMarkerStore.load(from: url)
        markerStoreExpect(
            persistedRename == renamed,
            "renamed waypoint persists atomically"
        )
        do {
            _ = try MapMarkerStore.renamingWaypoint(
                id: first.id,
                to: "   ",
                in: [first]
            )
            markerStoreExpect(false, "empty waypoint names must fail")
        } catch {
            markerStoreExpect(true, "empty waypoint names fail closed")
        }
        do {
            _ = try MapMarkerStore.removingWaypoint(
                id: second.id,
                from: [first, second]
            )
            markerStoreExpect(false, "route-bound markers cannot be deleted as waypoints")
        } catch {
            markerStoreExpect(true, "route-bound marker deletion fails closed")
        }
        let afterWaypointDeletion = try MapMarkerStore.removingWaypoint(
            id: first.id,
            from: [first, second]
        )
        markerStoreExpect(
            afterWaypointDeletion == [second],
            "waypoint deletion preserves every unrelated marker"
        )
        try MapMarkerStore.save(afterWaypointDeletion, to: url)
        let persistedDeletion = try MapMarkerStore.load(from: url)
        markerStoreExpect(
            persistedDeletion == [second],
            "deleted waypoint stays absent after reload"
        )
        try MapMarkerStore.save([second, first], to: url)

        let invalid = SavedMapMarker(
            id: UUID(),
            title: "Ungültig",
            latitude: 100,
            longitude: 9,
            kind: .waypoint,
            createdAt: Date()
        )
        do {
            try MapMarkerStore.save([invalid], to: url)
            markerStoreExpect(false, "invalid coordinates must fail")
        } catch {
            let preserved = try MapMarkerStore.load(from: url)
            markerStoreExpect(preserved == [first, second], "failed save preserves previous data")
        }
        print("MapMarkerStore self-test passed")
    }
}
