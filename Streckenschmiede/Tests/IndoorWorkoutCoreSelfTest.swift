import Foundation

private func workoutExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Indoor workout test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum IndoorWorkoutCoreSelfTest {
    static func main() {
        testBuiltInPlansAndTargets()
        testRunPauseResumeAndSkip()
        testLargeTickAndCompletion()
        testClosedValidation()
        print("Indoor workout core self-test passed")
    }

    private static func testBuiltInPlansAndTargets() {
        workoutExpect(IndoorWorkoutPlan.builtIn.count == 3, "three built-in plans")
        workoutExpect(IndoorWorkoutPlan.builtIn.allSatisfy(\.isValid), "all built-in plans valid")
        workoutExpect(Set(IndoorWorkoutPlan.builtIn.map(\.id)).count == 3, "stable unique plan ids")
        let step = IndoorWorkoutStep(name: "ERG", durationSeconds: 60, ftpPercent: 88)
        workoutExpect(step.targetPowerWatts(ftpWatts: 250) == 220, "FTP target scaling")
        workoutExpect(step.targetPowerWatts(ftpWatts: 0) == nil, "invalid FTP rejected")
    }

    private static func testRunPauseResumeAndSkip() {
        let plan = testPlan()
        let start = Date(timeIntervalSince1970: 1_000)
        var session = IndoorWorkoutSession(plan: plan)
        workoutExpect(session.snapshot(at: start).phase == .idle, "initially idle")
        session.start(at: start)
        var snapshot = session.snapshot(at: start.addingTimeInterval(30))
        workoutExpect(snapshot.phase == .running, "running after start")
        workoutExpect(snapshot.stepIndex == 0, "first step")
        workoutExpect(snapshot.stepElapsedSeconds == 30, "elapsed advances")
        workoutExpect(snapshot.stepRemainingSeconds == 30, "remaining countdown")

        session.pause(at: start.addingTimeInterval(30))
        snapshot = session.snapshot(at: start.addingTimeInterval(300))
        workoutExpect(snapshot.phase == .paused, "paused state")
        workoutExpect(snapshot.stepElapsedSeconds == 30, "pause freezes elapsed time")
        session.resume(at: start.addingTimeInterval(300))
        _ = session.advance(to: start.addingTimeInterval(320))
        snapshot = session.snapshot(at: start.addingTimeInterval(320))
        workoutExpect(snapshot.stepElapsedSeconds == 50, "resume continues accumulated time")

        session.skip(at: start.addingTimeInterval(320))
        snapshot = session.snapshot(at: start.addingTimeInterval(320))
        workoutExpect(snapshot.stepIndex == 1, "skip selects next step")
        workoutExpect(snapshot.stepElapsedSeconds == 0, "skip resets step timer")
        workoutExpect(session.currentStep?.targetPowerWatts(ftpWatts: 200) == 180, "new ERG target")
    }

    private static func testLargeTickAndCompletion() {
        let plan = testPlan()
        let start = Date(timeIntervalSince1970: 2_000)
        var session = IndoorWorkoutSession(plan: plan)
        session.start(at: start)
        let changed = session.advance(to: start.addingTimeInterval(75))
        var snapshot = session.snapshot(at: start.addingTimeInterval(75))
        workoutExpect(changed, "step transition reported")
        workoutExpect(snapshot.stepIndex == 1, "large tick crosses first step")
        workoutExpect(snapshot.stepElapsedSeconds == 15, "overflow time preserved")
        workoutExpect(snapshot.completedSeconds == 75, "total progress includes overflow")

        workoutExpect(session.advance(to: start.addingTimeInterval(181)), "completion transition reported")
        snapshot = session.snapshot(at: start.addingTimeInterval(181))
        workoutExpect(snapshot.phase == .finished, "workout finishes")
        workoutExpect(snapshot.completedSeconds == plan.durationSeconds, "finished progress exact")
        workoutExpect(snapshot.stepRemainingSeconds == 0, "no remaining time after finish")
        workoutExpect(session.currentStep == nil, "no current step after finish")
    }

    private static func testClosedValidation() {
        let invalidDuration = IndoorWorkoutStep(name: "Zu kurz", durationSeconds: 1)
        workoutExpect(!invalidDuration.isValid, "short step rejected")
        let invalidTarget = IndoorWorkoutStep(name: "Zu hart", durationSeconds: 60, ftpPercent: 500)
        workoutExpect(!invalidTarget.isValid, "unsafe FTP percent rejected")
        let empty = IndoorWorkoutPlan(name: "Leer", detail: "", steps: [])
        workoutExpect(!empty.isValid, "empty plan rejected")
        var invalidSession = IndoorWorkoutSession(plan: empty)
        invalidSession.start(at: Date())
        workoutExpect(invalidSession.snapshot(at: Date()).phase == .idle, "invalid plan cannot start")

        let start = Date(timeIntervalSince1970: 3_000)
        var session = IndoorWorkoutSession(plan: testPlan())
        session.start(at: start)
        workoutExpect(
            session.snapshot(at: start.addingTimeInterval(-100)).stepElapsedSeconds == 0,
            "backward wall clock cannot create negative progress"
        )
        session.stop(at: start.addingTimeInterval(20))
        let stopped = session.snapshot(at: start.addingTimeInterval(100))
        workoutExpect(stopped.phase == .stopped, "manual stop remains distinct from completion")
        workoutExpect(stopped.completedSeconds == 20, "manual stop preserves partial progress")
    }

    private static func testPlan() -> IndoorWorkoutPlan {
        IndoorWorkoutPlan(
            id: UUID(uuidString: "DEADBEEF-0000-4000-8000-000000000001")!,
            name: "Test",
            detail: "Deterministisch",
            steps: [
                IndoorWorkoutStep(
                    id: UUID(uuidString: "DEADBEEF-0000-4000-8000-000000000002")!,
                    name: "Warm-up",
                    durationSeconds: 60,
                    ftpPercent: 50
                ),
                IndoorWorkoutStep(
                    id: UUID(uuidString: "DEADBEEF-0000-4000-8000-000000000003")!,
                    name: "Arbeit",
                    durationSeconds: 120,
                    ftpPercent: 90,
                    cadenceRpm: 95
                )
            ]
        )
    }
}
