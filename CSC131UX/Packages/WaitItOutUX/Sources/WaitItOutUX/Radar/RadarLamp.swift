import Foundation

/// One lamp of the radar's horizontal traffic light (Traffic Radar contract, section 4.3).
/// `allCases` is the order on screen, left to right: red, yellow, green. Exactly one lamp is
/// lit while traffic is known and none while it is unknown; the lit lamp is always a result of
/// `RadarReading.make`, never chosen by a view.
public enum RadarLamp: Equatable, Hashable, Sendable, CaseIterable {
    /// The primary zone is heavy.
    case red
    /// The primary zone is moderate.
    case yellow
    /// Traffic is known and nothing is congested in range.
    case green

    /// The lamp's colour, lit or dimmed: the existing lighting colours.
    public var tint: LightingTint {
        switch self {
        case .red: return .red
        case .yellow: return .yellow
        case .green: return .green
        }
    }

    /// The lamp's name in words, for the spoken description: "red", "yellow" or "green".
    public var name: String {
        switch self {
        case .red: return "red"
        case .yellow: return "yellow"
        case .green: return "green"
        }
    }

    /// The lamp a primary zone of this severity lights.
    public static func lamp(for severity: CongestionSeverity) -> RadarLamp {
        switch severity {
        case .moderate: return .yellow
        case .heavy: return .red
        }
    }
}
