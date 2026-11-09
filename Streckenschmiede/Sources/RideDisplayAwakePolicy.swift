enum RideDisplayAwakePolicy {
    static func shouldDisableIdleTimer(
        preferenceEnabled: Bool,
        applicationIsActive: Bool,
        rideIsActive: Bool,
        rideScreenIsVisible: Bool
    ) -> Bool {
        preferenceEnabled && applicationIsActive && rideIsActive && rideScreenIsVisible
    }
}
