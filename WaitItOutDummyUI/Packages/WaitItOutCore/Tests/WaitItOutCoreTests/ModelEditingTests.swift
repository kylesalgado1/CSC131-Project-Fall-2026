import Foundation
import XCTest
@testable import WaitItOutCore

@MainActor
final class ModelEditingTests: XCTestCase {
    private let clock = TestClock(Fixtures.monday7AM)

    private func classSeries() -> Activity {
        Fixtures.weekly("CSC 131", firstDate: Fixtures.date(2026, 11, 2), days: [2, 4, 6], start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(8, 15))
    }

    func testNewActivityIsSavedOnceAndShownOnItsDay() async throws {
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store)
        model.select(Fixtures.date(2026, 11, 5))
        model.beginNewActivity()
        var draft = try XCTUnwrap(model.editor?.draft)
        XCTAssertEqual(draft.startTime, Fixtures.time(9, 0))
        XCTAssertEqual(draft.arrivalTime, Fixtures.time(8, 30))
        draft.title = "Study group"
        model.updateDraft(draft)

        let saved = await model.saveDraft()
        XCTAssertTrue(saved)
        XCTAssertNil(model.editor)
        XCTAssertEqual(store.activityWriteCount, 1)
        XCTAssertEqual(store.storedActivities.map(\.title), ["Study group"])
        XCTAssertEqual(model.blocks(on: Fixtures.date(2026, 11, 5)).map(\.title), ["Study group"])
    }

    func testInvalidDraftIsNotWrittenAndShowsErrors() async throws {
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store)
        model.beginNewActivity()
        let saved = await model.saveDraft()
        XCTAssertFalse(saved)
        XCTAssertEqual(store.activityWriteCount, 0)
        XCTAssertEqual(model.editor?.showsErrors, true)
        XCTAssertEqual(model.draftIssues.first?.message, "Enter a title.")
    }

    func testCancelDiscardsTheDraftWithoutWriting() async throws {
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store, activities: [classSeries()])
        let writesBefore = store.activityWriteCount
        let occurrence = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 4)).first)
        model.beginEditing(occurrence, scope: .wholeSeries)
        var draft = try XCTUnwrap(model.editor?.draft)
        draft.title = "Renamed"
        model.updateDraft(draft)
        XCTAssertEqual(model.editor?.hasChanges, true)

        model.cancelDraft()
        XCTAssertNil(model.editor)
        XCTAssertNil(model.draftTrip)
        XCTAssertEqual(store.activityWriteCount, writesBefore)
        XCTAssertEqual(model.activities.first?.title, "CSC 131")
    }

    func testUnchangedEditClosesWithoutWriting() async throws {
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store, activities: [classSeries()])
        let writesBefore = store.activityWriteCount
        let occurrence = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 4)).first)
        model.beginEditing(occurrence, scope: .wholeSeries)
        let saved = await model.saveDraft()
        XCTAssertTrue(saved)
        XCTAssertEqual(store.activityWriteCount, writesBefore)
    }

    func testEditingThisOccurrenceLeavesTheRestOfTheSeriesAlone() async throws {
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store, activities: [classSeries()])
        let wednesday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 4)).first)
        model.showDetails(wednesday)
        model.beginEditing(wednesday, scope: .thisOccurrence)
        var draft = try XCTUnwrap(model.editor?.draft)
        XCTAssertFalse(draft.allowsRepeat)
        XCTAssertEqual(model.editor?.origin, .details)
        draft.moveStart(to: Fixtures.time(10, 0))
        draft.title = "CSC 131 (moved)"
        model.updateDraft(draft)
        let saved = await model.saveDraft()
        XCTAssertTrue(saved)

        XCTAssertEqual(model.blocks(on: Fixtures.date(2026, 11, 4)).map(\.title), ["CSC 131 (moved)"])
        let moved = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 4)).first)
        XCTAssertEqual(LocalTime(moved.start, in: Fixtures.calendar), Fixtures.time(10, 0))
        XCTAssertEqual(LocalTime(moved.idealArrival, in: Fixtures.calendar), Fixtures.time(9, 15))
        XCTAssertEqual(moved.activity.detachedFrom?.originalDate, Fixtures.date(2026, 11, 4))
        // Monday and Friday still belong to the unchanged series.
        for date in [Fixtures.date(2026, 11, 2), Fixtures.date(2026, 11, 6), Fixtures.date(2026, 11, 11)] {
            let block = try XCTUnwrap(model.blocks(on: date).first)
            XCTAssertEqual(block.title, "CSC 131")
            XCTAssertEqual(LocalTime(block.start, in: Fixtures.calendar), Fixtures.time(9, 0))
        }
        // The open details now follow the changed occurrence.
        XCTAssertEqual(model.detail?.occurrenceID, moved.id)
        XCTAssertEqual(store.storedActivities.count, 2)
    }

    func testEditingTheSeriesKeepsIndividuallyChangedOccurrences() async throws {
        let model = await makeModel(clock: clock, activities: [classSeries()])
        let wednesday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 4)).first)
        model.beginEditing(wednesday, scope: .thisOccurrence)
        var single = try XCTUnwrap(model.editor?.draft)
        single.title = "Exam review"
        model.updateDraft(single)
        _ = await model.saveDraft()

        let friday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 6)).first)
        model.beginEditing(friday, scope: .wholeSeries)
        var series = try XCTUnwrap(model.editor?.draft)
        series.moveStart(to: Fixtures.time(8, 0))
        model.updateDraft(series)
        let saved = await model.saveDraft()
        XCTAssertTrue(saved)

        XCTAssertEqual(model.blocks(on: Fixtures.date(2026, 11, 4)).map(\.title), ["Exam review"])
        let updatedFriday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 6)).first)
        XCTAssertEqual(LocalTime(updatedFriday.start, in: Fixtures.calendar), Fixtures.time(8, 0))
        XCTAssertEqual(LocalTime(updatedFriday.idealArrival, in: Fixtures.calendar), Fixtures.time(7, 15))
    }

    func testDeletingOneOccurrenceSkipsOnlyThatDate() async throws {
        let model = await makeModel(clock: clock, activities: [classSeries()])
        let wednesday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 4)).first)
        let deleted = await model.delete(wednesday, scope: .thisOccurrence)
        XCTAssertTrue(deleted)
        XCTAssertTrue(model.blocks(on: Fixtures.date(2026, 11, 4)).isEmpty)
        XCTAssertEqual(model.blocks(on: Fixtures.date(2026, 11, 6)).count, 1)
        XCTAssertEqual(model.blocks(on: Fixtures.date(2026, 11, 11)).count, 1)
    }

    func testDeletingTheSeriesAlsoDeletesItsChangedOccurrences() async throws {
        let model = await makeModel(clock: clock, activities: [classSeries()])
        let wednesday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 4)).first)
        model.beginEditing(wednesday, scope: .thisOccurrence)
        var single = try XCTUnwrap(model.editor?.draft)
        single.title = "Moved"
        model.updateDraft(single)
        _ = await model.saveDraft()
        XCTAssertEqual(model.activities.count, 2)

        let monday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 9)).first)
        let deleted = await model.delete(monday, scope: .wholeSeries)
        XCTAssertTrue(deleted)
        XCTAssertTrue(model.activities.isEmpty)
    }

    func testFailedWriteKeepsTheDraftAndTheOldSchedule() async throws {
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store, activities: [classSeries()])
        store.failsWrites = true
        let occurrence = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 4)).first)
        model.beginEditing(occurrence, scope: .wholeSeries)
        var draft = try XCTUnwrap(model.editor?.draft)
        draft.title = "Will not save"
        model.updateDraft(draft)

        let saved = await model.saveDraft()
        XCTAssertFalse(saved)
        XCTAssertEqual(model.editor?.draft.title, "Will not save")
        XCTAssertEqual(model.editor?.isSaving, false)
        XCTAssertNotNil(model.editor?.failureMessage)
        XCTAssertEqual(model.activities.first?.title, "CSC 131")

        store.failsWrites = false
        let retried = await model.saveDraft()
        XCTAssertTrue(retried)
        XCTAssertEqual(model.activities.first?.title, "Will not save")
    }

    func testSavedEditsSurviveARelaunch() async throws {
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store, activities: [classSeries()])
        let wednesday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 4)).first)
        model.beginEditing(wednesday, scope: .thisOccurrence)
        var draft = try XCTUnwrap(model.editor?.draft)
        draft.timeZoneIdentifier = "America/Denver"
        model.updateDraft(draft)
        _ = await model.saveDraft()

        let relaunched = await makeModel(clock: clock, store: store)
        XCTAssertEqual(relaunched.activities, model.activities)
        let moved = try XCTUnwrap(relaunched.blocks(on: Fixtures.date(2026, 11, 4)).first)
        // 9:00 AM Mountain is 8:00 AM Pacific.
        XCTAssertEqual(LocalTime(moved.start, in: Fixtures.calendar), Fixtures.time(8, 0))
    }

    func testCalendarNavigationKeepsTheSelectedDateAcrossViews() async throws {
        let model = await makeModel(clock: clock)
        model.select(Fixtures.date(2026, 11, 18))
        model.setCalendarMode(.month)
        model.showNext()
        XCTAssertEqual(model.selectedDate, Fixtures.date(2026, 12, 18))
        model.setCalendarMode(.week)
        XCTAssertEqual(model.selectedDate, Fixtures.date(2026, 12, 18))
        XCTAssertEqual(model.calendarTitle, "Dec 13 – 19, 2026")
        model.showPrevious()
        XCTAssertEqual(model.selectedDate, Fixtures.date(2026, 12, 11))
        model.setCalendarMode(.day)
        model.showNext()
        XCTAssertEqual(model.selectedDate, Fixtures.date(2026, 12, 12))
        XCTAssertFalse(model.isShowingToday)
        model.showToday()
        XCTAssertEqual(model.selectedDate, Fixtures.date(2026, 11, 2))
        XCTAssertTrue(model.isShowingToday)
    }

    func testPreferredCalendarViewIsRemembered() async throws {
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store)
        model.setCalendarMode(.month)
        await model.flushPendingWrites()
        XCTAssertEqual(store.storedPreferences.calendarMode, .month)
        let relaunched = await makeModel(clock: clock, store: store)
        XCTAssertEqual(relaunched.calendarMode, .month)
    }

    func testDragCreationUsesTheSnappedInterval() async throws {
        let model = await makeModel(clock: clock)
        let interval = Fixtures.instant(2026, 11, 4, 22, 0)..<Fixtures.instant(2026, 11, 4, 23, 30)
        model.beginNewActivity(spanning: interval)
        let draft = try XCTUnwrap(model.editor?.draft)
        XCTAssertEqual(draft.date, Fixtures.date(2026, 11, 4))
        XCTAssertEqual(draft.startTime, Fixtures.time(22, 0))
        XCTAssertEqual(draft.endTime, Fixtures.time(23, 30))
    }

    func testSamplesLoadOnceAndClearWithTheirChangedOccurrences() async throws {
        let model = await makeModel(clock: clock)
        let loaded = await model.loadSamples()
        XCTAssertTrue(loaded)
        let again = await model.loadSamples()
        XCTAssertFalse(again)
        XCTAssertEqual(model.activities.count, 2)
        let monday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 2)).first)
        XCTAssertEqual(monday.title, "Sample morning class")
        model.beginEditing(monday, scope: .thisOccurrence)
        var draft = try XCTUnwrap(model.editor?.draft)
        draft.title = "Sample morning class, moved"
        model.updateDraft(draft)
        _ = await model.saveDraft()
        let cleared = await model.clearSamples()
        XCTAssertTrue(cleared)
        XCTAssertTrue(model.activities.isEmpty)
    }
}
