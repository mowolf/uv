import SwiftUI
import UVCore

// MARK: - Presets

/// Simple sky choices that map onto the cloud model; the sliders live under "Advanced".
enum SkyPreset: CaseIterable, Identifiable {
    case sunny, partlyCloudy, overcast, rain

    var id: Self { self }

    var title: String {
        switch self {
        case .sunny: return String(localized: "Sunny")
        case .partlyCloudy: return String(localized: "Partly cloudy")
        case .overcast: return String(localized: "Overcast")
        case .rain: return String(localized: "Rain")
        }
    }

    var symbol: String {
        switch self {
        case .sunny: return "sun.max.fill"
        case .partlyCloudy: return "cloud.sun.fill"
        case .overcast: return "cloud.fill"
        case .rain: return "cloud.rain.fill"
        }
    }

    var cloudCover: Double {
        switch self {
        case .sunny: return 0
        case .partlyCloudy: return 0.5
        case .overcast, .rain: return 1
        }
    }

    var cloudType: CloudType {
        switch self {
        case .sunny, .partlyCloudy, .overcast: return .medium
        case .rain: return .thick
        }
    }

    func apply(to weather: inout WeatherConditions) {
        weather.cloudCover = cloudCover
        weather.cloudType = cloudType
    }

    /// The preset matching the current cloud inputs, nil for custom slider values.
    static func matching(_ weather: WeatherConditions) -> SkyPreset? {
        if weather.cloudCover == 0 { return .sunny }
        return allCases.first { $0 != .sunny && abs($0.cloudCover - weather.cloudCover) < 0.001 && $0.cloudType == weather.cloudType }
    }
}

extension WeatherConditions {
    /// Short description of what the forecast assumes, e.g. "Overcast · on snow".
    var summary: String {
        if isClearSky { return String(localized: "Clear sky") }
        var parts: [String] = []
        if let preset = SkyPreset.matching(self) {
            parts.append(preset.title)
        } else {
            parts.append(String(localized: "\(cloudCover.percent) clouds"))
        }
        if aerosolOpticalDepth >= 0.1 { parts.append(String(localized: "hazy")) }
        switch surface {
        case .grass: break
        case .water: parts.append(String(localized: "near water"))
        case .sand: parts.append(String(localized: "on sand"))
        case .snow: parts.append(String(localized: "on snow"))
        }
        if ozoneOverride != nil { parts.append(String(localized: "custom ozone")) }
        return parts.joined(separator: " · ")
    }

    var symbol: String {
        SkyPreset.matching(self)?.symbol ?? "cloud.sun.fill"
    }
}

// MARK: - Sheet

/// Weather inputs that modify the clear-sky UV index, for the selected day.
/// Presented as a sheet (Liquid Glass background at the medium detent) so the
/// effect on the peak value is visible while changing them.
struct ConditionsSheet: View {
    @Environment(ForecastStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var showAdvanced = false

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            Form {
                if let forecast = store.forecast {
                    Section {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Peak UV").font(.caption).foregroundStyle(.secondary)
                                Text(forecast.peak.uvIndex.uvFormatted)
                                    .font(.title.weight(.semibold))
                                    .monospacedDigit()
                                    .contentTransition(.numericText(value: forecast.peak.uvIndex))
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("Clear sky").font(.caption).foregroundStyle(.secondary)
                                Text(forecast.peak.clearSkyUVIndex.uvFormatted)
                                    .font(.title3)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .animation(.snappy, value: forecast.peak.uvIndex)
                    } footer: {
                        Text("Effect of these conditions: \(effectText)")
                    }
                }

                Section {
                    PresetPicker(weather: $store.weather)
                        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                } header: {
                    Text("Sky")
                } footer: {
                    if SkyPreset.matching(store.weather) == nil {
                        Text("Custom cloud cover, set under Advanced.")
                    }
                }

                Section {
                    Picker("Surroundings", selection: $store.weather.surface) {
                        Text("Grass").tag(SurfaceType.grass)
                        Text("Water").tag(SurfaceType.water)
                        Text("Sand").tag(SurfaceType.sand)
                        Text("Snow").tag(SurfaceType.snow)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Surroundings")
                } footer: {
                    Text("Snow, sand and water reflect UV and raise your exposure.")
                }

                Section {
                    DisclosureGroup("Advanced", isExpanded: $showAdvanced) {
                        SliderRow(title: "Cloud cover", value: $store.weather.cloudCover, range: 0...1, step: 0.05,
                                  label: store.weather.cloudCover.percent)
                        Picker("Cloud type", selection: $store.weather.cloudType) {
                            Text("Thin").tag(CloudType.thin)
                            Text("Medium").tag(CloudType.medium)
                            Text("Thick").tag(CloudType.thick)
                        }
                        .pickerStyle(.segmented)
                        .disabled(store.weather.cloudCover == 0)

                        SliderRow(title: "Haze / smoke", value: $store.weather.aerosolOpticalDepth, range: 0...1.5, step: 0.05,
                                  label: hazeLabel)

                        Toggle("Custom ozone", isOn: ozoneOverrideEnabled)
                        if store.weather.ozoneOverride != nil {
                            SliderRow(title: "Total ozone", value: ozoneValue, range: 150...500, step: 5,
                                      label: "\(Int(store.weather.ozoneOverride ?? 0)) DU")
                        }
                        if let auto = store.automaticOzone {
                            Text(ozoneSourceText(auto))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        if let forecast = store.forecast {
                            LabeledContent("Daily UV dose", value: "\(forecast.dailyDoseSED.uvFormatted) SED")
                                .monospacedDigit()
                        }
                    }
                } footer: {
                    Text(dayNote)
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Conditions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") { withAnimation { store.weather = .clearSky } }
                        .disabled(store.weather.isClearSky)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) { dismiss() }
                }
            }
        }
    }

