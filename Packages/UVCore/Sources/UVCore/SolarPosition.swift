import Foundation

/// A point on Earth. Latitude/longitude in degrees (north/east positive), altitude in metres above sea level.
public struct GeoLocation: Equatable, Hashable, Sendable, Codable {
    public var latitude: Double
    public var longitude: Double
    public var altitude: Double

    public init(latitude: Double, longitude: Double, altitude: Double = 0) {
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }
}

/// Position of the sun as seen from a location at a given instant.
public struct SolarPosition: Equatable, Sendable {
    /// Geometric solar zenith angle in degrees (0 = sun overhead, 90 = horizon). No refraction applied.
    public let zenith: Double
    /// Solar azimuth in degrees clockwise from north.
    public let azimuth: Double
    /// Apparent elevation above the horizon in degrees, including atmospheric refraction.
    public let apparentElevation: Double
    /// Solar declination in degrees.
    public let declination: Double
    /// Equation of time in minutes.
    public let equationOfTime: Double
    /// Earth–sun distance in astronomical units.
    public let earthSunDistance: Double

    /// Geometric elevation above the horizon in degrees.
    public var elevation: Double { 90 - zenith }
    /// Cosine of the geometric zenith angle (clamped to ≥ 0).
    public var cosZenith: Double { max(0, cos(zenith.radians)) }
}

/// Solar position calculator based on the NOAA solar calculator (Jean Meeus, "Astronomical Algorithms").
/// Accuracy is better than ~0.01° in zenith for dates between 1900 and 2100 – far more than needed for UV.
public enum SolarCalculator {

    public static func position(at date: Date, location: GeoLocation) -> SolarPosition {
        let jd = julianDay(date)
        let t = (jd - 2_451_545.0) / 36_525.0 // Julian centuries since J2000.0

        // Geometric mean longitude & anomaly of the sun (degrees)
        let l0 = normalize(280.46646 + t * (36_000.76983 + t * 0.0003032))
        let m = 357.52911 + t * (35_999.05029 - 0.0001537 * t)
        let e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)

        // Equation of centre
        let mRad = m.radians
        let c = sin(mRad) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin(2 * mRad) * (0.019993 - 0.000101 * t)
            + sin(3 * mRad) * 0.000289

        let trueLongitude = l0 + c
        let trueAnomaly = m + c
        let radiusVector = (1.000001018 * (1 - e * e)) / (1 + e * cos(trueAnomaly.radians))

        let omega = 125.04 - 1934.136 * t
        let apparentLongitude = trueLongitude - 0.00569 - 0.00478 * sin(omega.radians)

        let meanObliquity = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliquity = meanObliquity + 0.00256 * cos(omega.radians)

        let declination = asin(sin(obliquity.radians) * sin(apparentLongitude.radians)).degrees

        // Equation of time (minutes)
        let y = pow(tan(obliquity.radians / 2), 2)
        let l0Rad = l0.radians
        let eqTime = 4 * (y * sin(2 * l0Rad)
            - 2 * e * sin(mRad)
            + 4 * e * y * sin(mRad) * cos(2 * l0Rad)
            - 0.5 * y * y * sin(4 * l0Rad)
            - 1.25 * e * e * sin(2 * mRad)).degrees

        // True solar time & hour angle
        let utcMinutes = (jd + 0.5).truncatingRemainder(dividingBy: 1) * 1440
        var trueSolarTime = (utcMinutes + eqTime + 4 * location.longitude).truncatingRemainder(dividingBy: 1440)
        if trueSolarTime < 0 { trueSolarTime += 1440 }
        let hourAngle = trueSolarTime / 4 - 180

        let lat = location.latitude.radians
        let decl = declination.radians
        let ha = hourAngle.radians

        let cosZenith = min(1, max(-1, sin(lat) * sin(decl) + cos(lat) * cos(decl) * cos(ha)))
        let zenith = acos(cosZenith).degrees

        // Azimuth (clockwise from north)
        let sinZenith = sin(zenith.radians)
        var azimuth: Double
        if abs(cos(lat) * sinZenith) > 1e-9 {
            let cosAz = min(1, max(-1, (sin(lat) * cosZenith - sin(decl)) / (cos(lat) * sinZenith)))
            let az = acos(cosAz).degrees
            azimuth = hourAngle > 0 ? normalize(az + 180) : normalize(540 - az)
        } else {
            azimuth = location.latitude > 0 ? 180 : 0
        }

        let elevation = 90 - zenith
        let apparentElevation = elevation + refraction(elevation: elevation)

        return SolarPosition(
            zenith: zenith,
            azimuth: azimuth,
            apparentElevation: apparentElevation,
            declination: declination,
            equationOfTime: eqTime,
            earthSunDistance: radiusVector
        )
    }

    /// Julian day for a `Date` (UTC based).
    public static func julianDay(_ date: Date) -> Double {
        date.timeIntervalSince1970 / 86_400.0 + 2_440_587.5
    }

    /// Approximate atmospheric refraction in degrees (NOAA formulation).
    static func refraction(elevation h: Double) -> Double {
        if h > 85 { return 0 }
        let tanH = tan(h.radians)
        let arcSeconds: Double
        if h > 5 {
            arcSeconds = 58.1 / tanH - 0.07 / pow(tanH, 3) + 0.000086 / pow(tanH, 5)
        } else if h > -0.575 {
            arcSeconds = 1735 + h * (-518.2 + h * (103.4 + h * (-12.79 + h * 0.711)))
        } else {
            arcSeconds = -20.772 / tanH
        }
        return arcSeconds / 3600
    }

    private static func normalize(_ degrees: Double) -> Double {
        let r = degrees.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }
}

extension Double {
    var radians: Double { self * .pi / 180 }
    var degrees: Double { self * 180 / .pi }
}
