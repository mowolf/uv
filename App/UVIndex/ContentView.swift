import SwiftUI
import UVCore

struct ContentView: View {
    @Environment(ForecastStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var showConditions = false

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            Group {
                if let forecast = store.forecast {
                    ScrollView {
                        VStack(spacing: 20) {
                            Hero(current: store.current, forecast: forecast)
                            ChartCard(forecast: forecast, now: store.isToday ? store.now : nil)
                            StatsGrid(forecast: forecast)
                            Footer(provider: store.locationProvider, location: forecast.location)
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                    .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                    .safeAreaInset(edge: .bottom) {
                        DayBar(day: $store.selectedDay)
                    }
                } else {
                    NoLocationView(provider: store.locationProvider)
                }
            }
            .background { SkyBackground(risk: heroRisk) }
            .navigationTitle("UV Index")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title) // the hero shows the value; a title would overlap it when scrolling
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.refreshLocation()
                    } label: {
                        if store.locationProvider.isLocating {
                            ProgressView()
                        } else {
                            Image(systemName: "location.fill")
                        }
                    }
                    .accessibilityLabel("Update location")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showConditions = true
                    } label: {
                        Image(systemName: store.weather.isClearSky ? "sun.max.fill" : "cloud.sun.fill")
                            .symbolRenderingMode(.multicolor)
                    }
                    .accessibilityLabel("Weather conditions")
                }
            }
            .sheet(isPresented: $showConditions) {
                ConditionsSheet()
                    .presentationDetents([.medium, .large])
            }
        }
        .onAppear { store.refreshLocation() }
        // Refresh when the app comes back to the foreground, and the ozone forecast when the
        // position changes (both are no-ops offline / when the cache is fresh).
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.refreshLocation()
                Task { await store.refreshOzone() }
            }
        }
        .task(id: store.location) { await store.refreshOzone() }
    }

    private var heroRisk: UVRisk? {
        store.current?.risk ?? store.forecast?.peak.risk
    }
}

// MARK: - Background

private struct SkyBackground: View {
    let risk: UVRisk?

    var body: some View {
        let tint = risk?.color ?? .blue
        LinearGradient(
            stops: [
                .init(color: tint.opacity(0.55), location: 0),
                .init(color: tint.opacity(0.18), location: 0.45),
                .init(color: Color(.systemBackground), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: risk)
    }
}

// MARK: - Hero

private struct Hero: View {
    let current: UVEstimate?
    let forecast: DailyUVForecast

    var body: some View {
        let value = current?.uvIndex ?? forecast.peak.uvIndex
        let risk = UVRisk(uvIndex: value)

        VStack(spacing: 6) {
            Text(current != nil ? "Now" : "Peak · \(forecast.dayStart.formatted(.dateTime.weekday(.wide).day().month()))")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value.uvFormatted)
                .font(.system(size: 104, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: value))
                .animation(.snappy, value: value)
            Text(risk.title)
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .glassEffect(.regular.tint(risk.color.opacity(0.5)), in: .capsule)
            Text(risk.advice)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
                .padding(.horizontal, 24)
            if let threshold = thresholdText {
                Label(threshold.text, systemImage: threshold.icon)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular.tint(UVRisk.moderate.color.opacity(0.3)), in: .capsule)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .accessibilityElement(children: .combine)
    }
}

private extension Hero {
    /// Next crossing of UV 3 relative to now (today) or the day's range (other days).
    var thresholdText: (text: String, icon: String)? {
        let windows = forecast.protectionWindows
        let t: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }
        guard let first = windows.first, let last = windows.last else {
            return ("UV stays below 3 all day", "checkmark.circle")
        }
        guard let now = current?.date else {
            return ("UV 3+ from \(t(first.start)) to \(t(last.end))", "umbrella.fill")
        }
        if let w = windows.first(where: { $0.contains(now) }) {
            return w.end < forecast.dayEnd ? ("UV above 3 until \(t(w.end))", "arrow.down.right") : ("UV above 3", "umbrella.fill")
        }
        if let next = windows.first(where: { $0.start > now }) {
            return ("UV reaches 3 at \(t(next.start))", "arrow.up.right")
        }
        return ("UV below 3 for the rest of the day", "checkmark.circle")
    }
}

// MARK: - Chart

private struct ChartCard: View {
    let forecast: DailyUVForecast
    let now: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Daily UV").font(.headline)
                Spacer()
                if !forecast.weather.isClearSky {
                    Label("clear sky", systemImage: "line.diagonal")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            UVDayChart(forecast: forecast, now: now)
                // Switching days must not animate the marks: Swift Charts would slide the old
                // day's curve along the time axis (ghost curve artefact).
                .transaction { $0.animation = nil }
        }
        .padding(20)
        .glassEffect(.regular, in: .rect(cornerRadius: 28))
    }
}

