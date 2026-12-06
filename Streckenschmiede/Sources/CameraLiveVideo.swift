import Foundation
import AVFoundation
import CoreMedia
import CoreFoundation
import Combine
import UIKit
import QuartzCore

struct CameraVideoFrame {
    let sample: CMSampleBuffer
    let format: CMVideoFormatDescription
    let keyframe: Bool
    let receivedAt: Date
    let width: Int
    let height: Int
    let reportedOrientation: CameraPictureOrientation?
}

private func cameraSampleFlag(_ sample: CMSampleBuffer, key: CFString) {
    guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
          CFArrayGetCount(attachments) > 0 else { return }
    let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
    CFDictionarySetValue(dict, Unmanaged.passUnretained(key).toOpaque(),
                        Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
}

/// Convert classic FLV/RTMP AVC access units to native Core Media samples.
/// No re-encoding: VideoToolbox/AVFoundation can decode and mux the H.264
/// stream at its original bitrate. Full-HD is the maximum accepted input.
struct CameraH264Stream {
    enum Event {
        case configuration(Int, Int, Bool)
        case frame(CameraVideoFrame)
        case ignored
    }
    private var format: CMVideoFormatDescription?
    private var configuration = Data()
    private var nalLength = 4
    private var previousTimestamp: UInt32?
    private var timestampEpoch: Int64 = 0
    private var orientationMetadata = CameraOrientationMetadata()

    mutating func receive(timestamp: UInt32, body: Data, receivedAt: Date = Date()) throws -> Event {
        let b = [UInt8](body)
        guard b.count >= 5 else { throw CameraWireError.malformed }
        guard b[0] & 0x0f == 7, b[0] & 0x80 == 0 else { throw CameraWireError.unsupported }
        switch b[1] {
        case 0:
            let config = Data(b.dropFirst(5))
            if config == configuration, let format {
                let d = CMVideoFormatDescriptionGetDimensions(format)
                return .configuration(Int(d.width), Int(d.height), false)
            }
            let old = !configuration.isEmpty
            try configure([UInt8](config))
            configuration = config
            orientationMetadata = CameraOrientationMetadata()
            guard let format else { throw CameraWireError.malformed }
            let d = CMVideoFormatDescriptionGetDimensions(format)
            return .configuration(Int(d.width), Int(d.height), old)
        case 1:
            guard let format else { return .ignored }
            let payload = Array(b.dropFirst(5))
            guard !payload.isEmpty, payload.count <= CameraRTMPDecoder.maxMessage else { throw CameraWireError.limit }
            var offset = 0
            var hasIDR = false
            var orientationSignal: CameraOrientationMetadata.Signal?
            while offset < payload.count {
                guard payload.count - offset >= nalLength else { throw CameraWireError.malformed }
                var count = 0
                for i in 0..<nalLength { count = (count << 8) | Int(payload[offset+i]) }
                offset += nalLength
                guard count > 0, count <= payload.count-offset else { throw CameraWireError.malformed }
                let nalType = payload[offset] & 0x1f
                if nalType == 5 { hasIDR = true }
                if nalType == 6,
                   let signal = CameraOrientationMetadata.parseSEI(payload[offset..<offset+count]) {
                    orientationSignal = signal
                }
                offset += count
            }
            if let previousTimestamp {
                if previousTimestamp > 0xf0000000 && timestamp < 0x0fffffff { timestampEpoch += 1 << 32 }
                else if timestamp < previousTimestamp { throw CameraWireError.malformed }
            }
            previousTimestamp = timestamp
            let dts = timestampEpoch + Int64(timestamp)
            var composition = Int64(b.cameraBE24(2))
            if composition & 0x800000 != 0 { composition -= 1 << 24 }
            guard abs(composition) <= 10_000 else { throw CameraWireError.malformed }

            var block: CMBlockBuffer?
            guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault,
                      memoryBlock: nil, blockLength: payload.count, blockAllocator: kCFAllocatorDefault,
                      customBlockSource: nil, offsetToData: 0, dataLength: payload.count,
                      flags: 0, blockBufferOut: &block) == noErr, let block else {
                throw CameraWireError.malformed
            }
            let copied = payload.withUnsafeBytes { bytes in
                CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block,
                                              offsetIntoDestination: 0, dataLength: payload.count)
            }
            guard copied == noErr else { throw CameraWireError.malformed }
            var timing = CMSampleTimingInfo(duration: .invalid,
                presentationTimeStamp: CMTime(value: dts + composition, timescale: 1000),
                decodeTimeStamp: CMTime(value: dts, timescale: 1000))
            var sampleSize = payload.count
            var sample: CMSampleBuffer?
            guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block,
                      formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
                      sampleTimingArray: &timing, sampleSizeEntryCount: 1,
                      sampleSizeArray: &sampleSize, sampleBufferOut: &sample) == noErr,
                  let sample else { throw CameraWireError.malformed }
            if !hasIDR { cameraSampleFlag(sample, key: kCMSampleAttachmentKey_NotSync) }
            let d = CMVideoFormatDescriptionGetDimensions(format)
            let orientation = orientationMetadata.apply(keyframe: hasIDR, signal: orientationSignal)
            return .frame(CameraVideoFrame(sample: sample, format: format, keyframe: hasIDR,
                    receivedAt: receivedAt, width: Int(d.width), height: Int(d.height),
                    reportedOrientation: orientation))
        case 2: return .ignored
        default: throw CameraWireError.unsupported
        }
    }

    private mutating func configure(_ b: [UInt8]) throws {
        guard b.count >= 7, b[0] == 1 else { throw CameraWireError.malformed }
        let length = Int(b[4] & 3) + 1
        guard [1,2,4].contains(length) else { throw CameraWireError.unsupported }
        let spsCount = Int(b[5] & 0x1f)
        guard spsCount > 0 else { throw CameraWireError.malformed }
        var offset = 6
        var sets: [NSData] = []
        func takeSet() throws -> NSData {
            guard b.count-offset >= 2 else { throw CameraWireError.malformed }
            let n = Int(b[offset])*256 + Int(b[offset+1]); offset += 2
            guard n > 0, n <= b.count-offset else { throw CameraWireError.malformed }
            let data = NSData(data: Data(b[offset..<offset+n])); offset += n
            return data
        }
        for _ in 0..<spsCount { sets.append(try takeSet()) }
        guard offset < b.count else { throw CameraWireError.malformed }
        let ppsCount = Int(b[offset]); offset += 1
        guard (1...32).contains(ppsCount) else { throw CameraWireError.malformed }
        for _ in 0..<ppsCount { sets.append(try takeSet()) }
        let pointers = sets.map { $0.bytes.assumingMemoryBound(to: UInt8.self) }
        let sizes = sets.map(\.length)
        var description: CMVideoFormatDescription?
        let status = withExtendedLifetime(sets) {
            pointers.withUnsafeBufferPointer { p in
                sizes.withUnsafeBufferPointer { n in
                    CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: kCFAllocatorDefault,
                        parameterSetCount: sets.count, parameterSetPointers: p.baseAddress!,
                        parameterSetSizes: n.baseAddress!, nalUnitHeaderLength: Int32(length),
                        formatDescriptionOut: &description)
                }
            }
        }
        guard status == noErr, let description else { throw CameraWireError.malformed }
        let d = CMVideoFormatDescriptionGetDimensions(description)
        guard min(d.width,d.height) > 0, min(d.width,d.height) <= 1080,
              max(d.width,d.height) <= 1920 else { throw CameraWireError.unsupported }
        format = description
        nalLength = length
    }
}

