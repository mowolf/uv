import Foundation
import Observation
import UVCore

/// App state: location, selected day and user weather inputs → UV forecast.
/// Everything is computed on-device; a full day (5-min resolution) takes well under a millisecond.
@Observable
final class ForecastStore {
    let locationProvider = LocationProvider()

    var selectedDay: Date = .now
    var weather: WeatherConditions = .clearSky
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
        return DailyUVForecast.compute(for: selectedDay, location: location, weather: weather)
    }

    var current: UVEstimate? {
        guard let location, isToday else { return nil }
        return UVCalculator(weather: weather).estimate(at: now, location: location)
    }

    /// Climatological ozone for the current location/day (shown next to the override slider).
    var climatologicalOzone: Double? {
        guard let location else { return nil }
        return OzoneClimatology.totalOzone(latitude: location.latitude, longitude: location.longitude, date: selectedDay)
    }

    func refreshLocation() {
        now = .now
        locationProvider.refresh()
    }
}
