import SwiftUI

/// The radar's four lines of words (Traffic Radar contract, section 4.4): the small heading,
/// the road name, the distance line in the lit lamp's colour, and the detail line. Large and
/// high in contrast, because they are read at a glance. The road name may wrap to two lines
/// and shrink a little; the distance line always wraps in full and is never cut short. With
/// unknown traffic the distance line is a neutral light gray, never green.
///
/// For VoiceOver the block is one element that reads `spokenDescription`: the lamp in words,
/// the four lines and the source note. It posts no announcement when it changes; alerts are
/// the voice alerts' job. While VoiceOver is off the four lines stay separate elements with
/// their own identifiers, which is what the UI tests read.
struct RadarReadingBlock: View {
    /// The lamp and the four lines.
    let reading: RadarReading
    /// The whole reading as VoiceOver says it, source note included.
    let spokenDescription: String

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverIsOn

    var body: some View {
        VStack(spacing: Spacing.xs) {
            Text(reading.heading)
                .font(.footnote.weight(.semibold))
                .tracking(1.6)
                .foregroundStyle(RadarPalette.heading)
                .accessibilityIdentifier(AccessibilityID.radarHeading)
            Text(reading.title)
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(RadarPalette.title)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .accessibilityIdentifier(AccessibilityID.radarTitle)
            Text(reading.distanceLine)
                .font(.title2.weight(.bold))
                .foregroundStyle(RadarPalette.distanceColor(for: reading.lamp))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AccessibilityID.radarDistance)
            Text(reading.detail)
                .font(.callout)
                .foregroundStyle(RadarPalette.detail)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AccessibilityID.radarDetail)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: voiceOverIsOn ? .ignore : .contain)
        .accessibilityLabel(spokenDescription)
        .accessibilityIdentifier(AccessibilityID.radarReading)
    }
}
