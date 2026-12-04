import SwiftUI

/// The radar's horizontal traffic light: the Blender housing with three lenses, red, yellow
/// and green from the leading edge (Traffic Radar contract, sections 4.3 and 6). Exactly one
/// lamp is lit while traffic is known; with unknown traffic none is, and all three stay
/// visible in their own dimmed colour.
///
/// Layering, per `design/radar/README.md`: the housing, then for each lamp its glow (lit lamp
/// only), its lens tinted in the lamp's colour, and the fixed gloss. The colour is a tint, so
/// one lens image serves every lamp and state. A change of state only fades opacities; no
/// image is swapped and no colour is crossfaded. With Reduce Motion the change is applied at
/// once.
///
/// The light is one accessibility element whose label says which lamp it draws lit, or that
/// none is (`RadarText.lampSentence`). The label is made here from the same `lamp` the lenses
/// are drawn from, so a UI test that reads it reads what this view was given, not what the
/// words beside it say. While VoiceOver is on the element is hidden, because the words beside
/// the light already say the lamp and it would be read twice.
struct RadarTrafficLight: View {
    /// The lit lamp, or `nil` when traffic is unknown and no lamp is lit.
    let lamp: RadarLamp?
    /// How much larger than its natural 240 by 72 points the light is drawn. The housing, the
    /// lenses and the glow scale as one unit.
    var scale: CGFloat = 1

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverIsOn

    /// A lit lens's opacity.
    static let litOpacity: Double = 1
    /// An unlit lens's opacity: dim, but still showing its own colour.
    static let unlitOpacity: Double = 0.22
    /// The lit lamp's glow opacity.
    static let glowOpacity: Double = 0.55
    /// How long a lamp takes to fade, in seconds.
    static let fadeSeconds: Double = 0.35

    /// The lamps with their lens centres, in the housing's order.
    static var lamps: [(lamp: RadarLamp, center: CGPoint)] {
        Array(zip(RadarLamp.allCases, RadarLightLayout.lensCenters)).map { (lamp: $0.0, center: $0.1) }
    }

    var body: some View {
        ZStack {
            Image("RadarLightHousing", bundle: .module)
            ForEach(Self.lamps, id: \.lamp) { item in
                lens(item.lamp)
                    .position(item.center)
            }
        }
        .frame(width: RadarLightLayout.housingWidth, height: RadarLightLayout.housingHeight)
        .animation(reduceMotion ? nil : .easeInOut(duration: Self.fadeSeconds), value: lamp)
        .scaleEffect(scale)
        .frame(width: RadarLightLayout.housingWidth * scale, height: RadarLightLayout.housingHeight * scale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RadarText.lampSentence(lamp))
        .accessibilityIdentifier(AccessibilityID.radarLight)
        .accessibilityHidden(voiceOverIsOn)
    }

    /// One lamp: glow, lens and gloss, centred on one point. The glow stays in the tree at
    /// zero opacity while the lamp is unlit, so lighting it is a fade and not an insertion.
    private func lens(_ item: RadarLamp) -> some View {
        let isLit = item == lamp
        return ZStack {
            Image("RadarLensGlow", bundle: .module)
                .renderingMode(.template)
                .foregroundStyle(item.tint.color)
                .opacity(isLit ? Self.glowOpacity : 0)
            Image("RadarLens", bundle: .module)
                .renderingMode(.template)
                .foregroundStyle(item.tint.color)
                .opacity(isLit ? Self.litOpacity : Self.unlitOpacity)
            Image("RadarLensGloss", bundle: .module)
        }
    }
}
