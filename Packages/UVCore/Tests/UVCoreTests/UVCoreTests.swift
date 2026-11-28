import XCTest
@testable import UVCore

final class SolarPositionTests: XCTestCase {
    let london = GeoLocation(latitude: 51.5074, longitude: -0.1278, altitude: 11)

    func testDeclinationAtSolstice() {
        let solstice = utc(2024, 6, 20, 20, 51)
        let sun = SolarCalculator.position(at: solstice, location: london)
        XCTAssertEqual(sun.declination, 23.44, accuracy: 0.02)
    }

    func testDeclinationAtEquinox() {
        let equinox = utc(2024, 3, 20, 3, 6)
        let sun = SolarCalculator.position(at: equinox, location: london)
        XCTAssertEqual(sun.declination, 0, accuracy: 0.02)
    }

    func testLondonSummerSolsticeDay() {
        let f = DailyUVForecast.compute(for: utc(2024, 6, 21, 12), location: london, calendar: .utc)
        // Reference (NOAA / timeanddate): sunrise 03:43, solar noon 12:02, sunset 20:21 UTC.
        assertTime(f.sunrise, utc(2024, 6, 21, 3, 43), tolerance: 120)
        assertTime(f.solarNoon, utc(2024, 6, 21, 12, 2), tolerance: 90)
        assertTime(f.sunset, utc(2024, 6, 21, 20, 21), tolerance: 120)
        XCTAssertEqual(f.maxSolarElevation, 90 - 51.5074 + 23.44, accuracy: 0.05)
    }

    func testAzimuthAtSolarNoonIsSouthInNorthernHemisphere() {
        let f = DailyUVForecast.compute(for: utc(2024, 6, 21, 12), location: london, calendar: .utc)
        let sun = SolarCalculator.position(at: f.solarNoon, location: london)
        XCTAssertEqual(sun.azimuth, 180, accuracy: 0.5)
    }

    func testPolarDayHasNoSunriseOrSunset() {
        let tromso = GeoLocation(latitude: 69.65, longitude: 18.96)
        let f = DailyUVForecast.compute(for: utc(2024, 6, 21, 12), location: tromso, calendar: .utc)
        XCTAssertNil(f.sunrise)
        XCTAssertNil(f.sunset)
        XCTAssertGreaterThan(f.samples.map(\.solarElevation).min()!, 0)
    }

    func testPolarNightHasZeroUV() {
        let tromso = GeoLocation(latitude: 69.65, longitude: 18.96)
        let f = DailyUVForecast.compute(for: utc(2024, 12, 21, 12), location: tromso, calendar: .utc)
        XCTAssertEqual(f.samples.map(\.uvIndex).max()!, 0)
        XCTAssertTrue(f.protectionWindows.isEmpty)
    }
}

final class UVModelTests: XCTestCase {
    func testMadronichReferencePoint() {
        // Sun overhead, 300 DU, sea level, 1 AU → scale × sea-level aerosol transmission.
        let model = ClearSkyUVModel()
        XCTAssertEqual(model.uvIndex(cosZenith: 1, ozone: 300, altitudeMeters: 0),
                       model.scale * (1 - model.aerosolAttenuationSeaLevel), accuracy: 1e-9)
        // Aerosol-free: the original Madronich (2007) value.
        var raw = ClearSkyUVModel(); raw.aerosolAttenuationSeaLevel = 0
        XCTAssertEqual(raw.uvIndex(cosZenith: 1, ozone: 300, altitudeMeters: 0), 12.5, accuracy: 1e-9)
    }

    func testSunBelowHorizonGivesZero() {
        XCTAssertEqual(ClearSkyUVModel().uvIndex(cosZenith: 0, ozone: 300, altitudeMeters: 0), 0)
    }

    func testEquatorEquinoxPeakIsExtreme() {
        let f = DailyUVForecast.compute(for: utc(2024, 3, 20, 12),
                                        location: GeoLocation(latitude: 0, longitude: 0), calendar: .utc)
        XCTAssertEqual(f.peak.clearSkyUVIndex, 11.9, accuracy: 0.5) // calibrated; cf. Darwin cloud-free noon ≈ 12–14
        XCTAssertEqual(f.peak.risk, .extreme)
    }

    func testMidLatitudeSummerAndWinter() {
        let munich = GeoLocation(latitude: 48.14, longitude: 11.58, altitude: 520)
        let summer = DailyUVForecast.compute(for: utc(2024, 6, 21, 12), location: munich, calendar: .utc)
        let winter = DailyUVForecast.compute(for: utc(2024, 12, 21, 12), location: munich, calendar: .utc)
        // Clear-sky noon UVI in southern Germany: ~7–8 in June, < 1 in December.
        XCTAssertEqual(summer.peak.uvIndex, 7.4, accuracy: 0.6)
        XCTAssertLessThan(winter.peak.uvIndex, 1.0)
        XCTAssertFalse(summer.protectionWindows.isEmpty)
        // Clear-sky June daily dose at ~48°N: roughly 40–50 SED.
        XCTAssertEqual(summer.dailyDoseSED, 46, accuracy: 6)
    }

