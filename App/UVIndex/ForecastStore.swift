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
    var weather: WeatherConditions = .clearSky
    /// Cached satellite ozone forecast (KNMI/TEMIS), refreshed opportunistically when online.
    private(set) var ozoneForecast: OzoneForecast? = OzoneCache.load()
    /// Ticks every minute so the "now" marker and current value stay fresh.
    private(set) var now: Date = .now

    private var timer: Timer?

    init() {
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.now = .now
        }
    }

    var location: GeoLocation? { locationProvider.location }

    var isToday: Bool { Calendar.current.isDate(selectedDay, inSameDayAs: now) }

    var forecast: DailyUVForecast? {
        guard let location else { return nil }
        return DailyUVForecast.compute(for: selectedDay, location: location, weather: weather, ozoneForecast: ozoneForecast)
    }

    var current: UVEstimate? {
        guard let location, isToday else { return nil }
        return UVCalculator(weather: weather, ozoneForecast: ozoneForecast).estimate(at: now, location: location)
    }

    /// Automatic ozone (forecast if available, else climatology) at solar noon of the selected day,
    /// shown next to the manual override.
    var automaticOzone: (value: Double, origin: OzoneOrigin)? {
        guard let location, let noon = forecast?.solarNoon else { return nil }
        return UVCalculator(ozoneForecast: ozoneForecast).ozone(at: noon, location: location)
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
        now = .now
        locationProvider.refresh()
    }
}
