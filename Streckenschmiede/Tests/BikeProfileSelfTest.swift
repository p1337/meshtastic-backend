import Foundation

private func bikeExpect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        FileHandle.standardError.write(Data("Bike profile test failed: \(message)\n".utf8))
        exit(1)
    }
}

@main
enum BikeProfileSelfTest {
    static func main() throws {
        bikeExpect(BikeKind.allCases.count >= 25, "common bike categories must be represented")
        bikeExpect(
            Set(BikeKind.allCases.map(\.title)).count == BikeKind.allCases.count,
            "bike type titles must be unique"
        )
        bikeExpect(
            BikeKind.allCases.allSatisfy {
                (BikeProfile.minimumWheelDiameterMillimeters...BikeProfile.maximumWheelDiameterMillimeters)
                    .contains($0.suggestedWheelDiameterMillimeters)
            },
            "every bike type needs a plausible diameter suggestion"
        )

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("bike-profile-\(UUID().uuidString)", isDirectory: true)
        let storeURL = root.appendingPathComponent("profiles.json")
        defer { try? FileManager.default.removeItem(at: root) }

        let firstID = UUID()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let gravel = BikeProfile(
            id: firstID,
            name: "Gravel",
            kind: .gravel,
            wheelDiameterMillimeters: 700,
            createdAt: now,
            updatedAt: now
        )
        bikeExpect(gravel.isValid, "normal gravel profile must be valid")
        bikeExpect(abs(gravel.wheelCircumferenceMillimeters - 2_199.11) < 0.1,
                   "diameter must derive sensor circumference")

        var library = BikeProfileLibrary()
        try library.upsert(gravel)
        bikeExpect(library.activeProfileID == firstID, "first profile becomes active")

        let roadID = UUID()
        let road = BikeProfile(
            id: roadID,
            name: "Rennrad",
            kind: .road,
            wheelDiameterMillimeters: 690,
            createdAt: now,
            updatedAt: now.addingTimeInterval(10)
        )
        try library.upsert(road)
        try library.activate(roadID)
        try BikeProfileStore.save(library, to: storeURL)

        let restored = try BikeProfileStore.load(from: storeURL)
        bikeExpect(restored == library, "atomic roundtrip must preserve profiles and active bike")
        bikeExpect(restored.activeProfile?.name == "Rennrad", "active profile must survive relaunch")
        bikeExpect(restored.profiles.allSatisfy { $0.photoJPEG == nil },
                   "existing profiles without photos must continue to load")

        var photographedGravel = gravel
        photographedGravel.photoJPEG = Data(repeating: 0x11, count: BikeProfile.maximumPhotoBytes)
        var photographedRoad = road
        photographedRoad.photoJPEG = Data(repeating: 0x22, count: BikeProfile.maximumPhotoBytes)
        var photoLibrary = restored
        try photoLibrary.upsert(photographedGravel)
        try photoLibrary.upsert(photographedRoad)
        try BikeProfileStore.save(photoLibrary, to: storeURL)
        let restoredPhotos = try BikeProfileStore.load(from: storeURL)
        bikeExpect(restoredPhotos == photoLibrary, "both separate photos survive atomic roundtrip")
        bikeExpect(restoredPhotos.activeProfile?.photoJPEG == photographedRoad.photoJPEG,
                   "the active bike must retain its own photograph")
        var removal = restoredPhotos
        photographedRoad.photoJPEG = nil
        try removal.upsert(photographedRoad)
        try BikeProfileStore.save(removal, to: storeURL)
        let afterRemoval = try BikeProfileStore.load(from: storeURL)
        bikeExpect(afterRemoval.activeProfile?.photoJPEG == nil &&
                   afterRemoval.profiles.first(where: { $0.id == firstID })?.photoJPEG == photographedGravel.photoJPEG,
                   "removing one photo must not remove another bike's photo")
        photographedRoad.photoJPEG = Data(repeating: 1, count: BikeProfile.maximumPhotoBytes + 1)
        bikeExpect(!photographedRoad.isValid, "oversized photos must be rejected before persistence")

        var edited = road
        edited.name = "Aero-Rennrad"
        edited.updatedAt = now.addingTimeInterval(20)
        var editedLibrary = restored
        try editedLibrary.upsert(edited)
        bikeExpect(editedLibrary.profiles.count == 2, "editing must not duplicate a profile")
        bikeExpect(editedLibrary.activeProfile?.name == "Aero-Rennrad", "active profile edit must apply")

        editedLibrary.delete(roadID)
        bikeExpect(editedLibrary.activeProfileID == firstID, "deleting active bike selects a remaining bike")

        let invalid = BikeProfile(
            name: " ",
            kind: .custom,
            wheelDiameterMillimeters: 2_000,
            createdAt: now,
            updatedAt: now
        )
        bikeExpect(!invalid.isValid, "empty name and impossible wheel diameter must be rejected")

        try Data("not-json".utf8).write(to: storeURL, options: .atomic)
        do {
            _ = try BikeProfileStore.load(from: storeURL)
            bikeExpect(false, "corrupt profile data must be rejected")
        } catch {
            bikeExpect(true, "corrupt profile data rejected")
        }

        let heart = UUID(), gravelCadence = UUID(), roadPower = UUID()
        let strap = BikeSensorBinding(id: heart, name: "Brustgurt", services: ["Puls"])
        let cadence = BikeSensorBinding(id: gravelCadence, name: "Gravel-Kadenz", services: ["Tempo/Kadenz"])
        let power = BikeSensorBinding(id: roadPower, name: "Rennrad-Powermeter", services: ["Leistung"])
        let oldGlobal = BikeSensorConfiguration(devices: [strap, cadence],
            preferredSources: ["heartRate": heart, "cadence": gravelCadence]).normalized()
        var migrated = restored
        migrated.initializeSensorConfigurations(legacy: oldGlobal)
        bikeExpect(migrated.activeProfile?.sensorConfiguration == oldGlobal,
                   "only the active legacy profile inherits existing sensor associations")
        bikeExpect(migrated.profiles.first(where: { $0.id == firstID })?.sensorConfiguration?.devices.isEmpty == true,
                   "other existing bikes must not inherit unrelated sensors")
        var newGravel = migrated.profiles.first(where: { $0.id == firstID })!
        newGravel.sensorConfiguration = BikeSensorConfiguration(devices: [strap, cadence],
            preferredSources: ["cadence": gravelCadence]).normalized()
        var newRoad = migrated.profiles.first(where: { $0.id == roadID })!
        newRoad.sensorConfiguration = BikeSensorConfiguration(devices: [strap, power],
            preferredSources: ["power": roadPower]).normalized()
        try migrated.upsert(newGravel)
        try migrated.upsert(newRoad)
        try migrated.activate(firstID)
        try BikeProfileStore.save(migrated, to: storeURL)
        let sensorRoundtrip = try BikeProfileStore.load(from: storeURL)
        bikeExpect(sensorRoundtrip.activeProfile?.sensorConfiguration == newGravel.sensorConfiguration,
                   "saved sensor associations must survive restart")
        let gravelIDs = newGravel.sensorConfiguration!.deviceIDs
        let roadConfig = newRoad.sensorConfiguration!
        bikeExpect(roadConfig.connectionsToRemove(from: gravelIDs) == [gravelCadence],
                   "switching keeps the shared chest strap and disconnects only the old bike's sensor")
        var removed = roadConfig
        removed.remove(roadPower)
        bikeExpect(removed.deviceIDs == [heart] && removed.preferredSources["power"] == nil,
                   "removing a sensor clears its measurement-source preference")
        print("Bike profile self-test passed")
    }
}
