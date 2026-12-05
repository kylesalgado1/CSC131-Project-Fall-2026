import Foundation
import Synchronization
import TomTomKit
import XCTest
@testable import WaitItOutCore

/// Monday, November 2, 2026 at `hour`:`minute` Pacific.
private func monday(_ hour: Int, _ minute: Int) -> Date {
    Fixtures.instant(2026, 11, 2, hour, minute)
}

/// Wednesday, November 4, 2026 at `hour`:`minute` Pacific.
private func wednesday(_ hour: Int, _ minute: Int) -> Date {
    Fixtures.instant(2026, 11, 4, hour, minute)
}

/// TomTom answers that depend on when the drive home leaves: heavy at 9:50 AM, easing by 10:05,
/// building again by 10:50. Leaving now follows `nowMinutes`, standing in for live traffic, and
/// `failure` makes every request fail. Later trips carry TomTom's time-of-day traffic.
final class TrafficScript: Sendable {
    private struct State {
        var nowMinutes: Double = 30
        var failure: TomTomFailure?
    }

    private let state = Mutex(State())

    /// Minutes of driving by Pacific wall time of leaving.
    static let byWallTime: [Int: Double] = [
        8 * 60 + 50: 28, 9 * 60 + 5: 28, 9 * 60 + 20: 28, 9 * 60 + 35: 28,
        9 * 60 + 50: 30, 10 * 60 + 5: 22, 10 * 60 + 20: 22.5, 10 * 60 + 35: 26, 10 * 60 + 50: 30,
    ]

    var nowMinutes: Double {
        get { state.withLock { $0.nowMinutes } }
        set { state.withLock { $0.nowMinutes = newValue } }
    }

    var failure: TomTomFailure? {
        get { state.withLock { $0.failure } }
        set { state.withLock { $0.failure = newValue } }
    }

    func answer(_ query: RouteQuery) -> Result<RouteEstimate, TomTomFailure> {
        let (now, failure) = state.withLock { ($0.nowMinutes, $0.failure) }
        if let failure { return .failure(failure) }
        switch query.timing {
        case .departNow:
            return .success(Fixtures.estimate(minutes: now))
        case .departAt(let date):
            let parts = Fixtures.calendar.dateComponents([.hour, .minute], from: date)
            let key = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            return .success(Fixtures.estimate(minutes: Self.byWallTime[key] ?? 27, timeOfDay: true))
        case .arriveAt:
            return .success(Fixtures.estimate(minutes: 25, timeOfDay: true))
        }
    }
}

/// The Leave time and Next occurrence cards through the model: the brief's checks of current
/// time, future occurrences, adjustable windows, leaving early, passed windows, missing history,
/// unavailable traffic, time zones, and TomTom failures.
@MainActor
final class ModelLeaveTimeTests: XCTestCase {
    private let clock = TestClock(Fixtures.monday7AM)
    private let script = TrafficScript()
    private let home = Place.sampleHome.coordinate
    private let campus = Place.sampleCampus.coordinate

    /// Monday, Wednesday, and Friday 8:00 to 9:50 AM on campus, arrive by 7:45, from `firstDate`.
    private func classSeries(from firstDate: LocalDate = Fixtures.date(2026, 11, 2), zone: String = Fixtures.zone.identifier, start: LocalTime = Fixtures.time(8, 0), end: LocalTime = Fixtures.time(9, 50)) -> Activity {
        Fixtures.weekly("CSC 131", firstDate: firstDate, days: [2, 4, 6], start: start, end: end, arrival: start.adding(minutes: -15), zone: zone)
    }

    private func makeScriptedModel(key: String? = testAPIKey, store: InMemoryScheduleStore = InMemoryScheduleStore(), activities: [Activity]? = nil) async -> (WaitItOutModel, ScriptedRoutes) {
        let script = self.script
        let routes = ScriptedRoutes { script.answer($0) }
        let model = await makeModel(clock: clock, store: store, routes: routes, key: key, activities: activities ?? [classSeries()])
        return (model, routes)
    }

