import SwiftUI

/// The bar across the top of the Map: the trip's start (home) and destination (campus) as two
/// rows, the data source label, and the map style menu. With the team backend each row opens
/// the place search, so a start and a destination can be typed and picked from the backend's
/// results; in the Demo data mode, where nothing is looked up, it opens the coordinate editor.
/// When the start follows the device the From row reads "Current Location", or says why no
/// position is known yet. Trips start from the Directions card under the map.
/// At accessibility text sizes each row stacks its parts so the place name wraps instead of
/// being cut to a letter or two, and the style menu moves under the rows.
@MainActor
struct MapTripBar: View {
    let model: WaitItOutModel
    @Binding var styleChoice: MapStyleChoice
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
                    styleMenu
                }
            } else {
                HStack(alignment: .center, spacing: Spacing.sm) {
                    rows
                    styleMenu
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
        let follows = role == .home && model.usesCurrentLocationStart
        let name = role == .home
            ? MapTripBarText.startName(status: model.startLocationStatus, savedName: model.places.home.name)
            : model.places[role].name
        // A start that follows the device is never the labeled sample.
        let isSample = model.isSamplePlace(role) && !follows
        return Button {
            onEdit(role)
        } label: {
            Group {
                if isLargeText {
                    // Stacked, so the name has the row's whole width and wraps.
                    HStack(alignment: .top, spacing: Spacing.sm) {
                        placeIcon(role, follows: follows)
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            placeText(role, name: name, follows: follows, lineLimit: 3)
                            HStack(spacing: Spacing.sm) {
                                if isSample {
                                    DemoBadge(text: "SAMPLE")
                                }
                                actionIcon
                            }
                        }
                        Spacer(minLength: 0)
                    }
                } else {
                    HStack(spacing: Spacing.sm) {
                        placeIcon(role, follows: follows)
                        placeText(role, name: name, follows: follows, lineLimit: 2)
                        Spacer(minLength: Spacing.xs)
                        if isSample {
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
        .accessibilityLabel(MapTripBarText.accessibilityLabel(for: role, name: name, isSample: isSample))
        .accessibilityHint(MapTripBarText.hint(for: role, canSearch: model.canSearchPlaces))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(AccessibilityID.mapPlace(role))
    }

    private func placeIcon(_ role: PlaceRole, follows: Bool) -> some View {
        // Sized from the circle, so the glyph stops growing where the circle does.
        Image(systemName: follows ? "location.fill" : role.systemImage)
            .font(.system(size: iconSide * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: iconSide, height: iconSide)
            .background(MapPinStyle.color(for: role), in: Circle())
    }

    private func placeText(_ role: PlaceRole, name: String, follows: Bool, lineLimit: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(follows ? "From" : MapTripBarText.caption(for: role))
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

    /// The From row's name: the saved start's own name, "Current Location" once the device's
    /// position is the start, or why there is no position yet.
    static func startName(status: StartLocationStatus, savedName: String) -> String {
        switch status {
        case .savedPlace: return savedName
        case .located: return WaitItOutModel.currentLocationName
        case .locating: return "Finding your location\u{2026}"
        case .denied: return "Location access is off. Choose a start."
        case .approximate: return "Precise Location is off. Choose a start."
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
