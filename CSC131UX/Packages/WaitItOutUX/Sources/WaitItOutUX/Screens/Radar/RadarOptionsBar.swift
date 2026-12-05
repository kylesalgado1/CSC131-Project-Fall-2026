import SwiftUI

/// The radar's compact options: the range (Automatic or a preset) and, when this device can
/// speak them, the voice alerts. Nothing here needs touching while driving: both controls work
/// only while the vehicle is stopped or no speed is known yet (Traffic Radar contract, section
/// 4.6). While it moves they are disabled and the note under them says so in words. They stay
/// disabled when the speed of a moving vehicle is lost, as in a tunnel, until a position
/// report says it has stopped: `presentation.canChangeRange` remembers that, and both controls
/// follow it and nothing else.
///
/// The note keeps its place while it is not shown, so the radar above does not shift when the
/// vehicle starts or stops.
struct RadarOptionsBar: View {
    /// What the radar shows, which says what is chosen and whether it may be changed.
    let presentation: RadarPresentation
    /// Chooses Automatic or a preset.
    let onRange: (RadarRangePreference) -> Void
    /// Turns voice alerts on or off.
    let onVoice: (Bool) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if dynamicTypeSize.isAccessibilitySize {
                stacked
            } else {
                // Side by side where both controls fit on one line, as they do without the
                // voice switch; otherwise stacked, so the range's name is never broken up.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.md) {
                        rangeControl
                        Spacer(minLength: Spacing.sm)
                        voiceControl
                    }
                    stacked
                }
            }
            Text(presentation.rangeLockNote ?? RadarText.rangeLockedNote)
                .font(.caption2)
                .foregroundStyle(RadarPalette.detail)
                .fixedSize(horizontal: false, vertical: true)
                .opacity(presentation.rangeLockNote == nil ? 0 : 1)
                .accessibilityHidden(presentation.rangeLockNote == nil)
                .accessibilityIdentifier(AccessibilityID.radarRangeLockNote)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.top, Spacing.xs)
        .padding(.bottom, Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RadarPalette.card, in: RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous).strokeBorder(RadarPalette.cardOutline, lineWidth: 1))
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            rangeControl
            voiceControl
        }
    }

    private var rangeControl: some View {
        HStack(spacing: Spacing.xs) {
            Text(RadarScreenText.rangeTitle)
                .font(.subheadline)
                .foregroundStyle(RadarPalette.detail)
                .accessibilityHidden(true)
            Picker(RadarScreenText.rangeTitle, selection: Binding(get: { presentation.rangePreference }, set: onRange)) {
                ForEach(RadarRangePreference.allOptions, id: \.self) { option in
                    Text(RadarScreenText.rangeOption(option)).tag(option)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .tint(RadarPalette.title)
            .fixedSize()
            .frame(minHeight: 44)
            .disabled(!presentation.canChangeRange)
            .accessibilityLabel(RadarScreenText.rangeTitle)
            .accessibilityValue(RadarScreenText.rangeValue(preference: presentation.rangePreference, rangeMiles: presentation.rangeMiles))
            .accessibilityIdentifier(AccessibilityID.radarRangePicker)
        }
    }

    /// The switch is offered only when the device can speak the alerts, so it is never a
    /// control that does nothing.
    @ViewBuilder
    private var voiceControl: some View {
        if presentation.canSpeakAlerts {
            Toggle(RadarScreenText.voiceTitle, isOn: Binding(get: { presentation.voiceAlertsEnabled }, set: onVoice))
                .font(.subheadline)
                .foregroundStyle(RadarPalette.detail)
                .fixedSize()
                .frame(minHeight: 44)
                .disabled(!presentation.canChangeRange)
                .accessibilityHint(RadarScreenText.voiceHint)
                .accessibilityIdentifier(AccessibilityID.radarVoiceToggle)
        }
    }
}
