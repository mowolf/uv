import Foundation
import UserNotifications
import UVCore

/// Local notifications when the UV index reaches a chosen level and when it drops below it again.
/// Everything is calculated on-device from the forecast; the next 7 days are scheduled ahead
/// (re-planned whenever the app is opened or the position, conditions or settings change), so the
/// alerts also arrive when the app hasn't been opened for a while.
enum UVAlerts {
    enum Key {
        static let enabled = "alerts.enabled"
        static let level = "alerts.level"
        static let onRise = "alerts.onRise"
        static let onFall = "alerts.onFall"
    }

    static let defaultLevel = 3
    static let levels = Array(1...11)
    private static let idPrefix = "uv-alert-"
    private static let daysAhead = 7

    struct Settings {
        var enabled: Bool
        var level: Int
        var onRise: Bool
        var onFall: Bool

        static var current: Settings {
            let d = UserDefaults.standard
            return Settings(enabled: d.bool(forKey: Key.enabled),
                            level: d.object(forKey: Key.level) as? Int ?? defaultLevel,
                            onRise: d.object(forKey: Key.onRise) as? Bool ?? true,
                            onFall: d.object(forKey: Key.onFall) as? Bool ?? true)
        }
    }

    /// Asks for permission (only shows the system prompt the first time).
    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    static func isDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    struct Planned: Equatable {
        let date: Date
        let rising: Bool
        let level: Int
        let until: Date?
    }

    /// Alert times for the coming days. Today uses today's conditions, later days a clear sky
    /// (the app only knows the conditions the user entered for today).
    static func plan(settings: Settings, location: GeoLocation, todayWeather: WeatherConditions,
                     ozone: OzoneForecast?, now: Date = .now, calendar: Calendar = .current) -> [Planned] {
        guard settings.enabled, settings.onRise || settings.onFall else { return [] }
        var result: [Planned] = []
        for offset in 0..<daysAhead {
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { continue }
            let forecast = DailyUVForecast.compute(for: day, location: location,
                                                   weather: offset == 0 ? todayWeather : .clearSky,
                                                   ozoneForecast: ozone, calendar: calendar)
            for w in forecast.intervals(whereUVIndexReaches: settings.level) {
                // Window edges at midnight aren't real crossings (polar day).
                if settings.onRise, w.start > forecast.dayStart, w.start > now {
                    result.append(Planned(date: w.start, rising: true, level: settings.level,
                                          until: w.end < forecast.dayEnd ? w.end : nil))
                }
                if settings.onFall, w.end < forecast.dayEnd, w.end > now {
                    result.append(Planned(date: w.end, rising: false, level: settings.level, until: nil))
                }
            }
        }
        return result
    }

    /// Replaces all pending UV alerts with a fresh plan.
    static func reschedule(location: GeoLocation?, placeName: String?, todayWeather: WeatherConditions,
                           ozone: OzoneForecast?) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)

        let settings = Settings.current
        guard settings.enabled, let location,
              await center.notificationSettings().authorizationStatus == .authorized else { return }

        for (i, alert) in plan(settings: settings, location: location, todayWeather: todayWeather, ozone: ozone).enumerated() {
            let content = UNMutableNotificationContent()
            let name = UVRisk(uvIndex: Double(alert.level)).title
            if alert.rising {
                content.title = "UV \(alert.level) reached (\(name))"
                content.body = (alert.until.map { "Until about \($0.formatted(date: .omitted, time: .shortened)). " } ?? "")
                    + "Time for sun protection."
            } else {
                content.title = "UV below \(alert.level) again"
                content.body = "The UV index has dropped below \(alert.level) for today."
            }
            if let placeName { content.subtitle = placeName }
            content.sound = .default
            content.threadIdentifier = "uv-alerts"

            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: alert.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "\(idPrefix)\(i)", content: content, trigger: trigger))
        }
    }
}

/// Shows UV alerts as banners also while the app is open.
final class AlertPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
