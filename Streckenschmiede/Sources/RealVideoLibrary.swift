import Foundation
import SwiftUI
import Combine

extension Notification.Name {
    static let bikeXerciseVideoSaved = Notification.Name("BikeXercise.videoSaved")
}

/// A persisted ride and one actual video clip. A recovered local clip uses
/// the recorder's own sidecar when its bookmark could not be written.
struct RecordedVideoTrainingSelection: Identifiable {
    let entry: RideArchiveEntry
    let link: RideVideoLink?
    let localURL: URL?
    let fileName: String
    let recoveredOffset: Double?
    let recordedAt: Date
    var id: String { link?.id.uuidString ?? entry.rideID.uuidString + "/" + fileName }
    var scale: Double { link?.scale ?? 1 }
    var offset: Double { link?.effectiveOffsetSeconds ?? recoveredOffset ?? 0 }
    var duration: Double? { link?.metadata.durationSeconds }
    var quality: String { link?.quality.title ?? "Zeitanker aus Aufnahme" }

    func resolveVideoURL() throws -> URL {
        if let localURL, FileManager.default.isReadableFile(atPath: localURL.path) {
            return localURL
        }
        if let link {
            var stale = false
            let url = try URL(resolvingBookmarkData: link.bookmarkData, options: [],
                              relativeTo: nil, bookmarkDataIsStale: &stale)
            if url.isFileURL { return url }
        }
        throw NSError(domain: "BikeXercise.RealVideo", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Videodatei nicht mehr verfügbar. Bitte im Kamera-Sync erneut verknüpfen."
        ])
    }
}

struct RealVideoRideGroup: Identifiable {
    let entry: RideArchiveEntry
    let clips: [RecordedVideoTrainingSelection]
    var id: UUID { entry.rideID }
}

struct RealVideoLibraryResult {
    let rides: [RealVideoRideGroup]
    let notices: [String]
}

enum RealVideoLibraryLoader {
    private struct RecordedSidecar: Decodable {
        let rideID: UUID
        let videoName: String
        let firstFrameReceivedAt: Date
        let finishedAt: Date
        let rideOffsetSeconds: Double
        let firstVideoPTSSeconds: Double
    }

    private static func localVideo(named name: String, in directory: URL) -> URL? {
        guard !name.isEmpty, name == (name as NSString).lastPathComponent,
              !name.contains(".."), ["mp4","mov","m4v"].contains((name as NSString).pathExtension.lowercased()) else { return nil }
        let url = directory.appendingPathComponent(name)
        guard url.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        return url
    }

    static func load(entries: [RideArchiveEntry], documents: URL? = nil) -> RealVideoLibraryResult {
        let root = documents ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let captures = root.appendingPathComponent("BikeXercise-Videos", isDirectory: true)
        var notices: [String] = []
        let links: [RideVideoLink]
        do { links = try RideVideoLinkStore.load() }
        catch {
            links = []
            notices.append("Gespeicherte Videoverknüpfungen konnten nicht gelesen werden. Lokale Aufnahmen werden separat geprüft.")
        }
        let byRide = Dictionary(grouping: links, by: \.rideID)
        var result: [RealVideoRideGroup] = []
        var unmatched = 0
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for entry in entries.sorted(by: { $0.startedAt > $1.startedAt }) {
            guard let gpx = RideArchiveStore.gpxURL(for: entry, documentsURL: root),
                  FileManager.default.isReadableFile(atPath: gpx.path) else { continue }
            let directory = captures.appendingPathComponent(entry.rideID.uuidString, isDirectory: true)
            var clips: [RecordedVideoTrainingSelection] = (byRide[entry.rideID] ?? []).map { link in
                var local = localVideo(named: link.metadata.fileName, in: directory)
                if let url = local, link.metadata.fileSizeBytes > 0 {
                    let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
                    if bytes != link.metadata.fileSizeBytes { local = nil }
                }
                return RecordedVideoTrainingSelection(entry: entry, link: link, localURL: local,
                    fileName: link.metadata.fileName, recoveredOffset: nil, recordedAt: link.createdAt)
            }
            var known = Set(clips.filter { $0.localURL != nil }.map(\.fileName))
            let files = (try? FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey],
                options: [.skipsHiddenFiles])) ?? []
            // Sidecars are written only after the video writer completes. No
            // unfinished MP4 or unrelated DJI recording is guessed as a clip.
            for metadata in files where metadata.pathExtension.lowercased() == "json" {
                guard let values = try? metadata.resourceValues(forKeys: [.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
                      values.isRegularFile == true, values.isSymbolicLink != true,
                      let size = values.fileSize, size > 0, size <= 65_536,
                      let data = try? Data(contentsOf: metadata),
                      let sidecar = try? decoder.decode(RecordedSidecar.self, from: data),
                      sidecar.rideID == entry.rideID,
                      !known.contains(sidecar.videoName),
                      sidecar.finishedAt >= sidecar.firstFrameReceivedAt,
                      sidecar.rideOffsetSeconds.isFinite, sidecar.rideOffsetSeconds >= 0,
                      sidecar.firstVideoPTSSeconds.isFinite, sidecar.firstVideoPTSSeconds >= 0,
                      let video = localVideo(named: sidecar.videoName, in: directory) else { continue }
                let offset = sidecar.rideOffsetSeconds - sidecar.firstVideoPTSSeconds
                // A stored alignment takes precedence over the fallback.
                // Repair the local URL without creating a duplicate clip.
                if let index = clips.firstIndex(where: { $0.fileName == sidecar.videoName && $0.localURL == nil }),
                   let existing = clips[index].link {
                    clips[index] = RecordedVideoTrainingSelection(entry: entry, link: existing,
                        localURL: video, fileName: sidecar.videoName, recoveredOffset: nil,
                        recordedAt: sidecar.firstFrameReceivedAt)
                } else {
                    clips.append(RecordedVideoTrainingSelection(entry: entry, link: nil,
                        localURL: video, fileName: sidecar.videoName, recoveredOffset: offset,
                        recordedAt: sidecar.firstFrameReceivedAt))
                }
                known.insert(sidecar.videoName)
            }
            unmatched += files.filter {
                ["mp4","mov","m4v"].contains($0.pathExtension.lowercased()) && !known.contains($0.lastPathComponent)
            }.count
            if !clips.isEmpty {
                result.append(RealVideoRideGroup(entry: entry,
                    clips: clips.sorted {
                        $0.offset == $1.offset ? $0.fileName < $1.fileName : $0.offset < $1.offset
                    }))
            }
        }
        if unmatched > 0 {
            notices.append("\(unmatched) lokale Videodatei(en) ohne bestätigten Zeitanker. Nach Kamera-Sync oder manuellem Import nutzbar.")
        }
        return RealVideoLibraryResult(rides: result, notices: notices)
    }
}

