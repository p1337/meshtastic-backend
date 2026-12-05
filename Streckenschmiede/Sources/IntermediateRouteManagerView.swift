import Foundation
import SwiftUI

struct IntermediateRouteManagerView: View {
    @Binding var routePlan: RideRoutePlan?
    let onReplace: ([RoutePoint]) async throws -> Void

    @State private var deletingIndex: Int?
    @State private var operationError: String?
    @State private var isUpdating = false

    private var points: [RoutePoint] {
        routePlan?.intermediatePoints ?? []
    }

    var body: some View {
        List {
            if points.isEmpty {
                ContentUnavailableView(
                    "Keine Zwischenziele",
                    systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                    description: Text("Halte die Karte länger gedrückt, um ein Zwischenziel einzufügen.")
                )
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                        intermediateRow(point, at: index)
                    }
                } header: {
                    Text("Reihenfolge")
                } footer: {
                    Text("Nach jeder Änderung berechnet Apple Fahrrad die Route ab deiner aktuellen GPS-Position über alle verbleibenden Zwischenziele neu.")
                }
            }
        }
        .navigationTitle("Zwischenziele")
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isUpdating {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    ProgressView("Route wird neu berechnet …")
                        .padding(18)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .confirmationDialog(
            "Zwischenziel entfernen?",
            isPresented: Binding(
                get: { deletingIndex != nil },
                set: { if !$0 { deletingIndex = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Zwischenziel entfernen", role: .destructive) {
                guard let index = deletingIndex,
                      let updated = RouteIntermediatePlanner.removing(points, at: index) else {
                    deletingIndex = nil
                    return
                }
                deletingIndex = nil
                apply(updated)
            }
            Button("Abbrechen", role: .cancel) {
                deletingIndex = nil
            }
        } message: {
            Text("Die übrigen Zwischenziele und das endgültige Ziel bleiben erhalten.")
        }
        .alert(
            "Zwischenziele konnten nicht geändert werden",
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

    private func intermediateRow(_ point: RoutePoint, at index: Int) -> some View {
        HStack(spacing: 12) {
            Text("\(index + 1)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(.black)
                .frame(width: 32, height: 32)
                .background(.orange, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("Zwischenziel \(index + 1)")
                    .font(.headline)
                Text(String(format: "%.5f, %.5f", point.latitude, point.longitude))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button {
                move(from: index, to: index - 1)
            } label: {
                Image(systemName: "arrow.up")
                    .frame(width: 32, height: 36)
            }
            .buttonStyle(RideGlassButtonStyle())
            .disabled(isUpdating || index == points.startIndex)
            .accessibilityLabel("Zwischenziel nach oben")
            Button {
                move(from: index, to: index + 1)
            } label: {
                Image(systemName: "arrow.down")
                    .frame(width: 32, height: 36)
            }
            .buttonStyle(RideGlassButtonStyle())
            .disabled(isUpdating || index == points.index(before: points.endIndex))
            .accessibilityLabel("Zwischenziel nach unten")
            Button(role: .destructive) {
                deletingIndex = index
            } label: {
                Image(systemName: "trash")
                    .frame(width: 32, height: 36)
            }
            .buttonStyle(RideGlassButtonStyle())
            .disabled(isUpdating)
            .accessibilityLabel("Zwischenziel entfernen")
        }
    }

    private func move(from sourceIndex: Int, to destinationIndex: Int) {
        guard let updated = RouteIntermediatePlanner.moving(
            points,
            from: sourceIndex,
            to: destinationIndex
        ) else { return }
        apply(updated)
    }

    private func apply(_ updated: [RoutePoint]) {
        guard !isUpdating else { return }
        isUpdating = true
        Task { @MainActor in
            defer { isUpdating = false }
            do {
                try await onReplace(updated)
            } catch {
                operationError = error.localizedDescription
            }
        }
    }
}
