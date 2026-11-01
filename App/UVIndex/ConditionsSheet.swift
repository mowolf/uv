import SwiftUI
import UVCore

/// V2: manual weather inputs that modify the clear-sky UV index.
/// Presented as a sheet (Liquid Glass background at the medium detent) so the
/// effect on the peak value is visible while dragging the sliders.
struct ConditionsSheet: View {
    @Environment(ForecastStore.self) private var store
    @Environment(\.dismiss) private var dismiss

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

                Section("Clouds") {
                    SliderRow(title: "Cover", value: $store.weather.cloudCover, range: 0...1, step: 0.05,
                              label: "\(Int((store.weather.cloudCover * 100).rounded())) %")
                    Picker("Type", selection: $store.weather.cloudType) {
                        Text("Thin").tag(CloudType.thin)
                        Text("Medium").tag(CloudType.medium)
                        Text("Thick").tag(CloudType.thick)
                    }
                    .pickerStyle(.segmented)
                    .disabled(store.weather.cloudCover == 0)
                }

                Section("Air") {
                    SliderRow(title: "Haze / smoke", value: $store.weather.aerosolOpticalDepth, range: 0...1.5, step: 0.05,
                              label: hazeLabel)
                }

                Section("Surroundings") {
                    Picker("Surface", selection: $store.weather.surface) {
                        Text("Grass").tag(SurfaceType.grass)
                        Text("Water").tag(SurfaceType.water)
                        Text("Sand").tag(SurfaceType.sand)
                        Text("Snow").tag(SurfaceType.snow)
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    Toggle("Custom ozone", isOn: ozoneOverrideEnabled)
                    if store.weather.ozoneOverride != nil {
                        SliderRow(title: "Total ozone", value: ozoneValue, range: 150...500, step: 5,
                                  label: "\(Int(store.weather.ozoneOverride ?? 0)) DU")
                    }
                } header: {
                    Text("Ozone")
                } footer: {
                    if let auto = store.automaticOzone {
                        switch auto.origin {
                        case .forecast:
                            Text("Satellite forecast (KNMI/TEMIS): \(Int(auto.value)) DU" + (store.ozoneForecast.map { ", updated \($0.fetchedAt.formatted(.relative(presentation: .named)))" } ?? ""))
                        default:
                            Text("Built-in climatology for this place and month: \(Int(auto.value)) DU. A satellite forecast is downloaded automatically when online.")
                        }
                    }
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

    private var hazeLabel: String {
        switch store.weather.aerosolOpticalDepth {
        case ..<0.1: return "None"
        case ..<0.4: return "Light"
        case ..<0.8: return "Hazy"
        default: return "Heavy"
        }
    }

    private var effectText: String {
        guard let f = store.forecast, f.peak.clearSkyUVIndex > 0 else { return "–" }
        let pct = Int(((f.peak.uvIndex / f.peak.clearSkyUVIndex) - 1) * 100)
        return pct >= 0 ? "+\(pct) %" : "\(pct) %"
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

private struct SliderRow: View {
    let title: String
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
