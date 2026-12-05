import Foundation

/// How far ahead the radar looks (Traffic Radar contract, sections 4.5 and 4.6): the presets,
/// the distance arcs of each, the automatic choice, and when the driver may change it. Pure;
/// every number of the contract's tables lives here and nowhere else.
public enum RadarRange {
    /// The ranges the driver can choose, in miles.
    public static let presets: [Double] = [1, 3, 5, 10, 15, 25]
    /// The range before anything is known, and the automatic range at a standstill.
    public static let defaultMiles: Double = 5
    /// The largest range. A zone further ahead than this never widens the automatic range.
    public static let maximumMiles: Double = 25
    /// Below this speed the vehicle counts as stopped and the driver may change the range.
    public static let stoppedBelowMph: Double = 3
    /// A speed band is left only when the speed is this far past its edge.
    public static let hysteresisMph: Double = 5

    /// One row of the automatic range's speed table: speeds from `lowerMph` up to, and not
    /// including, `upperMph` give `miles`.
    struct SpeedBand: Equatable, Sendable {
        /// The band's lower edge, which belongs to it.
        let lowerMph: Double
        /// The band's upper edge, which belongs to the next band.
        let upperMph: Double
        /// The range the band gives.
        let miles: Double
    }

    /// The contract's speed table: under 5 mph gives 5, under 25 gives 3, under 45 gives 5,
    /// under 60 gives 10, anything faster 15.
    static let speedBands: [SpeedBand] = [
        SpeedBand(lowerMph: 0, upperMph: 5, miles: 5),
        SpeedBand(lowerMph: 5, upperMph: 25, miles: 3),
        SpeedBand(lowerMph: 25, upperMph: 45, miles: 5),
        SpeedBand(lowerMph: 45, upperMph: 60, miles: 10),
        SpeedBand(lowerMph: 60, upperMph: .infinity, miles: 15)
    ]

    // MARK: Presets and arcs

    /// The preset closest to a number of miles; of two equally close, the smaller. A value
    /// that is not a number gives the default.
    public static func nearestPreset(to miles: Double) -> Double {
        guard !miles.isNaN else { return defaultMiles }
        var best = defaultMiles
        var bestGap = Double.infinity
        for preset in presets where abs(preset - miles) < bestGap {
            best = preset
            bestGap = abs(preset - miles)
        }
        return best
    }

    /// The smallest preset that reaches at least `miles`, or the largest preset when none does.
    public static func smallestPreset(covering miles: Double) -> Double {
        guard !miles.isNaN else { return defaultMiles }
        return presets.first(where: { $0 >= miles }) ?? maximumMiles
    }

    /// The distance arcs of a range, in miles from the vehicle, nearest first: the contract's
    /// table. A range that is not a preset gets the arcs of the nearest preset.
    public static func arcs(forRange miles: Double) -> [Double] {
        switch nearestPreset(to: miles) {
        case 1: return [0.25, 0.5, 0.75, 1]
        case 3: return [1, 2, 3]
        case 5: return [1, 2, 3, 4, 5]
        case 10: return [2, 4, 6, 8, 10]
        case 15: return [3, 6, 9, 12, 15]
        default: return [5, 10, 15, 20, 25]
        }
    }

    // MARK: Automatic

    /// The automatic range, by the contract's three rules in order.
    ///
    /// 1. From speed, through the speed table. An unknown speed is the slowest band and gives
    ///    5. `current` is the last pick, or `nil` the first time; its speed band is kept until
    ///    the speed is 5 mph past one of that band's edges, so the range does not flip back
    ///    and forth at an edge. The band is remembered on its own, apart from the range,
    ///    because two bands give 5 miles and rules 2 and 3 can change the range without the
    ///    speed changing. The memory lasts for the whole session: a new route or a new
    ///    range setting does not clear it.
    /// 2. When the nearest zone ahead (`nextZoneAheadMiles` from the vehicle) is beyond that
    ///    but within 25 miles, the smallest preset that reaches it.
    /// 3. Never more than the smallest preset that covers `remainingMiles`, the miles left on
    ///    the route. Pass `.infinity` when there is no route to cap by.
    ///
    /// Hand the answer back as `current` for the next pick.
    public static func automatic(speedMph: Double?, remainingMiles: Double, nextZoneAheadMiles: Double?, current: RadarAutoRange?) -> RadarAutoRange {
        let band = speedBand(speedMph: speedMph, current: current?.band)
        var miles = speedBands.indices.contains(band) ? speedBands[band].miles : defaultMiles
        if let nextZoneAheadMiles, nextZoneAheadMiles.isFinite, nextZoneAheadMiles > miles, nextZoneAheadMiles <= maximumMiles {
            miles = smallestPreset(covering: nextZoneAheadMiles)
        }
        let remaining = remainingMiles.isNaN ? 0 : max(0, remainingMiles)
        return RadarAutoRange(rangeMiles: min(miles, smallestPreset(covering: remaining)), band: band)
    }

