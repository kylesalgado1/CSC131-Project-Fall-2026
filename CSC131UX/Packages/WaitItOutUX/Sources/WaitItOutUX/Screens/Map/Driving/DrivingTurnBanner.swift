import SwiftUI

/// What the driving map's cards share.
enum DrivingLayout {
    /// The largest text size the banner, the light's card and the bottom bar grow to. Past it,
    /// on an iPhone held upright, they would cover the road and the vehicle, which are what a
    /// driving map is for, as navigation screens do. VoiceOver reads every word at any size.
    static let largestTextSize: DynamicTypeSize = .accessibility1
}

/// The turn banner across the top of the driving map: the next maneuver's arrow, how far along
/// the route it is, and what to do there (`DrivingInstruction`). While there is no route to give
/// directions on, it says why in the contract's words ("Waiting for your position"). Dark, like
/// a navigation banner, in either appearance.
struct DrivingTurnBanner: View {
    let instruction: DrivingInstruction?
    /// What the banner says while there is no instruction.
    let waitingText: String?

    @ScaledMetric(relativeTo: .title) private var arrowSide: CGFloat = 40

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            Image(systemName: instruction?.symbol ?? "location.magnifyingglass")
                .font(.system(size: min(arrowSide, 64) * 0.8, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: min(arrowSide, 64) * 1.3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if let instruction {
                    if !instruction.distance.isEmpty {
                        Text(instruction.distance)
                            .font(.title2.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .accessibilityIdentifier(AccessibilityID.drivingBannerDistance)
                    }
                    Text(instruction.text)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AccessibilityID.drivingBannerText)
                    if let detail = instruction.detail {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(RadarPalette.detail)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(waitingText ?? RadarUnknownReason.loading.detail)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AccessibilityID.drivingBannerText)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .background(
            LinearGradient(colors: [RadarPalette.backgroundTop, RadarPalette.backgroundBottom], startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: CornerRadius.panel, style: .continuous)
        )
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
        .dynamicTypeSize(...DrivingLayout.largestTextSize)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(instruction?.accessibilityLabel ?? (waitingText ?? RadarUnknownReason.loading.detail))
        .accessibilityIdentifier(AccessibilityID.drivingBanner)
    }
}

/// The bar across the bottom of the driving map: when the trip should arrive, the time and
/// miles left, the small label for traffic that is not live, and the trip's two buttons:
/// the traffic scan details and End.
@MainActor
struct DrivingBottomBar: View {
    let presentation: DrivingPresentation
    /// Formats the arrival time for people.
    let timeText: (Date) -> String
    let onScan: () -> Void
    let onEnd: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                arrivalLine
                remainingLine
                if let label = presentation.dataLabel {
                    Text(label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(PrototypeColor.demo)
                        .accessibilityIdentifier(AccessibilityID.drivingDataLabel)
                }
            }
            Spacer(minLength: Spacing.sm)
            Button(action: onScan) {
                Label("Scan", systemImage: "dot.radiowaves.up.forward")
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.semibold))
                    .frame(width: 48, height: 48)
                    .background(.thinMaterial, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Traffic scan details")
            .accessibilityHint("Shows the radar scan, its source, and the scan distance and voice settings")
            .accessibilityIdentifier(AccessibilityID.drivingScan)
            Button(role: .destructive, action: onEnd) {
                Text("End")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, Spacing.lg)
                    .frame(minHeight: 48)
                    .background(Color.red, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("End trip")
            .accessibilityIdentifier(AccessibilityID.drivingEndTrip)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .floatingCard()
        .dynamicTypeSize(...DrivingLayout.largestTextSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.drivingBar)
    }

    @ViewBuilder
    private var arrivalLine: some View {
        if let arrival = presentation.arrival?.arrival {
            Text("Arrive \(timeText(arrival))")
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .accessibilityIdentifier(AccessibilityID.drivingArrival)
        } else {
            Text(presentation.arrival == nil ? "Arrival not known yet" : "Arrival time not available")
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(AccessibilityID.drivingArrival)
        }
    }

    @ViewBuilder
    private var remainingLine: some View {
        if let arrival = presentation.arrival {
            // Within the banner's arrival distance the trip is over: no "50 ft left" under
            // "You have arrived".
            Text(arrival.milesLeft <= DrivingInstruction.arrivalMiles
                ? "Arrived"
                : [arrival.minutesText, "\(arrival.milesText) left"].compactMap { $0 }.joined(separator: " · "))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(AccessibilityID.drivingRemaining)
        }
    }
}
