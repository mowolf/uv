import SwiftUI
import UVCore

struct ContentView: View {
    @Environment(ForecastStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var sheet: SheetKind?

    enum SheetKind: Identifiable {
        case conditions, location, settings
        var id: Self { self }
    }

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            Group {
                if let forecast = store.forecast {
                    ScrollView {
                        VStack(spacing: 28) {
                            Hero(current: store.current, forecast: forecast, tomorrow: store.tomorrow,
                                 weather: store.weather,
                                 onConditions: { sheet = .conditions },
                                 onTomorrow: { showTomorrow() })
                            DayCard(forecast: forecast, now: store.isToday ? store.now : nil, isToday: store.isToday)
                            Footer(provider: store.locationProvider, location: forecast.location,
                                   onLocation: { sheet = .location }, onAbout: { sheet = .settings })
                        }
                        .padding(.horizontal, 20)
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
            .background {
                BrandBackground(risk: heroRisk)
                    .ignoresSafeArea()
                    .animation(.easeInOut(duration: 0.6), value: heroRisk)
            }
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
                        sheet = .settings
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .accessibilityLabel("Settings")
                }
            }
            .sheet(item: $sheet) { kind in
                switch kind {
                case .conditions:
                    ConditionsSheet().presentationDetents([.medium, .large])
                case .location:
                    LocationSheet()
                case .settings:
                    SettingsSheet()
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
            } else if phase == .background {
                UVAlerts.scheduleDailyRefresh()
            }
        }
        .task(id: store.location) { await store.refreshOzone() }
        // Re-plan UV alerts whenever something they depend on changes (cheap: 14 days on-device).
        .task(id: AlertInputs(location: store.locationProvider.alertLocation, place: store.locationProvider.alertPlaceName,
                              weather: store.alertWeather, ozoneFetched: store.ozoneForecast?.fetchedAt,
                              day: ForecastStore.key(for: store.now))) {
            await store.rescheduleAlerts()
        }
    }

    private struct AlertInputs: Equatable {
        let location: GeoLocation?
        let place: String?
        let weather: WeatherConditions
        let ozoneFetched: Date?
        let day: String
    }

    private var heroRisk: UVRisk? {
        store.current?.risk ?? store.forecast?.peak.risk
    }

    private func showTomorrow() {
        guard let next = Calendar.current.date(byAdding: .day, value: 1, to: store.now) else { return }
        withAnimation(.snappy) { store.selectedDay = next }
    }
}

// MARK: - Hero
//
// Content sits directly on the background; Liquid Glass is kept for the floating controls
// (toolbar, day bar). The hero is the app icon's gauge around the UV number.

private struct Hero: View {
    let current: UVEstimate?
    let forecast: DailyUVForecast
    let tomorrow: DailyUVForecast?
    let weather: WeatherConditions
    let onConditions: () -> Void
    let onTomorrow: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var gaugeSize: CGFloat = 264
    @ScaledMetric(relativeTo: .largeTitle) private var valueSize: CGFloat = 88
    /// Value the gauge shows; animated towards the real value (sweeps up on launch, moves when
    /// the conditions or the day change – so the effect of clouds is visible).
    @State private var gaugeValue: Double = 0

