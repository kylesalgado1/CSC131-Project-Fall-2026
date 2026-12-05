import Foundation
import XCTest
@testable import WaitItOutCore

final class ActivityValidatorTests: XCTestCase {
    private func draft(start: LocalTime = Fixtures.time(9, 0), end: LocalTime = Fixtures.time(10, 0), arrival: LocalTime = Fixtures.time(8, 30)) -> ActivityDraft {
        var draft = ActivityDraft.newActivity(on: Fixtures.date(2026, 11, 4), start: start, end: end)
        draft.title = "Lecture"
        draft.arrivalTime = arrival
        return draft
    }

    private func issues(_ draft: ActivityDraft) -> [ActivityIssue] {
        ActivityValidator.issues(for: draft, home: .sampleHome, campus: .sampleCampus)
    }

    func testValidDraftHasNoIssues() {
        XCTAssertEqual(issues(draft()), [])
    }

    func testEveryProblemIsReportedAtOnce() {
        var bad = draft(start: Fixtures.time(9, 0), end: Fixtures.time(9, 0))
        bad.title = "   "
        bad.repeats = true
        bad.repeatWeekdays = []
        bad.timeZoneIdentifier = "Mars/Olympus_Mons"
        let fields = Set(issues(bad).map(\.field))
        XCTAssertEqual(fields, [.title, .time, .repeatDays, .timeZone])
        XCTAssertTrue(ActivityValidator.hasErrors(issues(bad)))
    }

    func testOvernightRangeIsValidAndEqualTimesAreNot() {
        XCTAssertEqual(issues(draft(start: Fixtures.time(22, 0), end: Fixtures.time(6, 0), arrival: Fixtures.time(21, 30))), [])
        XCTAssertTrue(issues(draft(start: Fixtures.time(22, 0), end: Fixtures.time(22, 0))).contains { $0.field == .time && $0.severity == .error })
    }

    func testArrivalAfterStartWarnsButAllowsSaving() {
        let late = issues(draft(arrival: Fixtures.time(9, 15)))
        XCTAssertEqual(late.map(\.severity), [.warning])
        XCTAssertEqual(late.first?.message, "Ideal arrival is 15 minutes after the activity starts.")
        XCTAssertFalse(ActivityValidator.hasErrors(late))
    }

    func testArrivalAtOrAfterTheEndIsAnError() {
        let afterEnd = issues(draft(start: Fixtures.time(9, 0), end: Fixtures.time(10, 0), arrival: Fixtures.time(10, 0)))
        XCTAssertTrue(afterEnd.contains { $0.field == .arrival && $0.severity == .error })
    }

    func testArrivalTimeClosestToTheStartPicksTheDay() {
        XCTAssertEqual(ActivityDraft.arrivalDayOffset(arrival: Fixtures.time(23, 45), start: Fixtures.time(0, 30)), -1)
        XCTAssertEqual(ActivityDraft.arrivalDayOffset(arrival: Fixtures.time(9, 15), start: Fixtures.time(9, 0)), 0)
        XCTAssertEqual(ActivityDraft.arrivalDayOffset(arrival: Fixtures.time(0, 10), start: Fixtures.time(23, 50)), 1)
        XCTAssertEqual(ActivityDraft.arrivalDayOffset(arrival: Fixtures.time(7, 0), start: Fixtures.time(9, 0)), 0)
    }

    func testRepeatDaysMustIncludeTheFirstDate() {
        var series = draft()
        series.repeats = true
        series.repeatWeekdays = [2, 6]
        XCTAssertEqual(issues(series).map(\.message), ["Include Wednesday, the day of the first occurrence."])
        series.repeatWeekdays = [2, 4, 6]
        XCTAssertEqual(issues(series), [])
    }

    func testSkippedStartTimeOnSpringForwardWarns() {
        var night = ActivityDraft.newActivity(on: Fixtures.date(2027, 3, 14), start: Fixtures.time(2, 30), end: Fixtures.time(4, 0))
        night.title = "Telescope session"
        night.arrivalTime = Fixtures.time(1, 45)
        let found = issues(night)
        XCTAssertEqual(found.map(\.severity), [.warning])
        XCTAssertTrue(found.first?.message.contains("starts at 3:00 AM") ?? false)
    }

    func testDestinationAtHomeWarns() throws {
        var trip = draft()
        let home = try XCTUnwrap(Place(name: "My place", coordinate: Place.sampleHome.coordinate))
        trip.destination = .place(home)
        XCTAssertEqual(issues(trip).map(\.field), [.destination])
    }

    func testChangeDetectionIgnoresWhatSavingIgnores() {
        let original = draft()
        var edited = original
        edited.title = "Lecture  "
        edited.repeatWeekdays = [3]
        XCTAssertFalse(edited.hasChanges(comparedTo: original), "Trailing spaces and repeat days while repeat is off")
        edited.arrivalTime = Fixtures.time(8, 45)
        XCTAssertTrue(edited.hasChanges(comparedTo: original))
    }

    func testMovingTheStartKeepsDurationAndLead() {
        var moving = draft(start: Fixtures.time(23, 0), end: Fixtures.time(0, 30), arrival: Fixtures.time(22, 40))
        moving.moveStart(to: Fixtures.time(23, 30))
        XCTAssertEqual(moving.endTime, Fixtures.time(1, 0))
        XCTAssertEqual(moving.arrivalTime, Fixtures.time(23, 10))
    }