/// A separate display layer for each miniature/fullscreen surface. It always
/// waits for an IDR after attaching or after the renderer has fallen behind.
final class CameraSampleSurface: UIView {
    // Rotate only the video sublayer, not the SwiftUI hosting view. A
    // 90-degree rotation swaps its available axes before aspect fitting.
    // Preview controls and the map keep their original orientation.
    private let display = AVSampleBufferDisplayLayer()
    private var ready = false
    private var pictureOrientation = CameraPictureOrientation.normal
    private var mirrored = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        prepareDisplay()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        prepareDisplay()
    }

    private func prepareDisplay() {
        backgroundColor = .black
        clipsToBounds = true
        display.videoGravity = .resizeAspect
        display.backgroundColor = UIColor.black.cgColor
        layer.addSublayer(display)
    }

    func setPictureOrientation(_ orientation: CameraPictureOrientation, mirrored: Bool) {
        guard pictureOrientation != orientation || self.mirrored != mirrored else { return }
        pictureOrientation = orientation
        self.mirrored = mirrored
        setNeedsLayout()
        layoutIfNeeded()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let orientation = pictureOrientation
        let available = orientation.swapsAxes ?
            CGSize(width: bounds.height, height: bounds.width) : bounds.size
        // H.264 specifies raw-image flips BEFORE the rotation. The user's
        // rear-view mirror is a separate horizontal flip in screen space.
        let sourceFlip = CGAffineTransform(scaleX: orientation.horizontalFlip ? -1 : 1,
                                           y: orientation.verticalFlip ? -1 : 1)
        let rotation: CGAffineTransform
        switch orientation.quarterTurns {
        case 1: rotation = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
        case 2: rotation = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
        case 3: rotation = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)
        default: rotation = .identity
        }
        let screenFlip = CGAffineTransform(scaleX: mirrored ? -1 : 1, y: 1)
        let transform = sourceFlip.concatenating(rotation).concatenating(screenFlip)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        display.bounds = CGRect(origin: .zero, size: available)
        display.position = CGPoint(x: bounds.midX, y: bounds.midY)
        display.setAffineTransform(transform)
        CATransaction.commit()
    }

    func reset() {
        ready = false
        display.flushAndRemoveImage()
    }

    func show(_ frame: CameraVideoFrame) {
        if display.status == .failed { reset() }
        guard display.isReadyForMoreMediaData else {
            ready = false
            return
        }
        if !ready {
            guard frame.keyframe else { return }
            display.flushAndRemoveImage()
            ready = true
        }
        var copy: CMSampleBuffer?
        guard CMSampleBufferCreateCopy(allocator: kCFAllocatorDefault,
                sampleBuffer: frame.sample, sampleBufferOut: &copy) == noErr, let copy else { return }
        cameraSampleFlag(copy, key: kCMSampleAttachmentKey_DisplayImmediately)
        display.enqueue(copy)
    }
}