    func testAltitudeIncreasesUV() {
        let date = utc(2024, 7, 1, 11)
        let low = UVCalculator().estimate(at: date, location: GeoLocation(latitude: 46.5, longitude: 8, altitude: 0))
        let high = UVCalculator().estimate(at: date, location: GeoLocation(latitude: 46.5, longitude: 8, altitude: 3000))
        // 7 %/km air column × less aerosol above 3 km.
        let m = ClearSkyUVModel()
        let expected = 1.21 * m.aerosolTransmission(altitudeMeters: 3000) / m.aerosolTransmission(altitudeMeters: 0)
        XCTAssertEqual(high.uvIndex / low.uvIndex, expected, accuracy: 0.001)
        XCTAssertEqual(expected, 1.43, accuracy: 0.02)
    }

    func testNamcheBazaarHighAltitude() {
        // Namche (3440 m) on 1 Nov 2026: ensemble of forecasts 8.3 (TEMIS) … 12 (CAMS), median ≈ 10.
        let namche = GeoLocation(latitude: 27.8069, longitude: 86.7140, altitude: 3440)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Kathmandu")!
        let f = DailyUVForecast.compute(for: utc(2026, 11, 1, 6), location: namche, calendar: cal)
        XCTAssertEqual(f.peak.uvIndex, 8.9, accuracy: 0.4)
    }

    func testOzoneHoleRaisesUV() {
        let ozoneLow = ClearSkyUVModel().uvIndex(cosZenith: 0.7, ozone: 200, altitudeMeters: 0)
        let ozoneNormal = ClearSkyUVModel().uvIndex(cosZenith: 0.7, ozone: 300, altitudeMeters: 0)
        XCTAssertEqual(ozoneLow / ozoneNormal, pow(2.0 / 3.0, -1.23), accuracy: 1e-9) // ≈ +65 %
    }
}

final class WeatherTests: XCTestCase {
    func testClearSkyIsIdentity() {
        XCTAssertEqual(WeatherConditions.clearSky.combinedFactor, 1, accuracy: 1e-12)
    }

    func testCloudAttenuationIsMonotonic() {
        for type in CloudType.allCases {
            var last = 1.0
            for c in stride(from: 0.0, through: 1.0, by: 0.1) {
                let f = WeatherConditions(cloudCover: c, cloudType: type).cloudFactor
                XCTAssertLessThanOrEqual(f, last + 1e-12)
                last = f
            }
            XCTAssertEqual(last, 1 - type.maxAttenuation, accuracy: 1e-9)
        }
    }

    func testOvercastThickCloudsCutUVStrongly() {
        XCTAssertEqual(WeatherConditions(cloudCover: 1, cloudType: .thick).cloudFactor, 0.15, accuracy: 1e-9)
    }

    func testSnowEnhancesUV() {
        let f = WeatherConditions(surface: .snow).albedoFactor
        XCTAssertGreaterThan(f, 1.25)
        XCTAssertLessThan(f, 1.40)
    }

    func testOzoneOverrideIsUsed() {
        let calc = UVCalculator(weather: WeatherConditions(ozoneOverride: 222))
        let e = calc.estimate(at: utc(2024, 6, 1, 12), location: GeoLocation(latitude: 10, longitude: 0))
        XCTAssertEqual(e.ozone, 222)
    }

    func testWeatherAppliesToForecast() {
        let loc = GeoLocation(latitude: 40, longitude: -3.7)
        let clear = DailyUVForecast.compute(for: utc(2024, 6, 21, 12), location: loc, calendar: .utc)
        let cloudy = DailyUVForecast.compute(for: utc(2024, 6, 21, 12), location: loc,
                                             weather: WeatherConditions(cloudCover: 1, cloudType: .medium),
                                             calendar: .utc)
        XCTAssertEqual(cloudy.peak.uvIndex / clear.peak.uvIndex, 0.45, accuracy: 1e-6)
        XCTAssertEqual(cloudy.peak.clearSkyUVIndex, clear.peak.clearSkyUVIndex, accuracy: 1e-9)
    }
}

