import SwiftUI
import UVCore

struct ContentView: View {
    @Environment(ForecastStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var sheet: SheetKind?

    enum SheetKind: Identifiable {
        case conditions, location, about
        var id: Self { self }
    }

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            Group {
                if let forecast = store.forecast {
                    ScrollView {
                        VStack(spacing: 20) {
                            Hero(current: store.current, forecast: forecast, tomorrow: store.tomorrow,
                                 weather: store.weather,
                                 onConditions: { sheet = .conditions },
                                 onTomorrow: { showTomorrow() })
                            ChartCard(forecast: forecast, now: store.isToday ? store.now : nil)
                            StatsGrid(forecast: forecast)
                            Footer(provider: store.locationProvider, location: forecast.location,
                                   onLocation: { sheet = .location }, onAbout: { sheet = .about })
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                    .scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
                    .refreshable {
                        store.refreshLocation()
                        await store.refreshOzone()
                    }
                    .safeAreaInset(edge: .bottom) {
                        DayBar(day: $store.selectedDay)
                    }
                } else {
                    NoLocationView(provider: store.locationProvider, onChoosePlace: { sheet = .location })
                }
            }
            .background { SkyBackground(risk: heroRisk) }
            .navigationTitle("UV Index")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title) // the hero shows the value; a title would overlap it when scrolling
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        sheet = .location
                    } label: {
                        if store.locationProvider.isLocating {
                            ProgressView()
                        } else {
                            Image(systemName: store.locationProvider.isManual ? "mappin.and.ellipse" : "location.fill")
                        }
                    }
                    .accessibilityLabel("Location")
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        sheet = .conditions
                    } label: {
                        Image(systemName: store.weather.isClearSky ? "sun.max.fill" : store.weather.symbol)
                            .symbolRenderingMode(.multicolor)
                    }
                    .accessibilityLabel("Weather conditions")
                    .disabled(store.forecast == nil)

