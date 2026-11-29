import BackgroundTasks
import Foundation
import UserNotifications
import UVCore

/// Local notifications when the UV index reaches a chosen level and when it drops below it again.
/// Everything is calculated on-device from the forecast. The next 14 days are scheduled ahead and
/// re-planned whenever the app is opened or the position, conditions or settings change, and every
/// morning by a background refresh (see `backgroundRefresh`), so alerts keep coming and follow the
/// user's position without opening the app.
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
    private static let daysAhead = 14 // ≤ 28 notifications, iOS keeps up to 64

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
        await scheduleRunningOutReminder(center: center)
    }

    /// Safety net for when iOS never runs the background refresh (app force-quit, Background App
    /// Refresh or Low Power Mode on, app rarely used): two days before the planned alerts run out,
    /// ask the user to open the app once. Every re-plan replaces it, so with a working daily
    /// refresh it never fires.
    private static func scheduleRunningOutReminder(center: UNUserNotificationCenter, now: Date = .now) async {
        let calendar = Calendar.current
        guard let day = calendar.date(byAdding: .day, value: daysAhead - 2, to: now),
              let date = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: day) else { return }
        let content = UNMutableNotificationContent()
        content.title = "UV alerts end soon"
        content.body = "Open UV Index once to plan the next two weeks of alerts."
        content.threadIdentifier = "uv-alerts"
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: "\(idPrefix)running-out", content: content, trigger: trigger))
    }
}

// MARK: - Daily background refresh

extension UVAlerts {
    static let refreshTaskID = "com.moritzwolf.uvindex.alerts-refresh"

    /// Asks iOS to wake the app early each morning (UV is still low then). iOS picks the actual time,
    /// not before `earliestBeginDate`, depending on usage, battery and Background App Refresh.
    static func scheduleDailyRefresh(now: Date = .now) {
        guard Settings.current.enabled else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: refreshTaskID)
            return
        }
        let calendar = Calendar.current
        guard var next = calendar.date(bySettingHour: 6, minute: 30, second: 0, of: now) else { return }
        if next <= now, let tomorrow = calendar.date(byAdding: .day, value: 1, to: next) { next = tomorrow }
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = next
        try? BGTaskScheduler.shared.submit(request) // replaces an earlier request with the same id
    }

    /// Background run: the system's last known device position (never a manually chosen place, unless
    /// there was never a GPS fix), fresh ozone when online, today's saved conditions → re-plan the
    /// alerts, then book tomorrow's run.
    static func backgroundRefresh() async {
        scheduleDailyRefresh()
        guard Settings.current.enabled,
              let location = await MainActor.run(body: { LocationProvider.bestStoredLocation() }) else { return }
        let ozone = await OzoneUpdater.refreshIfNeeded(for: location, timeout: 10)
        // Entered conditions describe the manual place, not where the device is.
        let weather = LocationProvider.hasManualPlace ? WeatherConditions.clearSky : ForecastStore.savedTodayConditions()
        await reschedule(location: location, placeName: LocationProvider.storedPlaceName(),
                         todayWeather: weather, ozone: ozone)
    }
}

/// Shows UV alerts as banners also while the app is open.
final class AlertPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
