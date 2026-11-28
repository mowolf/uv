import Foundation

/// UV index curve for one calendar day at one location, plus derived key figures.
public struct DailyUVForecast: Sendable {
    public struct Sample: Sendable, Equatable, Identifiable {
        public let date: Date
        public let solarElevation: Double
        public let clearSkyUVIndex: Double
        public let uvIndex: Double
        public var id: Date { date }
    }

    public let location: GeoLocation
    public let weather: WeatherConditions
    public let ozoneForecast: OzoneForecast?
    public let dayStart: Date
    public let dayEnd: Date
    public let samples: [Sample]

    /// Highest point of the sun (`nil` never happens in practice, kept for symmetry).
    public let solarNoon: Date
    public let maxSolarElevation: Double
    /// `nil` during polar day / polar night.
    public let sunrise: Date?
    public let sunset: Date?
    /// Daily maximum (at solar noon, since all modifiers are time-independent).
    public let peak: UVEstimate
    /// Time spans where the UV index is ≥ 3 (sun protection recommended).
    public let protectionWindows: [DateInterval]
    /// Erythemally weighted daily dose in Standard Erythema Doses (1 SED = 100 J/m²).
    public let dailyDoseSED: Double

    /// Calculates the forecast for the calendar day containing `day`, in `calendar`'s time zone.
    public static func compute(for day: Date,
                               location: GeoLocation,
                               weather: WeatherConditions = .clearSky,
                               ozoneForecast: OzoneForecast? = nil,
                               model: ClearSkyUVModel = .init(),
                               calendar: Calendar = .current,
                               step: TimeInterval = 300) -> DailyUVForecast {
        let calc = UVCalculator(model: model, weather: weather, ozoneForecast: ozoneForecast)
        let start = calendar.startOfDay(for: day)
        // Handles 23 h / 25 h DST days.
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)

        var samples: [Sample] = []
        var t = start
        while t <= end {
            let e = calc.estimate(at: t, location: location)
            samples.append(Sample(date: t, solarElevation: e.sun.elevation,
                                  clearSkyUVIndex: e.clearSkyUVIndex, uvIndex: e.uvIndex))
            t = t.addingTimeInterval(step)
        }

        func elevation(_ d: Date) -> Double { SolarCalculator.position(at: d, location: location).elevation }

        // Solar noon: refine the highest sample with a ternary search.
        let best = samples.max(by: { $0.solarElevation < $1.solarElevation })!
        var lo = max(start, best.date.addingTimeInterval(-step))
        var hi = min(end, best.date.addingTimeInterval(step))
        for _ in 0..<40 {
            let m1 = lo.addingTimeInterval(hi.timeIntervalSince(lo) / 3)
            let m2 = hi.addingTimeInterval(-hi.timeIntervalSince(lo) / 3)
            if elevation(m1) < elevation(m2) { lo = m1 } else { hi = m2 }
        }
        let noon = lo.addingTimeInterval(hi.timeIntervalSince(lo) / 2)

        // Sunrise / sunset: apparent upper limb at horizon == geometric elevation of −0.833°.
        let horizon = -0.833
        var sunrise: Date?
        var sunset: Date?
        for (a, b) in zip(samples, samples.dropFirst()) {
            let up = a.solarElevation < horizon && b.solarElevation >= horizon
            let down = a.solarElevation >= horizon && b.solarElevation < horizon
            guard up || down else { continue }
            var l = a.date, h = b.date
            for _ in 0..<30 {
                let mid = l.addingTimeInterval(h.timeIntervalSince(l) / 2)
                if (elevation(mid) >= horizon) == up { h = mid } else { l = mid }
            }
            if up, sunrise == nil { sunrise = h }
            if down { sunset = l }
        }

        let windows = intervals(in: samples, atLeast: 2.5) // UV ≥ 3 once rounded

        // Daily dose: 1 UVI = 25 mW/m² erythemal irradiance. Trapezoidal integration.
        var joules = 0.0
        for (a, b) in zip(samples, samples.dropFirst()) {
            joules += 0.025 * (a.uvIndex + b.uvIndex) / 2 * b.date.timeIntervalSince(a.date)
        }

        return DailyUVForecast(
            location: location, weather: weather, ozoneForecast: ozoneForecast,
            dayStart: start, dayEnd: end, samples: samples,
            solarNoon: noon, maxSolarElevation: elevation(noon),
            sunrise: sunrise, sunset: sunset,
            peak: calc.estimate(at: noon, location: location),
            protectionWindows: windows,
            dailyDoseSED: joules / 100
        )
    }

    /// UV estimate for an arbitrary instant with the same location/weather.
    public func estimate(at date: Date, model: ClearSkyUVModel = .init()) -> UVEstimate {
        UVCalculator(model: model, weather: weather, ozoneForecast: ozoneForecast).estimate(at: date, location: location)
    }

    /// Time spans where the (whole-number) UV index is at least `level`, e.g. 6 for "High".
    /// Uses the same rounding as `UVRisk`: UV 6 starts at 5.5.
    public func intervals(whereUVIndexReaches level: Int) -> [DateInterval] {
        Self.intervals(in: samples, atLeast: Double(level) - 0.5)
    }

    /// UV index at `date`, linearly interpolated between samples (nil outside the day).
    public func uvIndex(at date: Date) -> Double? {
        guard let i = samples.firstIndex(where: { $0.date >= date }) else { return nil }
        if i == 0 { return samples[0].date == date ? samples[0].uvIndex : nil }
        let a = samples[i - 1], b = samples[i]
        let f = date.timeIntervalSince(a.date) / b.date.timeIntervalSince(a.date)
        return a.uvIndex + f * (b.uvIndex - a.uvIndex)
    }

    /// Spans with UV ≥ `threshold`; crossings linearly interpolated between samples.
    static func intervals(in samples: [Sample], atLeast threshold: Double) -> [DateInterval] {
        var windows: [DateInterval] = []
        var openStart: Date?
        for (i, s) in samples.enumerated() {
            let above = s.uvIndex >= threshold
            if above, openStart == nil {
                openStart = i == 0 ? s.date : interpolate(samples[i - 1], s, threshold)
            } else if !above, let os = openStart {
                windows.append(DateInterval(start: os, end: interpolate(samples[i - 1], s, threshold)))
                openStart = nil
            }
        }
        if let os = openStart, let last = samples.last { windows.append(DateInterval(start: os, end: last.date)) }
        return windows
    }

    private static func interpolate(_ a: Sample, _ b: Sample, _ value: Double) -> Date {
        let dv = b.uvIndex - a.uvIndex
        guard abs(dv) > 1e-12 else { return b.date }
        let f = (value - a.uvIndex) / dv
        return a.date.addingTimeInterval(f * b.date.timeIntervalSince(a.date))
    }
}
