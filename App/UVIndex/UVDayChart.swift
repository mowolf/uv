import Charts
import SwiftUI
import UVCore

/// Daily UV index curve. Coloured curve = UV with the current conditions (colour = UV level at that
/// height), fading area below it; dashed line = clear-sky reference when conditions reduce/enhance UV.
/// Shows the current value at "now" and, while dragging, the value under the finger.
struct UVDayChart: View {
    let forecast: DailyUVForecast
    let now: Date?

    @State private var selection: Date?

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

    private var selectedSample: DailyUVForecast.Sample? {
        guard let selection else { return nil }
        return samples.min { abs($0.date.timeIntervalSince(selection)) < abs($1.date.timeIntervalSince(selection)) }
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
        // The "now" label replaces the peak label when both would sit at the top together.
        let nowNearPeak = nowPoint.map { abs($0.date.timeIntervalSince(forecast.solarNoon)) < 75 * 60 } ?? false

        Chart {
            ForEach(forecast.protectionWindows, id: \.start) { w in
                RectangleMark(xStart: .value("Start", max(w.start, domain.lowerBound)),
                              xEnd: .value("End", min(w.end, domain.upperBound)))
                    .foregroundStyle(UVRisk.moderate.color.opacity(0.09))
            }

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

            if peak > 0.05, selection == nil, !nowNearPeak {
                PointMark(x: .value("Time", forecast.solarNoon), y: .value("UV", peak))
                    .symbolSize(0)
                    .annotation(position: .top, spacing: 6) {
                        Text("Peak \(peak.uvWhole)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
            }

            if let p = nowPoint {
                RuleMark(x: .value("Now", p.date))
                    .foregroundStyle(Color.primary.opacity(selection == nil ? 0.35 : 0.15))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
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
                RuleMark(x: .value("Selected", s.date))
                    .foregroundStyle(Color.primary.opacity(0.4))
                    .annotation(position: .top, spacing: 0,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        SelectionLabel(sample: s, showClearSky: !forecast.weather.isClearSky)
                    }
                PointMark(x: .value("Selected", s.date), y: .value("UV", s.uvIndex))
                    .symbol { Dot(color: UVRisk(uvIndex: s.uvIndex).color, size: 15) }
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...yMax)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: hourStride)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                AxisTick(length: 4, stroke: StrokeStyle(lineWidth: 0.5))
                // "8" / "8 AM" instead of "08".
                AxisValueLabel(format: .dateTime.hour(.defaultDigits(amPM: .abbreviated)))
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .stride(by: 2)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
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
            Text(crossing.date, format: .dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute())
        }
        .font(.caption2.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .accessibilityLabel("UV \(crossing.rising ? "reaches" : "drops below") 3 at \(crossing.date.formatted(date: .omitted, time: .shortened))")
    }
}

private struct SelectionLabel: View {
    let sample: DailyUVForecast.Sample
    let showClearSky: Bool

    var body: some View {
        let risk = UVRisk(uvIndex: sample.uvIndex)
        VStack(spacing: 2) {
            Text(sample.date, format: .dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute())
                .font(.caption2).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                Circle().fill(risk.color).frame(width: 7, height: 7)
                Text("UV \(sample.uvIndex.uvWhole) · \(risk.title)")
            }
            .font(.caption.bold())
            Text(detail)
                .font(.caption2).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }

    private var detail: String {
        var parts = ["\(sample.uvIndex.uvFormatted)"]
        if showClearSky { parts.append("clear sky \(sample.clearSkyUVIndex.uvFormatted)") }
        parts.append("sun \(Int(sample.solarElevation.rounded()))°")
        return parts.joined(separator: " · ")
    }
}
