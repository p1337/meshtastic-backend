import Foundation

private func planStoreExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Indoor workout store test failed: \(message)\n".utf8))
        exit(1)
    }
}

private func makePlan(id: UUID = UUID(), name: String = "Eigenes Training") -> IndoorWorkoutPlan {
    IndoorWorkoutPlan(
        id: id,
        name: name,
        detail: "Lokal gespeichert",
        steps: [
            IndoorWorkoutStep(name: "Einrollen", durationSeconds: 300, ftpPercent: 50),
            IndoorWorkoutStep(name: "Belastung", durationSeconds: 600, ftpPercent: 90, cadenceRpm: 90)
        ]
    )
}

@main
enum IndoorWorkoutPlanStoreSelfTest {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("indoor-plan-store-\(UUID().uuidString)", isDirectory: true)
        let storeURL = root.appendingPathComponent("plans.json")
        defer { try? FileManager.default.removeItem(at: root) }

        let empty = try IndoorWorkoutPlanStore.load(from: storeURL)
        planStoreExpect(empty.plans.isEmpty, "missing store must load as an empty library")

        let planID = UUID()
        var library = CustomIndoorWorkoutLibrary()
        try library.upsert(makePlan(id: planID))
        try IndoorWorkoutPlanStore.save(library, to: storeURL)
        let restored = try IndoorWorkoutPlanStore.load(from: storeURL)
        planStoreExpect(restored == library, "atomic roundtrip must preserve custom plans")

        var edited = restored
        try edited.upsert(makePlan(id: planID, name: "Bearbeitet"))
        planStoreExpect(edited.plans.count == 1, "editing must not duplicate a plan")
        planStoreExpect(edited.plans.first?.name == "Bearbeitet", "editing must replace the plan")

        let copy = IndoorWorkoutPlanStore.duplicate(edited.plans[0])
        planStoreExpect(copy.id != edited.plans[0].id, "duplicate requires a new plan ID")
        planStoreExpect(
            Set(copy.steps.map(\.id)).isDisjoint(with: Set(edited.plans[0].steps.map(\.id))),
            "duplicate requires new step IDs"
        )
        try edited.upsert(copy)
        planStoreExpect(edited.plans.count == 2, "duplicate must be independently stored")
        edited.delete(planID)
        planStoreExpect(edited.plans.count == 1, "delete must remove only the selected plan")

        var invalid = makePlan()
        let duplicateStepID = UUID()
        invalid.steps = [
            IndoorWorkoutStep(id: duplicateStepID, name: "A", durationSeconds: 60),
            IndoorWorkoutStep(id: duplicateStepID, name: "B", durationSeconds: 60)
        ]
        planStoreExpect(!invalid.isValid, "duplicate step IDs must be invalid")
        do {
            try edited.upsert(invalid)
            planStoreExpect(false, "invalid plan must be rejected")
        } catch {
            planStoreExpect(true, "invalid plan rejected")
        }

        do {
            var collision = CustomIndoorWorkoutLibrary()
            try collision.upsert(makePlan(id: IndoorWorkoutPlan.builtIn[0].id))
            planStoreExpect(false, "built-in IDs must not be overwritten")
        } catch {
            planStoreExpect(true, "built-in ID collision rejected")
        }

        let tooMany = CustomIndoorWorkoutLibrary(
            plans: (0...IndoorWorkoutPlanStore.maximumPlans).map { makePlan(name: "Plan \($0)") }
        )
        planStoreExpect(!tooMany.isValid, "plan count must be bounded")

        try Data("not-json".utf8).write(to: storeURL, options: .atomic)
        do {
            _ = try IndoorWorkoutPlanStore.load(from: storeURL)
            planStoreExpect(false, "corrupt store must be rejected")
        } catch {
            planStoreExpect(true, "corrupt store rejected")
        }

        print("Indoor workout plan store self-test passed")
    }
}