    private func openMondayClass(_ model: WaitItOutModel) throws -> Occurrence {
        let occurrence = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 2)).first)
        model.showDetails(occurrence)
        return occurrence
    }

    private func answered(_ model: WaitItOutModel, _ occurrence: Occurrence) -> Bool {
        let options = model.returnPlan(for: occurrence).options
        return !options.isEmpty && options.allSatisfy { $0.travelTime != nil }
    }

    private func departures(_ routes: ScriptedRoutes, on day: Int) -> [Date] {
        routes.receivedQueries.compactMap(\.departAt).filter { Fixtures.calendar.component(.day, from: $0) == day }
    }

    // MARK: The recommendation

    /// The brief's example: a class ending at 9:50 AM is compared from 8:50 to 10:50 AM on the
    /// route from campus to home, and the best estimate is a window, not one mandatory time.
    func testTheCardComparesAnHourEitherSideOfTheEndAndSuggestsAWindow() async throws {
        let (model, _) = await makeScriptedModel()
        let lecture = try openMondayClass(model)
        await expectEventually { self.answered(model, lecture) }

        let plan = model.returnPlan(for: lecture)
        XCTAssertEqual(plan.from, .sampleCampus, "The route evaluated starts at the activity")
        XCTAssertEqual(plan.to, .sampleHome)
        XCTAssertEqual(plan.options.compactMap(\.timing.instant), stride(from: 0, through: 8, by: 1).map { monday(8, 50).addingTimeInterval(TimeInterval($0 * 900)) })
        XCTAssertEqual(plan.options.filter(\.requiresLeavingEarly).count, 4, "8:50 to 9:35 require leaving early")
        let advice = try XCTUnwrap(plan.advice)
        XCTAssertEqual(advice.kind, .wait)
        XCTAssertEqual(advice.recommended.timing, .at(monday(10, 5)))
        XCTAssertEqual(LeaveTimeText.headline(advice, labels: plan.labelsByTiming(now: model.currentTime), now: model.currentTime), "Estimated best window: 10:05–10:20 AM")
        XCTAssertEqual(plan.cardState, .advice(advice))
        XCTAssertEqual(plan.path, Fixtures.estimate(minutes: 22).path, "The details draw the route evaluated")
    }

    /// As time passes the card follows the clock and new traffic, and a passed time is never
    /// suggested: at 10:06 the 10:05 departure is gone and leaving now has eased.
    func testAsTimePassesTheAdviceFollowsTheClockAndNeverPointsBack() async throws {
        clock.set(monday(9, 55))
        let (model, _) = await makeScriptedModel()
        let lecture = try openMondayClass(model)
        await expectEventually { self.answered(model, lecture) }
        XCTAssertEqual(model.returnPlan(for: lecture).options.first?.timing, .now)
        XCTAssertEqual(model.returnPlan(for: lecture).recommended?.timing, .at(monday(10, 5)), "Waiting ten minutes saves eight")

        script.nowMinutes = 23
        clock.set(monday(10, 6))
        model.tick()
        let passed = model.returnPlan(for: lecture)
        XCTAssertFalse(passed.options.contains { $0.timing == .at(monday(10, 5)) })
        XCTAssertNotEqual(passed.recommended?.timing, .at(monday(10, 5)), "Never a departure that has passed")
        await expectEventually { model.returnPlan(for: lecture).options.first?.state.departure?.fetchedAt == monday(10, 6) }
        let eased = model.returnPlan(for: lecture)
        XCTAssertEqual(eased.recommended?.timing, .now, "Live traffic eased, so waiting no longer pays")
        XCTAssertEqual(eased.advice?.kind, .leaveRightAway)
    }

    /// No "activity ended" dead end: once the window has passed it moves forward on its own.
    func testWhenTheWindowHasPassedLeavingNowIsStillComparedWithWaiting() async throws {
        clock.set(monday(11, 0))
        let (model, routes) = await makeScriptedModel()
        let lecture = try openMondayClass(model)
        await expectEventually { self.answered(model, lecture) }
        let plan = model.returnPlan(for: lecture)
        XCTAssertEqual(plan.schedule.window, .rolling)
        XCTAssertEqual(plan.options.map(\.timing), [.now, .at(monday(11, 15)), .at(monday(11, 30)), .at(monday(11, 45)), .at(monday(12, 0))])
        XCTAssertNotNil(plan.advice)

        clock.set(monday(11, 20))
        model.tick()
        XCTAssertEqual(model.returnPlan(for: lecture).options.map(\.timing), [.now, .at(monday(11, 30)), .at(monday(11, 45)), .at(monday(12, 0)), .at(monday(12, 15))])
        await expectEventually { routes.receivedQueries.contains { $0.departAt == monday(12, 15) } }
    }

    // MARK: Preferences

    func testTheWaitLimitAndWindowAreRememberedAndKeepTheChoicesMade() async throws {
        let store = InMemoryScheduleStore()
        let (model, routes) = await makeScriptedModel(store: store)
        let lecture = try openMondayClass(model)
        await expectEventually { self.answered(model, lecture) }
        XCTAssertEqual(model.returnPlan(for: lecture).recommended?.timing, .at(monday(10, 5)))

        let asked = routes.receivedQueries.count
        model.setWaitLimit(try XCTUnwrap(WaitLimit(minutes: 0)))
        XCTAssertEqual(model.returnPlan(for: lecture).advice?.kind, .leaveRightAway)
        XCTAssertEqual(model.returnPlan(for: lecture).recommended?.timing, .at(monday(9, 50)), "Not willing to wait: leave when it ends")
        await settle()
        XCTAssertEqual(routes.receivedQueries.count, asked, "A new limit only recalculates")

        model.setAllowsLeavingEarly(true, for: lecture)
        model.setReturnWindow(try XCTUnwrap(ReturnWindow(minutesBefore: 0, minutesAfter: 120)))
        XCTAssertEqual(model.returnPlan(for: lecture).schedule.planned, monday(9, 50)...monday(11, 50))
        await expectEventually { routes.receivedQueries.contains { $0.departAt == monday(11, 50) } }
        XCTAssertTrue(model.allowsLeavingEarly(lecture), "Changing the window keeps leaving early allowed")
        XCTAssertEqual(model.preferences.waitLimit.minutes, 0)

        await model.flushPendingWrites()
        XCTAssertEqual(store.storedPreferences.waitLimit, WaitLimit(minutes: 0))
        XCTAssertEqual(store.storedPreferences.returnWindow, ReturnWindow(minutesBefore: 0, minutesAfter: 120))
    }

    /// During class, leaving now means leaving early: offered once allowed, then suggested only
    /// when it saves enough driving, and always marked.
    func testAllowingLeavingEarlyDuringTheActivityOffersLeavingNow() async throws {
        clock.set(monday(9, 20))
        script.nowMinutes = 18
        let (model, routes) = await makeScriptedModel()
        let lecture = try openMondayClass(model)
        await expectEventually { self.answered(model, lecture) }
        XCTAssertFalse(model.returnPlan(for: lecture).options.contains { $0.timing == .now })
        XCTAssertEqual(model.returnPlan(for: lecture).recommended?.timing, .at(monday(10, 5)))

        model.setAllowsLeavingEarly(true, for: lecture)
        let allowed = model.returnPlan(for: lecture)
        XCTAssertEqual(allowed.options.first?.timing, .now)
        XCTAssertEqual(allowed.options.first?.requiresLeavingEarly, true)
        await expectEventually { routes.receivedQueries.contains { $0.timing == .departNow && $0.origin == self.campus } }
        await expectEventually { model.returnPlan(for: lecture).recommended?.timing == .now }
        let advice = try XCTUnwrap(model.returnPlan(for: lecture).advice)
        XCTAssertEqual(advice.kind, .leaveEarly)
        XCTAssertTrue(advice.recommended.requiresLeavingEarly)
        XCTAssertEqual(LeaveTimeText.headline(advice, labels: model.returnPlan(for: lecture).labelsByTiming(now: model.currentTime), now: model.currentTime), "Leave now")

        model.setAllowsLeavingEarly(false, for: lecture)
        XCTAssertFalse(model.returnPlan(for: lecture).options.contains { $0.timing == .now })
        XCTAssertEqual(model.returnPlan(for: lecture).recommended?.timing, .at(monday(10, 5)))
    }

    /// New traffic changes the suggestion, never the person's choices.
    func testNewTrafficChangesTheAdviceButNotTheChoicesMade() async throws {
        clock.set(monday(9, 20))
        let (model, _) = await makeScriptedModel()
        let lecture = try openMondayClass(model)
        model.setAllowsLeavingEarly(true, for: lecture)
        model.setWaitLimit(try XCTUnwrap(WaitLimit(minutes: 30)))
        await expectEventually { self.answered(model, lecture) }
        XCTAssertEqual(model.returnPlan(for: lecture).recommended?.timing, .at(monday(10, 5)), "Leaving now (30 minutes) saves nothing yet")

        script.nowMinutes = 12
        clock.set(monday(9, 26))
        model.tick()
        await expectEventually { model.returnPlan(for: lecture).recommended?.timing == .now }
        XCTAssertEqual(model.returnPlan(for: lecture).advice?.kind, .leaveEarly)
        XCTAssertTrue(model.allowsLeavingEarly(lecture), "The person's choices stay as the advice changes")
        XCTAssertEqual(model.preferences.waitLimit.minutes, 30)
    }

    // MARK: Next occurrence

    /// Wednesday's forecast comes from TomTom's prediction for Wednesday's departures, never from
    /// today's live traffic, and stays apart from today's recommendation.
    func testTheNextOccurrenceIsForecastForItsOwnDateNotFromTodaysTraffic() async throws {
        clock.set(monday(10, 0))
        script.nowMinutes = 15
        let (model, routes) = await makeScriptedModel()
        let lecture = try openMondayClass(model)
        let forecast = try XCTUnwrap(model.nextOccurrenceForecast(after: lecture))
        XCTAssertEqual(forecast.occurrence.id.date, Fixtures.date(2026, 11, 4), "The next scheduled class, not tomorrow")
        await expectEventually {
            guard let plan = model.nextOccurrenceForecast(after: lecture)?.plan else { return false }
            return plan.options.allSatisfy { $0.travelTime != nil }
        }
        let next = try XCTUnwrap(model.nextOccurrenceForecast(after: lecture))
        XCTAssertEqual(next.plan.options.compactMap(\.timing.instant), [wednesday(9, 50), wednesday(10, 5), wednesday(10, 20), wednesday(10, 35), wednesday(10, 50)])
        XCTAssertEqual(Set(next.plan.options.compactMap { $0.state.departure?.basis }), [.forecast], "A prediction for that day, never live")
        XCTAssertFalse(next.plan.options.contains { $0.timing == .now })
        XCTAssertEqual(next.advice?.recommended.timing, .at(wednesday(10, 5)))
        XCTAssertEqual(next.advice?.recommended.travelTime, 22 * 60, "Not today's 15-minute live drive")
        XCTAssertEqual(Set(departures(routes, on: 4)).count, 5)
        XCTAssertNotEqual(model.returnPlan(for: lecture).advice, next.advice, "Today's recommendation is its own")
    }

    /// The forecast is asked again as time passes (hourly for a later day while the app is open),
    /// so it refines as the occurrence approaches.
    func testTheNextOccurrenceForecastIsRefreshedAsTimePasses() async throws {
        clock.set(monday(10, 0))
        let (model, routes) = await makeScriptedModel()
        let lecture = try openMondayClass(model)
        await expectEventually { self.departures(routes, on: 4).count == 5 }
        await settle()

        clock.set(monday(10, 59))
        model.tick()
        await settle()
        XCTAssertEqual(departures(routes, on: 4).count, 5, "Less than an hour old: kept")

        clock.set(monday(11, 0))
        model.tick()
        await expectEventually { self.departures(routes, on: 4).count == 10 }
        await expectEventually { model.nextOccurrenceForecast(after: lecture)?.advice?.updatedAt == monday(11, 0) }
    }

    /// Recorded drives on the same weekday supplement the forecast, separately from it.
    func testRecordedDrivesSupplementTheForecastAndStayApartFromIt() async throws {
        clock.set(monday(10, 40))
        let store = InMemoryScheduleStore()
        let (model, _) = await makeScriptedModel(store: store, activities: [classSeries(from: Fixtures.date(2026, 10, 26))])
        let lecture = try openMondayClass(model)
        let lastWednesday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 10, 28)).first)
        let recordedWednesday = await model.recordDrive(after: lastWednesday, departedAt: Fixtures.instant(2026, 10, 28, 10, 5), arrivedAt: Fixtures.instant(2026, 10, 28, 10, 29))
        XCTAssertNil(recordedWednesday)
        let recordedToday = await model.recordDrive(after: lecture, departedAt: monday(9, 58), arrivedAt: monday(10, 24))
        XCTAssertNil(recordedToday)
        XCTAssertEqual(store.storedRecordedDrives.count, 2)
        XCTAssertEqual(model.recordedDrive(after: lecture)?.duration, 26 * 60)

        await expectEventually { model.nextOccurrenceForecast(after: lecture)?.advice != nil }
        let next = try XCTUnwrap(model.nextOccurrenceForecast(after: lecture))
        let history = try XCTUnwrap(next.history)
        XCTAssertEqual(history.similarity, .sameWeekday(4), "Wednesday's forecast compares Wednesdays")
        XCTAssertEqual(history.drives.map(\.occurrenceID), [lastWednesday.id])
        XCTAssertEqual(history.typical, 24 * 60)
        XCTAssertEqual(next.advice?.recommended.travelTime, 22 * 60, "TomTom's forecast is never mixed with the drives")

        // Re-recording replaces the drive for that occurrence; deleting removes it.
        let edited = await model.recordDrive(after: lecture, departedAt: monday(10, 0), arrivedAt: monday(10, 21))
        XCTAssertNil(edited)
        XCTAssertEqual(model.recordedDrives.count, 2)
        XCTAssertEqual(model.recordedDrive(after: lecture)?.duration, 21 * 60)
        let deleted = await model.deleteRecordedDrive(after: lecture)
        XCTAssertTrue(deleted)
        XCTAssertNil(model.recordedDrive(after: lecture))
        let cleared = await model.deleteAllRecordedDrives()
        XCTAssertTrue(cleared)
        XCTAssertTrue(store.storedRecordedDrives.isEmpty)
    }

    func testMissingHistoryIsSaidPlainlyAndNothingIsMadeUp() async throws {
        let (model, _) = await makeScriptedModel()
        let lecture = try openMondayClass(model)
        await expectEventually { self.answered(model, lecture) }
        XCTAssertNil(model.driveHistory(forDetailsOf: lecture))
        XCTAssertNil(model.nextOccurrenceForecast(after: lecture)?.history)
        XCTAssertTrue(model.recordedDrives.isEmpty, "No drive is ever recorded on the person's behalf")
    }

    func testARecordedDriveIsCheckedAndAFailedSaveChangesNothing() async throws {
        clock.set(monday(10, 40))
        let store = InMemoryScheduleStore()
        let (model, _) = await makeScriptedModel(store: store)
        let lecture = try openMondayClass(model)
        let backwards = await model.recordDrive(after: lecture, departedAt: monday(10, 20), arrivedAt: monday(10, 0))
        XCTAssertEqual(backwards, .arrivalNotAfterDeparture)
        let future = await model.recordDrive(after: lecture, departedAt: monday(10, 30), arrivedAt: monday(11, 0))
        XCTAssertEqual(future, .inTheFuture)
        XCTAssertEqual(store.driveWriteCount, 0)

        store.failsWrites = true
        let failed = await model.recordDrive(after: lecture, departedAt: monday(9, 58), arrivedAt: monday(10, 24))
        XCTAssertEqual(failed, .saveFailed)
        XCTAssertTrue(model.recordedDrives.isEmpty, "Shown only once saved")
    }

    // MARK: Unavailable traffic

    /// Without traffic data, recorded drives stand in as labeled fallback data: a duration, never
    /// a made-up recommendation.
    func testWithoutTrafficRecordedDrivesStandInAsFallback() async throws {
        let (model, _) = await makeScriptedModel(activities: [classSeries(from: Fixtures.date(2026, 10, 26))])
        let lastMonday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 10, 26)).first)
        let recorded = await model.recordDrive(after: lastMonday, departedAt: Fixtures.instant(2026, 10, 26, 10, 0), arrivedAt: Fixtures.instant(2026, 10, 26, 10, 23))
        XCTAssertNil(recorded)
        script.failure = .offline
        let lecture = try openMondayClass(model)
        await expectEventually { model.returnPlan(for: lecture).cardState == .unavailable(.offline) }
        XCTAssertNil(model.returnPlan(for: lecture).advice)
        let fallback = try XCTUnwrap(model.driveHistory(forDetailsOf: lecture))
        XCTAssertEqual(fallback.similarity, .sameWeekday(2))
        XCTAssertEqual(fallback.typical, 23 * 60)
    }

    /// During TomTom's one-minute pause after a rate limit, times not yet asked say so instead of
    /// looking like they are loading, and are asked once the pause is over.
    func testTimesNotAskedDuringTheRateLimitPauseSaySo() async throws {
        script.failure = .rateLimited
        let (model, routes) = await makeScriptedModel()
        let wednesdayClass = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 4)).first)
        await expectEventually { model.departureState(for: wednesdayClass) == .unavailable(.rateLimited) }
        let lecture = try openMondayClass(model)
        await settle()
        XCTAssertFalse(routes.receivedQueries.contains { $0.departAt != nil }, "Nothing is asked during the pause")
        XCTAssertEqual(model.returnPlan(for: lecture).cardState, .unavailable(.rateLimited))
        XCTAssertEqual(model.nextOccurrenceForecast(after: lecture)?.cardState, .unavailable(.rateLimited))

        script.failure = nil
        clock.advance(by: 61)
        model.tick()
        await expectEventually { self.answered(model, lecture) }
    }

    /// TomTom not set up: one setup message, in the Leave time card only; nothing is asked.
    func testWithoutAKeyOnlyTheLeaveTimeCardAsksForSetup() async throws {
        let (model, routes) = await makeScriptedModel(key: nil)
        let lecture = try openMondayClass(model)
        await settle()
        XCTAssertEqual(model.returnPlan(for: lecture).cardState, .needsSetup)
        XCTAssertEqual(model.nextOccurrenceForecast(after: lecture)?.cardState, .awaitingSetup, "Not repeated in the next card")
        XCTAssertTrue(routes.receivedQueries.isEmpty)
    }

    /// When updates fail, the last estimates stay, labeled out of date, with the reason and Try
    /// Again; once TomTom answers again they are current.
    func testStaleEstimatesAreKeptLabeledAndCanBeRetried() async throws {
        clock.set(monday(9, 55))
        let (model, _) = await makeScriptedModel()
        let lecture = try openMondayClass(model)
        await expectEventually { self.answered(model, lecture) }

        script.failure = .offline
        clock.set(monday(10, 6))
        model.tick()
        await expectEventually { model.returnPlan(for: lecture).sharedIssue == .offline }
        let stale = try XCTUnwrap(model.returnPlan(for: lecture).advice)
        XCTAssertTrue(stale.usesOutOfDateEstimates)
        XCTAssertEqual(stale.updatedAt, monday(9, 55))
        XCTAssertTrue(model.returnPlan(for: lecture).canRetry)

        script.failure = nil
        model.retryReturnTrips(for: lecture)
        await expectEventually { model.returnPlan(for: lecture).advice?.usesOutOfDateEstimates == false }
        XCTAssertNil(model.returnPlan(for: lecture).sharedIssue)
    }

    func testEveryTomTomFailureSaysWhatToDo() async throws {
        let cases: [(TomTomFailure, CommuteIssue, CommuteRecovery)] = [
            (.noRouteFound, .noRoute, .checkPlaces),
            (.invalidAPIKey, .invalidKey, .openSettings),
            (.rateLimited, .rateLimited, .retry),
            (.serviceUnavailable(status: 503), .serviceUnavailable, .retry),
            (.unexpectedResponse, .unreadableAnswer, .retry),
            (.timedOut, .timedOut, .retry),
        ]
        for (failure, issue, recovery) in cases {
            script.failure = failure
            let (model, _) = await makeScriptedModel()
            let lecture = try openMondayClass(model)
            await expectEventually("\(failure)") { model.returnPlan(for: lecture).cardState == .unavailable(issue) }
            XCTAssertEqual(issue.recovery, recovery)
            await expectEventually("\(failure)") { model.nextOccurrenceForecast(after: lecture)?.cardState == .unavailable(issue) }
            XCTAssertEqual(model.activities.count, 1, "The schedule is untouched")
        }
    }

    // MARK: Refreshing

    /// With the details open, leaving now is asked again every 5 minutes; with them closed it
    /// is not asked at all. Nothing runs in the background.
    func testWhileTheDetailsAreOpenLeavingNowIsRefreshedEveryFiveMinutes() async throws {
        clock.set(monday(10, 0))
        let (model, routes) = await makeScriptedModel()
        let lecture = try openMondayClass(model)
        await expectEventually { self.answered(model, lecture) }
        let leaveNow: (RouteQuery) -> Bool = { $0.timing == .departNow }
        XCTAssertEqual(routes.receivedQueries.filter(leaveNow).count, 1)

        clock.set(monday(10, 4))
        model.tick()
        await settle()
        XCTAssertEqual(routes.receivedQueries.filter(leaveNow).count, 1)

        clock.set(monday(10, 5))
        model.tick()
        await expectEventually { routes.receivedQueries.filter(leaveNow).count == 2 }

        model.detail = nil
        clock.set(monday(10, 11))
        model.tick()
        await settle()
        XCTAssertEqual(routes.receivedQueries.filter(leaveNow).count, 2, "Closed details are not refreshed")
    }

    func testComingBackToTheAppRefreshesTheOpenDetails() async throws {
        let (model, routes) = await makeScriptedModel()
        let lecture = try openMondayClass(model)
        await expectEventually { self.answered(model, lecture) }
        XCTAssertEqual(departures(routes, on: 2).count, 9)

        clock.advance(by: 6 * 60)
        model.appDidBecomeActive()
        await expectEventually { self.departures(routes, on: 2).count == 18 }
        XCTAssertEqual(model.currentTime, monday(7, 6))
    }

    // MARK: Time zones

    /// A class in New York is compared around its own end and shown in campus time.
    func testAnActivityInAnotherZoneIsComparedAroundItsOwnEndInCampusTime() async throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let eastern = classSeries(zone: newYork.identifier, start: Fixtures.time(11, 0), end: Fixtures.time(12, 50))
        let (model, _) = await makeScriptedModel(activities: [eastern])
        let lecture = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 2)).first)
        model.showDetails(lecture)
        await expectEventually { self.answered(model, lecture) }
        let plan = model.returnPlan(for: lecture)
        XCTAssertEqual(plan.activityEnd, Fixtures.instant(2026, 11, 2, 12, 50, in: newYork))
        XCTAssertEqual(plan.options.first?.timing, .at(monday(8, 50)), "11:50 AM Eastern is 8:50 AM campus time")
        let advice = try XCTUnwrap(plan.advice)
        XCTAssertEqual(LeaveTimeText.headline(advice, labels: plan.labelsByTiming(now: model.currentTime), now: model.currentTime), "Estimated best window: 10:05–10:20 AM")
    }
}
