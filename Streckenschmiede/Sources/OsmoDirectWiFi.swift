import Foundation
import Combine
import Network
import NetworkExtension

/// Experimental DJI Mimo-style Wi-Fi negotiation; independent of the existing
/// R SDK remote. A successful Wi-Fi configuration is NOT a live video signal.
final class OsmoDirectWiFi: ObservableObject {
    enum Phase: Equatable {
        case idle, arming, pairing, approval, ssid, password, activating, joining, checking, connected, failed
        var busy: Bool { self != .idle && self != .connected && self != .failed }
    }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var status = "Kamera-WLAN noch nicht eingerichtet"
    private var token = UUID()
    private var sendBytes: ((Data) -> Void)?
    private var decoder = OsmoDumlDecoder()
    private var seq: UInt16 = 0
    private var awaited: UInt16?
    private var ssid: String?
    private var password: String?
    private var keepalive: Timer?
    private var probe: NWConnection?
    private var joinRequested = false
    private var identity: String {
        let key = "bikeXerciseOsmoWiFiIdentity"
        if let saved = UserDefaults.standard.string(forKey: key) { return saved }
        let value = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(value, forKey: key)
        return value
    }

    func prepare(send: @escaping (Data) -> Void) {
        cancel()
        sendBytes = send
        transition(.arming, "Kamera-WLAN wird vorbereitet …", timeout: 8)
    }

    func armed() {
        guard phase == .arming else { return }
        transmit(receiver: 0xf0, set: 0, id: 0x2b, payload: [4,0])
        later(0.3) { [weak self] in
            guard let self, self.phase == .arming,
                  let a = OsmoDumlFrame.pack(self.identity),
                  let b = OsmoDumlFrame.pack("osmo") else { return }
            self.transition(.pairing, "WLAN-Zugriff wird angefordert …", timeout: 12)
            self.awaited = self.transmit(set: 7, id: 0x45, payload: a+b)
        }
    }

    func receive(_ data: Data) {
        guard phase.busy || phase == .connected else { return }
        for f in decoder.receive(data) { handle(f) }
    }

    private func handle(_ f: OsmoDumlFrame) {
        guard f.receiver == 2 else { return }
        if f.set != 7 {
            if f.flags & 0xc0 == 0x40 {
                let payload: [UInt8]
                if f.set == 0 && f.id == 0x81 {
                    payload = [0,65,80,80] + Array(repeating: 0, count: 37) +
                        [2] + Array(repeating: 0, count: 8) + [2,8] + Array(repeating: 0, count: 10)
                } else { payload = f.payload }
                sendBytes?(OsmoDumlFrame(sender: 2, receiver: f.sender, sequence: f.sequence,
                           flags: 0xc0, set: f.set, id: f.id, payload: payload).encode())
            }
            return
        }
        if f.id == 0x46, f.flags & 0x80 == 0, phase == .approval || phase == .pairing {
            let ack = OsmoDumlFrame(sender: 2, receiver: f.sender, sequence: f.sequence,
                                    flags: 0xc0, set: 7, id: 0x46, payload: [0])
            sendBytes?(ack.encode())
            if f.payload.first == 1 { approved() }
            else { fail("WLAN-Freigabe an der Kamera abgelehnt") }
            return
        }
        guard f.flags & 0x80 != 0, f.sequence == awaited else { return }
        switch (phase, f.id) {
        case (.pairing, 0x45):
            if f.payload == [0,1] { approved() }
            else if f.payload == [0,2] {
                transition(.approval, "Bitte WLAN-Zugriff auf der Kamera bestätigen", timeout: 50)
            } else { fail("Kamera hat WLAN-Kopplung nicht bestätigt") }
        case (.ssid, 0x07):
            guard let value = OsmoDumlFrame.unpackReply(f.payload),
                  !value.isEmpty, value.utf8.count <= 32 else {
                fail("Kamera hat keinen gültigen WLAN-Namen geliefert"); return
            }
            ssid = value
            transition(.password, "WLAN-Zugangsdaten werden gelesen …", timeout: 10)
            later(0.5) { [weak self] in
                guard let self, self.phase == .password else { return }
                self.awaited = self.transmit(set: 7, id: 0x0e)
            }
        case (.password, 0x0e):
            guard let value = OsmoDumlFrame.unpackReply(f.payload), (8...63).contains(value.utf8.count),
                  let ssid, let a = OsmoDumlFrame.pack(ssid), let b = OsmoDumlFrame.pack(value) else {
                fail("Kamera hat keinen gültigen WLAN-Zugang geliefert"); return
            }
            password = value
            transition(.activating, "Kamera-WLAN wird eingeschaltet …", timeout: 12)
            later(0.5) { [weak self] in
                guard let self, self.phase == .activating else { return }
                self.awaited = self.transmit(set: 7, id: 0x47, payload: a+b)
            }
        case (.activating, 0x47):
            guard f.payload == [0,0] else { fail("Kamera konnte WLAN nicht einschalten"); return }
            transition(.joining, "Warte, bis das Kamera-WLAN bereit ist …", timeout: 75)
            later(15) { [weak self] in self?.join() }
        default: break
        }
    }

