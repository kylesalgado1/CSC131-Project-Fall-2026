import SwiftUI
import WaitItOutCore

// MARK: Recorded drives

/// The person's recorded drives like this trip, or that there are none yet.
struct DriveHistoryLine: View {
    let summary: DriveHistorySummary?
    let timeText: String

    var body: some View {
        if let summary {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Badge(text: "HISTORY", tint: .teal, spoken: "Your recorded drives")
                Text("Your recorded drives \(summary.dayText) \(timeText): \(summary.durationText)")
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        } else {
            HStack(spacing: 4) {
                Text("No recorded drives yet")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                InfoNote("About recorded drives", "No recorded drives for similar days and times yet. After an activity, record your drive home to compare it with later forecasts.")
            }
        }
    }
}

/// Recorded drives standing in when TomTom has no estimate: plainly labeled as fallback, and
/// only a duration, never a recommended time.
struct HistoryFallback: View {
    let summary: DriveHistorySummary
    let timeText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Badge(text: "FALLBACK", tint: .secondary, spoken: "Fallback data")
                Badge(text: "HISTORY", tint: .teal, spoken: "Your recorded drives")
                Spacer(minLength: 0)
                InfoNote("About fallback data", "Not traffic for today, and no time is recommended from them.")
            }
            Text("Without traffic data, your recorded drives \(summary.dayText) \(timeText) took \(summary.durationText).")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// After an activity: record the drive home, or the drive already recorded.
@MainActor
struct RecordDriveRow: View {
    let model: WaitItOutModel
    let occurrence: Occurrence
    /// What the sheet was opened with. A snapshot, so saving cannot change the open sheet.
    @State private var editing: DriveEditing?

    private struct DriveEditing: Identifiable {
        let id = UUID()
        let existing: RecordedDrive?
    }

    var body: some View {
        Group {
            if let drive = model.recordedDrive(after: occurrence) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Your drive home is recorded", systemImage: "checkmark.circle")
                            .font(.subheadline)
                        Text("Left \(Fmt.time(drive.departedAt)), home \(Fmt.time(drive.arrivedAt)) · \(Fmt.shortDuration(drive.duration))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("Edit") { editing = DriveEditing(existing: drive) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            } else {
                HStack(spacing: 4) {
                    Button {
                        editing = DriveEditing(existing: nil)
                    } label: {
                        Label("Record Your Drive Home", systemImage: "square.and.pencil")
                    }
                    Spacer(minLength: 0)
                    InfoNote("About recording your drive", "When you left and got home, so later forecasts can be compared with your own drives.")
                }
            }
        }
        .padding(.vertical, 2)
        .sheet(item: $editing) { session in
            RecordDriveSheet(model: model, occurrence: occurrence, existing: session.existing) { editing = nil }
        }
    }
}

/// Enter when you left and when you got home. Prefilled with the end and the current time,
/// never with a TomTom estimate, so a forecast cannot slip in as an observation.
@MainActor
struct RecordDriveSheet: View {
    let model: WaitItOutModel
    let occurrence: Occurrence
    let existing: RecordedDrive?
    /// Closes the sheet through its presenter.
    let onFinish: () -> Void
    @State private var departedAt: Date
    @State private var arrivedAt: Date
    @State private var issue: RecordedDriveIssue?
    @State private var isSaving = false

    init(model: WaitItOutModel, occurrence: Occurrence, existing: RecordedDrive?, onFinish: @escaping () -> Void) {
        self.model = model
        self.occurrence = occurrence
        self.existing = existing
        self.onFinish = onFinish
        let now = model.currentTime
        let minute = (now.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60
        _departedAt = State(initialValue: existing?.departedAt ?? min(occurrence.end, now))
        _arrivedAt = State(initialValue: existing?.arrivedAt ?? Date(timeIntervalSinceReferenceDate: minute))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    RouteLine(from: model.destination(for: occurrence).name, to: model.preferences.home.name, meters: nil)
                    DatePicker("Left", selection: $departedAt, displayedComponents: [.date, .hourAndMinute])
                    DatePicker("Got home", selection: $arrivedAt, displayedComponents: [.date, .hourAndMinute])
                    LabeledContent("Drive", value: arrivedAt > departedAt ? Fmt.shortDuration(arrivedAt.timeIntervalSince(departedAt)) : "–")
                    if let issue {
                        IssueText(issue.message)
                    }
                } header: {
                    Text("\(occurrence.title) · \(Fmt.shortDay(occurrence.start))")
                } footer: {
                    Text("Your own record, saved on this device. It is compared with forecasts for this activity's later occurrences. TomTom's estimates are never saved.")
                }
                if existing != nil {
                    Section {
                        Button("Delete This Drive", role: .destructive) {
                            Task {
                                if await model.deleteRecordedDrive(after: occurrence) {
                                    onFinish()
                                } else {
                                    issue = .saveFailed
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(existing == nil ? "Record Drive Home" : "Edit Drive Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onFinish)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") { save() }
                            .fontWeight(.semibold)
                    }
                }
            }
        }
        .environment(\.timeZone, Fmt.displayZone)
        .presentationDetents([.medium, .large])
    }

    private func save() {
        isSaving = true
        Task {
            let problem = await model.recordDrive(after: occurrence, departedAt: departedAt, arrivedAt: arrivedAt)
            isSaving = false
            if let problem {
                issue = problem
            } else {
                onFinish()
            }
        }
    }
}
