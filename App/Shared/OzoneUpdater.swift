import Foundation
import UVCore

/// On-device cache of the last downloaded ozone forecast (app and widget each keep their own copy).
enum OzoneCache {
    private static let key = "ozoneForecast"

    static func load() -> OzoneForecast? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(OzoneForecast.self, from: $0) }
    }

    static func save(_ forecast: OzoneForecast) {
        if let data = try? JSONEncoder().encode(forecast) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

/// Opportunistic download of the KNMI/TEMIS satellite ozone forecast (today + 5 days).
/// Offline-first: any failure simply keeps the cached forecast (or the built-in climatology).
enum OzoneUpdater {
    /// Returns the best available forecast for `location`, downloading a new one only when the cached
    /// one is older than 12 h or for a place more than 50 km away.
    static func refreshIfNeeded(for location: GeoLocation, timeout: TimeInterval = 15) async -> OzoneForecast? {
        let cached = OzoneCache.load()
        if let cached, !cached.needsRefresh(for: location) { return cached }

        var request = URLRequest(url: TEMISOzone.url(for: location), timeoutInterval: timeout)
        request.setValue("UVIndex-iOS/1.0 (offline UV calculator; ozone refresh ≤ 2×/day)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
                  let fresh = TEMISOzone.parse(html: html, location: location) else { return cached }
            OzoneCache.save(fresh)
            return fresh
        } catch {
            return cached
        }
    }
}

extension UVEstimate {
    /// Short label for where the ozone value came from.
    var ozoneSourceLabel: String {
        switch ozoneOrigin {
        case .forecast: return "satellite"
        case .climatology: return "climatology"
        case .manual: return "manual"
        }
    }
}
