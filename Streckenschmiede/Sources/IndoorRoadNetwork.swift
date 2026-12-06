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
    /// Complete mapped highway geometry (including pedestrian-only paths).
    /// Bicycle permissions are enforced independently by outgoing edges.
    private let mapRoads: [[CLLocationCoordinate2D]]
    private let nodes: [Int64: CLLocationCoordinate2D]
    private let outgoing: [Int64: [Edge]]
    private let neighbors: [Int64: Set<Int64>]
    private let exitMemo = ExitMemo()

    private struct ExitKey: Hashable {
        let junction: Int64
        let entry: Int64
    }

    /// The graph is immutable for a download. Memoizing this bounded search
    /// keeps the 30 Hz renderer independent of repeated dead-end checks.
    private final class ExitMemo {
        private let lock = NSLock()
        private var values: [ExitKey: Bool] = [:]
        func value(_ key: ExitKey) -> Bool? {
            lock.lock(); defer { lock.unlock() }
            return values[key]
        }
        func store(_ value: Bool, for key: ExitKey) {
            lock.lock(); defer { lock.unlock() }
            if values.count >= 16000 { values.removeAll(keepingCapacity: true) }
            values[key] = value
        }
    }

    var roadCount: Int { mapRoads.count }

    /// A base-map subset for the minimap, NOT a restriction to the active
    /// route. Preserve connected geometry and retain long edges that cross
    /// the display extent even if both endpoints lie outside it.
    func displayRoads(around position: CLLocationCoordinate2D,
                      radius: Double = 650) -> [[CLLocationCoordinate2D]] {
        let r = max(100, min(900, radius))
        var result: [[CLLocationCoordinate2D]] = []
        for line in mapRoads where line.count > 1 {
            var visible: [CLLocationCoordinate2D] = []
            for (a,b) in zip(line, line.dropFirst()) {
                let x = local(a, relativeTo: position)
                let y = local(b, relativeTo: position)
                let intersects = min(x.0,y.0) <= r && max(x.0,y.0) >= -r &&
                    min(x.1,y.1) <= r && max(x.1,y.1) >= -r
                if intersects {
                    if visible.isEmpty { visible.append(a) }
                    visible.append(b)
                } else if !visible.isEmpty {
                    if visible.count > 1 { result.append(visible) }
                    visible.removeAll(keepingCapacity: true)
                }
            }
            if visible.count > 1 { result.append(visible) }
        }
        return result
    }

    /// First use the shared persistent OSM database. The requested radius
    /// represents the required coverage, not the size of the network query.
    static func fetch(around center: CLLocationCoordinate2D, radius: Double = 1000) async throws -> Self {
        guard CLLocationCoordinate2DIsValid(center), radius.isFinite else { throw URLError(.badURL) }
        return try await IndoorRoadGraphCache.shared.load(center: center, radius: min(1500, max(300, radius)))
    }

    /// Cache every highway way (including paths and tracks that are NOT
    /// legal bicycle roads). Download a margin for the next part of the ride.
    fileprivate static func download(center: CLLocationCoordinate2D, radius: Double) async throws -> (graph: Self, data: Data) {
        let safeRadius = Int(min(1850, max(600, radius.rounded(.up))))
        let dLat = Double(safeRadius) / 111_320
        let dLon = Double(safeRadius) / (111_320 * max(0.01, cos(center.latitude * .pi / 180)))
        let south = max(-90, center.latitude - dLat)
        let north = min(90, center.latitude + dLat)
        let west = center.longitude - dLon
        let east = center.longitude + dLon
        let scope: String
        if west >= -180, east <= 180 {
            scope = "(\(south),\(west),\(north),\(east))"
        } else {
            scope = "(around:\(safeRadius),\(center.latitude),\(center.longitude))"
        }
        let query = "[out:json][timeout:12];way\(scope)[\"highway\"];out body geom qt;"
        let endpoints = ["https://overpass-api.de/api/interpreter",
                         "https://overpass.private.coffee/api/interpreter"]
        var lastError: Error = URLError(.cannotConnectToHost)
        for endpoint in endpoints {
            try Task.checkCancellation()
            do {
                guard var components = URLComponents(string: endpoint) else { throw URLError(.badURL) }
                components.queryItems = [URLQueryItem(name: "data", value: query)]
                guard let url = components.url else { throw URLError(.badURL) }
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
                request.setValue("BikeXercise-iOS/2 (https://github.com/p1337/meshtastic-backend)", forHTTPHeaderField: "User-Agent")
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                let (data, response) = try await URLSession.shared.data(for: request)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode), data.count <= OSMRegionDiskStore.maximumRegionBytes else {
                    throw URLError(.badServerResponse)
                }
                let graph = try decode(data, center: center, radius: Double(safeRadius))
                // No road geometry is a genuine empty response, not an
                // invented alternative. Keep valid empty regions in cache too.
                return (graph, data)
            } catch {
                try Task.checkCancellation()
                lastError = error
            }
        }
        throw lastError
    }

    static func decode(_ data: Data, center: CLLocationCoordinate2D, radius: Double = 1200) throws -> Self {
        let response = try JSONDecoder().decode(Response.self, from: data)
        guard response.remark == nil else { throw URLError(.badServerResponse) }
        var nodes: [Int64: CLLocationCoordinate2D] = [:]
        var outgoing: [Int64: [Edge]] = [:]
        var neighbors: [Int64: Set<Int64>] = [:]
        var roads: [[CLLocationCoordinate2D]] = []
        var mapRoads: [[CLLocationCoordinate2D]] = []
        let allowed: Set<String> = ["yes", "designated", "permissive", "official"]
        let excluded: Set<String> = ["motorway", "motorway_link", "trunk", "trunk_link", "steps", "construction", "proposed", "planned", "abandoned", "raceway", "platform", "corridor", "elevator", "bus_guideway"]
        for way in response.elements {
            guard let tags = way.tags, let highway = tags["highway"],
                  let ids = way.nodes, let geometry = way.geometry,
                  ids.count == geometry.count, ids.count > 1 else { continue }
            let line = geometry.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            guard line.allSatisfy({ CLLocationCoordinate2DIsValid($0) }) else { continue }
            // Keep the entire raw response on disk. Display real pedestrian
            // and farm paths even when they are not legal bicycle exits.
            if !["construction", "proposed", "planned", "abandoned"].contains(highway),
               tags["area"] != "yes" {
                mapRoads.append(line)
            }
            guard !excluded.contains(highway), tags["area"] != "yes",
                  tags["motorroad"] != "yes" else { continue }
            let bicycle = tags["bicycle"] ?? ""
            let explicitBike = allowed.contains(bicycle)
            if ["no", "private", "dismount", "use_sidepath"].contains(bicycle) { continue }
            if ["no", "private", "customers", "delivery"].contains(tags["access"] ?? "") && !explicitBike { continue }
            if ["footway", "pedestrian", "bridleway"].contains(highway) && !explicitBike { continue }
            if tags["service"] == "driveway" || tags["service"] == "parking_aisle" { continue }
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
        return Self(center: center, coverageRadius: radius, roads: roads, mapRoads: mapRoads, nodes: nodes, outgoing: outgoing, neighbors: neighbors)
    }

    private func local(_ p: CLLocationCoordinate2D, relativeTo origin: CLLocationCoordinate2D) -> (Double, Double) {
        ((p.longitude - origin.longitude) * 111_320 * cos(origin.latitude * .pi / 180),
         (p.latitude - origin.latitude) * 111_320)
    }
    private func distance(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let q = local(b, relativeTo: a)
        return hypot(q.0, q.1)
    }
    private func distanceToSegment(_ p: CLLocationCoordinate2D,
                                   _ a: CLLocationCoordinate2D,
                                   _ b: CLLocationCoordinate2D) -> Double {
        let q = local(p, relativeTo: a)
        let v = local(b, relativeTo: a)
        let sq = v.0 * v.0 + v.1 * v.1
        guard sq > 0.01 else { return hypot(q.0, q.1) }
        let t = min(1, max(0, (q.0 * v.0 + q.1 * v.1) / sq))
        return hypot(q.0 - t * v.0, q.1 - t * v.1)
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
        let key = ExitKey(junction: junction, entry: first.to)
        if let result = exitMemo.value(key) { return result }
        let result = searchBeyondEntrance(from: junction, first: first)
        exitMemo.store(result, for: key)
        return result
    }

    private func searchBeyondEntrance(from junction: Int64, first: Edge) -> Bool {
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
                // Providers and GPX tracks need not use the exact OSM
                // centerline. A relaxed projection requires topological and
                // directional corroboration below; proximity alone is not enough.
                guard error <= 18, ahead <= maximumAhead else { continue }
                if let old = positions[id], old.error < error - 0.05 ||
                    (abs(old.error - error) <= 0.05 && old.ahead <= ahead) { continue }
                positions[id] = (ahead, error)
            }
        }

        var result: [Junction] = []
        for (id, position) in positions.sorted(by: { $0.value.ahead < $1.value.ahead }) {
            guard let junction = nodes[id] else { continue }
            let ahead = position.ahead
            let before = point(at: ahead - 15)
            let matched = point(at: ahead)
            let after = point(at: ahead + 15)
            // Measure the actual route tangent, not the diagonal from an
            // offset Apple/GPX point to the OSM intersection.
            let approach = ahead >= 5 && distance(before, matched) >= 3 ?
                bearing(before, matched) : approachHeading
            let hasAfter = (distances.last ?? 0) > ahead + 4 && distance(matched, after) > 3
            // Require a genuine directed incoming OSM edge. This excludes
            // most apparent intersections at disconnected bridges.
            let connectedApproach = (neighbors[id] ?? []).contains { neighbor in
                guard let p = nodes[neighbor], distance(junction, p) > 0.3,
                      (outgoing[neighbor] ?? []).contains(where: { $0.to == id }) else { return false }
                let reverse = abs(delta(bearing(junction, p), approach + 180))
                guard reverse <= 65 else { return false }
                if position.error <= 7 { return true }
                return ahead >= 5 && distanceToSegment(before, p, junction) <= 23 &&
                    abs(delta(bearing(p, junction), approach)) <= 40
            }
            guard connectedApproach else { continue }
            if position.error > 7 {
                // For an offset match also corroborate the route's outgoing
                // tangent on the same connected junction. No invented turn
                // when the adjacent street has no mapped connection.
                guard hasAfter else { continue }
                let departure = bearing(matched, after)
                let matchesDeparture = (outgoing[id] ?? []).contains { edge in
                    guard let p = nodes[edge.to], distance(junction, p) > 0.3 else { return false }
                    return abs(delta(bearing(junction,p), departure)) <= 45 &&
                        distanceToSegment(after, junction, p) <= 23
                }
                guard matchesDeparture else { continue }
            }
            let planned = hasAfter ? IndoorTurnDirection.classify(delta(approach, bearing(matched, after))) : nil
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
        // A long OSM way can have both vertices far from the virtual
        // rider. Evaluate its segment instead of requiring a nearby vertex.
        for (id, a) in nodes {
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


/// A bounded, durable on-device database of raw OSM region documents.
/// The filename contains only the indexed query area; last access is the
/// filesystem modification timestamp. No separate unbounded manifest.
/// The 500 MB budget uses actual stored document byte sizes, not estimates.
struct OSMRegionDiskStore {
    static let maximumBytes = 500_000_000
    static let maximumRegionBytes = 12_000_000

    struct Entry {
        let url: URL
        let center: CLLocationCoordinate2D
        let radius: Double
        let bytes: Int
        let lastUsed: Date
    }

    struct Statistics: Equatable {
        let count: Int
        let bytes: Int
    }

    let directory: URL
    var limitBytes: Int = Self.maximumBytes

    static func standard() -> Self {
        let parent = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return Self(directory: parent.appendingPathComponent("BikeXercise/OSMRegions-v2", isDirectory: true))
    }

    private func prepare() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        // Some simulator/macOS filesystems do not support this resource key.
        try? folder.setResourceValues(resources)
    }

    static func covers(center: CLLocationCoordinate2D, radius: Double,
                       requested: CLLocationCoordinate2D, requiredRadius: Double) -> Bool {
        let distance = CLLocation(latitude: center.latitude, longitude: center.longitude)
            .distance(from: CLLocation(latitude: requested.latitude, longitude: requested.longitude))
        return distance + requiredRadius <= radius - 5
    }

    private func fileURL(center: CLLocationCoordinate2D, radius: Double) -> URL {
        let lat = Int((center.latitude * 1_000_000).rounded())
        let lon = Int((center.longitude * 1_000_000).rounded())
        return directory.appendingPathComponent("osm-v2_\(lat)_\(lon)_\(Int(radius)).json")
    }

    func entries() -> [Entry] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        return urls.compactMap { url in
            guard url.pathExtension == "json",
                  let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true, values.isSymbolicLink != true,
                  let bytes = values.fileSize, bytes > 0 else { return nil }
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "_")
            guard parts.count == 4, parts[0] == "osm-v2",
                  let lat = Int(parts[1]), let lon = Int(parts[2]),
                  let radius = Int(parts[3]), (300...1850).contains(radius) else { return nil }
            let coordinate = CLLocationCoordinate2D(latitude: Double(lat) / 1_000_000, longitude: Double(lon) / 1_000_000)
            guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
            return Entry(url: url, center: coordinate, radius: Double(radius), bytes: bytes,
                         lastUsed: values.contentModificationDate ?? .distantPast)
        }
    }

    func covering(center: CLLocationCoordinate2D, radius: Double) -> [Entry] {
        entries().filter {
            Self.covers(center: $0.center, radius: $0.radius, requested: center, requiredRadius: radius)
        }.sorted { a, b in
            if a.lastUsed != b.lastUsed { return a.lastUsed > b.lastUsed }
            return a.bytes < b.bytes
        }
    }

    func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    func statistics() -> Statistics {
        let all = entries()
        return Statistics(count: all.count, bytes: all.reduce(0) { $0 + $1.bytes })
    }

    @discardableResult
    func store(_ data: Data, center: CLLocationCoordinate2D, radius: Double) throws -> URL {
        guard !data.isEmpty, data.count <= min(limitBytes, Self.maximumRegionBytes),
              CLLocationCoordinate2DIsValid(center), radius.isFinite, (300...1850).contains(radius) else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        try prepare()
        let url = fileURL(center: center, radius: radius)
        let key = url.resolvingSymlinksInPath().standardizedFileURL.path
        let existing = entries().filter {
            $0.url.resolvingSymlinksInPath().standardizedFileURL.path != key
        }
        var used = existing.reduce(0) { $0 + $1.bytes }
        // Least-recently-used eviction: preserve regularly visited areas.
        for entry in existing.sorted(by: { $0.lastUsed < $1.lastUsed }) {
            if used + data.count <= limitBytes { break }
            try FileManager.default.removeItem(at: entry.url)
            used -= entry.bytes
        }
        guard used + data.count <= limitBytes else { throw URLError(.dataLengthExceedsMaximum) }
        try data.write(to: url, options: .atomic)
        touch(url)
        return url
    }

    func remove(_ entry: Entry) { try? FileManager.default.removeItem(at: entry.url) }

    func clear() throws {
        // Only this app's dedicated cache directory, never ride/media data.
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }
}

