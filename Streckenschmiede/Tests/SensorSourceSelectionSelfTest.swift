import Foundation

@main
enum SensorSourceSelectionSelfTest {
    static func main() {
        let first = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let second = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let now = Date(timeIntervalSince1970: 10_000)
        let candidates = [
            SensorSourceCandidate(deviceID: first, isConnected: true, hasValue: true, updatedAt: now),
            SensorSourceCandidate(deviceID: second, isConnected: true, hasValue: true, updatedAt: now.addingTimeInterval(5))
        ]

        precondition(SensorSourceSelector.select(from: candidates, preferredDeviceID: nil) == second)
        precondition(SensorSourceSelector.select(from: candidates, preferredDeviceID: first) == first)
        precondition(SensorSourceSelector.select(
            from: [
                SensorSourceCandidate(deviceID: first, isConnected: false, hasValue: true, updatedAt: now.addingTimeInterval(10)),
                candidates[1]
            ],
            preferredDeviceID: first
        ) == second)
        precondition(SensorSourceSelector.select(
            from: [
                SensorSourceCandidate(deviceID: second, isConnected: true, hasValue: true, updatedAt: now),
                SensorSourceCandidate(deviceID: first, isConnected: true, hasValue: true, updatedAt: now)
            ],
            preferredDeviceID: nil
        ) == first)

        var preferences = SensorSourcePreferences()
        preferences.setPreferredDeviceID(first, for: .heartRate)
        precondition(preferences.preferredDeviceID(for: .heartRate) == first)
        preferences.setPreferredDeviceID(nil, for: .heartRate)
        precondition(preferences.preferredDeviceID(for: .heartRate) == nil)

        let suite = "streckenschmiede.sensor-source-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        preferences.setPreferredDeviceID(second, for: .power)
        SensorSourcePreferenceStore.save(preferences, to: defaults)
        precondition(SensorSourcePreferenceStore.load(from: defaults) == preferences)
        defaults.set(Data("broken".utf8), forKey: SensorSourcePreferenceStore.defaultsKey)
        precondition(SensorSourcePreferenceStore.load(from: defaults) == SensorSourcePreferences())

        print("SensorSourceSelectionSelfTest passed")
    }
}
