import SwiftUI
import UVCore

/// Settings: UV alerts (level, rise/fall) and About.
struct SettingsSheet: View {
    @Environment(ForecastStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @AppStorage(UVAlerts.Key.enabled) private var enabled = false
    @AppStorage(UVAlerts.Key.level) private var level = UVAlerts.defaultLevel
    @AppStorage(UVAlerts.Key.onRise) private var onRise = true
    @AppStorage(UVAlerts.Key.onFall) private var onFall = true
    @State private var permissionDenied = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $enabled) {
                        Label("UV alerts", systemImage: "bell.badge")
                    }
                    if enabled {
                        Picker("Alert level", selection: $level) {
                            ForEach(UVAlerts.levels, id: \.self) { l in
                                Text("UV \(l) · \(UVRisk(uvIndex: Double(l)).name)").tag(l)
                            }
                        }
                        Toggle("When UV reaches \(level)", isOn: $onRise)
                        Toggle("When UV drops below \(level)", isOn: $onFall)
                    }
                } header: {
                    Text("Notifications")
                } footer: {
                    Text("Planned on your iPhone for the next 14 days for your current position, even when another place is shown in the app, and updated in the background every morning and whenever you move to another area. Today uses your conditions, other days assume a clear sky. UV 3 is where sun protection is recommended.")
                }

                if enabled, !store.locationProvider.hasAlwaysAccess {
                    Section {
                        Button {
                            if !store.locationProvider.requestAlwaysAccess() { openSettings() }
                        } label: {
                            Label("Allow location “Always”", systemImage: "location.circle")
                        }
                    } footer: {
                        Text("So the alerts follow you when you travel without opening the app. iOS then wakes UV Index in the background after you've moved to another area (detected via cell towers and Wi-Fi, with hardly any battery use). Your position stays on your iPhone. Without it, alerts use the position from when you last opened the app.")
                    }
                }

                if permissionDenied {
                    Section {
                        Text("Notifications are turned off for UV Index.")
                        Button("Open Settings") { openSettings() }
                    }
                }

                if enabled, !upcoming.isEmpty {
                    Section("Next alerts") {
                        ForEach(upcoming.prefix(4), id: \.date) { alert in
                            HStack {
                                Image(systemName: alert.rising ? "arrow.up.right" : "arrow.down.right")
                                    .foregroundStyle(alert.rising ? UVRisk(uvIndex: Double(alert.level)).color : .secondary)
                                    .frame(width: 20)
                                alert.rising ? Text("Reaches \(alert.level)") : Text("Below \(alert.level)")
                                Spacer()
                                Text(alert.date.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                Section {
                    NavigationLink {
                        AboutView()
                    } label: {
                        Label("About UV Index", systemImage: "info.circle")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Plain trailing slot: the confirmation slot would tint the X with the accent colour.
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
            .onChange(of: enabled) { _, on in
                Task {
                    if on, !(await UVAlerts.requestPermission()) {
                        enabled = false
                    }
                    permissionDenied = await UVAlerts.isDenied()
                    store.locationProvider.updateAlertMonitoring()
                    // Right after the notification prompt: the Always prompt explains why (Info.plist).
                    if enabled { store.locationProvider.requestAlwaysAccess() }
                    await store.rescheduleAlerts()
                    UVAlerts.scheduleDailyRefresh()
                }
            }
            .onChange(of: level) { Task { await store.rescheduleAlerts() } }
            .onChange(of: onRise) { Task { await store.rescheduleAlerts() } }
            .onChange(of: onFall) { Task { await store.rescheduleAlerts() } }
            .task { permissionDenied = await UVAlerts.isDenied() }
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    /// Same plan the scheduler uses, shown so it's clear when the alerts will come.
    private var upcoming: [UVAlerts.Planned] {
        guard let location = store.locationProvider.alertLocation else { return [] }
        let settings = UVAlerts.Settings(enabled: enabled, level: level, onRise: onRise, onFall: onFall)
        return UVAlerts.plan(settings: settings, location: location, todayWeather: store.alertWeather,
                             ozone: store.ozoneForecast)
    }
}