/// Shared camera state survives cockpit/menu/fullscreen changes. The video
/// frame publisher is intentionally not @Published, so it does not invalidate
/// the entire cycling dashboard at 30 fps.
final class CameraLiveModel: ObservableObject {
    enum PhoneRecording: Equatable { case idle, armed, writing, finishing }
    enum StorageTarget: String, CaseIterable, Identifiable {
        case phone, camera
        var id: String { rawValue }
        var title: String { self == .phone ? "iPhone / Dateien" : "Kamera / microSD" }
    }
    @Published private(set) var listening = false
    @Published private(set) var starting = false
    @Published private(set) var streamReceived = false
    @Published private(set) var isLive = false
    @Published private(set) var streamStatus = "Bitte erst Kamera verbinden"
    @Published private(set) var streamURLs: [String] = []
    @Published private(set) var resolution: String?
    @Published private(set) var phoneRecording: PhoneRecording = .idle
    @Published private(set) var recordingStatus = "Keine iPhone-Aufnahme"
    @Published private(set) var lastSavedURL: URL?
    @Published private(set) var folderName: String?
    @Published var storageTarget: StorageTarget {
        didSet { UserDefaults.standard.set(storageTarget.rawValue, forKey: "cameraStorageTarget"); syncRideRecording() }
    }
    @Published var autoRecordWithRide: Bool {
        didSet {
            UserDefaults.standard.set(autoRecordWithRide, forKey: "cameraAutoRecordWithRide")
            if autoRecordWithRide { syncRideRecording() }
        }
    }
    @Published private(set) var wantsDirectConnection = false
    private var reconnectPolicy = CameraReconnectPolicy()
    private var reconnectAfter = Date.distantPast
    private var appIsForeground = true
    private var connectionBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var capturePolicy = CameraRideCapturePolicy()
    private var autoRemoteStartRideID: UUID?
    private var autoRemoteStopPending = false
    private var lastAutoRemoteStopAttempt = Date.distantPast
    private var rideRecordingSubscriptions = Set<AnyCancellable>()
    private var remoteStatusSubscription: AnyCancellable?
    @Published var mirrorPreview: Bool {
        didSet { UserDefaults.standard.set(mirrorPreview, forKey: "cameraMirrorPreview") }
    }
    @Published var previewRotation: CameraPreviewRotation {
        didSet { UserDefaults.standard.set(previewRotation.rawValue, forKey: "cameraPreviewRotation") }
    }
    @Published private(set) var reportedOrientation: CameraPictureOrientation?

    var pictureOrientation: CameraPictureOrientation {
        previewRotation.resolved(reportedOrientation)
    }

    func rotatePreview(by quarterTurns: Int) {
        previewRotation = previewRotation.rotated(by: quarterTurns, detected: reportedOrientation)
    }

    let remote = OsmoCameraRemote()
    let direct = OsmoDirectLive()
    let frames = PassthroughSubject<CameraVideoFrame, Never>()
    let resetPreview = PassthroughSubject<Void, Never>()
    private var server: CameraRTMPServer?
    private var serverToken = UUID()
    private var publishKey = ""
    private var decoder = CameraH264Stream()
    private var watchdog: Timer?
    private var lastVideoAt: Date?
    private var lastSpaceCheck = Date.distantPast
    private var folderBookmark: Data?
    private weak var ride: RideTracker?
    private var remoteSubscription: AnyCancellable?
    private var remoteWasRecording = false
    private var remoteClip: RemoteClip?

