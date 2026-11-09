import Foundation

private func displayPolicyExpect(
    _ condition: @autoclosure () -> Bool,
    _ message: String
) {
    guard condition() else {
        FileHandle.standardError.write(
            Data("Ride display-awake policy test failed: \(message)\n".utf8)
        )
        exit(1)
    }
}

@main
enum RideDisplayAwakePolicySelfTest {
    static func main() {
        displayPolicyExpect(
            !RideDisplayAwakePolicy.shouldDisableIdleTimer(
                preferenceEnabled: false,
                applicationIsActive: true,
                rideIsActive: true,
                rideScreenIsVisible: true
            ),
            "the user preference must remain authoritative"
        )
        displayPolicyExpect(
            !RideDisplayAwakePolicy.shouldDisableIdleTimer(
                preferenceEnabled: true,
                applicationIsActive: false,
                rideIsActive: true,
                rideScreenIsVisible: true
            ),
            "the app must never keep the display awake from the background"
        )
        displayPolicyExpect(
            !RideDisplayAwakePolicy.shouldDisableIdleTimer(
                preferenceEnabled: true,
                applicationIsActive: true,
                rideIsActive: false,
                rideScreenIsVisible: true
            ),
            "an idle or stopped ride must retain normal auto-lock"
        )
        displayPolicyExpect(
            !RideDisplayAwakePolicy.shouldDisableIdleTimer(
                preferenceEnabled: true,
                applicationIsActive: true,
                rideIsActive: true,
                rideScreenIsVisible: false
            ),
            "settings and other covered screens must retain normal auto-lock"
        )
        displayPolicyExpect(
            RideDisplayAwakePolicy.shouldDisableIdleTimer(
                preferenceEnabled: true,
                applicationIsActive: true,
                rideIsActive: true,
                rideScreenIsVisible: true
            ),
            "an explicitly enabled active foreground ride should prevent auto-lock"
        )
        print("Ride display-awake policy self-test passed")
    }
}
