import SwiftUI
import TomTomKit
import WaitItOutCore

/// TomTom place search as a list section. The search runs a moment after typing stops; a newer
/// query cancels the older one, so a slow answer never replaces newer results.
@MainActor
struct PlaceSearchSection: View {
    let model: WaitItOutModel
    let query: String
    let onPick: (Place) -> Void

    private enum Phase: Equatable {
        case idle
        case searching
        case results([PlaceSuggestion])
        case failed(CommuteIssue)
    }

    @State private var phase: Phase = .idle
    @State private var attempt = 0

    var body: some View {
        Section {
            switch phase {
            case .idle:
                Text(model.hasAPIKey ? "Type at least two letters to search TomTom for a place or address." : "Add a TomTom API key in Settings to search for places.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            case .searching:
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Searching TomTom…")
                        .foregroundStyle(.secondary)
                }
            case .results(let suggestions) where suggestions.isEmpty:
                Text("No places found for \u{201C}\(query.trimmingCharacters(in: .whitespacesAndNewlines))\u{201D}. Try a street, a city, or a building name.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            case .results(let suggestions):
                ForEach(suggestions) { suggestion in
                    Button {
                        if let place = Place(suggestion: suggestion) {
                            onPick(place)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "mappin.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.red)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(suggestion.name)
                                    .foregroundStyle(.primary)
                                if let address = suggestion.address {
                                    Text(address)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            case .failed(let issue):
                VStack(alignment: .leading, spacing: 4) {
                    Label(issue.title, systemImage: issue.symbol)
                        .font(.subheadline.weight(.semibold))
                    Text(issue.message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if issue.recovery == .retry {
                        Button("Try Again") { attempt += 1 }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
        } header: {
            Text("Search")
        } footer: {
            TomTomCredit(text: "Search results ©TomTom. Picking one saves its name, address, and coordinates.")
        }
        .task(id: SearchKey(query: query, attempt: attempt)) {
            await search()
        }
    }

    private struct SearchKey: Hashable {
        let query: String
        let attempt: Int
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else {
            phase = .idle
            return
        }
        guard model.hasAPIKey else {
            phase = .failed(.missingKey)
            return
        }
        phase = .searching
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let result = await model.searchPlaces(text)
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let suggestions):
            phase = .results(suggestions)
        case .failure(let failure):
            if let issue = CommuteIssue(failure) {
                phase = .failed(issue)
            }
        }
    }
}

/// The editor's destination: the campus from Settings, or a place found with TomTom search.
@MainActor
struct DestinationPicker: View {
    let model: WaitItOutModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var isSearching = false

    var body: some View {
        List {
            Section {
                Button {
                    choose(.campus)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "building.columns.fill")
                            .font(.title3)
                            .foregroundStyle(.indigo)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.preferences.campus.name)
                                .foregroundStyle(.primary)
                            Text("Campus from Settings, \(model.preferences.campus.coordinateText)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if model.editor?.draft.destination == .campus {
                            Image(systemName: "checkmark")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                if case .place(let place) = model.editor?.draft.destination {
                    HStack(spacing: 12) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(place.name)
                            Text(place.address ?? place.coordinateText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "checkmark")
                            .foregroundStyle(Color.accentColor)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isSelected)
                }
            } header: {
                Text("Current")
            }
            PlaceSearchSection(model: model, query: query) { place in
                choose(.place(place))
            }
        }
        .searchable(text: $query, isPresented: $isSearching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search places with TomTom")
        .autocorrectionDisabled()
        .navigationTitle("Destination")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Closes the search field first, so it does not stay on screen over the editor.
    private func choose(_ destination: Destination) {
        guard var draft = model.editor?.draft else { return }
        draft.destination = destination
        model.updateDraft(draft)
        isSearching = false
        dismiss()
    }
}

/// Every time zone, searchable, with the campus zone and the device's zone first.
struct TimeZonePicker: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private static let all: [String] = TimeZone.knownTimeZoneIdentifiers.sorted()

    var body: some View {
        List {
            if query.isEmpty {
                Section("Suggested") {
                    ForEach(suggested, id: \.self, content: row)
                }
            }
            Section(query.isEmpty ? "All time zones" : "Results") {
                ForEach(filtered, id: \.self, content: row)
            }
        }
        .searchable(text: $query, prompt: "City or region")
        .navigationTitle("Time Zone")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var suggested: [String] {
        var seen: Set<String> = []
        return [Fmt.displayZone.identifier, TimeZone.current.identifier, selection].filter { seen.insert($0).inserted }
    }

    private var filtered: [String] {
        let text = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return Self.all }
        return Self.all.filter { identifier in
            identifier.lowercased().replacingOccurrences(of: "_", with: " ").contains(text)
                || (TimeZone(identifier: identifier)?.localizedName(for: .generic, locale: Locale(identifier: "en_US"))?.lowercased().contains(text) ?? false)
        }
    }

    private func row(_ identifier: String) -> some View {
        Button {
            selection = identifier
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(city(identifier))
                        .foregroundStyle(.primary)
                    Text(TimeZone(identifier: identifier).map { Fmt.zoneName($0) } ?? identifier)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(offset(identifier))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if identifier == selection {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .accessibilityAddTraits(identifier == selection ? .isSelected : [])
    }

    private func city(_ identifier: String) -> String {
        let parts = identifier.split(separator: "/")
        let name = parts.last.map(String.init) ?? identifier
        let region = parts.count > 1 ? parts[0] : ""
        return region.isEmpty ? name.replacingOccurrences(of: "_", with: " ") : "\(name.replacingOccurrences(of: "_", with: " ")), \(region)"
    }

    private func offset(_ identifier: String) -> String {
        guard let zone = TimeZone(identifier: identifier) else { return "" }
        let seconds = zone.secondsFromGMT()
        let sign = seconds < 0 ? "−" : "+"
        let hours = abs(seconds) / 3_600
        let minutes = abs(seconds) % 3_600 / 60
        return minutes == 0 ? "GMT\(sign)\(hours)" : String(format: "GMT%@%d:%02d", sign, hours, minutes)
    }
}
