import Foundation
import XCTest
@testable import WaitItOutCore

final class LocalTimeTests: XCTestCase {
    private let calendar = Fixtures.calendar

    func testLocalDateArithmeticAndMonthClamping() {
        let jan31 = Fixtures.date(2027, 1, 31)
        XCTAssertEqual(jan31.adding(months: 1, in: calendar), Fixtures.date(2027, 2, 28))
        XCTAssertEqual(Fixtures.date(2028, 1, 31).adding(months: 1, in: calendar), Fixtures.date(2028, 2, 29))
        XCTAssertEqual(Fixtures.date(2026, 12, 15).adding(months: 1, in: calendar), Fixtures.date(2027, 1, 15))
        XCTAssertEqual(Fixtures.date(2026, 1, 15).adding(months: -1, in: calendar), Fixtures.date(2025, 12, 15))
        XCTAssertEqual(Fixtures.date(2026, 12, 31).adding(days: 1, in: calendar), Fixtures.date(2027, 1, 1))
        XCTAssertEqual(Fixtures.date(2026, 11, 4).weekday(in: calendar), 4)
        XCTAssertEqual(Fixtures.date(2026, 11, 1).days(until: Fixtures.date(2026, 11, 8), in: calendar), 7)
    }

    func testParsingRejectsImpossibleDatesAndTimes() {
        XCTAssertEqual(LocalDate(isoString: "2026-11-04"), Fixtures.date(2026, 11, 4))
        XCTAssertNil(LocalDate(isoString: "2026-02-30"))
        XCTAssertNil(LocalDate(isoString: "2026-13-01"))
        XCTAssertNil(LocalDate(isoString: "26-11-04"))
        XCTAssertEqual(LocalTime(isoString: "08:15"), Fixtures.time(8, 15))
        XCTAssertNil(LocalTime(isoString: "24:00"))
        XCTAssertNil(LocalTime(isoString: "8:15"))
    }

    func testFallBackDayIsTwentyFiveHoursAndRepeatedTimeResolvesToFirst() throws {
        // November 1, 2026: Pacific clocks fall back from 2:00 AM PDT to 1:00 AM PST.
        let range = try XCTUnwrap(Fixtures.date(2026, 11, 1).range(in: calendar))
        XCTAssertEqual(range.upperBound.timeIntervalSince(range.lowerBound), 25 * 3_600)
        let first = try XCTUnwrap(LocalTimeResolver.instant(of: Fixtures.time(1, 30), on: Fixtures.date(2026, 11, 1), in: calendar))
        XCTAssertEqual(first.timeIntervalSince(range.lowerBound), 90 * 60, "1:30 AM is the first, daylight-time instance")
    }

    func testSpringForwardSkippedTimeResolvesToFirstInstantAfterTheGap() throws {
        // March 14, 2027: Pacific clocks jump from 2:00 AM to 3:00 AM.
        let day = Fixtures.date(2027, 3, 14)
        let range = try XCTUnwrap(day.range(in: calendar))
        XCTAssertEqual(range.upperBound.timeIntervalSince(range.lowerBound), 23 * 3_600)
        let resolved = try XCTUnwrap(LocalTimeResolver.instant(of: Fixtures.time(2, 30), on: day, in: calendar))
        XCTAssertEqual(LocalTime(resolved, in: calendar), Fixtures.time(3, 0))
        XCTAssertTrue(LocalTimeResolver.isSkipped(Fixtures.time(2, 30), on: day, in: calendar))
        XCTAssertFalse(LocalTimeResolver.isSkipped(Fixtures.time(3, 30), on: day, in: calendar))
        let midnight = try XCTUnwrap(LocalTimeResolver.instant(of: Fixtures.time(0, 0), on: day, in: calendar))
        XCTAssertEqual(midnight, range.lowerBound)
    }
}

final class OccurrenceExpanderTests: XCTestCase {
    private let calendar = Fixtures.calendar

