import SwiftUI

/// A small lit indicator: static artwork drawn in code plus one dynamic light. It takes ONE
/// `LightingStyle` and draws, all from that style's single tint, the outer glow (a soft halo
/// around the ring), the outer ring, a faint inner illumination, and its glyph (which receives the tint and must colour
/// every lit part with it). Neutral styles are gray and still.
///
/// Only brightness animates: a single `isBright` flag moves the glow's opacity and the ring's
/// shadow radius with a calm ease-in-out loop. The colour never animates. The animated subtree
/// is identified by the style (and by Reduce Motion), so a state change builds a fresh subtree
/// and drops the previous loop; leaving the screen resets the flag and coming back restarts it; the swap itself runs without animation and without a
/// transition, so no frame mixes the old colour with the new one. With Reduce Motion there is
/// no loop: the glow stays steady at the top of its range, also when the setting changes
/// while the indicator is on screen. Decorative: the row next to it carries the words.
struct LitIndicator<Outline: InsettableShape, Glyph: View>: View {
    let style: LightingStyle
    let outline: Outline
    /// Space between the ring and the glyph.
    var inset: CGFloat = 4
    @ViewBuilder let glyph: (Color) -> Glyph

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let identity = LitIdentity(style: style.identity, reduceMotion: reduceMotion)
        LitIndicatorLayers(style: style, outline: outline, inset: inset, reduceMotion: reduceMotion, glyph: glyph)
            .id(identity)
            .transition(.identity)
            .transaction(value: identity) { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
            .accessibilityHidden(true)
    }
}

/// What makes an indicator's animated subtree new.
private struct LitIdentity: Hashable {
    let style: String
    let reduceMotion: Bool
}

/// The layers of one indicator state. Built fresh for every style and Reduce Motion value.
private struct LitIndicatorLayers<Outline: InsettableShape, Glyph: View>: View {
    let style: LightingStyle
    let outline: Outline
    let inset: CGFloat
    let reduceMotion: Bool
    let glyph: (Color) -> Glyph

    @State private var isBright = false

    /// How strongly the face is washed with the tint, as a share of the glow's opacity.
    static var innerIllumination: Double { 0.12 }
    /// The halo's stroke width before blurring, in points.
    static var haloWidth: CGFloat { 4 }
    /// How strong the halo is, as a share of the glow's opacity. Below 1 so the ring and the
    /// glyph, not the bloom around them, carry the colour.
    static var haloStrength: Double { 0.7 }
    /// The opacity of the tint in the ring's shadow. Below 1 for the same reason.
    static var shadowStrength: Double { 0.5 }

    var body: some View {
        let tint = style.tint
        let glow = style.glowOpacity(isBright: isBright, reduceMotion: reduceMotion)
        glyph(tint)
            .padding(inset)
            // Inner illumination: a faint wash, so the glyph stays the brightest part of the face.
            .background {
                outline.fill(tint).opacity(Self.innerIllumination * glow)
            }
            // Outer ring, with a soft shadow whose radius breathes.
            .overlay {
                outline
                    .strokeBorder(tint, lineWidth: 1.5)
                    .shadow(color: tint.opacity(Self.shadowStrength), radius: shadowRadius)
            }
            // Outer glow: a blurred halo around the ring, not a filled shape behind the glyph,
            // so the face shows the card through it instead of a solid block of colour.
            .background {
                outline
                    .strokeBorder(tint, lineWidth: Self.haloWidth)
                    .padding(-Self.haloWidth / 2)
                    .blur(radius: 4)
                    .opacity(Self.haloStrength * glow)
            }
            .onAppear(perform: startLoop)
            .onDisappear(perform: resetBrightness)
    }

    private var shadowRadius: CGFloat {
        guard style.loops(reduceMotion: reduceMotion) else {
            return style.tintKind == .neutral ? 0 : 3
        }
        return isBright ? 4 : 1.5
    }

    /// Starts the loop from the dim end. A hidden view (another tab) keeps its state but loses
    /// its running animation, so `isBright` is reset without animation first; the loop then
    /// starts on the next main-actor turn, because a reset and a start in the same update would
    /// merge into no change and leave the indicator still. A subtree built for Reduce Motion
    /// turning off is new, so it starts here too.
    private func startLoop() {
        resetBrightness()
        guard style.loops(reduceMotion: reduceMotion), let period = style.period else { return }
        Task { @MainActor in
            withAnimation(.easeInOut(duration: period / 2).repeatForever(autoreverses: true)) {
                isBright = true
            }
        }
    }

    /// Back to the dim end with no animation, so the running loop is dropped.
    private func resetBrightness() {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            isBright = false
        }
    }
}

