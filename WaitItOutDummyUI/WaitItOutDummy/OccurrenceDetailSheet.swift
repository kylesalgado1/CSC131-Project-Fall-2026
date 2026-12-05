import SwiftUI
import WaitItOutCore

/// One occurrence's details with a clearly visible Edit button. The occurrence is read from
/// the model on every render, so a save shows up here at once.
@MainActor
struct OccurrenceDetailSheet: View {
    @Bindable var model: WaitItOutModel
    @Environment(\.dismiss) private var dismiss
    @State private var choosingEditScope = false
    @State private var confirmingDelete = false
    @State private var deleteFailed = false

    var body: some View {
        NavigationStack {
            Group {
                if let id = model.detail?.occurrenceID, let occurrence = model.occurrence(for: id) {
                    content(occurrence)
                } else {
                    ContentUnavailableView("Activity removed", systemImage: "calendar.badge.minus", description: Text("This activity is no longer on the calendar."))
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { dismiss() }
                            }
                        }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(item: editorBinding) { _ in
            ActivityEditorSheet(model: model)
        }
    }

    private var editorBinding: Binding<EditorSession?> {
        Binding(
            get: { model.editor?.origin == .details ? model.editor : nil },
            set: { newValue in
                if newValue == nil && model.editor?.origin == .details {
                    model.cancelDraft()
                }
            }
        )
    }

    private func content(_ occurrence: Occurrence) -> some View {
        let destination = model.destination(for: occurrence)
        let zone = occurrence.activity.timeZone
        return List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(occurrence.title)
                            .font(.title2.weight(.bold))
                        if occurrence.isSample {
                            SampleBadge()
                        }
                    }
                    Label("\(Fmt.shortDay(occurrence.start)) · \(Fmt.time(occurrence.start)) – \(Fmt.time(occurrence.end))", systemImage: "clock")
                    if occurrence.isRepeating {
                        Label("Every \(Fmt.repeatDays(occurrence.activity.repeatWeekdays))", systemImage: "repeat")
                    } else if occurrence.isDetached {
                        Label("Changed on its own from a weekly series", systemImage: "arrow.triangle.branch")
                    }
                    Label(destination.name, systemImage: occurrence.activity.destination.isCampus ? "building.columns" : "mappin.and.ellipse")
                }
                .font(.subheadline)
                .padding(.vertical, 4)
            }

            Section {
                LeaveTimeRows(model: model, occurrence: occurrence, onOpenSettings: openSettings)
            } header: {
                Text("Leave time")
            }

            if let forecast = model.nextOccurrenceForecast(after: occurrence) {
                Section {
                    NextOccurrenceForecastView(model: model, current: occurrence, forecast: forecast)
                } header: {
                    Text("Next occurrence")
                }
            }

            routeSection(occurrence, destination: destination)

            Section("Timing") {
                LabeledContent("Ideal arrival", value: arrivalText(occurrence))
                LabeledContent("Duration", value: Fmt.shortDuration(occurrence.duration))
                if !Calendar.gregorian(in: Fmt.displayZone).isDate(occurrence.start, inSameDayAs: occurrence.end.addingTimeInterval(-1)) {
                    LabeledContent("Ends", value: "\(Fmt.shortDay(occurrence.end)), \(Fmt.time(occurrence.end))")
                }
                LabeledContent("Time zone") {
                    HStack(spacing: 4) {
                        Text(Fmt.zoneName(zone, at: occurrence.start))
                        if zone.identifier != Fmt.displayZone.identifier {
                            InfoNote("About the time zone", "In \(Fmt.zoneName(zone, at: occurrence.start)) this is \(Fmt.time(occurrence.start, in: zone)) – \(Fmt.time(occurrence.end, in: zone)). The calendar shows campus time.")
                        }
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    confirmingDelete = true
                } label: {
                    Label(occurrence.isRepeating ? "Delete…" : "Delete Activity", systemImage: "trash")
                }
                if deleteFailed {
                    IssueText("Could not delete. Nothing changed.")
                }
            }
        }
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    if occurrence.isRepeating {
                        choosingEditScope = true
                    } else {
                        model.beginEditing(occurrence, scope: .wholeSeries)
                    }
                } label: {
                    Text("Edit").fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .accessibilityHint(occurrence.isRepeating ? "Asks whether to change this occurrence or the whole series" : "Opens the editor")
            }
        }
        .confirmationDialog("Edit a repeating activity", isPresented: $choosingEditScope, titleVisibility: .visible) {
            Button("This Occurrence Only") { model.beginEditing(occurrence, scope: .thisOccurrence) }
            Button("All Occurrences") { model.beginEditing(occurrence, scope: .wholeSeries) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Changing only \(Fmt.shortDay(occurrence.start)) leaves every other occurrence as it is.")
        }
        .confirmationDialog(occurrence.isRepeating ? "Delete a repeating activity" : "Delete this activity?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            if occurrence.isRepeating {
                Button("Delete This Occurrence Only", role: .destructive) { delete(occurrence, scope: .thisOccurrence) }
                Button("Delete All Occurrences", role: .destructive) { delete(occurrence, scope: .wholeSeries) }
            } else {
                Button("Delete Activity", role: .destructive) { delete(occurrence, scope: .wholeSeries) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(occurrence.isRepeating
                 ? "Deleting all occurrences also removes ones you changed on their own."
                 : "\(occurrence.title) on \(Fmt.shortDay(occurrence.start)) is removed.")
        }
        .onAppear { model.refreshTrips(forDetailsOf: occurrence) }
    }

    /// The route the Leave time card evaluates: from the activity's place to home.
    @ViewBuilder
    private func routeSection(_ occurrence: Occurrence, destination: Place) -> some View {
        Section {
            LabeledContent("From") {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(destination.name)
                    if let address = destination.address {
                        Text(address)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            LabeledContent("To") {
                HStack(spacing: 4) {
                    Text(model.preferences.home.name)
                    InfoNote("About the route", NavigationAvailability.explanation)
                }
            }
            let path = model.returnPath(for: occurrence)
            if path.count > 1 {
                RoutePreviewMap(home: model.preferences.home, destination: destination, path: path)
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }
        } header: {
            Text("Route home")
        } footer: {
            TomTomCredit()
        }
    }

    private func arrivalText(_ occurrence: Occurrence) -> String {
        let minutes = Int((occurrence.lead / 60).rounded())
        let time = Fmt.time(occurrence.idealArrival)
        if minutes > 0 {
            return "\(time), \(Fmt.shortDuration(occurrence.lead)) before"
        }
        if minutes < 0 {
            return "\(time), \(Fmt.shortDuration(-occurrence.lead)) after the start"
        }
        return "\(time), at the start"
    }

    /// A successful delete removes the occurrence, which closes this sheet through the model.
    private func delete(_ occurrence: Occurrence, scope: SeriesScope) {
        Task {
            deleteFailed = !(await model.delete(occurrence, scope: scope))
        }
    }

    private func openSettings() {
        model.detail = nil
        model.selectedTab = .settings
    }
}
