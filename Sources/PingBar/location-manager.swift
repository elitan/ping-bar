import AppKit
import CoreLocation

/// macOS only reveals the WiFi network name to apps with location permission.
@MainActor
final class LocationManager: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var onAuthorizationChanged: (() -> Void)?

    override init() {
        super.init()
        manager.delegate = self
    }

    func requestPermission() {
        switch manager.authorizationStatus {
        case .denied, .restricted:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
                NSWorkspace.shared.open(url)
            }
        default:
            manager.requestWhenInUseAuthorization()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            self?.onAuthorizationChanged?()
        }
    }
}
