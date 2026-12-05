import SwiftUI

/// Searches the team backend for a trip's start (home) or destination (campus): text typed
/// in the field is sent to the backend's place search once typing pauses, its results are
/// listed with their addresses and their distance from the trip's other end, and picking one
/// makes it the new place, which recalculates every leave-home time and the route. The
/// coordinate editor stays one tap away for a place the search does not know, and a place that
/// is not the labeled sample can be put back to it here.
@MainActor
struct PlaceSearchView: View {
    let model: WaitItOutModel
    let role: PlaceRole

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var text = ""
    @State private var editsCoordinates = false
    @FocusState private var fieldIsFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    searchField
                } footer: {
                    Text(PlaceSearchText.sourceNote)
                }
                if role == .home, model.canLocateStart {
                    Section {
                        currentLocationButton
                    }
                }
                resultsSection
                Section {
                    currentRow
                    // With current location on offer the start has no sample to go back to.
                    if !model.isSamplePlace(role), !(role == .home && model.canLocateStart) {
                        Button {
                            model.setPlace(model.samplePlaces[role], for: role)
                            dismiss()
                        } label: {
                            Label("Use Sample \(role.title)", systemImage: "arrow.counterclockwise")
                        }
                        .accessibilityIdentifier(AccessibilityID.placeSearchUseSample)
                        .accessibilityHint("Makes the labeled sample \(role.title.lowercased()) the \(role == .home ? "starting point" : "destination") again and recalculates leave-home times")
                    }
                    Button {
                        editsCoordinates = true
                    } label: {
                        Label("Enter Coordinates Instead", systemImage: "number")
                    }
                    .accessibilityIdentifier(AccessibilityID.placeSearchCoordinates)
                    .accessibilityHint("Opens the name and coordinate editor")
                } header: {
                    Text("Current \(role == .home ? "start" : "destination")")
                } footer: {
                    if model.isSamplePlace(role), !(role == .home && model.canLocateStart) {
                        Text("SAMPLE marks a demo location, not anyone's address. \((role == .home ? model.sampleHome : model.sampleCampus).provenance)")
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(role == .home ? "Starting Point" : "Destination")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .accessibilityIdentifier(AccessibilityID.placeSearchCancel)
                }
            }
            .sheet(isPresented: $editsCoordinates) {
                PlaceEditorView(model: model, role: role)
            }
        }
        .onAppear {
            fieldIsFocused = true
        }
        .onDisappear {
            model.cancelPlaceSearch()
        }
        // One container element carries the sheet's identifier; its controls keep their own.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.placeSearchSheet)
    }

    private var searchField: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(PlaceSearchText.placeholder(for: role), text: $text)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($fieldIsFocused)
                .onSubmit {
                    model.searchPlaces(text, for: role, debounce: .zero)
                }
                .onChange(of: text) { _, newValue in
                    model.searchPlaces(newValue, for: role)
                }
                .accessibilityIdentifier(AccessibilityID.placeSearchField)
            if model.placeSearch.isSearching {
                ProgressView()
                    .accessibilityLabel("Searching")
            } else if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
    }

    @ViewBuilder
    private var resultsSection: some View {
        let state = model.placeSearch
        let places = state.places
        Section {
            ForEach(Array(places.enumerated()), id: \.element.id) { index, suggestion in
                resultRow(suggestion, index: index)
            }
            statusRow(state)
        } header: {
            if !places.isEmpty {
                Text("Results")
            }
        }
    }

    @ViewBuilder
    private func statusRow(_ state: PlaceSearchState) -> some View {
        switch state {
        case .idle:
            Text(PlaceSearchText.prompt)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier(AccessibilityID.placeSearchStatus)
        case .searching(_, let earlier):
            if earlier.isEmpty {
                HStack(spacing: Spacing.sm) {
                    ProgressView()
                    Text("Searching the team backend\u{2026}")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(AccessibilityID.placeSearchStatus)
            }
        case .results(let query, let places):
            if places.isEmpty {
                Label(PlaceSearchText.noMatches(for: query), systemImage: "mappin.slash")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabelElement(PlaceSearchText.noMatches(for: query))
                    .accessibilityIdentifier(AccessibilityID.placeSearchStatus)
            }
        case .failed(_, let message, let isRetryable):
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabelElement(message)
                    .accessibilityIdentifier(AccessibilityID.placeSearchStatus)
                if isRetryable {
                    Button {
                        model.retryPlaceSearch()
                    } label: {
                        Label("Try Again", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier(AccessibilityID.placeSearchRetry)
                    .accessibilityHint("Searches the team backend again")
                }
            }
        }
    }

    private func resultRow(_ suggestion: PlaceSuggestion, index: Int) -> some View {
        Button {
            if model.choosePlace(suggestion, for: role) {
                dismiss()
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.md) {
                Image(systemName: "mappin.circle.fill")
                    .font(.title3)
                    .foregroundStyle(MapPinStyle.color(for: role))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.name)
                        .font(.body)
                        .foregroundStyle(.primary)
                    if let address = suggestion.address {
                        Text(address)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: Spacing.sm)
                Text(distanceText(to: suggestion))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Makes this the \(role == .home ? "starting point" : "destination") and recalculates leave-home times")
        .accessibilityIdentifier(AccessibilityID.placeSearchResult(index))
    }

    /// Makes the start follow the device again and reads its position now.
    private var currentLocationButton: some View {
        Button {
            model.useCurrentLocationAsStart()
            dismiss()
        } label: {
            HStack(spacing: Spacing.sm) {
                Label(WaitItOutModel.currentLocationName, systemImage: "location.fill")
                Spacer(minLength: Spacing.sm)
                if model.usesCurrentLocationStart {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(model.usesCurrentLocationStart ? .isSelected : [])
        .accessibilityIdentifier(AccessibilityID.placeSearchCurrentLocation)
        .accessibilityHint("Starts every trip where this device is, and recalculates the route and leave-home times")
    }

    private var currentRow: some View {
        let isLocation = role == .home && model.usesCurrentLocationStart
        let name = role == .home
            ? MapTripBarText.startName(status: model.startLocationStatus, savedName: model.places.home.name)
            : model.places[role].name
        return HStack(spacing: Spacing.sm) {
            Image(systemName: isLocation ? "location.fill" : role.systemImage)
                .foregroundStyle(MapPinStyle.color(for: role))
                .accessibilityHidden(true)
            Text(name)
            Spacer(minLength: Spacing.sm)
            if model.isSamplePlace(role), !isLocation {
                DemoBadge(text: "SAMPLE")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.placeSearchCurrent)
    }

    /// Straight-line distance from the trip's other end, so a result in the wrong city stands out.
    private func distanceText(to suggestion: PlaceSuggestion) -> String {
        let other = model.placeSearchAnchor(for: role)
        let meters = other.distance(to: suggestion.coordinate)
        return Measurement(value: meters, unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.fractionLength(0...1))).locale(locale))
    }
}

#Preview("Place search - live") {
    PlaceSearchView(model: .previewLive(initialTab: .map), role: .campus)
}