final class OzoneAndRiskTests: XCTestCase {
    func testOzoneClimatologyRanges() {
        for lat in stride(from: -90.0, through: 90.0, by: 5) {
            for lon in stride(from: -180.0, through: 180.0, by: 15) {
                for month in 1...12 {
                    let o = OzoneClimatology.totalOzone(latitude: lat, longitude: lon, date: utc(2024, month, 15, 12))
                    XCTAssertTrue((110...520).contains(o), "lat \(lat) lon \(lon) month \(month): \(o)")
                }
            }
        }
        // Tropics low, northern spring high.
        XCTAssertLessThan(OzoneClimatology.totalOzone(latitude: 0, longitude: 0, date: utc(2024, 3, 15)), 270)
        XCTAssertGreaterThan(OzoneClimatology.totalOzone(latitude: 60, longitude: 100, date: utc(2024, 3, 15)), 390)
        // Antarctic ozone hole in October.
        XCTAssertLessThan(OzoneClimatology.totalOzone(latitude: -80, longitude: 0, date: utc(2024, 10, 15)), 200)
    }

    func testHimalayanOzoneLow() {
        // Namche Bazaar (Nepal) in November: ~250 DU (satellite), well below the 28°N zonal mean (~275).
        let namche = OzoneClimatology.totalOzone(latitude: 27.81, longitude: 86.71, date: utc(2024, 11, 1))
        XCTAssertEqual(namche, 252, accuracy: 8)
        let pacific = OzoneClimatology.totalOzone(latitude: 27.81, longitude: -160, date: utc(2024, 11, 1))
        XCTAssertGreaterThan(pacific - namche, 8)
    }

    func testOzoneIsContinuousAcrossNewYear() {
        let dec = OzoneClimatology.totalOzone(latitude: 50, longitude: 10, date: utc(2024, 12, 31, 12))
        let jan = OzoneClimatology.totalOzone(latitude: 50, longitude: 10, date: utc(2025, 1, 1, 12))
        XCTAssertEqual(dec, jan, accuracy: 1.5)
    }

    func testRiskCategories() {
        XCTAssertEqual(UVRisk(uvIndex: 2.4), .low)
        XCTAssertEqual(UVRisk(uvIndex: 2.5), .moderate)
        XCTAssertEqual(UVRisk(uvIndex: 6), .high)
        XCTAssertEqual(UVRisk(uvIndex: 10.4), .veryHigh)
        XCTAssertEqual(UVRisk(uvIndex: 10.5), .extreme)
    }
}

// MARK: - Helpers

func utc(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
    Calendar.utc.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
}

func assertTime(_ actual: Date?, _ expected: Date, tolerance: TimeInterval, file: StaticString = #filePath, line: UInt = #line) {
    guard let actual else { return XCTFail("nil date", file: file, line: line) }
    XCTAssertEqual(actual.timeIntervalSince(expected), 0, accuracy: tolerance,
                   "got \(actual), expected \(expected)", file: file, line: line)
}

final class AlertIntervalTests: XCTestCase {
    private let sydney = GeoLocation(latitude: -33.87, longitude: 151.21, altitude: 20)
    private var utcPlus10: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 10 * 3600)!
        return c
    }

    func testLevelThreeMatchesProtectionWindows() {
        let day = utcPlus10.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 12))!
        let f = DailyUVForecast.compute(for: day, location: sydney, calendar: utcPlus10)
        XCTAssertEqual(f.intervals(whereUVIndexReaches: 3), f.protectionWindows)
    }

    func testHigherLevelsAreNestedAndShorter() {
        let day = utcPlus10.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 12))!
        let f = DailyUVForecast.compute(for: day, location: sydney, calendar: utcPlus10)
        let three = f.intervals(whereUVIndexReaches: 3), eight = f.intervals(whereUVIndexReaches: 8)
        XCTAssertEqual(three.count, 1)
        XCTAssertEqual(eight.count, 1)
        XCTAssertLessThan(three[0].start, eight[0].start)
        XCTAssertGreaterThan(three[0].end, eight[0].end)
        // At the crossing the interpolated UV is the rounding boundary (7.5 → "8").
        XCTAssertEqual(f.uvIndex(at: eight[0].start)!, 7.5, accuracy: 0.01)
        XCTAssertTrue(f.intervals(whereUVIndexReaches: 20).isEmpty)
    }

    func testUVIndexInterpolation() {
        let day = utcPlus10.date(from: DateComponents(year: 2026, month: 1, day: 15, hour: 12))!
        let f = DailyUVForecast.compute(for: day, location: sydney, calendar: utcPlus10)
        let a = f.samples[100], b = f.samples[101]
        let mid = a.date.addingTimeInterval(b.date.timeIntervalSince(a.date) / 2)
        XCTAssertEqual(f.uvIndex(at: mid)!, (a.uvIndex + b.uvIndex) / 2, accuracy: 1e-9)
        XCTAssertNil(f.uvIndex(at: f.dayStart.addingTimeInterval(-60)))
    }
}
