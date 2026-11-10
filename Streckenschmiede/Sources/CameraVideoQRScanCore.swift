import Foundation

enum CameraVideoScanPlanError: Error, Equatable {
    case invalidDuration
    case invalidConfiguration
}

struct CameraVideoScanPlan: Equatable {
    let timestamps: [Double]

    static func make(
        durationSeconds: Double,
        edgeWindowSeconds: Double = 15,
        edgeStepSeconds: Double = 0.5,
        preferredInteriorStepSeconds: Double = 5,
        maximumFrameCount: Int = 240
    ) throws -> CameraVideoScanPlan {
        guard durationSeconds.isFinite, durationSeconds > 0, durationSeconds <= 48 * 60 * 60 else {
            throw CameraVideoScanPlanError.invalidDuration
        }
        guard edgeWindowSeconds.isFinite, edgeWindowSeconds > 0,
              edgeStepSeconds.isFinite, edgeStepSeconds > 0,
              preferredInteriorStepSeconds.isFinite, preferredInteriorStepSeconds > 0,
              maximumFrameCount >= 4 else {
            throw CameraVideoScanPlanError.invalidConfiguration
        }

        let lastTimestamp = max(0, durationSeconds - 0.001)
        var samples = Set<Double>()
        func insert(_ value: Double) {
            let bounded = min(lastTimestamp, max(0, value))
            samples.insert((bounded * 1_000).rounded() / 1_000)
        }

        var cursor = 0.0
        let leadingEnd = min(lastTimestamp, edgeWindowSeconds)
        while cursor <= leadingEnd {
            insert(cursor)
            cursor += edgeStepSeconds
        }
        insert(leadingEnd)

        let trailingStart = max(0, lastTimestamp - edgeWindowSeconds)
        cursor = trailingStart
        while cursor <= lastTimestamp {
            insert(cursor)
            cursor += edgeStepSeconds
        }
        insert(lastTimestamp)

        if samples.count < maximumFrameCount, trailingStart > leadingEnd {
            let available = maximumFrameCount - samples.count
            let interiorSpan = trailingStart - leadingEnd
            let boundedStep = max(
                preferredInteriorStepSeconds,
                interiorSpan / Double(max(1, available))
            )
            cursor = leadingEnd + boundedStep
            while cursor < trailingStart, samples.count < maximumFrameCount {
                insert(cursor)
                cursor += boundedStep
            }
        }

        let ordered = samples.sorted()
        if ordered.count <= maximumFrameCount {
            return CameraVideoScanPlan(timestamps: ordered)
        }

        // Extremely small steps can overfill the edge windows. Preserve both
        // endpoints and spread the bounded sample count uniformly.
        let stride = Double(ordered.count - 1) / Double(maximumFrameCount - 1)
        var reduced: [Double] = []
        for index in 0..<maximumFrameCount {
            reduced.append(ordered[Int((Double(index) * stride).rounded())])
        }
        return CameraVideoScanPlan(timestamps: Array(Set(reduced)).sorted())
    }
}

struct CameraVideoQRDetection: Equatable {
    let payload: CameraSyncPayload
    let videoPTSSeconds: Double
}

struct CameraVideoQRRideResult: Equatable {
    let rideID: UUID
    let anchors: [CameraSyncAnchor]
    let alignment: CameraSyncAlignmentResult?
}

struct CameraVideoQRScanResult: Equatable {
    let scannedFrameCount: Int
    let ignoredQRCodeCount: Int
    let rides: [CameraVideoQRRideResult]

    var anchorCount: Int {
        rides.reduce(0) { $0 + $1.anchors.count }
    }

    var primaryRide: CameraVideoQRRideResult? {
        rides.max { lhs, rhs in
            if lhs.anchors.count == rhs.anchors.count {
                return (lhs.anchors.first?.videoPTSSeconds ?? .greatestFiniteMagnitude) >
                    (rhs.anchors.first?.videoPTSSeconds ?? .greatestFiniteMagnitude)
            }
            return lhs.anchors.count < rhs.anchors.count
        }
    }

    static func make(
        detections: [CameraVideoQRDetection],
        scannedFrameCount: Int,
        ignoredQRCodeCount: Int
    ) -> CameraVideoQRScanResult {
        struct DetectionKey: Hashable {
            let rideID: String
            let sequence: Int
            let event: String
        }

        var earliest: [DetectionKey: CameraVideoQRDetection] = [:]
        for detection in detections where detection.videoPTSSeconds.isFinite && detection.videoPTSSeconds >= 0 {
            let key = DetectionKey(
                rideID: detection.payload.rideID,
                sequence: detection.payload.sequence,
                event: detection.payload.event.rawValue
            )
            if let current = earliest[key], current.videoPTSSeconds <= detection.videoPTSSeconds {
                continue
            }
            earliest[key] = detection
        }

        let grouped = Dictionary(grouping: earliest.values) { $0.payload.rideID }
        let rides = grouped.compactMap { rideIDText, values -> CameraVideoQRRideResult? in
            guard let rideID = UUID(uuidString: rideIDText) else { return nil }
            let anchors = values.compactMap { try? CameraSyncAnchor(
                payload: $0.payload,
                videoPTSSeconds: $0.videoPTSSeconds
            ) }.sorted { $0.videoPTSSeconds < $1.videoPTSSeconds }
            guard !anchors.isEmpty else { return nil }
            let alignment = anchors.count >= 2 ? try? CameraSyncAlignment.fit(anchors: anchors) : nil
            return CameraVideoQRRideResult(
                rideID: rideID,
                anchors: anchors,
                alignment: alignment
            )
        }.sorted {
            ($0.anchors.first?.videoPTSSeconds ?? .greatestFiniteMagnitude) <
                ($1.anchors.first?.videoPTSSeconds ?? .greatestFiniteMagnitude)
        }

        return CameraVideoQRScanResult(
            scannedFrameCount: max(0, scannedFrameCount),
            ignoredQRCodeCount: max(0, ignoredQRCodeCount),
            rides: rides
        )
    }
}
