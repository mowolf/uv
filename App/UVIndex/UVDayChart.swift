import Charts
import SwiftUI
import UVCore

/// Daily UV index curve. Coloured area = UV with current weather inputs,
/// dashed line = clear-sky reference (only shown when weather reduces/enhances UV).
struct UVDayChart: View {
    let forecast: DailyUVForecast
    let now: Date?

    @State private var selection: Date?

    private var yMax: Double { max(8, (max(forecast.peak.uvIndex, forecast.peak.clearSkyUVIndex) + 1).rounded(.up)) }

    private var selectedSample: DailyUVForecast.Sample? {
        guard let selection else { return nil }
        return forecast.samples.min { abs($0.date.timeIntervalSince(selection)) < abs($1.date.timeIntervalSince(selection)) }
    }

    /// Times where the UV index rises above / falls below 3 (window edges that aren't midnight).
    private var crossings: [Crossing] {
        forecast.protectionWindows.flatMap { w -> [Crossing] in
            var c: [Crossing] = []
            if w.start > forecast.dayStart { c.append(Crossing(date: w.start, rising: true)) }
            if w.end < forecast.dayEnd { c.append(Crossing(date: w.end, rising: false)) }
            return c
        }
    }

    var body: some View {
        Chart {
            ForEach(forecast.protectionWindows, id: \.start) { w in
                RectangleMark(xStart: .value("Start", w.start), xEnd: .value("End", w.end))
                    .foregroundStyle(Color.orange.opacity(0.07))
            }

            ForEach(forecast.samples) { s in
                AreaMark(x: .value("Time", s.date), y: .value("UV", s.uvIndex))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(UVGradient.forPeak(forecast.peak.uvIndex))
                    .opacity(0.35)
                LineMark(x: .value("Time", s.date), y: .value("UV", s.uvIndex), series: .value("Series", "UV"))
                    .interpolationMethod(.monotone)
                    .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                    .foregroundStyle(UVGradient.forPeak(forecast.peak.uvIndex))
            }

            if !forecast.weather.isClearSky {
                ForEach(forecast.samples) { s in
                    LineMark(x: .value("Time", s.date), y: .value("UV", s.clearSkyUVIndex), series: .value("Series", "Clear sky"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .foregroundStyle(.secondary)
                }
            }

            // UV = 3 threshold and the moments the curve crosses it.
            if forecast.peak.uvIndex >= 2.5 {
                RuleMark(y: .value("Protection threshold", 3))
                    .foregroundStyle(UVRisk.moderate.color.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            ForEach(crossings) { c in
                RuleMark(x: .value("Crossing", c.date), yStart: .value("UV", 0), yEnd: .value("UV", 3))
                    .foregroundStyle(UVRisk.moderate.color.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                PointMark(x: .value("Crossing", c.date), y: .value("UV", 3))
                    .symbolSize(40)
                    .foregroundStyle(UVRisk.moderate.color)
                    .annotation(position: c.rising ? .topLeading : .topTrailing, spacing: 2) {
                        if selection == nil { CrossingLabel(crossing: c) }
                    }
            }

            if forecast.peak.uvIndex > 0.05 {
                PointMark(x: .value("Time", forecast.solarNoon), y: .value("UV", forecast.peak.uvIndex))
                    .symbolSize(50)
                    .foregroundStyle(forecast.peak.risk.color)
                    .annotation(position: .top, spacing: 4) {
                        Text(forecast.peak.uvIndex.uvFormatted)
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                    }
            }

            if let now, selection == nil {
                RuleMark(x: .value("Now", now))
                    .foregroundStyle(Color.primary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .annotation(position: .top, alignment: .center) {
                        Text("Now").font(.caption2).foregroundStyle(.secondary)
                    }
            }

            if let s = selectedSample {
                RuleMark(x: .value("Selected", s.date))
                    .foregroundStyle(Color.primary.opacity(0.3))
                    .annotation(position: .top, spacing: 0,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        SelectionLabel(sample: s, showClearSky: !forecast.weather.isClearSky)
                    }
                PointMark(x: .value("Selected", s.date), y: .value("UV", s.uvIndex))
                    .foregroundStyle(UVRisk(uvIndex: s.uvIndex).color)
            }
        }
        .chartXScale(domain: forecast.dayStart...forecast.dayEnd)
        .chartYScale(domain: 0...yMax)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour())
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: [0.0, 3, 6, 8, 11].filter { $0 <= yMax }) { _ in
                AxisGridLine()
                AxisValueLabel()
            }
        }
        .chartXSelection(value: $selection)
        .frame(height: 220)
        .accessibilityLabel("UV index over the day, peak \(forecast.peak.uvIndex.uvFormatted)")
    }
}

struct Crossing: Identifiable {
    let date: Date
    let rising: Bool
    var id: Date { date }
}

private struct CrossingLabel: View {
    let crossing: Crossing

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: crossing.rising ? "arrow.up.right" : "arrow.down.right")
            Text(crossing.date, format: .dateTime.hour().minute())
        }
        .font(.caption2.weight(.semibold))
        .monospacedDigit()
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .glassEffect(.regular.tint(UVRisk.moderate.color.opacity(0.35)), in: .capsule)
        .accessibilityLabel("UV \(crossing.rising ? "rises above" : "falls below") 3 at \(crossing.date.formatted(date: .omitted, time: .shortened))")
    }
}

private struct SelectionLabel: View {
    let sample: DailyUVForecast.Sample
    let showClearSky: Bool

    var body: some View {
        VStack(spacing: 2) {
            Text(sample.date, format: .dateTime.hour().minute())
                .font(.caption2).foregroundStyle(.secondary)
            Text("UV \(sample.uvIndex.uvFormatted)")
                .font(.caption.bold())
            if showClearSky {
                Text("clear \(sample.clearSkyUVIndex.uvFormatted)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Text("sun \(Int(sample.solarElevation.rounded()))°")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(6)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }
}
