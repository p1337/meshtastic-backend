import Foundation

private func sensorExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Sensor parser test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum SensorParsingSelfTest {
    static func main() throws {
        let heartRate = try BikeSensorParser.heartRate(Data([0x16, 72, 0x00, 0x04]))
        sensorExpect(heartRate.beatsPerMinute == 72, "heart rate")
        sensorExpect(heartRate.contactDetected == true, "contact status")
        sensorExpect(heartRate.rrIntervalsSeconds == [1], "RR interval")

        let csc = try BikeSensorParser.cyclingSpeedAndCadence(Data([
            0x03,
            0x10, 0x00, 0x00, 0x00,
            0x00, 0x04,
            0x20, 0x00,
            0x00, 0x08
        ]))
        sensorExpect(csc.wheelRevolutions == 16, "wheel revolutions")
        sensorExpect(csc.wheelEventTime == 1_024, "wheel time")
        sensorExpect(csc.crankRevolutions == 32, "crank revolutions")
        sensorExpect(csc.crankEventTime == 2_048, "crank time")

        let power = try BikeSensorParser.cyclingPower(Data([0x01, 0x00, 0xFA, 0x00, 100]))
        sensorExpect(power.watts == 250, "cycling power")
        sensorExpect(power.pedalPowerBalancePercent == 50, "power balance")

        let indoor = try BikeSensorParser.indoorBikeData(Data([
            0x44, 0x02,
            0xC4, 0x09,
            0xB4, 0x00,
            0xFA, 0x00,
            150
        ]))
        sensorExpect(indoor.speedKmh == 25, "FTMS speed")
        sensorExpect(indoor.cadenceRpm == 90, "FTMS cadence")
        sensorExpect(indoor.powerWatts == 250, "FTMS power")
        sensorExpect(indoor.heartRateBpm == 150, "FTMS heart rate")

        let completeIndoor = try BikeSensorParser.indoorBikeData(Data([
            0x44, 0x1F,
            0xC4, 0x09,
            0xB4, 0x00,
            0xFA, 0x00,
            0x41, 0x01,
            0x58, 0x02,
            10,
            150,
            85,
            0xD2, 0x04,
            0xE1, 0x10
        ]))
        sensorExpect(completeIndoor.totalEnergyKcal == 321, "FTMS total energy")
        sensorExpect(completeIndoor.energyPerHourKcal == 600, "FTMS hourly energy")
        sensorExpect(completeIndoor.energyPerMinuteKcal == 10, "FTMS minute energy")
        sensorExpect(completeIndoor.metabolicEquivalent == 8.5, "FTMS metabolic equivalent")
        sensorExpect(completeIndoor.elapsedSeconds == 1_234, "FTMS elapsed time")
        sensorExpect(completeIndoor.remainingSeconds == 4_321, "FTMS remaining time")

        let invalidEnergy = try BikeSensorParser.indoorBikeData(Data([
            0x00, 0x1D,
            0x00, 0x00,
            0xFF, 0xFF,
            0xFF, 0xFF,
            0xFF,
            0xFF,
            0xFF, 0xFF,
            0xFF, 0xFF
        ]))
        sensorExpect(invalidEnergy.totalEnergyKcal == nil, "invalid FTMS total energy")
        sensorExpect(invalidEnergy.energyPerHourKcal == nil, "invalid FTMS hourly energy")
        sensorExpect(invalidEnergy.energyPerMinuteKcal == nil, "invalid FTMS minute energy")
        sensorExpect(invalidEnergy.metabolicEquivalent == nil, "invalid FTMS metabolic equivalent")
        sensorExpect(invalidEnergy.elapsedSeconds == nil, "invalid FTMS elapsed time")
        sensorExpect(invalidEnergy.remainingSeconds == nil, "invalid FTMS remaining time")
        let battery = try BikeSensorParser.batteryLevel(Data([87]))
        sensorExpect(battery == 87, "battery")
        let positiveTemperature = try BikeSensorParser.temperatureCelsius(Data([0x29, 0x09]))
        sensorExpect(positiveTemperature == 23.45, "positive environmental temperature")
        let negativeTemperature = try BikeSensorParser.temperatureCelsius(Data([0xF3, 0xFD]))
        sensorExpect(negativeTemperature == -5.25, "negative environmental temperature")

        do {
            _ = try BikeSensorParser.cyclingPower(Data([0x00]))
            sensorExpect(false, "truncated packet must fail")
        } catch SensorParseError.truncated {
            // Expected.
        }
        do {
            _ = try BikeSensorParser.temperatureCelsius(Data([0x01]))
            sensorExpect(false, "truncated temperature must fail")
        } catch SensorParseError.truncated {
            // Expected.
        }
        for service in ["180D", "1816", "1818", "1826", "181A", "0000180d-0000-1000-8000-00805f9b34fb"] {
            sensorExpect(BikeSensorDiscoveryPolicy.shouldDisplay(services: [service], name: nil,
                known: false, click: false, manualScan: false, connectable: true),
                "manufacturer-independent sensor must be discoverable: \(service)")
        }
        sensorExpect(!BikeSensorDiscoveryPolicy.shouldDisplay(services: ["180F", "180A"], name: "Headphones",
            known: false, click: false, manualScan: true, connectable: true),
            "battery and device info alone do not identify a bike sensor")
        sensorExpect(BikeSensorDiscoveryPolicy.shouldDisplay(services: [], name: "Wahoo RPM",
            known: false, click: false, manualScan: true, connectable: true),
            "manual scan finds named sensors without advertised service IDs")
        sensorExpect(!BikeSensorDiscoveryPolicy.shouldDisplay(services: [], name: "Wahoo RPM",
            known: false, click: false, manualScan: false, connectable: true),
            "manual fallback is not used for automatic reconnection")
        let start = Date(timeIntervalSinceReferenceDate: 100)
        let first = RevolutionMeasurement(wheelRevolutions: 100, wheelEventTime: 65_000,
                                          crankRevolutions: 65_535, crankEventTime: 65_000)
        let nextCSC = RevolutionMeasurement(wheelRevolutions: 101, wheelEventTime: 488,
                                            crankRevolutions: 0, crankEventTime: 488)
        let nextCP = RevolutionMeasurement(wheelRevolutions: 101, wheelEventTime: 1_512,
                                           crankRevolutions: 0, crankEventTime: 488)
        var cscTracker = BikeRevolutionTracker(), cpTracker = BikeRevolutionTracker()
        let baseline = cscTracker.update(first, profile: .csc, circumference: 2.1, at: start)
        sensorExpect(baseline.speedKmh == nil && baseline.cadenceRpm == nil, "initial packet establishes baseline")
        _ = cpTracker.update(first, profile: .cyclingPower, circumference: 2.1, at: start)
        let cscValues = cscTracker.update(nextCSC, profile: .csc, circumference: 2.1, at: start.addingTimeInterval(1))
        let cpValues = cpTracker.update(nextCP, profile: .cyclingPower, circumference: 2.1, at: start.addingTimeInterval(1))
        sensorExpect(abs((cscValues.speedKmh ?? -1) - 7.56) < 0.0001 &&
                     abs((cpValues.speedKmh ?? -1) - 7.56) < 0.0001,
                     "CSC and Cycling Power must use their respective wheel clocks with rollover")
        sensorExpect(cscValues.cadenceRpm == 60 && cpValues.cadenceRpm == 60,
                     "crank clocks use 1024 Hz and support counter rollover")
        let stopped = cscTracker.update(nextCSC, profile: .csc, circumference: 2.1, at: start.addingTimeInterval(7))
        sensorExpect(stopped.speedKmh == 0 && stopped.cadenceRpm == 0, "stationary counters report zero")
        print("Sensor parser self-test passed")
    }
}
