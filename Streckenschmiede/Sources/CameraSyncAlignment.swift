import Foundation

enum CameraSyncAlignmentError: Error, Equatable {
    case tooFewAnchors
    case tooManyAnchors
    case invalidVideoTime
    case invalidRideTime
    case mixedRideIDs
    case duplicateVideoTime
    case nonMonotonicRideTime
    case insufficientTimeSpan
    case noConsensus
}

enum CameraSyncAlignmentQuality: Equatable {
    case exact
    case requiresManualReview
}

struct CameraSyncAnchor: Equatable {
    let rideID: UUID
    let sequence: Int
    let event: CameraSyncEvent
    let videoPTSSeconds: Double
    let rideElapsedMilliseconds: Int64

    init(
        rideID: UUID,
        sequence: Int,
        event: CameraSyncEvent,
        videoPTSSeconds: Double,
        rideElapsedMilliseconds: Int64
    ) {
        self.rideID = rideID
        self.sequence = sequence
        self.event = event
        self.videoPTSSeconds = videoPTSSeconds
        self.rideElapsedMilliseconds = rideElapsedMilliseconds
    }

    init(payload: CameraSyncPayload, videoPTSSeconds: Double) throws {
        try payload.validate()
        guard let rideID = UUID(uuidString: payload.rideID) else {
            throw CameraSyncAlignmentError.mixedRideIDs
        }
        self.init(
            rideID: rideID,
            sequence: payload.sequence,
            event: payload.event,
            videoPTSSeconds: videoPTSSeconds,
            rideElapsedMilliseconds: payload.rideElapsedMilliseconds
        )
    }
}

struct CameraSyncAlignmentConfiguration: Equatable {
    var maximumAnchorCount = 128
    var minimumVideoSpanSeconds = 1.0
    var inlierToleranceSeconds = 0.250
    var minimumInlierFraction = 0.60
    var manualReviewDriftPPM = 5_000.0
    var manualReviewRMSSeconds = 0.125
}

struct CameraSyncAnchorResidual: Equatable {
    let anchor: CameraSyncAnchor
    let residualSeconds: Double
    let isInlier: Bool
}

struct CameraSyncAlignmentResult: Equatable {
    /// `rideTimeSeconds = scale * videoPTSSeconds + offsetSeconds`
    let scale: Double
    let offsetSeconds: Double
    let driftPPM: Double
    let rmsResidualSeconds: Double
    let quality: CameraSyncAlignmentQuality
    let residuals: [CameraSyncAnchorResidual]

    var inlierCount: Int {
        residuals.lazy.filter(\.isInlier).count
    }

    var outlierCount: Int {
        residuals.count - inlierCount
    }

    func rideElapsedSeconds(atVideoPTS videoPTSSeconds: Double) -> Double? {
        guard videoPTSSeconds.isFinite else { return nil }
        return scale * videoPTSSeconds + offsetSeconds
    }

    func videoPTSSeconds(atRideElapsedMilliseconds rideElapsedMilliseconds: Int64) -> Double? {
        guard rideElapsedMilliseconds >= 0, scale.isFinite, scale > 0 else { return nil }
        return (Double(rideElapsedMilliseconds) / 1_000.0 - offsetSeconds) / scale
    }
}

