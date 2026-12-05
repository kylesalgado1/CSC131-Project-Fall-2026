import SwiftUI

/// The top of the Map's trip panel: directions from the start to the destination, with no
/// calendar needed. Start Directions starts a trip on the driving map at once; Add to Calendar
/// is the optional way to get leave-home times and alerts for the same destination.
@MainActor
struct DirectionsCard: View {
    let model: WaitItOutModel
    /// Starts a trip on the driving map, or `nil` while no trip can be started (the traffic
    /// radar is unavailable).
    let onStart: (() -> Void)?

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(DirectionsCardText.summary(start: model.isStartPending ? nil : startName, destination: model.places.campus.name))
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AccessibilityID.mapDirectionsSummary)
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AccessibilityID.mapDirectionsDetail)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.sm) {
                    buttons
                }
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    buttons
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.mapDirections)
    }

    @ViewBuilder
    private var buttons: some View {
        if let onStart {
            Button(action: onStart) {
                Label(RadarScreenText.openLabel, systemImage: "car.fill")
                    .font(.body.weight(.semibold))
                    .frame(minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityHint(RadarScreenText.openHint(for: model.radarAvailability))
            .accessibilityIdentifier(AccessibilityID.mapStartTrip)
        }
        Button {
            model.startCalendarSetup()
        } label: {
            Label("Add to Calendar", systemImage: "calendar.badge.plus")
                .frame(minHeight: 32)
        }
        .buttonStyle(.bordered)
        .accessibilityHint("Optional. Opens the Calendar with a new activity at this destination, for leave-home times")
        .accessibilityIdentifier(AccessibilityID.mapDirectionsAddToCalendar)
    }

    /// The start's name as the From row shows it.
    private var startName: String {
        MapTripBarText.startName(status: model.startLocationStatus, savedName: model.places.home.name)
    }

    /// The route's length and drive time once the backend gave a route, or why there is none.
    private var detail: String? {
        switch model.startLocationStatus {
        case .locating:
            return "Finding your location to plan the route\u{2026}"
        case .denied:
            return "Location access is off for this app. Turn it on in Settings, or tap From to choose a start."
        case .approximate:
            return "Precise Location is off for this app. Turn it on in Settings, or tap From to choose a start."
        case .savedPlace, .located:
            break
        }
        guard let route = model.routeState.geometry else {
            return model.routeState == .loading ? "Loading the driving route\u{2026}" : nil
        }
        let distance = Measurement(value: route.distanceMiles, unit: UnitLength.miles)
            .formatted(.measurement(width: .abbreviated, usage: .road).locale(locale))
        return DirectionsCardText.detail(distance: distance, liveMinutes: model.routeTraffic?.liveMinutes)
    }
}

/// The Directions card's words, kept apart from the view so they are tested.
enum DirectionsCardText {
    /// "From X to Y", or "To Y" while the start is not known yet.
    static func summary(start: String?, destination: String) -> String {
        guard let start else { return "To \(destination)" }
        return "From \(start) to \(destination)"
    }

    /// "12.3 mi, about 25 min with traffic", or the distance alone without a traffic reading.
    static func detail(distance: String, liveMinutes: Double?) -> String {
        guard let liveMinutes, liveMinutes.isFinite, liveMinutes > 0 else { return distance }
        return "\(distance), about \(Int(liveMinutes.rounded())) min with traffic"
    }
}
