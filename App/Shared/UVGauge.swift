import SwiftUI
import UVCore

/// The app icon's gauge: an open 260° arc over the UV scale (0…12+, WHO colours), filled up to
/// `value`, with the sun as the marker. Animatable: animate `value` and the fill and the marker move
/// together.
struct UVGauge: View {
    var value: Double
    var lineWidth: CGFloat = 14
    var showsMarker = true

    static let sweep = 260.0
    static let scaleMax = 12.0
    /// Extra gradient angle on both ends so the round caps keep the end colours
    /// (an angular gradient wraps around outside its range).
    private static let pad = 10.0

    private var fraction: Double { min(max(value, 0), Self.scaleMax) / Self.scaleMax }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let radius = (side - lineWidth) / 2
            let start = Self.pad / 360
            let arc = Self.sweep / 360

            ZStack {
                // Whole scale, faint, so the filled part reads as "how far up the scale".
                Circle().inset(by: lineWidth / 2)
                    .trim(from: start, to: start + arc)
                    .stroke(Self.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .opacity(0.22)
                Circle().inset(by: lineWidth / 2)
                    .trim(from: start, to: start + arc * fraction)
                    .stroke(Self.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))

                if showsMarker {
                    Circle()
                        .fill(RadialGradient(colors: [Color(red: 1, green: 0.96, blue: 0.72), .brandSun],
                                             center: .init(x: 0.45, y: 0.4), startRadius: 0, endRadius: lineWidth))
                        .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: max(1.5, lineWidth * 0.16)))
                        .frame(width: lineWidth * 1.7, height: lineWidth * 1.7)
                        .shadow(color: .black.opacity(0.3), radius: lineWidth * 0.25)
                        .offset(x: radius) // on the arc at 3 o'clock, then orbit the centre
                        .rotationEffect(.degrees(Self.pad + Self.sweep * fraction))
                }
            }
            .frame(width: side, height: side)
            // Gradient angle 0 = 3 o'clock; turn so the scale starts at the bottom left.
            .rotationEffect(.degrees(140 - Self.pad))
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// WHO colours placed at their UV values along the arc.
    static let gradient: AngularGradient = {
        let total = sweep + 2 * pad
        func at(_ uv: Double) -> Double { (pad + sweep * uv / scaleMax) / total }
        let stops: [Gradient.Stop] = [
            .init(color: UVRisk.low.color, location: 0),
            .init(color: UVRisk.low.color, location: at(1.5)),
            .init(color: UVRisk.moderate.color, location: at(4)),
            .init(color: UVRisk.high.color, location: at(6.5)),
            .init(color: UVRisk.veryHigh.color, location: at(9)),
            .init(color: UVRisk.extreme.color, location: at(11.3)),
            .init(color: UVRisk.extreme.color, location: 1),
        ]
        return AngularGradient(stops: stops, center: .center, startAngle: .degrees(0), endAngle: .degrees(total))
    }()
}