    func testWeeklySeriesExpandsOnItsWeekdaysFromTheFirstDate() {
        let series = Fixtures.weekly(firstDate: Fixtures.date(2026, 11, 4), days: [2, 4, 6], start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(8, 15))
        let week = Fixtures.instant(2026, 11, 1, 0, 0)..<Fixtures.instant(2026, 11, 15, 0, 0)
        let dates = OccurrenceExpander.occurrences(of: [series], in: week).map(\.id.date)
        // Monday the 2nd is before the first date, so the series starts on Wednesday the 4th.
        XCTAssertEqual(dates, [Fixtures.date(2026, 11, 4), Fixtures.date(2026, 11, 6), Fixtures.date(2026, 11, 9), Fixtures.date(2026, 11, 11), Fixtures.date(2026, 11, 13)])
    }

    func testSkippedDatesAreLeftOut() {
        var series = Fixtures.weekly(firstDate: Fixtures.date(2026, 11, 2), days: [2], start: Fixtures.time(9, 0), end: Fixtures.time(10, 0), arrival: Fixtures.time(8, 30))
        series.skippedDates = [Fixtures.date(2026, 11, 9)]
        let range = Fixtures.instant(2026, 11, 1, 0, 0)..<Fixtures.instant(2026, 11, 22, 0, 0)
        XCTAssertEqual(OccurrenceExpander.occurrences(of: [series], in: range).map(\.id.date), [Fixtures.date(2026, 11, 2), Fixtures.date(2026, 11, 16)])
        XCTAssertNil(OccurrenceExpander.occurrence(of: series, on: Fixtures.date(2026, 11, 9)))
    }

    func testOvernightActivityEndsTheNextDayAndShowsOnBothDays() throws {
        let shift = Fixtures.oneTime("Night lab", on: Fixtures.date(2026, 11, 4), start: Fixtures.time(22, 0), end: Fixtures.time(6, 0), arrival: Fixtures.time(21, 30))
        let occurrence = try XCTUnwrap(OccurrenceExpander.occurrence(of: shift, on: Fixtures.date(2026, 11, 4)))
        XCTAssertEqual(occurrence.end, Fixtures.instant(2026, 11, 5, 6, 0))
        XCTAssertEqual(occurrence.duration, 8 * 3_600)
        let thursday = try XCTUnwrap(Fixtures.date(2026, 11, 5).range(in: calendar))
        XCTAssertEqual(OccurrenceExpander.occurrences(of: [shift], in: thursday).count, 1)
    }

    func testOvernightAcrossFallBackUsesWallClockEnd() throws {
        // 11 PM Saturday to 7 AM Sunday on the night the clocks fall back: nine elapsed hours.
        let shift = Fixtures.oneTime(on: Fixtures.date(2026, 10, 31), start: Fixtures.time(23, 0), end: Fixtures.time(7, 0), arrival: Fixtures.time(22, 30))
        let occurrence = try XCTUnwrap(OccurrenceExpander.occurrence(of: shift, on: Fixtures.date(2026, 10, 31)))
        XCTAssertEqual(occurrence.duration, 9 * 3_600)
        XCTAssertEqual(LocalTime(occurrence.end, in: calendar), Fixtures.time(7, 0))
    }

    func testWeeklyClassKeepsItsWallTimeAcrossDaylightSavingChange() {
        let series = Fixtures.weekly(firstDate: Fixtures.date(2026, 10, 26), days: [2], start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(8, 15))
        let range = Fixtures.instant(2026, 10, 25, 0, 0)..<Fixtures.instant(2026, 11, 8, 0, 0)
        let occurrences = OccurrenceExpander.occurrences(of: series.isRepeating ? [series] : [], in: range)
        XCTAssertEqual(occurrences.count, 2)
        for occurrence in occurrences {
            XCTAssertEqual(LocalTime(occurrence.start, in: calendar), Fixtures.time(9, 0))
            XCTAssertEqual(LocalTime(occurrence.idealArrival, in: calendar), Fixtures.time(8, 15))
        }
        // A week apart in wall time, but 7 days plus one hour of elapsed time across the change.
        XCTAssertEqual(occurrences[1].start.timeIntervalSince(occurrences[0].start), 7 * 86_400 + 3_600)
    }

