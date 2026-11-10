import SwiftUI

struct SensorSourceSelectionView: View {
    @ObservedObject var sensors: SensorHub

    var body: some View {
        List {
            Section {
                Text("Für jede Messgröße kann ein bestimmter Sensor festgelegt werden. Automatisch verwendet den zuletzt aktualisierten verbundenen Sensor. Fällt die bevorzugte Quelle aus, übernimmt eine andere verbundene Quelle ohne Nullsprung.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(SensorMetricKind.allCases) { metric in
                Section(metric.title) {
                    Picker("Quelle", selection: binding(for: metric)) {
                        Text("Automatisch").tag(Optional<UUID>.none)
                        ForEach(sensors.devicesSupporting(metric)) { device in
                            Text(deviceLabel(device)).tag(Optional(device.id))
                        }
                    }

                    if let sourceName = sensors.sourceName(for: metric) {
                        LabeledContent("Aktiv", value: sourceName)
                    } else {
                        LabeledContent("Aktiv", value: "Keine Messung")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Messquellen")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding(for metric: SensorMetricKind) -> Binding<UUID?> {
        Binding(
            get: { sensors.preferredSourceID(for: metric) },
            set: { sensors.setPreferredSource($0, for: metric) }
        )
    }

    private func deviceLabel(_ device: SensorDeviceSnapshot) -> String {
        device.isConnected ? device.name : "\(device.name) (getrennt)"
    }
}
