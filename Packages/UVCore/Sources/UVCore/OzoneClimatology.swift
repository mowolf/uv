import Foundation

/// Offline total-column-ozone climatology (Dobson Units) by latitude, longitude and month.
///
/// 2.5° grid of KNMI/TEMIS MSR-2 monthly means (2011–2025), embedded in the binary (126 KB), so it
/// captures regional features a zonal mean misses: the Tibetan/Himalayan ozone low, the Antarctic
/// ozone hole, the northern spring maximum over Siberia/Canada. Bilinear in space, linear in time
/// (month values are mid-month and wrap around the year). Typical day-to-day deviation from the
/// real column is ±5–10 %. Users can override it (see `WeatherConditions.ozoneOverride`).
public enum OzoneClimatology {

    private static let grid: [UInt8] = {
        guard let data = Data(base64Encoded: OzoneGrid.base64, options: .ignoreUnknownCharacters),
              data.count == 12 * OzoneGrid.latCount * OzoneGrid.lonCount else {
            assertionFailure("corrupt ozone grid")
            return []
        }
        return Array(data)
    }()

    /// Climatological total ozone (DU) for a position and date.
    public static func totalOzone(latitude: Double, longitude: Double, date: Date, calendar: Calendar = .utc) -> Double {
        guard !grid.isEmpty else { return 300 }
        let dayOfYear = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
        var monthPos = (dayOfYear - 15.5) / (365.25 / 12) // 0.0 == mid-January
        monthPos = monthPos.truncatingRemainder(dividingBy: 12)
        if monthPos < 0 { monthPos += 12 }
        let m0 = Int(monthPos) % 12
        let m1 = (m0 + 1) % 12
        let mt = monthPos - floor(monthPos)

        let y = (min(max(latitude, -90), 90) + 90) / OzoneGrid.step
        let j0 = min(Int(y), OzoneGrid.latCount - 2)
        let ty = y - Double(j0)
        var x = (longitude + 180) / OzoneGrid.step
        x = x.truncatingRemainder(dividingBy: Double(OzoneGrid.lonCount))
        if x < 0 { x += Double(OzoneGrid.lonCount) }
        let k0 = Int(x) % OzoneGrid.lonCount
        let k1 = (k0 + 1) % OzoneGrid.lonCount
        let tx = x - floor(x)

        func value(_ m: Int, _ j: Int, _ k: Int) -> Double {
            100 + 2 * Double(grid[(m * OzoneGrid.latCount + j) * OzoneGrid.lonCount + k])
        }
        func spatial(_ m: Int) -> Double {
            let a = value(m, j0, k0) * (1 - tx) + value(m, j0, k1) * tx
            let b = value(m, j0 + 1, k0) * (1 - tx) + value(m, j0 + 1, k1) * tx
            return a * (1 - ty) + b * ty
        }
        return spatial(m0) * (1 - mt) + spatial(m1) * mt
    }
}

public extension Calendar {
    /// Gregorian calendar in UTC.
    static var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
}
