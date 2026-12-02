import Foundation
import TomTomKit
import XCTest
@testable import WaitItOutCore

/// Tuesday, November 3, 2026 at `hour`:`minute` Pacific.
private func tuesday(_ hour: Int, _ minute: Int, _ second: TimeInterval = 0) -> Date {
    Fixtures.instant(2026, 11, 3, hour, minute).addingTimeInterval(second)
}

final class ReturnScheduleTests: XCTestCase {
    /// The lab from the brief: noon to 5:15 PM, so the trip home compares 4:15 to 6:15 PM.
    private let start = tuesday(12, 0)
    private let end = tuesday(17, 15)

    func testDefaultWindowIsAnHourEitherSideOfTheEndEveryQuarterHour() {
        let schedule = ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: .standard, now: Fixtures.monday7AM)
        XCTAssertEqual(schedule.window, .planned)
        XCTAssertEqual(schedule.planned, tuesday(16, 15)...tuesday(18, 15))
        XCTAssertEqual(schedule.timings, [
            .at(tuesday(16, 15)), .at(tuesday(16, 30)), .at(tuesday(16, 45)), .at(tuesday(17, 0)), .at(tuesday(17, 15)),
            .at(tuesday(17, 30)), .at(tuesday(17, 45)), .at(tuesday(18, 0)), .at(tuesday(18, 15)),
        ])
    }

    func testDuringTheActivityOnlyLaterTimesRemainAndThereIsNoLeaveNow() {
        let schedule = ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: .standard, now: tuesday(16, 40))
        XCTAssertEqual(schedule.timings, [
            .at(tuesday(16, 45)), .at(tuesday(17, 0)), .at(tuesday(17, 15)), .at(tuesday(17, 30)),
            .at(tuesday(17, 45)), .at(tuesday(18, 0)), .at(tuesday(18, 15)),
        ])
    }

    func testAfterTheEndLeaveNowComesFirstThenTheTimesStillAhead() {
        let schedule = ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: .standard, now: tuesday(17, 40))
        XCTAssertEqual(schedule.timings, [.now, .at(tuesday(17, 45)), .at(tuesday(18, 0)), .at(tuesday(18, 15))])
    }

    func testATimeLessThanAMinuteAwayIsLeftToLeaveNow() {
        let schedule = ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: .standard, now: tuesday(17, 44, 30))
        XCTAssertEqual(schedule.timings, [.now, .at(tuesday(18, 0)), .at(tuesday(18, 15))])
    }

    /// No dead end once the window has passed: it moves forward on its own, comparing leaving
    /// now with waiting through the next hour, and keeps the passed window to name it.
    func testAPassedWindowMovesForwardOnItsOwn() {
        let moved = ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: .standard, now: tuesday(18, 20))
        XCTAssertEqual(moved.window, .rolling)
        XCTAssertEqual(moved.planned, tuesday(16, 15)...tuesday(18, 15))
        XCTAssertEqual(moved.compared, tuesday(18, 20)...tuesday(19, 20))
        XCTAssertEqual(moved.timings, [.now, .at(tuesday(18, 30)), .at(tuesday(18, 45)), .at(tuesday(19, 0)), .at(tuesday(19, 15))])
    }

    func testTheWindowMovesForwardWhenItsLastTimeArrives() {
        let schedule = ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: .standard, now: tuesday(18, 15))
        XCTAssertEqual(schedule.window, .rolling)
        XCTAssertEqual(schedule.timings.first, .now)
    }

    /// The moved window reaches as far past now as the window reaches past the end.
    func testTheMovedWindowKeepsTheChosenLengthAfterTheEnd() throws {
        let window = try XCTUnwrap(ReturnWindow(minutesBefore: 0, minutesAfter: 120))
        let schedule = ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: window, now: tuesday(19, 20))
        XCTAssertEqual(schedule.compared, tuesday(19, 20)...tuesday(21, 20))
        XCTAssertEqual(schedule.timings.count, 9, "Leave now and eight quarter hours")
        XCTAssertEqual(schedule.timings.last, .at(tuesday(21, 15)))
    }

    func testUntilThePlannedWindowHasPassedItStays() {
        let schedule = ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: .standard, now: tuesday(17, 40))
        XCTAssertEqual(schedule.window, .planned)
        XCTAssertEqual(schedule.timings.first, .now)
    }

    /// From the brief: a class ending at 9:50 AM is first compared from 8:50 to 10:50 AM.
    func testAClassEndingAt950ComparesFrom850To1050() {
        let schedule = ReturnPlanner.schedule(activityStart: tuesday(8, 0), activityEnd: tuesday(9, 50), window: .standard, now: Fixtures.monday7AM)
        XCTAssertEqual(schedule.planned, tuesday(8, 50)...tuesday(10, 50))
        XCTAssertEqual(schedule.timings.first, .at(tuesday(8, 50)))
        XCTAssertEqual(schedule.timings.last, .at(tuesday(10, 50)))
        XCTAssertEqual(schedule.timings.count, 9)
    }

    /// During the activity, leaving now is leaving early: offered only once that is allowed,
    /// and only once the person is there.
    func testLeavingNowDuringTheActivityNeedsLeavingEarlyAllowed() {
        let during = tuesday(16, 40)
        XCTAssertFalse(ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: .standard, now: during).timings.contains(.now))
        XCTAssertEqual(ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: .standard, now: during, offersLeavingNowEarly: true).timings.first, .now)
        XCTAssertFalse(ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: .standard, now: tuesday(11, 0), offersLeavingNowEarly: true).timings.contains(.now),
                       "Not before the activity starts")
    }

    /// A later occurrence's forecast compares from its end on: leaving early is decided on the day.
    func testAForecastComparesFromTheEndThroughTheTimeAfter() throws {
        let schedule = ReturnPlanner.forecastSchedule(activityEnd: end, window: .standard, now: Fixtures.monday7AM)
        XCTAssertEqual(schedule.timings, [.at(tuesday(17, 15)), .at(tuesday(17, 30)), .at(tuesday(17, 45)), .at(tuesday(18, 0)), .at(tuesday(18, 15))])
        let longer = try XCTUnwrap(ReturnWindow(minutesBefore: 60, minutesAfter: 45))
        XCTAssertEqual(ReturnPlanner.forecastSchedule(activityEnd: end, window: longer, now: Fixtures.monday7AM).timings.count, 4)
    }

    func testAWindowWithNothingBeforeTheEndStartsAtTheEnd() throws {
        let window = try XCTUnwrap(ReturnWindow(minutesBefore: 0, minutesAfter: 45))
        let schedule = ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: window, now: Fixtures.monday7AM)
        XCTAssertEqual(schedule.timings, [.at(tuesday(17, 15)), .at(tuesday(17, 30)), .at(tuesday(17, 45)), .at(tuesday(18, 0))])
    }

    /// Over three hours the times are half an hour apart, so at most 13 requests go to TomTom.
    func testAWideWindowComparesEveryHalfHour() throws {
        let window = try XCTUnwrap(ReturnWindow(minutesBefore: 90, minutesAfter: 180))
        let schedule = ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: window, now: Fixtures.monday7AM)
        XCTAssertEqual(schedule.timings, [
            .at(tuesday(15, 45)), .at(tuesday(16, 15)), .at(tuesday(16, 45)), .at(tuesday(17, 15)), .at(tuesday(17, 45)),
            .at(tuesday(18, 15)), .at(tuesday(18, 45)), .at(tuesday(19, 15)), .at(tuesday(19, 45)), .at(tuesday(20, 15)),
        ])
    }

    func testAWindowEdgeOffTheHalfHourStepIsStillCompared() throws {
        let window = try XCTUnwrap(ReturnWindow(minutesBefore: 45, minutesAfter: 180))
        let schedule = ReturnPlanner.schedule(activityStart: start, activityEnd: end, window: window, now: Fixtures.monday7AM)
        XCTAssertEqual(schedule.timings.first, .at(tuesday(16, 30)))
        XCTAssertEqual(schedule.timings.dropFirst().first, .at(tuesday(16, 45)))
        XCTAssertEqual(schedule.timings.last, .at(tuesday(20, 15)))
        XCTAssertEqual(schedule.timings.count, 9)
    }

    /// Leaving before an activity starts is not leaving it: a 9:00 to 9:50 class compares 9:05
    /// on, not 8:50, even though the window reaches an hour before the end.
    func testTimesBeforeTheActivityStartsAreNotCompared() {
        let schedule = ReturnPlanner.schedule(activityStart: tuesday(9, 0), activityEnd: tuesday(9, 50), window: .standard, now: Fixtures.monday7AM)
        XCTAssertEqual(schedule.planned, tuesday(9, 0)...tuesday(10, 50))
        XCTAssertEqual(schedule.timings, [
            .at(tuesday(9, 5)), .at(tuesday(9, 20)), .at(tuesday(9, 35)), .at(tuesday(9, 50)),
            .at(tuesday(10, 5)), .at(tuesday(10, 20)), .at(tuesday(10, 35)), .at(tuesday(10, 50)),
        ])
    }

    func testOnlyOfferedWindowSizesExist() {
        XCTAssertNil(ReturnWindow(minutesBefore: 20, minutesAfter: 60))
        XCTAssertNil(ReturnWindow(minutesBefore: 60, minutesAfter: 0), "The window always reaches past the end")
        XCTAssertNil(ReturnWindow(minutesBefore: -15, minutesAfter: 60))
        XCTAssertNotNil(ReturnWindow(minutesBefore: 120, minutesAfter: 180))
    }

    func testAnOvernightActivityComparesTimesOnTheDayItEnds() throws {
        let activity = Fixtures.oneTime(on: Fixtures.date(2026, 11, 3), start: Fixtures.time(22, 0), end: Fixtures.time(1, 0), arrival: Fixtures.time(21, 30))
        let occurrence = try XCTUnwrap(OccurrenceExpander.occurrence(of: activity, on: Fixtures.date(2026, 11, 3)))
        let schedule = ReturnPlanner.schedule(activityStart: occurrence.start, activityEnd: occurrence.end, window: .standard, now: Fixtures.monday7AM)
        XCTAssertEqual(schedule.timings.first, .at(Fixtures.instant(2026, 11, 4, 0, 0)))
        XCTAssertEqual(schedule.timings.last, .at(Fixtures.instant(2026, 11, 4, 2, 0)))
    }

    /// Clocks fall back at 2:00 AM on November 1, 2026: the window keeps two real hours, so its
    /// last time is the second 1:30 AM.
    func testFallBackKeepsTheWindowInElapsedTime() {
        let firstOneThirty = Fixtures.instant(2026, 11, 1, 1, 30)
        let schedule = ReturnPlanner.schedule(activityStart: firstOneThirty.addingTimeInterval(-3 * 3_600), activityEnd: firstOneThirty, window: .standard, now: Fixtures.instant(2026, 10, 31, 12, 0))
        let instants = schedule.timings.compactMap(\.instant)
        XCTAssertEqual(instants.count, 9)
        XCTAssertEqual(instants.first, Fixtures.instant(2026, 11, 1, 0, 30))
        XCTAssertEqual(instants.last, firstOneThirty.addingTimeInterval(3_600))
        XCTAssertEqual(Set(zip(instants, instants.dropFirst()).map { $1.timeIntervalSince($0) }), [900])
        XCTAssertEqual(LocalTime(instants[8], in: Fixtures.calendar), Fixtures.time(1, 30), "Wall time of the second 1:30 AM")
    }

    /// Clocks spring forward at 2:00 AM on March 8, 2026: 1:45 AM is followed by 3:00 AM.
    func testSpringForwardSkipsTheMissingHour() {
        let end = Fixtures.instant(2026, 3, 8, 1, 30)
        let schedule = ReturnPlanner.schedule(activityStart: end.addingTimeInterval(-3 * 3_600), activityEnd: end, window: .standard, now: Fixtures.instant(2026, 3, 7, 12, 0))
        let wallTimes = schedule.timings.compactMap(\.instant).map { LocalTime($0, in: Fixtures.calendar) }
        XCTAssertEqual(wallTimes, [
            Fixtures.time(0, 30), Fixtures.time(0, 45), Fixtures.time(1, 0), Fixtures.time(1, 15), Fixtures.time(1, 30),
            Fixtures.time(1, 45), Fixtures.time(3, 0), Fixtures.time(3, 15), Fixtures.time(3, 30),
        ])
    }

    func testAnActivityInAnotherZoneUsesItsOwnEnd() throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let activity = Fixtures.oneTime(on: Fixtures.date(2026, 11, 3), start: Fixtures.time(15, 0), end: Fixtures.time(17, 15), arrival: Fixtures.time(14, 30), zone: newYork.identifier)
        let occurrence = try XCTUnwrap(OccurrenceExpander.occurrence(of: activity, on: Fixtures.date(2026, 11, 3)))
        let schedule = ReturnPlanner.schedule(activityStart: occurrence.start, activityEnd: occurrence.end, window: .standard, now: Fixtures.monday7AM)
        XCTAssertEqual(schedule.planned.lowerBound, Fixtures.instant(2026, 11, 3, 16, 15, in: newYork))
        XCTAssertEqual(schedule.planned.upperBound, Fixtures.instant(2026, 11, 3, 15, 15), "6:15 PM Eastern is 3:15 PM Pacific")
    }
}