/// The departure clock: ring, twelve tick marks, hour and minute hands, and a centre dot, all
/// in the one tint.
struct DepartureClockGlyph: View {
    let tint: Color

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = side / 2 - side * 0.04
            let shading = GraphicsContext.Shading.color(tint)
            func point(_ degrees: Double, _ length: CGFloat) -> CGPoint {
                let radians = degrees * .pi / 180
                return CGPoint(x: center.x + CGFloat(sin(radians)) * length, y: center.y - CGFloat(cos(radians)) * length)
            }
            let ring = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            context.stroke(ring, with: shading, lineWidth: side * 0.07)
            for hour in 0..<12 {
                let isQuarter = hour % 3 == 0
                var tick = Path()
                tick.move(to: point(Double(hour) * 30, radius * (isQuarter ? 0.62 : 0.72)))
                tick.addLine(to: point(Double(hour) * 30, radius * 0.84))
                context.stroke(tick, with: shading, style: StrokeStyle(lineWidth: side * (isQuarter ? 0.05 : 0.03), lineCap: .round))
            }
            var hourHand = Path()
            hourHand.move(to: center)
            hourHand.addLine(to: point(300, radius * 0.42))
            context.stroke(hourHand, with: shading, style: StrokeStyle(lineWidth: side * 0.08, lineCap: .round))
            var minuteHand = Path()
            minuteHand.move(to: center)
            minuteHand.addLine(to: point(60, radius * 0.66))
            context.stroke(minuteHand, with: shading, style: StrokeStyle(lineWidth: side * 0.055, lineCap: .round))
            let dot = side * 0.07
            context.fill(Path(ellipseIn: CGRect(x: center.x - dot, y: center.y - dot, width: dot * 2, height: dot * 2)), with: shading)
        }
    }
}

/// A horizontal traffic light: a dark neutral housing with three lamps, left for light,
/// middle for moderate, right for heavy. Only the lamp for `level` is lit, in the tint; the
/// others stay a neutral unlit gray, and `nil` leaves all three unlit. The lamp position
/// carries the level as well as the colour.
struct TrafficLightGlyph: View {
    let level: TrafficLevel?
    let tint: Color

    /// Neutral colours that no state colour feeds.
    static let housing = Color(white: 0.16)
    static let unlitLamp = Color(white: 0.4)

    var body: some View {
        GeometryReader { proxy in
            let lamp = max(1, min(proxy.size.height * 0.68, (proxy.size.width - proxy.size.height * 0.5) / 3.6))
            HStack(spacing: lamp * 0.3) {
                ForEach(TrafficLevel.allCases, id: \.self) { candidate in
                    Circle()
                        .fill(candidate == level ? tint : Self.unlitLamp)
                        .frame(width: lamp, height: lamp)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .background(Capsule().fill(Self.housing))
        }
    }
}

/// The departure signal's lit clock, about 40 points across and growing with Dynamic Type.
struct DepartureSignalIndicator: View {
    let signal: DepartureSignal

    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 32

    var body: some View {
        LitIndicator(style: .departure(signal), outline: Circle(), inset: 4) { tint in
            DepartureClockGlyph(tint: tint)
                .frame(width: min(side, 56), height: min(side, 56))
        }
    }
}

/// The traffic level's lit traffic light, about 48 by 20 points and growing with Dynamic Type.
struct TrafficLightIndicator: View {
    let level: TrafficLevel?

    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 16

    var body: some View {
        LitIndicator(style: .traffic(level), outline: Capsule(), inset: 2) { tint in
            TrafficLightGlyph(level: level, tint: tint)
                .frame(width: min(width, 77), height: min(height, 28))
        }
    }
}

/// The Map card's departure signal row: the lit clock and its words, one accessibility element.
struct DepartureSignalRow: View {
    let signal: DepartureSignal
    let isSimulated: Bool
    let identifier: String

    var body: some View {
        HStack(spacing: Spacing.sm) {
            DepartureSignalIndicator(signal: signal)
            Text(signal.text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(signal.isNeutral ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(signal.accessibilityLabel(isSimulated: isSimulated))
        .accessibilityIdentifier(identifier)
    }
}

/// The route section's traffic row: the lit traffic light and its words, one accessibility element.
struct TrafficStatusRow: View {
    let status: TrafficStatus
    let identifier: String

    var body: some View {
        HStack(spacing: Spacing.sm) {
            TrafficLightIndicator(level: status.level)
            VStack(alignment: .leading, spacing: 0) {
                Text(status.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(status.level == nil ? Color.secondary : Color.primary)
                Text(status.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.accessibilityLabel)
        .accessibilityIdentifier(identifier)
    }
}

#Preview("Lighting - every traffic and departure state") {
    let traffic = WaitItOutModel.previewTrafficStatuses()
    let signals = WaitItOutModel.previewDepartureSignals()
    List {
        Section("Departure signal") {
            ForEach(Array(signals.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(item.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    DepartureSignalRow(signal: item.signal, isSimulated: false, identifier: "preview.signal")
                }
            }
        }
        Section("Traffic") {
            ForEach(Array(traffic.enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(item.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TrafficStatusRow(status: item.status, identifier: "preview.traffic")
                }
            }
        }
    }
}

#Preview("Lighting - side by side, dark") {
    let traffic = WaitItOutModel.previewTrafficStatuses()
    let signals = WaitItOutModel.previewDepartureSignals()
    HStack(alignment: .top, spacing: Spacing.xl) {
        VStack(alignment: .leading, spacing: Spacing.md) {
            ForEach(Array(signals.enumerated()), id: \.offset) { _, item in
                DepartureSignalRow(signal: item.signal, isSimulated: false, identifier: "preview.signal")
            }
        }
        VStack(alignment: .leading, spacing: Spacing.md) {
            ForEach(Array(traffic.enumerated()), id: \.offset) { _, item in
                TrafficStatusRow(status: item.status, identifier: "preview.traffic")
            }
        }
    }
    .padding()
    .preferredColorScheme(.dark)
}
