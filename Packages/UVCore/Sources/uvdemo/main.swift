import Foundation
import UVCore

// Usage: uvdemo <lat> <lon> [altitude_m] [yyyy-mm-dd] [cloudCover0-1]
let args = CommandLine.arguments.dropFirst().map { $0 }
guard args.count >= 2, let lat = Double(args[0]), let lon = Double(args[1]) else {
    print("usage: uvdemo <lat> <lon> [altitude_m] [yyyy-mm-dd] [cloudCover0-1]")
    exit(1)
}
let alt = args.count > 2 ? Double(args[2]) ?? 0 : 0
var day = Date()
if args.count > 3 {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .current
    day = f.date(from: args[3]) ?? day
}
let weather = WeatherConditions(cloudCover: args.count > 4 ? Double(args[4]) ?? 0 : 0)

let f = DailyUVForecast.compute(for: day, location: GeoLocation(latitude: lat, longitude: lon, altitude: alt), weather: weather)
let tf = DateFormatter(); tf.dateFormat = "HH:mm"
print(String(format: "Peak UV %.1f (%@) at %@ · sun %.1f° · ozone %.0f DU · dose %.0f SED",
             f.peak.uvIndex, f.peak.risk.title, tf.string(from: f.solarNoon), f.maxSolarElevation, f.peak.ozone, f.dailyDoseSED))
print("Sunrise", f.sunrise.map(tf.string) ?? "–", "Sunset", f.sunset.map(tf.string) ?? "–")
for w in f.protectionWindows { print("UV ≥ 3:", tf.string(from: w.start), "–", tf.string(from: w.end)) }
for s in f.samples where Calendar.current.component(.minute, from: s.date) == 0 {
    let bar = String(repeating: "█", count: Int((s.uvIndex * 4).rounded()))
    print(tf.string(from: s.date), String(format: "%5.1f", s.uvIndex), bar)
}
