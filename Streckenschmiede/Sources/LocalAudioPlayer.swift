import AVFoundation
import Combine
import Foundation
import MediaPlayer

extension Notification.Name {
    static let navigationSpeechWillUseAudioSession = Notification.Name(
        "Streckenschmiede.navigationSpeechWillUseAudioSession"
    )
    static let navigationSpeechDidReleaseAudioSession = Notification.Name(
        "Streckenschmiede.navigationSpeechDidReleaseAudioSession"
    )
}

struct LocalAudioTrack: Identifiable, Equatable {
    let descriptor: LocalAudioTrackDescriptor
    let url: URL

    var id: String { descriptor.id }
    var title: String { descriptor.title }
    var relativePath: String { descriptor.relativePath }
}

enum LocalAudioPlayerError: LocalizedError {
    case bookmarkCreationFailed
    case bookmarkResolutionFailed
    case folderAccessDenied
    case folderReadFailed
    case emptyLibrary
    case trackUnavailable

    var errorDescription: String? {
        switch self {
        case .bookmarkCreationFailed:
            "Der Ordnerzugriff konnte nicht dauerhaft gespeichert werden."
        case .bookmarkResolutionFailed:
            "Der gespeicherte Ordner ist nicht mehr erreichbar. Bitte erneut auswählen."
        case .folderAccessDenied:
            "Der Zugriff auf den Musikordner wurde entzogen. Bitte erneut freigeben."
        case .folderReadFailed:
            "Der Musikordner konnte nicht gelesen werden."
        case .emptyLibrary:
            "Im gewählten Ordner wurden keine unterstützten Audiodateien gefunden."
        case .trackUnavailable:
            "Dieser Titel ist derzeit nicht verfügbar oder noch nicht aus iCloud geladen."
        }
    }
}

final class LocalAudioController: NSObject, ObservableObject {
    static let shared = LocalAudioController()

    @Published private(set) var tracks: [LocalAudioTrack] = []
    @Published private(set) var libraryName = "Kein Ordner gewählt"
    @Published private(set) var title = "Dateien / iCloud"
    @Published private(set) var artist = "Keine Wiedergabe"
    @Published private(set) var isPlaying = false
    @Published private(set) var isIndexing = false
    @Published private(set) var currentTrackID: String?
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var lastError: String?

    private static let bookmarkDefaultsKey = "localAudioFolderBookmark"
    private static let lastTrackDefaultsKey = "localAudioLastTrack"

    private let player = AVPlayer()
    private var folderURL: URL?
    private var holdsSecurityScope = false
    private var currentIndex: Int?
    private var playbackTimeObserver: Any?
    private var shouldResumeAfterInterruption = false
    private var navigationSpeechReducedVolume = false
    private var scanGeneration = UUID()

    private override init() {
        super.init()
        installPlayerObservers()
        installRemoteCommands()
        restoreLibrary()
    }

    deinit {
        if let playbackTimeObserver {
            player.removeTimeObserver(playbackTimeObserver)
        }
        NotificationCenter.default.removeObserver(self)
        releaseFolderAccess()
    }

    var hasLibrary: Bool { !tracks.isEmpty }

    var accessSummary: String {
        if isIndexing { return "Ordner wird eingelesen …" }
        if !tracks.isEmpty { return "\(tracks.count) Titel · \(libraryName)" }
        return lastError ?? libraryName
    }

    func connectFolder(_ selectedURL: URL) {
        lastError = nil
        do {
            let temporaryAccess = selectedURL.startAccessingSecurityScopedResource()
            defer {
                if temporaryAccess { selectedURL.stopAccessingSecurityScopedResource() }
            }
            let bookmark = try selectedURL.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            guard !bookmark.isEmpty else { throw LocalAudioPlayerError.bookmarkCreationFailed }
            UserDefaults.standard.set(bookmark, forKey: Self.bookmarkDefaultsKey)
            try openBookmark(bookmark)
        } catch {
            report(error)
        }
    }

