import SwiftUI
import UVCore

struct ContentView: View {
    @Environment(ForecastStore.self) private var store

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let forecast = store.forecast {
                        DayHeader(day: $store.selectedDay)

                        if let current = store.current {
                            CurrentUVCard(estimate: current)
                        }

                        Card {
                            UVDayChart(forecast: forecast, now: store.isToday ? store.now : nil)
                        }

                        Card { DayStats(forecast: forecast) }

                        Card {
                            WeatherControls(weather: $store.weather,
                                            climatologicalOzone: store.climatologicalOzone)
                        }

                        LocationFooter(provider: store.locationProvider, location: forecast.location)
                    } else {
                        NoLocationView(provider: store.locationProvider)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("UV Index")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        store.refreshLocation()
                    } label: {
                        if store.locationProvider.isLocating {
                            ProgressView()
                        } else {
                            Image(systemName: "location")
                        }
                    }
                    .accessibilityLabel("Update location")
                }
            }
        }
        .onAppear { store.refreshLocation() }
    }
}

// MARK: - Pieces

private struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct DayHeader: View {
    @Binding var day: Date

    var body: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }
            Spacer()
            DatePicker("Day", selection: $day, displayedComponents: .date)
                .labelsHidden()
            if !Calendar.current.isDateInToday(day) {
                Button("Today") { day = .now }.font(.subheadline)
            }
            Spacer()
            Button { shift(1) } label: { Image(systemName: "chevron.right") }
        }
        .buttonStyle(.borderless)
    }

    private func shift(_ days: Int) {
        day = Calendar.current.date(byAdding: .day, value: days, to: day) ?? day
    }
}

private struct CurrentUVCard: View {
    let estimate: UVEstimate

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Text(estimate.uvIndex.uvFormatted)
                .font(.system(size: 56, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            VStack(alignment: .leading, spacing: 4) {
                Text("Now · \(estimate.risk.title)")
                    .font(.headline)
                Text(estimate.risk.advice)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(estimate.risk.color.opacity(0.18))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(estimate.risk.color, lineWidth: 2))
        )
        .accessibilityElement(children: .combine)
    }
}

private struct DayStats: View {
    let forecast: DailyUVForecast

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            GridRow {
                Stat(title: "Peak UV", value: "\(forecast.peak.uvIndex.uvFormatted) · \(forecast.peak.risk.title)",
                     color: forecast.peak.risk.color)
                Stat(title: "Solar noon", value: forecast.solarNoon.formatted(date: .omitted, time: .shortened))
            }
            GridRow {
                Stat(title: "Protection (UV ≥ 3)", value: protectionText)
                Stat(title: "Max sun angle", value: "\(Int(forecast.maxSolarElevation.rounded()))°")
            }
            GridRow {
                Stat(title: "Sunrise", value: forecast.sunrise?.formatted(date: .omitted, time: .shortened) ?? polarText)
                Stat(title: "Sunset", value: forecast.sunset?.formatted(date: .omitted, time: .shortened) ?? polarText)
            }
            GridRow {
                Stat(title: "Daily dose", value: String(format: "%.0f SED", forecast.dailyDoseSED))
                Stat(title: "Ozone", value: "\(Int(forecast.peak.ozone)) DU")
            }
        }
    }

    private var protectionText: String {
        guard !forecast.protectionWindows.isEmpty else { return "Not needed" }
        return forecast.protectionWindows.map { w in
            "\(w.start.formatted(date: .omitted, time: .shortened))–\(w.end.formatted(date: .omitted, time: .shortened))"
        }.joined(separator: ", ")
    }

    private var polarText: String { forecast.maxSolarElevation > 0 ? "Polar day" : "Polar night" }
}

private struct Stat: View {
    let title: String
    let value: String
    var color: Color? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                if let color { Circle().fill(color).frame(width: 8, height: 8) }
                Text(value).font(.subheadline.weight(.medium))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LocationFooter: View {
    let provider: LocationProvider
    let location: GeoLocation

    var body: some View {
        VStack(spacing: 4) {
            Text(String(format: "%.3f°, %.3f° · %.0f m", location.latitude, location.longitude, location.altitude))
                .monospacedDigit()
            if let fix = provider.lastFix {
                Text("GPS fix \(fix.formatted(.relative(presentation: .named)))")
            } else {
                Text("Last known position")
            }
            if let error = provider.errorMessage {
                Text(error).foregroundStyle(.red)
            }
            Text("Calculated on-device. Estimates assume the conditions above; real UV can differ.")
                .multilineTextAlignment(.center)
                .padding(.top, 4)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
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
                 : "Waiting for a GPS fix… This works offline, it may take a moment outdoors.")
        } actions: {
            if provider.isDenied {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } else {
                Button("Retry") { provider.refresh() }
            }
        }
        .padding(.top, 80)
    }
}
