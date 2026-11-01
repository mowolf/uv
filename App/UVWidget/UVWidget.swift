import Charts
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

    func placeholder(in context: Context) -> UVEntry {
        UVEntry(date: .now, snapshot: UVSnapshot(date: .now, location: Self.sample))
    }

    func getSnapshot(in context: Context, completion: @escaping (UVEntry) -> Void) {
        let location = SharedLocation.load() ?? Self.sample
        completion(UVEntry(date: .now, snapshot: UVSnapshot(date: .now, location: location)))
    }

    /// Everything is calculated on-device, so the whole day can be pre-computed:
    /// one entry every 15 minutes for the next 12 hours, then WidgetKit asks again.
    func getTimeline(in context: Context, completion: @escaping (Timeline<UVEntry>) -> Void) {
        guard let location = SharedLocation.load() else {
            completion(Timeline(entries: [UVEntry(date: .now, snapshot: nil)], policy: .never))
            return
        }
        let interval: TimeInterval = 15 * 60
        let start = Date(timeIntervalSinceReferenceDate:
            (Date.now.timeIntervalSinceReferenceDate / interval).rounded(.down) * interval)
        let entries = (0..<48).map { i -> UVEntry in
            let date = start.addingTimeInterval(Double(i) * interval)
            return UVEntry(date: date, snapshot: UVSnapshot(date: date, location: location))
        }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

// MARK: - Widget

struct UVWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UVIndexWidget", provider: UVProvider()) { entry in
            UVWidgetView(entry: entry)
        }
        .configurationDisplayName("UV Index")
        .description("Current UV index, today's maximum and when you need sun protection.")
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
        .containerBackground(for: .widget) {
            WidgetBackground(risk: entry.snapshot?.risk)
        }
    }
}

private struct WidgetBackground: View {
    let risk: UVRisk?
    var body: some View {
        let tint = risk?.color ?? .blue
        LinearGradient(colors: [tint.opacity(0.55), tint.opacity(0.15)], startPoint: .topLeading, endPoint: .bottomTrailing)
            .background(Color(.systemBackground))
    }
}

private extension WidgetFamily {
    var isAccessory: Bool {
        self == .accessoryCircular || self == .accessoryRectangular || self == .accessoryInline
    }
}

private func maxLabel(_ s: UVSnapshot) -> String { s.isTomorrow ? "Tomorrow max" : "Max" }

// Home screen

private struct SmallView: View {
    let s: UVSnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("UV").font(.caption.weight(.semibold))
                Spacer()
                Image(systemName: "location.fill").font(.caption2)
            }
            .foregroundStyle(.secondary)

            Text(s.current.uvFormatted)
                .font(.system(size: 44, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .widgetAccentable()
            Text(s.risk.title)
                .font(.subheadline.weight(.semibold))

            Spacer(minLength: 4)

            Label("\(maxLabel(s)) \(s.peak.uvFormatted) · \(s.peakTime)", systemImage: "sun.max.fill")
                .font(.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Label(s.protectionRange ?? "No protection needed", systemImage: "umbrella.fill")
                .font(.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .labelStyle(CompactLabelStyle())
    }
}

private struct MediumView: View {
    let s: UVSnapshot

    var body: some View {
        HStack(spacing: 16) {
            SmallView(s: s)
                .frame(maxWidth: 140)
            MiniChart(forecast: s.forecast, now: s.isTomorrow ? nil : s.date)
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
                    .foregroundStyle(UVGradient.forPeak(forecast.peak.uvIndex))
                    .opacity(0.35)
                LineMark(x: .value("Time", p.date), y: .value("UV", p.uvIndex))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .foregroundStyle(UVGradient.forPeak(forecast.peak.uvIndex))
            }
            RuleMark(y: .value("Protect", 3))
                .lineStyle(StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                .foregroundStyle(Color.secondary)
            if let now, now >= start, now <= end {
                RuleMark(x: .value("Now", now))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.primary.opacity(0.6))
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...max(8, (forecast.peak.uvIndex + 1).rounded(.up)))
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                AxisValueLabel(format: .dateTime.hour())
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
            Text("UV \(s.current.uvFormatted) · \(s.risk.title)")
                .font(.headline)
                .widgetAccentable()
            Text("\(maxLabel(s)) \(s.peak.uvFormatted) at \(s.peakTime)")
                .font(.caption)
            Text(s.protectionRange.map { "UV≥3 \($0)" } ?? "UV stays below 3")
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
            Text("☀︎ UV \(Int(s.current.rounded())) · max \(Int(s.peak.rounded())) · \(range)")
        } else {
            Text("☀︎ UV \(Int(s.current.rounded())) · max \(Int(s.peak.rounded()))")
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
                Text("Open UV Index once to set your location.")
                    .font(.caption)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

private struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(.secondary)
            configuration.title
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
