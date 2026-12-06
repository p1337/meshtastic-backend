import Foundation
import Network

/// Native preview transport for a paired Osmo Action 5 Pro on its own
/// access point. All network and Annex-B parsing runs off the UI thread.
/// Protocol facts: RB14/dji-vcam protocol-notes sections 3.1–3.11.
final class OsmoAPVideoLink {
    enum Event {
        case status(String)
        case video(UInt32, Data)
        case failure(String)
    }

    private enum Stage { case idle, poke, handshake, settle, streaming, stopped }
    private let queue = DispatchQueue(label: "de.p1337.BikeXercise.osmo-ap", qos: .userInitiated)
    private let pairingIdentifier: String
    private let event: (Event) -> Void
    private var stage: Stage = .idle
    private var tcp: NWConnection?
    private var udp: NWConnection?
    private var timer: DispatchSourceTimer?
    private var session = UInt16.random(in: 0x1000...0xfffe)
    private let base = UInt16.random(in: 0x1000...0xefff) & 0xfff8
    private var sequence: UInt16 = 0
    private var commandCounter: UInt8 = 0
    private var messageSequence: UInt16 = 0xa000
    private var cameraChannel: UInt16 = 0
    private var statusVideoCursor: UInt16 = 0
    private var downloadCursor: UInt16 = 0
    private var videoCursor: UInt16?
    private var lastVideo = 0.0
    private var lastFrame = 0.0
    private var streamStarted = 0.0
    private var settleUntil = 0.0
    private var nextHandshake = 0.0
    private var attempts = 0
    private var nextHeartbeat = 0.0
    private var nextRegistration = 0.0
    private var nextTrigger = 0.0
    private var hbCounter: UInt8 = 0
    private var hbTicks = 0
    private var assembler = OsmoAPVideoAssembler()
    private var mediaDecoder = OsmoMediaDecoder()
    private let host = NWEndpoint.Host("192.168.2.1")

    init(pairingIdentifier: String, event: @escaping (Event) -> Void) {
        self.pairingIdentifier = pairingIdentifier
        self.event = event
    }

    func start() { queue.async { [weak self] in self?.openPoke() } }
    func stop() { queue.async { [self] in close() } }

    private func openPoke() {
        guard stage == .idle else { return }
        stage = .poke
        event(.status("Kamera-WLAN verbunden. Videokanal wird geöffnet …"))
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .wifi
        let connection = NWConnection(host: host, port: NWEndpoint.Port(rawValue: 7001)!, using: parameters)
        tcp = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, self.stage == .poke, self.tcp === connection else { return }
            switch state {
            case .ready:
                guard let payload = try? OsmoMediaCommands.pairing(identifier: self.pairingIdentifier) else {
                    self.fail("Kopplungskennung ungültig."); return
                }
                let packet = OsmoMediaFrame(sender: 2, receiver: 7, sequence: 0x8092,
                    flags: 0x40, commandSet: 7, commandID: 0x45, payload: payload).encode()
                connection?.send(content: packet, completion: .contentProcessed { [weak self] _ in
                    guard let self else { return }
                    self.queue.asyncAfter(deadline: .now()+0.4) { [weak self] in self?.openUDP() }
                })
            case .failed, .cancelled: self.openUDP()
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now()+2.0) { [weak self] in self?.openUDP() }
    }

    private func openUDP() {
        guard stage == .poke else { return }
        tcp?.stateUpdateHandler = nil; tcp?.cancel(); tcp = nil
        stage = .handshake
        let parameters = NWParameters.udp
        parameters.requiredInterfaceType = .wifi
        let connection = NWConnection(host: host, port: NWEndpoint.Port(rawValue: 9004)!, using: parameters)
        udp = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, self.udp === connection, self.stage != .stopped else { return }
            switch state {
            case .ready:
                self.receive()
                self.beginTimer()
            case .failed(let error): self.fail("Kamera-WLAN: " + error.localizedDescription)
            case .waiting:
                self.event(.status("Warte auf lokales Kamera-WLAN …"))
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now()+12) { [weak self] in
            guard let self, self.stage == .handshake else { return }
            self.fail("Kein DJI-Videokanal. Kamera-WLAN und lokale Netzwerkfreigabe prüfen.")
        }
    }

    private func beginTimer() {
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(queue: queue)
        source.schedule(deadline: .now(), repeating: .milliseconds(30), leeway: .milliseconds(3))
        source.setEventHandler { [weak self] in self?.tick() }
        timer = source
        source.resume()
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        switch stage {
        case .handshake:
            guard now >= nextHandshake else { return }
            guard attempts < 20 else { fail("DJI-Videokanal antwortet nicht."); return }
            attempts += 1
            nextHandshake = now + 0.35
            send(type: 0, payload: OsmoAPDatagram.handshake(base: base), fixedSequence: 0)
        case .settle:
            sendWindow(now: now)
            if now >= settleUntil {
                sequence = (cameraChannel == 0 ? base : cameraChannel) &+ 8
                stage = .streaming
                streamStarted = now
                register()
                trigger()
                nextRegistration = now + 1
                nextTrigger = now + 2
                nextHeartbeat = now
                event(.status("Warte auf erstes echtes DJI-Videobild …"))
            }
        case .streaming:
            sendWindow(now: now)
            if now >= nextHeartbeat {
                nextHeartbeat = now + 0.2
                sendCommand(receiver: 0x48, set: 0, id: 0x4f,
                            body: [1,0,hbCounter,0,0,255,255,255,255])
                hbTicks += 1
                if hbTicks % 2 == 0 { hbCounter &+= 1 }
            }
            if now >= nextRegistration {
                nextRegistration = now + 1
                register()
            }
            if now >= nextTrigger {
                nextTrigger = now + 2
                trigger()
            }
            if now - max(streamStarted, lastFrame) > 15 {
                fail("Kein aktuelles DJI-Livebild. Verbindung erneut herstellen.")
            }
        default: break
        }
    }

