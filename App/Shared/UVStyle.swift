import SwiftUI
import UVCore

extension UVRisk {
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
    /// Vertical gradient for a mark whose bounding box spans 0…`peak` UV, so each height
    /// gets the colour of its absolute UV category.
    static func forPeak(_ peak: Double) -> LinearGradient {
        let top = max(peak, 0.1)
        var stops: [Gradient.Stop] = []
        for risk in UVRisk.allCases {
            // Soft 0.5-wide blend just below each category boundary.
            let start = max(0, risk.lowerBound - 0.5)
            guard start < top else { break }
            if risk != .low {
                stops.append(.init(color: UVRisk(rawValue: risk.rawValue - 1)!.color, location: start / top))
            }
            stops.append(.init(color: risk.color, location: min(risk.lowerBound, top) / top))
        }
        stops.append(.init(color: UVRisk(uvIndex: peak).color, location: 1))
        return LinearGradient(gradient: Gradient(stops: stops), startPoint: .bottom, endPoint: .top)
    }
}

extension Double {
    /// One decimal, for detail views (chart selection, conditions sheet).
    var uvFormatted: String { String(format: "%.1f", self) }
    /// Whole number, as the UV index is officially reported (WHO); matches `UVRisk`'s rounding.
    var uvWhole: String { String(Int(max(0, self).rounded())) }
}
