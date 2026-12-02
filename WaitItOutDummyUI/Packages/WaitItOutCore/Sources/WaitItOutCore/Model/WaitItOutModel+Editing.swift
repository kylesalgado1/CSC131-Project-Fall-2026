import Foundation

extension WaitItOutModel {
    /// Opens the editor for a new activity on `date` (the selected date by default): the next
    /// whole hour when that is today, otherwise 9:00 AM.
    public func beginNewActivity(on date: LocalDate? = nil) {
        let day = date ?? selectedDate
        let start: LocalTime
        if day == today {
            start = LocalTime(hour: min(23, LocalTime(currentTime, in: navigator.calendar).hour + 1), minute: 0)
        } else {
            start = LocalTime(hour: 9, minute: 0)
        }
        open(.newActivity(on: day, start: start, timeZoneIdentifier: navigator.timeZone.identifier))
    }

    /// Opens the editor for an interval dragged out on the time grid.
    public func beginNewActivity(spanning interval: Range<Date>) {
        let calendar = navigator.calendar
        let date = LocalDate(interval.lowerBound, in: calendar)
        open(.newActivity(
            on: date,
            start: LocalTime(interval.lowerBound, in: calendar),
            end: LocalTime(interval.upperBound, in: calendar),
            timeZoneIdentifier: navigator.timeZone.identifier
        ))
    }

    /// Opens the editor for `occurrence`. For a weekly series `scope` says whether only this
    /// occurrence changes or the whole series does; a one-time activity ignores it.
    public func beginEditing(_ occurrence: Occurrence, scope: SeriesScope) {
        guard let activity = activities.first(where: { $0.id == occurrence.activity.id }) else { return }
        if activity.isRepeating, scope == .thisOccurrence,
           let current = OccurrenceExpander.occurrence(of: activity, on: occurrence.id.date) {
            open(ActivityDraft(editingOccurrence: current))
        } else {
            open(ActivityDraft(editing: activity))
        }
    }

    private func open(_ draft: ActivityDraft) {
        editor = EditorSession(origin: detail == nil ? .calendar : .details, initial: draft, draft: draft)
        syncDraftTrip()
    }

    /// Every editor change goes through here, so the leave-home preview follows the draft.
    public func updateDraft(_ draft: ActivityDraft) {
        guard var session = editor else { return }
        session.draft = draft
        session.failureMessage = nil
        editor = session
        syncDraftTrip()
    }

    public var draftIssues: [ActivityIssue] {
        guard let session = editor else { return [] }
        return ActivityValidator.issues(for: session.draft, home: preferences.home, campus: preferences.campus)
    }

    /// Validates, then makes at most one write. An edit that changed nothing closes without
    /// writing. After a successful write the calendar and an open details sheet show the result.
    @discardableResult
    public func saveDraft() async -> Bool {
        guard var session = editor, !session.isSaving else { return false }
        session.showsErrors = true
        session.failureMessage = nil
        let issues = ActivityValidator.issues(for: session.draft, home: preferences.home, campus: preferences.campus)
        guard !ActivityValidator.hasErrors(issues) else {
            editor = session
            return false
        }
        guard activitiesProblem == nil else {
            session.failureMessage = "Saved activities could not be read, so nothing is saved until Settings > Saved data sets that file aside."
            editor = session
            return false
        }
        if session.draft.scope != .new && !session.hasChanges {
            closeEditor()
            return true
        }
        guard let change = applying(session.draft) else {
            session.failureMessage = "This activity no longer exists."
            editor = session
            return false
        }
        session.isSaving = true
        editor = session
        do {
            try await dependencies.store.saveActivities(change.activities)
        } catch {
            if var current = editor, current.id == session.id {
                current.isSaving = false
                current.failureMessage = "Could not save. Your changes are still here, so try again."
                editor = current
            }
            return false
        }
        activities = change.activities
        if let shown = change.shown, let occurrence = occurrence(for: shown) {
            selectedDate = displayDate(of: occurrence)
            if detail != nil {
                detail?.occurrenceID = shown
            }
        } else if detail != nil {
            detail = nil
        }
        closeEditor()
        refreshDepartures()
        return true
    }

    /// Discards the draft. Nothing was written, so nothing needs undoing.
    public func cancelDraft() {
        closeEditor()
    }

    func closeEditor() {
        editor = nil
        draftTrip = nil
        draftDebounce?.cancel()
        draftDebounce = nil
    }

    /// The new activity list for a draft and the occurrence to show afterwards.
    private func applying(_ draft: ActivityDraft) -> (activities: [Activity], shown: OccurrenceID?)? {
        var list = activities
        switch draft.scope {
        case .new:
            let activity = draft.activity(id: UUID())
            list.append(activity)
            return (list, OccurrenceID(activity.id, draft.date))

        case .activity(let id):
            guard let index = list.firstIndex(where: { $0.id == id }) else { return nil }
            let old = list[index]
            let becomesSeries = !draft.effectiveRepeatWeekdays.isEmpty
            list[index] = draft.activity(id: id, skippedDates: old.skippedDates, detachedFrom: becomesSeries ? nil : old.detachedFrom)
            return (list, OccurrenceID(id, draft.date))

        case .series(let id):
            guard let index = list.firstIndex(where: { $0.id == id }) else { return nil }
            let old = list[index]
            let updated = draft.activity(id: id, skippedDates: old.skippedDates, detachedFrom: nil)
            list[index] = updated
            return (list, shownAfterSeriesEdit(updated))

        case .occurrence(let occurrenceID):
            guard let index = list.firstIndex(where: { $0.id == occurrenceID.activityID }) else { return nil }
            list[index].skippedDates.insert(occurrenceID.date)
            let single = draft.activity(id: UUID(), detachedFrom: SeriesLink(seriesID: occurrenceID.activityID, originalDate: occurrenceID.date))
            list.append(single)
            return (list, OccurrenceID(single.id, draft.date))
        }
    }

    /// After a series edit the details keep showing the occurrence the person opened when the
    /// series still has it, and otherwise the next occurrence after it.
    private func shownAfterSeriesEdit(_ updated: Activity) -> OccurrenceID {
        guard let opened = detail?.occurrenceID.date else { return OccurrenceID(updated.id, updated.date) }
        if updated.occurs(on: opened) {
            return OccurrenceID(updated.id, opened)
        }
        let from = opened.start(in: updated.calendar) ?? currentTime
        if let next = OccurrenceExpander.nextOccurrence(of: updated, after: from) {
            return next.id
        }
        return OccurrenceID(updated.id, updated.date)
    }

    /// Deletes one occurrence of a series (its date is skipped), or the whole activity. Deleting
    /// a whole series also deletes occurrences of it that were changed on their own.
    @discardableResult
    public func delete(_ occurrence: Occurrence, scope: SeriesScope) async -> Bool {
        guard activitiesProblem == nil else { return false }
        let id = occurrence.activity.id
        var list = activities
        if occurrence.isRepeating && scope == .thisOccurrence {
            guard let index = list.firstIndex(where: { $0.id == id }) else { return false }
            list[index].skippedDates.insert(occurrence.id.date)
        } else {
            let isSeries = occurrence.isRepeating
            list.removeAll { $0.id == id || (isSeries && $0.detachedFrom?.seriesID == id) }
        }
        let deleted = await commit(list)
        if deleted, let shown = detail?.occurrenceID, self.occurrence(for: shown) == nil {
            detail = nil
        }
        return deleted
    }
}

extension OccurrenceID {
    init(_ activityID: UUID, _ date: LocalDate) {
        self.init(activityID: activityID, date: date)
    }
}