    private func register() {
        sendCommand(receiver: 0x28, set: 0, id: 0x88, body: OsmoAPDatagram.registration)
    }

    private func trigger() {
        sendCommand(receiver: 0x48, set: 0, id: 0x81, body: OsmoAPDatagram.deviceInfo, flags: 0x80)
        sendCommand(receiver: 0x48, set: 0, id: 0x82, body: [0], flags: 0x80)
    }

    private func sendWindow(now: Double) {
        let video = now - lastVideo < 0.3 ? (videoCursor ?? statusVideoCursor) : statusVideoCursor
        send(type: 4, payload: OsmoAPDatagram.window(video: video, download: downloadCursor, control: base),
             fixedSequence: 0)
    }

    private func sendCommand(receiver: UInt8, set: UInt8, id: UInt8, body: [UInt8], flags: UInt8 = 0x40) {
        let frame = OsmoMediaFrame(sender: 2, receiver: receiver, sequence: messageSequence,
                                   flags: flags, commandSet: set, commandID: id, payload: body)
        messageSequence &+= 1
        sendFrame(frame)
    }
    private func sendFrame(_ frame: OsmoMediaFrame) {
        commandCounter &+= 1
        send(type: 5, payload: OsmoAPDatagram.command(sequence: sequence, counter: commandCounter, frame: frame))
    }
    private func send(type: UInt8, payload: Data, fixedSequence: UInt16? = nil) {
        guard stage != .stopped, let udp else { return }
        let seq = fixedSequence ?? sequence
        if fixedSequence == nil { sequence &+= 8 }
        let data = OsmoAPDatagram(session: session, sequence: seq, type: type, payload: payload).encode()
        guard !data.isEmpty else { return }
        udp.send(content: data, completion: .contentProcessed { _ in })
    }

    private func receive() {
        guard stage != .stopped, let udp else { return }
        udp.receiveMessage { [weak self] data, _, _, error in
            guard let self, self.stage != .stopped else { return }
            if let error { self.fail("DJI-Videokanal: " + error.localizedDescription); return }
            if let data, let packet = OsmoAPDatagram.decode(data) { self.handle(packet) }
            self.receive()
        }
    }
    private func handle(_ packet: OsmoAPDatagram) {
        let now = ProcessInfo.processInfo.systemUptime
        let bytes = [UInt8](packet.payload)
        if bytes.count >= 2 {
            let channel = bytes.cameraLE16(0)
            if channel != 0 { cameraChannel = channel }
        }
        if stage == .handshake {
            guard packet.type == 0 else { return }
            stage = .settle
            settleUntil = now + 2
            return
        }
        guard stage == .settle || stage == .streaming else { return }
        if packet.type == 1, bytes.count == 26 {
            statusVideoCursor = bytes.cameraLE16(2)
            downloadCursor = bytes.cameraLE16(10)
        }
        if packet.type == 2, bytes.count > 12, stage == .streaming {
            let seq = packet.sequence
            if let old = videoCursor,
               OsmoAPDatagram.near(seq, old), !OsmoAPDatagram.ahead(seq, of: old) { return }
            videoCursor = seq
            lastVideo = now
            let time = UInt32(truncatingIfNeeded: UInt64(max(0, now-streamStarted)*1000))
            let messages = assembler.receive(sequence: seq, payload: Data(bytes.dropFirst(12)), timestamp: time)
            for message in messages {
                if message.body.count > 1, message.body[message.body.startIndex+1] == 1 { lastFrame = now }
                event(.video(message.timestamp, message.body))
            }
        } else if packet.type == 1 || packet.type == 3 || packet.type == 5 {
            let payload = packet.type == 5 && bytes.count > 12 ? Data(bytes.dropFirst(12)) : packet.payload
            let frames = mediaDecoder.receive(payload)
            if stage == .streaming {
                for frame in frames where frame.flags == 0x40 {
                    let info = frame.commandSet == 0 && frame.commandID == 0x81
                    sendFrame(frame.acknowledgement(info ? OsmoAPDatagram.deviceInfo : frame.payload))
                }
            }
        }
    }

    private func fail(_ message: String) {
        guard stage != .stopped else { return }
        close()
        event(.failure(message))
    }

    private func close() {
        stage = .stopped
        timer?.cancel(); timer = nil
        tcp?.stateUpdateHandler = nil; tcp?.cancel(); tcp = nil
        udp?.stateUpdateHandler = nil; udp?.cancel(); udp = nil
    }
}
