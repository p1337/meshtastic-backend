import Foundation

struct CustomIndoorWorkoutLibrary: Codable, Equatable, Sendable {
    private(set) var plans: [IndoorWorkoutPlan]

    init(plans: [IndoorWorkoutPlan] = []) {
        self.plans = plans
    }

    var isValid: Bool {
        plans.count <= IndoorWorkoutPlanStore.maximumPlans
            && plans.allSatisfy(\.isValid)
            && Set(plans.map(\.id)).count == plans.count
            && Set(plans.map(\.id)).isDisjoint(with: IndoorWorkoutPlanStore.builtInIDs)
    }

    mutating func upsert(_ plan: IndoorWorkoutPlan) throws {
        guard plan.isValid else {
            throw IndoorWorkoutPlanStore.storeError("Ungültiger Trainingsplan")
        }
        guard !IndoorWorkoutPlanStore.builtInIDs.contains(plan.id) else {
            throw IndoorWorkoutPlanStore.storeError("Eine integrierte Vorlage kann nicht überschrieben werden")
        }
        if let index = plans.firstIndex(where: { $0.id == plan.id }) {
            plans[index] = plan
        } else {
            guard plans.count < IndoorWorkoutPlanStore.maximumPlans else {
                throw IndoorWorkoutPlanStore.storeError(
                    "Maximal \(IndoorWorkoutPlanStore.maximumPlans) eigene Trainingspläne"
                )
            }
            plans.append(plan)
        }
        plans.sort {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    mutating func delete(_ id: UUID) {
        plans.removeAll { $0.id == id }
    }
}

private struct StoredIndoorWorkoutEnvelope: Codable {
    let schemaVersion: Int
    let library: CustomIndoorWorkoutLibrary
}

enum IndoorWorkoutPlanStore {
    static let maximumPlans = 50
    static let builtInIDs = Set(IndoorWorkoutPlan.builtIn.map(\.id))
    private static let schemaVersion = 1
    private static let maximumFileBytes = 1_024 * 1_024

    static func load(from url: URL = defaultURL()) throws -> CustomIndoorWorkoutLibrary {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return CustomIndoorWorkoutLibrary()
        }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true,
              let size = values.fileSize,
              size > 0,
              size <= maximumFileBytes else {
            throw storeError("Ungültige oder zu große Trainingsplandatei")
        }
        let envelope = try JSONDecoder().decode(
            StoredIndoorWorkoutEnvelope.self,
            from: Data(contentsOf: url, options: [.mappedIfSafe])
        )
        guard envelope.schemaVersion == schemaVersion, envelope.library.isValid else {
            throw storeError("Ungültige Trainingsplanbibliothek")
        }
        return envelope.library
    }

    static func save(
        _ library: CustomIndoorWorkoutLibrary,
        to url: URL = defaultURL()
    ) throws {
        guard library.isValid else {
            throw storeError("Ungültige Trainingsplanbibliothek")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(
            StoredIndoorWorkoutEnvelope(schemaVersion: schemaVersion, library: library)
        )
        guard data.count <= maximumFileBytes else {
            throw storeError("Trainingspläne sind zu groß zum sicheren Speichern")
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
    }

    static func duplicate(_ plan: IndoorWorkoutPlan) -> IndoorWorkoutPlan {
        IndoorWorkoutPlan(
            name: "\(plan.name) Kopie",
            detail: plan.detail,
            steps: plan.steps.map {
                IndoorWorkoutStep(
                    name: $0.name,
                    durationSeconds: $0.durationSeconds,
                    ftpPercent: $0.ftpPercent,
                    cadenceRpm: $0.cadenceRpm,
                    heartRateBpm: $0.heartRateBpm
                )
            }
        )
    }

    static func defaultURL() -> URL {
        let root = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return root
            .appendingPathComponent("Streckenschmiede", isDirectory: true)
            .appendingPathComponent("indoor-workout-plans-v1.json", isDirectory: false)
    }

    static func storeError(_ message: String) -> NSError {
        NSError(
            domain: "Streckenschmiede.IndoorWorkoutPlanStore",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}
