import Combine
import Foundation
import SwiftUI

final class IndoorWorkoutPlanLibraryModel: ObservableObject {
    @Published private(set) var library: CustomIndoorWorkoutLibrary
    @Published var errorMessage: String?

    private let storeURL: URL

    init(storeURL: URL = IndoorWorkoutPlanStore.defaultURL()) {
        self.storeURL = storeURL
        do {
            library = try IndoorWorkoutPlanStore.load(from: storeURL)
        } catch {
            library = CustomIndoorWorkoutLibrary()
            errorMessage = "Eigene Trainingspläne konnten nicht geladen werden: \(error.localizedDescription)"
        }
    }

    @discardableResult
    func upsert(_ plan: IndoorWorkoutPlan) -> Bool {
        do {
            var candidate = library
            try candidate.upsert(plan)
            try IndoorWorkoutPlanStore.save(candidate, to: storeURL)
            library = candidate
            return true
        } catch {
            errorMessage = "Trainingsplan konnte nicht gespeichert werden: \(error.localizedDescription)"
            return false
        }
    }

    func delete(_ plan: IndoorWorkoutPlan) {
        do {
            var candidate = library
            candidate.delete(plan.id)
            try IndoorWorkoutPlanStore.save(candidate, to: storeURL)
            library = candidate
        } catch {
            errorMessage = "Trainingsplan konnte nicht gelöscht werden: \(error.localizedDescription)"
        }
    }
}

struct IndoorWorkoutPlanLibraryView: View {
    @ObservedObject var sensors: SensorHub
    @StateObject private var model = IndoorWorkoutPlanLibraryModel()
    @State private var editorPlan: IndoorWorkoutPlan?
    @State private var pendingDeletion: IndoorWorkoutPlan?

    var body: some View {
        List {
            Section("Vorlagen") {
                ForEach(IndoorWorkoutPlan.builtIn) { plan in
                    workoutRow(plan)
                        .contextMenu {
                            Button {
                                editorPlan = IndoorWorkoutPlanStore.duplicate(plan)
                            } label: {
                                Label("Als eigenen Plan kopieren", systemImage: "plus.square.on.square")
                            }
                        }
                }
            }

            Section("Meine Trainingspläne") {
                if model.library.plans.isEmpty {
                    Text("Noch kein eigener Plan. Über + neu anlegen oder eine Vorlage kopieren.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.library.plans) { plan in
                        workoutRow(plan)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    pendingDeletion = plan
                                } label: {
                                    Label("Löschen", systemImage: "trash")
                                }
                                Button {
                                    editorPlan = plan
                                } label: {
                                    Label("Bearbeiten", systemImage: "pencil")
                                }
                                .tint(.orange)
                            }
                            .contextMenu {
                                Button {
                                    editorPlan = plan
                                } label: {
                                    Label("Bearbeiten", systemImage: "pencil")
                                }
                                Button {
                                    editorPlan = IndoorWorkoutPlanStore.duplicate(plan)
                                } label: {
                                    Label("Duplizieren", systemImage: "plus.square.on.square")
                                }
                                Button(role: .destructive) {
                                    pendingDeletion = plan
                                } label: {
                                    Label("Löschen", systemImage: "trash")
                                }
                            }
                    }
                }
            }

