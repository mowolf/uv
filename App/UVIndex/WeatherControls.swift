import SwiftUI
import UVCore

/// V2: manual weather inputs that modify the clear-sky UV index.
struct WeatherControls: View {
    @Binding var weather: WeatherConditions
    let climatologicalOzone: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Conditions", systemImage: "cloud.sun")
                    .font(.headline)
                Spacer()
                if !weather.isClearSky {
                    Button("Clear sky") { withAnimation { weather = .clearSky } }
                        .font(.subheadline)
                }
            }

            // Cloud cover
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Cloud cover") {
                    Text("\(Int((weather.cloudCover * 100).rounded())) %").monospacedDigit()
                }
                Slider(value: $weather.cloudCover, in: 0...1, step: 0.05)
                Picker("Cloud type", selection: $weather.cloudType) {
                    Text("Thin / high").tag(CloudType.thin)
                    Text("Medium").tag(CloudType.medium)
                    Text("Thick / rain").tag(CloudType.thick)
                }
                .pickerStyle(.segmented)
                .disabled(weather.cloudCover == 0)
            }

            // Haze
            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("Haze / smoke") {
                    Text(hazeLabel)
                }
                Slider(value: $weather.aerosolOpticalDepth, in: 0...1.5, step: 0.05)
            }

            // Surface
            VStack(alignment: .leading, spacing: 6) {
                Text("Surroundings")
                Picker("Surroundings", selection: $weather.surface) {
                    Text("Grass").tag(SurfaceType.grass)
                    Text("Water").tag(SurfaceType.water)
                    Text("Sand").tag(SurfaceType.sand)
                    Text("Snow").tag(SurfaceType.snow)
                }
                .pickerStyle(.segmented)
            }

            // Ozone
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: ozoneOverrideEnabled) {
                    VStack(alignment: .leading) {
                        Text("Custom ozone")
                        if let climatologicalOzone {
                            Text("Climatology: \(Int(climatologicalOzone)) DU")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if weather.ozoneOverride != nil {
                    LabeledContent("Total ozone") {
                        Text("\(Int(weather.ozoneOverride ?? 0)) DU").monospacedDigit()
                    }
                    Slider(value: ozoneValue, in: 150...500, step: 5)
                }
            }

            Text("Effect vs. clear sky: \(effectText)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var hazeLabel: String {
        switch weather.aerosolOpticalDepth {
        case ..<0.1: return "None"
        case ..<0.4: return "Light"
        case ..<0.8: return "Hazy"
        default: return "Heavy"
        }
    }

    private var effectText: String {
        let pct = Int(((weather.combinedFactor - 1) * 100).rounded())
        let ozoneNote = weather.ozoneOverride != nil ? " (plus ozone change)" : ""
        return (pct >= 0 ? "+\(pct) %" : "\(pct) %") + ozoneNote
    }

    private var ozoneOverrideEnabled: Binding<Bool> {
        Binding(
            get: { weather.ozoneOverride != nil },
            set: { on in weather.ozoneOverride = on ? (climatologicalOzone ?? 300).rounded() : nil }
        )
    }

    private var ozoneValue: Binding<Double> {
        Binding(
            get: { weather.ozoneOverride ?? climatologicalOzone ?? 300 },
            set: { weather.ozoneOverride = $0 }
        )
    }
}
