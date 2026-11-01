import Foundation

// MARK: - Clear sky

/// Clear-sky (cloudless, clean air) UV index model.
///
/// Core: Madronich (2007), "Analytic formula for the clear-sky UV index",
/// Photochemistry and Photobiology 83:1537–1538:
///
///     UVI = 12.5 · μ₀^2.42 · (Ω / 300 DU)^-1.23
///
/// with μ₀ = cos(solar zenith angle) and Ω = total column ozone. The fit reproduces full
/// radiative-transfer results to within a few percent for SZA < ~75°.
///
/// Calibration: the constant 12.5 describes an idealised aerosol-free atmosphere. Against 898
/// cloud-free days measured by ARPANSA (13 stations, 2025) it overestimated by ~18 % at every
/// station and sun angle. That loss is background aerosol, which sits mostly in the lowest
/// kilometres, so it is modelled as an altitude-dependent transmission
///
///     T_aer(h) = 1 − a · exp(−h / H),   H = 2 km (aerosol scale height)
///
/// with `a` fitted on the ARPANSA data. At sea level T ≈ 0.85; at 3.5 km (Himalaya, Andes) most
/// aerosol is below and T ≈ 0.97. See Validation/RESULTS.md.
///
/// Extra corrections applied on top:
/// * Earth–sun distance (±3.4 % over the year): · (1 AU / r)²
/// * Altitude: Rayleigh/air-column effect, ~7 % per km.
public struct ClearSkyUVModel: Sendable, Equatable {
    /// Madronich (2007) constant for an aerosol-free atmosphere.
    public var scale: Double = 12.5
    public var cosineExponent: Double = 2.42
    public var ozoneExponent: Double = 1.23
    /// Fractional increase of UV per kilometre of altitude from the thinner air column.
    public var altitudeGainPerKm: Double = 0.07
    /// Background aerosol attenuation at sea level (fitted on ARPANSA ground measurements).
    public var aerosolAttenuationSeaLevel: Double = 0.187
    /// Aerosol scale height in metres.
    public var aerosolScaleHeight: Double = 2000

    public init() {}

    /// Background aerosol transmission at `altitudeMeters`.
    public func aerosolTransmission(altitudeMeters: Double) -> Double {
        1 - aerosolAttenuationSeaLevel * exp(-max(0, altitudeMeters) / aerosolScaleHeight)
    }

    public func uvIndex(cosZenith mu: Double, ozone: Double, altitudeMeters: Double, earthSunDistance: Double = 1) -> Double {
        guard mu > 0, ozone > 0 else { return 0 }
        let base = scale * pow(mu, cosineExponent) * pow(ozone / 300, -ozoneExponent)
        let distance = 1 / (earthSunDistance * earthSunDistance)
        let altitude = 1 + altitudeGainPerKm * max(0, altitudeMeters) / 1000
        return base * distance * altitude * aerosolTransmission(altitudeMeters: altitudeMeters)
    }
}

// MARK: - Weather (V2)

/// Cloud optical thickness class – determines how strongly a full cloud deck attenuates UV.
public enum CloudType: String, CaseIterable, Sendable, Codable, Identifiable {
    case thin     // cirrus, high thin veil
    case medium   // cumulus / altocumulus, broken clouds
    case thick    // stratus / nimbostratus, rain clouds

    public var id: String { rawValue }

    /// UV transmitted at 100 % cover is `1 - maxAttenuation`.
    public var maxAttenuation: Double {
        switch self {
        case .thin: return 0.20
        case .medium: return 0.55
        case .thick: return 0.85
        }
    }
}

/// Ground type – reflected UV adds to the downwelling irradiance through multiple scattering.
public enum SurfaceType: String, CaseIterable, Sendable, Codable, Identifiable {
    case grass, water, sand, snow

    public var id: String { rawValue }

    /// Typical erythemal UV albedo.
    public var albedo: Double {
        switch self {
        case .grass: return 0.02
        case .water: return 0.07
        case .sand: return 0.15
        case .snow: return 0.80
        }
    }
}

/// User-supplied atmospheric conditions. `.clearSky` reproduces the V1 behaviour.
public struct WeatherConditions: Sendable, Equatable, Codable {
    /// Fraction of the sky covered by cloud, 0…1.
    public var cloudCover: Double
    public var cloudType: CloudType
    /// Aerosol optical depth (~0.05 very clean, 0.3 hazy, 1+ smoke / heavy smog).
    public var aerosolOpticalDepth: Double
    public var surface: SurfaceType
    /// Total ozone in DU; `nil` uses the built-in climatology.
    public var ozoneOverride: Double?

    public init(cloudCover: Double = 0,
                cloudType: CloudType = .medium,
                aerosolOpticalDepth: Double = 0,
                surface: SurfaceType = .grass,
                ozoneOverride: Double? = nil) {
        self.cloudCover = cloudCover
        self.cloudType = cloudType
        self.aerosolOpticalDepth = aerosolOpticalDepth
        self.surface = surface
        self.ozoneOverride = ozoneOverride
    }

    public static let clearSky = WeatherConditions()

