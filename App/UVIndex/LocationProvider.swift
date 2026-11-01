import CoreLocation
import UVCore
import WidgetKit

/// One-shot GPS fixes via CoreLocation. Works fully offline (GNSS needs no network);
/// the last fix is cached so the app opens instantly with the previous position.
@Observable
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()

    private(set) var location: GeoLocation?
    private(set) var lastFix: Date?
    private(set) var isLocating = false
    private(set) var authorization: CLAuthorizationStatus
    private(set) var errorMessage: String?

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        // Coarse is plenty: 1 km of latitude changes the UV index by far less than 1 %.
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        location = SharedLocation.load()
    }

    var isDenied: Bool { authorization == .denied || authorization == .restricted }

    func refresh() {
        errorMessage = nil
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            isLocating = true
            manager.requestLocation()
        default:
            break
        }
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if authorization == .authorizedWhenInUse || authorization == .authorizedAlways {
            refresh()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        isLocating = false
        guard let fix = locations.last else { return }
        // altitude is metres above mean sea level; negative verticalAccuracy means "no altitude".
        let altitude = fix.verticalAccuracy >= 0 ? fix.altitude : (location?.altitude ?? 0)
        let geo = GeoLocation(latitude: fix.coordinate.latitude,
                              longitude: fix.coordinate.longitude,
                              altitude: altitude)
        location = geo
        lastFix = fix.timestamp
        SharedLocation.save(geo)
        WidgetCenter.shared.reloadAllTimelines()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        isLocating = false
        errorMessage = error.localizedDescription
    }
}
