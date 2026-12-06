import CoreBluetooth
import Combine
import Foundation

struct SensorDeviceSnapshot: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var connectionState: String
    var services: [String]
    var heartRateBpm: Int?
    var cadenceRpm: Double?
    var powerWatts: Int?
    var pedalBalancePercent: Double?
    var speedKmh: Double?
    var temperatureCelsius: Double?
    var batteryPercent: Int?
    var totalEnergyKcal: Int?
    var manufacturer: String?
    var model: String?
    var canControlFTMS: Bool
    var isClick: Bool
    var clickSide: String?
    var clickPhase: String?
    var clickLastButton: String?
    var clickIssue: String?
    var firmware: String?
    var hardware: String?

    var isConnected: Bool { connectionState == "Verbunden" }
}

final class SensorHub: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var status = "Bluetooth wird gestartet"
    @Published private(set) var devices: [SensorDeviceSnapshot] = []
    @Published private(set) var heartRateBpm: Int?
    @Published private(set) var cadenceRpm: Double?
    @Published private(set) var powerWatts: Int?
    @Published private(set) var speedKmh: Double?
    @Published private(set) var pedalBalancePercent: Double?
    @Published private(set) var resistanceLevel: Double?
    @Published private(set) var temperatureCelsius: Double?
    @Published private(set) var batteryPercent: Int?
    @Published private(set) var totalEnergyKcal: Int?
    @Published private(set) var sourcePreferences: SensorSourcePreferences
    @Published private(set) var trainerDeviceID: UUID?
    @Published private(set) var trainerName: String?
    @Published private(set) var trainerControlStatus = "Kein steuerbarer FTMS-Trainer gewählt"
    @Published private(set) var trainerCapabilities = FTMSTargetCapabilities()
    @Published private(set) var trainerResistanceRange: FTMSValueRange?
    @Published private(set) var trainerInclinationRange: FTMSValueRange?
    @Published private(set) var trainerPowerRange: FTMSValueRange?
    @Published private(set) var trainerHasControl = false
    @Published private(set) var trainerCommandInFlight = false
    @Published private(set) var trainerIsRunning = false
    @Published private(set) var trainerTargetResistance: Double?
    @Published private(set) var trainerTargetPower: Int?
    @Published private(set) var trainerTargetGrade: Double?
    let indoorClickEvents = PassthroughSubject<ClickButton, Never>()
    @Published private(set) var clickStatus = "Keine Click-Controller verbunden"

    var wheelCircumferenceMeters = 2.105

    private var manager: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var records: [UUID: SensorDeviceSnapshot] = [:]
    private var desiredConnections: Set<UUID> = []
    private var activeBikeProfileID: UUID?
    private var bikeBindings: [UUID: BikeSensorBinding]?
    private var appliedBikeConfiguration: BikeSensorConfiguration?
    private var applyingBikeConfiguration = false
    var onBikeConfigurationChanged: ((UUID, BikeSensorConfiguration) -> Void)?

    var canSwitchBikeProfile: Bool { !trainerIsRunning && !trainerCommandInFlight }

    func isConnectionRequested(_ id: UUID) -> Bool {
        desiredConnections.contains(id)
    }

    private func connectionAllowed(_ id: UUID) -> Bool {
        bikeBindings != nil ? desiredConnections.contains(id) : !manuallyExcluded.contains(id)
    }

    private func reconnectIDs() -> Set<UUID> {
        if bikeBindings != nil { return desiredConnections }
        return Set(rememberedIDs.filter { !manuallyExcluded.contains($0) })
    }

    func currentBikeSensorConfiguration() -> BikeSensorConfiguration {
        let ids = bikeBindings.map { Set($0.keys) } ?? reconnectIDs().union(desiredConnections)
        let bindings = ids.map { id -> BikeSensorBinding in
            let saved = bikeBindings?[id]
            let record = records[id]
            let name = record?.name
            let validName = name != nil && name != "Unbekanntes Gerät" && name != "Sensor"
            return BikeSensorBinding(id: id,
                name: validName ? (name ?? "Sensor") : (saved?.name ?? peripherals[id]?.name ?? "Sensor"),
                services: record?.services.isEmpty == false ? (record?.services ?? []) : (saved?.services ?? []))
        }
        var config = BikeSensorConfiguration(devices: bindings)
        for metric in SensorMetricKind.allCases {
            config.preferredSources[metric.rawValue] = sourcePreferences.preferredDeviceID(for: metric)
        }
        config.preferredTrainerID = preferredTrainerID
        config.clickLeftID = clickRegistry.id(for: .left)
        config.clickRightID = clickRegistry.id(for: .right)
        return config.normalized()
    }

    private func persistBikeConfiguration() {
        guard !applyingBikeConfiguration, let id = activeBikeProfileID else { return }
        let config = currentBikeSensorConfiguration()
        guard config.isValid, config != appliedBikeConfiguration else { return }
        appliedBikeConfiguration = config
        onBikeConfigurationChanged?(id, config)
    }

    /// Install the complete profile before reconnecting. This is also used
    /// at initialization, before CoreBluetooth delivers restoration callbacks.
    func applyBikeProfile(_ profile: BikeProfile?) {
        if let profile { useWheelCircumference(meters: profile.wheelCircumferenceMeters) }
        let nextID = profile?.id
        if nextID == nil && activeBikeProfileID == nil { return }
        let config = (profile?.sensorConfiguration ?? (nextID == nil
            ? BikeSensorConfiguration() : currentBikeSensorConfiguration())).normalized()
        guard nextID != activeBikeProfileID || config != appliedBikeConfiguration else { return }
        guard nextID == activeBikeProfileID || canSwitchBikeProfile else { return }

        applyingBikeConfiguration = true
        defer { applyingBikeConfiguration = false }
        let previous = desiredConnections.union(reconnectIDs())
        activeBikeProfileID = nextID
        bikeBindings = Dictionary(uniqueKeysWithValues: config.devices.map { ($0.id, $0) })
        appliedBikeConfiguration = config
        desiredConnections = config.deviceIDs
        var preferences = SensorSourcePreferences()
        for metric in SensorMetricKind.allCases {
            preferences.setPreferredDeviceID(config.preferredSources[metric.rawValue], for: metric)
        }
        sourcePreferences = preferences
        preferredTrainerID = config.preferredTrainerID
        clickRegistry = ClickControllerRegistry()
        if let id = config.clickLeftID { try? clickRegistry.assign(id, to: .left) }
        if let id = config.clickRightID { try? clickRegistry.assign(id, to: .right) }
        for id in Array(records.keys) {
            records[id]?.clickSide = clickRegistry.side(for: id)?.label
        }

        if let trainer = trainerDeviceID, trainer != preferredTrainerID {
            clearTrainerSelection(deviceID: trainer)
        }
        for id in config.connectionsToRemove(from: previous) {
            clickReconnectTasks.removeValue(forKey: id)?.cancel()
            cancelClickDeadline(id)
            nextAutoAttempt.removeValue(forKey: id)
            revolutionStates.removeValue(forKey: id)
            if let peripheral = peripherals[id], manager?.state == .poweredOn,
               peripheral.state == .connected || peripheral.state == .connecting {
                manager.cancelPeripheralConnection(peripheral)
            }
        }
        // Filter sources immediately, not only after asynchronous disconnect.
        for metric in SensorMetricKind.allCases { recalculate(metric) }
        if let source = resistanceSource, !desiredConnections.contains(source) {
            resistanceLevel = nil; resistanceSource = nil
        }
        if let trainer = preferredTrainerID, trainerDeviceID != trainer,
           peripherals[trainer]?.state == .connected, records[trainer]?.canControlFTMS == true {
            selectTrainer(trainer)
        }
        if manager?.state == .poweredOn { maintainKnownConnections() }
        publishDevices()
    }

    private func rememberBikeBinding(_ id: UUID) {
        guard bikeBindings != nil, desiredConnections.contains(id) else { return }
        if bikeBindings?[id] == nil, (bikeBindings?.count ?? 0) >= 64 {
            desiredConnections.remove(id)
            if let peripheral = peripherals[id] { manager.cancelPeripheralConnection(peripheral) }
            status = "Maximal 64 Sensoren pro Fahrrad"
            return
        }
        let saved = bikeBindings?[id]
        let record = records[id]
        let name = record?.name
        bikeBindings?[id] = BikeSensorBinding(id: id,
            name: String(((name != nil && name != "Unbekanntes Gerät") ? name : saved?.name) ?? "Sensor").prefix(160).description,
            services: Array((record?.services ?? saved?.services ?? []).prefix(32)))
        persistBikeConfiguration()
    }

    private var manuallyExcluded = Set((UserDefaults.standard.stringArray(forKey: "sensorAutoConnectExcluded") ?? []).compactMap(UUID.init(uuidString:)))
    private var preferredTrainerID = UserDefaults.standard.string(forKey: "sensorPreferredTrainerID").flatMap(UUID.init(uuidString:))
    private var reconnectTimer: DispatchSourceTimer?
    private var foregroundActive = true
    private var nextAutoAttempt: [UUID: Date] = [:]
    private var publishPending = false

    private func persistExclusions() {
        UserDefaults.standard.set(manuallyExcluded.map(\.uuidString), forKey: "sensorAutoConnectExcluded")
    }

    // Only previously paired devices are eligible. CoreBluetooth owns the
    // asynchronous connection request while a peripheral sleeps.
    func setForegroundActive(_ active: Bool) {
        foregroundActive = active
        if active { startAutoReconnect() }
        else {
            reconnectTimer?.cancel(); reconnectTimer = nil
            if manager?.isScanning == true { manager.stopScan() }
        }
    }

    private func startAutoReconnect() {
        guard foregroundActive, manager?.state == .poweredOn else { return }
        if reconnectTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now() + 8, repeating: 8, leeway: .seconds(2))
            timer.setEventHandler { [weak self] in self?.maintainKnownConnections() }
            reconnectTimer = timer
            timer.resume()
        }
        maintainKnownConnections()
    }

    private func maintainKnownConnections() {
        guard foregroundActive, manager.state == .poweredOn else { return }
        let eligible = reconnectIDs()
        if bikeBindings == nil { desiredConnections.formUnion(eligible) }
        let missing = eligible.filter { peripherals[$0] == nil }
        if !missing.isEmpty {
            for p in manager.retrievePeripherals(withIdentifiers: Array(missing)) {
                peripherals[p.identifier] = p
                p.delegate = self
                ensureRecord(for: p, name: p.name, rssi: 0)
                if isClickName(p.name), !isTrainer(p.identifier) { markClick(p.identifier, suggestedSide: nil) }
            }
        }
        for id in eligible {
            guard let p = peripherals[id] else { continue }
            attemptKnownConnection(p)
        }
        let needsDiscovery = eligible.contains { id in
            guard let p = peripherals[id] else { return true }
            return p.state != .connected
        }
        if needsDiscovery && !manager.isScanning {
            manager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        } else if !needsDiscovery && manager.isScanning && !manualScanActive {
            manager.stopScan()
        }
        publishDevices()
    }

    private var manualScanActive = false
    private func attemptKnownConnection(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier
        guard foregroundActive, desiredConnections.contains(id), connectionAllowed(id),
              manager.state == .poweredOn, peripheral.state == .disconnected,
              clickReconnectTasks[id] == nil,
              Date() >= (nextAutoAttempt[id] ?? .distantPast) else { return }
        nextAutoAttempt[id] = Date().addingTimeInterval(8)
        records[id]?.connectionState = "Verbindet"
        if records[id]?.isClick == true {
            var session = clickSessions[id] ?? ClickSessionMachine()
            _ = session.advance(to: .connecting)
            clickSessions[id] = session
            updateClickSnapshot(id)
        }
        manager.connect(peripheral)
    }
    private var rememberedIDs: [UUID] = (UserDefaults.standard.stringArray(forKey: "sensorHistoryIDs") ?? []).compactMap(UUID.init(uuidString:))
    private func remember(_ id: UUID) {
        rememberedIDs.removeAll { $0 == id }
        rememberedIDs.insert(id, at: 0)
        UserDefaults.standard.set(rememberedIDs.map(\.uuidString), forKey: "sensorHistoryIDs")
    }
    private func isTrainer(_ id: UUID) -> Bool {
        guard let record = records[id] else { return false }
        return record.services.contains("FTMS")
    }
    private func removeClickClassification(_ id: UUID) {
        cancelClickDeadline(id)
        clickReconnectTasks.removeValue(forKey: id)?.cancel()
        records[id]?.isClick = false
        records[id]?.clickIssue = nil
        records[id]?.clickPhase = nil
        records[id]?.clickSide = nil
    }
    private func retrySensor(_ peripheral: CBPeripheral) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak peripheral] in
            guard let self, let peripheral, self.desiredConnections.contains(peripheral.identifier),
                  self.foregroundActive, self.connectionAllowed(peripheral.identifier),
                  self.manager.state == .poweredOn, peripheral.state == .disconnected else { return }
            self.manager.connect(peripheral)
        }
    }
    private var revolutionStates: [UUID: [BikeRevolutionProfile: BikeRevolutionTracker]] = [:]
    private var heartRateSource: UUID?
    private var cadenceSource: UUID?
    private var powerSource: UUID?
    private var speedSource: UUID?
    private var batterySource: UUID?
    private var balanceSource: UUID?
    private var resistanceSource: UUID?
    private var temperatureSource: UUID?
    private var energySource: UUID?
    private var metricUpdateTimes: [SensorMetricKind: [UUID: Date]] = [:]
    private var heartRateUpdatedAt: Date?
    private var cadenceUpdatedAt: Date?
    private var powerUpdatedAt: Date?
    private var temperatureUpdatedAt: Date?
    private var ftmsControlPoints: [UUID: CBCharacteristic] = [:]
    private var ftmsCapabilities: [UUID: FTMSTargetCapabilities] = [:]
    private var ftmsResistanceRanges: [UUID: FTMSValueRange] = [:]
    private var ftmsInclinationRanges: [UUID: FTMSValueRange] = [:]
    private var ftmsPowerRanges: [UUID: FTMSValueRange] = [:]
    private var trainerPendingCommand: FTMSControlCommand?
    private var trainerCommandTimeout: DispatchWorkItem?
    private var clickRegistry = ClickControllerRegistry()
    private var clickSuggestedSides: [UUID: ClickControllerSide] = [:]
    private var clickSessions: [UUID: ClickSessionMachine] = [:]
    private var clickTrackers: [UUID: ClickButtonTracker] = [:]
    private var clickReconnectPolicies: [UUID: ClickReconnectPolicy] = [:]
    private var clickWriteCharacteristics: [UUID: CBCharacteristic] = [:]
    private var clickSubscribedUUIDs: [UUID: Set<String>] = [:]
    private var clickWriteQueues: [UUID: [Data]] = [:]
    private var clickDeadlines: [UUID: DispatchWorkItem] = [:]
    private var clickReconnectTasks: [UUID: DispatchWorkItem] = [:]

    private static let clickServices = [
        CBUUID(string: ClickGATT.service), CBUUID(string: ClickGATT.legacyService)
    ]
    private static let clickNotificationUUIDs = Set([
        ClickGATT.notify.uppercased(), ClickGATT.indicate.uppercased()
    ])
    private static let clickRegistryDefaultsKey = "streckenschmiede.click-controller-registry.v1"

    private static let supportedServices: [CBUUID] = [
        CBUUID(string: "180D"), CBUUID(string: "1816"), CBUUID(string: "1818"),
        CBUUID(string: "1826"), CBUUID(string: "180F"), CBUUID(string: "180A"),
        CBUUID(string: "181A"), CBUUID(string: "1819")
    ]

    override init() {
        sourcePreferences = SensorSourcePreferenceStore.load()
        super.init()
        restoreClickRegistry()
        if let library = try? BikeProfileStore.load(), let profile = library.activeProfile {
            applyBikeProfile(profile)
        }
        manager = CBCentralManager(
            delegate: self,
            queue: .main,
            options: [CBCentralManagerOptionRestoreIdentifierKey: "de.p1337.Streckenschmiede.SensorHub"]
        )
    }

    func preferredSourceID(for metric: SensorMetricKind) -> UUID? {
        sourcePreferences.preferredDeviceID(for: metric)
    }

    func setPreferredSource(_ deviceID: UUID?, for metric: SensorMetricKind) {
        var updated = sourcePreferences
        updated.setPreferredDeviceID(deviceID, for: metric)
        sourcePreferences = updated
        if bikeBindings == nil { SensorSourcePreferenceStore.save(updated) }
        else { persistBikeConfiguration() }
        recalculate(metric)
    }

    func sourceName(for metric: SensorMetricKind) -> String? {
        sourceID(for: metric).flatMap { records[$0]?.name }
    }

    func devicesSupporting(_ metric: SensorMetricKind) -> [SensorDeviceSnapshot] {
        devices.filter { device in
            if let bikeBindings, bikeBindings[device.id] == nil { return false }
            switch metric {
            case .heartRate: return device.services.contains("Puls") || device.services.contains("FTMS")
            case .cadence: return device.services.contains("Tempo/Kadenz") || device.services.contains("Leistung") || device.services.contains("FTMS")
            case .power, .pedalBalance: return device.services.contains("Leistung") || device.services.contains("FTMS")
            case .speed: return device.services.contains("Tempo/Kadenz") || device.services.contains("Leistung") || device.services.contains("FTMS")
            case .temperature: return device.services.contains("Umgebung")
            case .battery: return device.services.contains("Batterie")
            case .totalEnergy: return device.services.contains("FTMS")
            }
        }
    }

    func source(for field: RideDataField) -> RideMetricSource {
        let sourceID: UUID?
        switch field {
        case .heartRate: sourceID = heartRateSource
        case .cadence: sourceID = cadenceSource
        case .power: sourceID = powerSource
        case .powerBalance: sourceID = balanceSource
        case .temperature: sourceID = temperatureSource
        case .sensorBattery: sourceID = batterySource
        case .calories: sourceID = energySource
        default:
            return RideMetricSource.builtIn(field.sourceKind)
        }

        guard let sourceID, let record = records[sourceID] else {
            return .unavailable
        }
        return .connectedSensor(
            name: record.name,
            isFTMS: record.services.contains("FTMS")
        )
    }

    func useWheelCircumference(meters: Double) {
        guard meters.isFinite, (0.5...4).contains(meters),
              abs(wheelCircumferenceMeters - meters) > 0.000001 else { return }
        wheelCircumferenceMeters = meters
        revolutionStates.removeAll()
        for id in Array(records.keys) where records[id]?.services.contains("Tempo/Kadenz") == true ||
                records[id]?.services.contains("Leistung") == true {
            records[id]?.speedKmh = nil
            metricUpdateTimes[.speed]?.removeValue(forKey: id)
        }
        recalculate(.speed)
        publishDevices()
    }

    func recordingSnapshot(at timestamp: Date) -> RideSensorSnapshot {
        RideSensorSnapshotPolicy.snapshot(
            at: timestamp,
            heartRateBpm: heartRateBpm,
            heartRateUpdatedAt: heartRateUpdatedAt,
            cadenceRpm: cadenceRpm,
            cadenceUpdatedAt: cadenceUpdatedAt,
            powerWatts: powerWatts,
            powerUpdatedAt: powerUpdatedAt,
            temperatureCelsius: temperatureCelsius,
            temperatureUpdatedAt: temperatureUpdatedAt
        )
    }

    func assignClick(_ id: UUID, to side: ClickControllerSide) {
        guard records[id]?.isClick == true, connectionAllowed(id) else { return }
        if let current = clickRegistry.side(for: id), current != side {
            clickRegistry.remove(current)
        }
        if let occupied = clickRegistry.id(for: side), occupied != id {
            records[occupied]?.clickSide = nil
            clickRegistry.remove(side)
        }
        do {
            try clickRegistry.assign(id, to: side)
            records[id]?.clickSide = side.label
            records[id]?.clickIssue = nil
            persistClickRegistry()
            publishDevices()
        } catch {
            records[id]?.clickIssue = "Click-Seite konnte nicht gespeichert werden"
            publishDevices()
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            status = "Bluetooth bereit"
            for peripheral in central.retrievePeripherals(withIdentifiers: rememberedIDs) {
                peripherals[peripheral.identifier] = peripheral
                peripheral.delegate = self
                ensureRecord(for: peripheral, name: peripheral.name, rssi: 0)
                if isClickName(peripheral.name), !isTrainer(peripheral.identifier) {
                    markClick(peripheral.identifier, suggestedSide: nil)
                }
            }
            startAutoReconnect()
            publishDevices()
        case .poweredOff: status = "Bluetooth ist ausgeschaltet"
        case .unauthorized: status = "Bluetooth-Zugriff nicht erlaubt"
        case .unsupported: status = "Bluetooth LE nicht unterstützt"
        case .resetting: status = "Bluetooth wird zurückgesetzt"
        case .unknown: status = "Bluetooth-Status unbekannt"
        @unknown default: status = "Bluetooth nicht verfügbar"
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        guard let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] else {
            return
        }
        for peripheral in restored {
            peripheral.delegate = self
            peripherals[peripheral.identifier] = peripheral
            guard connectionAllowed(peripheral.identifier) else {
                central.cancelPeripheralConnection(peripheral); continue
            }
            desiredConnections.insert(peripheral.identifier)
            ensureRecord(for: peripheral, name: peripheral.name, rssi: 0)
            if isClickName(peripheral.name) { markClick(peripheral.identifier, suggestedSide: nil) }
            updateConnectionState(for: peripheral)
            if peripheral.state == .connected {
                peripheral.discoverServices(Self.supportedServices + Self.clickServices)
            }
        }
        status = "Sensorverbindungen wiederhergestellt"
    }

    func scan() {
        guard manager.state == .poweredOn else {
            status = "Bluetooth nicht bereit"
            return
        }
        guard !manualScanActive else { return }
        manualScanActive = true
        if manager.isScanning { manager.stopScan() }
        manager.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
        status = "Suche nach Fahrradsensoren"
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self else { return }
            self.manualScanActive = false
            self.manager.stopScan()
            self.maintainKnownConnections()
            if self.status == "Suche nach Fahrradsensoren" {
                self.status = self.devices.isEmpty
                    ? "Keine Bluetooth-Geräte gefunden"
                    : "\(self.devices.count) Geräte gefunden"
            }
        }
    }

    func removeSensorAssignment(_ id: UUID) {
        if trainerDeviceID == id, trainerIsRunning || trainerCommandInFlight {
            trainerControlStatus = "Zuerst den Trainer anhalten und laufende Befehle abwarten"
            return
        }
        desiredConnections.remove(id)
        if bikeBindings != nil {
            bikeBindings?.removeValue(forKey: id)
            var preferences = sourcePreferences
            for metric in SensorMetricKind.allCases where preferences.preferredDeviceID(for: metric) == id {
                preferences.setPreferredDeviceID(nil, for: metric)
            }
            sourcePreferences = preferences
            if preferredTrainerID == id { preferredTrainerID = nil }
            if let side = clickRegistry.side(for: id) { clickRegistry.remove(side) }
            records[id]?.clickSide = nil
            persistBikeConfiguration()
        } else {
            manuallyExcluded.insert(id)
            persistExclusions()
        }
        clickReconnectTasks.removeValue(forKey: id)?.cancel()
        cancelClickDeadline(id)
        if let peripheral = peripherals[id], manager.state == .poweredOn {
            manager.cancelPeripheralConnection(peripheral)
        }
        if trainerDeviceID == id { clearTrainerSelection(deviceID: id) }
        for metric in SensorMetricKind.allCases { recalculate(metric) }
        publishDevices()
    }

    func toggleConnection(_ id: UUID) {
        let alreadyRequested = desiredConnections.contains(id)
        if alreadyRequested || (bikeBindings == nil && peripherals[id]?.state == .connected) {
            removeSensorAssignment(id)
            return
        }
        guard let peripheral = peripherals[id], manager.state == .poweredOn else { return }
        if bikeBindings == nil {
            manuallyExcluded.remove(id); persistExclusions()
        }
        desiredConnections.insert(id)
        records[id]?.connectionState = peripheral.state == .connected ? "Verbunden" : "Verbindet"
        if records[id]?.isClick == true {
            clickReconnectPolicies[id] = ClickReconnectPolicy()
            var session = clickSessions[id] ?? ClickSessionMachine()
            _ = session.advance(to: .connecting)
            clickSessions[id] = session
            updateClickSnapshot(id)
        }
        publishDevices()
        if peripheral.state == .connected {
            peripheral.discoverServices(Self.supportedServices + Self.clickServices)
        } else if peripheral.state == .disconnected {
            manager.connect(peripheral)
        }
    }

    func selectTrainer(_ id: UUID) {
        guard connectionAllowed(id), let peripheral = peripherals[id], peripheral.state == .connected,
              records[id]?.canControlFTMS == true,
              ftmsControlPoints[id] != nil else {
            trainerControlStatus = "FTMS-Steuerung dieses Geräts ist noch nicht bereit"
            return
        }
        guard !trainerCommandInFlight else {
            trainerControlStatus = "Der laufende Trainerbefehl muss zuerst bestätigt werden"
            return
        }
        guard !trainerIsRunning || trainerDeviceID == id else {
            trainerControlStatus = "Den bisherigen Trainer zuerst mit Not-Stopp anhalten"
            return
        }
        trainerCommandTimeout?.cancel()
        trainerPendingCommand = nil
        trainerDeviceID = id
        preferredTrainerID = id
        if bikeBindings == nil { UserDefaults.standard.set(id.uuidString, forKey: "sensorPreferredTrainerID") }
        else { persistBikeConfiguration() }
        trainerName = displayName(for: peripheral)
        trainerHasControl = false
        trainerIsRunning = false
        trainerTargetResistance = nil
        trainerTargetPower = nil
        trainerTargetGrade = nil
        publishTrainerMetadata(for: id)
        trainerControlStatus = (trainerName ?? "Trainer") + " gewählt – Steuerung anfordern"
    }

    func requestTrainerControl() { sendTrainerCommand(.requestControl) }
    func startTrainer() { sendTrainerCommand(.startOrResume) }
    func pauseTrainer() { sendTrainerCommand(.pause) }
    func emergencyStopTrainer() { sendTrainerCommand(.stop) }
    func setTrainerResistance(_ value: Double) { sendTrainerCommand(.setResistance(value)) }
    func setTrainerPower(_ watts: Int) { sendTrainerCommand(.setPower(watts)) }

    func setTrainerGrade(_ percent: Double) {
        if trainerCapabilities.indoorBikeSimulation {
            sendTrainerCommand(.setSimulationGrade(percent))
        } else {
            sendTrainerCommand(.setInclination(percent))
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let advertisedServices = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let overflowServices = advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID] ?? []
        let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] ?? [:]
        let serviceUUIDs = Array(Set(advertisedServices + overflowServices + Array(serviceData.keys)))
        let name = advertisedName ?? peripheral.name
        let trainer = serviceUUIDs.contains(CBUUID(string: "1826"))
        let click = serviceUUIDs.contains { Self.clickServices.contains($0) } || isClickName(name)
        let connectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? true
        guard BikeSensorDiscoveryPolicy.shouldDisplay(
            services: serviceUUIDs.map(\.uuidString), name: name,
            known: rememberedIDs.contains(peripheral.identifier), click: click,
            manualScan: manualScanActive, connectable: connectable) else { return }
        ensureRecord(for: peripheral, name: name, rssi: RSSI.intValue)
        if !serviceUUIDs.isEmpty {
            addServiceNames(serviceUUIDs, to: peripheral.identifier)
        }
        let manufacturerData = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        let identity = manufacturerData.flatMap(ClickManufacturerIdentity.init(data:))
        let advertisesClick = serviceUUIDs.contains { Self.clickServices.contains($0) }
        if trainer { removeClickClassification(peripheral.identifier) }
        else if advertisesClick || isClickName(peripheral.name ?? advertisedName) {
            markClick(peripheral.identifier, suggestedSide: identity?.side)
        }
        peripherals[peripheral.identifier] = peripheral
        peripheral.delegate = self
        if reconnectIDs().contains(peripheral.identifier) {
            desiredConnections.insert(peripheral.identifier)
            attemptKnownConnection(peripheral)
        }
        publishDevices()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        if !connectionAllowed(peripheral.identifier) { central.cancelPeripheralConnection(peripheral); return }
        nextAutoAttempt.removeValue(forKey: peripheral.identifier)
        clickReconnectTasks.removeValue(forKey: peripheral.identifier)?.cancel()
        updateConnectionState(for: peripheral)
        revolutionStates.removeValue(forKey: peripheral.identifier)
        if isTrainer(peripheral.identifier) { removeClickClassification(peripheral.identifier) }
        publishDevices()
        status = "\(displayName(for: peripheral)) verbunden"
        if records[peripheral.identifier]?.isClick == true {
            var session = clickSessions[peripheral.identifier] ?? ClickSessionMachine()
            if session.phase == .discovered || session.phase == .disconnected || session.phase == .attention {
                _ = session.advance(to: .connecting)
            }
            _ = session.advance(to: .discovering)
            clickSessions[peripheral.identifier] = session
            updateClickSnapshot(peripheral.identifier)
            scheduleClickDeadline(peripheral, seconds: 20, message: "Click-GATT nicht vollständig gefunden")
        }
        peripheral.discoverServices(Self.supportedServices + Self.clickServices)
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        if records[peripheral.identifier]?.isClick == true,
           desiredConnections.contains(peripheral.identifier) {
            records[peripheral.identifier]?.connectionState = "Fehler"
            failClick(peripheral.identifier, error?.localizedDescription ?? "Click-Verbindung fehlgeschlagen")
            publishDevices()
            scheduleClickReconnect(peripheral)
            return
        }
        if desiredConnections.contains(peripheral.identifier) { retrySensor(peripheral) }
        records[peripheral.identifier]?.connectionState = "Fehler"
        publishDevices()
        status = error?.localizedDescription ?? "Sensorverbindung fehlgeschlagen"
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        updateConnectionState(for: peripheral)
        let id = peripheral.identifier
        revolutionStates.removeValue(forKey: id)
        records[id]?.heartRateBpm = nil
        records[id]?.cadenceRpm = nil
        records[id]?.powerWatts = nil
        records[id]?.pedalBalancePercent = nil
        records[id]?.speedKmh = nil
        records[id]?.temperatureCelsius = nil
        records[id]?.totalEnergyKcal = nil
        for metric in SensorMetricKind.allCases { metricUpdateTimes[metric]?.removeValue(forKey: id) }
        clearLiveValues(from: id)
        clearTrainerSelection(deviceID: peripheral.identifier)
        records[peripheral.identifier]?.canControlFTMS = false
        ftmsControlPoints.removeValue(forKey: peripheral.identifier)
        ftmsCapabilities.removeValue(forKey: peripheral.identifier)
        ftmsResistanceRanges.removeValue(forKey: peripheral.identifier)
        ftmsInclinationRanges.removeValue(forKey: peripheral.identifier)
        ftmsPowerRanges.removeValue(forKey: peripheral.identifier)
        cancelClickDeadline(peripheral.identifier)
        clickWriteCharacteristics.removeValue(forKey: peripheral.identifier)
        clickSubscribedUUIDs.removeValue(forKey: peripheral.identifier)
        clickWriteQueues.removeValue(forKey: peripheral.identifier)
        clickTrackers[peripheral.identifier]?.reset()
        if records[peripheral.identifier]?.isClick == true {
            var session = clickSessions[peripheral.identifier] ?? ClickSessionMachine()
            _ = session.advance(to: .disconnected)
            clickSessions[peripheral.identifier] = session
            updateClickSnapshot(peripheral.identifier)
        }
        publishDevices()
        if desiredConnections.contains(peripheral.identifier), central.state == .poweredOn {
            if records[peripheral.identifier]?.isClick == true {
                scheduleClickReconnect(peripheral)
            } else {
                records[peripheral.identifier]?.connectionState = "Verbindet"
                publishDevices()
                retrySensor(peripheral)
            }
        } else if let error {
            status = "Sensor getrennt: \(error.localizedDescription)"
        } else {
            status = "Sensor getrennt"
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard connectionAllowed(peripheral.identifier) else { return }
        if let error {
            status = "Dienste nicht lesbar: \(error.localizedDescription)"
            return
        }
        let services = peripheral.services ?? []
        addServiceNames(services.map(\.uuid), to: peripheral.identifier)
        let discoveredClickService = services.contains { Self.clickServices.contains($0.uuid) }
        let hasSensorService = BikeSensorDiscoveryPolicy.hasMeasurementService(services.map { $0.uuid.uuidString })
        // Validate GATT services before persisting a newly chosen device.
        if !hasSensorService && !discoveredClickService && !rememberedIDs.contains(peripheral.identifier) {
            desiredConnections.remove(peripheral.identifier)
            status = "\(displayName(for: peripheral)): kein unterstützter Fahrradsensor"
            manager.cancelPeripheralConnection(peripheral)
            publishDevices()
            return
        }
        if hasSensorService || discoveredClickService {
            remember(peripheral.identifier)
            rememberBikeBinding(peripheral.identifier)
        }
        let wasKnownClick = records[peripheral.identifier]?.isClick == true
        if services.contains(where: { $0.uuid == CBUUID(string: "1826") }) || isTrainer(peripheral.identifier) {
            removeClickClassification(peripheral.identifier)
        } else if discoveredClickService {
            markClick(peripheral.identifier, suggestedSide: clickSuggestedSides[peripheral.identifier])
            if !wasKnownClick {
                var session = clickSessions[peripheral.identifier] ?? ClickSessionMachine()
                _ = session.advance(to: .connecting)
                _ = session.advance(to: .discovering)
                clickSessions[peripheral.identifier] = session
                updateClickSnapshot(peripheral.identifier)
                scheduleClickDeadline(peripheral, seconds: 20, message: "Click-GATT nicht vollständig gefunden")
            }
        }
        if records[peripheral.identifier]?.isClick == true,
           !discoveredClickService {
            failClick(peripheral.identifier, "Click-Dienst wurde nicht angeboten")
            manager.cancelPeripheralConnection(peripheral)
            return
        }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        if let error {
            status = "Sensordaten nicht lesbar: \(error.localizedDescription)"
            return
        }
        let id = peripheral.identifier
        guard connectionAllowed(id) else { return }
        let isClickService = Self.clickServices.contains(service.uuid)
        if isClickService && isTrainer(id) { return }
        if isClickService {
            var session = clickSessions[id] ?? ClickSessionMachine()
            _ = session.advance(to: .subscribing)
            clickSessions[id] = session
        }
        for characteristic in service.characteristics ?? [] {
            let uuid = characteristic.uuid.uuidString.uppercased()
            if uuid == "2AD9",
               characteristic.properties.contains(.write) {
                ftmsControlPoints[id] = characteristic
            }
            if records[id]?.isClick == true, uuid == ClickGATT.write.uppercased(),
               characteristic.properties.contains(.write) || characteristic.properties.contains(.writeWithoutResponse) {
                clickWriteCharacteristics[id] = characteristic
            }
            if characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate) {
                peripheral.setNotifyValue(true, for: characteristic)
            }
            if characteristic.properties.contains(.read) {
                peripheral.readValue(for: characteristic)
            }
        }
        if isClickService { maybeInitializeClick(peripheral) }
        if preferredTrainerID == id, trainerDeviceID == nil, ftmsControlPoints[id] != nil {
            records[id]?.canControlFTMS = true
            selectTrainer(id)
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let uuid = characteristic.uuid.uuidString.uppercased()
        let id = peripheral.identifier
        if Self.clickNotificationUUIDs.contains(uuid), records[id]?.isClick == true {
            if let error {
                failClick(id, "Click-Benachrichtigung fehlt: \(error.localizedDescription)")
                manager.cancelPeripheralConnection(peripheral)
                return
            }
            if characteristic.isNotifying {
                clickSubscribedUUIDs[id, default: []].insert(uuid)
            } else {
                clickSubscribedUUIDs[id]?.remove(uuid)
            }
            maybeInitializeClick(peripheral)
            return
        }
        guard uuid == "2AD9" else { return }
        if let error {
            records[id]?.canControlFTMS = false
            publishDevices()
            if trainerDeviceID == id {
                trainerControlStatus = "FTMS-Bestätigungen nicht verfügbar: \(error.localizedDescription)"
            }
            return
        }
        records[id]?.canControlFTMS = characteristic.isNotifying
        publishDevices()
        if trainerDeviceID == id, !characteristic.isNotifying {
            loseTrainerControl("FTMS-Bestätigungen wurden deaktiviert")
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil, let data = characteristic.value else { return }
        let id = peripheral.identifier
        guard connectionAllowed(id) else { return }
        let receivedAt = Date()
        do {
            switch characteristic.uuid.uuidString.uppercased() {
            case "2A37":
                let measurement = try BikeSensorParser.heartRate(data)
                records[id]?.heartRateBpm = measurement.beatsPerMinute
                markUpdated(.heartRate, deviceID: id, at: receivedAt)
                recalculate(.heartRate)
            case "2A5B":
                updateRevolutions(
                    try BikeSensorParser.cyclingSpeedAndCadence(data),
                    profile: .csc, deviceID: id,
                    receivedAt: receivedAt
                )
            case "2A63":
                let measurement = try BikeSensorParser.cyclingPower(data)
                records[id]?.powerWatts = measurement.watts
                markUpdated(.power, deviceID: id, at: receivedAt)
                recalculate(.power)
                records[id]?.pedalBalancePercent = measurement.pedalPowerBalancePercent
                if measurement.pedalPowerBalancePercent != nil {
                    markUpdated(.pedalBalance, deviceID: id, at: receivedAt)
                }
                recalculate(.pedalBalance)
                updateRevolutions(
                    RevolutionMeasurement(
                        wheelRevolutions: measurement.wheelRevolutions,
                        wheelEventTime: measurement.wheelEventTime,
                        crankRevolutions: measurement.crankRevolutions,
                        crankEventTime: measurement.crankEventTime
                    ),
                    profile: .cyclingPower, deviceID: id,
                    receivedAt: receivedAt
                )
            case "2AD2":
                let measurement = try BikeSensorParser.indoorBikeData(data)
                if let value = measurement.speedKmh { records[id]?.speedKmh = value; markUpdated(.speed, deviceID: id, at: receivedAt); recalculate(.speed) }
                if let value = measurement.cadenceRpm { records[id]?.cadenceRpm = value; markUpdated(.cadence, deviceID: id, at: receivedAt); recalculate(.cadence) }
                if let value = measurement.powerWatts { records[id]?.powerWatts = value; markUpdated(.power, deviceID: id, at: receivedAt); recalculate(.power) }
                if let value = measurement.heartRateBpm { records[id]?.heartRateBpm = value; markUpdated(.heartRate, deviceID: id, at: receivedAt); recalculate(.heartRate) }
                if let value = measurement.totalEnergyKcal {
                    records[id]?.totalEnergyKcal = value
                    markUpdated(.totalEnergy, deviceID: id, at: receivedAt)
                    recalculate(.totalEnergy)
                }
                if let value = measurement.resistanceLevel {
                    resistanceLevel = value
                    resistanceSource = id
                }
            case "2A19":
                let level = try BikeSensorParser.batteryLevel(data)
                records[id]?.batteryPercent = level
                markUpdated(.battery, deviceID: id, at: receivedAt)
                recalculate(.battery)
            case "2A6E":
                let value = try BikeSensorParser.temperatureCelsius(data)
                records[id]?.temperatureCelsius = value
                markUpdated(.temperature, deviceID: id, at: receivedAt)
                recalculate(.temperature)
            case "2A29": records[id]?.manufacturer = decodedString(data)
            case "2A24": records[id]?.model = decodedString(data)
            case "2A26": records[id]?.firmware = decodedString(data)
            case "2A27": records[id]?.hardware = decodedString(data)
            case "2ACC":
                ftmsCapabilities[id] = try FTMSControlCodec.targetCapabilities(data)
                if trainerDeviceID == id { publishTrainerMetadata(for: id) }
            case "2AD5":
                ftmsInclinationRanges[id] = try FTMSControlCodec.valueRange(data, resolution: 0.1)
                if trainerDeviceID == id { publishTrainerMetadata(for: id) }
            case "2AD6":
                ftmsResistanceRanges[id] = try FTMSControlCodec.valueRange(data, resolution: 0.1)
                if trainerDeviceID == id { publishTrainerMetadata(for: id) }
            case "2AD8":
                ftmsPowerRanges[id] = try FTMSControlCodec.valueRange(data, resolution: 1)
                if trainerDeviceID == id { publishTrainerMetadata(for: id) }
            case "2AD9":
                handleTrainerResponse(try FTMSControlCodec.response(data), deviceID: id)
            case "2ADA":
                handleTrainerStatus(try FTMSControlCodec.machineStatus(data), deviceID: id)
            case ClickGATT.notify.uppercased(), ClickGATT.indicate.uppercased():
                try handleClickPacket(data, peripheral: peripheral)
            default: break
            }
            publishDevices()
        } catch is ClickPacketError {
            if Self.clickNotificationUUIDs.contains(characteristic.uuid.uuidString.uppercased()) {
                records[id]?.clickIssue = "Ungültiges Click-Paket verworfen"
                status = "Click-Paket von \(displayName(for: peripheral)) war ungültig"
                publishDevices()
            }
        } catch SensorParseError.truncated {
            status = "Unvollständiges Sensorpaket von \(displayName(for: peripheral))"
        } catch {
            status = "Sensordaten konnten nicht gelesen werden"
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didWriteValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        let uuid = characteristic.uuid.uuidString.uppercased()
        if uuid == ClickGATT.write.uppercased(), records[peripheral.identifier]?.isClick == true {
            if let error {
                failClick(peripheral.identifier, "Click-Schreibfehler: \(error.localizedDescription)")
                manager.cancelPeripheralConnection(peripheral)
            }
            return
        }
        guard uuid == "2AD9",
              trainerDeviceID == peripheral.identifier,
              trainerPendingCommand != nil else { return }
        if let error {
            failTrainerCommand("Trainerbefehl konnte nicht gesendet werden: \(error.localizedDescription)")
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        flushClickWriteQueue(peripheral)
    }

    private func markClick(_ id: UUID, suggestedSide: ClickControllerSide?) {
        guard !isTrainer(id) else { return }
        records[id]?.isClick = true
        if let suggestedSide { clickSuggestedSides[id] = suggestedSide }
        if clickSessions[id] == nil { clickSessions[id] = ClickSessionMachine() }
        if clickTrackers[id] == nil {
            var tracker = ClickButtonTracker()
            tracker.debounce = ClickGearConfiguration.standard.debounce
            tracker.longPress = ClickGearConfiguration.standard.longPress
            clickTrackers[id] = tracker
        }
        if let assigned = clickRegistry.side(for: id) {
            records[id]?.clickSide = assigned.label
        } else if let suggestedSide, bikeBindings == nil || desiredConnections.contains(id) {
            if clickRegistry.id(for: suggestedSide) == nil {
                try? clickRegistry.assign(id, to: suggestedSide)
                records[id]?.clickSide = suggestedSide.label
                persistClickRegistry()
            } else {
                records[id]?.clickIssue = "\(suggestedSide.label) ist bereits einem Click zugeordnet"
            }
        }
        updateClickSnapshot(id)
    }

    private func maybeInitializeClick(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier
        guard records[id]?.isClick == true,
              let write = clickWriteCharacteristics[id],
              Self.clickNotificationUUIDs.isSubset(of: clickSubscribedUUIDs[id] ?? []) else { return }
        var session = clickSessions[id] ?? ClickSessionMachine()
        guard session.phase == .subscribing else { return }
        guard session.advance(to: .initializing) else { return }
        clickSessions[id] = session
        updateClickSnapshot(id)
        guard sendClickPayload(ClickGATT.initialize, to: peripheral, characteristic: write) else {
            failClick(id, "Click-Initialisierung konnte nicht gesendet werden")
            manager.cancelPeripheralConnection(peripheral)
            return
        }
        _ = session.advance(to: .awaitingInput)
        clickSessions[id] = session
        updateClickSnapshot(id)
        scheduleClickDeadline(peripheral, seconds: 10, message: "Click antwortet nicht auf RideOn")
    }

    @discardableResult
    private func sendClickPayload(
        _ payload: Data,
        to peripheral: CBPeripheral,
        characteristic: CBCharacteristic
    ) -> Bool {
        guard payload == ClickGATT.initialize || payload == ClickGATT.readDeviceInfo else { return false }
        if characteristic.properties.contains(.write) {
            guard payload.count <= peripheral.maximumWriteValueLength(for: .withResponse) else { return false }
            peripheral.writeValue(payload, for: characteristic, type: .withResponse)
            return true
        }
        guard characteristic.properties.contains(.writeWithoutResponse),
              payload.count <= peripheral.maximumWriteValueLength(for: .withoutResponse) else { return false }
        if peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(payload, for: characteristic, type: .withoutResponse)
        } else {
            var queue = clickWriteQueues[peripheral.identifier] ?? []
            guard queue.count < 4 else { return false }
            queue.append(payload)
            clickWriteQueues[peripheral.identifier] = queue
        }
        return true
    }

    private func flushClickWriteQueue(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier
        guard let characteristic = clickWriteCharacteristics[id],
              characteristic.properties.contains(.writeWithoutResponse) else { return }
        var queue = clickWriteQueues[id] ?? []
        while peripheral.canSendWriteWithoutResponse, let payload = queue.first {
            queue.removeFirst()
            peripheral.writeValue(payload, for: characteristic, type: .withoutResponse)
        }
        clickWriteQueues[id] = queue
    }

    private func handleClickPacket(_ data: Data, peripheral: CBPeripheral) throws {
        let id = peripheral.identifier
        let packet = try ClickPacketDecoder.decode(data)
        switch packet {
        case .handshake:
            cancelClickDeadline(id)
            var session = clickSessions[id] ?? ClickSessionMachine()
            guard session.phase == .awaitingInput, session.advance(to: .receiving) else { return }
            clickSessions[id] = session
            clickReconnectPolicies[id, default: ClickReconnectPolicy()].succeeded()
            records[id]?.clickIssue = nil
            if let write = clickWriteCharacteristics[id] {
                _ = sendClickPayload(ClickGATT.readDeviceInfo, to: peripheral, characteristic: write)
            }
        case .encryptionRequired:
            failClick(id, "Click verlangt eine nicht dokumentierte Verschlüsselung")
            manager.cancelPeripheralConnection(peripheral)
        case let .buttons(pressed, _):
            guard clickSessions[id]?.phase == .receiving else { return }
            let assignedSide = clickRegistry.side(for: id) ?? clickSuggestedSides[id]
            let accepted: Set<ClickButton>
            if let assignedSide {
                accepted = Set(pressed.filter { $0.side == assignedSide })
            } else {
                accepted = pressed
            }
            var tracker = clickTrackers[id] ?? ClickButtonTracker()
            let events = tracker.update(accepted, at: ProcessInfo.processInfo.systemUptime)
            clickTrackers[id] = tracker
            for event in events where event.phase == .down { indoorClickEvents.send(event.button) }
            if let event = events.last {
                records[id]?.clickLastButton = "\(clickButtonName(event.button)) \(clickPhaseName(event.phase))"
                records[id]?.clickIssue = nil
                clickStatus = "Click \(records[id]?.clickSide ?? "ohne Seite"): \(records[id]?.clickLastButton ?? "Eingabe")"
            }
            var session = clickSessions[id] ?? ClickSessionMachine()
            _ = session.advance(to: .receiving)
            clickSessions[id] = session
        case let .battery(percent):
            records[id]?.batteryPercent = percent
        case .idle:
            break
        case .stopped:
            failClick(id, "Click hat die Übertragung beendet")
        case .lostControl:
            failClick(id, "Click-Steuerung wurde von einem anderen Gerät übernommen")
            manager.cancelPeripheralConnection(peripheral)
        case .unknown:
            break
        }
        updateClickSnapshot(id)
        publishDevices()
    }

    private func scheduleClickDeadline(_ peripheral: CBPeripheral, seconds: TimeInterval, message: String) {
        let id = peripheral.identifier
        cancelClickDeadline(id)
        let task = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self, let peripheral,
                  self.desiredConnections.contains(id),
                  !self.isTrainer(id), self.records[id]?.isClick == true,
                  self.clickSessions[id]?.phase != .receiving else { return }
            self.failClick(id, message)
            self.manager.cancelPeripheralConnection(peripheral)
        }
        clickDeadlines[id] = task
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: task)
    }

    private func cancelClickDeadline(_ id: UUID) {
        clickDeadlines.removeValue(forKey: id)?.cancel()
    }

    private func scheduleClickReconnect(_ peripheral: CBPeripheral) {
        let id = peripheral.identifier
        clickReconnectTasks.removeValue(forKey: id)?.cancel()
        var policy = clickReconnectPolicies[id] ?? ClickReconnectPolicy()
        guard let delay = policy.nextDelay() else {
            clickReconnectPolicies[id] = policy
            clickReconnectPolicies[id] = ClickReconnectPolicy()
            nextAutoAttempt[id] = Date().addingTimeInterval(30)
            failClick(id, "Click schläft – automatische Wiederverbindung bleibt aktiv")
            return
        }
        clickReconnectPolicies[id] = policy
        records[id]?.connectionState = "Wartet \(Int(delay)) s"
        publishDevices()
        let task = DispatchWorkItem { [weak self, weak peripheral] in
            guard let self else { return }
            self.clickReconnectTasks.removeValue(forKey: id)
            guard let peripheral,
                  self.desiredConnections.contains(id),
                  self.connectionAllowed(id),
                  self.manager.state == .poweredOn,
                  peripheral.state == .disconnected else { return }
            var session = self.clickSessions[id] ?? ClickSessionMachine()
            _ = session.advance(to: .connecting)
            self.clickSessions[id] = session
            self.records[id]?.connectionState = "Verbindet"
            self.updateClickSnapshot(id)
            self.publishDevices()
            self.manager.connect(peripheral)
        }
        clickReconnectTasks[id] = task
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: task)
    }

    private func failClick(_ id: UUID, _ message: String) {
        var session = clickSessions[id] ?? ClickSessionMachine()
        session.fail(message)
        clickSessions[id] = session
        records[id]?.clickIssue = message
        updateClickSnapshot(id)
        publishDevices()
    }

    private func updateClickSnapshot(_ id: UUID) {
        guard records[id]?.isClick == true else { return }
        if let phase = clickSessions[id]?.phase {
            records[id]?.clickPhase = clickPhaseName(phase)
        }
        if let assigned = clickRegistry.side(for: id) {
            records[id]?.clickSide = assigned.label
        }
        let receiving = records.values.filter { $0.isClick && $0.clickPhase == "Empfängt" }.count
        if receiving > 0 {
            clickStatus = "\(receiving) Click-Controller empfangen Eingaben"
        } else {
            clickStatus = "Keine Click-Controller empfangen Eingaben"
        }
    }

    private func restoreClickRegistry() {
        guard let data = UserDefaults.standard.data(forKey: Self.clickRegistryDefaultsKey),
              let registry = try? JSONDecoder().decode(ClickControllerRegistry.self, from: data) else { return }
        clickRegistry = registry
    }

    private func persistClickRegistry() {
        if bikeBindings != nil { persistBikeConfiguration(); return }
        guard let data = try? JSONEncoder().encode(clickRegistry) else { return }
        UserDefaults.standard.set(data, forKey: Self.clickRegistryDefaultsKey)
    }

    private func isClickName(_ name: String?) -> Bool {
        name?.localizedCaseInsensitiveContains("zwift click") == true
    }

    private func clickButtonName(_ button: ClickButton) -> String {
        switch button {
        case .left: return "Links"
        case .up: return "Hoch"
        case .right: return "Rechts"
        case .down: return "Runter"
        case .a: return "A"
        case .b: return "B"
        case .y: return "Y"
        case .z: return "Z"
        case .minus: return "Minus"
        case .plus: return "Plus"
        }
    }

    private func clickPhaseName(_ phase: ClickButtonPhase) -> String {
        switch phase {
        case .down: return "gedrückt"
        case .up: return "losgelassen"
        case .longPress: return "lange gedrückt"
        }
    }

    private func clickPhaseName(_ phase: ClickSessionPhase) -> String {
        switch phase {
        case .discovered: return "Gefunden"
        case .connecting: return "Verbindet"
        case .discovering: return "Liest Dienste"
        case .subscribing: return "Abonniert Eingaben"
        case .initializing: return "Initialisiert"
        case .awaitingInput: return "Wartet auf Click"
        case .receiving: return "Empfängt"
        case .attention: return "Prüfen"
        case .disconnected: return "Getrennt"
        }
    }

    private func sendTrainerCommand(_ command: FTMSControlCommand) {
        guard !trainerCommandInFlight else {
            trainerControlStatus = "Der vorige Trainerbefehl wartet noch auf Bestätigung"
            return
        }
        guard let id = trainerDeviceID,
              let peripheral = peripherals[id], peripheral.state == .connected,
              let controlPoint = ftmsControlPoints[id],
              records[id]?.canControlFTMS == true else {
            trainerControlStatus = "Kein steuerbarer FTMS-Trainer verbunden"
            return
        }
        if command != .requestControl, !trainerHasControl {
            trainerControlStatus = "Zuerst die Trainersteuerung anfordern"
            return
        }
        do {
            let payload = try FTMSControlCodec.encode(
                command,
                capabilities: ftmsCapabilities[id] ?? FTMSTargetCapabilities(),
                resistanceRange: ftmsResistanceRanges[id],
                inclinationRange: ftmsInclinationRanges[id],
                powerRange: ftmsPowerRanges[id]
            )
            trainerPendingCommand = command
            trainerCommandInFlight = true
            trainerControlStatus = "\(command.title) …"
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.trainerPendingCommand == command else { return }
                self.failTrainerCommand("Keine Bestätigung vom Trainer – Befehl abgebrochen")
            }
            trainerCommandTimeout?.cancel()
            trainerCommandTimeout = timeout
            peripheral.writeValue(payload, for: controlPoint, type: .withResponse)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timeout)
        } catch FTMSControlError.unsupported {
            trainerControlStatus = "Diese Funktion meldet der Trainer nicht als unterstützt"
        } catch FTMSControlError.rangeUnavailable {
            trainerControlStatus = "Der Trainer hat seinen zulässigen Wertebereich noch nicht geliefert"
        } catch FTMSControlError.outOfRange {
            trainerControlStatus = "Der Zielwert liegt außerhalb des sicheren Trainerbereichs"
        } catch {
            trainerControlStatus = "Trainerbefehl konnte nicht vorbereitet werden"
        }
    }

    private func handleTrainerResponse(_ response: FTMSControlResponse, deviceID: UUID) {
        guard trainerDeviceID == deviceID, let command = trainerPendingCommand else { return }
        guard response.requestOpcode == command.opcode else {
            trainerControlStatus = "Unerwartete FTMS-Antwort – warte auf den laufenden Befehl"
            return
        }
        trainerCommandTimeout?.cancel()
        trainerCommandTimeout = nil
        trainerPendingCommand = nil
        trainerCommandInFlight = false
        guard response.result == .success else {
            if response.result == .controlNotPermitted { trainerHasControl = false }
            trainerControlStatus = response.result.message
            return
        }
        switch command {
        case .requestControl:
            trainerHasControl = true
            trainerControlStatus = "Trainersteuerung übernommen"
        case .startOrResume:
            trainerIsRunning = true
            trainerControlStatus = "Trainer läuft"
        case .stop:
            trainerIsRunning = false
            trainerControlStatus = "Trainer gestoppt"
        case .pause:
            trainerIsRunning = false
            trainerControlStatus = "Trainer pausiert"
        case let .setResistance(value):
            trainerTargetResistance = value
            trainerControlStatus = String(format: "Widerstand %.1f bestätigt", value)
        case let .setPower(watts):
            trainerTargetPower = watts
            trainerControlStatus = "ERG \(watts) W bestätigt"
        case let .setInclination(percent), let .setSimulationGrade(percent):
            trainerTargetGrade = percent
            trainerControlStatus = String(format: "Steigung %.1f %% bestätigt", percent)
        }
    }

    private func handleTrainerStatus(_ trainerStatus: FTMSMachineStatus, deviceID: UUID) {
        guard trainerDeviceID == deviceID else { return }
        switch trainerStatus {
        case .reset:
            trainerIsRunning = false
            trainerControlStatus = "Trainer wurde zurückgesetzt"
        case .stopped:
            trainerIsRunning = false
            trainerControlStatus = "Trainer wurde am Gerät gestoppt"
        case .paused:
            trainerIsRunning = false
            trainerControlStatus = "Trainer wurde am Gerät pausiert"
        case .safetyStop:
            trainerIsRunning = false
            trainerControlStatus = "Sicherheitsstopp am Trainer"
        case .started:
            trainerIsRunning = true
            trainerControlStatus = "Trainer wurde am Gerät gestartet"
        case .controlPermissionLost:
            loseTrainerControl("Trainersteuerung wurde von einem anderen Gerät übernommen")
        case .other:
            break
        }
    }

    private func publishTrainerMetadata(for id: UUID) {
        trainerCapabilities = ftmsCapabilities[id] ?? FTMSTargetCapabilities()
        trainerResistanceRange = ftmsResistanceRanges[id]
        trainerInclinationRange = ftmsInclinationRanges[id]
        trainerPowerRange = ftmsPowerRanges[id]
    }

    private func failTrainerCommand(_ message: String) {
        trainerCommandTimeout?.cancel()
        trainerCommandTimeout = nil
        trainerPendingCommand = nil
        trainerCommandInFlight = false
        trainerControlStatus = message
    }

    private func loseTrainerControl(_ message: String) {
        failTrainerCommand(message)
        trainerHasControl = false
        trainerIsRunning = false
    }

    private func clearTrainerSelection(deviceID: UUID) {
        guard trainerDeviceID == deviceID else { return }
        loseTrainerControl("Trainer getrennt – Steuerung und Ziele wurden verworfen")
        trainerDeviceID = nil
        trainerName = nil
        trainerCapabilities = FTMSTargetCapabilities()
        trainerResistanceRange = nil
        trainerInclinationRange = nil
        trainerPowerRange = nil
        trainerTargetResistance = nil
        trainerTargetPower = nil
        trainerTargetGrade = nil
    }

    private func updateRevolutions(
        _ measurement: RevolutionMeasurement,
        profile: BikeRevolutionProfile,
        deviceID: UUID,
        receivedAt: Date
    ) {
        var tracker = revolutionStates[deviceID]?[profile] ?? BikeRevolutionTracker()
        let values = tracker.update(measurement, profile: profile,
                                    circumference: wheelCircumferenceMeters, at: receivedAt)
        revolutionStates[deviceID, default: [:]][profile] = tracker
        if let speed = values.speedKmh {
            records[deviceID]?.speedKmh = speed
            markUpdated(.speed, deviceID: deviceID, at: receivedAt)
            recalculate(.speed)
        }
        if let cadence = values.cadenceRpm {
            records[deviceID]?.cadenceRpm = cadence
            markUpdated(.cadence, deviceID: deviceID, at: receivedAt)
            recalculate(.cadence)
        }
    }

    private func ensureRecord(for peripheral: CBPeripheral, name: String?, rssi: Int) {
        let id = peripheral.identifier
        if records[id] == nil {
            records[id] = SensorDeviceSnapshot(
                id: id,
                name: name ?? "Unbekanntes Gerät",
                rssi: rssi,
                connectionState: connectionName(peripheral.state),
                services: [],
                heartRateBpm: nil,
                cadenceRpm: nil,
                powerWatts: nil,
                pedalBalancePercent: nil,
                speedKmh: nil,
                temperatureCelsius: nil,
                batteryPercent: nil,
                totalEnergyKcal: nil,
                manufacturer: nil,
                model: nil,
                canControlFTMS: false,
                isClick: false,
                clickSide: nil,
                clickPhase: nil,
                clickLastButton: nil,
                clickIssue: nil,
                firmware: nil,
                hardware: nil
            )
        } else {
            if let name, !name.isEmpty { records[id]?.name = name }
            records[id]?.rssi = rssi
        }
    }

    private func updateConnectionState(for peripheral: CBPeripheral) {
        ensureRecord(for: peripheral, name: peripheral.name, rssi: records[peripheral.identifier]?.rssi ?? 0)
        records[peripheral.identifier]?.connectionState = connectionName(peripheral.state)
        publishDevices()
    }

    private func addServiceNames(_ uuids: [CBUUID], to id: UUID) {
        var names = Set(records[id]?.services ?? [])
        for uuid in uuids {
            if let name = serviceName(uuid) { names.insert(name) }
        }
        records[id]?.services = names.sorted()
    }

    private func publishDevices() {
        guard !publishPending else { return }
        publishPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self else { return }
            self.publishPending = false
            self.flushDevices()
        }
    }

    private func flushDevices() {
        let snapshot = records.values.sorted {
            let a = rememberedIDs.firstIndex(of: $0.id) ?? Int.max
            let b = rememberedIDs.firstIndex(of: $1.id) ?? Int.max
            if a != b { return a < b }
            if $0.isConnected != $1.isConnected { return $0.isConnected }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        if snapshot != devices { devices = snapshot }
    }

    private func markUpdated(_ metric: SensorMetricKind, deviceID: UUID, at date: Date) {
        metricUpdateTimes[metric, default: [:]][deviceID] = date
    }

    private func sourceID(for metric: SensorMetricKind) -> UUID? {
        switch metric {
        case .heartRate: return heartRateSource
        case .cadence: return cadenceSource
        case .power: return powerSource
        case .speed: return speedSource
        case .pedalBalance: return balanceSource
        case .temperature: return temperatureSource
        case .battery: return batterySource
        case .totalEnergy: return energySource
        }
    }

    private func hasValue(_ record: SensorDeviceSnapshot, for metric: SensorMetricKind) -> Bool {
        switch metric {
        case .heartRate: return record.heartRateBpm != nil
        case .cadence: return record.cadenceRpm != nil
        case .power: return record.powerWatts != nil
        case .speed: return record.speedKmh != nil
        case .pedalBalance: return record.pedalBalancePercent != nil
        case .temperature: return record.temperatureCelsius != nil
        case .battery: return record.batteryPercent != nil
        case .totalEnergy: return record.totalEnergyKcal != nil
        }
    }

    private func recalculate(_ metric: SensorMetricKind) {
        let times = metricUpdateTimes[metric] ?? [:]
        let candidates = records.values.map {
            SensorSourceCandidate(
                deviceID: $0.id,
                isConnected: $0.isConnected && connectionAllowed($0.id),
                hasValue: hasValue($0, for: metric),
                updatedAt: times[$0.id] ?? .distantPast
            )
        }
        let selectedID = SensorSourceSelector.select(
            from: candidates,
            preferredDeviceID: sourcePreferences.preferredDeviceID(for: metric)
        )
        let record = selectedID.flatMap { records[$0] }
        let updatedAt = selectedID.flatMap { times[$0] }

        switch metric {
        case .heartRate:
            heartRateBpm = record?.heartRateBpm
            heartRateSource = selectedID
            heartRateUpdatedAt = updatedAt
        case .cadence:
            cadenceRpm = record?.cadenceRpm
            cadenceSource = selectedID
            cadenceUpdatedAt = updatedAt
        case .power:
            powerWatts = record?.powerWatts
            powerSource = selectedID
            powerUpdatedAt = updatedAt
        case .speed:
            speedKmh = record?.speedKmh
            speedSource = selectedID
        case .pedalBalance:
            pedalBalancePercent = record?.pedalBalancePercent
            balanceSource = selectedID
        case .temperature:
            temperatureCelsius = record?.temperatureCelsius
            temperatureSource = selectedID
            temperatureUpdatedAt = updatedAt
        case .battery:
            batteryPercent = record?.batteryPercent
            batterySource = selectedID
        case .totalEnergy:
            totalEnergyKcal = record?.totalEnergyKcal
            energySource = selectedID
        }
    }

    private func clearLiveValues(from id: UUID) {
        for metric in SensorMetricKind.allCases where sourceID(for: metric) == id {
            recalculate(metric)
        }
        if resistanceSource == id { resistanceLevel = nil; resistanceSource = nil }
    }

    private func displayName(for peripheral: CBPeripheral) -> String {
        records[peripheral.identifier]?.name ?? peripheral.name ?? "Sensor"
    }

    private func decodedString(_ data: Data) -> String? {
        String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func connectionName(_ state: CBPeripheralState) -> String {
        switch state {
        case .connected: return "Verbunden"
        case .connecting: return "Verbindet"
        case .disconnecting: return "Trennt"
        case .disconnected: return "Getrennt"
        @unknown default: return "Unbekannt"
        }
    }

    private func serviceName(_ uuid: CBUUID) -> String? {
        switch uuid.uuidString.uppercased() {
        case "180D": return "Puls"
        case "1816": return "Tempo/Kadenz"
        case "1818": return "Leistung"
        case "1826": return "FTMS"
        case "180F": return "Batterie"
        case "180A": return "Geräteinfo"
        case "181A": return "Umgebung"
        case "1819": return "Navigation"
        case ClickGATT.service.uppercased(), ClickGATT.legacyService.uppercased(): return "Click V2"
        default: return nil
        }
    }
}

