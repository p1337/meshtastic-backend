import Combine
import CoreLocation
import Foundation

/// Explicit one-shot positioning for address inputs. This never starts a ride
/// or changes the independent recording location manager.
@MainActor
final class CurrentPositionPicker: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var isLocating = false
    private let manager = CLLocationManager()
    private var completion: ((Result<CLLocationCoordinate2D, Error>) -> Void)?
    private var timeout: Task<Void, Never>?
    private var updating = false

    enum PositionError: LocalizedError {
        case permission, unavailable
        var errorDescription: String? {
            switch self {
            case .permission: return "Bitte erlaube BikeXercise den Standortzugriff in den iPhone-Einstellungen."
            case .unavailable: return "Keine ausreichend genaue aktuelle GPS-Position verfügbar. Versuche es erneut."
            }
        }
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func request(_ completion: @escaping (Result<CLLocationCoordinate2D, Error>) -> Void) {
        guard !isLocating else { return }
        self.completion = completion
        isLocating = true
        advanceAuthorization()
    }

    func cancel() {
        timeout?.cancel()
        timeout = nil
        if updating { manager.stopUpdatingLocation() }
        updating = false
        completion = nil
        isLocating = false
    }

    private func advanceAuthorization() {
        guard isLocating else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            guard !updating else { return }
            updating = true
            manager.startUpdatingLocation()
            timeout = Task { @MainActor in
                do { try await Task.sleep(nanoseconds: 12_000_000_000) } catch { return }
                self.finish(.failure(PositionError.unavailable))
            }
        case .denied, .restricted:
            finish(.failure(PositionError.permission))
        @unknown default:
            finish(.failure(PositionError.unavailable))
        }
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, Error>) {
        guard let callback = completion else { return }
        cancel()
        callback(result)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.advanceAuthorization() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            guard self.isLocating, let location = locations.reversed().first(where: {
                $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 100 &&
                abs($0.timestamp.timeIntervalSinceNow) <= 20 &&
                CLLocationCoordinate2DIsValid($0.coordinate)
            }) else { return }
            self.finish(.success(location.coordinate))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            guard self.isLocating else { return }
            if (error as? CLError)?.code == .locationUnknown { return }
            self.finish(.failure(error))
        }
    }
}
