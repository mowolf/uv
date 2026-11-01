import Foundation
import UVCore

/// Last known position, shared between the app and the widget extension through an App Group.
/// The widget never asks for location itself: it reuses the app's last GPS fix and calculates
/// the UV index offline from it.
enum SharedLocation {
    static let appGroup = "group.com.moritzwolf.uvindex"
    private static let key = "lastLocation"

    private static var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }

    static func load() -> GeoLocation? {
        let data = defaults.data(forKey: key) ?? UserDefaults.standard.data(forKey: key) // pre-widget versions
        return data.flatMap { try? JSONDecoder().decode(GeoLocation.self, from: $0) }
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

    init(date: Date, location: GeoLocation, calendar: Calendar = .current) {
        self.date = date
        current = UVCalculator().estimate(at: date, location: location).uvIndex
        let today = DailyUVForecast.compute(for: date, location: location, calendar: calendar)
        let afterSunset = today.sunset.map { date > $0 } ?? (today.maxSolarElevation <= 0 && date > today.solarNoon)
        if afterSunset, let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) {
            forecast = DailyUVForecast.compute(for: tomorrow, location: location, calendar: calendar)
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
