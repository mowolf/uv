import Charts
import SwiftUI
import UVCore

/// Daily UV index curve. Coloured curve = UV with the current conditions (colour = UV level at that
/// height), fading area below it; dashed line = clear-sky reference when conditions reduce/enhance UV.
/// Kept sparse: faint horizontal gridlines, the UV 3 line with its crossing times, the current value
/// at "now" and, while dragging, the value under the finger (details are shown by the parent).
struct UVDayChart: View {
    let forecast: DailyUVForecast
    let now: Date?
    @Binding var selection: Date?

    /// UV indices are reported rounded, so "UV 3" (protection) starts at 2.5.
    private static let threshold = 2.5

    private var yMax: Double {
        let top = max(forecast.peak.uvIndex, forecast.peak.clearSkyUVIndex)
        return max(8, (top + 1.5).rounded(.up))
    }

    /// Daylight plus an hour either side, so the curve uses the full width (whole day in polar regions).
    private var domain: ClosedRange<Date> {
        let start = forecast.sunrise.map { max(forecast.dayStart, $0.addingTimeInterval(-3600)) } ?? forecast.dayStart
        let end = forecast.sunset.map { min(forecast.dayEnd, $0.addingTimeInterval(3600)) } ?? forecast.dayEnd
        return start < end ? start...end : forecast.dayStart...forecast.dayEnd
    }

    private var samples: [DailyUVForecast.Sample] {
        let d = domain
        return forecast.samples.filter { d.contains($0.date) }
    }

    private var selectedSample: DailyUVForecast.Sample? { Self.sample(in: forecast, near: selection) }

    /// Sample closest to `date` (nil when not dragging).
    static func sample(in forecast: DailyUVForecast, near date: Date?) -> DailyUVForecast.Sample? {
        guard let date else { return nil }
        return forecast.samples.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    /// Current time and UV, when "now" is inside the shown range.
    private var nowPoint: (date: Date, uv: Double)? {
        guard let now, domain.contains(now), let uv = forecast.uvIndex(at: now) else { return nil }
        return (now, uv)
    }

    /// Times where the UV index reaches / drops below 3 (window edges inside the shown range).
    private var crossings: [Crossing] {
        forecast.protectionWindows.flatMap { w -> [Crossing] in
            var c: [Crossing] = []
            if w.start > domain.lowerBound { c.append(Crossing(date: w.start, rising: true)) }
            if w.end < domain.upperBound { c.append(Crossing(date: w.end, rising: false)) }
            return c
        }
    }

    private var hourStride: Int {
        domain.upperBound.timeIntervalSince(domain.lowerBound) > 13 * 3600 ? 3 : 2
    }

    var body: some View {
        let peak = forecast.peak.uvIndex

        Chart {
            ForEach(samples) { s in
                AreaMark(x: .value("Time", s.date), y: .value("UV", s.uvIndex))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(UVGradient.areaForPeak(peak))
                LineMark(x: .value("Time", s.date), y: .value("UV", s.uvIndex), series: .value("Series", "UV"))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(UVGradient.forPeak(peak))
            }

            if !forecast.weather.isClearSky {
                ForEach(samples) { s in
                    LineMark(x: .value("Time", s.date), y: .value("UV", s.clearSkyUVIndex), series: .value("Series", "Clear sky"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .foregroundStyle(.secondary)
                }
            }

            // UV 3 threshold and the moments the curve crosses it.
            if peak >= Self.threshold - 0.5 {
                RuleMark(y: .value("Protection threshold", Self.threshold))
                    .foregroundStyle(UVRisk.moderate.color.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            ForEach(crossings) { c in
                PointMark(x: .value("Crossing", c.date), y: .value("UV", Self.threshold))
                    .symbolSize(36)
                    .foregroundStyle(UVRisk.moderate.color)
                    .annotation(position: c.rising ? .topLeading : .topTrailing, spacing: 2) {
                        if selection == nil { CrossingLabel(crossing: c) }
                    }
            }

            // Today the "now" value is the reference; the peak label is for other days.
            if peak > 0.05, selection == nil, nowPoint == nil {
                PointMark(x: .value("Time", forecast.solarNoon), y: .value("UV", peak))
                    .symbolSize(0)
                    .annotation(position: .top, spacing: 6) {
                        Text("Peak \(peak.uvWhole)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
            }

            if let p = nowPoint {
                PointMark(x: .value("Now", p.date), y: .value("UV", p.uv))
                    .symbol { Dot(color: UVRisk(uvIndex: p.uv).color, size: 13) }
                    .annotation(position: .top, spacing: 6, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        if selection == nil {
                            VStack(spacing: 0) {
                                Text("Now").font(.caption2).foregroundStyle(.secondary)
                                Text(p.uv.uvWhole).font(.subheadline.weight(.bold)).monospacedDigit()
                            }
                        }
                    }
            }

            if let s = selectedSample {
                RuleMark(x: .value("Selected", s.date), yStart: .value("UV", 0), yEnd: .value("UV", s.uvIndex))
                    .foregroundStyle(Color.primary.opacity(0.3))
                PointMark(x: .value("Selected", s.date), y: .value("UV", s.uvIndex))
                    .symbol { Dot(color: UVRisk(uvIndex: s.uvIndex).color, size: 15) }
                    // Inside the plot (not above it), so it's never clipped.
                    .annotation(position: .top, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        Text(s.uvIndex.uvWhole)
                            .font(.subheadline.weight(.bold))
                            .monospacedDigit()
                    }
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...yMax)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: hourStride)) { value in
                // No vertical gridlines; "8" / "8 AM" instead of "08".
                AxisValueLabel { Text(value.as(Date.self)?.axisHour ?? "") }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .stride(by: 2)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5)).foregroundStyle(Color.primary.opacity(0.08))
                AxisValueLabel()
            }
        }
        .chartXSelection(value: $selection)
        // A light tick each time the finger moves into another (whole-number) UV level.
        .sensoryFeedback(.selection, trigger: selectedSample.map { Int($0.uvIndex.rounded()) })
        .frame(height: 230)
        .accessibilityLabel("UV index over the day, peak \(peak.uvWhole) at \(forecast.solarNoon.formatted(date: .omitted, time: .shortened))")
    }
}

struct Crossing: Identifiable {
    let date: Date
    let rising: Bool
    var id: Date { date }
}

/// Point on the curve: coloured by UV level, with a ring so it stands out from the line.
private struct Dot: View {
    let color: Color
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.25), radius: 2)
    }
}

private struct CrossingLabel: View {
    let crossing: Crossing

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: crossing.rising ? "arrow.up.right" : "arrow.down.right")
            Text(crossing.date.shortTime)
        }
        .font(.caption2.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .accessibilityLabel(crossing.rising ? Text("UV reaches 3 at \(crossing.date.shortTime)")
                                            : Text("UV drops below 3 at \(crossing.date.shortTime)"))
    }
}
