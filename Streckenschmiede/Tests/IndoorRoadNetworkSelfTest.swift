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
          {"id":20,"nodes":[3,2,4],"geometry":[{"lat":48.001,"lon":8.998},{"lat":48.001,"lon":9.0},{"lat":48.001,"lon":9.002}],"tags":{"highway":"residential"}}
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
        print("Indoor road network self-test passed")
    }
}
