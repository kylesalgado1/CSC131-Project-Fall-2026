import SwiftUI

/// The Traffic Radar (contract in `docs/TRAFFIC_RADAR.md`): what is ahead on the route while
/// driving. Top to bottom: the app name with the close button, the horizontal traffic light,
/// the four lines of words, the radar scope with its range label and source note, and a
/// compact options area. It is always drawn on its own dark navy background, whatever the
/// app's appearance.
///
/// The app name, the close button and, for a simulated drive or the backend's test data, the
/// line that says so are pinned above everything that scrolls. At the largest text sizes the
/// rest scrolls, and the note under the radar is then out of sight; the pinned line is not,
/// so a made-up value is never on screen without its label.
///
/// The radar is an awareness aid for road congestion that a traffic service reported. It does
/// not see the road, and nothing on this screen says or implies that it does. Unknown traffic
/// is said in words and drawn gray, never shown as clear. Nothing needs touching while driving.
///
/// The screen places `model.radarPresentation` and decides nothing. It opens the radar when it
/// appears, closes it when it goes away, and owns the one clock: a task that calls
/// `radarTick(at:)` about ten times a second for the simulated drive and once a second for a
/// real one, and ends with the screen. It tells the model whenever the app becomes active or
/// stops being active, which is what the model keeps the display awake by, and what makes a
/// real drive ask for location access again when an access given once has run out. In the
/// Demo data mode the session is the simulated
/// drive, labeled as one; a development build adds its control panel, and any other build
/// starts the drive by itself.
@MainActor
public struct TrafficRadarScreen: View {
    let model: WaitItOutModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    /// The light grows with the text size, up to `maximumLightScale`.
    @ScaledMetric(relativeTo: .title2) private var scaledLight: CGFloat = 1

    /// The seconds between two clock ticks of the simulated drive.
    static let simulationTickSeconds: Double = 0.1
    /// The seconds between two clock ticks of a real drive.
    static let liveTickSeconds: Double = 1
    /// The scope is never shorter than this; a screen too short for it scrolls instead.
    static let minimumScopeHeight: CGFloat = 250
    /// The least the app name shrinks to beside the close button before it is cut short.
    static let minimumTitleScale: CGFloat = 0.5
    /// The most the traffic light grows with the text size.
    static let maximumLightScale: CGFloat = 1.35
    /// The widest the portrait column and the lines pinned above it are drawn.
    static let maximumColumnWidth: CGFloat = 640
    /// The most of the screen's height the simulated drive's open panel takes.
    static let panelHeightFraction: CGFloat = 0.42

    /// The simulated drive's panel exists only in a development build.
    static var showsSimulationPanel: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// What drives the clock task: it starts again when the kind of session or the scene's
    /// phase changes, and does not run without a session or in the background.
    private struct ClockKey: Equatable {
        let mode: RadarPresentation.Mode?
        let isActive: Bool
    }

    public init(model: WaitItOutModel) {
        self.model = model
    }

