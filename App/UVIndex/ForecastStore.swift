import Foundation
import Observation
import UVCore
import WidgetKit

/// App state: location, selected day and user weather inputs → UV forecast.
/// Everything is computed on-device; a full day (5-min resolution) takes well under a millisecond.
@Observable
final class ForecastStore {
    let locationProvider = LocationProvider()

    var selectedDay: Date = .now
    /// Cached satellite ozone forecast (KNMI/TEMIS), refreshed opportunistically when online.
    private(set) var ozoneForecast: OzoneForecast? = OzoneCache.load()
    /// Ticks every minute so the "now" marker and current value stay fresh.
    private(set) var now: Date = .now

    /// Weather inputs per calendar day ("yyyy-MM-dd"); days without an entry are clear sky.
    /// Only today's entry is saved, and it expires at midnight.
    private var conditions: [String: WeatherConditions] = [:]
    private static let conditionsKey = "todayConditions"

    private var timer: Timer?

    init() {
        loadTodayConditions()
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    var location: GeoLocation? { locationProvider.location }

    var isToday: Bool { Calendar.current.isDate(selectedDay, inSameDayAs: now) }

    /// Conditions for the selected day.
    var weather: WeatherConditions {
        get { conditions[Self.key(for: selectedDay)] ?? .clearSky }
        set {
            let key = Self.key(for: selectedDay)
            conditions[key] = newValue.isClearSky ? nil : newValue
            if key == Self.key(for: now) { saveTodayConditions() }
        }
    }

    var forecast: DailyUVForecast? {
        guard let location else { return nil }
        return DailyUVForecast.compute(for: selectedDay, location: location, weather: weather, ozoneForecast: ozoneForecast)
    }

    var current: UVEstimate? {
        guard let location, isToday else { return nil }
        return UVCalculator(weather: weather, ozoneForecast: ozoneForecast).estimate(at: now, location: location)
    }

    /// Tomorrow's forecast, offered on today's page once the sun has set.
    var tomorrow: DailyUVForecast? {
        guard isToday, let location, let today = forecast else { return nil }
        let sunIsDown = today.sunset.map { now > $0 } ?? (today.maxSolarElevation <= 0)
        guard sunIsDown, let next = Calendar.current.date(byAdding: .day, value: 1, to: now) else { return nil }
        return DailyUVForecast.compute(for: next, location: location,
                                       weather: conditions[Self.key(for: next)] ?? .clearSky,
                                       ozoneForecast: ozoneForecast)
    }

    /// Automatic ozone (forecast if available, else climatology) at solar noon of the selected day,
    /// shown next to the manual override.
    var automaticOzone: (value: Double, origin: OzoneOrigin)? {
        guard let location, let noon = forecast?.solarNoon else { return nil }
        return UVCalculator(ozoneForecast: ozoneForecast).ozone(at: noon, location: location)
    }

    /// Conditions entered for today (used by the alerts, whichever day is on screen).
    var todayWeather: WeatherConditions { conditions[Self.key(for: now)] ?? .clearSky }

    /// Today's conditions for the alerts: the entered ones describe the place on screen, so while a
    /// manual place is shown (and alerts follow the GPS position) assume a clear sky instead.
    var alertWeather: WeatherConditions {
        locationProvider.isManual && locationProvider.gpsLocation != nil ? .clearSky : todayWeather
    }

    /// Re-plans the UV alerts (next 14 days) from the device's position (not a manually chosen
    /// place), today's conditions and ozone.
    @MainActor
    func rescheduleAlerts() async {
        await UVAlerts.reschedule(location: locationProvider.alertLocation, placeName: locationProvider.alertPlaceName,
                                  todayWeather: alertWeather, ozone: ozoneForecast)
    }

    /// Downloads a fresh ozone forecast when online and the cache is stale. Silent when offline.
    @MainActor
    func refreshOzone() async {
        guard let location else { return }
        let fresh = await OzoneUpdater.refreshIfNeeded(for: location)
        if fresh != ozoneForecast {
            ozoneForecast = fresh
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    func refreshLocation() {
        tick()
        locationProvider.refresh()
    }

    /// App returned to the foreground: catch up with the clock (the timer doesn't run in the
    /// background) and get a fresh position.
    func becameActive() {
        refreshLocation()
    }

    // MARK: - Clock

    private func tick() {
        let previous = now
        now = .now
        let calendar = Calendar.current
        guard !calendar.isDate(previous, inSameDayAs: now) else { return }
        // New day: follow it if the user was looking at "today", keep an explicitly picked date.
        if calendar.isDate(selectedDay, inSameDayAs: previous) {
            selectedDay = now
        }
        // Yesterday's conditions no longer apply.
        let today = Self.key(for: now)
        conditions = conditions.filter { $0.key >= today }
        saveTodayConditions()
    }

    // MARK: - Persistence (today's conditions only)

    private struct SavedConditions: Codable {
        var day: String
        var weather: WeatherConditions
    }

    private func loadTodayConditions() {
        let saved = Self.savedTodayConditions(now: now)
        if !saved.isClearSky { conditions[Self.key(for: now)] = saved }
    }

    /// Today's saved conditions (clear sky if none or saved on another day); also used in the background.
    static func savedTodayConditions(now: Date = .now) -> WeatherConditions {
        guard let data = UserDefaults.standard.data(forKey: conditionsKey),
              let saved = try? JSONDecoder().decode(SavedConditions.self, from: data),
              saved.day == key(for: now) else { return .clearSky }
        return saved.weather
    }

    private func saveTodayConditions() {
        let today = Self.key(for: now)
        if let weather = conditions[today],
           let data = try? JSONEncoder().encode(SavedConditions(day: today, weather: weather)) {
            UserDefaults.standard.set(data, forKey: Self.conditionsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.conditionsKey)
        }
    }

    /// Sortable calendar-day key in the device time zone.
    static func key(for date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
