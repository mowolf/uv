import CoreLocation
import UVCore
import WidgetKit

/// Where the forecast is calculated for: one-shot GPS fixes via CoreLocation (works fully offline,
/// GNSS needs no network), or a place the user picked manually. The last GPS fix and the manual
/// choice are cached so the app opens instantly.
@Observable
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private static let manualKey = "manualPlace"
    private static let placeNameKey = "gpsPlaceName"

    /// Last GPS position (also used as fallback while a new fix is pending).
    private(set) var gpsLocation: GeoLocation?
    /// Town name for `gpsLocation`, looked up when online.
    private(set) var gpsPlaceName: String?
    /// A manually chosen place overrides GPS until the user switches back to "Current location".
    private(set) var manualPlace: Place?
    private(set) var lastFix: Date?
    private(set) var isLocating = false
    private(set) var authorization: CLAuthorizationStatus
    /// Short, user-facing note when a GPS fix failed (nil for transient failures).
    private(set) var statusMessage: String?

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        // Coarse is plenty: 1 km of latitude changes the UV index by far less than 1 %.
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        gpsLocation = SharedLocation.load()
        gpsPlaceName = UserDefaults.standard.string(forKey: Self.placeNameKey)
        manualPlace = Self.storedManualPlace()
    }

    var location: GeoLocation? { manualPlace?.location ?? gpsLocation }
    var placeName: String? { manualPlace?.name ?? gpsPlaceName }
    var isManual: Bool { manualPlace != nil }
    var isDenied: Bool { authorization == .denied || authorization == .restricted }

    /// Requests a fresh GPS fix (no-op while a manual place is selected).
    func refresh() {
        guard manualPlace == nil else { return }
        statusMessage = nil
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

    func choose(_ place: Place) {
        manualPlace = place
        isLocating = false
        statusMessage = nil
        if let data = try? JSONEncoder().encode(place) {
            UserDefaults.standard.set(data, forKey: Self.manualKey)
        }
    }

    func useCurrentLocation() {
        manualPlace = nil
        UserDefaults.standard.removeObject(forKey: Self.manualKey)
        refresh()
    }

    // MARK: Background use (no UI, no new GPS request)

    /// Best position without asking for a new fix: the manual place, else the system's last known
    /// position (kept fresh by iOS), else the app's cached one.
    static func bestStoredLocation() -> GeoLocation? {
        if let place = storedManualPlace() { return place.location }
        let cached = SharedLocation.load()
        guard let fix = CLLocationManager().location, fix.horizontalAccuracy >= 0 else { return cached }
        let geo = GeoLocation(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                              altitude: fix.verticalAccuracy >= 0 ? fix.altitude : (cached?.altitude ?? 0))
        if let cached, CLLocation(latitude: cached.latitude, longitude: cached.longitude)
            .distance(from: CLLocation(latitude: geo.latitude, longitude: geo.longitude)) > 2000 {
            UserDefaults.standard.removeObject(forKey: placeNameKey) // name belongs to the old place
        }
        SharedLocation.save(geo)
        return geo
    }

    static func storedPlaceName() -> String? {
        storedManualPlace()?.name ?? UserDefaults.standard.string(forKey: placeNameKey)
    }

    private static func storedManualPlace() -> Place? {
        UserDefaults.standard.data(forKey: manualKey).flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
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
        statusMessage = nil
        // altitude is metres above mean sea level; negative verticalAccuracy means "no altitude".
        let altitude = fix.verticalAccuracy >= 0 ? fix.altitude : (gpsLocation?.altitude ?? 0)
        let geo = GeoLocation(latitude: fix.coordinate.latitude,
                              longitude: fix.coordinate.longitude,
                              altitude: altitude)
        let previous = gpsLocation
        gpsLocation = geo
        lastFix = fix.timestamp
        SharedLocation.save(geo)
        WidgetCenter.shared.reloadAllTimelines()

        // Look up the town name when it's missing or we moved more than ~2 km.
        let moved = previous.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude)
            .distance(from: CLLocation(latitude: geo.latitude, longitude: geo.longitude)) > 2000 } ?? true
        if moved || gpsPlaceName == nil {
            if moved {
                gpsPlaceName = nil
                UserDefaults.standard.removeObject(forKey: Self.placeNameKey)
            }
            Task { @MainActor [weak self] in
                guard let name = await PlaceLookup.name(for: geo), self?.gpsLocation == geo else { return }
                self?.gpsPlaceName = name
                UserDefaults.standard.set(name, forKey: Self.placeNameKey)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        isLocating = false
        switch (error as? CLError)?.code {
        case .locationUnknown?:
            // Transient: no fix yet. Keep the last known position without alarming the user.
            statusMessage = gpsLocation == nil ? "No GPS fix yet. Try again outdoors." : nil
        case .denied?:
            statusMessage = nil // shown via `isDenied`
        default:
            statusMessage = gpsLocation == nil
                ? "Couldn't get your position. Try again, or choose a place."
                : "Couldn't update your position. Showing the last known one."
        }
    }
}
