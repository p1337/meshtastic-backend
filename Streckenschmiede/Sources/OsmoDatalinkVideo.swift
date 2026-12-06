import Foundation
import Network

/// Experimental DJI Action 5 Pro direct H.264 preview. Network I/O, packet
/// reassembly and Annex-B conversion remain off the UI thread.
/// Protocol references: https://github.com/luisreysan/osmo-client/blob/main/docs/PROTOCOL.md
/// and https://github.com/RB14/dji-vcam . No third-party SDK/code linked.
final class OsmoDatalinkVideo {
    private let queue = DispatchQueue(label: "de.p1337.camera.datalink", qos: .userInitiated)
    private let event: (CameraRTMPServer.Event) -> Void
    private var connection: NWConnection?
    private var timer: DispatchSourceTimer?
    private var running = false
    private var session = UInt16.random(in: 1...65535)
    private var base = UInt16.random(in: 1...8190) * 8
    private var linkSequence: UInt16 = 0
    private var dataSequence: UInt16 = 0
    private var commandSequence: UInt16 = 0xa000
    private var videoCursor: UInt16 = 0
    private var dataCursor: UInt16 = 0
    private var extraCursor: UInt16 = 0
    private var counter: UInt8 = 0
    private var keepCounter: UInt8 = 0
    private var handshake = false
    private var registered = false
    private var began = Date()
    private var handshakeAt = Date.distantPast
    private var lastHandshake = Date.distantPast
    private var lastKeep = Date.distantPast
    private var lastRegister = Date.distantPast
    private var lastFast = Date.distantPast
    private var lastPacket = Date.distantPast
    private var lastPicture = Date.distantPast
    private var pending: [(seq: UInt16, packet: Data)] = []
    private var lastResend = Date.distantPast
    private var lastProgress = Date.distantPast
    private var duml = OsmoDumlDecoder()
    private var previousVideoSequence: UInt16?
    private var picture = [UInt8]()
    private var expectedPicture: Int?
    private var droppedPicture = false
    private var lastFragment = Date.distantPast
    private var sps: [UInt8]?
    private var pps: [UInt8]?
    private var config: Data?
    private var haveKeyframe = false
    private var port: UInt16 = 9004
    private let maxPicture = 2 * 1024 * 1024

    init(event: @escaping (CameraRTMPServer.Event) -> Void) { self.event = event }

    func start() { queue.async { [weak self] in self?.open(port: 9004) } }
    func stop() { queue.async { [self] in close() } }

