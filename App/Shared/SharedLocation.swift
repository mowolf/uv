import Foundation
import UVCore

/// Last known position, cached per process (the app and the widget extension each keep their own,
/// no App Group needed). The widget fetches its own location via CoreLocation and falls back to this.
enum SharedLocation {
    private static let key = "lastLocation"

    private static var defaults: UserDefaults { .standard }

    static func load() -> GeoLocation? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(GeoLocation.self, from: $0) }
    }

    static func save(_ location: GeoLocation) {
        guard let data = try? JSONEncoder().encode(location) else { return }
        defaults.set(data, forKey: key)
    }
}

/// Key figures shown by the widgets.
struct UVSnapshot {
    let date: Date
    let current: Double
    /// Today's forecast, or tomorrow's once the sun has set (so the widget is useful in the evening).
    let forecast: DailyUVForecast
    let isTomorrow: Bool

    init(date: Date, location: GeoLocation, ozoneForecast: OzoneForecast? = nil, calendar: Calendar = .current) {
        self.date = date
        current = UVCalculator(ozoneForecast: ozoneForecast).estimate(at: date, location: location).uvIndex
        let today = DailyUVForecast.compute(for: date, location: location, ozoneForecast: ozoneForecast, calendar: calendar)
        let afterSunset = today.sunset.map { date > $0 } ?? (today.maxSolarElevation <= 0 && date > today.solarNoon)
        if afterSunset, let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) {
            forecast = DailyUVForecast.compute(for: tomorrow, location: location, ozoneForecast: ozoneForecast, calendar: calendar)
            isTomorrow = true
        } else {
            forecast = today
            isTomorrow = false
        }
    }

    var risk: UVRisk { UVRisk(uvIndex: current) }
    var peak: Double { forecast.peak.uvIndex }

    /// "08:31–14:51", or nil when UV stays below 3.
    var protectionRange: String? {
        guard let first = forecast.protectionWindows.first, let last = forecast.protectionWindows.last else { return nil }
        let f = Date.FormatStyle.dateTime.hour().minute()
        return "\(first.start.formatted(f))–\(last.end.formatted(f))"
    }

    var peakTime: String { forecast.solarNoon.formatted(.dateTime.hour().minute()) }
}
