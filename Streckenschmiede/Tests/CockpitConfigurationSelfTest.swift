import Foundation

private func cockpitExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Cockpit configuration test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum CockpitConfigurationSelfTest {
    static func main() {
        cockpitExpect(
            CockpitConfiguration.allowedFieldCounts == [1, 2, 4, 6, 8],
            "only the five requested field counts may be offered"
        )
        cockpitExpect(
            CockpitConfiguration.defaultFields.count == CockpitConfiguration.maximumFieldCount,
            "every configurable slot needs a stable default"
        )
        cockpitExpect(
            Set(CockpitConfiguration.defaultFields.map(\.rawValue)).count
                == CockpitConfiguration.maximumFieldCount,
            "defaults should not duplicate fields"
        )
        cockpitExpect(
            CockpitConfiguration.normalizedFieldCount(4) == 4,
            "supported counts must remain unchanged"
        )
        cockpitExpect(
            CockpitConfiguration.normalizedFieldCount(3) == 6,
            "corrupt counts must fall back to the compact six-field layout"
        )
        cockpitExpect(
            CockpitConfiguration.field(rawValue: "heartRate", slot: 0) == .heartRate,
            "valid saved field identifiers must restore"
        )
        cockpitExpect(
            CockpitConfiguration.field(rawValue: "removed-field", slot: 7) == .power,
            "unknown identifiers must use the slot default"
        )
        cockpitExpect(
            CockpitConfiguration.suggestedTextSize(fieldCount: 1) == .large,
            "a single field should default to the largest readable size"
        )
        cockpitExpect(
            CockpitConfiguration.suggestedTextSize(fieldCount: 2) == .medium
                && CockpitConfiguration.suggestedTextSize(fieldCount: 4) == .medium,
            "two and four fields should default to the medium size"
        )
        cockpitExpect(
            CockpitConfiguration.suggestedTextSize(fieldCount: 6) == .compact
                && CockpitConfiguration.suggestedTextSize(fieldCount: 8) == .compact,
            "dense cockpit layouts should preserve the current compact size"
        )
        cockpitExpect(
            CockpitConfiguration.textSize(rawValue: "large", fieldCount: 8) == .large,
            "a user's explicit text-size choice must be preserved"
        )
        cockpitExpect(
            RideDataField.speed.sourceKind == .gps
                && RideDataField.elevation.sourceKind == .gps
                && RideDataField.grade.sourceKind == .gps,
            "GPS-derived values must identify their actual source category"
        )
        cockpitExpect(
            RideDataField.ridingTime.sourceKind == .rideSession,
            "session timers must not be mislabeled as GPS measurements"
        )
        cockpitExpect(
            RideDataField.heartRate.sourceKind == .bluetooth
                && RideDataField.power.sourceKind == .bluetooth,
            "current external sensor fields must request live sensor attribution"
        )
        cockpitExpect(
            RideDataField.calories.sourceKind == .ftms,
            "trainer-reported calories must identify FTMS as their source"
        )
        let bluetooth = RideMetricSource.connectedSensor(name: "  Polar H10  ", isFTMS: false)
        cockpitExpect(
            bluetooth.compactLabel == "BLE"
                && bluetooth.accessibilityLabel == "Bluetooth-Sensor, Polar H10",
            "Bluetooth attribution must expose a compact badge and a normalized device name"
        )
        let trainer = RideMetricSource.connectedSensor(name: "D100", isFTMS: true)
        cockpitExpect(
            trainer.compactLabel == "FTMS"
                && trainer.accessibilityLabel == "FTMS-Trainer, D100",
            "trainer measurements must remain distinguishable from generic BLE sensors"
        )
        cockpitExpect(
            RideMetricSource.unavailable.compactLabel == "–"
                && RideMetricSource.unavailable.accessibilityLabel == "Keine Quelle",
            "missing sensor values must not claim a source"
        )
        cockpitExpect(RideDataField.cameraFeed.sourceKind == .wifi &&
            CockpitConfiguration.field(rawValue: "cameraFeed", slot: 2) == .cameraFeed,
            "camera feed persists as its own selectable WLAN cockpit field")
        for count in CockpitConfiguration.allowedFieldCounts {
            for slot in 0..<count {
                for span in [1,2,4] {
                    guard let block = CameraCockpitGridPolicy.block(slot: slot, fieldCount: count, requestedSpan: span) else {
                        fatalError("missing camera block")
                    }
                    cockpitExpect(block.slots.contains(slot), "camera span includes selected slot")
                    cockpitExpect(Set(block.slots).count == block.slots.count &&
                        block.slots.allSatisfy { (0..<count).contains($0) }, "no overlapping or out-of-range slots")
                }
            }
        }
        cockpitExpect(CameraCockpitGridPolicy.block(slot: 3, fieldCount: 4, requestedSpan: 4)?.slots == [0,1,2,3], "four-field camera is a true two-by-two tile")
        cockpitExpect(CameraCockpitGridPolicy.block(slot: 2, fieldCount: 6, requestedSpan: 2)?.slots == [1,2], "two-field camera stays on one row")
        print("Cockpit configuration and camera span self-test passed")
    }
}
