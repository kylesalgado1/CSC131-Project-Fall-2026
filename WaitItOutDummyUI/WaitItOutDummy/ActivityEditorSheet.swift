import SwiftUI
import WaitItOutCore

/// The editor: title and destination, then date, start, end, and time zone, then the ideal
/// arrival with the calculated leave-home time, then repeat days. Every change goes through
/// the model, which validates and keeps the leave-home preview on the current draft.
@MainActor
struct ActivityEditorSheet: View {
    let model: WaitItOutModel
    @State private var confirmingDiscard = false
    @State private var didFocusTitle = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        NavigationStack {
            if let session = model.editor {
                form(session)
            }
        }
        .interactiveDismissDisabled(model.editor.map { $0.hasChanges || $0.isSaving } ?? false)
    }

    private func form(_ session: EditorSession) -> some View {
        let draft = session.draft
        let issues = model.draftIssues
        let shown = issues.filter { session.showsErrors || $0.severity == .warning }
        return Form {
            Section {
                TextField("Title", text: binding(\.title), prompt: Text("For example, CSC 131 lecture"))
                    .focused($titleFocused)
                    .submitLabel(.done)
                IssueList(issues: shown.filter { $0.field == .title })
                NavigationLink {
                    DestinationPicker(model: model)
                } label: {
                    LabeledContent("Destination") {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(destinationName(draft))
                                .foregroundStyle(.primary)
                            if let detail = destinationDetail(draft) {
                                Text(detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                IssueList(issues: shown.filter { $0.field == .destination })
            }

            Section {
                DatePicker(draft.repeats && draft.allowsRepeat ? "First date" : "Date", selection: dateBinding, displayedComponents: .date)
                DatePicker("Starts", selection: timeBinding(\.startTime, moving: true), displayedComponents: .hourAndMinute)
                DatePicker("Ends", selection: timeBinding(\.endTime), displayedComponents: .hourAndMinute)
                if let summary = durationSummary(draft) {
                    Text(summary)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                IssueList(issues: shown.filter { $0.field == .time })
                NavigationLink {
                    TimeZonePicker(selection: binding(\.timeZoneIdentifier))
                } label: {
                    LabeledContent("Time zone", value: Fmt.zoneName(draft.timeZone))
                }
                IssueList(issues: shown.filter { $0.field == .timeZone })
            } header: {
                Text("When")
            } footer: {
                if draft.timeZoneIdentifier != Fmt.displayZone.identifier {
                    Text("Times are in \(Fmt.zoneName(draft.timeZone)). The calendar shows them in campus time.")
                }
            }
            .environment(\.timeZone, draft.timeZone)

            Section {
                DatePicker("Arrive by", selection: timeBinding(\.arrivalTime), displayedComponents: .hourAndMinute)
                    .environment(\.timeZone, draft.timeZone)
                Text(leadText(draft))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                IssueList(issues: shown.filter { $0.field == .arrival })
                departureRow
            } header: {
                Text("Ideal arrival")
            } footer: {
                Text("Include any parking, walking, or buffer time in the ideal arrival. The leave-home estimate below comes from it and TomTom's driving time from home; it is a suggestion, and when you leave is up to you.")
            }

            if draft.allowsRepeat {
                Section {
                    Toggle("Repeat weekly", isOn: repeatBinding)
                    if draft.repeats {
                        WeekdayPicker(selection: binding(\.repeatWeekdays))
                            .padding(.vertical, 4)
                        IssueList(issues: shown.filter { $0.field == .repeatDays })
                    }
                } header: {
                    Text("Repeat")
                } footer: {
                    if case .series = draft.scope {
                        Text("Changes apply to every occurrence except ones you changed on their own.")
                    }
                }
            } else {
                Section {
                    Label("Only \(Fmt.shortDay(draft.date)) changes. Every other occurrence of the series stays as it is.", systemImage: "arrow.triangle.branch")
                        .font(.footnote)
                }
            }

            if let failure = session.failureMessage {
                Section {
                    IssueText(failure)
                }
            }
        }
        .navigationTitle(title(for: draft))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") {
                    if session.hasChanges {
                        confirmingDiscard = true
                    } else {
                        model.cancelDraft()
                    }
                }
                .disabled(session.isSaving)
            }
            ToolbarItem(placement: .confirmationAction) {
                if session.isSaving {
                    ProgressView()
                } else {
                    Button("Save") {
                        titleFocused = false
                        Task { await model.saveDraft() }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard Changes", role: .destructive) { model.cancelDraft() }
            Button("Keep Editing", role: .cancel) {}
        }
        .onAppear {
            // Only on first appearance: coming back from the destination or time zone list
            // should not pop the keyboard up again.
            guard !didFocusTitle else { return }
            didFocusTitle = true
            if case .new = draft.scope, draft.trimmedTitle.isEmpty {
                titleFocused = true
            }
        }
    }

    @ViewBuilder
    private var departureRow: some View {
        if let state = model.draftDepartureState {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Leave home")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    if let occurrence = model.draftEstimateOccurrence, model.editor?.draft.repeats == true {
                        Text("Next: \(Fmt.shortDay(occurrence.start))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                DepartureSummary(state: state, now: model.currentTime, onRetry: { model.retryDraftDeparture() })
            }
            .padding(.vertical, 4)
        } else {
            Text("No upcoming occurrence to calculate a leave-home time for.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Bindings

    private func binding<Value>(_ keyPath: WritableKeyPath<ActivityDraft, Value>) -> Binding<Value> {
        Binding(
            get: { (model.editor?.draft ?? fallbackDraft)[keyPath: keyPath] },
            set: { newValue in
                guard var draft = model.editor?.draft else { return }
                draft[keyPath: keyPath] = newValue
                model.updateDraft(draft)
            }
        )
    }

    private var fallbackDraft: ActivityDraft {
        .newActivity(on: model.selectedDate, start: LocalTime(hour: 9, minute: 0))
    }

    private var dateBinding: Binding<Date> {
        Binding(
            get: {
                let draft = model.editor?.draft ?? fallbackDraft
                let calendar = Calendar.gregorian(in: draft.timeZone)
                return draft.date.noon(in: calendar) ?? Date()
            },
            set: { newValue in
                guard var draft = model.editor?.draft else { return }
                draft.moveDate(to: LocalDate(newValue, in: .gregorian(in: draft.timeZone)))
                model.updateDraft(draft)
            }
        )
    }

    /// Time-only pickers read and write wall times on a fixed reference day, so no
    /// daylight-saving gap can shift what the picker shows.
    private func timeBinding(_ keyPath: WritableKeyPath<ActivityDraft, LocalTime>, moving: Bool = false) -> Binding<Date> {
        Binding(
            get: {
                let draft = model.editor?.draft ?? fallbackDraft
                let calendar = Calendar.gregorian(in: draft.timeZone)
                return LocalTimeResolver.instant(of: draft[keyPath: keyPath], on: Self.referenceDay, in: calendar) ?? Date()
            },
            set: { newValue in
                guard var draft = model.editor?.draft else { return }
                let time = LocalTime(newValue, in: .gregorian(in: draft.timeZone))
                if moving {
                    draft.moveStart(to: time)
                } else {
                    draft[keyPath: keyPath] = time
                }
                model.updateDraft(draft)
            }
        )
    }

    private static let referenceDay = LocalDate(year: 2001, month: 1, day: 1)

    private var repeatBinding: Binding<Bool> {
        Binding(
            get: { model.editor?.draft.repeats ?? false },
            set: { isOn in
                guard var draft = model.editor?.draft else { return }
                draft.repeats = isOn
                if isOn && draft.repeatWeekdays.isEmpty {
                    draft.repeatWeekdays = [draft.date.weekday(in: .gregorian(in: draft.timeZone))]
                }
                model.updateDraft(draft)
            }
        )
    }

    // MARK: Text

    private func title(for draft: ActivityDraft) -> String {
        switch draft.scope {
        case .new: return "New Activity"
        case .activity: return "Edit Activity"
        case .series: return "Edit Series"
        case .occurrence: return "Edit Occurrence"
        }
    }

    private func destinationName(_ draft: ActivityDraft) -> String {
        draft.destination.resolved(campus: model.preferences.campus).name
    }

    private func destinationDetail(_ draft: ActivityDraft) -> String? {
        switch draft.destination {
        case .campus: return "Campus from Settings"
        case .place(let place): return place.address
        }
    }

    private func durationSummary(_ draft: ActivityDraft) -> String? {
        guard draft.startTime != draft.endTime, let occurrence = draft.previewOccurrence else { return nil }
        let length = Fmt.shortDuration(occurrence.duration)
        if draft.endsNextDay {
            let nextDay = draft.date.adding(days: 1, in: .gregorian(in: draft.timeZone))
            return "Ends the next day, \(Fmt.shortDay(nextDay)) · \(length)"
        }
        return length
    }

    private func leadText(_ draft: ActivityDraft) -> String {
        guard let occurrence = draft.previewOccurrence else { return "" }
        let lead = occurrence.lead
        let dayNote = draft.arrivalDayOffset == -1 ? " (the evening before)" : (draft.arrivalDayOffset == 1 ? " (the next day)" : "")
        if lead > 0 {
            return "\(Fmt.shortDuration(lead)) before the start\(dayNote)"
        }
        if lead < 0 {
            return "\(Fmt.shortDuration(-lead)) after the start\(dayNote)"
        }
        return "At the start"
    }
}