// MARK: - Stats

private struct StatsGrid: View {
    let forecast: DailyUVForecast

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                Tile(icon: "sun.max.fill", title: "Peak",
                     value: forecast.peak.uvIndex.uvFormatted,
                     detail: forecast.solarNoon.formatted(date: .omitted, time: .shortened))
                Tile(icon: "umbrella.fill", title: "Protect",
                     value: protectionValue, detail: protectionDetail)
                Tile(icon: "sunrise.fill", title: "Sunrise",
                     value: forecast.sunrise?.formatted(date: .omitted, time: .shortened) ?? "–",
                     detail: forecast.sunrise == nil ? polarText : nil)
                Tile(icon: "sunset.fill", title: "Sunset",
                     value: forecast.sunset?.formatted(date: .omitted, time: .shortened) ?? "–",
                     detail: forecast.sunset == nil ? polarText : nil)
                Tile(icon: "angle", title: "Sun angle",
                     value: "\(Int(forecast.maxSolarElevation.rounded()))°", detail: "at solar noon")
                Tile(icon: "aqi.medium", title: "Daily dose",
                     value: String(format: "%.0f SED", forecast.dailyDoseSED),
                     detail: "O₃ \(Int(forecast.peak.ozone)) DU · \(forecast.peak.ozoneSourceLabel)")
            }
        }
    }

    private var protectionValue: String {
        guard let first = forecast.protectionWindows.first,
              let last = forecast.protectionWindows.last else { return "None" }
        return "\(first.start.formatted(.dateTime.hour().minute()))–\(last.end.formatted(.dateTime.hour().minute()))"
    }

    private var protectionDetail: String {
        forecast.protectionWindows.isEmpty ? "UV stays below 3" : "UV 3 or higher"
    }

    private var polarText: String { forecast.maxSolarElevation > 0 ? "Polar day" : "Polar night" }
}

private struct Tile: View {
    let icon: String
    let title: String
    let value: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(detail ?? " ")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Day navigation (floating glass bar)

private struct DayBar: View {
    @Binding var day: Date
    @Namespace private var glass

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                Button { shift(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 24, height: 24)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Previous day")

                DatePicker("Day", selection: $day, displayedComponents: .date)
                    .labelsHidden()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .glassEffectID("date", in: glass)

                if !Calendar.current.isDateInToday(day) {
                    Button("Today") { withAnimation(.snappy) { day = .now } }
                        .buttonStyle(.glassProminent)
                        .glassEffectID("today", in: glass)
                }

                Button { shift(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 24, height: 24)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Next day")
            }
        }
        .padding(.bottom, 8)
    }

    private func shift(_ days: Int) {
        withAnimation(.snappy) {
            day = Calendar.current.date(byAdding: .day, value: days, to: day) ?? day
        }
    }
}

// MARK: - Footer / empty state

private struct Footer: View {
    let provider: LocationProvider
    let location: GeoLocation

    var body: some View {
        VStack(spacing: 4) {
            Label(String(format: "%.3f°, %.3f° · %.0f m", location.latitude, location.longitude, location.altitude),
                  systemImage: "location")
                .monospacedDigit()
            if let fix = provider.lastFix {
                Text("GPS fix \(fix.formatted(.relative(presentation: .named)))")
            }
            if let error = provider.errorMessage {
                Text(error).foregroundStyle(.red)
            }
            Text("Calculated on-device. Real UV can differ from the estimate.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }
}

private struct NoLocationView: View {
    let provider: LocationProvider

    var body: some View {
        ContentUnavailableView {
            Label("Location needed", systemImage: "location.slash")
        } description: {
            Text(provider.isDenied
                 ? "Allow location access in Settings so the sun's position can be calculated. GPS works offline."
                 : "Waiting for a GPS fix… This works offline and may take a moment outdoors.")
        } actions: {
            if provider.isDenied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.glassProminent)
            } else {
                Button("Retry") { provider.refresh() }
                    .buttonStyle(.glass)
            }
        }
    }
}
