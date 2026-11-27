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
