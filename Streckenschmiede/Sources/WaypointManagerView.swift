import Foundation
import SwiftUI

struct WaypointManagerView: View {
    @Binding var markers: [SavedMapMarker]
    let onRename: (UUID, String) throws -> Void
    let onDelete: (UUID) throws -> Void

    @State private var editingWaypoint: SavedMapMarker?
    @State private var deletingWaypoint: SavedMapMarker?
    @State private var operationError: String?

    private var waypoints: [SavedMapMarker] {
        markers.filter { $0.kind == .waypoint }
    }

    var body: some View {
        List {
            if waypoints.isEmpty {
                ContentUnavailableView(
                    "Keine Wegpunkte",
                    systemImage: "mappin.slash",
                    description: Text("Halte die Karte länger gedrückt und wähle „Als Wegpunkt speichern“.")
                )
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(waypoints) { waypoint in
                        Button {
                            editingWaypoint = waypoint
                        } label: {
                            WaypointRow(waypoint: waypoint)
                        }
                        .buttonStyle(RideHapticPlainButtonStyle())
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                deletingWaypoint = waypoint
                            } label: {
                                Label("Löschen", systemImage: "trash")
                            }
                        }
                        .contextMenu {
                            Button {
                                editingWaypoint = waypoint
                            } label: {
                                Label("Umbenennen", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                deletingWaypoint = waypoint
                            } label: {
                                Label("Löschen", systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text("Wegpunkte bleiben unabhängig von einer Navigation gespeichert. Ziel und Zwischenziele werden hier bewusst nicht verändert.")
                }
            }
        }
        .navigationTitle("Wegpunkte")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editingWaypoint) { waypoint in
            WaypointRenameView(waypoint: waypoint, onRename: onRename)
        }
        .confirmationDialog(
            "Wegpunkt löschen?",
            isPresented: Binding(
                get: { deletingWaypoint != nil },
                set: { if !$0 { deletingWaypoint = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Wegpunkt löschen", role: .destructive) {
                guard let waypoint = deletingWaypoint else { return }
                deletingWaypoint = nil
                do {
                    try onDelete(waypoint.id)
                } catch {
                    operationError = error.localizedDescription
                }
            }
            Button("Abbrechen", role: .cancel) {
                deletingWaypoint = nil
            }
        } message: {
            Text("Der Wegpunkt wird dauerhaft von der Karte entfernt. Eine aktive Route bleibt unverändert.")
        }
        .alert(
            "Wegpunkt konnte nicht geändert werden",
            isPresented: Binding(
                get: { operationError != nil },
                set: { if !$0 { operationError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(operationError ?? "Unbekannter Fehler")
        }
    }
}

private struct WaypointRow: View {
    let waypoint: SavedMapMarker

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin.circle.fill")
                .font(.title2)
                .foregroundStyle(.orange)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(waypoint.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(String(format: "%.5f, %.5f", waypoint.latitude, waypoint.longitude))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "pencil")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Zum Umbenennen öffnen")
    }
}

private struct WaypointRenameView: View {
    let waypoint: SavedMapMarker
    let onRename: (UUID, String) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var operationError: String?

    init(
        waypoint: SavedMapMarker,
        onRename: @escaping (UUID, String) throws -> Void
    ) {
        self.waypoint = waypoint
        self.onRename = onRename
        _title = State(initialValue: waypoint.title)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Wegpunktname", text: $title)
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.done)
                        .onSubmit(save)
                }
                Section("Position") {
                    LabeledContent(
                        "Koordinaten",
                        value: String(format: "%.5f, %.5f", waypoint.latitude, waypoint.longitude)
                    )
                }
            }
            .navigationTitle("Wegpunkt umbenennen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Speichern", action: save)
                        .disabled(normalizedTitle.isEmpty || normalizedTitle.count > 80)
                }
            }
        }
        .alert(
            "Umbenennen fehlgeschlagen",
            isPresented: Binding(
                get: { operationError != nil },
                set: { if !$0 { operationError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(operationError ?? "Unbekannter Fehler")
        }
    }

    private var normalizedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func save() {
        guard !normalizedTitle.isEmpty, normalizedTitle.count <= 80 else { return }
        do {
            try onRename(waypoint.id, normalizedTitle)
            dismiss()
        } catch {
            operationError = error.localizedDescription
        }
    }
}
