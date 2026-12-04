import SwiftUI
import UVCore

extension UVRisk {
    /// Localized category name (UVCore's `title` stays English for the command-line tools).
    var name: String {
        switch self {
        case .low: return String(localized: "Low")
        case .moderate: return String(localized: "Moderate")
        case .high: return String(localized: "High")
        case .veryHigh: return String(localized: "Very High")
        case .extreme: return String(localized: "Extreme")
        }
    }

    /// Localized protection advice (UVCore's `advice` stays English).
    var protectionAdvice: String {
        switch self {
        case .low: return String(localized: "No protection needed.")
        case .moderate: return String(localized: "Seek shade around midday. Shirt, sunscreen and hat.")
        case .high: return String(localized: "Limit time in the midday sun. Sunscreen SPF 30+, hat, sunglasses.")
        case .veryHigh: return String(localized: "Avoid the midday sun. Shade, protective clothing, SPF 50+.")
        case .extreme: return String(localized: "Avoid being outside around midday. Full protection essential.")
        }
    }

    /// WHO / Global Solar UV Index colour scale.
    var color: Color {
        switch self {
        case .low: return Color(red: 0.16, green: 0.58, blue: 0.00)       // #289500
        case .moderate: return Color(red: 0.97, green: 0.89, blue: 0.00)  // #F7E400
        case .high: return Color(red: 0.97, green: 0.35, blue: 0.00)      // #F85900
        case .veryHigh: return Color(red: 0.85, green: 0.00, blue: 0.11)  // #D8001D
        case .extreme: return Color(red: 0.42, green: 0.29, blue: 0.78)   // #6B49C8
        }
    }
}

extension Date {
    /// Axis hour without a leading zero: "8" in 24-hour regions, "8 AM" in 12-hour ones.
    var axisHour: String {
        switch Locale.current.hourCycle {
        case .zeroToEleven, .oneToTwelve:
            return formatted(.dateTime.hour())
        default:
            return String(Calendar.current.component(.hour, from: self))
        }
    }
}

// MARK: - Brand (from the app icon)

extension Color {
    /// Night-sky navy of the app icon (#0F1B3A → #25407D).
    static let brandNavy = Color(red: 0.059, green: 0.106, blue: 0.227)
    static let brandNavyLight = Color(red: 0.145, green: 0.251, blue: 0.490)
    /// Sun yellow of the icon's gauge marker.
    static let brandSun = Color(red: 1.0, green: 0.702, blue: 0.0)

    /// Main text on the brand background: navy in light mode, white in dark mode.
    static let brandInk = Color(UIColor { $0.userInterfaceStyle == .dark
        ? .white : UIColor(red: 0.059, green: 0.106, blue: 0.227, alpha: 1) })

    /// Label colour on prominent (accent-filled) buttons: the dark-mode accent is a light amber,
    /// so it needs navy text; the light-mode accent is a deep blue, so white.
    static let onAccent = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.059, green: 0.106, blue: 0.227, alpha: 1) : .white })
}

/// App and widget background: the icon's navy night sky in dark mode, a pale sky in light mode
/// (stays readable in bright sunlight), with a glow in the current UV risk colour at the top.
struct BrandBackground: View {
    let risk: UVRisk?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            LinearGradient(colors: dark
                           ? [.brandNavy, .brandNavyLight]
                           : [Color(red: 0.91, green: 0.93, blue: 0.97), Color(red: 0.97, green: 0.98, blue: 0.99)],
                           startPoint: .top, endPoint: .bottom)
            if let risk {
                LinearGradient(stops: [
                    .init(color: risk.color.opacity(dark ? 0.42 : 0.5), location: 0),
                    .init(color: risk.color.opacity(dark ? 0.12 : 0.16), location: 0.4),
                    .init(color: .clear, location: 0.75),
                ], startPoint: .top, endPoint: .bottom)
            }
        }
    }
}

enum UVGradient {
    /// Colour anchors at the middle of each WHO band, so the curve blends smoothly
    /// (the same placement as the app icon's gauge).
    private static let anchors: [(uv: Double, color: Color)] = [
        (0, UVRisk.low.color), (1.5, UVRisk.low.color), (4, UVRisk.moderate.color),
        (6.5, UVRisk.high.color), (9, UVRisk.veryHigh.color), (11.5, UVRisk.extreme.color),
    ]

    /// Scale colour at a UV value (interpolated between the anchors).
    static func color(at uv: Double) -> Color {
        guard let upper = anchors.firstIndex(where: { $0.uv >= uv }) else { return anchors.last!.color }
        guard upper > 0 else { return anchors[0].color }
        let a = anchors[upper - 1], b = anchors[upper]
        return a.color.mix(with: b.color, by: (uv - a.uv) / (b.uv - a.uv))
    }

    private static func stops(top: Double, opacity: (Double) -> Double) -> [Gradient.Stop] {
        let top = max(top, 0.1)
        var stops = anchors.filter { $0.uv < top }.map { a -> Gradient.Stop in
            let location = a.uv / top
            return .init(color: a.color.opacity(opacity(location)), location: location)
        }
        stops.append(.init(color: color(at: top).opacity(opacity(1)), location: 1))
        return stops
    }

    /// Vertical gradient for a mark whose bounding box spans 0…`peak` UV, so each height
    /// gets the colour of its UV level.
    static func forPeak(_ peak: Double) -> LinearGradient {
        LinearGradient(stops: stops(top: peak) { _ in 1 }, startPoint: .bottom, endPoint: .top)
    }

    /// Fill below the curve: the same colours, fading out towards the bottom.
    static func areaForPeak(_ peak: Double) -> LinearGradient {
        LinearGradient(stops: stops(top: peak) { 0.04 + 0.4 * $0 }, startPoint: .bottom, endPoint: .top)
    }
}

extension Double {
    /// One decimal, for detail views (chart selection, conditions sheet).
    var uvFormatted: String { formatted(.number.precision(.fractionLength(1))) }
    /// "50 %" / "50%" as usual for the user's language (0…1 → 0…100 %).
    var percent: String { formatted(.percent.precision(.fractionLength(0))) }
    /// Whole number, as the UV index is officially reported (WHO); matches `UVRisk`'s rounding.
    var uvWhole: String { String(Int(max(0, self).rounded())) }
}
