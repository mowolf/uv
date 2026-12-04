import CoreLocation
import UIKit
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
    private static let askedAlwaysKey = "askedAlwaysLocation"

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
        // Also on a background relaunch by iOS after a significant move: monitoring has to be
        // started again for the new fix to be delivered to this delegate.
        updateAlertMonitoring()
    }

    var location: GeoLocation? { manualPlace?.location ?? gpsLocation }
    var placeName: String? { manualPlace?.name ?? gpsPlaceName }
    /// Where UV alerts are planned for: always the device's own position, even while a manual place
    /// is on screen (alerts are about where the user actually is). Falls back to the manual place
    /// only when no GPS position has ever been available.
    var alertLocation: GeoLocation? { gpsLocation ?? manualPlace?.location }
    var alertPlaceName: String? { gpsLocation != nil ? gpsPlaceName : manualPlace?.name }
    var isManual: Bool { manualPlace != nil }
    var isDenied: Bool { authorization == .denied || authorization == .restricted }
    var hasAlwaysAccess: Bool { authorization == .authorizedAlways }

    // MARK: "Always" access for the UV alerts

    /// Asks for "Always" location access so the alerts can follow the user without the app being
    /// opened. iOS shows this prompt only once; after that the user has to change it in Settings.
    /// Returns false when the prompt can't be shown any more.
    @discardableResult
    func requestAlwaysAccess() -> Bool {
        let d = UserDefaults.standard
        guard authorization == .notDetermined
            || (authorization == .authorizedWhenInUse && !d.bool(forKey: Self.askedAlwaysKey)) else { return false }
        d.set(true, forKey: Self.askedAlwaysKey)
        manager.requestAlwaysAuthorization()
        return true
    }

    /// With UV alerts on and "Always" access, iOS wakes the app in the background whenever the
    /// device has moved significantly (roughly 500 m or more, based on cell towers and Wi-Fi, so
    /// it costs almost no battery); the alerts are then re-planned for the new position.
    func updateAlertMonitoring() {
        if UVAlerts.Settings.current.enabled, manager.authorizationStatus == .authorizedAlways,
           CLLocationManager.significantLocationChangeMonitoringAvailable() {
            manager.startMonitoringSignificantLocationChanges()
        } else {
            manager.stopMonitoringSignificantLocationChanges()
        }
    }

    /// Requests a fresh GPS fix. Also runs while a manual place is shown (silently, without the
    /// spinner or error notes) so the UV alerts keep following the device's real position.
    func refresh() {
        statusMessage = nil
        switch manager.authorizationStatus {
        case .notDetermined:
            if manualPlace == nil { manager.requestWhenInUseAuthorization() }
        case .authorizedWhenInUse, .authorizedAlways:
            isLocating = manualPlace == nil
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

    /// Device position for the alerts without asking for a new fix: the system's last known position
    /// (kept fresh by iOS), else the app's cached one, else (never had GPS) the manual place.
    /// A manually chosen place is deliberately ignored otherwise: alerts follow where the user is.
    static func bestStoredLocation() -> GeoLocation? {
        let cached = SharedLocation.load()
        guard let fix = CLLocationManager().location, fix.horizontalAccuracy >= 0 else {
            return cached ?? storedManualPlace()?.location
        }
        let geo = GeoLocation(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                              altitude: fix.verticalAccuracy >= 0 ? fix.altitude : (cached?.altitude ?? 0))
        if let cached, CLLocation(latitude: cached.latitude, longitude: cached.longitude)
            .distance(from: CLLocation(latitude: geo.latitude, longitude: geo.longitude)) > 2000 {
            UserDefaults.standard.removeObject(forKey: placeNameKey) // name belongs to the old place
        }
        SharedLocation.save(geo)
        return geo
    }

    static var storedManualLocation: GeoLocation? { storedManualPlace()?.location }

    /// Name for `bestStoredLocation()`.
    static func storedPlaceName() -> String? {
        if CLLocationManager().location == nil, SharedLocation.load() == nil { return storedManualPlace()?.name }
        return UserDefaults.standard.string(forKey: placeNameKey)
    }

    private static func storedManualPlace() -> Place? {
        UserDefaults.standard.data(forKey: manualKey).flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
    }

    // MARK: CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        updateAlertMonitoring()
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
        // Moved more than ~2 km: the old town name no longer applies.
        let moved = previous.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude)
            .distance(from: CLLocation(latitude: geo.latitude, longitude: geo.longitude)) > 2000 } ?? true
        if moved {
            gpsPlaceName = nil
            UserDefaults.standard.removeObject(forKey: Self.placeNameKey)
        }

        Task { @MainActor [weak self] in
            guard UIApplication.shared.applicationState == .active else {
                // Woken in the background (significant move): only re-plan the alerts (the views don't
                // run). No town-name lookup here; it's done the next time the app is opened, since a
                // missing name is looked up on the next foreground fix.
                Self.replanAlertsInBackground(at: geo)
                return
            }
            guard self?.gpsPlaceName == nil, let name = await PlaceLookup.name(for: geo),
                  self?.gpsLocation == geo else { return }
            self?.gpsPlaceName = name
            UserDefaults.standard.set(name, forKey: Self.placeNameKey)
        }
    }

    /// Keeps the app running for the few seconds the re-plan (and an optional ozone download) takes.
    @MainActor
    private static func replanAlertsInBackground(at location: GeoLocation) {
        let task = BackgroundTask()
        task.id = UIApplication.shared.beginBackgroundTask(withName: "uv-alerts-replan") { task.end() }
        Task { @MainActor in
            await UVAlerts.backgroundRefresh(location: location)
            task.end()
        }
    }

    @MainActor
    private final class BackgroundTask {
        var id = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard id != .invalid else { return }
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        isLocating = false
        guard manualPlace == nil else { return } // background fix for the alerts; nothing to tell
        switch (error as? CLError)?.code {
        case .locationUnknown?:
            // Transient: no fix yet. Keep the last known position without alarming the user.
            statusMessage = gpsLocation == nil ? String(localized: "No GPS fix yet. Try again outdoors.") : nil
        case .denied?:
            statusMessage = nil // shown via `isDenied`
        default:
            statusMessage = gpsLocation == nil
                ? String(localized: "Couldn't get your position. Try again, or choose a place.")
                : String(localized: "Couldn't update your position. Showing the last known one.")
        }
    }
}