struct CameraSyncAlignment {
    static func fit(
        anchors: [CameraSyncAnchor],
        configuration: CameraSyncAlignmentConfiguration = .init()
    ) throws -> CameraSyncAlignmentResult {
        guard anchors.count >= 2 else {
            throw CameraSyncAlignmentError.tooFewAnchors
        }
        guard anchors.count <= configuration.maximumAnchorCount else {
            throw CameraSyncAlignmentError.tooManyAnchors
        }
        guard configuration.minimumVideoSpanSeconds.isFinite,
              configuration.minimumVideoSpanSeconds > 0,
              configuration.inlierToleranceSeconds.isFinite,
              configuration.inlierToleranceSeconds > 0,
              configuration.minimumInlierFraction.isFinite,
              (0...1).contains(configuration.minimumInlierFraction),
              configuration.manualReviewDriftPPM.isFinite,
              configuration.manualReviewDriftPPM >= 0,
              configuration.manualReviewRMSSeconds.isFinite,
              configuration.manualReviewRMSSeconds >= 0 else {
            throw CameraSyncAlignmentError.noConsensus
        }

        let sorted = try validatedAndSorted(anchors)
        guard let first = sorted.first,
              let last = sorted.last,
              last.videoPTSSeconds - first.videoPTSSeconds >= configuration.minimumVideoSpanSeconds else {
            throw CameraSyncAlignmentError.insufficientTimeSpan
        }
        let requiredInliers = max(
            2,
            Int(ceil(Double(sorted.count) * configuration.minimumInlierFraction))
        )

        var best: Candidate?
        for lowerIndex in 0..<(sorted.count - 1) {
            for upperIndex in (lowerIndex + 1)..<sorted.count {
                let lower = sorted[lowerIndex]
                let upper = sorted[upperIndex]
                let videoDelta = upper.videoPTSSeconds - lower.videoPTSSeconds
                guard videoDelta >= configuration.minimumVideoSpanSeconds else { continue }

                let rideDelta = rideSeconds(upper) - rideSeconds(lower)
                guard rideDelta > 0 else { continue }
                let scale = rideDelta / videoDelta
                guard scale.isFinite, scale > 0 else { continue }
                let offset = rideSeconds(lower) - scale * lower.videoPTSSeconds
                let candidate = makeCandidate(
                    anchors: sorted,
                    scale: scale,
                    offset: offset,
                    tolerance: configuration.inlierToleranceSeconds
                )
                guard candidate.indices.count >= requiredInliers else { continue }
                if isBetter(candidate, than: best) {
                    best = candidate
                }
            }
        }

        guard var selected = best else {
            throw CameraSyncAlignmentError.noConsensus
        }

        if let refined = leastSquares(anchors: sorted, indices: selected.indices) {
            selected = makeCandidate(
                anchors: sorted,
                scale: refined.scale,
                offset: refined.offset,
                tolerance: configuration.inlierToleranceSeconds
            )
        }
        guard selected.indices.count >= requiredInliers,
              let finalFit = leastSquares(anchors: sorted, indices: selected.indices) else {
            throw CameraSyncAlignmentError.noConsensus
        }

        var finalCandidate = makeCandidate(
            anchors: sorted,
            scale: finalFit.scale,
            offset: finalFit.offset,
            tolerance: configuration.inlierToleranceSeconds
        )
        guard finalCandidate.indices.count >= requiredInliers else {
            throw CameraSyncAlignmentError.noConsensus
        }
        let completedFit = leastSquares(anchors: sorted, indices: finalCandidate.indices) ?? finalFit
        finalCandidate = makeCandidate(
            anchors: sorted,
            scale: completedFit.scale,
            offset: completedFit.offset,
            tolerance: configuration.inlierToleranceSeconds
        )
        guard finalCandidate.indices.count >= requiredInliers else {
            throw CameraSyncAlignmentError.noConsensus
        }

        let inliers = Set(finalCandidate.indices)
        let residuals = sorted.enumerated().map { index, anchor in
            CameraSyncAnchorResidual(
                anchor: anchor,
                residualSeconds: residual(
                    anchor: anchor,
                    scale: completedFit.scale,
                    offset: completedFit.offset
                ),
                isInlier: inliers.contains(index)
            )
        }
        let rms = sqrt(
            finalCandidate.indices.reduce(0.0) { total, index in
                let value = residuals[index].residualSeconds
                return total + value * value
            } / Double(finalCandidate.indices.count)
        )
        let driftPPM = (completedFit.scale - 1.0) * 1_000_000.0
        let quality: CameraSyncAlignmentQuality =
            abs(driftPPM) <= configuration.manualReviewDriftPPM &&
            rms <= configuration.manualReviewRMSSeconds
            ? .exact
            : .requiresManualReview

        return CameraSyncAlignmentResult(
            scale: completedFit.scale,
            offsetSeconds: completedFit.offset,
            driftPPM: driftPPM,
            rmsResidualSeconds: rms,
            quality: quality,
            residuals: residuals
        )
    }