final class ReturnRecommenderTests: XCTestCase {
    private let trip = TripKey(origin: Place.sampleCampus.coordinate, destination: Place.sampleHome.coordinate, timing: .departNow)

    private func option(_ timing: ReturnTiming, minutes: Double?, early: Bool = false) -> ReturnOption {
        let state: DepartureState
        if let minutes {
            let leave = timing.instant ?? tuesday(17, 40)
            state = .estimate(DepartureStatus(
                departure: Departure(leaveAt: leave, arrival: leave.addingTimeInterval(minutes * 60), travelTime: minutes * 60, trafficDelay: 0,
                                     lengthInMeters: 11_000, basis: .forecast, fetchedAt: Fixtures.monday7AM, path: []),
                isOutOfDate: false, isUpdating: false, issue: nil
            ))
        } else {
            state = .loading
        }
        return ReturnOption(timing: timing, trip: trip, state: state, requiresLeavingEarly: early)
    }

    /// What the advice may pick from: an estimate, not passed, and early only when allowed.
    func testEligibleOptionsHaveAnEstimateLeaveLaterThanNowAndOnlyLeaveEarlyWhenAllowed() {
        let options = [
            option(.at(tuesday(16, 45)), minutes: 15, early: true),
            option(.at(tuesday(17, 15)), minutes: nil),
            option(.at(tuesday(17, 30)), minutes: 22),
            option(.at(tuesday(17, 45)), minutes: 24),
        ]
        XCTAssertEqual(ReturnRecommender.eligible(options, allowsLeavingEarly: false, now: tuesday(17, 0)).map(\.timing), [.at(tuesday(17, 30)), .at(tuesday(17, 45))])
        XCTAssertEqual(ReturnRecommender.eligible(options, allowsLeavingEarly: true, now: tuesday(16, 0)).count, 3)
    }

