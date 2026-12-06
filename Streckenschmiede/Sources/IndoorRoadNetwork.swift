import Foundation
import CoreLocation

/// Shared decision rules for the graph, controls and route signals.
enum IndoorTurnDirection: Int, Hashable, CaseIterable {
    case left = -1, straight = 0, right = 1

    init(command: Double) {
        self = command < -1 ? .left : (command > 1 ? .right : .straight)
    }
    var command: Double { Double(rawValue) * 90 }

    static func classify(_ change: Double) -> Self? {
        guard change.isFinite, abs(change) < 150 else { return nil }
        if abs(change) <= 35 { return .straight }
        return change < 0 ? .left : .right
    }

    static func automatic(available: Set<Self>, hasDestination: Bool,
                          planned: Self?, randomRight: Bool) -> Self? {
        if hasDestination {
            guard let planned, available.contains(planned) else { return nil }
            return planned
        }
        if available.contains(.straight) { return .straight }
        if available.contains(.left) && available.contains(.right) {
            return randomRight ? .right : .left
        }
        return available.first
    }

    static func blinkOpacity(at date: Date = Date()) -> Double {
        // One synchronized 1 Hz indicator, including both map views.
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
        return phase < 0.52 ? 1 : 0.13
    }
}

/// A small, bicycle-filtered OSM graph around the simulated rider.
/// Shared OSM node IDs distinguish actual junctions from bridges crossing in 2D.
struct IndoorRoadNetwork {
    struct Branch {
        let junction: CLLocationCoordinate2D
        let distanceAhead: Double
        let coordinates: [CLLocationCoordinate2D]
        let direction: IndoorTurnDirection
        var entryNodeID: Int64? = nil
    }
    struct Junction {
        let id: Int64
        let coordinate: CLLocationCoordinate2D
        let distanceAhead: Double
        let approachHeading: Double
        let planned: IndoorTurnDirection?
        let branches: [IndoorTurnDirection: Branch]
        var alternatives: [Branch] = []
        var allBranches: [Branch] { alternatives.isEmpty ? Array(branches.values) : alternatives }
        var isT: Bool {
            branches[.straight] == nil && branches[.left] != nil && branches[.right] != nil
        }
    }
    private struct Edge {
        let to: Int64
        let way: Int64
    }
    private struct Geometry: Decodable {
        let lat: Double
        let lon: Double
    }
    private struct Way: Decodable {
        let id: Int64
        let nodes: [Int64]?
        let geometry: [Geometry]?
        let tags: [String: String]?
    }
    private struct Response: Decodable {
        let elements: [Way]
        let remark: String?
    }

    let center: CLLocationCoordinate2D
    let coverageRadius: Double
    let roads: [[CLLocationCoordinate2D]]
    private let nodes: [Int64: CLLocationCoordinate2D]
    private let outgoing: [Int64: [Edge]]
    private let neighbors: [Int64: Set<Int64>]

