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

    /// UV indices are reported rounded, so "UV 3" starts at 2.5: gridlines sit on the category
    /// boundaries of the rounded value and are labelled with the whole number.
    private static let threshold = 2.5
    private static let gridlines: [(value: Double, label: String)] = [(0, "0"), (2.5, "3"), (5.5, "6"), (7.5, "8"), (10.5, "11")]

    private static func gridLabel(_ value: Double?) -> String {
        gridlines.first { $0.value == value }?.label ?? ""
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

    /// Times where the UV index rises above / falls below 3 (window edges that aren't midnight).
    private var crossings: [Crossing] {
        forecast.protectionWindows.flatMap { w -> [Crossing] in
            var c: [Crossing] = []
            if w.start > domain.lowerBound { c.append(Crossing(date: w.start, rising: true)) }
            if w.end < domain.upperBound { c.append(Crossing(date: w.end, rising: false)) }
            return c
        }
    }

    var body: some View {
        Chart {
            ForEach(forecast.protectionWindows, id: \.start) { w in
                RectangleMark(xStart: .value("Start", max(w.start, domain.lowerBound)),
                              xEnd: .value("End", min(w.end, domain.upperBound)))
                    .foregroundStyle(UVRisk.moderate.color.opacity(0.16))
            }

            ForEach(samples) { s in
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
                ForEach(samples) { s in
                    LineMark(x: .value("Time", s.date), y: .value("UV", s.clearSkyUVIndex), series: .value("Series", "Clear sky"))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .foregroundStyle(.secondary)
                }
            }

            // UV 3 threshold and the moments the curve crosses it.
            if forecast.peak.uvIndex >= Self.threshold - 0.5 {
                RuleMark(y: .value("Protection threshold", Self.threshold))
                    .foregroundStyle(UVRisk.moderate.color.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            ForEach(crossings) { c in
                RuleMark(x: .value("Crossing", c.date), yStart: .value("UV", 0), yEnd: .value("UV", Self.threshold))
                    .foregroundStyle(UVRisk.moderate.color.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 2]))
                PointMark(x: .value("Crossing", c.date), y: .value("UV", Self.threshold))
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
                        Text(forecast.peak.uvIndex.uvWhole)
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                    }
            }

            if let now, selection == nil, domain.contains(now) {
                RuleMark(x: .value("Now", now))
                    .foregroundStyle(Color.primary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    .annotation(position: .top, alignment: .center) {
                        // Hidden near midday, where it would collide with the peak label.
                        if abs(now.timeIntervalSince(forecast.solarNoon)) > 3600 || forecast.peak.uvIndex < yMax * 0.6 {
                            Text("Now").font(.caption2).foregroundStyle(.secondary)
                        }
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
        .chartXScale(domain: domain)
        .chartYScale(domain: 0...yMax)
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: domain.upperBound.timeIntervalSince(domain.lowerBound) > 13 * 3600 ? 3 : 2)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.hour())
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: Self.gridlines.map { $0.value }.filter { $0 <= yMax }) { value in
                AxisGridLine()
                AxisValueLabel {
                    Text(Self.gridLabel(value.as(Double.self)))
                }
            }
        }
        .chartXSelection(value: $selection)
        .frame(height: 220)
        .accessibilityLabel("UV index over the day, peak \(forecast.peak.uvIndex.uvWhole) at \(forecast.solarNoon.formatted(date: .omitted, time: .shortened))")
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