    func testArrivingHomeIsOneDriveAfterLeaving() {
        let later = option(.at(tuesday(17, 30)), minutes: 22)
        XCTAssertEqual(later.arrivalHome(now: tuesday(17, 0)), tuesday(17, 52))
        let now = option(.now, minutes: 20)
        XCTAssertEqual(now.leaveAt(now: tuesday(17, 41)), tuesday(17, 41))
        XCTAssertEqual(now.arrivalHome(now: tuesday(17, 41)), tuesday(18, 1), "Leaving now arrives one drive after the clock, not after the answer")
    }
}

final class ActivityPhaseTests: XCTestCase {
    private func occurrence(arrival: LocalTime) throws -> Occurrence {
        let activity = Fixtures.oneTime(on: Fixtures.date(2026, 11, 3), start: Fixtures.time(9, 0), end: Fixtures.time(10, 0), arrival: arrival)
        return try XCTUnwrap(OccurrenceExpander.occurrence(of: activity, on: Fixtures.date(2026, 11, 3)))
    }

    func testPhasesFollowTheArrivalStartAndEnd() throws {
        let class9AM = try occurrence(arrival: Fixtures.time(8, 30))
        XCTAssertEqual(ActivityPhase(occurrence: class9AM, now: tuesday(8, 29)), .upcoming)
        XCTAssertEqual(ActivityPhase(occurrence: class9AM, now: tuesday(8, 30)), .arrivalPassed)
        XCTAssertEqual(ActivityPhase(occurrence: class9AM, now: tuesday(9, 0)), .inProgress)
        XCTAssertEqual(ActivityPhase(occurrence: class9AM, now: tuesday(10, 0)), .ended)
    }