    private func open(port: UInt16) {
        close()
        running = true; self.port = port; began = Date()
        session = UInt16.random(in: 1...65535)
        base = UInt16.random(in: 1...8190) * 8
        linkSequence = base; dataSequence = base
        videoCursor = base; dataCursor = base; extraCursor = base
        handshake = false; registered = false; pending.removeAll(); counter = 0
        handshakeAt = .distantPast; lastHandshake = .distantPast
        lastKeep = .distantPast; lastRegister = .distantPast; lastFast = .distantPast
        lastPacket = .distantPast; lastPicture = .distantPast; lastProgress = Date()
        lastResend = .distantPast; previousVideoSequence = nil
        expectedPicture = nil; picture.removeAll(); droppedPicture = false
        sps = nil; pps = nil; config = nil; haveKeyframe = false
        duml = OsmoDumlDecoder()
        let parameters = NWParameters.udp
        parameters.requiredInterfaceType = .wifi
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { fail("Ungültiger Kamera-Port"); return }
        let c = NWConnection(host: "192.168.2.1", port: endpointPort, using: parameters)
        connection = c
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c, self.connection === c, self.running else { return }
            if case .ready = state { self.receive(c); self.sendHandshake() }
            if case .failed = state { self.fallbackOrFail("Direkte Kamera-Verbindung nicht erreichbar") }
        }
        c.start(queue: queue)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now()+0.025, repeating: 0.025, leeway: .milliseconds(5))
        t.setEventHandler { [weak self] in self?.tick() }
        timer = t; t.resume()
    }

    private func close() {
        running = false; timer?.cancel(); timer = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel(); connection = nil
        pending.removeAll(); picture.removeAll()
    }
    private func fail(_ text: String) { close(); event(.failure(text)) }
    private func fallbackOrFail(_ text: String) {
        if port == 9004 && !handshake { open(port: 10004) }
        else { fail(text) }
    }
    private func le(_ n: UInt16) -> [UInt8] { [UInt8].cameraLE16(n) }
    private func send(_ data: Data) {
        connection?.send(content: data, completion: .contentProcessed { _ in })
    }
    private func packet(type: UInt8, sequence: UInt16, body: [UInt8]) -> Data {
        guard body.count + 8 <= 0x3fff else { return Data() }
        var header = le(UInt16(body.count + 8) | 0x8000) + le(session) + le(sequence) + [type]
        header.append(header.reduce(0, ^))
        return Data(header + body)
    }
    private func sendHandshake() {
        lastHandshake = Date()
        let body = le(base) + [UInt8](arrayLiteral:
            0x64,0,0x64,0,0xc0,5,0x14,0,0,0x64,0,
            0,1,0x90,1,0xc0,5,0x14,0,0,0x64,0,
            0x14,0,0x64,0,0xc0,5,0x14,0,0,0x64,0,
            1,1,4,1,2)
        send(packet(type: 0, sequence: base, body: body))
    }
    private func ack() {
        linkSequence &+= 8
        var body = [UInt8]()
        for cursor in [videoCursor,dataCursor,extraCursor] {
            body += le(cursor) + le(cursor) + [0,0,0,0]
        }
        send(packet(type: 4, sequence: linkSequence, body: body + [0,0]))
    }
    private func command(receiver: UInt8, set: UInt8, id: UInt8, payload: [UInt8],
                         flags: UInt8 = 0x40, replyTo: UInt16? = nil) {
        guard pending.count < 48 else { return }
        commandSequence &+= 1
        let f = OsmoDumlFrame(sender: 2, receiver: receiver, sequence: replyTo ?? commandSequence,
                              flags: flags, set: set, id: id, payload: payload)
        let previous = dataSequence; dataSequence &+= 8
        counter &+= 1
        let routing = le(previous) + le(dataSequence) + [0,0,0,0,counter,1,0,0]
        let p = packet(type: 5, sequence: dataSequence, body: routing + Array(f.encode()))
        if pending.isEmpty { lastProgress = Date() }
        pending.append((dataSequence,p)); send(p)
    }
    private func appRecord(long: Bool) -> [UInt8] {
        [0,65,80,80] + Array(repeating: UInt8(0), count: long ? 38 : 37) +
        [2] + Array(repeating: UInt8(0), count: 8) + [2,8] +
        Array(repeating: UInt8(0), count: long ? 11 : 10)
    }
    private func register() {
        guard !registered else { return }
        registered = true
        command(receiver: 1, set: 0, id: 0x81, payload: appRecord(long: true))
        command(receiver: 1, set: 2, id: 9, payload: Array(repeating: 0, count: 10) + [3])
        command(receiver: 0x41, set: 9, id: 0xa8, payload: [0,4,2,0,0,0,0,0,0,0])
        lastRegister = .distantPast; lastKeep = .distantPast; lastFast = .distantPast
        event(.connecting)
    }
    private func tick() {
        guard running else { return }
        let now = Date()
        if !handshake {
            if now.timeIntervalSince(began) > 11 {
                fallbackOrFail("Kamera antwortet nicht auf die direkte Videoverbindung"); return
            }
            if now.timeIntervalSince(lastHandshake) > 0.35 { sendHandshake() }
            return
        }
        if !registered && now.timeIntervalSince(handshakeAt) > 0.6 { register() }
        ack()
        if !registered { return }
        if !pending.isEmpty && now.timeIntervalSince(lastResend) > 0.3 {
            lastResend = now
            for item in pending { send(item.packet) }
        }
        if !pending.isEmpty && now.timeIntervalSince(lastProgress) > 6 {
            fail("Direkte Kamera-Steuerung antwortet nicht"); return
        }
        if now.timeIntervalSince(lastRegister) > 2 {
            lastRegister = now
            command(receiver: 0x48, set: 0, id: 0x81, payload: appRecord(long: false), flags: 0x80)
            command(receiver: 0x48, set: 0, id: 0x82, payload: [0], flags: 0x80)
        }
        if now.timeIntervalSince(lastKeep) > 1 {
            lastKeep = now
            command(receiver: 0x28, set: 0, id: 0x88, payload: [0x17,0,0x46,0x23,0x7c,65,80,80,0,0,0,0,0,2])
        }
        if now.timeIntervalSince(lastFast) > 0.2 {
            lastFast = now; keepCounter &+= 1
            command(receiver: 0x48, set: 0, id: 0x4f, payload: [1,0,keepCounter/2,0,0,255,255,255,255])
        }
        if expectedPicture == nil && !picture.isEmpty && now.timeIntervalSince(lastFragment) > 0.006 {
            finishPicture()
        }
        if !haveKeyframe && now.timeIntervalSince(handshakeAt) > 18 {
            fail("Kein unterstütztes H.264-Livebild von der Kamera empfangen"); return
        }
        if haveKeyframe && now.timeIntervalSince(lastPicture) > 6 {
            fail("Direktes Kamerabild unterbrochen")
        }
    }
    private func receive(_ c: NWConnection) {
        c.receiveMessage { [weak self, weak c] data, _, _, error in
            guard let self, let c, self.connection === c, self.running else { return }
            if let data { self.handle(Array(data)) }
            if error != nil { self.fallbackOrFail("Direkter Videoempfang unterbrochen") }
            else if self.running && self.connection === c { self.receive(c) }
        }
    }
    private func handle(_ b: [UInt8]) {
        guard b.count >= 8, Int(b.cameraLE16(0) & 0x3fff) == b.count,
              b.prefix(7).reduce(UInt8(0), ^) == b[7],
              b.cameraLE16(2) == session else { return }
        lastPacket = Date()
        let seq = b.cameraLE16(4)
        switch b[6] {
        case 0:
            if !handshake { handshake = true; handshakeAt = Date() }
        case 1:
            guard handshake, b.count >= 28 else { return }
            if previousVideoSequence == nil { videoCursor = b.cameraLE16(10) }
            dataCursor = b.cameraLE16(18)
            extraCursor = b.cameraLE16(26)
            if let i = pending.firstIndex(where: { $0.seq == extraCursor }) {
                pending.removeFirst(i+1); lastProgress = Date()
            }
            if !registered {
                dataSequence = b.cameraLE16(8)
                register()
            }
            receiveCommands(b)
        case 2:
            guard handshake, b.count > 20 else { return }
            videoCursor = seq
            receiveVideo(Array(b.dropFirst(20)), sequence: seq)
        case 3:
            dataCursor = seq
            receiveCommands(b)
        default:
            if handshake { receiveCommands(b) }
        }
    }
    private func receiveCommands(_ b: [UInt8]) {
        for f in duml.receive(Data(b.dropFirst(8))) where f.receiver == 2 && f.flags & 0x80 == 0 {
            guard f.flags & 0x40 != 0 else { continue }
            let payload: [UInt8]
            if f.set == 0 && f.id == 0x81 { payload = appRecord(long: false) }
            else if f.set == 0 && f.id == 0x88 && f.payload.first == 0x19 { payload = [0x1a,0,0,0,0] }
            else { payload = [0] }
            command(receiver: f.sender, set: f.set, id: f.id, payload: payload, flags: 0x80, replyTo: f.sequence)
        }
    }
    private func receiveVideo(_ b: [UInt8], sequence: UInt16) {
        let now = Date()
        let gap = previousVideoSequence.map { $0 &+ 8 != sequence } ?? false
        previousVideoSequence = sequence
        let header = b.count >= 12 && b[0] == 0 && b[1] == 0 && b[2] == 1 && b[3] == 0xff
        if header {
            if expectedPicture == nil && !picture.isEmpty { finishPicture() }
            picture.removeAll(keepingCapacity: true)
            let size = Int(b.cameraLE32(4)), offset = Int(b[8] & 0x7f)
            guard (1...maxPicture).contains(size), [12,16].contains(offset), offset <= b.count else {
                expectedPicture = nil; droppedPicture = true; return
            }
            expectedPicture = size; droppedPicture = false
            picture.append(contentsOf: b.dropFirst(offset))
        } else {
            if expectedPicture == nil && now.timeIntervalSince(lastFragment) > 0.006 {
                if !picture.isEmpty { finishPicture() }
                droppedPicture = false
            } else if gap {
                picture.removeAll(keepingCapacity: true); droppedPicture = true
            }
            if !droppedPicture { picture.append(contentsOf: b) }
        }
        lastFragment = now
        if picture.count > maxPicture { picture.removeAll(); expectedPicture = nil; droppedPicture = true }
        if let n = expectedPicture, picture.count >= n {
            if picture.count > n { picture.removeLast(picture.count - n) }
            finishPicture()
        }
    }
    private func finishPicture() {
        let bytes = picture
        picture.removeAll(keepingCapacity: true); expectedPicture = nil
        guard !droppedPicture, !bytes.isEmpty else { return }
        var starts: [(Int,Int)] = []
        var i = 0
        while i + 3 <= bytes.count {
            if bytes[i] == 0 && bytes[i+1] == 0 {
                if bytes[i+2] == 1 { starts.append((i,3)); i += 3; continue }
                if i+3 < bytes.count && bytes[i+2] == 0 && bytes[i+3] == 1 {
                    starts.append((i,4)); i += 4; continue
                }
            }
            i += 1
        }
        guard !starts.isEmpty else { return }
        var body: [UInt8] = [0x27,1,0,0,0]
        var keyframe = false, vcl = false
        for j in starts.indices {
            let from = starts[j].0 + starts[j].1
            let end = j+1 < starts.count ? starts[j+1].0 : bytes.count
            guard from < end else { continue }
            let nal = Array(bytes[from..<end])
            let type = nal[0] & 0x1f
            if type == 7 { sps = nal }
            else if type == 8 { pps = nal }
            else if type == 1 || type == 5 {
                keyframe = keyframe || type == 5; vcl = true
                body += [UInt8].cameraBE32(UInt32(nal.count)) + nal
            }
            // Only H.264 VCL + parameter sets are needed for the preview;
            // skip vendor SEI/AUD and never pass partial NAL units.
        }
        guard let sps, let pps, sps.count >= 4, sps.count <= 65535, pps.count <= 65535 else { return }
        var avcc: [UInt8] = [0x17,0,0,0,0,1,sps[1],sps[2],sps[3],255,225]
        avcc += [UInt8(sps.count >> 8),UInt8(sps.count & 255)] + sps
        avcc += [1,UInt8(pps.count >> 8),UInt8(pps.count & 255)] + pps
        let cfg = Data(avcc)
        let ts = UInt32(max(0,min(Double(UInt32.max),Date().timeIntervalSince(began)*1000)))
        if config != cfg {
            if config == nil { event(.publishing) }
            config = cfg; haveKeyframe = false
            event(.video(ts,cfg))
        }
        guard vcl, keyframe || haveKeyframe else { return }
        if keyframe { haveKeyframe = true; body[0] = 0x17 }
        lastPicture = Date()
        event(.video(ts,Data(body)))
    }
}
