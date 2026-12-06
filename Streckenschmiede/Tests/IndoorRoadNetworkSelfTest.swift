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
        print("Indoor road network self-test passed")
    }
}
