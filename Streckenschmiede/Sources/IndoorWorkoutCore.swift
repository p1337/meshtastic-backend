import Foundation

struct IndoorWorkoutStep: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var durationSeconds: Int
    var ftpPercent: Int?
    var cadenceRpm: Int?
    var heartRateBpm: Int?

    init(
        id: UUID = UUID(),
        name: String,
        durationSeconds: Int,
        ftpPercent: Int? = nil,
        cadenceRpm: Int? = nil,
        heartRateBpm: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.durationSeconds = durationSeconds
        self.ftpPercent = ftpPercent
        self.cadenceRpm = cadenceRpm
        self.heartRateBpm = heartRateBpm
    }

    func targetPowerWatts(ftpWatts: Int) -> Int? {
        guard let ftpPercent, (50...600).contains(ftpWatts) else { return nil }
        return Int((Double(ftpWatts) * Double(ftpPercent) / 100).rounded())
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && name.count <= 80
            && (10...7_200).contains(durationSeconds)
            && (ftpPercent.map { (25...200).contains($0) } ?? true)
            && (cadenceRpm.map { (30...180).contains($0) } ?? true)
            && (heartRateBpm.map { (40...240).contains($0) } ?? true)
    }
}

struct IndoorWorkoutPlan: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var detail: String
    var steps: [IndoorWorkoutStep]

    init(id: UUID = UUID(), name: String, detail: String, steps: [IndoorWorkoutStep]) {
        self.id = id
        self.name = name
        self.detail = detail
        self.steps = steps
    }

    var durationSeconds: Int { steps.reduce(0) { $0 + $1.durationSeconds } }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && name.count <= 100
            && detail.count <= 500
            && !steps.isEmpty
            && steps.count <= 100
            && Set(steps.map(\.id)).count == steps.count
            && durationSeconds <= 6 * 3_600
            && steps.allSatisfy(\.isValid)
    }

    static let builtIn: [IndoorWorkoutPlan] = [
        IndoorWorkoutPlan(
            id: UUID(uuidString: "C5474B12-5091-4C7F-81D6-F7C65EB813A1")!,
            name: "Grundlage 45",
            detail: "Ruhige Ausdauer mit gleichmäßiger Trittfrequenz",
            steps: [
                .init(name: "Einrollen", durationSeconds: 5 * 60, ftpPercent: 50, cadenceRpm: 85),
                .init(name: "Grundlage", durationSeconds: 35 * 60, ftpPercent: 70, cadenceRpm: 90),
                .init(name: "Ausrollen", durationSeconds: 5 * 60, ftpPercent: 45, cadenceRpm: 80)
            ]
        ),
        IndoorWorkoutPlan(
            id: UUID(uuidString: "118F4BAE-A474-4EDF-B394-A4EF69A1C5C7")!,
            name: "Sweet Spot 3 × 8",
            detail: "Drei kontrollierte Belastungen knapp unter FTP",
            steps: [
                .init(name: "Einrollen", durationSeconds: 5 * 60, ftpPercent: 50, cadenceRpm: 85),
                .init(name: "Sweet Spot 1", durationSeconds: 8 * 60, ftpPercent: 88, cadenceRpm: 90),
                .init(name: "Locker 1", durationSeconds: 2 * 60, ftpPercent: 50, cadenceRpm: 85),
                .init(name: "Sweet Spot 2", durationSeconds: 8 * 60, ftpPercent: 88, cadenceRpm: 90),
                .init(name: "Locker 2", durationSeconds: 2 * 60, ftpPercent: 50, cadenceRpm: 85),
                .init(name: "Sweet Spot 3", durationSeconds: 8 * 60, ftpPercent: 88, cadenceRpm: 90),
                .init(name: "Ausrollen", durationSeconds: 5 * 60, ftpPercent: 45, cadenceRpm: 80)
            ]
        ),
        IndoorWorkoutPlan(
            id: UUID(uuidString: "D5743C64-E7F2-4370-87F0-8FE44AE4BE8E")!,
            name: "VO₂max 4 × 4",
            detail: "Vier intensive Intervalle mit vollständiger Erholung",
            steps: [
                .init(name: "Einrollen", durationSeconds: 10 * 60, ftpPercent: 55, cadenceRpm: 85),
                .init(name: "VO₂ 1", durationSeconds: 4 * 60, ftpPercent: 110, cadenceRpm: 95),
                .init(name: "Erholung 1", durationSeconds: 3 * 60, ftpPercent: 50, cadenceRpm: 80),
                .init(name: "VO₂ 2", durationSeconds: 4 * 60, ftpPercent: 110, cadenceRpm: 95),
                .init(name: "Erholung 2", durationSeconds: 3 * 60, ftpPercent: 50, cadenceRpm: 80),
                .init(name: "VO₂ 3", durationSeconds: 4 * 60, ftpPercent: 110, cadenceRpm: 95),
                .init(name: "Erholung 3", durationSeconds: 3 * 60, ftpPercent: 50, cadenceRpm: 80),
                .init(name: "VO₂ 4", durationSeconds: 4 * 60, ftpPercent: 110, cadenceRpm: 95),
                .init(name: "Ausrollen", durationSeconds: 5 * 60, ftpPercent: 45, cadenceRpm: 80)
            ]
        )
    ]
}

