import SwiftUI
import TomTomKit
import WaitItOutCore

@MainActor
struct SettingsTab: View {
    @Bindable var model: WaitItOutModel
    @State private var editingPlace: PlaceRole?
    @State private var editingKey = false
    @State private var confirmingStartOver = false
    @State private var confirmingDeleteDrives = false
    @State private var deleteDrivesFailed = false

    var body: some View {
        NavigationStack {
            Form {
                if let outcome = AppDependencies.uiCheckOutcome {
                    Section {
                        Label("UI check: TomTom answers are stubbed (\(outcome)) and not real. The key shown below is a stand-in that never leaves the device.", systemImage: "testtube.2")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.purple)
                    }
                }
                Section("Appearance") {
                    Picker("Appearance", selection: appearanceBinding) {
                        ForEach(AppearancePreference.allCases) { appearance in
                            Text(appearance.title).tag(appearance)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section {
                    Button("Load Sample Activities") {
                        Task { await model.loadSamples() }
                    }
                    .disabled(model.hasSamples || model.activitiesProblem != nil)
                    Button("Clear Sample Activities", role: .destructive) {
                        Task { await model.clearSamples() }
                    }
                    .disabled(!model.hasSamples)
                } header: {
                    Text("Sample schedule")
                } footer: {
                    Text("Sample morning class: Mon, Wed, Fri 9:00–9:50 AM, arrive by 8:15 AM. Sample afternoon lab: Tue, Thu noon–5:15 PM, arrive by 11:15 AM. Both are labeled SAMPLE and go to the campus.")
                }

                tomTomSection

                Section {
                    placeRow(.home)
                    placeRow(.campus)
                    Button("Reset to Sample Locations") { model.resetPlaces() }
                        .disabled(model.preferences.isSample(.home) && model.preferences.isSample(.campus))
                } header: {
                    Text("Home and campus")
                } footer: {
                    Text("Every trip starts at home. Activities set to Campus follow the campus here. SAMPLE values are demo locations, not anyone's address. Changing a place recalculates every leave-home time.")
                }

                Section {
                    Toggle("Remind me when it is time to leave", isOn: remindersBinding)
                    if model.preferences.leaveHomeRemindersEnabled {
                        ReminderPreviewView(model: model)
                            .padding(.vertical, 4)
                    }
                } header: {
                    Text("Leave-home reminders")
                }

                driveHistorySection

                savedDataSection

                Section {
                    Toggle("Simulate reminder failure", isOn: reminderFailureBinding)
                } header: {
                    Text("Prototype testing")
                } footer: {
                    Text("Only the reminder preview can be simulated. Travel times always come from TomTom, so there is no simulated commute.")
                }
            }
            .navigationTitle("Settings")
            .sheet(item: $editingPlace) { role in
                PlaceEditorSheet(model: model, role: role)
            }
            .sheet(isPresented: $editingKey) {
                APIKeySheet(model: model)
            }
            .confirmationDialog("Keep a copy and start over?", isPresented: $confirmingStartOver, titleVisibility: .visible) {
                Button("Keep a Copy and Start Over", role: .destructive) {
                    Task { await model.setAsideUnreadableStorage() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The unreadable file is renamed next to itself, never deleted, and the app starts with an empty schedule or default settings.")
            }
            .confirmationDialog("Delete all recorded drives?", isPresented: $confirmingDeleteDrives, titleVisibility: .visible) {
                Button("Delete All Recorded Drives", role: .destructive) {
                    Task { deleteDrivesFailed = !(await model.deleteAllRecordedDrives()) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Forecasts stop showing your past drives. Activities and settings stay as they are.")
            }
        }
    }

    // MARK: TomTom

    private var tomTomSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: model.keyStatus == nil ? "key.slash" : "key.fill")
                    .foregroundStyle(model.keyStatus == nil ? Color.orange : Color.green)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(keyTitle)
                    Text(keyDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Button(model.keyStatus?.source == .settings ? "Replace API Key" : "Add API Key") {
                editingKey = true
            }
            if model.keyStatus?.source == .settings {
                Button("Remove API Key", role: .destructive) { model.removeAPIKey() }
            }
            if let retired = model.preferences.retiredTestCommute {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Earlier test commute retired", systemImage: "clock.arrow.circlepath")
                        .font(.subheadline.weight(.semibold))
                    Text("Your saved settings had \(retired.summary) from before TomTom. They are no longer used and were never treated as TomTom estimates. Leave-home times are recalculated with TomTom.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("OK") { model.dismissRetiredTestCommute() }
                        .controlSize(.small)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("TomTom")
        } footer: {
            Text("TomTom is the only maps provider: destination search, routes, and travel times. A trip leaving within the hour uses current traffic; later trips use TomTom's typical traffic for that day and time and update as the trip gets closer.")
        }
    }

    private var keyTitle: String {
        guard let status = model.keyStatus else { return "No API key" }
        return "API key ending in \(status.suffix)"
    }

    private var keyDetail: String {
        switch model.keyStatus?.source {
        case .settings: return "Saved in this device's Keychain"
        case .launchEnvironment: return "From TOMTOM_API_KEY at launch (development)"
        case nil: return "Leave-home times and destination search need a key"
        }
    }

    // MARK: Drive history

    private var driveHistorySection: some View {
        Section {
            LabeledContent("Recorded drives", value: "\(model.recordedDrives.count)")
            Button("Delete All Recorded Drives", role: .destructive) { confirmingDeleteDrives = true }
                .disabled(model.recordedDrives.isEmpty || model.recordedDrivesProblem != nil)
            if deleteDrivesFailed {
                IssueText("The recorded drives could not be deleted. Nothing changed.")
            }
        } header: {
            Text("Drive history")
        } footer: {
            Text("Drives home you record after an activity (Leave time, once it has ended). They stay on this device and are compared with forecasts for later occurrences on similar days and times. TomTom's travel times are never saved.")
        }
    }

    // MARK: Saved data

    private var savedDataSection: some View {
        Section {
            if let problem = model.activitiesProblem {
                IssueText("Activities: \(problem.message) It is kept as it is, and nothing new is saved until it is set aside.")
            }
            if let problem = model.preferencesProblem {
                IssueText("Settings: \(problem.message) Defaults are in use and changes are not saved until it is set aside.")
            }
            if let problem = model.recordedDrivesProblem {
                IssueText("Recorded drives: \(problem.message) They are kept as they are, and new drives are not saved until the file is set aside.")
            }
            if model.activitiesProblem != nil || model.preferencesProblem != nil || model.recordedDrivesProblem != nil {
                Button("Keep a Copy and Start Over", role: .destructive) { confirmingStartOver = true }
            }
            if model.settingsSaveFailed && model.preferencesProblem == nil {
                IssueText("The latest settings change could not be saved.")
            }
            ForEach(model.storageNotes, id: \.self) { note in
                Label(note, systemImage: "info.circle")
                    .font(.footnote)
            }
            if !model.storageNotes.isEmpty {
                Button("Dismiss Notes") { model.dismissStorageNotes() }
                    .controlSize(.small)
            }
            LabeledContent("Activities", value: "\(model.activities.count) saved")
        } header: {
            Text("Saved data")
        } footer: {
            Text("Activities, settings, and drives you record are saved on this device. TomTom's travel times and forecasts are kept in memory only, as TomTom's terms require, so after a relaunch they are asked for again. The API key is only in the Keychain.")
        }
    }

    // MARK: Rows and bindings

    private func placeRow(_ role: PlaceRole) -> some View {
        let place = model.preferences.place(role)
        return Button {
            editingPlace = role
        } label: {
            HStack(spacing: 12) {
                Image(systemName: role == .home ? "house.fill" : "building.columns.fill")
                    .foregroundStyle(role == .home ? Color.teal : Color.indigo)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("\(role.title): \(place.name)")
                            .foregroundStyle(Color.primary)
                        if model.preferences.isSample(role) {
                            SampleBadge()
                        }
                    }
                    Text(place.address ?? place.coordinateText)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
            }
        }
    }

    private var appearanceBinding: Binding<AppearancePreference> {
        Binding(get: { model.preferences.appearance }, set: { model.setAppearance($0) })
    }

    private var remindersBinding: Binding<Bool> {
        Binding(get: { model.preferences.leaveHomeRemindersEnabled }, set: { model.setRemindersEnabled($0) })
    }

    private var reminderFailureBinding: Binding<Bool> {
        Binding(get: { model.preferences.simulatesReminderFailure }, set: { model.setSimulatesReminderFailure($0) })
    }
}

/// Enter or replace the TomTom API key. It goes straight to the Keychain.
@MainActor
struct APIKeySheet: View {
    let model: WaitItOutModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var rejected = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("TomTom API key", text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if rejected {
                        IssueText("That does not look like an API key, or the Keychain did not accept it.")
                    }
                } footer: {
                    Text("Create a key at developer.tomtom.com with the Routing API, Search API, and Traffic API enabled (without Traffic, only the traffic tiles are unavailable). It is stored in this device's Keychain, never in the saved files or logs, and only its last four characters are shown.")
                }
            }
            .navigationTitle("TomTom API Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if model.saveAPIKey(text) {
                            dismiss()
                        } else {
                            rejected = true
                        }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

/// Edits home or campus: search TomTom, or type decimal-degree coordinates.
@MainActor
struct PlaceEditorSheet: View {
    let model: WaitItOutModel
    let role: PlaceRole
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var latitude: String
    @State private var longitude: String
    @State private var address: String?
    @State private var tomTomID: String?

    init(model: WaitItOutModel, role: PlaceRole) {
        self.model = model
        self.role = role
        let place = model.preferences.place(role)
        _name = State(initialValue: place.name)
        _latitude = State(initialValue: String(format: "%.4f", place.coordinate.latitude))
        _longitude = State(initialValue: String(format: "%.4f", place.coordinate.longitude))
        _address = State(initialValue: place.address)
        _tomTomID = State(initialValue: place.tomTomID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        PlaceSearchScreen(model: model) { place in
                            name = place.name
                            latitude = String(format: "%.5f", place.coordinate.latitude)
                            longitude = String(format: "%.5f", place.coordinate.longitude)
                            address = place.address
                            tomTomID = place.tomTomID
                        }
                    } label: {
                        Label("Search with TomTom", systemImage: "magnifyingglass")
                    }
                } footer: {
                    if let address {
                        Text(address)
                    }
                }
                Section("Name") {
                    TextField("Name", text: $name)
                    if trimmedName.isEmpty {
                        IssueText("Enter a name.")
                    }
                }
                Section {
                    LabeledContent("Latitude") {
                        TextField("38.5610", text: coordinateBinding($latitude))
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                    }
                    if latitudeValue == nil {
                        IssueText("Enter decimal degrees from -90 to 90, such as 38.5610.")
                    }
                    LabeledContent("Longitude") {
                        TextField("-121.4237", text: coordinateBinding($longitude))
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                    }
                    if longitudeValue == nil {
                        IssueText("Enter decimal degrees from -180 to 180, such as -121.4237.")
                    }
                } header: {
                    Text("Coordinates")
                } footer: {
                    Text("No location permission is used. Pick a TomTom result or type decimal degrees (WGS-84).")
                }
                Section {
                    Button("Use Sample \(role.title)") {
                        let sample = role == .home ? Place.sampleHome : Place.sampleCampus
                        name = sample.name
                        latitude = String(format: "%.4f", sample.coordinate.latitude)
                        longitude = String(format: "%.4f", sample.coordinate.longitude)
                        address = nil
                        tomTomID = nil
                    }
                }
            }
            .navigationTitle(role.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let candidate {
                            model.setPlace(candidate, for: role)
                        }
                        dismiss()
                    }
                    .disabled(candidate == nil || candidate == model.preferences.place(role))
                }
            }
            .interactiveDismissDisabled(candidate != model.preferences.place(role))
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var latitudeValue: Double? {
        PlaceEditorSheet.parseDegrees(latitude).flatMap { (-90...90).contains($0) ? $0 : nil }
    }

    private var longitudeValue: Double? {
        PlaceEditorSheet.parseDegrees(longitude).flatMap { (-180...180).contains($0) ? $0 : nil }
    }

    private var candidate: Place? {
        guard let latitudeValue, let longitudeValue, let coordinate = GeoCoordinate(latitude: latitudeValue, longitude: longitudeValue) else { return nil }
        return Place(name: trimmedName, address: address, coordinate: coordinate, tomTomID: tomTomID)
    }

    /// Typing a coordinate by hand means it no longer is the TomTom result it came from.
    private func coordinateBinding(_ field: Binding<String>) -> Binding<String> {
        Binding(
            get: { field.wrappedValue },
            set: { newValue in
                if newValue != field.wrappedValue {
                    tomTomID = nil
                    address = nil
                }
                field.wrappedValue = newValue
            }
        )
    }

    /// Strict decimal degrees: an optional sign, digits, and one decimal separator.
    static func parseDegrees(_ text: String) -> Double? {
        var value = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{2212}", with: "-")
        if value.filter({ $0 == "," }).count == 1 && !value.contains(".") {
            value = value.replacingOccurrences(of: ",", with: ".")
        }
        guard value.range(of: "^[+-]?[0-9]+([.][0-9]+)?$", options: .regularExpression) != nil else { return nil }
        return Double(value)
    }
}

/// A searchable TomTom place list that hands back the picked place.
@MainActor
struct PlaceSearchScreen: View {
    let model: WaitItOutModel
    let onPick: (Place) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var isSearching = false

    var body: some View {
        List {
            PlaceSearchSection(model: model, query: query) { place in
                onPick(place)
                isSearching = false
                dismiss()
            }
        }
        .searchable(text: $query, isPresented: $isSearching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search places with TomTom")
        .autocorrectionDisabled()
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
    }
}