    func refreshLibrary() {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkDefaultsKey) else {
            report(LocalAudioPlayerError.bookmarkResolutionFailed)
            return
        }
        do {
            try openBookmark(bookmark)
        } catch {
            report(error)
        }
    }

    func removeLibrary() {
        scanGeneration = UUID()
        isIndexing = false
        pause()
        player.replaceCurrentItem(with: nil)
        releaseFolderAccess()
        UserDefaults.standard.removeObject(forKey: Self.bookmarkDefaultsKey)
        UserDefaults.standard.removeObject(forKey: Self.lastTrackDefaultsKey)
        tracks = []
        currentIndex = nil
        currentTrackID = nil
        currentTime = 0
        duration = 0
        title = "Dateien / iCloud"
        artist = "Keine Wiedergabe"
        libraryName = "Kein Ordner gewählt"
        lastError = nil
        clearNowPlayingIfLocalSource()
    }

    func setSourceActive(_ active: Bool) {
        if active {
            configureRemoteAvailability(enabled: true)
            updateNowPlaying()
        } else {
            pause()
            configureRemoteAvailability(enabled: false)
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
    }

    func togglePlayback() {
        isPlaying ? pause() : play()
    }

    func play() {
        guard hasLibrary else {
            report(LocalAudioPlayerError.emptyLibrary)
            return
        }
        if player.currentItem == nil {
            let index = currentIndex ?? 0
            prepareAndPlay(index: index)
            return
        }
        do {
            try activateAudioSession()
            player.play()
            updatePlaybackState()
        } catch {
            report(error)
        }
    }

    func pause() {
        player.pause()
        updatePlaybackState()
    }

    func previous() {
        guard !tracks.isEmpty else { return }
        let index = currentIndex ?? 0
        if player.currentTime().seconds.isFinite, player.currentTime().seconds > 5 {
            player.seek(to: .zero)
            currentTime = 0
            updateNowPlaying()
        } else {
            prepareAndPlay(index: (index - 1 + tracks.count) % tracks.count)
        }
    }

    func next() {
        guard !tracks.isEmpty else { return }
        let index = currentIndex ?? -1
        prepareAndPlay(index: (index + 1) % tracks.count)
    }

    func play(trackID: String) {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else {
            report(LocalAudioPlayerError.trackUnavailable)
            return
        }
        prepareAndPlay(index: index)
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        let bounded = duration > 0 ? min(seconds, duration) : seconds
        player.seek(to: CMTime(seconds: bounded, preferredTimescale: 600))
        currentTime = bounded
        updateNowPlaying()
    }

    func report(_ error: Error) {
        lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private func restoreLibrary() {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkDefaultsKey) else {
            return
        }
        do {
            try openBookmark(bookmark)
        } catch {
            report(error)
        }
    }

    private func openBookmark(_ bookmark: Data) throws {
        var stale = false
        let resolvedURL: URL
        do {
            resolvedURL = try URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope, .withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            )
        } catch {
            throw LocalAudioPlayerError.bookmarkResolutionFailed
        }

        pause()
        player.replaceCurrentItem(with: nil)
        releaseFolderAccess()
        tracks = []
        currentIndex = nil
        currentTrackID = nil
        currentTime = 0
        duration = 0
        let didStartAccess = resolvedURL.startAccessingSecurityScopedResource()
        guard didStartAccess || FileManager.default.isReadableFile(atPath: resolvedURL.path) else {
            throw LocalAudioPlayerError.folderAccessDenied
        }
        folderURL = resolvedURL
        holdsSecurityScope = didStartAccess
        libraryName = resolvedURL.lastPathComponent.isEmpty
            ? "Musikordner"
            : resolvedURL.lastPathComponent
        lastError = nil

        if stale {
            do {
                let refreshedBookmark = try resolvedURL.bookmarkData(
                    options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                    includingResourceValuesForKeys: nil,
                    relativeTo: nil
                )
                UserDefaults.standard.set(refreshedBookmark, forKey: Self.bookmarkDefaultsKey)
            } catch {
                releaseFolderAccess()
                throw LocalAudioPlayerError.bookmarkCreationFailed
            }
        }
        indexLibrary(at: resolvedURL)
    }

    private func releaseFolderAccess() {
        if holdsSecurityScope, let folderURL {
            folderURL.stopAccessingSecurityScopedResource()
        }
        holdsSecurityScope = false
        folderURL = nil
    }

    private func indexLibrary(at rootURL: URL) {
        let generation = UUID()
        scanGeneration = generation
        isIndexing = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let descriptors = try Self.readDescriptors(at: rootURL)
                let indexedTracks = descriptors.map {
                    LocalAudioTrack(
                        descriptor: $0,
                        url: rootURL.appendingPathComponent($0.relativePath, isDirectory: false)
                    )
                }
                DispatchQueue.main.async {
                    guard let self, self.scanGeneration == generation else { return }
                    self.isIndexing = false
                    self.tracks = indexedTracks
                    if indexedTracks.isEmpty {
                        self.currentIndex = nil
                        self.currentTrackID = nil
                        self.report(LocalAudioPlayerError.emptyLibrary)
                    } else {
                        self.restoreSelectedTrack(in: indexedTracks)
                        self.lastError = nil
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.scanGeneration == generation else { return }
                    self.isIndexing = false
                    self.tracks = []
                    self.report(error)
                }
            }
        }
    }

    private static func readDescriptors(at rootURL: URL) throws -> [LocalAudioTrackDescriptor] {
        var coordinatedError: NSError?
        var operationError: Error?
        var relativePaths: [String] = []
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(
            readingItemAt: rootURL,
            options: .withoutChanges,
            error: &coordinatedError
        ) { coordinatedURL in
            guard let enumerator = FileManager.default.enumerator(
                at: coordinatedURL,
                includingPropertiesForKeys: [.isRegularFileKey, .isHiddenKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, error in
                    operationError = error
                    return false
                }
            ) else {
                operationError = LocalAudioPlayerError.folderReadFailed
                return
            }

            let rootComponents = coordinatedURL.standardizedFileURL.pathComponents
            while let fileURL = enumerator.nextObject() as? URL,
                  relativePaths.count < LocalAudioLibraryIndex.maximumTrackCount * 2 {
                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isHiddenKey])
                guard values?.isRegularFile == true, values?.isHidden != true else { continue }
                let components = fileURL.standardizedFileURL.pathComponents
                guard components.count > rootComponents.count,
                      Array(components.prefix(rootComponents.count)) == rootComponents else { continue }
                relativePaths.append(components.dropFirst(rootComponents.count).joined(separator: "/"))
            }
        }
        if let coordinatedError { throw coordinatedError }
        if let operationError { throw operationError }
        return LocalAudioLibraryIndex.descriptors(from: relativePaths)
    }

    private func restoreSelectedTrack(in indexedTracks: [LocalAudioTrack]) {
        let lastID = UserDefaults.standard.string(forKey: Self.lastTrackDefaultsKey)
        let index = lastID.flatMap { id in indexedTracks.firstIndex(where: { $0.id == id }) } ?? 0
        currentIndex = index
        currentTrackID = indexedTracks[index].id
        title = indexedTracks[index].title
        artist = libraryName
    }

    private func prepareAndPlay(index: Int) {
        guard tracks.indices.contains(index) else {
            report(LocalAudioPlayerError.trackUnavailable)
            return
        }
        let track = tracks[index]
        if (try? track.url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true {
            try? FileManager.default.startDownloadingUbiquitousItem(at: track.url)
        }
        guard FileManager.default.fileExists(atPath: track.url.path) else {
            report(LocalAudioPlayerError.trackUnavailable)
            return
        }
        do {
            try activateAudioSession()
            currentIndex = index
            currentTrackID = track.id
            UserDefaults.standard.set(track.id, forKey: Self.lastTrackDefaultsKey)
            title = track.title
            artist = libraryName
            currentTime = 0
            duration = 0
            lastError = nil
            player.replaceCurrentItem(with: AVPlayerItem(url: track.url))
            player.play()
            updatePlaybackState()
        } catch {
            report(error)
        }
    }

    private func activateAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playback,
            mode: .default,
            options: [.allowAirPlay, .allowBluetoothA2DP]
        )
        try session.setActive(true)
    }

    private func installPlayerObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(itemDidFinish(_:)),
            name: .AVPlayerItemDidPlayToEndTime,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(itemFailed(_:)),
            name: .AVPlayerItemFailedToPlayToEndTime,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(audioSessionInterrupted(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(audioRouteChanged(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance()
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(navigationSpeechWillUseAudioSession(_:)),
            name: .navigationSpeechWillUseAudioSession,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(navigationSpeechReleasedAudioSession),
            name: .navigationSpeechDidReleaseAudioSession,
            object: nil
        )
        playbackTimeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 1, preferredTimescale: 2),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            let elapsed = time.seconds
            self.currentTime = elapsed.isFinite ? max(0, elapsed) : 0
            let seconds = self.player.currentItem?.duration.seconds ?? 0
            self.duration = seconds.isFinite ? max(0, seconds) : 0
            self.updatePlaybackState()
        }
    }

    private func installRemoteCommands() {
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak self] _ in
            guard Self.localSourceIsSelected else { return .commandFailed }
            DispatchQueue.main.async { self?.play() }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            guard Self.localSourceIsSelected else { return .commandFailed }
            DispatchQueue.main.async { self?.pause() }
            return .success
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard Self.localSourceIsSelected else { return .commandFailed }
            DispatchQueue.main.async { self?.togglePlayback() }
            return .success
        }
        commands.nextTrackCommand.addTarget { [weak self] _ in
            guard Self.localSourceIsSelected else { return .commandFailed }
            DispatchQueue.main.async { self?.next() }
            return .success
        }
        commands.previousTrackCommand.addTarget { [weak self] _ in
            guard Self.localSourceIsSelected else { return .commandFailed }
            DispatchQueue.main.async { self?.previous() }
            return .success
        }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard Self.localSourceIsSelected,
                  let position = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            DispatchQueue.main.async { self?.seek(to: position.positionTime) }
            return .success
        }
        configureRemoteAvailability(enabled: Self.localSourceIsSelected)
    }

    private func configureRemoteAvailability(enabled: Bool) {
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.isEnabled = enabled
        commands.pauseCommand.isEnabled = enabled
        commands.togglePlayPauseCommand.isEnabled = enabled
        commands.nextTrackCommand.isEnabled = enabled
        commands.previousTrackCommand.isEnabled = enabled
        commands.changePlaybackPositionCommand.isEnabled = enabled
    }

    private static var localSourceIsSelected: Bool {
        UserDefaults.standard.string(forKey: RideMusicSource.storageKey)
            == RideMusicSource.localFiles.rawValue
    }

    private func updatePlaybackState() {
        isPlaying = player.timeControlStatus == .playing || player.rate > 0
        updateNowPlaying()
    }

    private func updateNowPlaying() {
        guard Self.localSourceIsSelected, currentTrackID != nil else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: artist,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]
    }

    private func clearNowPlayingIfLocalSource() {
        if Self.localSourceIsSelected {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        }
    }

    @objc private func itemDidFinish(_ notification: Notification) {
        guard notification.object as? AVPlayerItem === player.currentItem else { return }
        next()
    }

    @objc private func itemFailed(_ notification: Notification) {
        guard notification.object as? AVPlayerItem === player.currentItem else { return }
        player.pause()
        updatePlaybackState()
        if let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error {
            report(error)
        } else {
            report(LocalAudioPlayerError.trackUnavailable)
        }
    }

    @objc private func navigationSpeechWillUseAudioSession(_ notification: Notification) {
        guard isPlaying,
              notification.userInfo?["ducksOtherAudio"] as? Bool == true else { return }
        navigationSpeechReducedVolume = true
        player.volume = 0.25
    }

    @objc private func audioSessionInterrupted(_ notification: Notification) {
        guard let value = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: value) else { return }
        switch type {
        case .began:
            shouldResumeAfterInterruption = isPlaying
            player.pause()
            updatePlaybackState()
        case .ended:
            let optionValue = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionValue)
            if shouldResumeAfterInterruption, options.contains(.shouldResume) {
                play()
            }
            shouldResumeAfterInterruption = false
        @unknown default:
            break
        }
    }

    @objc private func audioRouteChanged(_ notification: Notification) {
        guard let value = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: value) == .oldDeviceUnavailable else {
            return
        }
        pause()
    }

    @objc private func navigationSpeechReleasedAudioSession() {
        if navigationSpeechReducedVolume {
            navigationSpeechReducedVolume = false
            player.volume = 1
        }
        guard isPlaying else { return }
        do {
            try activateAudioSession()
            player.play()
        } catch {
            report(error)
        }
    }
}