enum IndoorWorkoutPhase: String, Codable, Equatable, Sendable {
    case idle
    case running
    case paused
    case stopped
    case finished
}

struct IndoorWorkoutSnapshot: Equatable, Sendable {
    let phase: IndoorWorkoutPhase
    let stepIndex: Int
    let stepElapsedSeconds: Int
    let stepRemainingSeconds: Int
    let completedSeconds: Int
    let totalSeconds: Int
}

struct IndoorWorkoutSession: Equatable, Sendable {
    let plan: IndoorWorkoutPlan
    private(set) var phase: IndoorWorkoutPhase = .idle
    private(set) var stepIndex = 0
    private var accumulatedStepSeconds = 0.0
    private var runningSince: Date?

    init(plan: IndoorWorkoutPlan) {
        self.plan = plan
    }

    var currentStep: IndoorWorkoutStep? {
        guard plan.steps.indices.contains(stepIndex), phase != .finished else { return nil }
        return plan.steps[stepIndex]
    }

    mutating func start(at date: Date) {
        guard plan.isValid, phase == .idle else { return }
        phase = .running
        stepIndex = 0
        accumulatedStepSeconds = 0
        runningSince = date
    }

    mutating func pause(at date: Date) {
        guard phase == .running else { return }
        accumulatedStepSeconds = elapsedInCurrentStep(at: date)
        runningSince = nil
        phase = .paused
    }

    mutating func resume(at date: Date) {
        guard phase == .paused else { return }
        runningSince = date
        phase = .running
    }

    mutating func skip(at date: Date) {
        guard phase == .running || phase == .paused else { return }
        moveToNextStep(at: date)
    }

    mutating func stop(at date: Date) {
        guard phase == .running || phase == .paused else { return }
        if phase == .running { accumulatedStepSeconds = elapsedInCurrentStep(at: date) }
        phase = .stopped
        runningSince = nil
    }

    @discardableResult
    mutating func advance(to date: Date) -> Bool {
        guard phase == .running else { return false }
        let previousIndex = stepIndex
        var elapsed = elapsedInCurrentStep(at: date)
        while let step = currentStep, elapsed >= Double(step.durationSeconds) {
            elapsed -= Double(step.durationSeconds)
            stepIndex += 1
            if stepIndex >= plan.steps.count {
                phase = .finished
                runningSince = nil
                accumulatedStepSeconds = 0
                return true
            }
        }
        if stepIndex != previousIndex {
            accumulatedStepSeconds = elapsed
            runningSince = date
            return true
        }
        return false
    }

    func snapshot(at date: Date) -> IndoorWorkoutSnapshot {
        let elapsed = phase == .finished
            ? 0
            : max(0, Int(elapsedInCurrentStep(at: date).rounded(.down)))
        let stepDuration = currentStep?.durationSeconds ?? 0
        let completedBefore = plan.steps.prefix(stepIndex).reduce(0) { $0 + $1.durationSeconds }
        let completed = phase == .finished
            ? plan.durationSeconds
            : min(plan.durationSeconds, completedBefore + min(elapsed, stepDuration))
        return IndoorWorkoutSnapshot(
            phase: phase,
            stepIndex: stepIndex,
            stepElapsedSeconds: min(elapsed, stepDuration),
            stepRemainingSeconds: max(0, stepDuration - elapsed),
            completedSeconds: completed,
            totalSeconds: plan.durationSeconds
        )
    }

    private func elapsedInCurrentStep(at date: Date) -> Double {
        guard phase == .running, let runningSince else { return accumulatedStepSeconds }
        return accumulatedStepSeconds + max(0, date.timeIntervalSince(runningSince))
    }

    private mutating func moveToNextStep(at date: Date) {
        stepIndex += 1
        accumulatedStepSeconds = 0
        if stepIndex >= plan.steps.count {
            phase = .finished
            runningSince = nil
        } else if phase == .running {
            runningSince = date
        }
    }
}
