import SwiftUI

/// The Map's route section (step 0006), under the next trip in the trip panel: the
/// schematic-line legend (or the driving route's source and length when the live backend
/// supplied one), the traffic level, whether the camera shows both pins, and the fit action.
/// The two places themselves are in the From and To bar at the top of the Map. Everything
/// here is text, so it stays readable when map tiles cannot load without a network connection.
@MainActor
struct MapPlacesCard: View {
    let model: WaitItOutModel
    /// True when the last camera position showed both pins.
    let showsBothPlaces: Bool
    /// Instant from the Map's minute tick, so an old traffic reading turns neutral on time.
    let now: Date
    let onFit: () -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                Text("Route")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Spacing.sm)
                Button(action: onFit) {
                    Label("Show Both", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                // The spoken name keeps the visible words, so Voice Control's "Tap Show Both" works.
                .accessibilityInputLabels(["Show Both", "Show Home and Campus"])
                .accessibilityIdentifier(AccessibilityID.mapRecenterButton)
                .accessibilityHint(model.isStartPending ? "Moves the map to the destination" : "Moves the map so the start and destination are both in view")
            }
            Label(schematicText, systemImage: model.routeState.geometry == nil ? "line.diagonal" : "car")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabelElement(schematicText)
                .accessibilityIdentifier(AccessibilityID.mapSchematicNote)
            TrafficStatusRow(status: trafficStatus, identifier: AccessibilityID.mapTraffic)
            if let lineLegend {
                Text(lineLegend)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AccessibilityID.mapTrafficLegend)
            }
            Text(statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AccessibilityID.mapDemoStatus)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.mapPlacesCard)
    }

    /// The note under the Route heading: the schematic-line legend, or, only when the live backend
    /// supplied a driving route, where that route comes from and how long it is.
    private var schematicText: String {
        if model.isStartPending {
            return MapRouteText.pendingStartNote
        }
        if let route = model.routeState.geometry {
            let distance = Measurement(value: route.distanceMiles, unit: UnitLength.miles)
                .formatted(.measurement(width: .abbreviated, usage: .road).locale(locale))
            return MapRouteText.note(for: route, distance: distance)
        }
        let meters = model.places.home.coordinate.distance(to: model.places.campus.coordinate)
        let distance = Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road).locale(locale))
        return MapRouteText.schematicNote(distance: distance)
    }

    /// What the line's traffic colours mean, while the route is coloured by traffic.
    private var lineLegend: String? {
        model.routeLineLegend(at: now)
    }

    /// The traffic level that came with the route, neutral whenever there is no current one.
    private var trafficStatus: TrafficStatus {
        let timeStyle = Date.FormatStyle(locale: locale, calendar: model.weekCalculator.calendar, timeZone: model.weekCalculator.timeZone)
            .hour()
            .minute()
        return TrafficStatus.make(
            reading: model.routeTraffic,
            receivedAt: model.routeTrafficReceivedAt,
            now: now,
            usesLiveBackend: model.usesLiveBackend,
            routeState: model.routeState,
            timeText: { timeStyle.format($0) }
        )
    }

    private var statusText: String {
        MapRouteText.status(showsBothPlaces: showsBothPlaces, usesLiveBackend: model.usesLiveBackend, route: model.routeState, locatesVehicle: model.usesDeviceLocation, startPending: model.isStartPending)
    }
}

/// Pin colors shared by the map markers, the From and To bar's place icons, and the place
/// search's rows.
enum MapPinStyle {
    static func color(for role: PlaceRole) -> Color {
        switch role {
        case .home: return .teal
        case .campus: return .indigo
        }
    }
}
