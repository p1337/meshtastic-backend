import Foundation
import Network
import Darwin

/// A one-camera RTMP ingest endpoint running only on explicit request.
/// The random publish key is scoped to the current listener session.
final class CameraRTMPServer {
    enum Event {
        case listening
        case connecting
        case publishing
        case video(UInt32, Data)
        case disconnected(String)
        case failure(String)
    }

    private let queue = DispatchQueue(label: "de.p1337.camera.rtmp", qos: .userInitiated)
    private var listener: NWListener?
    private var peer: CameraRTMPPeer?
    private let key: String
    private let event: (Event) -> Void
    static let port: UInt16 = 1935

    init(key: String, event: @escaping (Event) -> Void) {
        self.key = key
        self.event = event
    }

    func start() {
        queue.async { [weak self] in self?.openListener() }
    }

    func stop() {
        queue.async { [self] in
            let current = peer
            peer = nil
            current?.close()
            listener?.cancel()
            listener = nil
        }
    }

    private func openListener() {
        guard listener == nil, let port = NWEndpoint.Port(rawValue: Self.port) else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let socket = try NWListener(using: parameters, on: port)
            listener = socket
            socket.stateUpdateHandler = { [weak self, weak socket] state in
                guard let self, self.listener === socket else { return }
                switch state {
                case .ready: self.event(.listening)
                case .failed(let error):
                    self.event(.failure(error.localizedDescription))
                    self.stop()
                case .waiting(let error):
                    self.event(.failure("WLAN: " + error.localizedDescription))
                default: break
                }
            }
            socket.newConnectionHandler = { [weak self] connection in
                guard let self, self.peer == nil else { connection.cancel(); return }
                let candidate = CameraRTMPPeer(connection: connection, key: self.key, queue: self.queue)
                self.peer = candidate
                self.event(.connecting)
                candidate.event = { [weak self, weak candidate] event in
                    guard let self, self.peer === candidate else { return }
                    if case .disconnected = event { self.peer = nil }
                    self.event(event)
                }
                candidate.start()
            }
            socket.start(queue: queue)
        } catch { event(.failure(error.localizedDescription)) }
    }

    /// The user copies an actual local WLAN or hotspot address into the
    /// camera's publisher. No private iOS Wi-Fi scan APIs or WAN service.
    static func localAddresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var result: [(String,String)] = []
        var item: UnsafeMutablePointer<ifaddrs>? = first
        while let next = item {
            defer { item = next.pointee.ifa_next }
            let name = String(cString: next.pointee.ifa_name)
            guard (name.hasPrefix("en") || name.hasPrefix("bridge") || name.hasPrefix("ap")),
                  let addr = next.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET),
                  (next.pointee.ifa_flags & UInt32(IFF_UP)) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host,
                                     socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            guard status == 0 else { continue }
            let ip = String(cString: host)
            let octets = ip.split(separator: ".").compactMap { Int($0) }
            guard octets.count == 4,
                  octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
                  || (octets[0] == 192 && octets[1] == 168)
                  || (octets[0] == 169 && octets[1] == 254) else { continue }
            result.append((name,ip))
        }
        let sorted = result.sorted {
            let a = $0.0 == "en0" ? 0 : 1, b = $1.0 == "en0" ? 0 : 1
            return a == b ? $0.1 < $1.1 : a < b
        }
        var seen = Set<String>()
        return sorted.map(\.1).filter { seen.insert($0).inserted }
    }
}

private final class CameraRTMPPeer {
    let connection: NWConnection
    let key: String
    let queue: DispatchQueue
    var event: ((CameraRTMPServer.Event) -> Void)?
    private var handshake = Data()
    private var stage = 0
    private var decoder = CameraRTMPDecoder()
    private var connected = false
    private var published = false
    private var closed = false
    private var outgoingChunk = 128
    private var received: UInt64 = 0
    private var acknowledged: UInt64 = 0
    private var acknowledgementWindow: UInt64 = 1_000_000
    private var lastReceive = Date()
    private let created = Date()
    private var watchdog: DispatchSourceTimer?