    /// Rule 1 alone: the index in `speedBands` of the band a speed falls in, 0 for the
    /// slowest. A speed that is missing, negative or not a finite number is unknown and is the
    /// slowest band, whatever `current` is. `current` is the band of the last pick: it is kept
    /// until the speed is `hysteresisMph` past one of its edges. A `current` that is no band's
    /// index is ignored.
    static func speedBand(speedMph: Double?, current: Int?) -> Int {
        guard let speedMph, speedMph.isFinite, speedMph >= 0 else { return 0 }
        let plain = speedBands.firstIndex(where: { speedMph < $0.upperMph }) ?? speedBands.count - 1
        guard let current, speedBands.indices.contains(current) else { return plain }
        let held = speedBands[current]
        if speedMph <= held.lowerMph - hysteresisMph || speedMph >= held.upperMph + hysteresisMph {
            return plain
        }
        return current
    }

    /// The range in use for a preference: the fixed preset, or the automatic range's miles.
    /// `current` is the last automatic pick; a caller that needs the band for the next pick
    /// calls `automatic` itself.
    public static func resolve(
        preference: RadarRangePreference,
        speedMph: Double?,
        remainingMiles: Double,
        nextZoneAheadMiles: Double?,
        current: RadarAutoRange?
    ) -> Double {
        if let fixed = preference.fixedMiles {
            return fixed
        }
        return automatic(speedMph: speedMph, remainingMiles: remainingMiles, nextZoneAheadMiles: nextZoneAheadMiles, current: current).rangeMiles
    }

    // MARK: Changing the range

    /// True when the driver may change the range: only while stopped, which is a speed under
    /// 3 mph or no speed yet. While moving the control is disabled. `wasMoving` is what
    /// `isMoving` last answered in this session: a speed that is lost after the vehicle was
    /// moving keeps the control disabled until a speed under 3 mph is known.
    public static func canChange(speedMph: Double?, wasMoving: Bool = false) -> Bool {
        !isMoving(speedMph: speedMph, wasMoving: wasMoving)
    }

    /// Whether the vehicle counts as moving for the range control: a known speed of 3 mph or
    /// more. A speed that is missing, negative or not a finite number says nothing, so the
    /// last answer, `wasMoving`, stands. Hand the answer back as `wasMoving` next time; a new
    /// session starts from `false`.
    public static func isMoving(speedMph: Double?, wasMoving: Bool) -> Bool {
        guard let speedMph, speedMph.isFinite, speedMph >= 0 else { return wasMoving }
        return speedMph >= stoppedBelowMph
    }
}

/// What the automatic range picked (contract section 4.6). Hand it back as `current` for the
/// next pick: the range alone cannot say which speed band it came from, because two bands give
/// 5 miles and a zone ahead or a short route can change the range.
public struct RadarAutoRange: Equatable, Hashable, Sendable {
    /// The range in miles: always one of `RadarRange.presets`.
    public let rangeMiles: Double
    /// Which band of the speed table the pick came from, 0 for the slowest.
    public let band: Int

    /// A pick as given. `RadarRange.automatic` makes them.
    public init(rangeMiles: Double, band: Int) {
        self.rangeMiles = rangeMiles
        self.band = band
    }
}

/// The driver's range setting: Automatic, which is the default, or one of the presets. Stored
/// compactly as one short string, "auto" or the preset's miles such as "5", so it can be kept
/// in preferences and read back by either platform.
public enum RadarRangePreference: Equatable, Hashable, Sendable, RawRepresentable, Codable {
    /// The range follows the speed, the nearest zone ahead and the miles left.
    case automatic
    /// A fixed range in miles. Always read through `fixedMiles`, which keeps it to a preset.
    case fixed(Double)

    /// The stored spelling of Automatic.
    public static let automaticRawValue = "auto"

    /// Every choice in the order a picker shows them: Automatic, then the presets.
    public static let allOptions: [RadarRangePreference] = [.automatic] + RadarRange.presets.map(RadarRangePreference.fixed)

    /// Reads a stored value: "auto", or a preset's miles as a whole number. Anything else,
    /// including a number that is not a preset, is `nil`.
    public init?(rawValue: String) {
        if rawValue == Self.automaticRawValue {
            self = .automatic
            return
        }
        guard let miles = Int(rawValue), let preset = RadarRange.presets.first(where: { $0 == Double(miles) }) else {
            return nil
        }
        self = .fixed(preset)
    }

    /// The stored value: "auto", or the preset's miles such as "5".
    public var rawValue: String {
        guard let fixedMiles else { return Self.automaticRawValue }
        return String(Int(fixedMiles))
    }

    /// The fixed range in miles, kept to the nearest preset, or `nil` for Automatic.
    public var fixedMiles: Double? {
        switch self {
        case .automatic: return nil
        case .fixed(let miles): return RadarRange.nearestPreset(to: miles)
        }
    }

    /// True for Automatic.
    public var isAutomatic: Bool {
        fixedMiles == nil
    }

    /// The fixed preference for the preset nearest to a number of miles, so two preferences
    /// built this way are equal exactly when they mean the same preset.
    public static func preset(nearest miles: Double) -> RadarRangePreference {
        .fixed(RadarRange.nearestPreset(to: miles))
    }

    /// Decodes the one stored string. A spelling that is neither "auto" nor a preset is an
    /// error, which a tolerant reader such as the preferences turns into the default.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let stored = try container.decode(String.self)
        guard let preference = RadarRangePreference(rawValue: stored) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a radar range: \(stored)")
        }
        self = preference
    }

    /// Encodes the one stored string.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
