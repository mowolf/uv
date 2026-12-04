import Charts
import CoreLocation
import SwiftUI
import UVCore
import WidgetKit

// MARK: - Timeline

struct UVEntry: TimelineEntry {
    let date: Date
    /// nil until the app has stored a location.
    let snapshot: UVSnapshot?
}

struct UVProvider: TimelineProvider {
    /// Fallback for previews / gallery: Sydney.
    private static let sample = GeoLocation(latitude: -33.87, longitude: 151.21, altitude: 20)
    private let locator = WidgetLocator()

    func placeholder(in context: Context) -> UVEntry {
        UVEntry(date: .now, snapshot: UVSnapshot(date: .now, location: Self.sample))
    }

    func getSnapshot(in context: Context, completion: @escaping (UVEntry) -> Void) {
        let location = SharedLocation.load() ?? Self.sample
        completion(UVEntry(date: .now, snapshot: UVSnapshot(date: .now, location: location, ozoneForecast: OzoneCache.load())))
    }

    /// Everything is calculated on-device, so the whole day can be pre-computed:
    /// one entry every 15 minutes for the next 12 hours, then WidgetKit asks again.
    func getTimeline(in context: Context, completion: @escaping (Timeline<UVEntry>) -> Void) {
        locator.currentLocation { location in
            guard let location else {
                completion(Self.timeline(for: nil, ozone: nil))
                return
            }
            // Opportunistic ozone refresh (short timeout; offline → cached forecast or climatology).
            Task {
                let ozone = await OzoneUpdater.refreshIfNeeded(for: location, timeout: 8)
                completion(Self.timeline(for: location, ozone: ozone))
            }
        }
    }

    private static func timeline(for location: GeoLocation?, ozone: OzoneForecast?) -> Timeline<UVEntry> {
        guard let location else {
            // Retry in 30 min (location permission may be granted in the meantime).
            return Timeline(entries: [UVEntry(date: .now, snapshot: nil)], policy: .after(.now.addingTimeInterval(1800)))
        }
        let interval: TimeInterval = 15 * 60
        let start = Date(timeIntervalSinceReferenceDate:
            (Date.now.timeIntervalSinceReferenceDate / interval).rounded(.down) * interval)
        let entries = (0..<48).map { i -> UVEntry in
            let date = start.addingTimeInterval(Double(i) * interval)
            return UVEntry(date: date, snapshot: UVSnapshot(date: date, location: location, ozoneForecast: ozone))
        }
        return Timeline(entries: entries, policy: .atEnd)
    }
}

/// One-shot location for the widget. Uses a fresh (coarse) fix when the user allowed location for
/// widgets, otherwise the system's last known location, otherwise the widget's cached position.
/// No network needed – UV is computed on-device from the coordinates.
final class WidgetLocator: NSObject, CLLocationManagerDelegate {
    private var manager: CLLocationManager?
    private var pending: [(GeoLocation?) -> Void] = []

    func currentLocation(_ completion: @escaping (GeoLocation?) -> Void) {
        DispatchQueue.main.async { [self] in
            pending.append(completion)
            guard pending.count == 1 else { return } // request already running
            let m = CLLocationManager()
            manager = m
            m.delegate = self
            m.desiredAccuracy = kCLLocationAccuracyKilometer
            if m.isAuthorizedForWidgetUpdates {
                m.requestLocation()
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.finish(nil) }
            } else {
                finish(m.location)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(locations.last)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil)
    }

    private func finish(_ fix: CLLocation?) {
        guard !pending.isEmpty else { return }
        var geo: GeoLocation?
        if let fix = fix ?? manager?.location {
            let cached = SharedLocation.load()
            geo = GeoLocation(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                              altitude: fix.verticalAccuracy >= 0 ? fix.altitude : (cached?.altitude ?? 0))
            SharedLocation.save(geo!)
        } else {
            geo = SharedLocation.load()
        }
        let callbacks = pending
        pending = []
        manager = nil
        callbacks.forEach { $0(geo) }
    }
}

// MARK: - Widget

struct UVWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UVIndexWidget", provider: UVProvider()) { entry in
            UVWidgetView(entry: entry)
        }
        .configurationDisplayName("UV Index")
        .description("Current UV index, today's maximum and when you need sun protection. Assumes a clear sky.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct UVWidgetBundle: WidgetBundle {
    var body: some Widget { UVWidget() }
}