    /// Cloud modification factor (CMF), 0…1.
    ///
    /// Empirical form `1 − a·c^p` (cf. Kasten & Czeplak 1980; Josefsson 1986), with a UV-specific
    /// maximum attenuation `a` per cloud type and p = 2.5: scattered clouds barely reduce UV,
    /// most of the reduction happens as the sky closes up.
    public var cloudFactor: Double {
        let c = min(max(cloudCover, 0), 1)
        return 1 - cloudType.maxAttenuation * pow(c, 2.5)
    }

    /// Aerosol attenuation: ≈ −6 % at AOD 0.3, −22 % at AOD 1 (urban/absorbing aerosol is at the upper end).
    public var aerosolFactor: Double {
        exp(-0.25 * max(0, aerosolOpticalDepth))
    }

    /// Surface albedo enhancement `1 / (1 − A·s)` with UV sky spherical albedo s ≈ 0.3.
    /// Fresh snow ≈ +30 %, sand ≈ +5 %. Referenced to grass (factor 1 for grass).
    public var albedoFactor: Double {
        let s = 0.3
        return (1 - SurfaceType.grass.albedo * s) / (1 - surface.albedo * s)
    }

    /// Combined multiplicative factor applied to the clear-sky UV index.
    public var combinedFactor: Double { cloudFactor * aerosolFactor * albedoFactor }

    public var isClearSky: Bool { self == .clearSky }
}

// MARK: - Calculator

/// UV index for one instant.
public struct UVEstimate: Sendable, Equatable {
    public let date: Date
    public let sun: SolarPosition
    public let ozone: Double
    public let ozoneOrigin: OzoneOrigin
    /// Clear-sky UV index (V1).
    public let clearSkyUVIndex: Double
    /// UV index after applying `WeatherConditions` (V2). Equals `clearSkyUVIndex` for `.clearSky`.
    public let uvIndex: Double

    public var risk: UVRisk { UVRisk(uvIndex: uvIndex) }
}

public struct UVCalculator: Sendable {
    public var model: ClearSkyUVModel
    public var weather: WeatherConditions
    /// Cached downloaded ozone forecast; preferred over the climatology where it applies.
    public var ozoneForecast: OzoneForecast?

    public init(model: ClearSkyUVModel = .init(), weather: WeatherConditions = .clearSky,
                ozoneForecast: OzoneForecast? = nil) {
        self.model = model
        self.weather = weather
        self.ozoneForecast = ozoneForecast
    }

    /// Ozone used for `date`: manual override → cached forecast → climatology.
    public func ozone(at date: Date, location: GeoLocation) -> (value: Double, origin: OzoneOrigin) {
        if let manual = weather.ozoneOverride { return (manual, .manual) }
        if let f = ozoneForecast?.ozone(at: date, location: location) { return (f, .forecast) }
        return (OzoneClimatology.totalOzone(latitude: location.latitude, longitude: location.longitude, date: date), .climatology)
    }

    public func estimate(at date: Date, location: GeoLocation) -> UVEstimate {
        let sun = SolarCalculator.position(at: date, location: location)
        let (ozone, origin) = self.ozone(at: date, location: location)
        let clear = model.uvIndex(cosZenith: sun.cosZenith,
                                  ozone: ozone,
                                  altitudeMeters: location.altitude,
                                  earthSunDistance: sun.earthSunDistance)
        return UVEstimate(date: date, sun: sun, ozone: ozone, ozoneOrigin: origin,
                          clearSkyUVIndex: clear,
                          uvIndex: clear * weather.combinedFactor)
    }
}

// MARK: - Risk categories

/// WHO UV index exposure categories.
public enum UVRisk: Int, CaseIterable, Sendable, Comparable {
    case low, moderate, high, veryHigh, extreme

    /// Classified on the rounded value, as UV indices are reported as integers.
    public init(uvIndex: Double) {
        switch uvIndex.rounded() {
        case ..<3: self = .low
        case ..<6: self = .moderate
        case ..<8: self = .high
        case ..<11: self = .veryHigh
        default: self = .extreme
        }
    }

    /// Lower bound of the category (UV index).
    public var lowerBound: Double {
        switch self {
        case .low: return 0
        case .moderate: return 3
        case .high: return 6
        case .veryHigh: return 8
        case .extreme: return 11
        }
    }

    public var title: String {
        switch self {
        case .low: return "Low"
        case .moderate: return "Moderate"
        case .high: return "High"
        case .veryHigh: return "Very High"
        case .extreme: return "Extreme"
        }
    }

    public var advice: String {
        switch self {
        case .low: return "No protection needed."
        case .moderate: return "Seek shade around midday. Shirt, sunscreen and hat."
        case .high: return "Reduce time in the sun between 11 and 15. Sunscreen SPF 30+, hat, sunglasses."
        case .veryHigh: return "Avoid the midday sun. Shade, protective clothing, SPF 50+."
        case .extreme: return "Avoid being outside around midday. Full protection essential."
        }
    }

    public static func < (lhs: UVRisk, rhs: UVRisk) -> Bool { lhs.rawValue < rhs.rawValue }
}
