import Foundation

actor ValhallaRequestGate {
    static let shared = ValhallaRequestGate()

    private struct CachedResponse {
        let createdAt: Date
        let data: Data
    }

    private var lastRequestAt: Date?
    private var cache: [String: CachedResponse] = [:]
    private let minimumRequestInterval: TimeInterval = 1.1
    private let cacheLifetime: TimeInterval = 60 * 60
    private let maximumCacheEntries = 64

    func cachedData(for key: String, now: Date = Date()) -> Data? {
        guard let entry = cache[key], now.timeIntervalSince(entry.createdAt) <= cacheLifetime else {
            cache.removeValue(forKey: key)
            return nil
        }
        return entry.data
    }

    func waitForRequestSlot(now: Date = Date()) async throws {
        let earliest = lastRequestAt?.addingTimeInterval(minimumRequestInterval) ?? now
        let scheduledAt = max(now, earliest)
        // Reserve the slot before suspending. Actor methods are reentrant at
        // `await`; without this reservation concurrent route requests could
        // wake together and defeat the public-service throttle.
        lastRequestAt = scheduledAt
        let delay = scheduledAt.timeIntervalSince(now)
        if delay > 0 {
            try await Task.sleep(
                nanoseconds: UInt64((delay * 1_000_000_000).rounded(.up))
            )
        }
    }

    func store(_ data: Data, for key: String, now: Date = Date()) {
        if cache.count >= maximumCacheEntries,
           let oldest = cache.min(by: { $0.value.createdAt < $1.value.createdAt })?.key {
            cache.removeValue(forKey: oldest)
        }
        cache[key] = CachedResponse(createdAt: now, data: data)
    }
}

struct ValhallaRouteProvider {
    private let endpoint: URL
    private let session: URLSession

    init(endpointString: String, session: URLSession = .shared) throws {
        endpoint = try ValhallaEndpointPolicy.routeURL(from: endpointString)
        self.session = session
    }

    func routes(
        stops: [RoutePoint],
        destinationName: String,
        profile: BicycleRoutingProfile,
        bikeKind: BikeKind?,
        alternateCount: Int
    ) async throws -> [RideRoutePlan] {
        let body = try ValhallaRouteCodec.requestData(
            stops: stops,
            profile: profile,
            bikeKind: bikeKind,
            alternateCount: alternateCount
        )
        let cacheKey = endpoint.absoluteString + "\n" + (String(data: body, encoding: .utf8) ?? "")
        if let cached = await ValhallaRequestGate.shared.cachedData(for: cacheKey) {
            return try ValhallaRouteCodec.decodeRoutes(
                cached,
                destinationName: destinationName,
                profile: profile,
                stops: stops
            )
        }

        try await ValhallaRequestGate.shared.waitForRequestSlot()
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("streckenschmiede-ios", forHTTPHeaderField: "X-Client-Id")
        request.setValue("Streckenschmiede-iOS/2", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ValhallaEndpointPolicy.routingError("Der Routingserver lieferte keine HTTP-Antwort.", code: 20)
        }
        guard data.count <= ValhallaRouteCodec.maximumResponseBytes else {
            throw ValhallaEndpointPolicy.routingError("Die Routingantwort ist zu groß.", code: 21)
        }
        guard (200...299).contains(http.statusCode) else {
            if let message = serviceErrorMessage(data) {
                throw ValhallaEndpointPolicy.routingError(message, code: http.statusCode)
            }
            throw ValhallaEndpointPolicy.routingError(
                "Der Routingserver antwortete mit HTTP \(http.statusCode).",
                code: http.statusCode
            )
        }
        let plans = try ValhallaRouteCodec.decodeRoutes(
            data,
            destinationName: destinationName,
            profile: profile,
            stops: stops
        )
        await ValhallaRequestGate.shared.store(data, for: cacheKey)
        return plans
    }

    private func serviceErrorMessage(_ data: Data) -> String? {
        guard data.count <= 64 * 1_024,
              let decoded = try? JSONSerialization.jsonObject(with: data),
              let object = decoded as? [String: Any] else {
            return nil
        }
        return (object["error"] as? String)
            ?? (object["status_message"] as? String)
    }
}
