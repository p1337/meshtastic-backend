import Foundation
import Combine
import CoreBluetooth
import NetworkExtension

/// Direct Action 5 Pro setup: confirmed BLE pairing, read the camera's
/// own access-point credentials, request iOS association, release BLE,
/// and open the native preview channel. Never switch camera recording mode.

final class OsmoDirectLive: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Phase: Equatable {
        case idle, scanning, chooseDevice, connecting, pairing, approval
        case credentials, joiningWiFi, manualWiFi, connectingVideo, streaming, failed
    }
    enum Event {
        case status(String)
        case video(UInt32, Data)
        case failure(String)
    }
    var event: ((Event) -> Void)?
    struct Device: Identifiable {
        let id: UUID
        let name: String
        let rssi: Int
    }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var devices: [Device] = []
    @Published private(set) var status = "Kamera einschalten"
    @Published private(set) var cameraName: String?
    @Published private(set) var networkName: String?
    private var central: CBCentralManager?
    private var found: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var output: CBCharacteristic?
    private var input: CBCharacteristic?
    private var decoder = OsmoMediaDecoder()
    private var sequence: UInt16 = 0x8000
    private var waiting: (UInt16, UInt8, UInt8)?
    private var epoch = UUID()
    private var deadline: DispatchWorkItem?
    private var outgoing: [Data] = []
    private var pumping = false
    private var accessPointPassword: String?
    private var link: OsmoAPVideoLink?
    private var rememberedOnly = false
    var hasRememberedCamera: Bool {
        get { UserDefaults.standard.string(forKey: "bikeXerciseLastMediaCamera") != nil }
    }
    private var arming = false
    private var handshakeStarted = false
    private let service = CBUUID(string: "FFF0")
    private let notifyID = CBUUID(string: "FFF4")
    private let writeID = CBUUID(string: "FFF5")

    var busy: Bool {
        switch phase {
        case .scanning,.connecting,.pairing,.approval,.credentials,.joiningWiFi,.connectingVideo: return true
        default: return false
        }
    }

    private var identifier: String {
        let key = "bikeXerciseOsmoMediaIdentity"
        if let value = UserDefaults.standard.string(forKey: key), value.count == 32 { return value }
        let value = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        UserDefaults.standard.set(value, forKey: key)
        return value
    }

    func begin(preferWiFi: Bool = false, rememberedOnly: Bool = false) {
        guard phase == .idle || phase == .failed else { return }
        cleanup()
        self.rememberedOnly = rememberedOnly
        epoch = UUID()
        if preferWiFi && hasRememberedCamera && hasCameraSubnet {
            status = "Bekannte Kamera: WLAN-Livebild wiederherstellen …"
            startPreview()
            return
        }
        phase = .scanning
        status = "Bluetooth: DJI Action 5 Pro suchen …"
        devices = []; found = [:]
        timeout(after: 15) { [weak self] in self?.fail("Bluetooth nicht verfügbar. Freigabe und Kamera prüfen.") }
        if let central { centralManagerDidUpdateState(central) }
        else { central = CBCentralManager(delegate: self, queue: .main) }
    }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard phase == .scanning else { return }
        switch central.state {
        case .poweredOn:
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            timeout(after: 5) { [weak self] in self?.finishScan() }
        case .poweredOff: fail("Bluetooth einschalten und erneut versuchen.")
        case .unauthorized: fail("Bluetooth-Freigabe in den iPhone-Einstellungen erlauben.")
        case .unsupported: fail("Bluetooth LE wird nicht unterstützt.")
        default: break
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard phase == .scanning || phase == .chooseDevice else { return }
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let normal = name.lowercased().filter { $0.isLetter || $0.isNumber }
        let b = Array((advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data) ?? Data())
        let legacy = b.count >= 4 && b[0] == 0xaa && b[1] == 0x08 && b[2] == 0x15 && b[3] == 0
        let modern = b.count >= 14 && b[0] == 0xaa && b[1] == 0x08 && b[7] & 4 != 0 && b.cameraLE16(12) == 235
        guard legacy || modern || normal.contains("osmoaction5pro") else { return }
        found[peripheral.identifier] = peripheral
        let item = Device(id: peripheral.identifier, name: name.isEmpty ? "DJI Osmo Action 5 Pro" : name, rssi: RSSI.intValue)
        if let index = devices.firstIndex(where: { $0.id == item.id }) { devices[index] = item }
        else if devices.count < 20 { devices.append(item) }
    }
    private func finishScan() {
        guard phase == .scanning else { return }
        central?.stopScan()
        if let saved = UserDefaults.standard.string(forKey: "bikeXerciseLastMediaCamera"),
           let device = devices.first(where: { $0.id.uuidString == saved }) {
            connect(device.id)
        } else if rememberedOnly && hasRememberedCamera {
            fail("Bekannte Kamera noch nicht erreichbar – erneute Suche folgt.")
        } else if devices.count == 1, let device = devices.first { connect(device.id) }
        else if devices.isEmpty { fail("Keine Action 5 Pro gefunden. Kamera einschalten, Mimo schließen und erneut suchen.") }
        else {
            phase = .chooseDevice; status = "Gewünschte Kamera auswählen"
        }
    }
    func connect(_ id: UUID) {
        guard phase == .scanning || phase == .chooseDevice, let device = found[id] else { return }
        central?.stopScan()
        phase = .connecting
        cameraName = devices.first(where: { $0.id == id })?.name
        status = "Bluetooth wird verbunden …"
        peripheral = device
        device.delegate = self
        central?.connect(device)
        timeout(after: 18) { [weak self] in self?.fail("Bluetooth-Verbindung fehlgeschlagen.") }
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { return }
        peripheral.discoverServices([service])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        fail("Bluetooth-Verbindung fehlgeschlagen.")
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        if phase == .joiningWiFi || phase == .manualWiFi {
            releaseBluetooth()
            return
        }
        fail("Bluetooth getrennt, bevor WLAN-Daten empfangen wurden. Kamera eingeschaltet lassen und erneut verbinden.")
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == self.service }) else {
            fail("DJI-Mediendienst nicht gefunden."); return
        }
        peripheral.discoverCharacteristics([notifyID,writeID], for: service)
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil,
              let input = service.characteristics?.first(where: { $0.uuid == notifyID }),
              let output = service.characteristics?.first(where: { $0.uuid == writeID }),
              output.properties.contains(.writeWithoutResponse) else {
            fail("DJI-Bluetooth-Datenkanal nicht verfügbar."); return
        }
        self.input = input; self.output = output
        peripheral.setNotifyValue(true, for: input)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, !handshakeStarted else { return }
        guard error == nil, characteristic.isNotifying else {
            fail("Kamera-Benachrichtigungen nicht verfügbar."); return
        }
        if characteristic.uuid == notifyID, let output,
           output.properties.contains(.notify) || output.properties.contains(.indicate) {
            peripheral.setNotifyValue(true, for: output)
            return
        }
        if let input, input.properties.contains(.write) {
            arming = true
            peripheral.writeValue(Data([1,0]), for: input, type: .withResponse)
        } else { startHandshake() }
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, arming, characteristic.uuid == notifyID else { return }
        arming = false
        // Some firmwares do not implement this optional arm operation.
        startHandshake()
    }
    private func startHandshake() {
        guard !handshakeStarted else { return }
        handshakeStarted = true
        phase = .pairing; status = "Kamera-Kopplung wird vorbereitet …"
        let token = epoch
        DispatchQueue.main.asyncAfter(deadline: .now()+0.20) { [weak self] in
            guard let self, self.epoch == token, self.phase == .pairing else { return }
            self.send(receiver: 0xf0, set: 0, id: 0x2b, body: [4,0], wait: false)
            DispatchQueue.main.asyncAfter(deadline: .now()+0.18) { [weak self] in
                guard let self, self.epoch == token, self.phase == .pairing else { return }
                self.sendPairing()
            }
        }
        timeout(after: 45) { [weak self] in self?.fail("Kopplung nicht bestätigt. Bitte Kamera prüfen.") }
    }
    private func sendPairing() {
        guard let payload = try? OsmoMediaCommands.pairing(identifier: identifier) else {
            fail("Kopplungskennung ungültig."); return
        }
        send(receiver: 7, set: 7, id: 0x45, body: payload)
        let token = epoch
        DispatchQueue.main.asyncAfter(deadline: .now()+3) { [weak self] in
            guard let self, self.epoch == token, self.phase == .pairing else { return }
            self.send(receiver: 7, set: 7, id: 0x45, body: payload)
        }
    }
    private func paired() {
        guard phase == .pairing || phase == .approval else { return }
        deadline?.cancel(); deadline = nil; waiting = nil
        if let id = peripheral?.identifier.uuidString { UserDefaults.standard.set(id, forKey: "bikeXerciseLastMediaCamera") }
        phase = .credentials
        status = "Bluetooth verbunden. Kameranetz wird automatisch gelesen …"
        let token = epoch
        DispatchQueue.main.asyncAfter(deadline: .now()+0.15) { [weak self] in
            guard let self, self.epoch == token, self.phase == .credentials else { return }
            self.send(receiver: 0xf0, set: 0, id: 0x2b, body: [1,1], wait: false)
            self.send(receiver: 0x1c, set: 0x53, id: 0x10, body: [0,0,0,0], wait: false)
            DispatchQueue.main.asyncAfter(deadline: .now()+0.85) { [weak self] in
                guard let self, self.epoch == token, self.phase == .credentials else { return }
                self.requestSSID()
            }
        }
        timeout(after: 15) { [weak self] in self?.fail("Kamera hat keine WLAN-Daten geliefert. Mimo schließen und erneut verbinden.") }
    }

    private func requestSSID() {
        send(receiver: 7, set: 7, id: 7, body: [])
        let token = epoch
        DispatchQueue.main.asyncAfter(deadline: .now()+2.5) { [weak self] in
            guard let self, self.epoch == token, self.phase == .credentials, self.networkName == nil else { return }
            self.send(receiver: 7, set: 7, id: 7, body: [])
        }
    }

    private func requestPassword() {
        send(receiver: 7, set: 7, id: 0x0e, body: [])
        let token = epoch
        DispatchQueue.main.asyncAfter(deadline: .now()+2.5) { [weak self] in
            guard let self, self.epoch == token, self.phase == .credentials, self.accessPointPassword == nil else { return }
            self.send(receiver: 7, set: 7, id: 0x0e, body: [])
        }
    }

    /// The accessory's own credentials are used only for the current
    /// association. They never enter preferences, logs or a remote service.
    private func joinAccessPoint() {
        guard phase == .credentials, let ssid = networkName, let password = accessPointPassword,
              !ssid.isEmpty, ssid.utf8.count <= 32, (8...63).contains(password.utf8.count) else {
            fail("Die Kamera hat ungültige WLAN-Daten geliefert."); return
        }
        deadline?.cancel(); deadline = nil
        phase = .joiningWiFi
        status = "WLAN-Daten automatisch gelesen. iPhone mit Kamera verbinden …"
        let token = epoch
        // Already joined: no additional system prompt or password entry.
        if hasCameraSubnet {
            releaseBluetooth()
            accessPointPassword = nil
            waitForCameraNetwork(token: token)
            return
        }
        let config = NEHotspotConfiguration(ssid: ssid, passphrase: password, isWEP: false)
        // A persistent, user-approved iOS configuration survives app
        // switches, device sleep and a restarted application. The system,
        // not our app, stores the Wi-Fi credentials.
        config.joinOnce = false
        // Unlike a persistent Bluetooth remote, the native preview needs
        // the BLE session to be fully released before starting UDP.
        NEHotspotConfigurationManager.shared.apply(config) { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.epoch == token, self.phase == .joiningWiFi else { return }
                self.releaseBluetooth()
                if let error {
                    let ns = error as NSError
                    if ns.domain == NEHotspotConfigurationErrorDomain &&
                       ns.code == NEHotspotConfigurationError.alreadyAssociated.rawValue {
                        self.accessPointPassword = nil
                        self.waitForCameraNetwork(token: token)
                        return
                    }
                    // If the existing signing profile does not permit the
                    // capability, the user may join this exact SSID manually.
                    // Never treat a generic local Wi-Fi address as success.
                    self.phase = .manualWiFi
                    self.status = "iOS konnte das Kameranetz nicht automatisch verbinden (\(ns.code)). In den WLAN-Einstellungen das angezeigte Kameranetz wählen."
                    self.deadline?.cancel(); self.deadline = nil
                } else {
                    self.accessPointPassword = nil
                    self.waitForCameraNetwork(token: token)
                }
            }
        }
        timeout(after: 65) { [weak self] in
            guard let self, self.phase == .joiningWiFi else { return }
            self.releaseBluetooth()
            self.phase = .manualWiFi
            self.status = "WLAN-Bestätigung ausstehend. Bitte das Kameranetz in den iPhone-Einstellungen prüfen."
        }
    }

    var hasCameraSubnet: Bool {
        CameraRTMPServer.localAddresses().contains {
            $0.hasPrefix("192.168.2.") && $0 != "192.168.2.1"
        }
    }

    /// Never persisted. Explicit user action can copy the camera's password
    /// into a local, expiring clipboard for the iOS-settings fallback.
    var manualPassword: String? { phase == .manualWiFi ? accessPointPassword : nil }

    func continueAfterManualWiFi() {
        guard phase == .manualWiFi else { return }
        releaseBluetooth()
        phase = .joiningWiFi
        status = "Kameranetz wird geprüft …"
        waitForCameraNetwork(token: epoch)
    }

    private func waitForCameraNetwork(token: UUID) {
        deadline?.cancel(); deadline = nil
        status = "Kamera-WLAN wird geprüft …"
        let expires = Date().addingTimeInterval(18)
        // The camera needs a few seconds to notice that BLE was released.
        DispatchQueue.main.asyncAfter(deadline: .now()+4) { [weak self] in
            self?.pollCameraNetwork(token: token, expires: expires)
        }
    }

    private func pollCameraNetwork(token: UUID, expires: Date) {
        guard epoch == token, phase == .joiningWiFi else { return }
        if hasCameraSubnet {
            accessPointPassword = nil
            startPreview(); return
        }
        if Date() >= expires {
            phase = .manualWiFi
            status = "Kamera-WLAN noch nicht erreichbar. Das iPhone muss mit dem eigenen Osmo-WLAN verbunden sein."
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now()+0.5) { [weak self] in
            self?.pollCameraNetwork(token: token, expires: expires)
        }
    }

    private func startPreview() {
        phase = .connectingVideo
        status = "WLAN verbunden. DJI-Livebild wird angefordert …"
        let token = epoch
        let link = OsmoAPVideoLink(pairingIdentifier: identifier) { [weak self] event in
            DispatchQueue.main.async {
                guard let self, self.epoch == token else { return }
                switch event {
                case .status(let status):
                    self.status = status; self.event?(.status(status))
                case .video(let timestamp, let body):
                    self.event?(.video(timestamp, body))
                case .failure(let message):
                    self.fail(message)
                }
            }
        }
        self.link = link
        link.start()
        timeout(after: 35) { [weak self] in
            guard let self, self.phase == .connectingVideo else { return }
            self.fail("Kein dekodierbares Livebild empfangen. Kamera erneut verbinden.")
        }
    }

    func confirmVideo() {
        guard phase == .connectingVideo || phase == .streaming else { return }
        deadline?.cancel(); deadline = nil
        if phase != .streaming { phase = .streaming }
        if status != "DJI-Livebild verbunden" { status = "DJI-Livebild verbunden" }
    }

    /// Retire the dead UDP session without forgetting the camera or removing
    /// its iOS Wi-Fi configuration. The model owns all reconnect decisions.
    func reconnectVideo(preferWiFi: Bool) {
        guard phase == .streaming || phase == .connectingVideo || phase == .failed || phase == .idle else { return }
        cleanup()
        phase = .idle
        begin(preferWiFi: preferWiFi, rememberedOnly: true)
    }

    func videoLost() {
        guard phase == .streaming else { return }
        phase = .connectingVideo
        status = "Livebild unterbrochen – warte auf Wiederverbindung."
        timeout(after: 20) { [weak self] in self?.fail("Livebildverbindung verloren.") }
    }

    private func releaseBluetooth() {
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil; input = nil; output = nil
        outgoing = []; pumping = false; waiting = nil
        decoder = OsmoMediaDecoder()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, error == nil,
              characteristic.uuid == notifyID || characteristic.uuid == writeID,
              let data = characteristic.value else { return }
        for frame in decoder.receive(data) { handle(frame) }
    }
    private func handle(_ frame: OsmoMediaFrame) {
        if frame.flags == 0x40 {
            var answer = frame.payload
            if frame.commandSet == 0 && frame.commandID == 0x81 {
                answer = [0,65,80,80]
                answer += Array(repeating: 0, count: 37)
                answer.append(2)
                answer += Array(repeating: 0, count: 8)
                answer += [2,8]
                answer += Array(repeating: 0, count: 10)
            }
            enqueue(frame.acknowledgement(answer).encode())
            if frame.commandSet == 7, frame.commandID == 0x46, phase == .approval || phase == .pairing {
                if frame.payload.first == 1 { paired() }
                else { fail("Kopplung nicht bestätigt.") }
            }
            return
        }
        guard frame.flags & 0xc0 == 0xc0 else { return }
        guard let w = waiting, w.0 == frame.sequence, w.1 == frame.commandSet, w.2 == frame.commandID else { return }
        waiting = nil
        let p = frame.payload
        switch phase {
        case .pairing,.approval:
            guard p.count >= 2, p[0] == 0 else { fail("Bluetooth-Kopplung abgelehnt."); return }
            if p[1] == 1 { paired() }
            else if p[1] == 2 { phase = .approval; status = "Bitte OSMO-Kopplung direkt an der Kamera bestätigen." }
            else { fail("Unbekannte Kopplungsantwort.") }
        case .credentials:
            guard let value = OsmoMediaCommands.credential(p) else {
                fail("Kamera-WLAN-Daten nicht lesbar."); return
            }
            if frame.commandSet == 7 && frame.commandID == 7 {
                networkName = value
                let token = epoch
                DispatchQueue.main.asyncAfter(deadline: .now()+0.15) { [weak self] in
                    guard let self, self.epoch == token, self.phase == .credentials else { return }
                    self.requestPassword()
                }
            } else if frame.commandSet == 7 && frame.commandID == 0x0e {
                accessPointPassword = value
                joinAccessPoint()
            }
        default: break
        }
    }
    private func send(receiver: UInt8, set: UInt8, id: UInt8, body: [UInt8], wait: Bool = true) {
        sequence &+= 1
        let frame = OsmoMediaFrame(sender: 2, receiver: receiver, sequence: sequence,
            flags: 0x40, commandSet: set, commandID: id, payload: body)
        if wait { waiting = (sequence,set,id) }
        enqueue(frame.encode())
    }
    private func enqueue(_ frame: Data) {
        guard let peripheral, output != nil, !frame.isEmpty, outgoing.count < 80 else { return }
        let size = max(1, peripheral.maximumWriteValueLength(for: .withoutResponse))
        let bytes = Array(frame)
        for offset in stride(from: 0, to: bytes.count, by: size) {
            outgoing.append(Data(bytes[offset..<min(offset+size,bytes.count)]))
        }
        pump()
    }
    private func pump() {
        guard !pumping, let peripheral, let output,
              peripheral.canSendWriteWithoutResponse, !outgoing.isEmpty else { return }
        pumping = true
        peripheral.writeValue(outgoing.removeFirst(), for: output, type: .withoutResponse)
        let token = epoch
        DispatchQueue.main.asyncAfter(deadline: .now()+0.025) { [weak self] in
            guard let self, self.epoch == token else { return }
            self.pumping = false; self.pump()
        }
    }
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { return }; pump()
    }
    private func timeout(after seconds: Double, action: @escaping () -> Void) {
        deadline?.cancel()
        let token = epoch
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.epoch == token else { return }; action()
        }
        deadline = work
        DispatchQueue.main.asyncAfter(deadline: .now()+seconds, execute: work)
    }
    func stop() {
        cleanup()
        phase = .idle; status = "Kamera getrennt"
    }
    private func fail(_ message: String) {
        cleanup()
        phase = .failed; status = message
        event?(.failure(message))
    }
    private func cleanup() {
        epoch = UUID()
        deadline?.cancel(); deadline = nil
        releaseBluetooth()
        link?.stop(); link = nil
        // Do not remove the persistent iOS association on transport
        // failure or ordinary disconnect. The user can forget it in Settings.
        networkName = nil; accessPointPassword = nil
        cameraName = nil
        arming = false; handshakeStarted = false
    }
}
