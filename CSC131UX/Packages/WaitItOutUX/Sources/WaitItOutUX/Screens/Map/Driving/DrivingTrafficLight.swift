import SwiftUI

/// The driving map's small vertical traffic light (Traffic Radar contract, sections 4.8 and 6):
/// the compact Blender housing with three lenses, red on top, yellow in the middle and green at
/// the bottom (`RadarLamp.allCases` order, top down). The lenses are the radar's one lens image
/// drawn at the compact size and tinted in code, as in `RadarTrafficLight`: exactly one lamp is
/// lit while traffic is known, none while it is unknown, and the unlit lamps stay visible in
/// their own dimmed colour. A change only fades opacities over `RadarTrafficLight.fadeSeconds`;
/// with Reduce Motion it is applied at once. Nothing flashes or loops.
///
/// The light is drawn for the eye only: the words beside it (`DrivingLightCard`) carry the
/// lamp in their spoken label, so it is not read twice.
struct DrivingTrafficLight: View {
    /// The lit lamp, or `nil` when traffic is unknown and every lamp is dim.
    let lamp: RadarLamp?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The lamps with their lens centres in the compact housing, top down.
    static var lamps: [(lamp: RadarLamp, center: CGPoint)] {
        Array(zip(RadarLamp.allCases, RadarLightLayout.compactLensCenters)).map { (lamp: $0.0, center: $0.1) }
    }

    var body: some View {
        ZStack {
            Image("RadarLightHousingCompact", bundle: .module)
                .resizable()
                .frame(width: RadarLightLayout.compactHousingWidth, height: RadarLightLayout.compactHousingHeight)
            ForEach(Self.lamps, id: \.lamp) { item in
                lens(item.lamp)
                    .position(item.center)
            }
        }
        .frame(width: RadarLightLayout.compactHousingWidth, height: RadarLightLayout.compactHousingHeight)
        .animation(reduceMotion ? nil : .easeInOut(duration: RadarTrafficLight.fadeSeconds), value: lamp)
        .accessibilityHidden(true)
    }

    /// One lamp: glow, lens and gloss, centred on one point. The glow is drawn at
    /// `compactGlowSize`, a halo just outside the lens that fades before the next one, and stays
    /// in the tree at zero opacity while the lamp is unlit, so lighting it is a fade.
    private func lens(_ item: RadarLamp) -> some View {
        let isLit = item == lamp
        let lensSide = RadarLightLayout.compactLensSize
        let glowSide = RadarLightLayout.compactGlowSize
        return ZStack {
            Image("RadarLensGlow", bundle: .module)
                .renderingMode(.template)
                .resizable()
                .frame(width: glowSide, height: glowSide)
                .foregroundStyle(item.tint.color)
                .opacity(isLit ? RadarTrafficLight.glowOpacity : 0)
            Image("RadarLens", bundle: .module)
                .renderingMode(.template)
                .resizable()
                .frame(width: lensSide, height: lensSide)
                .foregroundStyle(item.tint.color)
                .opacity(isLit ? RadarTrafficLight.litOpacity : RadarTrafficLight.unlitOpacity)
            Image("RadarLensGloss", bundle: .module)
                .resizable()
                .frame(width: lensSide, height: lensSide)
        }
    }
}

/// The light on the right edge with its two lines beside it: the road, then the short status
/// ("Moderate · 8.4 mi ahead"), and under it why traffic is unknown when it is. The words sit
/// on a small dark card on the light's leading side, so the right edge keeps the light itself.
/// One accessibility element whose label says the lamp in words, then the lines.
struct DrivingLightCard: View {
    let light: DrivingLight

    /// The widest the words are drawn, so the card stays clear of the route ahead, which the
    /// driving camera keeps a little left of the middle (`DrivingCamera.lateralMeters`).
    static let maximumTextWidth: CGFloat = 124

    /// The status on two lines, the reading and then its distance ("Moderate" over
    /// "8.4 mi ahead"), so the card stays narrow. The words are the light's own.
    static func statusLines(_ status: String) -> String {
        status.replacingOccurrences(of: " · ", with: "\n")
    }

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.sm) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(light.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier(AccessibilityID.drivingLightTitle)
                Text(Self.statusLines(light.status))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(RadarPalette.distanceColor(for: light.lamp))
                    .lineLimit(4)
                    .minimumScaleFactor(0.8)
                    .accessibilityIdentifier(AccessibilityID.drivingLightStatus)
                if let reason = light.reason {
                    Text(reason)
                        .font(.caption2)
                        .foregroundStyle(RadarPalette.detail)
                        .lineLimit(3)
                        .accessibilityIdentifier(AccessibilityID.drivingLightReason)
                }
            }
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: Self.maximumTextWidth, alignment: .trailing)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs + 2)
            .background(RadarPalette.backgroundTop.opacity(0.86), in: RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            DrivingTrafficLight(lamp: light.lamp)
                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
        }
        .dynamicTypeSize(...DrivingLayout.largestTextSize)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(light.accessibilityLabel)
        .accessibilityIdentifier(AccessibilityID.drivingLight)
    }
}
