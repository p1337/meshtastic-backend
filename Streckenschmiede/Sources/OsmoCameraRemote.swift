import Foundation
import Combine
import CoreBluetooth

/// DJI R SDK BLE control. Deliberately separate from the Wi-Fi video path
/// and from SensorHub, so pairing a camera never changes bicycle sensors.
final class OsmoCameraRemote: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    struct Device: Identifiable, Equatable {
        let id: UUID
        let name: String
        let rssi: Int
    }
    @Published private(set) var devices: [Device] = []
    @Published private(set) var scanning = false
    @Published private(set) var paired = false
    @Published private(set) var connectedName: String?
    @Published private(set) var status = "Keine DJI-Kamera verbunden"
    @Published private(set) var pairingCode: String?
    @Published private(set) var battery: Int?
    @Published private(set) var storageMB: UInt32?
    @Published private(set) var recording: Bool?
    @Published private(set) var recordSeconds: Int?
    @Published private(set) var cameraMode: UInt8?
    @Published private(set) var cameraResolution: String?
    @Published private(set) var commandInFlight = false
    let directWiFi = OsmoDirectWiFi()
    private var autoConnectRequested = false
    private var autoSelectionScheduled = false

    private let service = CBUUID(string: "FFF0")
    private let notifyID = CBUUID(string: "FFF4")
    private let writeID = CBUUID(string: "FFF5")
    private var central: CBCentralManager?
    private var known: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var notifyCharacteristic: CBCharacteristic?
    private var writeCharacteristic: CBCharacteristic?
    private var decoder = OsmoFrameDecoder()
    private var outgoing: [Data] = []
    private var writeInProgress = false
    private var handshakeSent = false
    private var scanRequested = false
    private var generation = UUID()
    private var scanGeneration = UUID()
    private var sequence: UInt16 = 0
    private var modelID: UInt32?
    private var commandSequence: UInt16?
    private var desiredRecording: Bool?
    private var lastStatus: Date?
    private var watchdog: Timer?
    private var pairingMode = false

    private var controllerID: UInt32 {
        let key = "bikeXerciseOsmoControllerID"
        if let n = UserDefaults.standard.object(forKey: key) as? NSNumber { return n.uint32Value }
        let value = UInt32.random(in: 1...0x7fffffff)
        UserDefaults.standard.set(NSNumber(value: value), forKey: key)
        return value
    }
    private var controllerIdentity: [UInt8] {
        let key = "bikeXerciseOsmoControllerIdentity"
        if let data = UserDefaults.standard.data(forKey: key), data.count == 6 { return Array(data) }
        // iOS does not expose a hardware Bluetooth MAC. Use a stable, locally
        // administered controller identity in the public R SDK payload.
        let bytes = [UInt8(0x02)] + (0..<5).map { _ in UInt8.random(in: 0...255) }
        UserDefaults.standard.set(Data(bytes), forKey: key)
        return bytes
    }
    private var pairedIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "bikeXerciseOsmoPaired") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "bikeXerciseOsmoPaired") }
    }

    var canControlRecording: Bool {
        paired && !commandInFlight && recording != nil &&
            cameraMode.map { [UInt8(0),1,2,0x0a,0x28].contains($0) } == true
    }
    var modeDescription: String {
        switch cameraMode {
        case 0x01: return "Video"
        case 0x00: return "Zeitlupe"
        case 0x02: return "Zeitraffer"
        case 0x05: return "Foto"
        case 0x0a: return "Hyperlapse"
        case 0x1a: return "Livestream"
        case 0x23: return "USB-Livestream"
        case 0x28: return "SuperNight"
        case nil: return "–"
        default: return "Kameramodus"
        }
    }

    func scan(automaticallyConnect: Bool = false) {
        guard peripheral == nil, !scanning else { return }
        autoConnectRequested = automaticallyConnect
        autoSelectionScheduled = false
        scanRequested = true
        if let central, central.state == .poweredOn {
            beginScan()
        } else if central == nil {
            status = "Bluetooth wird gestartet …"
            central = CBCentralManager(delegate: self, queue: .main)
        } else {
            status = "Bluetooth muss eingeschaltet sein"
        }
    }

    private func beginScan() {
        guard let central, central.state == .poweredOn, scanRequested, peripheral == nil else { return }
        scanGeneration = UUID()
        let token = scanGeneration
        devices = []; known = [:]
        scanning = true
        autoSelectionScheduled = false
        status = "DJI-Kameras werden gesucht …"
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        DispatchQueue.main.asyncAfter(deadline: .now()+12) { [weak self] in
            guard let self, self.scanGeneration == token else { return }
            if self.autoConnectRequested, self.devices.count == 1, let device = self.devices.first {
                self.connect(device.id); return
            }
            self.stopScan()
            self.status = self.devices.isEmpty ? "Keine DJI-Kamera gefunden. Kamera einschalten und Mimo trennen." : "Kamera auswählen"
        }
    }

    func stopScan() {
        scanRequested = false
        autoConnectRequested = false
        autoSelectionScheduled = false
        scanGeneration = UUID()
        central?.stopScan()
        scanning = false
    }

    func connect(_ id: UUID) {
        guard peripheral == nil, let device = known[id], central?.state == .poweredOn else { return }
        stopScan()
        generation = UUID()
        let token = generation
        peripheral = device
        device.delegate = self
        connectedName = device.name ?? devices.first(where: { $0.id == id })?.name
        pairingMode = !pairedIDs.contains(id.uuidString)
        status = "Bluetooth wird verbunden …"
        central?.connect(device)
        DispatchQueue.main.asyncAfter(deadline: .now()+50) { [weak self] in
            guard let self, self.generation == token, !self.paired else { return }
            self.disconnect(reason: "Kopplung nicht bestätigt. Bitte Kamera und Verbindung prüfen.")
        }
    }

    func disconnect(reason: String = "Bluetooth-Kamera getrennt") {
        generation = UUID()
        stopScan()
        directWiFi.cancel()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        resetSession()
        status = reason
    }

    private func resetSession() {
        paired = false; connectedName = nil; pairingCode = nil
        battery = nil; storageMB = nil; recording = nil; recordSeconds = nil
        cameraMode = nil; cameraResolution = nil; commandInFlight = false
        desiredRecording = nil; commandSequence = nil; lastStatus = nil
        modelID = nil; notifyCharacteristic = nil; writeCharacteristic = nil
        handshakeSent = false; decoder = OsmoFrameDecoder()
        outgoing = []; writeInProgress = false
        watchdog?.invalidate(); watchdog = nil
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: if scanRequested { beginScan() }
        case .unauthorized:
            disconnect(reason: "Bluetooth-Freigabe in den iPhone-Einstellungen erforderlich")
        case .poweredOff:
            disconnect(reason: "Bluetooth ausgeschaltet")
        case .unsupported:
            disconnect(reason: "Bluetooth LE nicht verfügbar")
        default: break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanning else { return }
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? "DJI Osmo"
        let manufacturer = [UInt8]((advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data) ?? Data())
        let advertised = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let recognized = manufacturer.count >= 5 && manufacturer[0] == 0xaa &&
            manufacturer[1] == 0x08 && manufacturer[4] == 0xfa
        let named = name.lowercased().contains("osmo") || name.lowercased().contains("dji")
        guard recognized || (named && advertised.contains(service)) else { return }
        known[peripheral.identifier] = peripheral
        let item = Device(id: peripheral.identifier, name: name, rssi: RSSI.intValue)
        if let index = devices.firstIndex(where: { $0.id == item.id }) {
            if abs(devices[index].rssi - item.rssi) >= 5 || devices[index].name != item.name { devices[index] = item }
        } else if devices.count < 24 { devices.append(item) }
        guard autoConnectRequested else { return }
        // Reconnect only the explicitly remembered camera; never guess between
        // multiple new devices. Give the first scan time to collect candidates.
        if UserDefaults.standard.string(forKey: "bikeXerciseOsmoLastCamera") == item.id.uuidString {
            connect(item.id); return
        }
        guard !autoSelectionScheduled else { return }
        autoSelectionScheduled = true
        let token = scanGeneration
        DispatchQueue.main.asyncAfter(deadline: .now()+3) { [weak self] in
            guard let self, self.scanGeneration == token, self.autoConnectRequested,
                  self.scanning, self.devices.count == 1, let only = self.devices.first else { return }
            self.connect(only.id)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { return }
        status = "DJI-Steuerdienst wird gesucht …"
        peripheral.discoverServices([service])
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        disconnect(reason: error?.localizedDescription ?? "Bluetooth-Verbindung fehlgeschlagen")
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard self.peripheral === peripheral else { return }
        self.peripheral = nil
        directWiFi.transportLost()
        resetSession()
        status = "Bluetooth-Kamera getrennt; Aufnahmezustand unbekannt"
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == self.service }) else {
            disconnect(reason: "DJI R SDK Dienst nicht gefunden"); return
        }
        peripheral.discoverCharacteristics([notifyID, writeID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard self.peripheral === peripheral else { return }
        guard error == nil,
              let notify = service.characteristics?.first(where: { $0.uuid == notifyID }),
              let write = service.characteristics?.first(where: { $0.uuid == writeID }),
              write.properties.contains(.writeWithoutResponse) || write.properties.contains(.write) else {
            disconnect(reason: "DJI-Steuerkanäle nicht verfügbar"); return
        }
        notifyCharacteristic = notify; writeCharacteristic = write
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral, characteristic.uuid == notifyID else { return }
        guard error == nil, characteristic.isNotifying else {
            disconnect(reason: "DJI-Kamerastatus kann nicht empfangen werden"); return
        }
        guard !handshakeSent else { return }
        handshakeSent = true
        let code = UInt16.random(in: 1000...9999)
        pairingCode = pairingMode ? String(code) : nil
        status = pairingMode ? "Kopplung auf der Kamera bestätigen" : "Warte auf Kamerafreigabe"
        _ = send(set: 0, id: 0x19, payload: OsmoControlFrame.pairingPayload(
            controller: controllerID, identity: controllerIdentity, verify: pairingMode, code: code))
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral,
              characteristic.uuid == notifyID || characteristic.uuid == writeID,
              error == nil, let data = characteristic.value else { return }
        directWiFi.receive(data)
        if characteristic.uuid == notifyID {
            for frame in decoder.receive(data) { handle(frame) }
        }
    }

    private func handle(_ frame: OsmoControlFrame) {
        let b = frame.payload
        switch (frame.commandSet, frame.commandID) {
        case (0, 0x19):
            guard b.count >= 5 else { return }
            if frame.isResponse {
                guard b[4] == 0 else { disconnect(reason: "DJI-Kopplung abgelehnt"); return }
                modelID = b.cameraLE32(0)
            } else {
                guard b.count >= 29, b[26] == 2 else { return }
                guard b.cameraLE16(27) == 0 else { disconnect(reason: "Kopplung an der Kamera abgelehnt"); return }
                let device = b.cameraLE32(0)
                guard [UInt32(0xff33),0xff44,0xff55,0xff66].contains(device) else {
                    disconnect(reason: "DJI-Kameramodell wird noch nicht unterstützt"); return
                }
                modelID = device
                enqueue(OsmoControlFrame(commandType: 0x20, sequence: frame.sequence, commandSet: 0,
                                         commandID: 0x19, payload: [UInt8].cameraLE32(device) + [0,0,0,0,0]).encode())
                pairingCode = nil
                paired = true
                if let id = peripheral?.identifier.uuidString {
                    pairedIDs.insert(id)
                    UserDefaults.standard.set(id, forKey: "bikeXerciseOsmoLastCamera")
                }
                status = "DJI gekoppelt – warte auf Kamerastatus"
                _ = send(set: 0x1d, id: 0x05, payload: [3,20,0,0,0,0])
                watchdog?.invalidate()
                watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    self?.checkFreshness()
                }
            }
        case (0x1d,0x02):
            guard paired, !frame.isResponse, b.count >= 38 else { return }
            lastStatus = Date()
            cameraMode = b[0]
            recording = b[1] == 3 && b[0] != 5
            recordSeconds = Int(b.cameraLE16(5))
            storageMB = b.cameraLE32(15)
            battery = b[37] <= 100 ? Int(b[37]) : nil
            let resolution: [UInt8:String] = [10:"1080p",16:"4K",45:"2.7K",66:"1080p hochkant",67:"2.7K hochkant",95:"2.7K 4:3",103:"4K 4:3",109:"4K hochkant"]
            cameraResolution = resolution[b[2]]
            if let desiredRecording, recording == desiredRecording {
                commandInFlight = false; self.desiredRecording = nil; commandSequence = nil
            }
            if !commandInFlight { status = recording == true ? "Kamera nimmt auf" : "DJI verbunden" }
        case (0x1d,0x03):
            guard frame.isResponse, commandSequence == frame.sequence, let result = b.first else { return }
            if result != 0 {
                commandInFlight = false; desiredRecording = nil; commandSequence = nil
                status = "Kamera hat den Aufnahmebefehl abgelehnt (Code \(result))"
            }
        default: break
        }
    }

    /// One-click setup retains the already-working R SDK Bluetooth session.
    /// The experimental Mimo Wi-Fi protocol is only attempted on Action 5 Pro.
    func requestDirectWiFi() {
        guard paired, recording == false, !commandInFlight,
              !directWiFi.phase.busy, directWiFi.phase != .connected,
              let peripheral, let notify = notifyCharacteristic,
              let write = writeCharacteristic else { return }
        let name = (connectedName ?? "").lowercased()
        guard name.contains("action5") || name.contains("action 5") else {
            directWiFi.fail("Direktes Kamera-WLAN wird zunächst nur für die Action 5 Pro getestet")
            return
        }
        guard notify.properties.contains(.write) || notify.properties.contains(.writeWithoutResponse) else {
            directWiFi.fail("Kamera bietet keinen kompatiblen WLAN-Steuerkanal")
            return
        }
        directWiFi.prepare { [weak self] data in self?.enqueue(data) }
        if write.properties.contains(.notify) || write.properties.contains(.indicate) {
            if !write.isNotifying { peripheral.setNotifyValue(true, for: write) }
        }
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now()+0.5) { [weak self, weak peripheral] in
            guard let self, let peripheral, self.generation == token,
                  self.directWiFi.phase == .arming else { return }
            if notify.properties.contains(.write) {
                peripheral.writeValue(Data([1,0]), for: notify, type: .withResponse)
            } else {
                peripheral.writeValue(Data([1,0]), for: notify, type: .withoutResponse)
                DispatchQueue.main.asyncAfter(deadline: .now()+0.25) { [weak self] in
                    guard let self, self.generation == token else { return }
                    self.directWiFi.armed()
                }
            }
        }
    }

    private func checkFreshness() {
        guard paired else { return }
        if let lastStatus, Date().timeIntervalSince(lastStatus) > 5 {
            recording = nil; battery = nil; cameraMode = nil
            status = "Kein aktueller Kamerastatus"
        }
    }

    func setRecording(_ start: Bool) {
        guard canControlRecording, let modelID, recording != start else { return }
        commandInFlight = true
        desiredRecording = start
        status = start ? "Aufnahmestart angefordert …" : "Aufnahmestopp angefordert …"
        let seq = send(set: 0x1d, id: 0x03, payload: OsmoControlFrame.recordingPayload(device: modelID, start: start))
        commandSequence = seq
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now()+6) { [weak self] in
            guard let self, self.generation == token, self.commandSequence == seq else { return }
            self.commandSequence = nil; self.desiredRecording = nil
            self.commandInFlight = false
            self.status = "Aufnahmebefehl nicht bestätigt – Kamera prüfen"
        }
    }

    @discardableResult private func send(set: UInt8, id: UInt8, payload: [UInt8]) -> UInt16 {
        sequence &+= 1
        enqueue(OsmoControlFrame(commandType: 2, sequence: sequence, commandSet: set, commandID: id, payload: payload).encode())
        return sequence
    }

    private func enqueue(_ frame: Data) {
        guard let peripheral, let characteristic = writeCharacteristic, !frame.isEmpty else { return }
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        let size = max(1, peripheral.maximumWriteValueLength(for: type))
        let bytes = Array(frame)
        for start in stride(from: 0, to: bytes.count, by: size) {
            outgoing.append(Data(bytes[start..<min(start+size,bytes.count)]))
        }
        pumpWrites()
    }

    private func pumpWrites() {
        guard let peripheral, let characteristic = writeCharacteristic else { return }
        if characteristic.properties.contains(.writeWithoutResponse) {
            while !outgoing.isEmpty && peripheral.canSendWriteWithoutResponse {
                peripheral.writeValue(outgoing.removeFirst(), for: characteristic, type: .withoutResponse)
            }
        } else if !writeInProgress, !outgoing.isEmpty {
            writeInProgress = true
            peripheral.writeValue(outgoing.removeFirst(), for: characteristic, type: .withResponse)
        }
    }
    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard self.peripheral === peripheral else { return }; pumpWrites()
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard self.peripheral === peripheral else { return }
        if characteristic.uuid == notifyID, directWiFi.phase == .arming {
            if error == nil { directWiFi.armed() }
            else { directWiFi.fail("WLAN-Steuerkanal konnte nicht aktiviert werden") }
            return
        }
        guard characteristic.uuid == writeID else { return }
        writeInProgress = false
        if let error { disconnect(reason: error.localizedDescription) }
        else { pumpWrites() }
    }
}