                    Button {
                        sheet = .about
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel("About")
                }
            }
            .sheet(item: $sheet) { kind in
                switch kind {
                case .conditions:
                    ConditionsSheet().presentationDetents([.medium, .large])
                case .location:
                    LocationSheet()
                case .about:
                    AboutSheet()
                }
            }
        }
        .onAppear { store.refreshLocation() }
        // Catch up when the app comes back to the foreground (new day, new position, ozone forecast);
        // also refresh the ozone forecast when the position changes. No-ops offline / with a fresh cache.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                store.becameActive()
                Task { await store.refreshOzone() }
            }
        }
        .task(id: store.location) { await store.refreshOzone() }
    }

    private var heroRisk: UVRisk? {
        store.current?.risk ?? store.forecast?.peak.risk
    }

    private func showTomorrow() {
        guard let next = Calendar.current.date(byAdding: .day, value: 1, to: store.now) else { return }
        withAnimation(.snappy) { store.selectedDay = next }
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
    let tomorrow: DailyUVForecast?
    let weather: WeatherConditions
    let onConditions: () -> Void
    let onTomorrow: () -> Void

    /// Scales with Dynamic Type, capped so the number still fits next to nothing at the largest sizes.
    @ScaledMetric(relativeTo: .largeTitle) private var valueSize: CGFloat = 104

    var body: some View {
        // UV indices are reported as whole numbers (WHO); the category uses the same rounding.
        let value = current?.uvIndex ?? forecast.peak.uvIndex
        let risk = UVRisk(uvIndex: value)

        VStack(spacing: 10) {
            VStack(spacing: 6) {
                Text(caption)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Text(value.uvWhole)
                    .font(.system(size: min(valueSize, 140), weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: value.rounded()))
                    .animation(.snappy, value: value.rounded())
                    .accessibilityLabel("UV index \(value.uvWhole)")
                Text(risk.title)
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .glassEffect(.regular.tint(risk.color.opacity(0.5)), in: .capsule)
            }
            .accessibilityElement(children: .combine)

            // What the number assumes – the app can't see the sky.
            Button(action: onConditions) {
                HStack(spacing: 6) {
                    Image(systemName: weather.isClearSky ? "sun.max.fill" : weather.symbol)
                        .symbolRenderingMode(.multicolor)
                    Text(weather.isClearSky ? "Assuming clear sky" : weather.summary)
                        .foregroundStyle(.primary)
                    Text("Adjust").foregroundStyle(.tint)
                }
                .font(.subheadline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .buttonStyle(.glass)
            .accessibilityHint("Set clouds, haze and surroundings")

            AnswerCard(protection: protection, peak: peakText)
                .padding(.top, 4)

            Text(adviceRisk.advice)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            if let tomorrow {
                Button(action: onTomorrow) {
                    Label {
                        Text(tomorrowText(tomorrow))
                    } icon: {
                        Image(systemName: "sunrise.fill").symbolRenderingMode(.multicolor)
                    }
                    .font(.subheadline)
                }
                .buttonStyle(.glass)
                .accessibilityHint("Shows tomorrow's forecast")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
    }
}

private extension Hero {
    var caption: String {
        current != nil ? "Now" : "Peak · \(forecast.dayStart.formatted(.dateTime.weekday(.wide).day().month()))"
    }

    /// "Do I need protection, and when?" – relative to now on today's page.
    var protection: (text: String, icon: String) {
        let windows = forecast.protectionWindows
        guard let first = windows.first, let last = windows.last else {
            return ("UV stays below 3, no protection needed", "checkmark.circle.fill")
        }
        guard let now = current?.date else {
            return ("UV ≥ 3 from \(first.start.shortTime) to \(last.end.shortTime)", "umbrella.fill")
        }
        if let w = windows.first(where: { $0.contains(now) }) {
            return w.end < forecast.dayEnd ? ("UV ≥ 3 now, until \(w.end.shortTime)", "umbrella.fill")
                                           : ("UV ≥ 3 now", "umbrella.fill")
        }
        if let next = windows.first(where: { $0.start > now }) {
            return ("UV ≥ 3 from \(next.start.shortTime) to \(next.end.shortTime)", "umbrella.fill")
        }
        return ("UV below 3 for the rest of today", "checkmark.circle.fill")
    }

    var peakText: String {
        let isPast = current.map { $0.date > forecast.solarNoon } ?? false
        return "\(isPast ? "Peaked" : "Peaks") at \(forecast.peak.uvIndex.uvWhole) around \(forecast.solarNoon.shortTime)"
    }

    func tomorrowText(_ f: DailyUVForecast) -> String {
        let protection = f.protectionRange.map { "UV ≥ 3 \($0)" } ?? "no protection needed"
        return "Tomorrow: peak \(f.peak.uvIndex.uvWhole) at \(f.solarNoon.shortTime) · \(protection)"
    }

    /// Before today's protection window ends, advise for the day's peak (not the low morning value).
    var adviceRisk: UVRisk {
        guard let current else { return forecast.peak.risk }
        if let last = forecast.protectionWindows.last, current.date < last.end { return forecast.peak.risk }
        return current.risk
    }
}

private struct AnswerCard: View {
    let protection: (text: String, icon: String)
    let peak: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(protection.text, systemImage: protection.icon)
                .font(.headline)
            Label(peak, systemImage: "sun.max.fill")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassEffect(.regular.tint(UVRisk.moderate.color.opacity(0.15)), in: .rect(cornerRadius: 22))
        .accessibilityElement(children: .combine)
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
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // One column at accessibility text sizes so values aren't squeezed.
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2)
        GlassEffectContainer(spacing: 12) {
            LazyVGrid(columns: columns, spacing: 12) {
                Tile(icon: "sun.max.fill", title: "Peak",
                     value: forecast.peak.uvIndex.uvWhole,
                     detail: "at \(forecast.solarNoon.shortTime)")
                Tile(icon: "umbrella.fill", title: "Protection",
                     value: protectionDuration,
                     detail: forecast.protectionRange ?? "UV stays below 3")
                Tile(icon: "sunrise.fill", title: "Sunrise",
                     value: forecast.sunrise?.shortTime ?? "–",
                     detail: forecast.sunrise == nil ? polarText : nil)
                Tile(icon: "sunset.fill", title: "Sunset",
                     value: forecast.sunset?.shortTime ?? "–",
                     detail: forecast.sunset == nil ? polarText : nil)
                Tile(icon: "angle", title: "Sun angle",
                     value: "\(Int(forecast.maxSolarElevation.rounded()))°", detail: "at midday")
                Tile(icon: "clock", title: "Daylight",
                     value: daylight, detail: nil)
            }
        }
    }

    private var protectionDuration: String {
        let seconds = forecast.protectionWindows.reduce(0.0) { $0 + $1.duration }
        return seconds > 0 ? seconds.hoursMinutes : "Not needed"
    }

    private var daylight: String {
        if let rise = forecast.sunrise, let set = forecast.sunset, set > rise {
            return set.timeIntervalSince(rise).hoursMinutes
        }
        return forecast.maxSolarElevation > 0 ? "24 h" : "0 h"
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
                .lineLimit(2)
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
    let onLocation: () -> Void
    let onAbout: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Button(action: onLocation) {
                Label(title, systemImage: provider.isManual ? "mappin.and.ellipse" : "location.fill")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.glass)
            .accessibilityHint("Change location")

            Text(subtitle)
            if let message = provider.statusMessage {
                Text(message)
            }
            Button("Estimates only, not medical advice. More in About.", action: onAbout)
                .buttonStyle(.plain)
                .padding(.top, 4)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    private var title: String {
        let altitude = "\(Int(location.altitude.rounded())) m"
        if let name = provider.placeName { return "\(name) · \(altitude)" }
        return String(format: "%.2f°, %.2f°", location.latitude, location.longitude) + " · \(altitude)"
    }

    private var subtitle: String {
        if provider.isManual { return "Chosen place" }
        if let fix = provider.lastFix { return "Current location, updated \(fix.formatted(.relative(presentation: .named)))" }
        return "Last known position"
    }
}

private struct NoLocationView: View {
    let provider: LocationProvider
    let onChoosePlace: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Where are you?", systemImage: "location.slash")
        } description: {
            Text(description)
        } actions: {
            if provider.isDenied {
                Button("Allow Location in Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.glassProminent)
            } else {
                Button("Try Again") { provider.refresh() }
                    .buttonStyle(.glassProminent)
            }
            Button("Choose a Place", action: onChoosePlace)
                .buttonStyle(.glass)
        }
    }

    private var description: String {
        if provider.isDenied {
            return "The sun's position depends on where you are. Allow location access, or choose a place yourself. GPS works offline."
        }
        if let message = provider.statusMessage { return message }
        return "Waiting for a GPS fix… This works offline and may take a moment outdoors. You can also choose a place."
    }
}

// MARK: - Formatting

extension Date {
    var shortTime: String { formatted(date: .omitted, time: .shortened) }
}

extension TimeInterval {
    /// "5 h 20 min"
    var hoursMinutes: String {
        Duration.seconds(self).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

extension DailyUVForecast {
    /// "10:40–16:10" from the first to the last UV ≥ 3 window, nil when UV stays below 3.
    var protectionRange: String? {
        guard let first = protectionWindows.first, let last = protectionWindows.last else { return nil }
        return "\(first.start.shortTime)–\(last.end.shortTime)"
    }
}