    static func fetch(around center: CLLocationCoordinate2D, radius: Double = 1200) async throws -> Self {
        guard CLLocationCoordinate2DIsValid(center) else { throw URLError(.badURL) }
        var components = URLComponents(string: "https://overpass-api.de/api/interpreter")!
        let safeRadius = Int(min(1800, max(800, radius)))
        let q = "[out:json][timeout:12];way(around:\(safeRadius),\(center.latitude),\(center.longitude))[\"highway\"][\"highway\"!~\"^(motorway|motorway_link|construction|proposed|steps|platform|corridor)$\"];out geom;"
        components.queryItems = [URLQueryItem(name: "data", value: q)]
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 18
        request.setValue("Streckenschmiede-iOS/2", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              data.count <= 12_000_000 else { throw URLError(.badServerResponse) }
        return try decode(data, center: center, radius: Double(safeRadius))
    }

    static func decode(_ data: Data, center: CLLocationCoordinate2D, radius: Double = 1200) throws -> Self {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.remark == nil else { throw URLError(.badServerResponse) }
        var nodes: [Int64: CLLocationCoordinate2D] = [:]
        var outgoing: [Int64: [Edge]] = [:]
        var neighbors: [Int64: Set<Int64>] = [:]
        var roads: [[CLLocationCoordinate2D]] = []
        let allowed: Set<String> = ["yes", "designated", "permissive", "official"]
        let excluded: Set<String> = ["motorway", "motorway_link", "trunk", "trunk_link", "steps", "construction", "proposed", "planned", "abandoned", "raceway", "platform", "corridor", "elevator", "bus_guideway"]
        for way in response.elements {
            guard let tags = way.tags, let highway = tags["highway"], !excluded.contains(highway),
                  tags["area"] != "yes", tags["motorroad"] != "yes",
                  let ids = way.nodes, let geometry = way.geometry,
                  ids.count == geometry.count, ids.count > 1 else { continue }
            let bicycle = tags["bicycle"] ?? ""
            let explicitBike = allowed.contains(bicycle)
            if ["no", "private", "dismount", "use_sidepath"].contains(bicycle) { continue }
            if ["no", "private", "customers", "delivery"].contains(tags["access"] ?? "") && !explicitBike { continue }
            if ["footway", "pedestrian", "bridleway"].contains(highway) && !explicitBike { continue }
            if tags["service"] == "driveway" || tags["service"] == "parking_aisle" { continue }
            let line = geometry.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            guard line.allSatisfy({ CLLocationCoordinate2DIsValid($0) }) else { continue }
            roads.append(line)
            let oneWay = tags["oneway:bicycle"] ?? tags["oneway"] ?? (tags["junction"] == "roundabout" ? "yes" : "no")
            let forward = oneWay != "-1"
            let reverse = !["yes", "1", "true"].contains(oneWay)
            for i in ids.indices { nodes[ids[i]] = line[i] }
            for i in 1..<ids.count {
                let a = ids[i - 1], b = ids[i]
                guard a != b else { continue }
                neighbors[a, default: []].insert(b)
                neighbors[b, default: []].insert(a)
                if forward { outgoing[a, default: []].append(Edge(to: b, way: way.id)) }
                if reverse { outgoing[b, default: []].append(Edge(to: a, way: way.id)) }
            }
        }
        return Self(center: center, coverageRadius: radius, roads: roads, nodes: nodes, outgoing: outgoing, neighbors: neighbors)
    }

    private func local(_ p: CLLocationCoordinate2D, relativeTo origin: CLLocationCoordinate2D) -> (Double, Double) {
        ((p.longitude - origin.longitude) * 111_320 * cos(origin.latitude * .pi / 180),
         (p.latitude - origin.latitude) * 111_320)
    }
    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let q = local(b, relativeTo: a)
        return hypot(q.0, q.1)
    }
    private func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let q = local(b, relativeTo: a)
        return atan2(q.0, q.1) * 180 / .pi
    }
    private func delta(_ a: Double, _ b: Double) -> Double {
        (b - a + 540).truncatingRemainder(dividingBy: 360) - 180
    }

    /// A cul-de-sac has no usable exit beyond its entrance. Follow bicycle
    /// edges without revisiting the entrance. Incomplete graph coverage is
    /// treated conservatively; the ride controller has a return fallback.
    private func leadsBeyondEntrance(from junction: Int64, first: Edge) -> Bool {
        let otherExits = (neighbors[junction] ?? []).subtracting([first.to])
        let boundary = max(100, coverageRadius - 120)
        var visited: Set<Int64> = [junction, first.to]
        var queue = [first.to]
        var cursor = 0
        while cursor < queue.count {
            let node = queue[cursor]
            cursor += 1
            if otherExits.contains(node),
               (outgoing[node] ?? []).contains(where: { $0.to == junction }) { return true }
            guard let coordinate = nodes[node] else { continue }
            if distance(center, coordinate) >= boundary || visited.count >= 650 { return true }
            for edge in outgoing[node] ?? [] where !visited.contains(edge.to) {
                visited.insert(edge.to)
                queue.append(edge.to)
            }
        }
        return false
    }

    /// A terminal node inside coverage, not an arbitrary route-buffer end.
    func isDeadEnd(at coordinate: CLLocationCoordinate2D, heading: Double) -> Bool {
        guard distance(center, coordinate) < max(100, coverageRadius - 120),
              let nearest = nodes.min(by: { distance($0.value, coordinate) < distance($1.value, coordinate) }),
              distance(nearest.value, coordinate) <= 8 else { return false }
        return !(outgoing[nearest.key] ?? []).contains { edge in
            guard let p = nodes[edge.to], distance(nearest.value, p) > 0.3 else { return false }
            return abs(delta(heading, bearing(nearest.value, p))) < 145
        }
    }

    /// Follow actual connected roads; recovery is handled by the ride.
    private func walk(from junction: Int64, first: Edge, length: Double) -> [CLLocationCoordinate2D] {
        guard let a = nodes[junction], let b = nodes[first.to] else { return [] }
        var path = [a, b]
        var visited: Set<Int64> = [junction, first.to]
        var current = first.to
        var activeWay = first.way
        var heading = bearing(a, b)
        var traveled = distance(a, b)
        while traveled < length && path.count < 1500 {
            guard let last = path.last else { break }
            let options = (outgoing[current] ?? []).compactMap { edge -> (Edge, CLLocationCoordinate2D, Double)? in
                guard !visited.contains(edge.to), let p = nodes[edge.to],
                      distance(last, p) > 0.2 else { return nil }
                let turn = abs(delta(heading, bearing(last, p)))
                guard turn < 145 else { return nil }
                return (edge, p, turn + (edge.way == activeWay ? 0 : 7))
            }
            let ordered = options.sorted {
                abs($0.2 - $1.2) < 0.01 ? $0.0.to < $1.0.to : $0.2 < $1.2
            }
            let viable = ordered.count > 1 ? ordered.filter {
                leadsBeyondEntrance(from: current, first: $0.0)
            } : ordered
            guard let next = viable.first ?? ordered.first else { break }
            let segment = distance(last, next.1)
            heading = bearing(last, next.1)
            traveled += segment
            current = next.0.to
            activeWay = next.0.way
            visited.insert(current)
            path.append(next.1)
        }
        return path
    }

    /// The approach is measured *before* the intersection, for ALL directions.
    /// In particular the outgoing right-hand GPX segment cannot define "left".
    func junctions(on route: [CLLocationCoordinate2D], approachHeading: Double,
                   maximumAhead: Double = 260, branchLength: Double = 200) -> [Junction] {
        guard let rider = route.first else { return [] }
        var distances = [0.0]
        for (a, b) in zip(route, route.dropFirst()) { distances.append((distances.last ?? 0) + distance(a, b)) }
        func point(at requested: Double) -> CLLocationCoordinate2D {
            let d = min(distances.last ?? 0, max(0, requested))
            guard let end = distances.firstIndex(where: { $0 >= d }), end > 0 else { return rider }
            let span = distances[end] - distances[end - 1]
            let t = span > 0 ? (d - distances[end - 1]) / span : 0
            let a = route[end - 1], b = route[end]
            return CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                          longitude: a.longitude + (b.longitude - a.longitude) * t)
        }

        // First project each connected intersection onto the active approach.
        // Match to the nearest segment, including a junction exactly at a
        // vertex or at the end of the currently loaded route.
        var positions: [Int64: (ahead: Double, error: Double)] = [:]
        let nearby = nodes.filter { id, p in
            (neighbors[id]?.count ?? 0) >= 3 && distance(rider, p) <= maximumAhead + 15
        }
        for (id, junction) in nearby {
            let startError = distance(rider, junction)
            if startError <= 2 { positions[id] = (0, startError) }
            for i in 1..<route.count {
                let along = distances[i - 1]
                if along > maximumAhead { break }
                let a = route[i - 1], b = route[i]
                let v = local(b, relativeTo: a)
                let length = hypot(v.0, v.1)
                guard length >= 0.25 else { continue }
                let q = local(junction, relativeTo: a)
                let t = min(1, max(0, (q.0 * v.0 + q.1 * v.1) / (length * length)))
                let error = hypot(q.0 - t * v.0, q.1 - t * v.1)
                let ahead = along + t * length
                guard error <= 7, ahead <= maximumAhead else { continue }
                if let old = positions[id], old.error < error - 0.05 ||
                    (abs(old.error - error) <= 0.05 && old.ahead <= ahead) { continue }
                positions[id] = (ahead, error)
            }
        }

        var result: [Junction] = []
        for (id, position) in positions.sorted(by: { $0.value.ahead < $1.value.ahead }) {
            guard let junction = nodes[id] else { continue }
            let ahead = position.ahead
            let before = point(at: ahead - 12)
            let after = point(at: ahead + 15)
            let approach = ahead >= 5 && distance(before, junction) >= 3 ?
                bearing(before, junction) : approachHeading
            // Check the actual incident edge leading into the junction.
            let connectedApproach = (neighbors[id] ?? []).contains { neighbor in
                guard let p = nodes[neighbor], distance(junction, p) > 0.3 else { return false }
                let reverse = abs(delta(bearing(junction, p), approach + 180))
                return reverse <= 55 && (ahead < 5 ||
                    distance(before, p) <= distance(before, junction) + distance(junction, p))
            }
            guard connectedApproach else { continue }
            let planned = (distances.last ?? 0) > ahead + 4 && distance(junction, after) > 3 ?
                IndoorTurnDirection.classify(delta(approach, bearing(junction, after))) : nil
            var candidates: [(edge: Edge, direction: IndoorTurnDirection, error: Double)] = []
            for edge in outgoing[id] ?? [] {
                guard let endpoint = nodes[edge.to], distance(junction, endpoint) >= 0.3 else { continue }
                let change = delta(approach, bearing(junction, endpoint))
                guard let direction = IndoorTurnDirection.classify(change),
                      leadsBeyondEntrance(from: id, first: edge) else { continue }
                candidates.append((edge, direction, abs(change - direction.command)))
            }
            candidates.sort {
                if $0.direction.rawValue != $1.direction.rawValue {
                    return $0.direction.rawValue < $1.direction.rawValue
                }
                if abs($0.error - $1.error) > 0.01 { return $0.error < $1.error }
                return $0.edge.to < $1.edge.to
            }
            var branches: [IndoorTurnDirection: Branch] = [:]
            var alternatives: [Branch] = []
            var entries = Set<Int64>()
            for candidate in candidates where entries.insert(candidate.edge.to).inserted {
                let path = walk(from: id, first: candidate.edge, length: branchLength)
                guard path.count > 1, distance(path[0], path[1]) > 0.3 else { continue }
                let branch = Branch(junction: junction, distanceAhead: ahead,
                    coordinates: path, direction: candidate.direction, entryNodeID: candidate.edge.to)
                alternatives.append(branch)
                if branches[candidate.direction] == nil { branches[candidate.direction] = branch }
            }
            guard !branches.isEmpty else { continue }
            result.append(Junction(id: id, coordinate: junction, distanceAhead: ahead,
                approachHeading: approach, planned: planned, branches: branches,
                alternatives: alternatives))
            if result.count >= 12 { break }
        }
        return result
    }

    func nextBranch(on route: [CLLocationCoordinate2D], side: Double,
                    maximumAhead: Double = 260, branchLength: Double = 160) -> Branch? {
        guard route.count > 1 else { return nil }
        let desired = IndoorTurnDirection(command: side)
        let approach = bearing(route[0], route[1])
        for junction in junctions(on: route, approachHeading: approach,
                                  maximumAhead: maximumAhead, branchLength: branchLength) {
            if let branch = junction.branches[desired] { return branch }
            if let planned = junction.planned, planned != .straight, planned != desired { return nil }
        }
        return nil
    }

    /// Extend the exact outgoing edge already offered at this intersection.
    /// Both T branches can be cached without routing over a different road.
    func bufferedBranch(at junction: Junction, direction: IndoorTurnDirection,
                        length: Double = 1_150) -> Branch? {
        guard let branch = junction.branches[direction] else { return nil }
        return bufferedBranch(at: junction, branch: branch, length: length)
    }

    func bufferedBranch(at junction: Junction, branch: Branch,
                        length: Double = 1_150) -> Branch? {
        guard branch.coordinates.count > 1 else { return nil }
        let next = branch.coordinates[1]
        guard let edge = (outgoing[junction.id] ?? []).first(where: {
            guard let p = nodes[$0.to] else { return false }
            return distance(p, next) < 0.3
        }) else { return branch }
        let path = walk(from: junction.id, first: edge, length: length)
        guard path.count >= branch.coordinates.count else { return branch }
        return Branch(junction: junction.coordinate, distanceAhead: junction.distanceAhead,
                      coordinates: path, direction: branch.direction, entryNodeID: edge.to)
    }

    /// Provisional rolling free-ride route. The decision at a T junction
    /// remains with the live controller; this only prepares road geometry.
    func forwardPath(from start: CLLocationCoordinate2D, heading: Double,
                     length: Double = 1_000) -> [CLLocationCoordinate2D]? {
        var best: (node: Int64, edge: Edge, snap: CLLocationCoordinate2D, score: Double)?
        for (id, a) in nodes where distance(start, a) < 180 {
            for edge in outgoing[id] ?? [] {
                guard let b = nodes[edge.to] else { continue }
                let v = local(b, relativeTo: a)
                let q = local(start, relativeTo: a)
                let sq = v.0 * v.0 + v.1 * v.1
                guard sq > 0.1 else { continue }
                let t = min(1, max(0, (q.0 * v.0 + q.1 * v.1) / sq))
                let error = hypot(q.0 - t * v.0, q.1 - t * v.1)
                let angle = abs(delta(heading, bearing(a, b)))
                guard error <= 10, angle < 145, (1 - t) * sqrt(sq) > 0.5 else { continue }
                let score = error * 4 + angle * 0.15
                if let old = best, old.score <= score { continue }
                let snap = CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                                  longitude: a.longitude + (b.longitude - a.longitude) * t)
                best = (id, edge, snap, score)
            }
        }
        guard let best else { return nil }
        var path = [start]
        if distance(start, best.snap) > 0.3 { path.append(best.snap) }
        path += walk(from: best.node, first: best.edge, length: length).dropFirst()
        return path.count > 1 ? path : nil
    }
}


struct IndoorTurnChoiceID: Equatable, Hashable {
    let junction: Int64
    let entry: Int64
}

enum IndoorTurnSelection {
    static func next(current: IndoorTurnChoiceID?, candidates: [IndoorTurnChoiceID]) -> IndoorTurnChoiceID? {
        guard !candidates.isEmpty else { return nil }
        guard let current, let index = candidates.firstIndex(of: current) else { return candidates.first }
        return candidates[(index + 1) % candidates.count]
    }

    static func shouldCancel(current: IndoorTurnDirection?, input: IndoorTurnDirection) -> Bool {
        input == .straight || (current != nil && current != input)
    }
}

enum IndoorDeadEndRecovery {
    static func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    static func returnLeg(branch: [CLLocationCoordinate2D],
                          onward: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        guard branch.count > 1, let junction = branch.first, let endpoint = branch.last,
              distance(junction, endpoint) > 1 else { return [] }
        var result = Array(branch.reversed())
        if let first = onward.first, distance(junction, first) <= 1 {
            for p in onward.dropFirst() {
                if let last = result.last, distance(last, p) <= 0.25 { continue }
                result.append(p)
            }
        }
        return result
    }
}