/// Single shared actor serializes disk access and overlapping outdoor/indoor
/// fetches. Old cached areas remain usable without an internet connection.
actor IndoorRoadGraphCache {
    static let shared = IndoorRoadGraphCache()
    private let disk = OSMRegionDiskStore.standard()
    private struct MemoryEntry {
        let graph: IndoorRoadNetwork
        let url: URL?
    }
    private struct Flight {
        let id: UUID
        let task: Task<(graph: IndoorRoadNetwork, data: Data), Error>
    }
    private var memory: [MemoryEntry] = []
    private var inFlight: Flight?
    private var generation = UUID()

    func statistics() -> OSMRegionDiskStore.Statistics { disk.statistics() }

    func clear() throws {
        generation = UUID()
        inFlight?.task.cancel()
        inFlight = nil
        memory.removeAll()
        try disk.clear()
    }

    private func covers(_ graph: IndoorRoadNetwork, _ center: CLLocationCoordinate2D, _ radius: Double) -> Bool {
        OSMRegionDiskStore.covers(center: graph.center, radius: graph.coverageRadius,
                                  requested: center, requiredRadius: radius)
    }

    private func cached(center: CLLocationCoordinate2D, radius: Double) -> IndoorRoadNetwork? {
        if let index = memory.firstIndex(where: { covers($0.graph, center, radius) }) {
            let item = memory.remove(at: index)
            memory.insert(item, at: 0)
            if let url = item.url { disk.touch(url) }
            return item.graph
        }
        for entry in disk.covering(center: center, radius: radius) {
            do {
                guard entry.bytes <= OSMRegionDiskStore.maximumRegionBytes else {
                    disk.remove(entry); continue
                }
                let graph = try IndoorRoadNetwork.decode(Data(contentsOf: entry.url), center: entry.center, radius: entry.radius)
                disk.touch(entry.url)
                remember(graph, url: entry.url)
                return graph
            } catch {
                disk.remove(entry)
            }
        }
        return nil
    }

    private func remember(_ graph: IndoorRoadNetwork, url: URL?) {
        memory.removeAll { $0.url != nil && $0.url == url }
        memory.insert(MemoryEntry(graph: graph, url: url), at: 0)
        if memory.count > 5 { memory.removeLast(memory.count - 5) }
    }

    private func finish(_ flight: Flight, result: (graph: IndoorRoadNetwork, data: Data)) {
        guard inFlight?.id == flight.id else { return }
        inFlight = nil
        let graph = result.graph
        // A storage error must not discard a usable network in this ride.
        let url = try? disk.store(result.data, center: graph.center, radius: graph.coverageRadius)
        remember(graph, url: url)
    }

    func load(center: CLLocationCoordinate2D, radius: Double) async throws -> IndoorRoadNetwork {
        try Task.checkCancellation()
        if let graph = cached(center: center, radius: radius) { return graph }
        let currentGeneration = generation
        if let existing = inFlight {
            do {
                let result = try await existing.task.value
                guard generation == currentGeneration else { throw CancellationError() }
                finish(existing, result: result)
                try Task.checkCancellation()
                if covers(result.graph, center, radius) { return result.graph }
            } catch {
                if inFlight?.id == existing.id { inFlight = nil }
                try Task.checkCancellation()
                guard generation == currentGeneration else { throw CancellationError() }
                // Failed request for an unrelated location: this caller can
                // attempt its own area, but no concurrent requests are sent.
            }
            return try await load(center: center, radius: radius)
        }
        // 300 m outdoor request downloads a 600 m buffer; training requests
        // get 300 m extra so the next refresh often hits the same disk entry.
        let fetchRadius = min(1850, max(600, radius + 300))
        let task = Task { try await IndoorRoadNetwork.download(center: center, radius: fetchRadius) }
        let flight = Flight(id: UUID(), task: task)
        inFlight = flight
        do {
            let result = try await task.value
            guard generation == currentGeneration else { throw CancellationError() }
            finish(flight, result: result)
            try Task.checkCancellation()
            return result.graph
        } catch {
            if inFlight?.id == flight.id { inFlight = nil }
            throw error
        }
    }
}
