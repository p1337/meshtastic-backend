#if HEALTHKIT_ENABLED
import SwiftUI
import HealthKit
import CoreLocation

@MainActor
final class HealthRouteLibrary: ObservableObject {
    @Published var workouts: [HKWorkout] = []
    @Published var busy = false
    @Published var message = ""
    private let store = HKHealthStore()

    func refresh() async {
        guard !busy else { return }
        guard HKHealthStore.isHealthDataAvailable() else {
            message = "Apple Health ist nicht verfügbar."; return
        }
        busy = true; defer { busy = false }
        do {
            let types: Set<HKObjectType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
            try await store.requestAuthorization(toShare: [], read: types)
            let predicate = HKQuery.predicateForWorkouts(with: .cycling)
            let result: [HKWorkout] = try await withCheckedThrowingContinuation { continuation in
                let query = HKSampleQuery(sampleType: HKObjectType.workoutType(), predicate: predicate,
                    limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]) { _, samples, error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume(returning: samples as? [HKWorkout] ?? []) }
                }
                store.execute(query)
            }
            workouts = result
            message = result.isEmpty ? "Keine sichtbaren Radtrainings. Prüfe die Health-Lesefreigabe." : ""
        } catch { message = error.localizedDescription }
    }

    func load(_ workout: HKWorkout) async throws -> URL {
        let routes: [HKWorkoutRoute] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: HKSeriesType.workoutRoute(), predicate: HKQuery.predicateForObjects(from: workout),
                limit: HKObjectQueryNoLimit, sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)]) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: samples as? [HKWorkoutRoute] ?? []) }
            }
            store.execute(query)
        }
        var segments: [[CLLocation]] = []
        for route in routes {
            let locations: [CLLocation] = try await withCheckedThrowingContinuation { continuation in
                let collector = HealthLocationCollector(continuation)
                let query = HKWorkoutRouteQuery(route: route) { _, locations, done, error in
                    collector.receive(locations ?? [], done: done, error: error)
                }
                store.execute(query)
            }
            let valid = locations.filter { CLLocationCoordinate2DIsValid($0.coordinate) && $0.horizontalAccuracy >= 0 }
                .sorted { $0.timestamp < $1.timestamp }
            if valid.count > 1 { segments.append(valid) }
        }
        guard !segments.isEmpty else {
            throw NSError(domain: "Streckenschmiede.Health", code: 1, userInfo: [NSLocalizedDescriptionKey: "Keine GPS-Route vorhanden oder Lesefreigabe fehlt."])
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><gpx version=\"1.1\" creator=\"Streckenschmiede\" xmlns=\"http://www.topografix.com/GPX/1/1\"><trk><name>Apple Health Radfahrt</name>"
        for segment in segments {
            xml += "<trkseg>"
            for point in segment {
                xml += "<trkpt lat=\"\(point.coordinate.latitude)\" lon=\"\(point.coordinate.longitude)\">"
                if point.verticalAccuracy >= 0 && point.altitude.isFinite { xml += "<ele>\(point.altitude)</ele>" }
                xml += "<time>\(formatter.string(from: point.timestamp))</time></trkpt>"
            }
            xml += "</trkseg>"
        }
        xml += "</trk></gpx>"
        let root = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("HealthRoutes", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent(workout.uuid.uuidString).appendingPathExtension("gpx")
        try xml.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

private final class HealthLocationCollector {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<[CLLocation], Error>?
    private var locations: [CLLocation] = []
    init(_ continuation: CheckedContinuation<[CLLocation], Error>) { self.continuation = continuation }
    func receive(_ batch: [CLLocation], done: Bool, error: Error?) {
        lock.lock(); defer { lock.unlock() }
        guard let continuation else { return }
        if let error { self.continuation = nil; continuation.resume(throwing: error); return }
        locations.append(contentsOf: batch)
        if done { self.continuation = nil; continuation.resume(returning: locations) }
    }
}

struct HealthRouteLibraryView: View {
    @ObservedObject var sensors: SensorHub
    @StateObject private var library = HealthRouteLibrary()
    @State private var selectedURL: URL?
    @State private var importing = false
    @State private var errorMessage = ""
    @State private var showRide = false

    var body: some View {
        List {
            Section {
                Button { Task { await library.refresh() } } label: {
                    Label("Apple Health synchronisieren", systemImage: "heart.text.square")
                }.disabled(library.busy || importing)
                if library.busy || importing { ProgressView() }
                if !library.message.isEmpty { Text(library.message).font(.caption) }
                if !errorMessage.isEmpty { Text(errorMessage).foregroundStyle(.orange) }
                Text("Nur lesen. GPS-Routen werden lokal auf diesem iPhone gespeichert. Trainings ohne GPS können nicht nachgefahren werden.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Radfahrten") {
                ForEach(library.workouts, id: \.uuid) { workout in
                    Button {
                        importing = true; errorMessage = ""; selectedURL = nil
                        Task {
                            defer { importing = false }
                            do { selectedURL = try await library.load(workout); showRide = true }
                            catch { errorMessage = error.localizedDescription }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(workout.startDate, format: .dateTime.day().month().year().hour().minute()).font(.headline)
                            Text(String(format: "%.1f km · %.0f min", (workout.totalDistance?.doubleValue(for: .meter()) ?? 0) / 1000, workout.duration / 60)).font(.caption).foregroundStyle(.secondary)
                            Label("Strecke nachfahren", systemImage: "play.circle").foregroundStyle(.orange)
                        }
                    }.disabled(importing)
                }
            }
            if let selectedURL { ShareLink(item: selectedURL) { Label("GPX teilen", systemImage: "square.and.arrow.up") } }
        }
        .navigationTitle("Apple Health")
        .navigationDestination(isPresented: $showRide) {
            if let selectedURL { IndoorWorldView(mode: .route, sensors: sensors, initialRouteURL: selectedURL) }
        }
    }
}

#else
import SwiftUI
struct HealthRouteLibraryView: View {
    @ObservedObject var sensors: SensorHub
    var body: some View {
        ContentUnavailableView("Apple Health noch nicht freigeschaltet", systemImage: "heart.text.square", description: Text("Das Apple-Provisioning-Profil muss HealthKit unterstützen. GPX-Dateien können weiterhin direkt importiert werden."))
            .navigationTitle("Apple Health")
    }
}
#endif