    /// An ideal arrival after the start (allowed with a warning) still has a trip to plan.
    func testALateArrivalIsStillUpcomingAfterTheStart() throws {
        let late = try occurrence(arrival: Fixtures.time(9, 20))
        XCTAssertEqual(ActivityPhase(occurrence: late, now: tuesday(9, 10)), .upcoming)
        XCTAssertEqual(ActivityPhase(occurrence: late, now: tuesday(9, 20)), .inProgress)
    }
}

final class NextScheduledOccurrenceTests: XCTestCase {
    /// Monday and Wednesday from November 2, 2026.
    private let series = Fixtures.weekly("CSC 131", firstDate: Fixtures.date(2026, 11, 2), days: [2, 4], start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(8, 15))

    private func monday() throws -> Occurrence {
        try XCTUnwrap(OccurrenceExpander.occurrence(of: series, on: Fixtures.date(2026, 11, 2)))
    }

    func testTheNextOccurrenceIsTheNextScheduledDayNotTomorrow() throws {
        let next = OccurrenceExpander.nextInSeries(of: try monday(), in: [series], after: Fixtures.instant(2026, 11, 2, 10, 0))
        XCTAssertEqual(next?.id.date, Fixtures.date(2026, 11, 4), "Monday's class next meets on Wednesday")
    }