    var body: some View {
        // UV indices are reported as whole numbers (WHO); the category uses the same rounding.
        let value = current?.uvIndex ?? forecast.peak.uvIndex
        let risk = UVRisk(uvIndex: value)

        VStack(spacing: 22) {
            ZStack {
                UVGauge(value: gaugeValue, lineWidth: 16)
                VStack(spacing: 0) {
                    Text(caption)
                        .font(.caption.weight(.semibold))
                        .textCase(.uppercase)
                        .tracking(1.2)
                        .foregroundStyle(.secondary)
                    Text(value.uvWhole)
                        .font(.system(size: min(valueSize, 120), weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Color.brandInk)
                        .contentTransition(.numericText(value: value.rounded()))
                        .animation(reduceMotion ? nil : .snappy, value: value.rounded())
                    HStack(spacing: 6) {
                        Circle().fill(risk.color).frame(width: 9, height: 9)
                        Text(risk.name)
                    }
                    .font(.headline)
                }
                .offset(y: 4)
            }
            .frame(width: min(gaugeSize, 330), height: min(gaugeSize, 330))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(caption), UV index \(value.uvWhole), \(risk.name)")
            .onAppear { moveGauge(to: value, duration: 1.1) }
            .onChange(of: value) { _, new in moveGauge(to: new, duration: 0.6) }

            // What the number assumes – the app can't see the sky.
            Button(action: onConditions) {
                HStack(spacing: 6) {
                    Image(systemName: weather.isClearSky ? "sun.max.fill" : weather.symbol)
                        .symbolRenderingMode(.multicolor)
                    Text(weather.isClearSky ? "Assuming clear sky" : weather.summary)
                        .foregroundStyle(Color.primary)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.secondary)
                }
                .font(.subheadline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.18)))
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Set clouds, haze and surroundings")

            // The answer: do I need protection, and when?
            VStack(spacing: 8) {
                Label(protection.text, systemImage: protection.icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.brandInk)
                    .symbolEffect(.bounce, value: protection.icon)
                Text("\(peakText). \(adviceRisk.protectionAdvice)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .accessibilityElement(children: .combine)

            if let tomorrow {
                Button(action: onTomorrow) {
                    HStack(spacing: 8) {
                        Image(systemName: "sunrise.fill").symbolRenderingMode(.multicolor)
                        Text(tomorrowText(tomorrow)).foregroundStyle(Color.primary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.secondary)
                    }
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows tomorrow's forecast")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    private func moveGauge(to value: Double, duration: Double) {
        if reduceMotion {
            gaugeValue = value
        } else {
            withAnimation(.spring(duration: duration, bounce: 0.15)) { gaugeValue = value }
        }
    }
}

private extension Hero {
    var caption: String {
        guard current == nil else { return String(localized: "Now") }
        let day = forecast.dayStart.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        return String(localized: "Peak · \(day)")
    }

    /// "Do I need protection, and when?" – relative to now on today's page.
    var protection: (text: String, icon: String) {
        let windows = forecast.protectionWindows
        guard let first = windows.first, let last = windows.last else {
            return (String(localized: "No protection needed"), "checkmark.circle.fill")
        }
        guard let now = current?.date else {
            return (String(localized: "Protect \(first.start.shortTime)–\(last.end.shortTime)"), "umbrella.fill")
        }
        if let w = windows.first(where: { $0.contains(now) }) {
            return w.end < forecast.dayEnd ? (String(localized: "Protect now, until \(w.end.shortTime)"), "umbrella.fill")
                                           : (String(localized: "Protect now"), "umbrella.fill")
        }
        if let next = windows.first(where: { $0.start > now }) {
            return (String(localized: "Protect \(next.start.shortTime)–\(next.end.shortTime)"), "umbrella.fill")
        }
        return (String(localized: "No protection needed for the rest of today"), "checkmark.circle.fill")
    }

    var peakText: String {
        let isPast = current.map { $0.date > forecast.solarNoon } ?? false
        let peak = forecast.peak.uvIndex.uvWhole, time = forecast.solarNoon.shortTime
        return isPast ? String(localized: "Peaked at \(peak) around \(time)")
                      : String(localized: "Peaks at \(peak) around \(time)")
    }

    func tomorrowText(_ f: DailyUVForecast) -> String {
        let peak = f.peak.uvIndex.uvWhole, time = f.solarNoon.shortTime
        if let range = f.protectionRange {
            return String(localized: "Tomorrow: peak \(peak) at \(time), protect \(range)")
        }
        return String(localized: "Tomorrow: peak \(peak) at \(time), no protection needed")
    }

    /// Before today's protection window ends, advise for the day's peak (not the low morning value).
    var adviceRisk: UVRisk {
        guard let current else { return forecast.peak.risk }
        if let last = forecast.protectionWindows.last, current.date < last.end { return forecast.peak.risk }
        return current.risk
    }
}

// MARK: - Day card (chart + key times, one quiet surface)

private struct DayCard: View {
    let forecast: DailyUVForecast
    let now: Date?
    let isToday: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 0…1 width of the chart that is drawn; replayed when the day changes ("the day draws itself").
    @State private var reveal: CGFloat = 1
    /// Time under the finger while dragging across the chart.
    @State private var selection: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header doubles as the readout while dragging (never covers the curve).
            Group {
                if let s = UVDayChart.sample(in: forecast, near: selection) {
                    SelectionReadout(sample: s, showClearSky: !forecast.weather.isClearSky)
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        Text(isToday ? String(localized: "Today") : forecast.dayStart.formatted(.dateTime.weekday(.wide).day().month()))
                            .font(.headline)
                        Spacer()
                        if !forecast.weather.isClearSky {
                            HStack(spacing: 4) {
                                Rectangle().frame(width: 12, height: 1.5)
                                Text("clear sky")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(height: 24)

            UVDayChart(forecast: forecast, now: now, selection: $selection)
                // Switching days must not animate the marks: Swift Charts would slide the old
                // day's curve along the time axis (ghost curve artefact). The reveal mask animates instead.
                .transaction { $0.animation = nil }
                .mask(alignment: .leading) {
                    GeometryReader { g in
                        Rectangle().frame(width: g.size.width * reveal)
                    }
                }
                .onAppear(perform: replayReveal)
                .onChange(of: forecast.dayStart) { replayReveal() }

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)

            let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .leading),
                                count: typeSize.isAccessibilitySize ? 2 : 3)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                Fact(title: "Sunrise", value: forecast.sunrise?.shortTime ?? polarText)
                Fact(title: "Peak", value: "\(forecast.peak.uvIndex.uvWhole) · \(forecast.solarNoon.shortTime)")
                Fact(title: "Sunset", value: forecast.sunset?.shortTime ?? polarText)
                Fact(title: "UV 3+", value: protectionDuration)
                Fact(title: "Sun angle", value: "\(Int(forecast.maxSolarElevation.rounded()))°")
                Fact(title: "Daylight", value: daylight)
            }
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    private func replayReveal() {
        guard !reduceMotion else { reveal = 1; return }
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { reveal = 0 }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(.easeOut(duration: 0.9)) { reveal = 1 }
        }
    }

    private var protectionDuration: String {
        let seconds = forecast.protectionWindows.reduce(0.0) { $0 + $1.duration }
        return seconds > 0 ? seconds.hoursMinutes : String(localized: "None")
    }

    private var daylight: String {
        if let rise = forecast.sunrise, let set = forecast.sunset, set > rise {
            return set.timeIntervalSince(rise).hoursMinutes
        }
        return TimeInterval(forecast.maxSolarElevation > 0 ? 24 * 3600 : 0).hoursMinutes
    }

    private var polarText: String {
        forecast.maxSolarElevation > 0 ? String(localized: "Polar day") : String(localized: "Polar night")
    }
}

/// "UV 6 · High        14:35 · sun 48°" while dragging across the chart.
private struct SelectionReadout: View {
    let sample: DailyUVForecast.Sample
    let showClearSky: Bool

    var body: some View {
        let risk = UVRisk(uvIndex: sample.uvIndex)
        HStack(alignment: .firstTextBaseline) {
            HStack(spacing: 6) {
                Circle().fill(risk.color).frame(width: 10, height: 10)
                Text("UV \(sample.uvIndex.uvWhole) · \(risk.name)")
                    .font(.headline)
                    .contentTransition(.numericText(value: sample.uvIndex.rounded()))
            }
            Spacer()
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .animation(.snappy, value: sample.uvIndex.rounded())
    }

    private var detail: String {
        var parts = [sample.date.shortTime]
        if showClearSky { parts.append(String(localized: "clear \(sample.clearSkyUVIndex.uvWhole)")) }
        parts.append(String(localized: "sun \(Int(sample.solarElevation.rounded()))°"))
        return parts.joined(separator: " · ")
    }
}

private struct Fact: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Day navigation (floating glass bar)

private struct DayBar: View {
    @Binding var day: Date
    @Namespace private var glass
    @State private var showPicker = false

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    Button { shift(-1) } label: {
                        Image(systemName: "chevron.left").frame(width: 40, height: 40).contentShape(.rect)
                    }
                    .accessibilityLabel("Previous day")

                    Button { showPicker = true } label: {
                        Text(label)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .frame(minWidth: 110)
                            .frame(height: 40)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("Choose day, \(day.formatted(date: .complete, time: .omitted))")
                    .popover(isPresented: $showPicker) {
                        DatePicker("Day", selection: $day, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                            .labelsHidden()
                            .padding()
                            .frame(width: 330)
                            .presentationCompactAdaptation(.popover)
                            .onChange(of: day) { showPicker = false }
                    }

                    Button { shift(1) } label: {
                        Image(systemName: "chevron.right").frame(width: 40, height: 40).contentShape(.rect)
                    }
                    .accessibilityLabel("Next day")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.primary)
                .padding(.horizontal, 6)
                .glassEffect(.regular.interactive(), in: .capsule)
                .glassEffectID("bar", in: glass)

                if !Calendar.current.isDateInToday(day) {
                    Button("Today") { withAnimation(.snappy) { day = .now } }
                        .buttonStyle(.glassProminent)
                        .foregroundStyle(Color.onAccent)
                        .glassEffectID("today", in: glass)
                }
            }
        }
        .padding(.bottom, 8)
    }

    private var label: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return String(localized: "Today") }
        if calendar.isDateInTomorrow(day) { return String(localized: "Tomorrow") }
        if calendar.isDateInYesterday(day) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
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
                HStack(spacing: 6) {
                    Image(systemName: provider.isManual ? "mappin.and.ellipse" : "location.fill")
                        .foregroundStyle(.tint)
                    Text(title).foregroundStyle(Color.primary)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.secondary)
                }
                .font(.subheadline.weight(.medium))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Change location")