    private var dayNote: String {
        store.isToday
            ? String(localized: "These conditions apply to today and are reset at midnight.")
            : String(localized: "These conditions apply to \(store.selectedDay.formatted(.dateTime.weekday(.wide).day().month())) only.")
    }

    private var hazeLabel: String {
        switch store.weather.aerosolOpticalDepth {
        case ..<0.1: return String(localized: "None")
        case ..<0.4: return String(localized: "Light")
        case ..<0.8: return String(localized: "Hazy")
        default: return String(localized: "Heavy")
        }
    }

    private var effectText: String {
        guard let f = store.forecast, f.peak.clearSkyUVIndex > 0 else { return "–" }
        let change = f.peak.uvIndex / f.peak.clearSkyUVIndex - 1
        return change.formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false)))
    }

    private func ozoneSourceText(_ auto: (value: Double, origin: OzoneOrigin)) -> String {
        switch auto.origin {
        case .forecast:
            let value = Int(auto.value)
            guard let fetched = store.ozoneForecast?.fetchedAt else {
                return String(localized: "Ozone from the KNMI/TEMIS satellite forecast: \(value) DU.")
            }
            let updated = fetched.formatted(.relative(presentation: .named))
            return String(localized: "Ozone from the KNMI/TEMIS satellite forecast: \(value) DU, updated \(updated).")
        default:
            return String(localized: "Ozone from the built-in climatology for this place and month: \(Int(auto.value)) DU. A satellite forecast is downloaded automatically when online.")
        }
    }

    private var ozoneOverrideEnabled: Binding<Bool> {
        Binding(
            get: { store.weather.ozoneOverride != nil },
            set: { on in store.weather.ozoneOverride = on ? (store.automaticOzone?.value ?? 300).rounded() : nil }
        )
    }

    private var ozoneValue: Binding<Double> {
        Binding(
            get: { store.weather.ozoneOverride ?? store.automaticOzone?.value ?? 300 },
            set: { store.weather.ozoneOverride = $0 }
        )
    }
}

private struct PresetPicker: View {
    @Binding var weather: WeatherConditions

    var body: some View {
        let selected = SkyPreset.matching(weather)
        HStack(spacing: 8) {
            ForEach(SkyPreset.allCases) { preset in
                Button {
                    withAnimation(.snappy) { preset.apply(to: &weather) }
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: preset.symbol)
                            .symbolRenderingMode(.multicolor)
                            .font(.title2)
                        Text(preset.title)
                            .font(.caption.weight(.medium))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity, minHeight: 64)
                    .padding(.vertical, 6)
                    .background(selected == preset ? Color.accentColor.opacity(0.18) : Color.clear,
                                in: .rect(cornerRadius: 14))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(selected == preset ? Color.accentColor : Color.secondary.opacity(0.25),
                                          lineWidth: selected == preset ? 2 : 1)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected == preset ? .isSelected : [])
            }
        }
    }
}

private struct SliderRow: View {
    let title: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) {
                Text(label).monospacedDigit()
            }
            Slider(value: $value, in: range, step: step)
        }
    }
}
