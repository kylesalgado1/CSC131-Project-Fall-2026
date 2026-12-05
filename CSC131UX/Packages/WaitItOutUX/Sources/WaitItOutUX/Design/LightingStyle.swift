import SwiftUI

/// The one colour a lit indicator shows. Every lit part (ring, glow, inner illumination, clock
/// hands and ticks, the lit lamp) reads this single value; unlit and neutral parts use the
/// system's secondary gray, which no state colour feeds.
public enum LightingTint: Equatable, Sendable {
    /// #22C55E, the reference pure green.
    case green
    /// #EAB308.
    case yellow
    /// #EF4444.
    case red
    /// The system's secondary gray; adapts to light and dark mode.
    case neutral

    /// The sRGB value as 0xRRGGBB, or `nil` for the adaptive neutral gray.
    public var hex: UInt32? {
        switch self {
        case .green: return 0x22C55E
        case .yellow: return 0xEAB308
        case .red: return 0xEF4444
        case .neutral: return nil
        }
    }

    public var color: Color {
        guard let hex else { return Color.secondary }
        return Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

/// How the glow moves. Only brightness (glow opacity and shadow radius) ever animates, never
/// the colour.
public enum LightingMotion: Equatable, Sendable {
    /// Neutral: no animation, dim.
    case none
    /// Lit, no animation.
    case steady
    /// Symmetric ease-in-out swing.
    case breathe
    /// The same calm ease-in-out swing on its own period.
    case pulse
}

/// Everything a lit indicator needs for one state: the tint, the motion, its period, and the
/// glow's brightness range. Pure, so every state's colour and motion is tested. The values are
/// the shared lighting spec's table (section 1), identical on both platforms.
public struct LightingStyle: Equatable, Sendable {
    /// Names the state ("departure.prepare"). A change of identity replaces the indicator's
    /// animated subtree, so the previous loop and colour are gone on the next frame.
    public let identity: String
    public let tintKind: LightingTint
    public let motion: LightingMotion
    /// Seconds for a full bright-dim-bright cycle; `nil` without animation.
    public let period: TimeInterval?
    public let minGlowOpacity: Double
    public let maxGlowOpacity: Double

    /// The single colour source for every lit part.
    public var tint: Color {
        tintKind.color
    }

    /// True when the style loops at all.
    public var animates: Bool {
        motion == .breathe || motion == .pulse
    }

    /// True when the indicator should loop: an animated style without Reduce Motion.
    public func loops(reduceMotion: Bool) -> Bool {
        animates && !reduceMotion && period != nil
    }

    /// The glow opacity for one phase of the loop. Without a loop (Reduce Motion, a steady or
    /// neutral style) the glow stays at the top of the range.
    public func glowOpacity(isBright: Bool, reduceMotion: Bool) -> Double {
        guard loops(reduceMotion: reduceMotion) else { return maxGlowOpacity }
        return isBright ? maxGlowOpacity : minGlowOpacity
    }

    /// The departure signal's style.
    public static func departure(_ signal: DepartureSignal) -> LightingStyle {
        switch signal {
        case .wait:
            return LightingStyle(identity: "departure.wait", tintKind: .red, motion: .breathe, period: 4.0, minGlowOpacity: 0.40, maxGlowOpacity: 0.90)
        case .prepare:
            return LightingStyle(identity: "departure.prepare", tintKind: .yellow, motion: .pulse, period: 2.6, minGlowOpacity: 0.45, maxGlowOpacity: 1.00)
        case .leave:
            return LightingStyle(identity: "departure.leave", tintKind: .green, motion: .breathe, period: 3.0, minGlowOpacity: 0.50, maxGlowOpacity: 1.00)
        case .neutral:
            return neutral
        }
    }

    /// The traffic indicator's style; `nil` is the neutral indicator.
    public static func traffic(_ level: TrafficLevel?) -> LightingStyle {
        switch level {
        case .light:
            return LightingStyle(identity: "traffic.light", tintKind: .green, motion: .steady, period: nil, minGlowOpacity: 0.85, maxGlowOpacity: 0.85)
        case .moderate:
            return LightingStyle(identity: "traffic.moderate", tintKind: .yellow, motion: .breathe, period: 3.0, minGlowOpacity: 0.45, maxGlowOpacity: 0.95)
        case .heavy:
            return LightingStyle(identity: "traffic.heavy", tintKind: .red, motion: .pulse, period: 4.0, minGlowOpacity: 0.40, maxGlowOpacity: 1.00)
        case nil:
            return neutral
        }
    }

    /// Gray, no animation, a fixed dim glow.
    public static let neutral = LightingStyle(identity: "neutral", tintKind: .neutral, motion: .none, period: nil, minGlowOpacity: 0.2, maxGlowOpacity: 0.2)
}
