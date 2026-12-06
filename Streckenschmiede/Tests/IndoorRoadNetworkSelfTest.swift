import Foundation
import CoreLocation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data(("Indoor junction test failed: " + message + "\n").utf8))
        exit(1)
    }
}

@main
enum IndoorRoadNetworkSelfTest {
    static func main() throws {
        // Incoming northbound road ends at a T. The active GPX turns east,
        // but the cyclist must be able to choose west before that corner.
        let data = Data("""
        {"elements":[
          {"id":10,"nodes":[1,2],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":20,"nodes":[5,3,2,4,6],"geometry":[{"lat":48.001,"lon":8.980},{"lat":48.001,"lon":8.998},{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.002},{"lat":48.001,"lon":9.020}],"tags":{"highway":"residential"}}
        ]}
        """.utf8)
        let origin = CLLocationCoordinate2D(latitude: 48, longitude: 9)
        let graph = try IndoorRoadNetwork.decode(data, center: origin)
        let junction = CLLocationCoordinate2D(latitude: 48.001, longitude: 9)
        let east = CLLocationCoordinate2D(latitude: 48.001, longitude: 9.002)
        let route = [origin, junction, east]
        let choices = graph.junctions(on: route, approachHeading: 0)
        expect(choices.first?.isT == true, "detect the T junction")
        expect(choices.first?.planned == .right, "planned route goes right")
        expect((choices.first?.branches[.left]?.coordinates.last?.longitude ?? 10) < 9,
               "left request must take westbound road, not the planned right road")
        expect((choices.first?.branches[.right]?.coordinates.last?.longitude ?? 0) > 9,
               "right branch must go east")
        expect(choices.first?.branches[.straight] == nil, "no invented straight road")
        let atJunction = graph.junctions(on: [junction, east], approachHeading: 0)
        expect(atJunction.first?.branches[.left] != nil, "a late input at the junction uses incoming heading")
        let t: Set<IndoorTurnDirection> = [.left, .right]
        expect(IndoorTurnDirection.automatic(available: t, hasDestination: true, planned: .right, randomRight: false) == .right,
               "destination route overrides random choice")
        expect(IndoorTurnDirection.automatic(available: t, hasDestination: false, planned: .right, randomRight: false) == .left &&
               IndoorTurnDirection.automatic(available: t, hasDestination: false, planned: .left, randomRight: true) == .right,
               "only destination-free T junctions choose randomly")
        expect(IndoorTurnDirection.automatic(available: Set(IndoorTurnDirection.allCases), hasDestination: false, planned: .left, randomRight: false) == .straight,
               "free riding prefers a straight branch")
        expect(IndoorTurnDirection.automatic(available: Set(IndoorTurnDirection.allCases), hasDestination: true, planned: .left, randomRight: true) == .left,
               "guided ride follows the planned turn, even with a straight road")
        expect(IndoorTurnDirection.automatic(available: [.straight, .right], hasDestination: true,
                                              planned: .left, randomRight: true) == nil,
               "a missing planned branch must not silently change a destination route")
        if let intersection = choices.first {
            let left = graph.bufferedBranch(at: intersection, direction: .left, length: 1_150)
            let right = graph.bufferedBranch(at: intersection, direction: .right, length: 1_150)
            expect((left?.coordinates.last?.longitude ?? 10) < 9 &&
                   (right?.coordinates.last?.longitude ?? 0) > 9,
                   "both preloaded branches retain their respective first turn")
            expect(graph.bufferedBranch(at: intersection, direction: .straight) == nil,
                   "preloading never invents a road through a T junction")
        }
        let longData = Data("""
        {"elements":[
          {"id":10,"nodes":[1,2],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":20,"nodes":[5,3,2,4,6],"geometry":[{"lat":48.001,"lon":8.980},{"lat":48.001,"lon":8.998},{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.002},{"lat":48.001,"lon":9.020}],"tags":{"highway":"residential"}}
        ]}
        """.utf8)
        let longGraph = try IndoorRoadNetwork.decode(longData, center: origin)
        if let intersection = longGraph.junctions(on: route, approachHeading: 0, branchLength: 100).first {
            let left = longGraph.bufferedBranch(at: intersection, direction: .left, length: 1_150)
            let right = longGraph.bufferedBranch(at: intersection, direction: .right, length: 1_150)
            expect((left?.coordinates.last?.longitude ?? 10) < 8.99 &&
                   (right?.coordinates.last?.longitude ?? 0) > 9.01,
                   "both available kilometre routes are prepared beyond the initial intersection")
        } else {
            expect(false, "long T-junction fixture must resolve")
        }
        let forward = graph.forwardPath(from: origin, heading: 0)
        expect((forward?.count ?? 0) >= 3, "rolling route follows connected roads through T")
        let exitData = Data("""
        {"elements":[
          {"id":10,"nodes":[1,2],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":20,"nodes":[2,3,5],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":8.998},{"lat":48.001,"lon":8.980}],"tags":{"highway":"residential"}},
          {"id":21,"nodes":[2,7,8],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.0018,"lon":8.998},{"lat":48.012,"lon":8.980}],"tags":{"highway":"residential"}},
          {"id":30,"nodes":[2,4],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.001}],"tags":{"highway":"residential"}}
        ]}
        """.utf8)
        let exitGraph = try IndoorRoadNetwork.decode(exitData, center: origin)
        let options = exitGraph.junctions(on: [origin, junction], approachHeading: 0).first
        expect(options?.branches[.right] == nil, "known cul-de-sac is not offered")
        expect(options?.allBranches.filter { $0.direction == .left }.count == 2,
               "two exits on the same side are preserved")
        let terminal = CLLocationCoordinate2D(latitude: 48.001, longitude: 9.001)
        expect(exitGraph.isDeadEnd(at: terminal, heading: 90), "terminal node requires return")
        let a = IndoorTurnChoiceID(junction: 2, entry: 3)
        let b = IndoorTurnChoiceID(junction: 2, entry: 7)
        expect(IndoorTurnSelection.next(current: nil, candidates: [a,b]) == a, "first press")
        expect(IndoorTurnSelection.next(current: a, candidates: [a,b]) == b, "cycle")
        expect(IndoorTurnSelection.next(current: b, candidates: [a,b]) == a, "wrap")
        expect(IndoorTurnSelection.shouldCancel(current: .left, input: .right), "opposite cancels")
        expect(IndoorTurnSelection.shouldCancel(current: .left, input: .straight), "straight cancels")
        expect(!IndoorTurnSelection.shouldCancel(current: .left, input: .left), "same side cycles")
        let midway = CLLocationCoordinate2D(latitude: 48.001, longitude: 9.0005)
        let onward = CLLocationCoordinate2D(latitude: 48.002, longitude: 9)
        let back = IndoorDeadEndRecovery.returnLeg(branch: [junction, midway, terminal], onward: [junction, onward])
        expect(back.count == 4, "reverse leg plus onward path")
        expect(IndoorDeadEndRecovery.distance(back[0], terminal) < 0.1 &&
               IndoorDeadEndRecovery.distance(back[1], midway) < 0.1 &&
               IndoorDeadEndRecovery.distance(back[2], junction) < 0.1 &&
               IndoorDeadEndRecovery.distance(back[3], onward) < 0.1,
               "recovery goes back to junction and then toward goal")
        // A 12 m provider-centerline offset must not erase a real junction.
        // The connected incoming and outgoing OSM edges corroborate the match.
        let offsetData = Data("""
        {"elements":[
          {"id":101,"nodes":[100,200,300],"geometry":[{"lat":47.995,"lon":9.0},{"lat":48.001,"lon":9.0},{"lat":48.020,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":102,"nodes":[200,400],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":8.970}],"tags":{"highway":"cycleway"}},
          {"id":103,"nodes":[200,500],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.030}],"tags":{"highway":"cycleway"}}
        ]}
        """.utf8)
        let offsetGraph = try IndoorRoadNetwork.decode(offsetData, center: origin)
        let shifted = [
            CLLocationCoordinate2D(latitude: 48.0, longitude: 9.00016),
            CLLocationCoordinate2D(latitude: 48.004, longitude: 9.00016)
        ]
        let shiftedJunction = offsetGraph.junctions(on: shifted, approachHeading: 0).first
        expect(shiftedJunction?.id == 200 && shiftedJunction?.branches[.left] != nil &&
               shiftedJunction?.branches[.right] != nil, "offset provider route retains real OSM exits")
        expect(offsetGraph.displayRoads(around: junction).count >= 3,
               "base map renders neighborhood independently of active route")
        let far = CLLocationCoordinate2D(latitude: 49, longitude: 10)
        expect(offsetGraph.displayRoads(around: far).isEmpty,
               "no unrelated street geometry rendered")
        // Disconnected crossing ways do not share an OSM node and therefore
        // must never appear as an available junction.
        let bridgeData = Data("""
        {"elements":[
          {"id":201,"nodes":[10,11,12],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0},{"lat":48.004,"lon":9.0}],"tags":{"highway":"residential"}},
          {"id":202,"nodes":[13,14,15],"geometry":[{"lat":48.001,"lon":8.97},{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.03}],"tags":{"highway":"cycleway","bridge":"yes"}}
        ]}
        """.utf8)
        let bridge = try IndoorRoadNetwork.decode(bridgeData, center: origin)
        expect(bridge.junctions(on: [origin, CLLocationCoordinate2D(latitude: 48.004, longitude: 9)], approachHeading: 0).isEmpty,
               "bridge crossing is not a connected turning option")
        expect(bridge.displayRoads(around: junction).count == 2,
               "bridge and road still appear as real neighborhood geometry")
        // Pedestrian-only ways are cached/displayed, never promoted to
        // bicycle-routing edges merely because they exist in the database.
        let pedestrianData = Data("""
        {"elements":[
          {"id":401,"nodes":[41,42],"geometry":[{"lat":48.0,"lon":9.0},{"lat":48.001,"lon":9.0}],"tags":{"highway":"track"}},
          {"id":402,"nodes":[42,43],"geometry":[{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.001}],"tags":{"highway":"footway","bicycle":"no"}}
        ]}
        """.utf8)
        let pedestrianGraph = try IndoorRoadNetwork.decode(pedestrianData, center: origin)
        expect(pedestrianGraph.roadCount == 2 && pedestrianGraph.roads.count == 1,
               "store and display footway, but do not use prohibited way in bicycle graph")
        expect(pedestrianGraph.displayRoads(around: junction).count == 2,
               "both field road and footpath appear in minimap")
        // Test the durable region store with a tiny limit; no network needed.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BikeXercise-OSM-Test-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = OSMRegionDiskStore(directory: directory, limitBytes: 120)
        let second = CLLocationCoordinate2D(latitude: 48.02, longitude: 9)
        let third = CLLocationCoordinate2D(latitude: 48.04, longitude: 9)
        let dataA = Data(repeating: 1, count: 40)
        let dataB = Data(repeating: 2, count: 40)
        let dataC = Data(repeating: 3, count: 70)
        let firstURL = try store.store(dataA, center: origin, radius: 600)
        let secondURL = try store.store(dataB, center: second, radius: 600)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: firstURL.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 200)], ofItemAtPath: secondURL.path)
        let reopened = OSMRegionDiskStore(directory: directory, limitBytes: 120)
        expect(reopened.statistics() == OSMRegionDiskStore.Statistics(count: 2, bytes: 80),
               "cache survives a new store instance and reports actual bytes")
        let nearby = CLLocationCoordinate2D(latitude: 48.001, longitude: 9)
        let covering = reopened.covering(center: nearby, radius: 300)
        expect(!covering.isEmpty, "nearby area has complete required coverage")
        expect(covering.first?.url.resolvingSymlinksInPath().standardizedFileURL.path ==
               firstURL.resolvingSymlinksInPath().standardizedFileURL.path,
               "reuse the correct nearby area, independent of temporary-directory URL aliases")
        let boundary = CLLocationCoordinate2D(latitude: 48.004, longitude: 9)
        expect(reopened.covering(center: boundary, radius: 300).isEmpty,
               "partial coverage is not sufficient")
        reopened.touch(firstURL)
        _ = try reopened.store(dataC, center: third, radius: 600)
        expect(reopened.statistics() == OSMRegionDiskStore.Statistics(count: 2, bytes: 110),
               "LRU eviction stays within byte budget")
        expect(FileManager.default.fileExists(atPath: firstURL.path) &&
               !FileManager.default.fileExists(atPath: secondURL.path),
               "least recently used region removed, recently revisited region retained")
        let savedData = try Data(contentsOf: firstURL)
        expect(savedData == dataA, "raw stored payload is unchanged")
        _ = try reopened.store(Data(repeating: 4, count: 20), center: origin, radius: 600)
        expect(reopened.statistics() == OSMRegionDiskStore.Statistics(count: 2, bytes: 90),
               "same query area is replaced, not duplicated")
        do {
            _ = try reopened.store(Data(repeating: 9, count: 121), center: origin, radius: 600)
            expect(false, "oversized region must be refused")
        } catch { }
        try reopened.clear()
        expect(reopened.statistics() == OSMRegionDiskStore.Statistics(count: 0, bytes: 0),
               "only dedicated region cache can be cleared")
        print("Indoor road network and persistent OSM cache self-test passed")
    }
}