    public var body: some View {
        let presentation = model.radarPresentation
        GeometryReader { screen in
            let isWide = screen.size.width > screen.size.height
            VStack(spacing: 0) {
                // Pinned: outside every scroll view, so the way out and the label of made-up
                // traffic stay on screen at any text size.
                VStack(spacing: Spacing.xs) {
                    header
                    dataLabel(presentation)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, isWide ? Spacing.xs : Spacing.md)
                .frame(maxWidth: isWide ? .infinity : Self.maximumColumnWidth)
                // The inner reader measures the room left between the pinned lines and the
                // simulated drive's panel, so the column fills exactly what is visible. The
                // screen's own shape picks the layout, so opening the panel never changes it.
                GeometryReader { proxy in
                    if isWide {
                        wide(presentation, size: proxy.size)
                    } else {
                        tall(presentation, size: proxy.size)
                    }
                }
                simulationPanel(presentation, height: screen.size.height)
            }
        }
        .background {
            LinearGradient(colors: [RadarPalette.backgroundTop, RadarPalette.backgroundBottom], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.radarScreen)
        .onAppear {
            model.openRadar()
            if !Self.showsSimulationPanel {
                // Without the panel nothing else could start the simulated drive. Outside a
                // simulation session this does nothing.
                model.startRadarSimulation()
            }
        }
        .onDisappear {
            model.closeRadar()
        }
        .onChange(of: presentation == nil) { _, isClosed in
            // The session ended under the screen, for example because the data source changed.
            if isClosed {
                dismiss()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Every change, in both directions. Closed, the model does nothing with it.
            model.radarAppActivityDidChange(isActive: phase == .active)
        }
        .task(id: ClockKey(mode: presentation?.mode, isActive: scenePhase == .active)) {
            await runClock(mode: presentation?.mode, isActive: scenePhase == .active)
        }
    }

    // MARK: Layouts

    /// Portrait: one column under the pinned lines, with the scope taking all the height that
    /// is left. When the column is taller than that room, as at the largest text sizes, it
    /// scrolls.
    private func tall(_ presentation: RadarPresentation?, size: CGSize) -> some View {
        ScrollView {
            VStack(spacing: Spacing.md) {
                RadarTrafficLight(lamp: presentation?.lamp, scale: lightScale)
                readingBlock(presentation)
                if let presentation {
                    scope(presentation)
                        .frame(minHeight: Self.minimumScopeHeight, maxHeight: .infinity)
                    VStack(spacing: Spacing.xs) {
                        rangeLabel(presentation)
                        sourceNote(presentation)
                    }
                    options(presentation)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.sm)
            .frame(maxWidth: Self.maximumColumnWidth)
            .frame(maxWidth: .infinity)
            .frame(minHeight: size.height)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// Landscape, under the pinned lines: the words and the options in a scrolling column,
    /// the scope beside them.
    private func wide(_ presentation: RadarPresentation?, size: CGSize) -> some View {
        HStack(alignment: .top, spacing: Spacing.lg) {
            ScrollView {
                VStack(spacing: Spacing.md) {
                    RadarTrafficLight(lamp: presentation?.lamp, scale: lightScale)
                    readingBlock(presentation)
                    if let presentation {
                        sourceNote(presentation)
                        options(presentation)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: min(380, size.width * 0.45))
            if let presentation {
                VStack(spacing: Spacing.xs) {
                    scope(presentation)
                    rangeLabel(presentation)
                }
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.bottom, Spacing.sm)
    }

    // MARK: Parts

    private var lightScale: CGFloat {
        min(max(scaledLight, 1), Self.maximumLightScale)
    }

    /// The close button, then the app name, side by side so that neither is ever drawn over
    /// the other. Where the width allows, the name sits in the middle of the screen, held
    /// there by an unseen twin of the button on its far side. Where it does not, as at the
    /// accessibility text sizes, the name takes what is left beside the button, on one line
    /// and smaller if it has to be.
    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.sm) {
                closeButton
                appTitle
                    .fixedSize()
                    .frame(maxWidth: .infinity)
                closeLabel
                    .hidden()
                    .accessibilityHidden(true)
            }
            HStack(spacing: Spacing.sm) {
                closeButton
                appTitle
                    .lineLimit(1)
                    .minimumScaleFactor(Self.minimumTitleScale)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var appTitle: some View {
        Text(RadarScreenText.appTitle)
            .font(.headline)
            .foregroundStyle(RadarPalette.title)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(AccessibilityID.radarAppTitle)
    }

    /// The close button. Its hit target is at least 48 points high and it names what it does
    /// in words.
    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            closeLabel
        }
        .buttonStyle(.plain)
        .accessibilityLabel(RadarScreenText.closeLabel)
        .accessibilityHint(RadarScreenText.closeHint)
        .accessibilityIdentifier(AccessibilityID.radarClose)
    }

    private var closeLabel: some View {
        Label("Close", systemImage: "xmark")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(RadarPalette.title)
            .padding(.horizontal, Spacing.md)
            .frame(minHeight: 36)
            .background(Color.white.opacity(0.12), in: Capsule())
            .frame(minWidth: 48, minHeight: 48)
            .contentShape(Rectangle())
            .fixedSize()
    }

    /// The line pinned under the header while the traffic on show is not live: a simulated
    /// drive, or the backend's test data. In the demo colour, like every made-up value. A
    /// real drive with live traffic, or with none on hand, has no such line.
    @ViewBuilder
    private func dataLabel(_ presentation: RadarPresentation?) -> some View {
        if let presentation, let label = RadarScreenText.dataLabel(for: presentation, timeText: timeText) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(PrototypeColor.demo)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AccessibilityID.radarDataLabel)
        }
    }

    private func readingBlock(_ presentation: RadarPresentation?) -> some View {
        let reading = presentation?.reading ?? RadarScreenText.closedReading(reason: model.radarAvailability.unavailableReason)
        return RadarReadingBlock(
            reading: reading,
            spokenDescription: presentation?.spokenDescription(timeText: timeText) ?? reading.accessibilityLabel
        )
    }

    private func scope(_ presentation: RadarPresentation) -> some View {
        RadarScope(
            presentation: presentation,
            updateSeconds: presentation.isSimulation ? Self.simulationTickSeconds : Self.liveTickSeconds
        )
    }

    private func rangeLabel(_ presentation: RadarPresentation) -> some View {
        Text(presentation.rangeLabel)
            .font(.caption.weight(.semibold))
            .tracking(1.6)
            .foregroundStyle(RadarPalette.heading)
            .accessibilityIdentifier(AccessibilityID.radarRangeLabel)
    }

    /// The source note. A simulated drive's note takes the demo colour, so a simulated value
    /// is never mistaken for live traffic.
    @ViewBuilder
    private func sourceNote(_ presentation: RadarPresentation) -> some View {
        if let note = presentation.sourceNote(timeText: timeText) {
            Text(note)
                .font(.caption)
                .foregroundStyle(presentation.isSimulation ? PrototypeColor.demo : RadarPalette.heading)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AccessibilityID.radarSourceNote)
        }
    }

    private func options(_ presentation: RadarPresentation) -> some View {
        RadarOptionsBar(
            presentation: presentation,
            onRange: { model.setRadarRangePreference($0) },
            onVoice: { model.setRadarVoiceAlerts($0) }
        )
    }

    /// The simulated drive's panel: a development build, and a simulation session, only.
    @ViewBuilder
    private func simulationPanel(_ presentation: RadarPresentation?, height: CGFloat) -> some View {
        #if DEBUG
        if let presentation, let controls = presentation.simulation {
            RadarSimulationPanel(
                model: model,
                controls: controls,
                rangePreference: presentation.rangePreference,
                canChangeRange: presentation.canChangeRange,
                maxHeight: height * Self.panelHeightFraction
            )
        }
        #endif
    }

    // MARK: Time

    /// The traffic service's check time as people read it, in the campus time zone.
    private func timeText(_ date: Date) -> String {
        Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: model.weekCalculator.calendar.timeZone).format(date)
    }

    /// The radar's clock. Ticks at once, then at the session's rate, until the task is
    /// cancelled: when the screen goes away, the session changes kind, or the app leaves the
    /// foreground. The model lets at most one second pass per tick in the simulated drive, so
    /// a loop that was held up slows the drive rather than throwing it forward.
    private func runClock(mode: RadarPresentation.Mode?, isActive: Bool) async {
        guard let mode, isActive else { return }
        let seconds = mode == .simulation ? Self.simulationTickSeconds : Self.liveTickSeconds
        while !Task.isCancelled {
            model.radarTick(at: model.currentDate())
            do {
                try await Task.sleep(for: .seconds(seconds))
            } catch {
                return
            }
        }
    }
}

#Preview("Radar - yellow, congestion ahead") {
    TrafficRadarScreen(model: .previewRadar(.yellow))
}

#Preview("Radar - red, in heavy congestion") {
    TrafficRadarScreen(model: .previewRadar(.red))
}

#Preview("Radar - green, clear") {
    TrafficRadarScreen(model: .previewRadar(.green))
}

#Preview("Radar - unknown traffic") {
    TrafficRadarScreen(model: .previewRadar(.unknown))
}

#Preview("Radar - large text") {
    TrafficRadarScreen(model: .previewRadar(.yellow))
        .environment(\.dynamicTypeSize, .accessibility3)
}
