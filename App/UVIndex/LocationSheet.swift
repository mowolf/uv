import SwiftUI
import UVCore

/// Choose between GPS and a manual place: built-in city list (offline), online search,
/// or coordinates typed in.
struct LocationSheet: View {
    @Environment(ForecastStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var onlineResults: [Place] = []
    @State private var onlineSearched = false
    @State private var isSearchingOnline = false

    private var provider: LocationProvider { store.locationProvider }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        provider.useCurrentLocation()
                        dismiss()
                    } label: {
                        HStack {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Current location").foregroundStyle(Color.primary)
                                    Text(gpsSubtitle).font(.caption).foregroundStyle(Color.secondary)
                                }
                            } icon: {
                                Image(systemName: "location.fill").foregroundStyle(.tint)
                            }
                            Spacer()
                            if !provider.isManual { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                    .disabled(provider.isDenied)
                    if provider.isDenied {
                        Button("Allow Location in Settings") { openSettings() }
                    }
                }

                if let manual = provider.manualPlace, query.isEmpty {
                    Section("Selected place") {
                        PlaceRow(place: manual, isSelected: true) { dismiss() }
                    }
                }

                let cities = CityCatalog.search(query)
                Section(query.isEmpty ? String(localized: "Cities") : String(localized: "Cities matching “\(query)”")) {
                    if cities.isEmpty {
                        Text("No city in the built-in list.").foregroundStyle(Color.secondary)
                    }
                    ForEach(cities) { place in
                        PlaceRow(place: place, isSelected: place == provider.manualPlace) { choose(place) }
                    }
                }

                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        Button {
                            Task { await searchOnline() }
                        } label: {
                            HStack {
                                Label {
                                    Text("Search everywhere for “\(query)”").foregroundStyle(Color.primary)
                                } icon: {
                                    Image(systemName: "magnifyingglass").foregroundStyle(.tint)
                                }
                                if isSearchingOnline { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(isSearchingOnline)
                        ForEach(onlineResults) { place in
                            PlaceRow(place: place, isSelected: place == provider.manualPlace) { choose(place) }
                        }
                        if onlineSearched && onlineResults.isEmpty && !isSearchingOnline {
                            Text("Nothing found. Online search needs an internet connection.")
                                .font(.footnote).foregroundStyle(Color.secondary)
                        }
                    } footer: {
                        Text("Online search needs an internet connection and doesn't know the altitude (sea level is assumed).")
                    }
                }

                Section {
                    NavigationLink {
                        CoordinateForm { place in choose(place) }
                    } label: {
                        Label("Enter coordinates", systemImage: "globe")
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search cities")
            .onChange(of: query) { onlineResults = []; onlineSearched = false }
            .onSubmit(of: .search) {
                if CityCatalog.search(query).isEmpty { Task { await searchOnline() } }
            }
            .navigationTitle("Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Plain trailing slot: the confirmation slot would tint the X with the accent colour.
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
    }

    private var gpsSubtitle: String {
        if provider.isDenied { return String(localized: "Location access is off") }
        if let name = provider.gpsPlaceName { return name }
        if provider.gpsLocation != nil { return String(localized: "Last known position") }
        return String(localized: "Uses GPS, works offline")
    }

    private func choose(_ place: Place) {
        provider.choose(place)
        dismiss()
    }

    private func searchOnline() async {
        let q = query
        isSearchingOnline = true
        let results = await PlaceLookup.search(q)
        isSearchingOnline = false
        guard q == query else { return }
        onlineResults = results
        onlineSearched = true
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

private struct PlaceRow: View {
    let place: Place
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name).foregroundStyle(Color.primary)
                    if let detail = place.detail {
                        Text(detail).font(.caption).foregroundStyle(Color.secondary)
                    }
                }
                Spacer()
                if isSelected { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(.rect)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Latitude / longitude / altitude typed in by hand.
private struct CoordinateForm: View {
    let onSave: (Place) -> Void

    @State private var latitude = ""
    @State private var longitude = ""
    @State private var altitude = "0"

    var body: some View {
        Form {
            Section {
                TextField("Latitude, e.g. 48.137", text: $latitude)
                    .keyboardType(.numbersAndPunctuation)
                TextField("Longitude, e.g. 11.576", text: $longitude)
                    .keyboardType(.numbersAndPunctuation)
                LabeledContent("Altitude (m)") {
                    TextField("0", text: $altitude)
                        .keyboardType(.numbersAndPunctuation)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                Text("Decimal degrees. South and west are negative. Altitude raises UV by about 7 % per 1,000 m.")
            }
            Section {
                Button("Use these coordinates") {
                    if let place { onSave(place) }
                }
                .disabled(place == nil)
            }
        }
        .autocorrectionDisabled()
        .navigationTitle("Coordinates")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var place: Place? {
        guard let lat = number(latitude), (-90...90).contains(lat),
              let lon = number(longitude), (-180...180).contains(lon) else { return nil }
        let alt = number(altitude) ?? 0
        guard (-500...9000).contains(alt) else { return nil }
        return Place(name: String(format: "%.3f°, %.3f°", lat, lon), detail: String(localized: "Custom coordinates"),
                     location: GeoLocation(latitude: lat, longitude: lon, altitude: alt))
    }

    /// Accepts both "48.1" and "48,1".
    private func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }
}
