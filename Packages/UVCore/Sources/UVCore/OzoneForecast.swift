import Foundation

/// Where the ozone value used for a UV estimate came from.
public enum OzoneOrigin: String, Sendable, Codable {
    /// User-entered value (`WeatherConditions.ozoneOverride`).
    case manual
    /// Downloaded satellite-based forecast (cached, see `OzoneForecast`).
    case forecast
    /// Built-in monthly climatology (`OzoneClimatology`), always available offline.
    case climatology
}

/// A downloaded total-ozone forecast for one place (a few days of daily values), kept on the device
/// so it keeps improving estimates while offline.
///
/// Lookup:
/// * inside the forecast period → linear interpolation between the daily values;
/// * outside it → climatology + the deviation ("anomaly") seen at the nearest forecast day,
///   fading out with an e-folding time of 3 days (ozone anomalies persist for a few days);
/// * more than `maxAnomalyAge` away or further than `maxDistanceKm` from the forecast point →
///   not used (pure climatology).
public struct OzoneForecast: Codable, Sendable, Equatable {
    public struct Point: Codable, Sendable, Equatable {
        /// Valid time (local solar noon of the forecast day).
        public var date: Date
        /// Total column ozone in Dobson Units.
        public var ozone: Double

        public init(date: Date, ozone: Double) {
            self.date = date
            self.ozone = ozone
        }
    }

    public var latitude: Double
    public var longitude: Double
    public var fetchedAt: Date
    public var source: String
    /// Sorted by date.
    public var points: [Point]

    public static let maxDistanceKm = 100.0
    public static let anomalyDecay: TimeInterval = 3 * 86_400
    public static let maxAnomalyAge: TimeInterval = 10 * 86_400

    public init(latitude: Double, longitude: Double, fetchedAt: Date, source: String, points: [Point]) {
        self.latitude = latitude
        self.longitude = longitude
        self.fetchedAt = fetchedAt
        self.source = source
        self.points = points.sorted { $0.date < $1.date }
    }

    /// Whether this forecast should be re-downloaded for `location` at `now`.
    public func needsRefresh(for location: GeoLocation, now: Date = .now, maxAge: TimeInterval = 12 * 3600) -> Bool {
        now.timeIntervalSince(fetchedAt) > maxAge || distanceKm(to: location) > 50 || points.isEmpty
    }

    public func distanceKm(to location: GeoLocation) -> Double {
        let r = 6371.0
        let dLat = (location.latitude - latitude).radians
        let dLon = (location.longitude - longitude).radians
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(latitude.radians) * cos(location.latitude.radians) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(a)))
    }

    /// Ozone (DU) for `location` at `date`, or nil when the forecast doesn't apply.
    public func ozone(at date: Date, location: GeoLocation) -> Double? {
        guard let first = points.first, let last = points.last,
              distanceKm(to: location) <= Self.maxDistanceKm else { return nil }

        if date >= first.date, date <= last.date {
            guard let i = points.firstIndex(where: { $0.date >= date }) else { return last.ozone }
            if i == 0 { return first.ozone }
            let a = points[i - 1], b = points[i]
            let t = date.timeIntervalSince(a.date) / b.date.timeIntervalSince(a.date)
            return a.ozone + (b.ozone - a.ozone) * t
        }

        // Outside the forecast window: decay the anomaly of the nearest forecast day.
        let edge = date < first.date ? first : last
        let age = abs(date.timeIntervalSince(edge.date))
        guard age <= Self.maxAnomalyAge else { return nil }
        let clim = { (d: Date) in
            OzoneClimatology.totalOzone(latitude: location.latitude, longitude: location.longitude, date: d)
        }
        let anomaly = edge.ozone - clim(edge.date)
        return clim(date) + anomaly * exp(-age / Self.anomalyDecay)
    }
}

// MARK: - TEMIS parser

/// Parses the KNMI/TEMIS "UV index and ozone at a location" page
/// (`https://www.temis.nl/uvradiation/nrt/uvindex.php?lon=…&lat=…`): a table with today + 5 days of
/// clear-sky UV index and total ozone at local solar noon, from assimilated satellite data.
public enum TEMISOzone {
    public static let source = "KNMI/TEMIS"

    /// The TEMIS near-real-time product (GOME-2C assimilation) reads a stable +1.3 % (±0.3 %, all
    /// months, all latitudes) above the MSR-2 reanalysis that the built-in climatology is built from
    /// (compared for 2025, see Validation/RESULTS.md). Parsed values are divided by this factor so the
    /// forecast and the climatology share one reference and blend without a jump.
    public static let msr2Harmonization = 1.013

    /// Coordinates are snapped to a 0.25° grid (≈ 28 km) before they leave the device: total ozone
    /// varies on scales of hundreds of km, so this costs no accuracy and only shares an approximate area.
    public static let requestGrid = 0.25

    public static func url(for location: GeoLocation) -> URL {
        let lat = coarse(location.latitude)
        let lon = coarse(location.longitude)
        return URL(string: String(format: "https://www.temis.nl/uvradiation/nrt/uvindex.php?lon=%.2f&lat=%.2f", lon, lat))!
    }

    static func coarse(_ degrees: Double) -> Double {
        let snapped = (degrees / requestGrid).rounded() * requestGrid
        return snapped == 0 ? 0 : snapped // avoid "-0.00"
    }

    /// Returns nil when the page doesn't contain the expected table (layout change, error page).
    public static func parse(html: String, location: GeoLocation, fetchedAt: Date = .now) -> OzoneForecast? {
        let text = html.replacingOccurrences(of: "&nbsp;", with: " ")
        // Rows look like: <td ...> 1 Nov 2026 </td> <td ...> 8.3 </td> <td ...> 244.3 DU </td>
        let pattern = #"(\d{1,2}\s+[A-Za-z]{3}\s+\d{4})\s*</td>\s*<td[^>]*>\s*[\d.]+\s*</td>\s*<td[^>]*>\s*([\d.]+)\s*DU"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "d MMM yyyy"

        var points: [OzoneForecast.Point] = []
        let ns = text as NSString
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let dayString = ns.substring(with: m.range(at: 1)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard let day = formatter.date(from: dayString),
                  let ozone = Double(ns.substring(with: m.range(at: 2))),
                  (100...700).contains(ozone) else { continue }
            // Values are for local solar noon: 12:00 UTC shifted by longitude.
            let solarNoon = day.addingTimeInterval(12 * 3600 - location.longitude / 15 * 3600)
            points.append(.init(date: solarNoon, ozone: ozone / msr2Harmonization))
        }
        guard !points.isEmpty else { return nil }
        return OzoneForecast(latitude: location.latitude, longitude: location.longitude,
                             fetchedAt: fetchedAt, source: source, points: points)
    }
}
