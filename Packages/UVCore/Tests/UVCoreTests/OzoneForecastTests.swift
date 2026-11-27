import XCTest
@testable import UVCore

final class OzoneForecastTests: XCTestCase {
    let namche = GeoLocation(latitude: 27.8069, longitude: 86.7140, altitude: 3440)

    /// Excerpt of https://www.temis.nl/uvradiation/nrt/uvindex.php?lon=86.7140&lat=27.8069 (1 Nov 2026).
    let html = """
    <tr><td align=left ><i>&nbsp;<br>&nbsp; Date</i> </td>
        <td align=right><i>UV <br>&nbsp; index</i> </td>
        <td align=right><i>ozone <br>column</i> </td></tr>
    <tr><td align=right nowrap>&nbsp; 1 Nov 2026 </td>
        <td align=right nowrap> 8.3 </td>
        <td align=right nowrap>&nbsp;  244.3 DU </td>
    </tr>
    <tr><td align=right nowrap>&nbsp; 2 Nov 2026 </td>
        <td align=right nowrap> 8.3 </td>
        <td align=right nowrap>&nbsp;  242.8 DU </td>
    </tr>
    <tr><td align=right nowrap>&nbsp; 3 Nov 2026 </td>
        <td align=right nowrap> 8.3 </td>
        <td align=right nowrap>&nbsp;  241.3 DU </td>
    </tr>
    <tr><td align=right nowrap>&nbsp; 4 Nov 2026 </td>
        <td align=right nowrap> 8.0 </td>
        <td align=right nowrap>&nbsp;  243.5 DU </td>
    </tr>
    <tr><td align=right nowrap>&nbsp; 5 Nov 2026 </td>
        <td align=right nowrap> 7.7 </td>
        <td align=right nowrap>&nbsp;  248.2 DU </td>
    </tr>
    <tr><td align=right nowrap>&nbsp; 6 Nov 2026 </td>
        <td align=right nowrap> 7.5 </td>
        <td align=right nowrap>&nbsp;  251.8 DU </td>
    </tr>
    """

    var forecast: OzoneForecast { TEMISOzone.parse(html: html, location: namche, fetchedAt: utc(2026, 11, 1, 6))! }

    func testParsesTEMISTable() {
        let f = forecast
        XCTAssertEqual(f.points.count, 6)
        // Harmonised to the MSR-2 reference of the climatology.
        XCTAssertEqual(f.points.first!.ozone, 244.3 / TEMISOzone.msr2Harmonization, accuracy: 1e-9)
        XCTAssertEqual(f.points.last!.ozone, 251.8 / TEMISOzone.msr2Harmonization, accuracy: 1e-9)
        // Local solar noon at 86.7°E ≈ 06:13 UTC.
        assertTime(f.points.first?.date, utc(2026, 11, 1, 6, 13), tolerance: 60)
        XCTAssertEqual(f.source, "KNMI/TEMIS")
    }

    func testParseRejectsUnexpectedPage() {
        XCTAssertNil(TEMISOzone.parse(html: "<html>Service unavailable</html>", location: namche))
    }

    func testInterpolatesWithinForecast() {
        let f = forecast
        let midway = f.points[0].date.addingTimeInterval(12 * 3600)
        XCTAssertEqual(f.ozone(at: midway, location: namche)!, (244.3 + 242.8) / 2 / TEMISOzone.msr2Harmonization, accuracy: 0.01)
    }

    func testAnomalyDecaysAfterForecastEnds() {
        let f = forecast
        let last = f.points.last!
        let clim = { (d: Date) in OzoneClimatology.totalOzone(latitude: self.namche.latitude, longitude: self.namche.longitude, date: d) }
        let anomaly = last.ozone - clim(last.date)
        let threeDaysLater = last.date.addingTimeInterval(3 * 86_400)
        XCTAssertEqual(f.ozone(at: threeDaysLater, location: namche)!, clim(threeDaysLater) + anomaly / M_E, accuracy: 0.01)
        XCTAssertNil(f.ozone(at: last.date.addingTimeInterval(11 * 86_400), location: namche))
    }

    func testNotUsedFarAway() {
        let kathmandu = GeoLocation(latitude: 27.70, longitude: 85.32) // ~140 km
        XCTAssertNil(forecast.ozone(at: forecast.points[0].date, location: kathmandu))
        let pheriche = GeoLocation(latitude: 27.895, longitude: 86.82) // ~14 km
        XCTAssertNotNil(forecast.ozone(at: forecast.points[0].date, location: pheriche))
    }

    func testRefreshPolicy() {
        let f = forecast
        XCTAssertFalse(f.needsRefresh(for: namche, now: utc(2026, 11, 1, 12)))
        XCTAssertTrue(f.needsRefresh(for: namche, now: utc(2026, 11, 2, 0)))           // > 12 h old
        XCTAssertTrue(f.needsRefresh(for: GeoLocation(latitude: 28.5, longitude: 86.7), // ~77 km away
                                     now: utc(2026, 11, 1, 12)))
    }

    func testCalculatorPrefersOverrideThenForecastThenClimatology() {
        let date = forecast.points[1].date
        let withForecast = UVCalculator(ozoneForecast: forecast).estimate(at: date, location: namche)
        XCTAssertEqual(withForecast.ozone, 242.8 / TEMISOzone.msr2Harmonization, accuracy: 0.01)
        XCTAssertEqual(withForecast.ozoneOrigin, .forecast)

        let manual = UVCalculator(weather: WeatherConditions(ozoneOverride: 300), ozoneForecast: forecast)
            .estimate(at: date, location: namche)
        XCTAssertEqual(manual.ozoneOrigin, .manual)

        let offline = UVCalculator().estimate(at: date, location: namche)
        XCTAssertEqual(offline.ozoneOrigin, .climatology)
        // Lower satellite ozone than climatology → higher UV.
        XCTAssertGreaterThan(withForecast.uvIndex, offline.uvIndex)
    }

    func testCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(forecast)
        XCTAssertEqual(try JSONDecoder().decode(OzoneForecast.self, from: data), forecast)
    }

    func testRequestURLOnlySharesApproximateArea() {
        let url = TEMISOzone.url(for: GeoLocation(latitude: 48.1372, longitude: 11.5756, altitude: 520)).absoluteString
        XCTAssertTrue(url.hasSuffix("lon=11.50&lat=48.25"), url)
        let south = TEMISOzone.url(for: GeoLocation(latitude: -33.8688, longitude: -0.05)).absoluteString
        XCTAssertTrue(south.hasSuffix("lon=0.00&lat=-33.75"), south)
    }
}
