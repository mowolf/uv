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

    /// Last queued re-plan; runs are chained so they never interleave.
    @MainActor private static var lastRun: Task<Void, Never>?

    /// Replaces all pending UV alerts with a fresh plan. Calls are serialized: two overlapping runs
    /// (e.g. quick taps through the settings) could otherwise each clear the old alerts and then both
    /// add theirs, leaving stale alerts of the longer plan behind.
    @MainActor
    static func reschedule(location: GeoLocation?, placeName: String?, todayWeather: WeatherConditions,
                           ozone: OzoneForecast?) async {
        let previous = lastRun
        let run = Task { @MainActor in
            await previous?.value
            await replace(location: location, placeName: placeName, todayWeather: todayWeather, ozone: ozone)
        }
        lastRun = run
        await run.value
    }

    private static func replace(location: GeoLocation?, placeName: String?, todayWeather: WeatherConditions,
                                ozone: OzoneForecast?) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(idPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)

        let settings = Settings.current
        guard settings.enabled, let location,
              await center.notificationSettings().authorizationStatus == .authorized else { return }

        for (i, alert) in plan(settings: settings, location: location, todayWeather: todayWeather, ozone: ozone).enumerated() {
            let content = UNMutableNotificationContent()
            let name = UVRisk(uvIndex: Double(alert.level)).name
            if alert.rising {
                content.title = String(localized: "UV \(alert.level) reached (\(name))")
                if let until = alert.until?.formatted(date: .omitted, time: .shortened) {
                    content.body = String(localized: "Until about \(until). Time for sun protection.")
                } else {
                    content.body = String(localized: "Time for sun protection.")
                }
            } else {
                content.title = String(localized: "UV below \(alert.level) again")
                content.body = String(localized: "The UV index has dropped below \(alert.level) for today.")
            }
            if let placeName { content.subtitle = placeName }
            content.sound = .default
            content.threadIdentifier = "uv-alerts"

            // An interval, not a calendar date: stays at the right instant when the time zone changes
            // (travel) and isn't lost when the alert falls within the current minute.
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, alert.date.timeIntervalSinceNow),
                                                            repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "\(idPrefix)\(i)", content: content, trigger: trigger))
        }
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

    /// Background run, from the daily refresh or after a significant move (`location` is then the new
    /// fix): the device position (else the system's last known one; never a manually chosen place,
    /// unless there was never a GPS fix), fresh ozone when online, today's saved conditions →
    /// re-plan the alerts, then book tomorrow's run.
    static func backgroundRefresh(location fresh: GeoLocation? = nil) async {
        scheduleDailyRefresh()
        guard Settings.current.enabled else { return }
        var location = fresh
        if location == nil { location = await MainActor.run(body: { LocationProvider.bestStoredLocation() }) }
        guard let location else { return }
        let ozone = await OzoneUpdater.refreshIfNeeded(for: location, timeout: 10)
        // Entered conditions describe the place on screen: they only apply when that is also where the
        // alerts are planned for (same rule as `ForecastStore.alertWeather`).
        let manual = LocationProvider.storedManualLocation
        let weather = manual != nil && manual != location ? WeatherConditions.clearSky
                                                          : ForecastStore.savedTodayConditions()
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