            Text(subtitle)
            if let message = provider.statusMessage {
                Text(message)
            }
            Button("Estimates only, not medical advice. More in Settings › About.", action: onAbout)
                .buttonStyle(.plain)
                .padding(.top, 2)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        let altitude = "\(Int(location.altitude.rounded())) m"
        if let name = provider.placeName { return "\(name) · \(altitude)" }
        return String(format: "%.2f°, %.2f°", location.latitude, location.longitude) + " · \(altitude)"
    }

    private var subtitle: String {
        if provider.isManual { return String(localized: "Chosen place") }
        if let fix = provider.lastFix {
            return String(localized: "Current location, updated \(fix.formatted(.relative(presentation: .named)))")
        }
        return String(localized: "Last known position")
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
                .foregroundStyle(Color.onAccent)
            } else {
                Button("Try Again") { provider.refresh() }
                    .buttonStyle(.glassProminent)
                    .foregroundStyle(Color.onAccent)
            }
            Button("Choose a Place", action: onChoosePlace)
                .buttonStyle(.glass)
        }
    }

    private var description: String {
        if provider.isDenied {
            return String(localized: "The sun's position depends on where you are. Allow location access, or choose a place yourself. GPS works offline.")
        }
        if let message = provider.statusMessage { return message }
        return String(localized: "Waiting for a GPS fix… This works offline and may take a moment outdoors. You can also choose a place.")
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
