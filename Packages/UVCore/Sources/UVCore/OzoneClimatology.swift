import Foundation

/// Offline total-column-ozone climatology (Dobson Units), zonally averaged.
///
/// Approximate monthly means per 20° latitude band, built from satellite climatologies
/// (TOMS/OMI era). Typical error vs. the real daily value is ±10–15 %, which maps to roughly
/// ±12–18 % in UV index. Users can override it (see `WeatherConditions.ozoneOverride`).
public enum OzoneClimatology {

    /// Latitude band centres (degrees, south → north).
    static let latitudes: [Double] = [-80, -60, -40, -20, 0, 20, 40, 60, 80]

    /// Monthly means (Jan…Dec) for each latitude band in `latitudes`.
    static let table: [[Double]] = [
        /* 80S */ [285, 275, 270, 265, 260, 255, 245, 230, 190, 180, 230, 275], // Antarctic ozone hole Sep–Nov
        /* 60S */ [300, 290, 285, 285, 295, 305, 315, 320, 310, 305, 320, 310],
        /* 40S */ [290, 285, 285, 290, 300, 315, 330, 340, 345, 335, 315, 300],
        /* 20S */ [255, 255, 255, 255, 260, 265, 270, 275, 280, 275, 265, 260],
        /*  0  */ [255, 255, 260, 265, 265, 265, 265, 265, 265, 260, 255, 255],
        /* 20N */ [265, 275, 285, 290, 290, 285, 280, 275, 270, 265, 260, 260],
        /* 40N */ [330, 355, 370, 370, 350, 330, 315, 305, 295, 290, 300, 315],
        /* 60N */ [360, 390, 410, 410, 380, 350, 330, 315, 300, 295, 310, 335],
        /* 80N */ [380, 420, 440, 430, 390, 350, 320, 300, 285, 285, 310, 350],
    ]

    /// Climatological total ozone (DU) for a latitude and date, bilinearly interpolated in
    /// latitude and time of year (month values are treated as mid-month and wrap around).
    public static func totalOzone(latitude: Double, date: Date, calendar: Calendar = .utc) -> Double {
        let dayOfYear = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
        // Fractional month index where 0.0 == mid-January.
        var monthPos = (dayOfYear - 15.5) / (365.25 / 12)
        monthPos = monthPos.truncatingRemainder(dividingBy: 12)
        if monthPos < 0 { monthPos += 12 }
        let m0 = Int(monthPos) % 12
        let m1 = (m0 + 1) % 12
        let mt = monthPos - floor(monthPos)

        let lat = min(max(latitude, latitudes.first!), latitudes.last!)
        var i0 = latitudes.count - 2
        for i in 0..<(latitudes.count - 1) where lat <= latitudes[i + 1] {
            i0 = i
            break
        }
        let i1 = i0 + 1
        let lt = (lat - latitudes[i0]) / (latitudes[i1] - latitudes[i0])

        func value(_ i: Int) -> Double { table[i][m0] * (1 - mt) + table[i][m1] * mt }
        return value(i0) * (1 - lt) + value(i1) * lt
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