    init(connection: NWConnection, key: String, queue: DispatchQueue) {
        self.connection = connection
        self.key = key
        self.queue = queue
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: self.read()
            case .failed(let error): self.close(error.localizedDescription)
            case .cancelled: self.close()
            default: break
            }
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if Date().timeIntervalSince(self.lastReceive) > 12 ||
               (!self.published && Date().timeIntervalSince(self.created) > 20) {
                self.close("Zeitüberschreitung beim Kamerastream")
            }
        }
        watchdog = timer
        timer.resume()
        connection.start(queue: queue)
    }

    func close(_ reason: String = "Kamerastream getrennt") {
        guard !closed else { return }
        closed = true
        watchdog?.cancel(); watchdog = nil
        connection.stateUpdateHandler = nil
        connection.cancel()
        event?(.disconnected(reason))
        event = nil
    }

    private func read() {
        guard !closed else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, ended, error in
            guard let self, !self.closed else { return }
            if let data, !data.isEmpty {
                self.lastReceive = Date()
                do { try self.consume(data) }
                catch { self.close("Ungültiger oder nicht unterstützter RTMP-Stream"); return }
            }
            if let error { self.close(error.localizedDescription) }
            else if ended { self.close() }
            else { self.read() }
        }
    }

    private func consume(_ data: Data) throws {
        if stage == 2 { try chunks(data); return }
        handshake.append(data)
        guard handshake.count <= 128 * 1024 else { throw CameraWireError.limit }
        if stage == 0, handshake.count >= 1537 {
            let request = Array(handshake.prefix(1537))
            guard request[0] == 3 else { throw CameraWireError.unsupported }
            var s1 = [UInt8](repeating: 0, count: 1536)
            for i in 8..<s1.count { s1[i] = UInt8.random(in: 0...255) }
            // RTMP simple handshake: S0, S1 and echo of the client C1.
            sendRaw(Data([3] + s1 + request.dropFirst()))
            handshake = Data(handshake.dropFirst(1537))
            stage = 1
        }
        if stage == 1, handshake.count >= 1536 {
            let rest = Data(handshake.dropFirst(1536))
            handshake.removeAll()
            stage = 2
            if !rest.isEmpty { try chunks(rest) }
        }
    }

    private func chunks(_ data: Data) throws {
        received += UInt64(data.count)
        for message in try decoder.receive(data) {
            guard !closed else { break }
            let b = [UInt8](message.body)
            switch message.type {
            case 5:
                if b.count == 4 { acknowledgementWindow = max(65536, UInt64(b.cameraBE32(0))) }
            case 4:
                if b.count >= 6, b[0] == 0, b[1] == 6 {
                    send(type: 4, body: Data([0,7] + Array(b[2..<6])), channel: 2)
                }
            case 20:
                try command(message.body, stream: message.stream)
            case 17:
                guard b.first == 0 else { throw CameraWireError.unsupported }
                try command(Data(b.dropFirst()), stream: message.stream)
            case 9:
                if published, message.stream == 1 { event?(.video(message.timestamp, message.body)) }
            default:
                break // Audio and metadata deliberately not decoded in v1.
            }
        }
        if received - acknowledged >= acknowledgementWindow {
            send(type: 3, body: Data([UInt8].cameraBE32(UInt32(truncatingIfNeeded: received))), channel: 2)
            acknowledged = received
        }
    }

    private func command(_ data: Data, stream: UInt32) throws {
        let values = try CameraAMF.decode(data)
        guard let name = values.first?.string else { throw CameraWireError.malformed }
        let transaction = values.count > 1 ? values[1].number ?? 0 : 0
        switch name {
        case "connect":
            guard !connected, values.count > 2,
                  let app = values[2].fields?["app"]?.string,
                  app.split(separator: "?").first == "live" else {
                status(code: "NetConnection.Connect.Rejected", level: "error", description: "Use the local /live endpoint.", stream: 0)
                close("Falscher RTMP-Anwendungspfad")
                return
            }
            connected = true
            send(type: 5, body: Data([UInt8].cameraBE32(2_500_000)), channel: 2)
            send(type: 6, body: Data([UInt8].cameraBE32(2_500_000) + [2]), channel: 2)
            send(type: 1, body: Data([UInt8].cameraBE32(4096)), channel: 2)
            outgoingChunk = 4096
            respond([.string("_result"), .number(transaction),
                     .object(["fmsVer": .string("FMS/3,5,7,7009"), "capabilities": .number(31)]),
                     .object(["level": .string("status"), "code": .string("NetConnection.Connect.Success"),
                              "description": .string("Connection accepted"), "objectEncoding": .number(0)])])
        case "releaseStream", "FCPublish":
            guard connected else { throw CameraWireError.malformed }
            if transaction != 0 { respond([.string("_result"), .number(transaction), .null, .null]) }
        case "createStream":
            guard connected else { throw CameraWireError.malformed }
            respond([.string("_result"), .number(transaction), .null, .number(1)])
        case "publish":
            guard connected, !published, stream == 1, values.count >= 4, values[3].string == key else {
                status(code: "NetStream.Publish.BadName", level: "error", description: "Incorrect publish key.", stream: stream)
                close("Kamera abgelehnt: falscher Stream-Schlüssel")
                return
            }
            published = true
            send(type: 4, body: Data([0,0] + [UInt8].cameraBE32(1)), channel: 2)
            status(code: "NetStream.Publish.Start", level: "status", description: "Local camera connected.", stream: 1)
            event?(.publishing)
        case "deleteStream", "closeStream", "FCUnpublish":
            close()
        case "getStreamLength":
            respond([.string("_result"), .number(transaction), .null, .number(0)])
        default:
            if transaction != 0 { respond([.string("_result"), .number(transaction), .null, .null]) }
        }
    }

    private func status(code: String, level: String, description: String, stream: UInt32) {
        respond([.string("onStatus"), .number(0), .null,
                  .object(["code": .string(code), "level": .string(level), "description": .string(description)])],
                 stream: stream)
    }

    private func respond(_ values: [CameraAMF], stream: UInt32 = 0) {
        send(type: 20, body: CameraAMF.encode(values), stream: stream)
    }

    private func send(type: UInt8, body: Data, stream: UInt32 = 0, channel: UInt8 = 3) {
        sendRaw(CameraRTMPDecoder.encode(CameraRTMPMessage(timestamp: 0, type: type, stream: stream, body: body),
                                        channel: channel, chunkSize: outgoingChunk))
    }

    private func sendRaw(_ data: Data) {
        guard !closed else { return }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let error { self?.close(error.localizedDescription) }
        })
    }
}
