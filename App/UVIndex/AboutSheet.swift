import SwiftUI

/// How the estimate is made, its limits, privacy and data sources.
struct AboutSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// Hosted privacy policy (also required in App Store Connect). Shown as a link once set;
    /// the text in PRIVACY.md is ready to publish.
    static let privacyPolicyURL: URL? = nil

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 8) {
                        Image(systemName: "sun.max.fill")
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 48))
                        Text("UV Index").font(.title2.weight(.semibold))
                        Text("Version \(version)").font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }

                Section {
                    Label {
                        Text("UV values are estimates to help you plan, not measurements and not medical advice. Real UV can be higher than shown, for example under broken clouds, near snow, water or sand, and at altitude. When in doubt, protect your skin and eyes. Ask a doctor about skin type, medication or sun sensitivity.")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                } header: {
                    Text("Important")
                }

                Section("How it works") {
                    Text("The app calculates the sun's position from the time and your position, then the UV index from the sun's angle, the ozone layer, altitude and the conditions you set. Everything is calculated on your iPhone and works offline.")
                    Text("By default it assumes a clear sky. Set clouds, haze and surroundings under Conditions; they apply to the chosen day only.")
                    Text("UV 3 or higher: sun protection recommended (WHO).")
                }

                Section {
                    Text("No account, no ads, no analytics, no tracking.")
                    Text("Your exact position is only used on your iPhone. When online, an approximate area (rounded to about 25 km) is sent to KNMI/TEMIS to download the ozone forecast, and Apple's geocoding service is asked for the name of the nearest town.")
                    if let url = Self.privacyPolicyURL {
                        Link("Privacy Policy", destination: url)
                    }
                } header: {
                    Text("Privacy")
                }

                Section("Data sources") {
                    Link(destination: URL(string: "https://www.temis.nl/uvradiation/")!) {
                        SourceRow(title: "Ozone forecast", detail: "KNMI / ESA TEMIS")
                    }
                    SourceRow(title: "Ozone climatology", detail: "KNMI Multi-Sensor Reanalysis (MSR-2)")
                    SourceRow(title: "Sun position", detail: "NOAA solar calculator (Meeus)")
                    SourceRow(title: "UV model", detail: "Madronich (2007), calibrated with ARPANSA measurements")
                    SourceRow(title: "City list", detail: "GeoNames (CC BY 4.0)")
                }
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(short) (\(build))"
    }
}

private struct SourceRow: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(Color.primary)
            Text(detail).font(.caption).foregroundStyle(Color.secondary)
        }
    }
}
