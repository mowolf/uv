import SwiftUI
import UserNotifications

@main
struct UVIndexApp: App {
    @State private var store = ForecastStore()
    /// Shows UV alerts as banners while the app is open (the delegate is held weakly).
    private let alertPresenter = AlertPresenter()

    init() {
        UNUserNotificationCenter.current().delegate = alertPresenter
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(store)
        }
        // Daily morning run that re-plans the UV alerts (see UVAlerts.backgroundRefresh).
        .backgroundTask(.appRefresh(UVAlerts.refreshTaskID)) {
            await UVAlerts.backgroundRefresh()
        }
    }
}