    private struct Candidate {
        let scale: Double
        let offset: Double
        let indices: [Int]
        let squaredResidualSum: Double
    }

    private static func validatedAndSorted(
        _ anchors: [CameraSyncAnchor]
    ) throws -> [CameraSyncAnchor] {
        guard let expectedRideID = anchors.first?.rideID,
              anchors.allSatisfy({ $0.rideID == expectedRideID }) else {
            throw CameraSyncAlignmentError.mixedRideIDs
        }
        guard anchors.allSatisfy({ $0.videoPTSSeconds.isFinite && $0.videoPTSSeconds >= 0 }) else {
            throw CameraSyncAlignmentError.invalidVideoTime
        }
        guard anchors.allSatisfy({ $0.rideElapsedMilliseconds >= 0 }) else {
            throw CameraSyncAlignmentError.invalidRideTime
        }

        let sorted = anchors.sorted { lhs, rhs in
            if lhs.videoPTSSeconds == rhs.videoPTSSeconds {
                return lhs.sequence < rhs.sequence
            }
            return lhs.videoPTSSeconds < rhs.videoPTSSeconds
        }
        for index in 1..<sorted.count {
            if sorted[index].videoPTSSeconds == sorted[index - 1].videoPTSSeconds {
                throw CameraSyncAlignmentError.duplicateVideoTime
            }
            if sorted[index].rideElapsedMilliseconds <= sorted[index - 1].rideElapsedMilliseconds {
                throw CameraSyncAlignmentError.nonMonotonicRideTime
            }
        }
        guard let first = sorted.first,
              let last = sorted.last,
              last.videoPTSSeconds - first.videoPTSSeconds > 0 else {
            throw CameraSyncAlignmentError.insufficientTimeSpan
        }
        return sorted
    }

    private static func makeCandidate(
        anchors: [CameraSyncAnchor],
        scale: Double,
        offset: Double,
        tolerance: Double
    ) -> Candidate {
        var indices: [Int] = []
        var squaredResidualSum = 0.0
        for (index, anchor) in anchors.enumerated() {
            let value = residual(anchor: anchor, scale: scale, offset: offset)
            if abs(value) <= tolerance {
                indices.append(index)
                squaredResidualSum += value * value
            }
        }
        return Candidate(
            scale: scale,
            offset: offset,
            indices: indices,
            squaredResidualSum: squaredResidualSum
        )
    }

    private static func isBetter(_ candidate: Candidate, than current: Candidate?) -> Bool {
        guard let current else { return true }
        if candidate.indices.count != current.indices.count {
            return candidate.indices.count > current.indices.count
        }
        if candidate.squaredResidualSum != current.squaredResidualSum {
            return candidate.squaredResidualSum < current.squaredResidualSum
        }
        return abs(candidate.scale - 1.0) < abs(current.scale - 1.0)
    }

    private static func leastSquares(
        anchors: [CameraSyncAnchor],
        indices: [Int]
    ) -> (scale: Double, offset: Double)? {
        guard indices.count >= 2 else { return nil }
        let count = Double(indices.count)
        let meanVideo = indices.reduce(0.0) { $0 + anchors[$1].videoPTSSeconds } / count
        let meanRide = indices.reduce(0.0) { $0 + rideSeconds(anchors[$1]) } / count
        var covariance = 0.0
        var videoVariance = 0.0
        for index in indices {
            let videoDifference = anchors[index].videoPTSSeconds - meanVideo
            covariance += videoDifference * (rideSeconds(anchors[index]) - meanRide)
            videoVariance += videoDifference * videoDifference
        }
        guard videoVariance > 0 else { return nil }
        let scale = covariance / videoVariance
        let offset = meanRide - scale * meanVideo
        guard scale.isFinite, scale > 0, offset.isFinite else { return nil }
        return (scale, offset)
    }

    private static func residual(
        anchor: CameraSyncAnchor,
        scale: Double,
        offset: Double
    ) -> Double {
        rideSeconds(anchor) - (scale * anchor.videoPTSSeconds + offset)
    }

    private static func rideSeconds(_ anchor: CameraSyncAnchor) -> Double {
        Double(anchor.rideElapsedMilliseconds) / 1_000.0
    }
}