    func testMovingTheDateOfASingleDaySeriesFollowsTheWeekday() {
        var series = draft()
        series.repeats = true
        series.repeatWeekdays = [4]
        series.moveDate(to: Fixtures.date(2026, 11, 5))
        XCTAssertEqual(series.repeatWeekdays, [5])
        series.repeatWeekdays = [2, 5]
        series.moveDate(to: Fixtures.date(2026, 11, 6))
        XCTAssertEqual(series.repeatWeekdays, [2, 5], "Several days are left for validation to flag")
    }
}

final class CalendarNavigatorTests: XCTestCase {
    private let navigator = CalendarNavigator(timeZone: Fixtures.zone)

    func testStepsByDayWeekAndMonth() {
        let date = Fixtures.date(2026, 1, 31)
        XCTAssertEqual(navigator.moved(date, by: 1, in: .day), Fixtures.date(2026, 2, 1))
        XCTAssertEqual(navigator.moved(date, by: -1, in: .week), Fixtures.date(2026, 1, 24))
        XCTAssertEqual(navigator.moved(date, by: 1, in: .month), Fixtures.date(2026, 2, 28))
        XCTAssertEqual(navigator.moved(Fixtures.date(2026, 3, 31), by: -1, in: .month), Fixtures.date(2026, 2, 28))
    }

    func testWeekRunsSundayToSaturday() {
        let week = navigator.week(containing: Fixtures.date(2026, 11, 4))
        XCTAssertEqual(week.first, Fixtures.date(2026, 11, 1))
        XCTAssertEqual(week.last, Fixtures.date(2026, 11, 7))
        XCTAssertEqual(navigator.week(containing: Fixtures.date(2026, 11, 1)).first, Fixtures.date(2026, 11, 1))
    }

    func testMonthGridHasWholeWeeksCoveringTheMonth() {
        let november = navigator.monthWeeks(containing: Fixtures.date(2026, 11, 18))
        XCTAssertEqual(november.count, 5)
        XCTAssertEqual(november.first?.first, Fixtures.date(2026, 11, 1))
        XCTAssertEqual(november.last?.last, Fixtures.date(2026, 12, 5))
        // February 2026 starts on a Sunday and has 28 days: exactly four rows.
        XCTAssertEqual(navigator.monthWeeks(containing: Fixtures.date(2026, 2, 10)).count, 4)
        // August 2026 starts on a Saturday: six rows.
        XCTAssertEqual(navigator.monthWeeks(containing: Fixtures.date(2026, 8, 10)).count, 6)
    }

    func testTitles() {
        let today = Fixtures.date(2026, 11, 3)
        XCTAssertEqual(navigator.title(for: Fixtures.date(2026, 11, 4), mode: .day, today: today), "Wednesday, November 4")
        XCTAssertEqual(navigator.title(for: Fixtures.date(2027, 1, 4), mode: .day, today: today), "Monday, January 4, 2027")
        XCTAssertEqual(navigator.title(for: Fixtures.date(2026, 11, 4), mode: .week, today: today), "Nov 1 – 7, 2026")
        XCTAssertEqual(navigator.title(for: Fixtures.date(2026, 10, 27), mode: .week, today: today), "Oct 25 – 31, 2026")
        XCTAssertEqual(navigator.title(for: Fixtures.date(2026, 12, 30), mode: .week, today: today), "Dec 27, 2026 – Jan 2, 2027")
        XCTAssertEqual(navigator.title(for: Fixtures.date(2026, 11, 4), mode: .month, today: today), "November 2026")
    }

    func testDayRangesFollowDaylightSaving() {
        let fallBack = navigator.range(of: Fixtures.date(2026, 11, 1))
        XCTAssertEqual(fallBack.upperBound.timeIntervalSince(fallBack.lowerBound), 25 * 3_600)
        let week = navigator.visibleRange(for: .week, containing: Fixtures.date(2026, 11, 4))
        XCTAssertEqual(week.lowerBound, Fixtures.instant(2026, 11, 1, 0, 0))
        XCTAssertEqual(week.upperBound, Fixtures.instant(2026, 11, 8, 0, 0))
    }

    func testGridSnapMakesQuarterHourIntervalsInsideTheDay() throws {
        let day = navigator.range(of: Fixtures.date(2026, 11, 4))
        let layout = DayTimelineLayout(day: day, hourHeight: 60)
        let interval = try XCTUnwrap(GridSnap.interval(layout: layout, fromOffset: 9 * 60 + 7, toOffset: 10 * 60 + 2))
        XCTAssertEqual(interval.lowerBound, Fixtures.instant(2026, 11, 4, 9, 0))
        XCTAssertEqual(interval.upperBound, Fixtures.instant(2026, 11, 4, 10, 0))
        XCTAssertNil(GridSnap.interval(layout: layout, fromOffset: 100, toOffset: 105), "Too short to be a drag")
        let atEnd = try XCTUnwrap(GridSnap.interval(layout: layout, fromOffset: layout.height - 20, toOffset: layout.height))
        XCTAssertEqual(atEnd.upperBound, day.upperBound)
        XCTAssertEqual(atEnd.upperBound.timeIntervalSince(atEnd.lowerBound), 15 * 60)
    }
}