    func testASkippedDateIsPassedOver() throws {
        var skipping = series
        skipping.skippedDates = [Fixtures.date(2026, 11, 4)]
        let next = OccurrenceExpander.nextInSeries(of: try XCTUnwrap(OccurrenceExpander.occurrence(of: skipping, on: Fixtures.date(2026, 11, 2))),
                                                   in: [skipping], after: Fixtures.instant(2026, 11, 2, 10, 0))
        XCTAssertEqual(next?.id.date, Fixtures.date(2026, 11, 9))
    }

    func testAnOccurrenceMovedOnItsOwnCountsForItsSeries() throws {
        var moving = series
        moving.skippedDates = [Fixtures.date(2026, 11, 4)]
        let moved = Activity(
            title: "CSC 131", date: Fixtures.date(2026, 11, 5), startTime: Fixtures.time(9, 0), endTime: Fixtures.time(9, 50),
            arrivalTime: Fixtures.time(8, 15), detachedFrom: SeriesLink(seriesID: moving.id, originalDate: Fixtures.date(2026, 11, 4))
        )
        let mondayClass = try XCTUnwrap(OccurrenceExpander.occurrence(of: moving, on: Fixtures.date(2026, 11, 2)))
        let next = OccurrenceExpander.nextInSeries(of: mondayClass, in: [moving, moved], after: Fixtures.instant(2026, 11, 2, 10, 0))
        XCTAssertEqual(next?.id, OccurrenceID(activityID: moved.id, date: Fixtures.date(2026, 11, 5)))

        let movedClass = try XCTUnwrap(OccurrenceExpander.occurrence(of: moved, on: Fixtures.date(2026, 11, 5)))
        let afterMoved = OccurrenceExpander.nextInSeries(of: movedClass, in: [moving, moved], after: Fixtures.instant(2026, 11, 5, 10, 0))
        XCTAssertEqual(afterMoved?.id, OccurrenceID(activityID: moving.id, date: Fixtures.date(2026, 11, 9)), "The moved class's series goes on")
    }