// MARK: - Views

struct UVWidgetView: View {
    let entry: UVEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let s = entry.snapshot {
                switch family {
                case .accessoryCircular: CircularView(s: s)
                case .accessoryRectangular: RectangularView(s: s)
                case .accessoryInline: InlineView(s: s)
                case .systemMedium: MediumView(s: s)
                default: SmallView(s: s)
                }
            } else {
                NoLocationView(compact: family.isAccessory)
            }
        }
        // Home-screen widgets always sit on the dark navy, so they use light text in both modes.
        .environment(\.colorScheme, family.isAccessory ? colorScheme : .dark)
        .containerBackground(for: .widget) {
            WidgetBackground(risk: entry.snapshot?.risk)
        }
    }
}

/// "Smoked glass" with a rim in the current UV level's colour: dark blue-grey base, a diagonal glass
/// sheen and a thin inner highlight edge. (Widgets can't blur the wallpaper in the default style; in
/// the tinted / clear home-screen styles the system replaces this background with real glass.)
private struct WidgetBackground: View {
    let risk: UVRisk?

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.20, blue: 0.31),
                                    Color(red: 0.08, green: 0.11, blue: 0.20)],
                           startPoint: .top, endPoint: .bottom)
            // Glass sheen: light catching the top-left edge, a faint reflection bottom-right.
            LinearGradient(stops: [
                .init(color: .white.opacity(0.16), location: 0),
                .init(color: .white.opacity(0.0), location: 0.42),
                .init(color: .white.opacity(0.0), location: 0.75),
                .init(color: .white.opacity(0.06), location: 1),
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let risk {
                ContainerRelativeShape()
                    .strokeBorder(risk.color.opacity(0.95), lineWidth: 2.5)
            }
            // Inner highlight just inside the rim, like the edge of a glass pane.
            ContainerRelativeShape()
                .inset(by: 2.5)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.75)
        }
    }
}

private extension WidgetFamily {
    var isAccessory: Bool {
        self == .accessoryCircular || self == .accessoryRectangular || self == .accessoryInline
    }
}

/// "Max 7 · 13:20" / "Tomorrow max 7 · 13:20"
private func maxDotTime(_ s: UVSnapshot) -> String {
    s.isTomorrow ? String(localized: "Tomorrow max \(s.peak.uvWhole) · \(s.peakTime)")
                 : String(localized: "Max \(s.peak.uvWhole) · \(s.peakTime)")
}

/// "Max 7 at 13:20" / "Tomorrow max 7 at 13:20"
private func maxAtTime(_ s: UVSnapshot) -> String {
    s.isTomorrow ? String(localized: "Tomorrow max \(s.peak.uvWhole) at \(s.peakTime)")
                 : String(localized: "Max \(s.peak.uvWhole) at \(s.peakTime)")
}

// Home screen

/// The app icon's gauge with the current value, as on the app's main screen.
private struct GaugeBadge: View {
    let s: UVSnapshot
    var lineWidth: CGFloat = 10
    var valueSize: CGFloat = 40

