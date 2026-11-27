import CoreLocation
import Foundation
import UVCore

/// A manually chosen place (used instead of GPS, e.g. when location access is off).
struct Place: Codable, Hashable, Identifiable {
    var name: String
    /// Country or region, shown under the name.
    var detail: String?
    var location: GeoLocation

    var id: String { "\(name)|\(location.latitude)|\(location.longitude)" }
}

/// Built-in list of ~500 cities worldwide (GeoNames, with elevation), so a place can be chosen offline.
enum CityCatalog {
    static let all: [Place] = load()

    /// Cities matching `query` by name or country, largest first.
    static func search(_ query: String) -> [Place] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter { $0.name.localizedStandardContains(q) || ($0.detail?.localizedStandardContains(q) ?? false) }
    }

    private static func load() -> [Place] {
        guard let url = Bundle.main.url(forResource: "cities", withExtension: "csv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        // name,country,lat,lon,elevation_m,population (no quoted fields).
        let rows: [(place: Place, population: Int)] = text.split(whereSeparator: \.isNewline).dropFirst().compactMap { line in
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 6, let lat = Double(f[2]), let lon = Double(f[3]) else { return nil }
            let country = String(f[1])
            let place = Place(name: String(f[0]),
                              detail: Locale.current.localizedString(forRegionCode: country) ?? country,
                              location: GeoLocation(latitude: lat, longitude: lon, altitude: Double(f[4]) ?? 0))
            return (place, Int(f[5]) ?? 0)
        }
        return rows.sorted { $0.population > $1.population }.map(\.place)
    }
}

/// Place-name lookups via Apple's geocoder. Needs a network connection; every caller falls back
/// gracefully (coordinates / built-in city list) when offline.
enum PlaceLookup {
    /// Name of the town at `location`. Coordinates are rounded to ~1 km before they are sent.
    static func name(for location: GeoLocation) async -> String? {
        let coarse = CLLocation(latitude: (location.latitude * 100).rounded() / 100,
                                longitude: (location.longitude * 100).rounded() / 100)
        guard let p = try? await CLGeocoder().reverseGeocodeLocation(coarse).first else { return nil }
        return p.locality ?? p.subAdministrativeArea ?? p.administrativeArea ?? p.name
    }

    /// Free-text search for any place worldwide (altitude is not available from this service).
    static func search(_ query: String) async -> [Place] {
        guard let placemarks = try? await CLGeocoder().geocodeAddressString(query) else { return [] }
        return placemarks.compactMap { p in
            guard let c = p.location?.coordinate else { return nil }
            let name = p.locality ?? p.name ?? query
            let detail = [p.administrativeArea, p.country].compactMap { $0 }.filter { $0 != name }.joined(separator: ", ")
            return Place(name: name, detail: detail.isEmpty ? nil : detail,
                         location: GeoLocation(latitude: c.latitude, longitude: c.longitude, altitude: 0))
        }
    }
}
