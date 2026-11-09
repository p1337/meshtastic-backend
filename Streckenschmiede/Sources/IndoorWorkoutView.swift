import Combine
import Foundation
import SwiftUI

struct IndoorWorkoutSessionView: View {
    let plan: IndoorWorkoutPlan
    @ObservedObject var sensors: SensorHub
    @AppStorage("cyclingFTPWatts") private var ftpWatts = 200
    @State private var session: IndoorWorkoutSession
    @State private var now = Date()
    @State private var appliedStepIndex: Int?
    @State private var showingStopConfirmation = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(plan: IndoorWorkoutPlan, sensors: SensorHub) {
        self.plan = plan
        self.sensors = sensors
        _session = State(initialValue: IndoorWorkoutSession(plan: plan))
    }

    var body: some View {
        let snapshot = session.snapshot(at: now)
        Form {
            Section {
                VStack(spacing: 10) {
                    Text(
                        snapshot.phase == .finished || snapshot.phase == .stopped
                            ? completionTitle
                            : (session.currentStep?.name ?? completionTitle)
                    )
                        .font(.title2.bold())
                    Text(duration(snapshot.stepRemainingSeconds))
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                    ProgressView(
                        value: Double(snapshot.completedSeconds),
                        total: Double(max(1, snapshot.totalSeconds))
                    )
                    Text("Schritt \(min(snapshot.stepIndex + 1, plan.steps.count)) von \(plan.steps.count) · Gesamt \(duration(snapshot.totalSeconds))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            if let step = session.currentStep {
                Section("Ziele") {
                    if let percent = step.ftpPercent,
                       let power = step.targetPowerWatts(ftpWatts: ftpWatts) {
                        targetRow("ERG-Leistung", value: "\(power) W", detail: "\(percent) % FTP")
                    }
                    if let cadence = step.cadenceRpm {
                        targetRow("Trittfrequenz", value: "\(cadence) rpm", detail: nil)
                    }
                    if let heartRate = step.heartRateBpm {
                        targetRow("Herzfrequenz", value: "\(heartRate) bpm", detail: nil)
                    }
                    if step.ftpPercent == nil, step.cadenceRpm == nil, step.heartRateBpm == nil {
                        Text("Frei fahren")
                    }
                    Text(trainerTransferStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Steuerung") {
                Stepper("FTP: \(ftpWatts) W", value: $ftpWatts, in: 50...600, step: 5)
                    .disabled(snapshot.phase == .running)
                controls(for: snapshot.phase)
            }

            Section("Ablauf") {
                ForEach(Array(plan.steps.enumerated()), id: \.element.id) { index, step in
                    HStack {
                        Image(systemName: stepIcon(index: index, current: snapshot.stepIndex, phase: snapshot.phase))
                            .foregroundStyle(index == snapshot.stepIndex && snapshot.phase != .finished ? .orange : .secondary)
                        VStack(alignment: .leading) {
                            Text(step.name)
                            Text(stepSummary(step))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(duration(step.durationSeconds))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(plan.name)
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(timer) { date in
            now = date
            let changed = session.advance(to: date)
            if changed { appliedStepIndex = nil }
            applyTargetIfPossible()
            if session.phase == .finished { pauseTrainerAfterCompletion() }
        }
        .onChange(of: ftpWatts) { _, _ in
            appliedStepIndex = nil
            applyTargetIfPossible()
        }
        .confirmationDialog("Training wirklich beenden?", isPresented: $showingStopConfirmation) {
            Button("Training beenden", role: .destructive) { stopWorkout() }
            Button("Weiterfahren", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func controls(for phase: IndoorWorkoutPhase) -> some View {
        switch phase {
        case .idle:
            Button {
                now = Date()
                session.start(at: now)
                appliedStepIndex = nil
                applyTargetIfPossible()
            } label: {
                Label("Training starten", systemImage: "play.fill")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        case .running:
            HStack {
                workoutButton("Pause", icon: "pause.fill") { session.pause(at: Date()) }
                workoutButton("Weiter", icon: "forward.end.fill") {
                    session.skip(at: Date())
                    appliedStepIndex = nil
                    applyTargetIfPossible()
                }
                workoutButton("Stopp", icon: "stop.fill", destructive: true) {
                    showingStopConfirmation = true
                }
            }
        case .paused:
            HStack {
                workoutButton("Fortsetzen", icon: "play.fill") { session.resume(at: Date()) }
                workoutButton("Weiter", icon: "forward.end.fill") {
                    session.skip(at: Date())
                    appliedStepIndex = nil
                }
                workoutButton("Stopp", icon: "stop.fill", destructive: true) {
                    showingStopConfirmation = true
                }
            }
        case .stopped, .finished:
            Button {
                session = IndoorWorkoutSession(plan: plan)
                now = Date()
                session.start(at: now)
                appliedStepIndex = nil
                applyTargetIfPossible()
            } label: {
                Label("Training erneut starten", systemImage: "arrow.counterclockwise")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
        }
    }

    private func workoutButton(
        _ title: String,
        icon: String,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                Text(title).font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.bordered)
        .tint(destructive ? .red : .orange)
    }

    private func targetRow(_ title: String, value: String, detail: String?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let detail { Text(detail).foregroundStyle(.secondary) }
            Text(value).font(.headline.monospacedDigit())
        }
    }

    private var completionTitle: String {
        switch session.phase {
        case .finished: "Training abgeschlossen"
        case .stopped: "Training beendet"
        default: "Bereit"
        }
    }

    private var trainerTransferStatus: String {
        guard session.currentStep?.ftpPercent != nil else {
            return "Dieser Schritt verändert den Trainerwiderstand nicht."
        }
        guard sensors.trainerDeviceID != nil else {
            return "Ohne gewählten FTMS-Trainer dient die Leistung nur als Zielanzeige."
        }
        guard sensors.trainerCapabilities.power else {
            return "Der gewählte Trainer meldet keine ERG-Leistungssteuerung."
        }
        guard sensors.trainerHasControl else {
            return "FTMS-Steuerung zuerst im Indoor-Bereich anfordern."
        }
        return "ERG-Ziel wird beim Start und bei jedem Schrittwechsel sicher an den Trainer übertragen."
    }

    private func applyTargetIfPossible() {
        guard session.phase == .running,
              appliedStepIndex != session.stepIndex,
              let step = session.currentStep else { return }
        guard let requested = step.targetPowerWatts(ftpWatts: ftpWatts) else {
            appliedStepIndex = session.stepIndex
            return
        }
        guard sensors.trainerHasControl,
              sensors.trainerCapabilities.power,
              !sensors.trainerCommandInFlight,
              let range = sensors.trainerPowerRange else { return }
        let safe = min(max(Double(requested), range.minimum), range.maximum)
        sensors.setTrainerPower(Int(safe.rounded()))
        appliedStepIndex = session.stepIndex
    }

    private func pauseTrainerAfterCompletion() {
        guard sensors.trainerHasControl, sensors.trainerIsRunning,
              !sensors.trainerCommandInFlight else { return }
        sensors.pauseTrainer()
    }

    private func stopWorkout() {
        session.stop(at: Date())
        pauseTrainerAfterCompletion()
    }

    private func stepIcon(index: Int, current: Int, phase: IndoorWorkoutPhase) -> String {
        if phase == .finished || index < current { return "checkmark.circle.fill" }
        if phase == .stopped, index == current { return "stop.circle.fill" }
        if index == current { return phase == .paused ? "pause.circle.fill" : "play.circle.fill" }
        return "circle"
    }

    private func stepSummary(_ step: IndoorWorkoutStep) -> String {
        var targets: [String] = []
        if let percent = step.ftpPercent { targets.append("\(percent) % FTP") }
        if let cadence = step.cadenceRpm { targets.append("\(cadence) rpm") }
        if let heartRate = step.heartRateBpm { targets.append("\(heartRate) bpm") }
        return targets.isEmpty ? "Frei fahren" : targets.joined(separator: " · ")
    }

    private func duration(_ seconds: Int) -> String {
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remaining = seconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remaining)
            : String(format: "%02d:%02d", minutes, remaining)
    }
}