            Section {
                Text("FTP wird lokal eingestellt. ERG-Ziele werden nur nach ausdrücklich angeforderter FTMS-Steuerung und innerhalb der Trainergrenzen gesendet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Trainingspläne")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    editorPlan = IndoorWorkoutPlan(
                        name: "Neues Training",
                        detail: "",
                        steps: [IndoorWorkoutStep(name: "Frei fahren", durationSeconds: 10 * 60)]
                    )
                } label: {
                    Label("Plan hinzufügen", systemImage: "plus")
                }
            }
        }
        .sheet(item: $editorPlan) { plan in
            NavigationStack {
                IndoorWorkoutPlanEditorView(plan: plan) { savedPlan in
                    guard model.upsert(savedPlan) else { return false }
                    editorPlan = nil
                    return true
                }
            }
        }
        .confirmationDialog(
            "Trainingsplan wirklich löschen?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let pendingDeletion {
                Button("\(pendingDeletion.name) löschen", role: .destructive) {
                    model.delete(pendingDeletion)
                    self.pendingDeletion = nil
                }
            }
            Button("Abbrechen", role: .cancel) { pendingDeletion = nil }
        }
        .alert(
            "Trainingspläne",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "Unbekannter Fehler")
        }
    }

    private func workoutRow(_ plan: IndoorWorkoutPlan) -> some View {
        NavigationLink {
            IndoorWorkoutSessionView(plan: plan, sensors: sensors)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(plan.name)
                    .font(.headline)
                Text("\(workoutDuration(plan.durationSeconds)) · \(plan.steps.count) Abschnitte")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !plan.detail.isEmpty {
                    Text(plan.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
    }
}

struct IndoorWorkoutPlanEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: IndoorWorkoutPlan
    let onSave: (IndoorWorkoutPlan) -> Bool

    init(plan: IndoorWorkoutPlan, onSave: @escaping (IndoorWorkoutPlan) -> Bool) {
        _draft = State(initialValue: plan)
        self.onSave = onSave
    }

    var body: some View {
        Form {
            Section("Plan") {
                TextField("Name", text: $draft.name)
                TextField("Beschreibung", text: $draft.detail, axis: .vertical)
                    .lineLimit(2...5)
                LabeledContent("Gesamtdauer", value: workoutDuration(draft.durationSeconds))
            }

            Section("Abschnitte") {
                ForEach($draft.steps) { $step in
                    IndoorWorkoutStepEditor(step: $step)
                }
                .onDelete { draft.steps.remove(atOffsets: $0) }
                .onMove { draft.steps.move(fromOffsets: $0, toOffset: $1) }

                Button {
                    guard draft.steps.count < 100 else { return }
                    draft.steps.append(
                        IndoorWorkoutStep(name: "Neuer Abschnitt", durationSeconds: 5 * 60)
                    )
                } label: {
                    Label("Abschnitt hinzufügen", systemImage: "plus.circle")
                }
            }

            if !draft.isValid {
                Section {
                    Text("Der Plan benötigt einen Namen und 1–100 eindeutige Abschnitte. Pro Abschnitt sind 10 Sekunden bis 120 Minuten erlaubt; insgesamt höchstens sechs Stunden.")
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Trainingsplan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Abbrechen") { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Sichern") {
                    if onSave(draft) { dismiss() }
                }
                .disabled(!draft.isValid)
            }
            ToolbarItem(placement: .bottomBar) {
                EditButton()
            }
        }
    }
}

private struct IndoorWorkoutStepEditor: View {
    @Binding var step: IndoorWorkoutStep

    var body: some View {
        DisclosureGroup {
            TextField("Bezeichnung", text: $step.name)
            Stepper(
                "Dauer: \(workoutDuration(step.durationSeconds))",
                value: durationMinutes,
                in: 1...120
            )
            targetControl(
                title: "FTP-Ziel",
                unit: "%",
                keyPath: \.ftpPercent,
                defaultValue: 75,
                range: 25...200,
                stepValue: 5
            )
            targetControl(
                title: "Kadenzziel",
                unit: "rpm",
                keyPath: \.cadenceRpm,
                defaultValue: 90,
                range: 30...180,
                stepValue: 5
            )
            targetControl(
                title: "Pulsziel",
                unit: "bpm",
                keyPath: \.heartRateBpm,
                defaultValue: 140,
                range: 40...240,
                stepValue: 5
            )
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.name.isEmpty ? "Unbenannter Abschnitt" : step.name)
                    Text(stepTargets)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(workoutDuration(step.durationSeconds))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var durationMinutes: Binding<Int> {
        Binding(
            get: { max(1, step.durationSeconds / 60) },
            set: { step.durationSeconds = $0 * 60 }
        )
    }

    @ViewBuilder
    private func targetControl(
        title: String,
        unit: String,
        keyPath: WritableKeyPath<IndoorWorkoutStep, Int?>,
        defaultValue: Int,
        range: ClosedRange<Int>,
        stepValue: Int
    ) -> some View {
        Toggle(
            title,
            isOn: Binding(
                get: { step[keyPath: keyPath] != nil },
                set: { enabled in step[keyPath: keyPath] = enabled ? defaultValue : nil }
            )
        )
        if step[keyPath: keyPath] != nil {
            Stepper(
                "\(title): \(step[keyPath: keyPath] ?? defaultValue) \(unit)",
                value: Binding(
                    get: { step[keyPath: keyPath] ?? defaultValue },
                    set: { step[keyPath: keyPath] = $0 }
                ),
                in: range,
                step: stepValue
            )
        }
    }

    private var stepTargets: String {
        var values: [String] = []
        if let ftp = step.ftpPercent { values.append("\(ftp) % FTP") }
        if let cadence = step.cadenceRpm { values.append("\(cadence) rpm") }
        if let heartRate = step.heartRateBpm { values.append("\(heartRate) bpm") }
        return values.isEmpty ? "Frei fahren" : values.joined(separator: " · ")
    }
}

private func workoutDuration(_ seconds: Int) -> String {
    let hours = seconds / 3_600
    let minutes = (seconds % 3_600) / 60
    let remaining = seconds % 60
    return hours > 0
        ? String(format: "%d:%02d:%02d", hours, minutes, remaining)
        : String(format: "%02d:%02d", minutes, remaining)
}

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
            .buttonStyle(RideGlassButtonStyle())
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
            .buttonStyle(RideGlassButtonStyle())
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
        .buttonStyle(RideGlassButtonStyle())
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
