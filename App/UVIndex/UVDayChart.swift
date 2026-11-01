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
        .frame(height: 240)
        .accessibilityLabel("UV index over the day, peak \(forecast.peak.uvIndex.uvFormatted)")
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
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }
}