/// Real Video's default entry point: actual recorded rides, not a file picker.
struct RealVideoLibraryView: View {
    @ObservedObject var ride: RideTracker
    @ObservedObject var sensors: SensorHub
    @State private var groups: [RealVideoRideGroup] = []
    @State private var notices: [String] = []
    @State private var loading = true
    @State private var reloadGeneration = UUID()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Eigene Videofahrten").font(.title2.bold())
                Text("Fahrt auswählen, Trainer verbinden und die gefilmte Strecke nachfahren.")
                    .font(.subheadline).foregroundStyle(.secondary)
                if loading {
                    HStack { ProgressView(); Text("Gespeicherte Fahrten werden geladen …") }
                        .font(.subheadline)
                }
                if !loading && groups.isEmpty {
                    ContentUnavailableView("Noch keine verknüpfte Videofahrt",
                        systemImage: "video",
                        description: Text("Aufnahmen aus BikeXercise erscheinen automatisch, sobald Video und GPS-Fahrt gespeichert sind. Originalvideos auf der Kamera müssen einmal über Kamera-Sync verknüpft werden."))
                }
                ForEach(groups) { group in
                    rideCard(group)
                }
                ForEach(notices, id: \.self) { notice in
                    Label(notice, systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
                NavigationLink {
                    IndoorWorldView(mode: .video, sensors: sensors)
                } label: {
                    Label("Externe GPX- und Videodateien importieren", systemImage: "folder")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(RideGlassButtonStyle())
            }.padding()
        }
        .navigationTitle("Real Video")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await reload() } } label: {
                    Image(systemName: "arrow.clockwise")
                }.accessibilityLabel("Videofahrten aktualisieren")
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .bikeXerciseVideoSaved)) { _ in
            Task { await reload() }
        }
    }

    private func rideCard(_ group: RealVideoRideGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Image(systemName: "video.fill").font(.title2).foregroundStyle(.orange)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.entry.startedAt, format: .dateTime.weekday(.wide).day().month(.wide).year())
                        .font(.headline)
                    Text(String(format: "%.1f km · %d Video%@", group.entry.distanceMeters / 1000,
                                group.clips.count, group.clips.count == 1 ? "" : "s"))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if group.clips.count > 1 {
                        Text("Gefilmte Abschnitte einzeln nachfahren")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            ForEach(Array(group.clips.enumerated()), id: \.element.id) { index, clip in
                NavigationLink {
                    IndoorWorldView(mode: .video, sensors: sensors, recordedVideo: clip)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "play.circle.fill")
                            .font(.title2).foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.clips.count == 1 ? "Strecke nachfahren" : "Videoabschnitt \(index + 1)")
                                .font(.headline)
                            Text(clip.recordedAt, format: .dateTime.hour().minute())
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            if let duration = clip.duration {
                                Text("\(Int(duration / 60)) min \(Int(duration) % 60) s · \(clip.quality)")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Lokale Aufnahme · Zeitabgleich gespeichert")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                }.buttonStyle(RideGlassButtonStyle())
            }
        }
        .padding(12)
        .modifier(RideClearGlass(shape: RoundedRectangle(cornerRadius: 16)))
    }

    @MainActor private func reload() async {
        let generation = UUID()
        reloadGeneration = generation
        loading = true
        ride.refreshRideHistory(includeCurrentDay: true)
        let entries = ride.rideHistory
        let result = await Task.detached(priority: .utility) {
            RealVideoLibraryLoader.load(entries: entries)
        }.value
        guard !Task.isCancelled, generation == reloadGeneration else { return }
        groups = result.rides
        notices = result.notices
        loading = false
    }
}
