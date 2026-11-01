import Foundation
import UVCore

// stdin:  id,lat,lon,alt_m,unix_seconds[,ozone_du]
// stdout: id,unix_seconds,clear_sky_uvi,solar_zenith_deg,ozone_du
var out = ""
out.reserveCapacity(1 << 20)
while let line = readLine() {
    let f = line.split(separator: ",", omittingEmptySubsequences: false)
    guard f.count >= 5, let lat = Double(f[1]), let lon = Double(f[2]),
          let alt = Double(f[3]), let ts = Double(f[4]) else { continue }
    let ozone = f.count > 5 ? Double(f[5]) : nil
    let calc = UVCalculator(weather: WeatherConditions(ozoneOverride: ozone))
    let e = calc.estimate(at: Date(timeIntervalSince1970: ts),
                          location: GeoLocation(latitude: lat, longitude: lon, altitude: alt))
    out += "\(f[0]),\(f[4]),\(String(format: "%.4f", e.clearSkyUVIndex)),\(String(format: "%.3f", e.sun.zenith)),\(String(format: "%.1f", e.ozone))\n"
    if out.utf8.count > 1 << 20 { FileHandle.standardOutput.write(out.data(using: .utf8)!); out = "" }
}
FileHandle.standardOutput.write(out.data(using: .utf8)!)