    func testArrivalTheEveningBeforeAMidnightStart() throws {
        let activity = Fixtures.oneTime(on: Fixtures.date(2026, 11, 5), start: Fixtures.time(0, 30), end: Fixtures.time(2, 0), arrival: Fixtures.time(23, 45), arrivalDayOffset: -1)
        let occurrence = try XCTUnwrap(OccurrenceExpander.occurrence(of: activity, on: Fixtures.date(2026, 11, 5)))
        XCTAssertEqual(occurrence.lead, 45 * 60)
        // Included on Wednesday because its ideal arrival falls on Wednesday evening.
        let wednesday = try XCTUnwrap(Fixtures.date(2026, 11, 4).range(in: calendar))
        XCTAssertEqual(OccurrenceExpander.occurrences(of: [activity], in: wednesday).count, 1)
    }

    func testActivityInAnotherZoneResolvesInItsOwnZone() throws {
        let eastern = "America/New_York"
        let call = Fixtures.oneTime(on: Fixtures.date(2026, 11, 4), start: Fixtures.time(12, 0), end: Fixtures.time(13, 0), arrival: Fixtures.time(11, 45), zone: eastern)
        let occurrence = try XCTUnwrap(OccurrenceExpander.occurrence(of: call, on: Fixtures.date(2026, 11, 4)))
        XCTAssertEqual(LocalTime(occurrence.start, in: calendar), Fixtures.time(9, 0), "Noon Eastern is 9 AM Pacific")
    }

    func testNextOccurrenceSkipsStartedAndSkippedOnes() throws {
        var series = Fixtures.weekly(firstDate: Fixtures.date(2026, 11, 2), days: [2, 4], start: Fixtures.time(9, 0), end: Fixtures.time(10, 0), arrival: Fixtures.time(8, 30))
        series.skippedDates = [Fixtures.date(2026, 11, 4)]
        let next = try XCTUnwrap(OccurrenceExpander.nextOccurrence(of: series, after: Fixtures.instant(2026, 11, 2, 9, 30)))
        XCTAssertEqual(next.id.date, Fixtures.date(2026, 11, 9))
        let oneTime = Fixtures.oneTime(on: Fixtures.date(2026, 11, 2), start: Fixtures.time(9, 0), end: Fixtures.time(10, 0), arrival: Fixtures.time(8, 30))
        XCTAssertNil(OccurrenceExpander.nextOccurrence(of: oneTime, after: Fixtures.instant(2026, 11, 2, 9, 30)))
    }

    func testOverlapLayoutPutsOverlappingBlocksSideBySide() throws {
        let day = Fixtures.date(2026, 11, 4)
        let a = Fixtures.oneTime("A", on: day, start: Fixtures.time(9, 0), end: Fixtures.time(11, 0), arrival: Fixtures.time(8, 30))
        let b = Fixtures.oneTime("B", on: day, start: Fixtures.time(10, 0), end: Fixtures.time(12, 0), arrival: Fixtures.time(9, 30))
        let c = Fixtures.oneTime("C", on: day, start: Fixtures.time(11, 0), end: Fixtures.time(12, 30), arrival: Fixtures.time(10, 30))
        let d = Fixtures.oneTime("D", on: day, start: Fixtures.time(14, 0), end: Fixtures.time(15, 0), arrival: Fixtures.time(13, 30))
        let range = try XCTUnwrap(day.range(in: calendar))
        let placed = OverlapLayout.columns(for: OccurrenceExpander.occurrences(of: [a, b, c, d], in: range))
        let byTitle = Dictionary(uniqueKeysWithValues: placed.map { ($0.occurrence.title, $0) })
        XCTAssertEqual(byTitle["A"]?.column, 0)
        XCTAssertEqual(byTitle["B"]?.column, 1)
        XCTAssertEqual(byTitle["C"]?.column, 0, "C reuses A's column once A has ended")
        XCTAssertEqual(byTitle["A"]?.columnCount, 2)
        XCTAssertEqual(byTitle["D"]?.columnCount, 1)
    }
}
