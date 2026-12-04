import SwiftUI

/// The Traffic Radar's colours. The radar is always drawn on its own dark navy background,
/// whatever the app's appearance, so none of these follows the colour scheme. The lamp and
/// congestion colours are the existing lighting colours (`LightingTint`); unknown traffic has
/// its own light grays here, because `LightingTint.neutral` follows the colour scheme and
/// unknown must never read as green.
enum RadarPalette {
    /// The top of the background, #0B1220.
    static let backgroundTop = rgb(0x0B1220)
    /// The bottom of the background, #0F1A2B.
    static let backgroundBottom = rgb(0x0F1A2B)
    /// The app name and the road name.
    static let title = Color.white
    /// The small heading over the road name and the labels under the radar.
    static let heading = rgb(0x9AA6B8)
    /// The detail line.
    static let detail = rgb(0xAEB8C7)
    /// The distance line while traffic is unknown: a neutral light gray, never green.
    static let unknownDistance = rgb(0xD5DAE2)
    /// The route while traffic is unknown.
    static let unknownRoute = rgb(0x8E98A8)
    /// The dashed distance arcs.
    static let arc = rgb(0x5C6B84)
    /// The distance arcs' labels.
    static let arcLabel = rgb(0x93A1B8)
    /// The cards the options and the simulated drive's controls sit on.
    static let card = Color.white.opacity(0.06)
    /// The outline of those cards.
    static let cardOutline = Color.white.opacity(0.10)

    /// The colour of a stretch of the route.
    static func color(for tone: RadarScene.Tone) -> Color {
        switch tone {
        case .clear, .moderate, .heavy: return tone.tint.color
        case .unknown: return unknownRoute
        }
    }

    /// The colour of the distance line: the lit lamp's colour, or the neutral light gray when
    /// no lamp is lit.
    static func distanceColor(for lamp: RadarLamp?) -> Color {
        lamp?.tint.color ?? unknownDistance
    }

    /// A congestion marker's colour.
    static func color(for severity: CongestionSeverity) -> Color {
        severity.tint.color
    }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}
