#if DEBUG
import SwiftUI

/// The simulated drive's controls (Traffic Radar contract, section 7.1). Development builds
/// only: the whole file is compiled out of a release build, and `TrafficRadarScreen` shows the
/// panel only for a simulation session, which exists only in the Demo data mode. It cannot be
/// reached from a live session.
///
/// The panel drives the same engine a real drive does, through the model's simulation
/// functions, and decides nothing itself. Its title says what it is, and everything it changes
/// stays labeled "Simulated drive, not live traffic" on the radar above. It starts collapsed
/// to its title, so the radar keeps the screen.
@MainActor
struct RadarSimulationPanel: View {
    let model: WaitItOutModel
    /// The simulated drive as it stands.
    let controls: RadarPresentation.SimulationControls
    /// The range setting, which the simulated drive shares with a real one.
    let rangePreference: RadarRangePreference
    /// False while the simulated vehicle moves: the range is not changed while driving.
    let canChangeRange: Bool
    /// The most height the open panel takes before its controls scroll.
    let maxHeight: CGFloat

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            header
            if isExpanded {
                ViewThatFits(in: .vertical) {
                    controlStack
                    ScrollView {
                        controlStack
                    }
                }
                .frame(maxHeight: max(0, maxHeight))
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: 560)
        .background(RadarPalette.backgroundBottom, in: RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous).strokeBorder(PrototypeColor.demo.opacity(0.5), lineWidth: 1))
        .padding(.horizontal, Spacing.md)
        .padding(.bottom, Spacing.xs)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.radarSimulation(.panel))
    }

    /// The title, which opens and closes the controls, with where the drive is.
    private var header: some View {
        Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: Spacing.sm) {
                Text(RadarScreenText.simulationTitle)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PrototypeColor.demo)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .layoutPriority(1)
                Spacer(minLength: Spacing.xs)
                if !isExpanded {
                    Text(RadarScreenText.simulationProgress(miles: controls.progressMiles, routeMiles: controls.routeMiles))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(RadarPalette.detail)
                        .lineLimit(1)
                        .fixedSize()
                        .layoutPriority(2)
                }
                Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(RadarPalette.detail)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(RadarScreenText.simulationToggleHint)
        .accessibilityValue(isExpanded ? "Open" : "Closed")
        .accessibilityIdentifier(AccessibilityID.radarSimulation(.toggle))
    }

    private var controlStack: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            transport
            HStack(spacing: Spacing.sm) {
                Text(RadarScreenText.simulationProgress(miles: controls.progressMiles, routeMiles: controls.routeMiles))
                    .monospacedDigit()
                    .accessibilityIdentifier(AccessibilityID.radarSimulation(.progress))
                Slider(
                    value: Binding(get: { controls.progressMiles }, set: { model.scrubRadarSimulation(toMiles: $0) }),
                    in: 0...max(controls.routeMiles, controls.stepMiles)
                )
                .accessibilityLabel("Progress")
                .accessibilityValue(RadarScreenText.simulationProgress(miles: controls.progressMiles, routeMiles: controls.routeMiles))
                .accessibilityIdentifier(AccessibilityID.radarSimulation(.scrubber))
            }
            speed
            pickers
            zones
            switches
        }
        .font(.footnote)
        .foregroundStyle(RadarPalette.detail)
        .tint(PrototypeColor.demo)
    }

    private var transport: some View {
        HStack(spacing: Spacing.sm) {
            if controls.isRunning {
                Button(RadarScreenText.simulationPause) {
                    model.pauseRadarSimulation()
                }
                .accessibilityIdentifier(AccessibilityID.radarSimulation(.pause))
            } else {
                Button(RadarScreenText.simulationStart) {
                    model.startRadarSimulation()
                }
                .accessibilityIdentifier(AccessibilityID.radarSimulation(.start))
            }
            Button(RadarScreenText.simulationStep(miles: controls.stepMiles)) {
                model.stepRadarSimulation()
            }
            .accessibilityIdentifier(AccessibilityID.radarSimulation(.step))
            Button(RadarScreenText.simulationReset) {
                model.resetRadarSimulation()
            }
            .accessibilityIdentifier(AccessibilityID.radarSimulation(.reset))
            Button(RadarScreenText.simulationRecalculate) {
                model.recalculateRadarSimulation()
            }
            .accessibilityIdentifier(AccessibilityID.radarSimulation(.recalculate))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private var speed: some View {
        HStack(spacing: Spacing.sm) {
            Text(RadarScreenText.simulationSpeed(mph: controls.speedMph))
                .monospacedDigit()
                .accessibilityHidden(true)
            Slider(
                value: Binding(get: { controls.speedMph }, set: { model.setRadarSimulationSpeed(mph: $0) }),
                in: 0...max(controls.maximumSpeedMph, 1),
                step: 5
            )
            .accessibilityLabel("Speed")
            .accessibilityValue(RadarScreenText.simulationSpeed(mph: controls.speedMph))
            .accessibilityIdentifier(AccessibilityID.radarSimulation(.speed))
        }
    }

    private var pickers: some View {
        HStack(spacing: Spacing.sm) {
            Text(RadarScreenText.simulationTimeScaleTitle)
                .accessibilityHidden(true)
            Picker(RadarScreenText.simulationTimeScaleTitle, selection: Binding(get: { controls.timeScale }, set: { model.setRadarSimulationTimeScale($0) })) {
                ForEach(controls.timeScales, id: \.self) { scale in
                    Text(RadarScreenText.simulationTimeScale(scale)).tag(scale)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier(AccessibilityID.radarSimulation(.timeScale))
            Text(RadarScreenText.simulationRangeTitle)
                .accessibilityHidden(true)
            Picker(RadarScreenText.simulationRangeTitle, selection: Binding(get: { rangePreference }, set: { model.setRadarRangePreference($0) })) {
                ForEach(RadarRangePreference.allOptions, id: \.self) { option in
                    Text(RadarScreenText.rangeOption(option)).tag(option)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .disabled(!canChangeRange)
            .accessibilityLabel(RadarScreenText.simulationRangeTitle)
            .accessibilityIdentifier(AccessibilityID.radarSimulation(.range))
        }
    }

    private var zones: some View {
        HStack(spacing: Spacing.sm) {
            Text(RadarScreenText.simulationZonesTitle)
                .accessibilityHidden(true)
            ForEach(controls.zones) { zone in
                Button(RadarScreenText.simulationZone(zone)) {
                    model.cycleRadarSimulationZone(id: zone.id)
                }
                .accessibilityIdentifier(AccessibilityID.radarSimulationZone(zone.id))
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private var switches: some View {
        VStack(spacing: Spacing.xs) {
            Toggle(RadarScreenText.simulationCongestion, isOn: Binding(get: { controls.isCongestionOn }, set: { model.setRadarSimulationCongestion(on: $0) }))
                .accessibilityIdentifier(AccessibilityID.radarSimulation(.congestion))
            Toggle(RadarScreenText.simulationTrafficAvailable, isOn: Binding(get: { controls.isTrafficAvailable }, set: { model.setRadarSimulationTrafficAvailable($0) }))
                .accessibilityIdentifier(AccessibilityID.radarSimulation(.trafficAvailable))
        }
    }
}
#endif