    func testAOneTimeActivityHasNoNextOccurrence() throws {
        let once = Fixtures.oneTime(on: Fixtures.date(2026, 11, 2), start: Fixtures.time(9, 0), end: Fixtures.time(10, 0), arrival: Fixtures.time(8, 30))
        let occurrence = try XCTUnwrap(OccurrenceExpander.occurrence(of: once, on: Fixtures.date(2026, 11, 2)))
        XCTAssertNil(OccurrenceExpander.nextInSeries(of: occurrence, in: [once], after: Fixtures.instant(2026, 11, 2, 11, 0)))
    }
}

final class TripTextTests: XCTestCase {
    func testRelativeDayNamesTodayTomorrowAndThenTheDate() {
        let now = Fixtures.monday7AM
        XCTAssertEqual(Fmt.relativeDay(Fixtures.instant(2026, 11, 2, 17, 0), now: now), "Today")
        XCTAssertEqual(Fmt.relativeDay(Fixtures.instant(2026, 11, 3, 8, 0), now: now), "Tomorrow")
        XCTAssertEqual(Fmt.relativeDay(Fixtures.instant(2026, 11, 4, 8, 0), now: now), "Wed, Nov 4")
    }

    func testOptionTimesNameTheDayWhenItChanges() {
        let times = [Fixtures.instant(2026, 11, 3, 23, 45), Fixtures.instant(2026, 11, 4, 0, 0), Fixtures.instant(2026, 11, 4, 0, 15)]
        XCTAssertEqual(Fmt.optionTimes(times, reference: times[0]), ["11:45 PM", "Wed 12:00 AM", "Wed 12:15 AM"])
    }

    func testOptionTimesThatWouldReadTheSameCarryTheirZone() {
        let firstOne = Fixtures.instant(2026, 11, 1, 1, 0)
        let times = [firstOne, firstOne.addingTimeInterval(900), firstOne.addingTimeInterval(3_600), firstOne.addingTimeInterval(4_500)]
        XCTAssertEqual(Fmt.optionTimes(times, reference: firstOne), ["1:00 AM PDT", "1:15 AM PDT", "1:00 AM PST", "1:15 AM PST"])
    }

    func testDayAndTimeLeavesOutTodayAndSaysTomorrow() {
        let now = Fixtures.monday7AM
        XCTAssertEqual(Fmt.dayAndTime(Fixtures.instant(2026, 11, 2, 17, 15), now: now), "5:15 PM")
        XCTAssertEqual(Fmt.dayAndTime(Fixtures.instant(2026, 11, 3, 17, 15), now: now), "tomorrow at 5:15 PM")
        XCTAssertEqual(Fmt.dayAndTime(Fixtures.instant(2026, 10, 30, 17, 15), now: now), "Fri, Oct 30 at 5:15 PM")
    }

