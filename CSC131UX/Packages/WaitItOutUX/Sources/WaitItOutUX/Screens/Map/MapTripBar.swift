import SwiftUI

/// The bar across the top of the Map: the trip's start (home) and destination (campus) as two
/// rows, the data source label, and the map style menu. With the team backend each row opens
/// the place search, so a start and a destination can be typed and picked from the backend's
/// results; in the Demo data mode, where nothing is looked up, it opens the coordinate editor.
/// At accessibility text sizes each row stacks its parts so the place name wraps instead of
/// being cut to a letter or two, and the style menu moves under the rows.
@MainActor
struct MapTripBar: View {
    let model: WaitItOutModel
    @Binding var styleChoice: MapStyleChoice
    /// Starts a trip on the driving map, or `nil` while no trip can be started (the traffic
    /// radar is unavailable), in which case no button is shown.
    var onStartTrip: (() -> Void)?
    /// Opens the search or the editor for a row.
    let onEdit: (PlaceRole) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var scaledIconSide: CGFloat = 28

    /// The place icons grow with the text, but not so far that they crowd out the name.
    private var iconSide: CGFloat {
        min(scaledIconSide, 44)
    }

    private var isLargeText: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if isLargeText {
                rows
                HStack(alignment: .center, spacing: Spacing.sm) {
                    sourceLabel
                    Spacer(minLength: 0)
                    startTripButton
                    styleMenu
                }
            } else {
                HStack(alignment: .center, spacing: Spacing.sm) {
                    rows
                    VStack(spacing: 0) {
                        styleMenu
                        startTripButton
                    }
                }
                sourceLabel
            }
        }
        .padding(.leading, Spacing.md)
        .padding(.trailing, Spacing.sm)
        .padding(.vertical, Spacing.sm)
        .floatingCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.mapTripBar)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            placeRow(.home)
            HStack(spacing: Spacing.sm) {
                connector
                Rectangle()
                    .fill(.separator)
                    .frame(height: 1)
                    .accessibilityHidden(true)
            }
            placeRow(.campus)
        }
    }

    /// The dotted line between the two place icons.
    private var connector: some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                Circle()
                    .fill(.secondary)
                    .frame(width: 3, height: 3)
            }
        }
        .frame(width: iconSide)
        .accessibilityHidden(true)
    }

    private func placeRow(_ role: PlaceRole) -> some View {
        let place = model.places[role]
        return Button {
            onEdit(role)
        } label: {
            Group {
                if isLargeText {
                    // Stacked, so the name has the row's whole width and wraps.
                    HStack(alignment: .top, spacing: Spacing.sm) {
                        placeIcon(role)
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            placeText(role, name: place.name, lineLimit: 3)
                            HStack(spacing: Spacing.sm) {
                                if model.isSamplePlace(role) {
                                    DemoBadge(text: "SAMPLE")
                                }
                                actionIcon
                            }
                        }
                        Spacer(minLength: 0)
                    }
                } else {
                    HStack(spacing: Spacing.sm) {
                        placeIcon(role)
                        placeText(role, name: place.name, lineLimit: 1)
                        Spacer(minLength: Spacing.xs)
                        if model.isSamplePlace(role) {
                            DemoBadge(text: "SAMPLE")
                        }
                        actionIcon
                    }
                }
            }
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(MapTripBarText.accessibilityLabel(for: role, name: place.name, isSample: model.isSamplePlace(role)))
        .accessibilityHint(MapTripBarText.hint(for: role, canSearch: model.canSearchPlaces))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(AccessibilityID.mapPlace(role))
    }

    private func placeIcon(_ role: PlaceRole) -> some View {
        // Sized from the circle, so the glyph stops growing where the circle does.
        Image(systemName: role.systemImage)
            .font(.system(size: iconSide * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: iconSide, height: iconSide)
            .background(MapPinStyle.color(for: role), in: Circle())
    }

    private func placeText(_ role: PlaceRole, name: String, lineLimit: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(MapTripBarText.caption(for: role))
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(lineLimit)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actionIcon: some View {
        Image(systemName: model.canSearchPlaces ? "magnifyingglass" : "pencil")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private var styleMenu: some View {
        Menu {
            Picker("Map style", selection: $styleChoice) {
                ForEach(MapStyleChoice.allCases) { choice in
                    Label(choice.title, systemImage: choice.systemImage).tag(choice)
                }
            }
        } label: {
            Image(systemName: "map")
                .font(.body.weight(.medium))
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .accessibilityLabel("Map style, \(styleChoice.title)")
        .accessibilityIdentifier(AccessibilityID.mapStylePicker)
    }

    /// Starts a trip: the Map turns into the driving map with the traffic radar on it. Shown
    /// only while the model says the radar can run: the simulated drive in the Demo data mode,
    /// a real drive when the host supplies a position.
    @ViewBuilder
    private var startTripButton: some View {
        if let onStartTrip {
            Button(action: onStartTrip) {
                VStack(spacing: 1) {
                    Image(systemName: "car.fill")
                        .font(.body.weight(.medium))
                    Text("Start")
                        .font(.caption2.weight(.semibold))
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(RadarScreenText.openLabel)
            .accessibilityHint(RadarScreenText.openHint(for: model.radarAvailability))
            .accessibilityIdentifier(AccessibilityID.mapStartTrip)
        }
    }

    @ViewBuilder
    private var sourceLabel: some View {
        if model.usesTestCommute {
            DemoEstimateLabel(scenario: model.testCommuteScenario)
        } else if model.usesLiveBackend {
            LiveDataLabel()
        }
    }
}

/// The From and To bar's words, kept apart from the view so they are tested.
enum MapTripBarText {
    static func caption(for role: PlaceRole) -> String {
        switch role {
        case .home: return "From \u{00B7} \(role.title)"
        case .campus: return "To \u{00B7} \(role.title)"
        }
    }

    static func accessibilityLabel(for role: PlaceRole, name: String, isSample: Bool) -> String {
        let direction = role == .home ? "From" : "To"
        return "\(direction), \(role.title): \(name)\(isSample ? ", sample location" : "")"
    }

    static func hint(for role: PlaceRole, canSearch: Bool) -> String {
        let what = role == .home ? "starting point" : "destination"
        return canSearch
            ? "Searches the team backend for a new \(what)"
            : "Opens the coordinates of the \(what)"
    }
}
