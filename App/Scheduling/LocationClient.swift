import CoreLocation
import Foundation

enum LocationAccess: Sendable {
    case notDetermined, allowed, denied
}

/// Whether iOS will watch places for the app. Only "while using" is needed: iOS does the watching for a notification
/// trigger itself, even with the app closed.
@MainActor
protocol LocationClient: AnyObject {
    var access: LocationAccess { get }
    var onChange: (() -> Void)? { get set }
    func requestAccess()
}

final class SystemLocationClient: NSObject, LocationClient, CLLocationManagerDelegate {
    private let manager = CLLocationManager()

    var onChange: (() -> Void)?

    override init() {
        super.init()
        manager.delegate = self
    }

    var access: LocationAccess {
        switch manager.authorizationStatus {
        case .notDetermined: .notDetermined
        case .authorizedWhenInUse, .authorizedAlways: .allowed
        default: .denied
        }
    }

    func requestAccess() {
        manager.requestWhenInUseAuthorization()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in self.onChange?() }
    }
}
