import Foundation
import CoreLocation

/// A small, bicycle-filtered OSM graph around the simulated rider.
/// Shared OSM node IDs distinguish actual junctions from bridges crossing in 2D.
struct IndoorRoadNetwork {
    struct Branch {
        let junction: CLLocationCoordinate2D
        let distanceAhead: Double
        let coordinates: [CLLocationCoordinate2D]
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
        let q = "[out:json][timeout:12];way(around:\(safeRadius),\(center.latitude),\(center.longitude))[\"highway\"];out geom;"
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

    /// Find a real junction on the *future* road and choose an outgoing edge
    /// on the requested side. Never turn at a non-connected overpass.
    func nextBranch(on route: [CLLocationCoordinate2D], side: Double,
                    maximumAhead: Double = 260, branchLength: Double = 160) -> Branch? {
        guard route.count > 1 else { return nil }
        let straight = abs(side) < 1
        var distances = [0.0]
        for (a, b) in zip(route, route.dropFirst()) { distances.append((distances.last ?? 0) + distance(a, b)) }
        func point(at requested: Double) -> CLLocationCoordinate2D {
            let d = min(distances.last ?? 0, max(0, requested))
            guard let end = distances.firstIndex(where: { $0 >= d }), end > 0 else { return route[0] }
            let span = distances[end] - distances[end - 1]
            let t = span > 0 ? (d - distances[end - 1]) / span : 0
            let a = route[end - 1], b = route[end]
            return CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                          longitude: a.longitude + (b.longitude - a.longitude) * t)
        }
        var best: (distance: Double, id: Int64, edge: Edge, incoming: Double, error: Double)?
        var along = 0.0
        for (a, b) in zip(route, route.dropFirst()) {
            let v = local(b, relativeTo: a), length = hypot(v.0, v.1)
            if length < 0.5 { continue }
            let incoming = bearing(a, b)
            for (id, junction) in nodes where (neighbors[id]?.count ?? 0) >= 3 {
                let q = local(junction, relativeTo: a)
                let t = (q.0 * v.0 + q.1 * v.1) / (length * length)
                guard t >= 0, t <= 1 else { continue }
                let ahead = along + t * length
                guard ahead >= 1, ahead <= maximumAhead else { continue }
                let offset = hypot(q.0 - t * v.0, q.1 - t * v.1)
                guard offset <= 8 else { continue }
                // A straight override only replaces a planned turn at this junction.
                // Derive approach/departure headings from the route on either side,
                // not from an arbitrary polyline segment ending at the junction.
                let before = point(at: ahead - 12)
                let after = point(at: ahead + 18)
                let approach = distance(before, junction) > 3 ? bearing(before, junction) : incoming
                let planned = bearing(junction, after)
                if straight {
                    guard (distances.last ?? 0) >= ahead + 8,
                          distance(junction, after) >= 5,
                          abs(delta(approach, planned)) >= 30 else { continue }
                    // Confirm the route actually approaches this OSM junction via
                    // an incident edge, rather than passing on a nearby bridge.
                    let connectedApproach = (neighbors[id] ?? []).contains { neighbor in
                        guard let previous = nodes[neighbor], distance(junction, previous) > 0.3 else { return false }
                        return abs(delta(bearing(junction, previous), approach + 180)) <= 40
                    }
                    guard connectedApproach else { continue }
                }
                for edge in outgoing[id] ?? [] {
                    guard let end = nodes[edge.to], distance(junction, end) > 0.3 else { continue }
                    let edgeHeading = bearing(junction, end)
                    let change = delta(straight ? approach : incoming, edgeHeading)
                    if straight {
                        guard abs(change) <= 35, abs(delta(planned, edgeHeading)) >= 25 else { continue }
                    } else {
                        guard side * change > 0, abs(change) >= 30, abs(change) <= 135 else { continue }
                    }
                    let error = straight ? abs(change) : abs(abs(change) - 90)
                    if let existing = best, ahead > existing.distance + 2 ||
                        (abs(ahead - existing.distance) <= 2 && error >= existing.error) { continue }
                    best = (ahead, id, edge, incoming, error)
                }
            }
            along += length
            if along > maximumAhead { break }
        }
        guard let best, let junction = nodes[best.id], let first = nodes[best.edge.to] else { return nil }
        var path = [junction, first]
        var visited: Set<Int64> = [best.id, best.edge.to]
        var current = best.edge.to
        var activeWay = best.edge.way
        var heading = bearing(junction, first)
        var traveled = distance(junction, first)
        while traveled < branchLength && path.count < 150 {
            guard let last = path.last else { break }
            let options = (outgoing[current] ?? []).compactMap { edge -> (Edge, CLLocationCoordinate2D, Double)? in
                guard !visited.contains(edge.to), let p = nodes[edge.to] else { return nil }
                let turn = abs(delta(heading, bearing(last, p)))
                guard turn <= 65 else { return nil }
                return (edge, p, turn + (edge.way == activeWay ? 0 : 15))
            }
            guard let next = options.min(by: { $0.2 < $1.2 }) else { break }
            let segment = distance(last, next.1)
            if segment < 0.2 { break }
            heading = bearing(last, next.1)
            traveled += segment
            current = next.0.to
            activeWay = next.0.way
            visited.insert(current)
            path.append(next.1)
        }
        guard traveled >= 15 else { return nil }
        return Branch(junction: junction, distanceAhead: best.distance, coordinates: path)
    }
}