    private func approved() {
        transition(.ssid, "Kamera-WLAN wird gesucht …", timeout: 12)
        transmit(receiver: 0xf0, set: 0, id: 0x2b, payload: [1,1])
        keepalive?.invalidate()
        keepalive = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.transmit(receiver: 0xf0, set: 0, id: 0x2b, payload: [1,1])
        }
        later(0.3) { [weak self] in
            guard let self, self.phase == .ssid else { return }
            self.transmit(receiver: 0x1c, set: 0x53, id: 0x10, payload: [0,0,0,0])
        }
        later(0.9) { [weak self] in
            guard let self, self.phase == .ssid else { return }
            self.awaited = self.transmit(set: 7, id: 7)
        }
    }

    private func join() {
        guard phase == .joining, !joinRequested, let ssid, let password else { return }
        joinRequested = true
        status = "Bitte WLAN-Verbindung am iPhone bestätigen, falls gefragt"
        let config = NEHotspotConfiguration(ssid: ssid, passphrase: password, isWEP: false)
        // Temporary accessory connection; never persist or log the passphrase.
        config.joinOnce = true
        self.password = nil
        let attempt = token
        NEHotspotConfigurationManager.shared.apply(config) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.token == attempt, self.phase == .joining else { return }
                if let error = error as NSError?,
                   !(error.domain == NEHotspotConfigurationErrorDomain &&
                     error.code == NEHotspotConfigurationError.alreadyAssociated.rawValue) {
                    self.fail("iPhone konnte Kamera-WLAN nicht verbinden (Code \(error.code)).")
                    return
                }
                self.verifyCamera()
            }
        }
    }

    private func verifyCamera() {
        transition(.checking, "Direkte WLAN-Verbindung zur Kamera wird geprüft …", timeout: 12)
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .wifi
        let connection = NWConnection(host: "192.168.2.1", port: 7001, using: parameters)
        probe = connection
        let attempt = token
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, self.token == attempt else { return }
            switch state {
            case .ready:
                guard self.phase == .checking else { return }
                guard let a = OsmoDumlFrame.pack(self.identity), let b = OsmoDumlFrame.pack("osmo") else {
                    self.fail("WLAN-Sitzung konnte nicht vorbereitet werden"); return
                }
                let poke = OsmoDumlFrame(sender: 2, receiver: 7, sequence: 0xa000,
                                         flags: 0x40, set: 7, id: 0x45, payload: a+b).encode()
                self.probe?.send(content: poke, completion: .contentProcessed { [weak self] error in
                    guard let self, self.token == attempt, self.phase == .checking else { return }
                    if error != nil { self.fail("Kamera-WLAN-Sitzung konnte nicht geöffnet werden"); return }
                    self.later(0.4) { [weak self] in
                        guard let self, self.phase == .checking else { return }
                        self.probe?.stateUpdateHandler = nil
                        self.probe?.cancel(); self.probe = nil
                        self.transition(.connected, "Kamera-WLAN erreicht – Livebild wird gestartet …")
                    }
                })
            case .failed:
                self.fail("Kamera über WLAN nicht erreichbar")
            default: break
            }
        }
        connection.start(queue: .main)
    }

    func transportLost() {
        keepalive?.invalidate(); keepalive = nil
        sendBytes = nil
        if phase.busy && phase != .joining && phase != .checking {
            fail("Bluetooth-Verbindung während WLAN-Einrichtung verloren")
        }
    }

    func fail(_ message: String) {
        cancel()
        transition(.failed, message)
    }

    func cancel() {
        token = UUID()
        keepalive?.invalidate(); keepalive = nil
        probe?.stateUpdateHandler = nil
        probe?.cancel(); probe = nil
        sendBytes = nil
        decoder = OsmoDumlDecoder()
        ssid = nil; password = nil; awaited = nil; joinRequested = false
        transition(.idle, "Kamera-WLAN noch nicht eingerichtet")
    }

    private func transition(_ next: Phase, _ text: String, timeout: Double? = nil) {
        phase = next; status = text
        if let timeout {
            later(timeout) { [weak self] in
                guard let self, self.phase == next else { return }
                self.fail("Kamera-WLAN: Zeitüberschreitung – Bluetooth-Steuerung bleibt verfügbar")
            }
        }
    }

    private func later(_ seconds: Double, _ action: @escaping () -> Void) {
        let attempt = token
        DispatchQueue.main.asyncAfter(deadline: .now()+seconds) { [weak self] in
            guard self?.token == attempt else { return }
            action()
        }
    }

    @discardableResult private func transmit(receiver: UInt8 = 7, set: UInt8, id: UInt8,
                                              payload: [UInt8] = []) -> UInt16 {
        seq &+= 1
        sendBytes?(OsmoDumlFrame(sender: 2, receiver: receiver, sequence: seq, flags: 0x40,
                                 set: set, id: id, payload: payload).encode())
        return seq
    }
}