    var body: some View {
        ZStack {
            UVGauge(value: s.current, lineWidth: lineWidth)
            VStack(spacing: -2) {
                Text(s.current.uvWhole)
                    .font(.system(size: valueSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.brandInk)
                    .contentTransition(.numericText(value: s.current.rounded()))
                    .widgetAccentable()
                Text(s.risk.name)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .offset(y: 2)
        }
    }
}

private func protectionLine(_ s: UVSnapshot) -> String {
    s.protectionRange.map { String(localized: "Protect \($0)") } ?? String(localized: "No protection needed")
}

private struct SmallView: View {
    let s: UVSnapshot

    var body: some View {
        VStack(spacing: 6) {
            GaugeBadge(s: s)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 1) {
                Text(maxDotTime(s))
                    .font(.caption2.weight(.semibold))
                Text(protectionLine(s))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
    }
}

private struct MediumView: View {
    let s: UVSnapshot

    var body: some View {
        HStack(spacing: 14) {
            GaugeBadge(s: s, lineWidth: 11, valueSize: 44)
                .frame(width: 118)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("UV · clear sky")
                    Spacer()
                    Image(systemName: "location.fill").font(.caption2)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                Text(maxAtTime(s))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.brandInk)
                Text(protectionLine(s))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                MiniChart(forecast: s.forecast, now: s.isTomorrow ? nil : s.date)
                    .padding(.top, 2)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }
}

private struct MiniChart: View {
    let forecast: DailyUVForecast
    let now: Date?

    var body: some View {
        // Only daylight hours, so the curve uses the full width.
        let start = (forecast.sunrise ?? forecast.dayStart).addingTimeInterval(-1800)
        let end = (forecast.sunset ?? forecast.dayEnd).addingTimeInterval(1800)
        let samples = forecast.samples.filter { $0.date >= start && $0.date <= end }

        Chart {
            ForEach(samples) { p in
                AreaMark(x: .value("Time", p.date), y: .value("UV", p.uvIndex))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(UVGradient.areaForPeak(forecast.peak.uvIndex))
                LineMark(x: .value("Time", p.date), y: .value("UV", p.uvIndex))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .foregroundStyle(UVGradient.forPeak(forecast.peak.uvIndex))
            }
            RuleMark(y: .value("Protect", 2.5)) // rounds to UV 3
                .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                .foregroundStyle(Color.secondary)
            if let now, now >= start, now <= end, let uv = forecast.uvIndex(at: now) {
                RuleMark(x: .value("Now", now))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .foregroundStyle(Color.primary.opacity(0.35))
                PointMark(x: .value("Now", now), y: .value("UV", uv))
                    .symbol {
                        Circle()
                            .fill(UVRisk(uvIndex: uv).color)
                            .frame(width: 9, height: 9)
                            .overlay(Circle().strokeBorder(.white, lineWidth: 1.8))
                    }
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...max(8, (forecast.peak.uvIndex + 1).rounded(.up)))
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 3)) { value in
                AxisValueLabel { Text(value.as(Date.self)?.axisHour ?? "") } // "9", not "09"
            }
        }
        .chartYAxis(.hidden)
    }
}

// Lock screen

private struct CircularView: View {
    let s: UVSnapshot

    var body: some View {
        Gauge(value: min(s.current, 12), in: 0...12) {
            Text("UV")
        } currentValueLabel: {
            Text("\(Int(s.current.rounded()))")
        } minimumValueLabel: {
            Text("")
        } maximumValueLabel: {
            Text("\(Int(s.peak.rounded()))")
        }
        .gaugeStyle(.accessoryCircular)
        .widgetAccentable()
    }
}

private struct RectangularView: View {
    let s: UVSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("UV \(s.current.uvWhole) · \(s.risk.name)")
                .font(.headline)
                .widgetAccentable()
            Text(maxAtTime(s))
                .font(.caption)
            Group {
                if let range = s.protectionRange { Text("UV≥3 \(range)") } else { Text("UV stays below 3") }
            }
            .font(.caption)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InlineView: View {
    let s: UVSnapshot

    var body: some View {
        if let range = s.protectionRange {
            Text("☀︎ UV \(s.current.uvWhole) · max \(s.peak.uvWhole) · \(range)")
        } else {
            Text("☀︎ UV \(s.current.uvWhole) · max \(s.peak.uvWhole)")
        }
    }
}

private struct NoLocationView: View {
    let compact: Bool
    var body: some View {
        if compact {
            Image(systemName: "location.slash")
        } else {
            VStack(spacing: 6) {
                Image(systemName: "location.slash").font(.title2)
                Text("Allow location for widgets in Settings › UV Index › Location.")
                    .font(.caption)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

// MARK: - Previews

#Preview(as: .systemSmall) { UVWidget() } timeline: {
    UVEntry(date: .now, snapshot: UVSnapshot(date: .now, location: GeoLocation(latitude: -33.87, longitude: 151.21)))
}

#Preview(as: .systemMedium) { UVWidget() } timeline: {
    UVEntry(date: .now, snapshot: UVSnapshot(date: .now, location: GeoLocation(latitude: -33.87, longitude: 151.21)))
}

#Preview(as: .accessoryRectangular) { UVWidget() } timeline: {
    UVEntry(date: .now, snapshot: UVSnapshot(date: .now, location: GeoLocation(latitude: -33.87, longitude: 151.21)))
}