    func testTimeRangeNamesTheDayItCrossesInto() {
        XCTAssertEqual(Fmt.timeRange(tuesday(16, 15)...tuesday(18, 15)), "4:15 PM – 6:15 PM")
        XCTAssertEqual(Fmt.timeRange(tuesday(22, 30)...Fixtures.instant(2026, 11, 4, 0, 30)), "10:30 PM – Wed 12:30 AM")
    }

    /// Leave times are cut to the minute, so drives and arrivals round up: leave plus drive is
    /// the arrival on screen, and nobody is told they get home earlier than TomTom says.
    func testDrivesAndArrivalsRoundUpToTheMinute() {
        XCTAssertEqual(Fmt.drive(36 * 60 + 36), "37 min")
        XCTAssertEqual(Fmt.drive(37 * 60), "37 min")
        XCTAssertEqual(Fmt.drive(60 * 60 + 1), "1 hr 1 min")
        XCTAssertEqual(Fmt.timeRoundedUp(tuesday(9, 50).addingTimeInterval(36 * 60 + 36)), "10:27 AM")
        XCTAssertEqual(Fmt.timeRoundedUp(tuesday(10, 27)), "10:27 AM")
        let leave = tuesday(8, 15).addingTimeInterval(-(48 * 60 + 24))
        XCTAssertEqual(Fmt.time(leave), "7:26 AM", "7:26:36 is shown as 7:26")
        XCTAssertEqual(Fmt.drive(48 * 60 + 24), "49 min", "7:26 plus 49 minutes is the 8:15 arrival")
    }

    /// The card compares drives the way it shows them: 20.9 and 21.1 minutes read 21 and 22.
    func testDriveMinutesAreTheMinutesShown() {
        XCTAssertEqual(Fmt.driveMinutes(20.9 * 60), 21)
        XCTAssertEqual(Fmt.driveMinutes(21 * 60), 21)
        XCTAssertEqual(Fmt.driveMinutes(21.1 * 60), 22)
    }

    /// The recommendation and the list read their times from one place, so on the fall-back
    /// night both say which 1:15 AM they mean.
    func testPlanLabelsKeepZonesOnAFallBackNightAndNameLeavingNow() {
        let end = Fixtures.instant(2026, 11, 1, 1, 30)
        let trip = TripKey(origin: Place.sampleCampus.coordinate, destination: Place.sampleHome.coordinate, timing: .departNow)
        func plan(now: Date) -> ReturnPlan {
            let schedule = ReturnPlanner.schedule(activityStart: end.addingTimeInterval(-3 * 3_600), activityEnd: end, window: .standard, now: now)
            return ReturnPlan(
                from: Place.sampleCampus, to: Place.sampleHome, activityStart: end.addingTimeInterval(-3 * 3_600), activityEnd: end, phase: .upcoming, window: .standard, waitLimit: .standard, schedule: schedule,
                options: schedule.timings.map { ReturnOption(timing: $0, trip: trip, state: .loading, requiresLeavingEarly: false) },
                advice: nil, allowsLeavingEarly: false, skipReason: nil
            )
        }
        let night = plan(now: Fixtures.instant(2026, 10, 31, 23, 0)).leaveLabels(now: Fixtures.instant(2026, 10, 31, 23, 0))
        XCTAssertEqual(night.first, "12:30 AM PDT")
        XCTAssertEqual(night[3], "1:15 AM PDT")
        XCTAssertEqual(night[7], "1:15 AM PST")

        let afterEnd = end.addingTimeInterval(10 * 60)
        XCTAssertEqual(plan(now: afterEnd).leaveLabels(now: afterEnd).first, "Leave now")
    }

    func testOrdinaryOptionTimesStayShort() {
        XCTAssertEqual(Fmt.optionTimes([tuesday(17, 15), tuesday(17, 30)], reference: tuesday(17, 15)), ["5:15 PM", "5:30 PM"])
    }
}