    private struct RemoteClip: Codable {
        let rideID: UUID
        let confirmedStart: Date
        let estimatedRideOffsetSeconds: Double
        var confirmedEnd: Date?
        var cameraElapsedSeconds: Int?
    }
    private struct CaptureContext {
        let rideID: UUID
        let rideStart: Date
        let folder: Data?
        var firstReceipt: Date?
        var firstPTS: Double = 0
        var width = 0
        var height = 0
    }
    private struct CaptureSidecar: Codable {
        let rideID: UUID
        let videoName: String
        let firstFrameReceivedAt: Date
        let finishedAt: Date
        let rideOffsetSeconds: Double
        let firstVideoPTSSeconds: Double
        let width: Int
        let height: Int
        let timeReference: String
    }
    private var capture: CaptureContext?
    private var writer: AVAssetWriter?
    private var writerInput: AVAssetWriterInput?
    private var captureURL: URL?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    init() {
        let defaults = UserDefaults.standard
        storageTarget = StorageTarget(rawValue: defaults.string(forKey: "cameraStorageTarget") ?? "") ?? .phone
        autoRecordWithRide = defaults.object(forKey: "cameraAutoRecordWithRide") as? Bool ?? true
        wantsDirectConnection = defaults.bool(forKey: "cameraKeepDirectConnection")
        mirrorPreview = defaults.bool(forKey: "cameraMirrorPreview")
        if let stored = defaults.object(forKey: "cameraPreviewRotation") as? NSNumber {
            previewRotation = CameraPreviewRotation(rawValue: stored.intValue) ?? .automatic
        } else {
            previewRotation = .automatic
        }
        folderBookmark = defaults.data(forKey: "cameraExportFolderBookmark")
        folderName = defaults.string(forKey: "cameraExportFolderName")
        remoteSubscription = remote.$recording.sink { [weak self] value in
            // @Published emits before the new value is stored.
            DispatchQueue.main.async {
                self?.remoteRecordingChanged(value)
                self?.syncRideRecording()
            }
        }
        remoteStatusSubscription = remote.$commandInFlight.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncRideRecording() }
        }
        direct.event = { [weak self] event in self?.handleDirect(event) }
    }

    var hasPhoneRecording: Bool { phoneRecording == .armed || phoneRecording == .writing }
    var availableGB: Double {
        let root = Self.documents()
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Double(values?.volumeAvailableCapacityForImportantUsage ?? 0) / 1_000_000_000
    }

    func attachRide(_ ride: RideTracker) {
        guard self.ride !== ride else { syncRideRecording(); return }
        self.ride = ride
        rideRecordingSubscriptions.removeAll()
        ride.$sessionPhase.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncRideRecording() }
        }.store(in: &rideRecordingSubscriptions)
        ride.$rideID.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncRideRecording() }
        }.store(in: &rideRecordingSubscriptions)
        ride.$startedAt.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.syncRideRecording() }
        }.store(in: &rideRecordingSubscriptions)
        syncRideRecording()
        ensureWatchdog()
        if wantsDirectConnection { maintainDirectConnection() }
    }

    /// The existing outdoor recorder includes automatic daily rides.
    /// A camera connected mid-ride is therefore eligible as well.
    func syncRideRecording() {
        guard let ride else { return }
        let rideID: UUID? = ride.active && ride.startedAt != nil ? ride.rideID : nil
        if capturePolicy.rideID != rideID {
            capturePolicy.updateRide(rideID)
            if let capture, capture.rideID != rideID {
                stopPhoneRecording(reason: "Fahrt beendet / neue Fahrt")
            }
            if let owned = autoRemoteStartRideID, owned != rideID {
                autoRemoteStopPending = true
            }
        }
        if autoRemoteStopPending {
            if !remote.paired {
                autoRemoteStartRideID = nil
                autoRemoteStopPending = false
            } else if remote.commandInFlight { return }
            else if remote.recording == false {
                autoRemoteStartRideID = nil
                autoRemoteStopPending = false
            } else if remote.recording == true, remote.canControlRecording,
                      Date().timeIntervalSince(lastAutoRemoteStopAttempt) >= 8 {
                lastAutoRemoteStopAttempt = Date()
                remote.setRecording(false)
                return
            } else { return }
        }
        guard autoRecordWithRide, appIsForeground, ride.isRecording, let rideID else { return }
        // The native DJI preview and public R SDK may need separate BLE
        // sessions. Never interrupt a running preview merely to record.
        let usePhone = isLive && (!remote.paired || storageTarget == .phone)
        if usePhone {
            guard capturePolicy.claim(.phone, ready: phoneRecording == .idle) else { return }
            startPhoneRecording(ride)
        } else if remote.paired {
            if remote.recording == true {
                _ = capturePolicy.claim(.camera, ready: true)
            } else if capturePolicy.claim(.camera, ready: remote.canControlRecording && remote.recording == false) {
                autoRemoteStartRideID = rideID
                remote.setRecording(true)
            }
        }
    }

    func userTogglePhoneRecording(_ ride: RideTracker) {
        if hasPhoneRecording {
            capturePolicy.suppress(.phone)
            stopPhoneRecording()
        } else {
            _ = capturePolicy.claim(.phone, ready: true)
            startPhoneRecording(ride)
        }
    }

    func userToggleCameraRecording() {
        guard let recording = remote.recording, remote.canControlRecording else { return }
        _ = capturePolicy.claim(.camera, ready: true)
        if recording {
            capturePolicy.suppress(.camera)
            autoRemoteStartRideID = nil
            autoRemoteStopPending = false
        }
        remote.setRecording(!recording)
    }

    private func ensureWatchdog() {
        guard watchdog == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.checkSignal()
            self?.maintainDirectConnection()
            self?.syncRideRecording()
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func resetIncomingStream() {
        streamReceived = false
        isLive = false
        resolution = nil
        lastVideoAt = nil
        decoder = CameraH264Stream()
        reportedOrientation = nil
        resetPreview.send()
    }

    private func maintainDirectConnection() {
        guard wantsDirectConnection, appIsForeground, server == nil,
              !remote.paired, remote.connectedName == nil, !remote.scanning else { return }
        if direct.phase == .manualWiFi {
            if direct.hasCameraSubnet { direct.continueAfterManualWiFi() }
            return // no repeated iOS authorization dialogs
        }
        guard direct.phase == .failed || direct.phase == .idle,
              Date() >= reconnectAfter else { return }
        resetIncomingStream()
        reconnectAfter = Date().addingTimeInterval(reconnectPolicy.delay)
        direct.begin(preferWiFi: reconnectPolicy.preferWiFi, rememberedOnly: direct.hasRememberedCamera)
    }

    func startDirect() {
        guard !remote.paired, remote.connectedName == nil, !remote.scanning else { return }
        if server != nil { stopReceiver() }
        wantsDirectConnection = true
        reconnectPolicy.succeeded()
        reconnectAfter = .distantPast
        ensureWatchdog()
        if direct.phase == .manualWiFi {
            direct.continueAfterManualWiFi()
        } else if direct.phase == .idle || direct.phase == .failed {
            resetIncomingStream()
            direct.begin(preferWiFi: direct.hasRememberedCamera)
        }
    }

    private func handleDirect(_ event: OsmoDirectLive.Event) {
        switch event {
        case .status(let status):
            if streamStatus != status { streamStatus = status }
        case .video(let timestamp, let body):
            if !streamReceived { streamReceived = true }
            handle(.video(timestamp, body))
        case .failure(let message):
            capturePolicy.transportInterrupted()
            stopPhoneRecording(reason: "Direkte Kameraverbindung unterbrochen")
            resetIncomingStream()
            reconnectPolicy.failed()
            reconnectAfter = Date().addingTimeInterval(reconnectPolicy.delay)
            streamStatus = wantsDirectConnection ? message + " · Automatische Wiederverbindung" : message
            ensureWatchdog()
        }
    }

    func startReceiver() {
        guard server == nil else { refreshAddresses(); return }
        if direct.phase != .idle || wantsDirectConnection { stopReceiver() }
        serverToken = UUID()
        let token = serverToken
        publishKey = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        starting = true
        streamStatus = "Lokaler WLAN-Empfänger wird gestartet …"
        let server = CameraRTMPServer(key: publishKey) { [weak self] event in
            DispatchQueue.main.async {
                guard let self, self.serverToken == token else { return }
                self.handle(event)
            }
        }
        self.server = server
        refreshAddresses()
        server.start()
        ensureWatchdog()
    }

    func refreshAddresses() {
        let addresses = publishKey.isEmpty ? [] : CameraRTMPServer.localAddresses().map {
            "rtmp://\($0):\(CameraRTMPServer.port)/live/\(publishKey)"
        }
        if streamURLs != addresses { streamURLs = addresses }
    }

    func stopReceiver() {
        wantsDirectConnection = false
        UserDefaults.standard.set(false, forKey: "cameraKeepDirectConnection")
        capturePolicy.suppress(.phone)
        direct.stop()
        stopPhoneRecording(reason: "WLAN-Empfänger beendet")
        serverToken = UUID()
        server?.stop(); server = nil
        starting = false; listening = false; streamReceived = false
        isLive = false; lastVideoAt = nil; resolution = nil
        decoder = CameraH264Stream()
        reportedOrientation = nil
        resetPreview.send()
        publishKey = ""; streamURLs = []
        streamStatus = "Bitte erst Kamera verbinden"
    }

    private func handle(_ event: CameraRTMPServer.Event) {
        switch event {
        case .listening:
            starting = false; listening = true
            refreshAddresses()
            streamStatus = "Warte auf Kamerastream"
        case .connecting:
            streamStatus = "Kameraverbindung wird geprüft …"
        case .publishing:
            streamReceived = true; isLive = false
            decoder = CameraH264Stream()
            reportedOrientation = nil
            lastVideoAt = nil; resolution = nil
            resetPreview.send()
            streamStatus = "Warte auf H.264-Videobild"
        case .video(let timestamp, let body):
            do {
                switch try decoder.receive(timestamp: timestamp, body: body) {
                case .configuration(let width, let height, let changed):
                    resolution = "\(width) × \(height)"
                    if changed {
                        reportedOrientation = nil
                        direct.videoLost()
                        capturePolicy.transportInterrupted()
                        stopPhoneRecording(reason: "Kameraformat geändert")
                        isLive = false
                        resetPreview.send()
                    }
                case .frame(let frame):
                    lastVideoAt = frame.receivedAt
                    if !isLive {
                        guard frame.keyframe else { return }
                        isLive = true
                        direct.confirmVideo()
                        if wantsDirectConnection {
                            UserDefaults.standard.set(true, forKey: "cameraKeepDirectConnection")
                            reconnectPolicy.succeeded()
                        }
                        streamStatus = "Livebild empfangen"
                        syncRideRecording()
                    }
                    if reportedOrientation != frame.reportedOrientation {
                        reportedOrientation = frame.reportedOrientation
                    }
                    frames.send(frame)
                    appendRecording(frame)
                case .ignored: break
                }
            } catch {
                if isLive || hasPhoneRecording {
                    direct.videoLost()
                    isLive = false
                    resetPreview.send()
                    capturePolicy.transportInterrupted()
                    stopPhoneRecording(reason: "Videostream unterbrochen")
                }
                streamStatus = "Nicht unterstütztes Videosignal. H.264, maximal 1080p wählen."
            }
        case .disconnected(let reason):
            capturePolicy.transportInterrupted()
            stopPhoneRecording(reason: "Stream getrennt")
            streamReceived = false; isLive = false; lastVideoAt = nil; resolution = nil
            resetPreview.send()
            decoder = CameraH264Stream()
            reportedOrientation = nil
            streamStatus = reason + " · warte auf Wiederverbindung"
        case .failure(let message):
            stopReceiver()
            streamStatus = "WLAN-Empfänger: " + message
        }
    }

    private func checkSignal() {
        guard streamReceived else { return }
        if let lastVideoAt, Date().timeIntervalSince(lastVideoAt) > 3 {
            if isLive {
                isLive = false
                direct.videoLost()
                resetPreview.send()
                streamStatus = "Kein aktuelles Kamerabild – Verbindung prüfen"
            }
            if Date().timeIntervalSince(lastVideoAt) > 5 {
                if hasPhoneRecording { capturePolicy.transportInterrupted() }
                stopPhoneRecording(reason: "Kein aktuelles Videosignal")
                if wantsDirectConnection && appIsForeground &&
                    (direct.phase == .streaming || direct.phase == .connectingVideo) {
                    resetIncomingStream()
                    direct.reconnectVideo(preferWiFi: true)
                }
            }
        }
    }

    func setFolder(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        folderBookmark = data; folderName = url.lastPathComponent
        UserDefaults.standard.set(data, forKey: "cameraExportFolderBookmark")
        UserDefaults.standard.set(url.lastPathComponent, forKey: "cameraExportFolderName")
    }

    func clearFolder() {
        folderBookmark = nil; folderName = nil
        UserDefaults.standard.removeObject(forKey: "cameraExportFolderBookmark")
        UserDefaults.standard.removeObject(forKey: "cameraExportFolderName")
    }

    func startPhoneRecording(_ ride: RideTracker) {
        guard phoneRecording == .idle, isLive else { return }
        guard ride.active, let start = ride.startedAt else {
            recordingStatus = "Erst eine Fahrtaufzeichnung starten, damit das Video zur GPS-Spur gehört."
            return
        }
        guard availableGB > 0.30 else {
            recordingStatus = "Zu wenig freier Speicher (mindestens 300 MB erforderlich)."
            return
        }
        capture = CaptureContext(rideID: ride.rideID, rideStart: start, folder: folderBookmark)
        phoneRecording = .armed
        recordingStatus = "Warte auf nächstes Schlüsselbild …"
        lastSpaceCheck = Date()
    }

    private func appendRecording(_ frame: CameraVideoFrame) {
        if phoneRecording == .armed {
            guard frame.keyframe, var context = capture else { return }
            do {
                let folder = try Self.captureDirectory(rideID: context.rideID)
                let url = folder.appendingPathComponent("BikeXercise-\(UUID().uuidString).mp4")
                let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
                let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: frame.format)
                input.expectsMediaDataInRealTime = true
                guard writer.canAdd(input) else { throw CameraWireError.unsupported }
                writer.add(input)
                guard writer.startWriting() else { throw writer.error ?? CameraWireError.malformed }
                let dts = CMSampleBufferGetDecodeTimeStamp(frame.sample)
                writer.startSession(atSourceTime: dts)
                context.firstReceipt = frame.receivedAt
                context.firstPTS = max(0, CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(frame.sample)) - CMTimeGetSeconds(dts))
                context.width = frame.width; context.height = frame.height
                capture = context
                self.writer = writer; writerInput = input; captureURL = url
                phoneRecording = .writing
                recordingStatus = "iPhone-Aufnahme läuft · H.264 MP4"
            } catch {
                capture = nil; phoneRecording = .idle
                recordingStatus = "Aufnahme konnte nicht gestartet werden: " + error.localizedDescription
                return
            }
        }
        guard phoneRecording == .writing, let writer, let input = writerInput else { return }
        if Date().timeIntervalSince(lastSpaceCheck) >= 10 {
            lastSpaceCheck = Date()
            if availableGB <= 0.20 { stopPhoneRecording(reason: "Speicherreserve erreicht"); return }
        }
        guard writer.status == .writing, input.isReadyForMoreMediaData, input.append(frame.sample) else {
            stopPhoneRecording(reason: "Videoempfang oder Speicherung zu langsam")
            return
        }
    }

    func stopPhoneRecording(reason: String = "Aufnahme beendet") {
        if phoneRecording == .armed {
            capture = nil; phoneRecording = .idle
            recordingStatus = "Keine Aufnahme gespeichert – kein Schlüsselbild empfangen"
            return
        }
        guard phoneRecording == .writing,
              let writer, let input = writerInput, let context = capture, let url = captureURL else { return }
        phoneRecording = .finishing
        recordingStatus = "Video wird gesichert …"
        self.writer = nil; writerInput = nil; capture = nil; captureURL = nil
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "BikeXercise camera finalize") { [weak self] in
                DispatchQueue.main.async { self?.endBackgroundTask() }
            }
        }
        if writer.status == .writing {
            input.markAsFinished()
            writer.finishWriting { [weak self] in
                DispatchQueue.main.async { self?.complete(writer: writer, context: context, url: url, reason: reason) }
            }
        } else {
            complete(writer: writer, context: context, url: url, reason: reason)
        }
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private func complete(writer: AVAssetWriter, context: CaptureContext, url: URL, reason: String) {
        guard writer.status == .completed, let receipt = context.firstReceipt else {
            phoneRecording = .idle
            recordingStatus = "MP4 konnte nicht abgeschlossen werden: " + (writer.error?.localizedDescription ?? "Unbekannter Fehler")
            endBackgroundTask()
            return
        }
        lastSavedURL = url
        let elapsed = max(0, receipt.timeIntervalSince(context.rideStart))
        let sidecar = CaptureSidecar(rideID: context.rideID, videoName: url.lastPathComponent,
            firstFrameReceivedAt: receipt, finishedAt: Date(), rideOffsetSeconds: elapsed,
            firstVideoPTSSeconds: context.firstPTS, width: context.width, height: context.height,
            timeReference: "iPhone receive time; network latency not calibrated")
        let metadataURL = url.deletingPathExtension().appendingPathExtension("json")
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
            try encoder.encode(sidecar).write(to: metadataURL, options: .atomic)
        } catch { recordingStatus = "MP4 gesichert; Zeitmetadaten konnten nicht geschrieben werden." }
        Task { @MainActor in
            var notices: [String] = []
            do {
                let inspection = try await CameraVideoInspector.inspect(url: url)
                let bookmark = try RideVideoLinkAdapter.makeBookmark(for: url)
                let anchor = RideVideoAnchorRecord(sequence: 0, event: "start",
                    videoPTSSeconds: context.firstPTS, rideElapsedMilliseconds: Int64((elapsed*1000).rounded()))
                let link = RideVideoLink(id: UUID(), rideID: context.rideID, createdAt: receipt,
                    bookmarkData: bookmark, metadata: RideVideoMetadata(fileName: inspection.fileName,
                    durationSeconds: inspection.durationSeconds, widthPixels: inspection.widthPixels,
                    heightPixels: inspection.heightPixels, nominalFrameRate: inspection.nominalFrameRate,
                    hasTimecodeTrack: inspection.hasTimecodeTrack, creationDate: inspection.creationDate,
                    codec: inspection.codec, fileSizeBytes: inspection.fileSizeBytes),
                    anchors: [anchor], scale: 1, offsetSeconds: elapsed-context.firstPTS,
                    manualOffsetCorrectionSeconds: nil, driftPPM: 0, rmsResidualSeconds: 0, quality: .simple)
                _ = try RideVideoLinkStore.upsert(link)
                notices.append("Fahrt verknüpft")
            } catch { notices.append("Fahrtverknüpfung prüfen (MP4 bleibt erhalten)") }
            if let bookmark = context.folder {
                do {
                    try Self.copyCapture(url: url, metadata: metadataURL, folderBookmark: bookmark)
                    notices.append("Ordnerkopie gespeichert")
                } catch { notices.append("Ordnerkopie fehlgeschlagen; lokale Datei erhalten") }
            }
            self.phoneRecording = .idle
            NotificationCenter.default.post(name: .bikeXerciseVideoSaved, object: nil)
            self.recordingStatus = ([reason, "MP4 gespeichert"] + notices).joined(separator: " · ")
            self.endBackgroundTask()
            self.syncRideRecording()
        }
    }

    func rideChanged() { syncRideRecording() }

    func applicationForegrounded() {
        appIsForeground = true
        endConnectionBackgroundTask()
        ensureWatchdog()
        checkSignal()
        reconnectAfter = .distantPast
        maintainDirectConnection()
        syncRideRecording()
    }

    func applicationBackgrounded() {
        appIsForeground = false
        // Keep the existing transport alive for as long as iOS actually
        // runs us, including the legitimate ongoing GPS ride session.
        // No fake audio or other perpetual background-execution workaround.
        guard (wantsDirectConnection || isLive), connectionBackgroundTask == .invalid else { return }
        connectionBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "BikeXercise active camera") { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                if self.hasPhoneRecording {
                    self.capturePolicy.transportInterrupted()
                    self.stopPhoneRecording(reason: "iOS beendet Hintergrundlaufzeit")
                }
                // Do NOT disconnect the camera or remove its Wi-Fi config.
                self.endConnectionBackgroundTask()
            }
        }
    }

    private func endConnectionBackgroundTask() {
        if connectionBackgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(connectionBackgroundTask)
            connectionBackgroundTask = .invalid
        }
    }

    private func remoteRecordingChanged(_ value: Bool?) {
        guard let value else { return }
        if !value && remoteWasRecording && !autoRemoteStopPending {
            capturePolicy.suppress(.camera)
            autoRemoteStartRideID = nil
        }
        if value && !remoteWasRecording, let ride, ride.active, let start = ride.startedAt {
            let now = Date()
            remoteClip = RemoteClip(rideID: ride.rideID, confirmedStart: now,
                estimatedRideOffsetSeconds: max(0, now.timeIntervalSince(start) - Double(remote.recordSeconds ?? 0)),
                confirmedEnd: nil, cameraElapsedSeconds: remote.recordSeconds)
            persistRemoteClip()
        } else if !value && remoteWasRecording {
            remoteClip?.confirmedEnd = Date()
            remoteClip?.cameraElapsedSeconds = remote.recordSeconds
            persistRemoteClip()
            remoteClip = nil
        }
        remoteWasRecording = value
    }

    private func persistRemoteClip() {
        guard let clip = remoteClip else { return }
        do {
            let folder = try Self.captureDirectory(rideID: clip.rideID)
            let url = folder.appendingPathComponent("DJI-\(Int64(clip.confirmedStart.timeIntervalSince1970*1000)).json")
            let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(clip).write(to: url, options: .atomic)
        } catch { /* Camera-side media remains on the camera. */ }
    }

    private static func documents() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }
    private static func captureDirectory(rideID: UUID) throws -> URL {
        let folder = documents().appendingPathComponent("BikeXercise-Videos", isDirectory: true)
            .appendingPathComponent(rideID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    private static func copyCapture(url: URL, metadata: URL, folderBookmark: Data) throws {
        var stale = false
        let folder = try URL(resolvingBookmarkData: folderBookmark, options: [],
                             relativeTo: nil, bookmarkDataIsStale: &stale)
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(url.lastPathComponent))
        if FileManager.default.fileExists(atPath: metadata.path) {
            try FileManager.default.copyItem(at: metadata, to: folder.appendingPathComponent(metadata.lastPathComponent))
        }
    }
}
