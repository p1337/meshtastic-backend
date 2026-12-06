import SwiftUI

struct OSMCacheSettingsView: View {
    @AppStorage("osmAutoCacheOutdoor") private var autoCacheOutdoor = true
    @State private var statistics = OSMRegionDiskStore.Statistics(count: 0, bytes: 0)
    @State private var clearing = false
    @State private var confirmClear = false
    @State private var failure: String?
    private let refresh = Timer.publish(every: 4, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("Lokaler Speicher") {
                ProgressView(value: Double(statistics.bytes),
                             total: Double(OSMRegionDiskStore.maximumBytes))
                    .tint(.orange)
                LabeledContent("Belegt", value: String(format: "%.1f / 500 MB", Double(statistics.bytes) / 1_000_000))
                LabeledContent("Gespeicherte Gebiete", value: String(statistics.count))
                LabeledContent("Speicherlimit", value: "500 MB")
                Text("Straßen, Radwege, Feldwege, Fußwege, Knoten und Zugangsregeln bleiben nach dem App-Neustart lokal gespeichert. Bei Platzmangel wird das am längsten nicht verwendete Gebiet entfernt.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Automatisch herunterladen") {
                Toggle("Reale Umgebung speichern", isOn: $autoCacheOutdoor)
                Text("Beim App-Start und während der sichtbaren App werden über die vorhandene GPS-Freigabe mindestens 300 m Umgebung geladen. Nach 250 m Bewegung wird die Abdeckung erneut geprüft. Downloads enthalten einen zusätzlichen Puffer. Indoor verwendet dieselbe Datenbank und lädt einen größeren Streckenkorridor.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Bereits abgedeckte Gebiete brauchen keine erneute Online-Abfrage. Nicht gespeicherte Gebiete benötigen Internet. Nur das lokale OSM-Straßennetz funktioniert offline; Apple-Karten, Luftbilder und externe Routenberechnung können weiterhin Internet benötigen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Datenschutz & Wartung") {
                Text("Die Kartengebiete werden ausschließlich auf dem Gerät gespeichert und nicht in iCloud gesichert. Für neue Gebiete werden die jeweiligen Kartenkoordinaten an öffentliche Overpass-Server übertragen. Fußwege werden angezeigt, aber nur nach Fahrrad-Zugangsregeln als Abzweigung verwendet.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Label("OSM-Kartenspeicher löschen", systemImage: "trash")
                }
                .disabled(clearing)
                Text("Fahrten, GPX-Dateien, Videos und Fahrradprofile werden nicht gelöscht. Beim nächsten Training oder GPS-Download werden Kartendaten neu aufgebaut.")
                    .font(.caption).foregroundStyle(.secondary)
                if let failure {
                    Text(failure).font(.caption).foregroundStyle(.orange)
                }
                Link("© OpenStreetMap-Mitwirkende", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
            }
        }
        .navigationTitle("OSM-Datenbank")
        .task { await reload() }
        .onReceive(refresh) { _ in Task { await reload() } }
        .confirmationDialog("Lokale OSM-Daten löschen?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Kartenspeicher löschen", role: .destructive) {
                clearing = true
                Task { @MainActor in
                    defer { clearing = false }
                    do { try await IndoorRoadGraphCache.shared.clear(); failure = nil }
                    catch { failure = "Kartenspeicher konnte nicht gelöscht werden: " + error.localizedDescription }
                    await reload()
                }
            }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Nur die heruntergeladenen Kartengebiete werden entfernt.")
        }
    }
    private func reload() async {
        statistics = await IndoorRoadGraphCache.shared.statistics()
    }
}
