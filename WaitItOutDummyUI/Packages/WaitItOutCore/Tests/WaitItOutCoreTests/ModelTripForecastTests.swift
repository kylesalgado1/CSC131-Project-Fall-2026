import Foundation
import TomTomKit
import XCTest
@testable import WaitItOutCore

/// Tuesday, November 3, 2026 at `hour`:`minute` Pacific: the day after `Fixtures.monday7AM`.
private func tuesday(_ hour: Int, _ minute: Int) -> Date {
    Fixtures.instant(2026, 11, 3, hour, minute)
}

@MainActor
final class ModelTripForecastTests: XCTestCase {
    private let clock = TestClock(Fixtures.monday7AM)
    private let home = Place.sampleHome.coordinate
    private let campus = Place.sampleCampus.coordinate

    /// Tomorrow 3:00 to 5:15 PM, arrive by 2:30 PM.
    private func tuesdayLab(destination: Destination = .campus) -> Activity {
        Fixtures.oneTime("Lab", on: Fixtures.date(2026, 11, 3), start: Fixtures.time(15, 0), end: Fixtures.time(17, 15), arrival: Fixtures.time(14, 30), destination: destination)
    }

    private func openLab(_ model: WaitItOutModel) throws -> Occurrence {
        let lab = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 3)).first)
        model.showDetails(lab)
        return lab
    }

    private func allAnswered(_ model: WaitItOutModel, _ occurrence: Occurrence) -> Bool {
        let options = model.returnPlan(for: occurrence).options
        return !options.isEmpty && options.allSatisfy { $0.travelTime != nil }
    }

    // MARK: Forecasts there and back

    func testOpeningTomorrowsActivityForecastsTheTripThereAndBack() async throws {
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab()])
        let lab = try openLab(model)
        await expectEventually { routes.pendingCount == 10 }
        let queries = routes.pendingQueries
        XCTAssertEqual(queries.filter { $0.arriveAt != nil }, [RouteQuery(origin: home, destination: campus, arriveAt: tuesday(14, 30))])
        let back = queries.filter { $0.departAt != nil }
        XCTAssertEqual(Set(back.map(\.origin)), [campus], "The trip back starts at the activity")
        XCTAssertEqual(Set(back.map(\.destination)), [home])
        XCTAssertEqual(back.compactMap(\.departAt).sorted(), [
            tuesday(16, 15), tuesday(16, 30), tuesday(16, 45), tuesday(17, 0), tuesday(17, 15),
            tuesday(17, 30), tuesday(17, 45), tuesday(18, 0), tuesday(18, 15),
        ])

        routes.answerAll(with: .success(Fixtures.estimate(minutes: 25, timeOfDay: true)))
        await expectEventually { self.allAnswered(model, lab) }
        guard case .plan(.estimate(let status)) = model.outboundStatus(for: lab) else { return XCTFail("No leave-home forecast") }
        XCTAssertEqual(status.departure.leaveAt, tuesday(14, 5))
        XCTAssertEqual(status.departure.arrival, tuesday(14, 30))
        XCTAssertEqual(status.departure.travelTime, 25 * 60)
        XCTAssertEqual(status.departure.basis, .forecast)
        XCTAssertEqual(status.departure.fetchedAt, Fixtures.monday7AM, "Shows when it was last updated")
        let plan = model.returnPlan(for: lab)
        XCTAssertEqual(plan.options.count, 9)
        XCTAssertEqual(Set(plan.options.compactMap { $0.state.departure?.basis }), [.forecast])
        XCTAssertEqual(plan.options.first?.arrivalHome(now: model.currentTime), tuesday(16, 40))
    }

    func testALaterTripWithoutTimeOfDayTrafficIsLabeledTypical() async throws {
        let model = await makeModel(clock: clock, routes: FixedRoutes(.success(Fixtures.estimate(minutes: 25))), activities: [tuesdayLab()])
        let lab = try openLab(model)
        await expectEventually { self.allAnswered(model, lab) }
        guard case .plan(.estimate(let status)) = model.outboundStatus(for: lab) else { return XCTFail("No leave-home estimate") }
        XCTAssertEqual(status.departure.basis, .typical)
        XCTAssertEqual(Set(model.returnPlan(for: lab).options.compactMap { $0.state.departure?.basis }), [.typical])
    }

    // MARK: Recommendation

    /// Waiting 15 minutes saves 5 of 27 minutes: worth it. 21 and 22 minutes are alike, so the
    /// shorter wait wins. Leaving early is suggested only once allowed, and only when it saves
    /// clearly more than waiting.
    func testRecommendsWaitingWhenItPaysAndLeavingEarlyOnlyWhenAllowed() async throws {
        let minutes: [Date: Double] = [
            tuesday(16, 15): 18, tuesday(16, 30): 19, tuesday(16, 45): 12, tuesday(17, 0): 24, tuesday(17, 15): 27,
            tuesday(17, 30): 22, tuesday(17, 45): 21, tuesday(18, 0): 21.5, tuesday(18, 15): 26,
        ]
        let routes = ScriptedRoutes { query in
            .success(Fixtures.estimate(minutes: query.departAt.flatMap { minutes[$0] } ?? 25, timeOfDay: true))
        }
        let other = Fixtures.oneTime("Seminar", on: Fixtures.date(2026, 11, 4), start: Fixtures.time(15, 0), end: Fixtures.time(17, 15), arrival: Fixtures.time(14, 30))
        let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab(), other])
        let lab = try openLab(model)
        await expectEventually { self.allAnswered(model, lab) }

        let plan = model.returnPlan(for: lab)
        XCTAssertEqual(plan.recommended?.timing, .at(tuesday(17, 30)), "21 to 22 minutes are alike, so the shortest wait")
        XCTAssertEqual(plan.advice?.kind, .wait)
        XCTAssertEqual(plan.advice?.baseline?.timing, .at(tuesday(17, 15)), "Compared with leaving when it ends")
        XCTAssertEqual(plan.options.filter(\.requiresLeavingEarly).compactMap(\.timing.instant),
                       [tuesday(16, 15), tuesday(16, 30), tuesday(16, 45), tuesday(17, 0)])

        let shown = model.detail
        model.setAllowsLeavingEarly(true, for: lab)
        XCTAssertEqual(model.returnPlan(for: lab).recommended?.timing, .at(tuesday(16, 45)), "12 minutes is clearly shorter than any wait")
        XCTAssertEqual(model.returnPlan(for: lab).advice?.kind, .leaveEarly)
        XCTAssertEqual(model.detail, shown, "The details keep showing the same occurrence")
        let seminar = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 4)).first)
        XCTAssertFalse(model.allowsLeavingEarly(seminar), "Leaving early is allowed for one occurrence at a time")

        model.setAllowsLeavingEarly(false, for: lab)
        XCTAssertEqual(model.returnPlan(for: lab).recommended?.timing, .at(tuesday(17, 30)))
    }

    func testAdjustingTheWindowComparesTheNewTimesAndIsRemembered() async throws {
        let routes = ControlledRoutes()
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store, routes: routes, activities: [tuesdayLab()])
        let lab = try openLab(model)
        let shown = model.detail
        let wider = try XCTUnwrap(ReturnWindow(minutesBefore: 30, minutesAfter: 120))
        model.setReturnWindow(wider)
        XCTAssertEqual(model.returnPlan(for: lab).schedule.planned, tuesday(16, 45)...tuesday(19, 15))
        await expectEventually { routes.pendingQueries.contains { $0.departAt == tuesday(19, 15) } }
        await model.flushPendingWrites()
        XCTAssertEqual(store.storedPreferences.returnWindow, wider)
        XCTAssertEqual(model.detail, shown, "Changing the window keeps the open details as they are")
    }

    // MARK: Ongoing and completed

    func testAfterTheEndLeaveNowLeadsAndAPassedTimeIsNeverAsked() async throws {
        clock.set(tuesday(17, 40))
        let routes = ScriptedRoutes { query in
            switch query.timing {
            case .departNow: return .success(Fixtures.estimate(minutes: 24))
            case .departAt(let date) where date == tuesday(18, 0): return .success(Fixtures.estimate(minutes: 20))
            default: return .success(Fixtures.estimate(minutes: 26))
            }
        }
        let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab()])
        let lab = try openLab(model)
        await expectEventually { self.allAnswered(model, lab) }

        let plan = model.returnPlan(for: lab)
        XCTAssertEqual(plan.options.map(\.timing), [.now, .at(tuesday(17, 45)), .at(tuesday(18, 0)), .at(tuesday(18, 15))])
        XCTAssertEqual(plan.recommended?.timing, .now, "Waiting 20 minutes to save 4 is not worth it")
        XCTAssertEqual(plan.advice?.bestAlternative?.timing, .at(tuesday(18, 0)), "The wait that would have saved the most is shown")
        XCTAssertEqual(model.outboundStatus(for: lab), .ended)
        XCTAssertTrue(routes.receivedQueries.contains { $0.timing == .departNow && $0.origin == campus && $0.destination == home })
        XCTAssertFalse(routes.receivedQueries.contains { ($0.departAt ?? .distantFuture) < tuesday(17, 41) }, "Nothing is asked about a passed time")
    }

    func testLeavingNowWinsWhenItsDriveIsAsShortAsLaterOnes() async throws {
        clock.set(tuesday(17, 40))
        let routes = ScriptedRoutes { query in
            switch query.timing {
            case .departNow: return .success(Fixtures.estimate(minutes: 21))
            case .departAt(let date) where date == tuesday(18, 0): return .success(Fixtures.estimate(minutes: 20))
            default: return .success(Fixtures.estimate(minutes: 26))
            }
        }
        let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab()])
        let lab = try openLab(model)
        await expectEventually { self.allAnswered(model, lab) }
        XCTAssertEqual(model.returnPlan(for: lab).recommended?.timing, .now)
        XCTAssertEqual(model.returnPlan(for: lab).recommended?.arrivalHome(now: model.currentTime), tuesday(18, 1))
    }

    /// Once the window has passed it moves forward on its own: leaving now against the next
    /// hour, asked about at once, never an "ended" dead end.
    func testAPassedWindowMovesForwardWithoutBeingAsked() async throws {
        clock.set(tuesday(18, 30))
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab()])
        let lab = try openLab(model)
        let fresh = model.returnPlan(for: lab)
        XCTAssertEqual(fresh.schedule.window, .rolling)
        XCTAssertEqual(fresh.options.map(\.timing), [.now, .at(tuesday(18, 45)), .at(tuesday(19, 0)), .at(tuesday(19, 15)), .at(tuesday(19, 30))])
        await expectEventually { routes.pendingCount == 5 }
        XCTAssertFalse(routes.pendingQueries.contains { ($0.departAt ?? .distantFuture) < tuesday(18, 30) }, "Nothing in the passed window is asked")

        // It keeps rolling: twenty minutes later it still runs from now through the next hour.
        clock.set(tuesday(18, 50))
        model.tick()
        XCTAssertEqual(model.returnPlan(for: lab).options.map(\.timing), [.now, .at(tuesday(19, 0)), .at(tuesday(19, 15)), .at(tuesday(19, 30)), .at(tuesday(19, 45))])
        await expectEventually { routes.pendingQueries.contains { $0.departAt == tuesday(19, 45) } }
    }

    func testWhenTheActivityEndsWithDetailsOpenLeaveNowJoinsAndIsAsked() async throws {
        clock.set(tuesday(17, 0))
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab()])
        let lab = try openLab(model)
        XCTAssertFalse(model.returnPlan(for: lab).options.contains { $0.timing == .now })

        clock.set(tuesday(17, 20))
        model.tick()
        XCTAssertEqual(model.returnPlan(for: lab).options.first?.timing, .now)
        await expectEventually { routes.pendingQueries.contains { $0.timing == .departNow && $0.origin == self.campus } }
    }

    func testWhenTheArrivalHasPassedLeavingNowIsComparedWithTheStart() async throws {
        let mondayClass = Fixtures.oneTime("CSC 131", on: Fixtures.date(2026, 11, 2), start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(8, 15))
        clock.set(Fixtures.instant(2026, 11, 2, 8, 30))
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [mondayClass])
        let occurrence = try XCTUnwrap(model.nextTrip)
        // The Trip tab's next trip gets it without opening anything.
        await expectEventually { routes.pendingQueries.contains { $0.timing == .departNow && $0.origin == self.home && $0.destination == self.campus } }
        XCTAssertEqual(model.outboundStatus(for: occurrence), .arrivalPassed(leaveNow: .loading))
        XCTAssertTrue(model.outboundPath(for: occurrence).isEmpty)

        routes.answer(where: { $0.timing == .departNow }, with: .success(Fixtures.estimate(minutes: 22, timeOfDay: true)))
        await expectEventually { !model.outboundPath(for: occurrence).isEmpty }
        XCTAssertEqual(model.outboundPath(for: occurrence), Fixtures.estimate(minutes: 22).path, "The map draws the leave-now route")
        await expectEventually {
            if case .arrivalPassed(.estimate) = model.outboundStatus(for: occurrence) { return true }
            return false
        }
        guard case .arrivalPassed(.estimate(let status)) = model.outboundStatus(for: occurrence) else { return XCTFail("No leave-now estimate") }
        XCTAssertEqual(status.departure.arrival, Fixtures.instant(2026, 11, 2, 8, 52), "Leaving now arrives before the 9:00 start")
        XCTAssertEqual(status.departure.basis, .current)

        model.showDetails(occurrence)
        let plan = model.returnPlan(for: occurrence)
        XCTAssertEqual(plan.options.first?.timing, .at(Fixtures.instant(2026, 11, 2, 8, 50)),
                       "The brief's 9:50 AM class: compared from 8:50, once you are there after the 8:15 arrival")
        XCTAssertEqual(plan.options.first?.requiresLeavingEarly, true)
        XCTAssertEqual(plan.activityStart, Fixtures.instant(2026, 11, 2, 9, 0), "So the list can say 8:50 is before it starts")
    }

    func testWhenTheArrivalPassesTheMapAsksAboutLeavingNow() async throws {
        let mondayClass = Fixtures.oneTime("CSC 131", on: Fixtures.date(2026, 11, 2), start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(8, 15))
        clock.set(Fixtures.instant(2026, 11, 2, 8, 10))
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [mondayClass])
        let occurrence = try XCTUnwrap(model.nextTrip)
        guard case .plan = model.outboundStatus(for: occurrence) else { return XCTFail("Before the arrival there is a leave-home time to plan") }

        clock.set(Fixtures.instant(2026, 11, 2, 8, 20))
        model.tick()
        guard case .arrivalPassed = model.outboundStatus(for: occurrence) else { return XCTFail("The minute tick moves the card on") }
        await expectEventually { routes.pendingQueries.contains { $0.timing == .departNow && $0.origin == self.home } }
    }

    /// With an ideal arrival after the start, the trip home is compared only once you are there.
    func testTheTripHomeStartsOnceYouAreThere() async throws {
        let late = Fixtures.oneTime("Seminar", on: Fixtures.date(2026, 11, 3), start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(9, 20))
        let model = await makeModel(clock: clock, routes: ControlledRoutes(), activities: [late])
        let seminar = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 3)).first)
        XCTAssertEqual(model.returnPlan(for: seminar).options.first?.timing, .at(tuesday(9, 35)))
    }

    /// Looking at Monday's class at 8:30 on Tuesday: the next occurrence's card forecasts
    /// leaving Tuesday's class, from its own end, and the details ask nothing about trips there.
    func testTheNextOccurrenceForecastsLeavingItAfterItsOwnEnd() async throws {
        let weekdays = Fixtures.weekly("CSC 131", firstDate: Fixtures.date(2026, 11, 2), days: [2, 3, 4, 5, 6], start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(8, 15))
        clock.set(tuesday(8, 30))
        let model = await makeModel(clock: clock, routes: ControlledRoutes(), activities: [weekdays])
        let monday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 2)).first)
        model.showDetails(monday)
        let forecast = try XCTUnwrap(model.nextOccurrenceForecast(after: monday))
        XCTAssertEqual(forecast.occurrence.id.date, Fixtures.date(2026, 11, 3))
        XCTAssertEqual(forecast.plan.options.compactMap(\.timing.instant), [tuesday(9, 50), tuesday(10, 5), tuesday(10, 20), tuesday(10, 35), tuesday(10, 50)])
        let trips = model.detailTrips(for: monday)
        XCTAssertTrue(trips.contains(TripKey(origin: campus, destination: home, timing: .departAt(tuesday(9, 50)))))
        XCTAssertFalse(trips.contains { $0.origin == home }, "The details no longer plan a trip there")
    }

    func testDuringTheActivityTheTripHomeStaysAvailable() async throws {
        clock.set(tuesday(16, 0))
        let model = await makeModel(clock: clock, routes: FixedRoutes(.success(Fixtures.estimate(minutes: 25, timeOfDay: true))), activities: [tuesdayLab()])
        let lab = try openLab(model)
        XCTAssertEqual(model.outboundStatus(for: lab), .inProgress)
        await expectEventually { self.allAnswered(model, lab) }
        let plan = model.returnPlan(for: lab)
        XCTAssertEqual(plan.options.first?.timing, .at(tuesday(16, 15)))
        XCTAssertFalse(plan.options.contains { $0.timing == .now }, "Leaving now would mean leaving early")
        XCTAssertEqual(plan.recommended?.timing, .at(tuesday(17, 15)), "Equal drives: the earliest that does not leave early")
        XCTAssertEqual(plan.options.first?.state.departure?.basis, .current, "Leaving within the hour includes live traffic")
    }

    // MARK: Recurrence

    func testARepeatingActivityOffersItsNextScheduledOccurrenceWithItsRealDate() async throws {
        var series = Fixtures.weekly("CSC 131", firstDate: Fixtures.date(2026, 11, 2), days: [2], start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(8, 15))
        series.skippedDates = [Fixtures.date(2026, 11, 9)]
        clock.set(Fixtures.instant(2026, 11, 2, 10, 30))
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [series])
        let monday = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 11, 2)).first)
        model.showDetails(monday)
        XCTAssertEqual(model.outboundStatus(for: monday), .ended)

        let next = try XCTUnwrap(model.nextScheduledOccurrence(after: monday))
        XCTAssertEqual(next.id.date, Fixtures.date(2026, 11, 16), "Not tomorrow, and not the skipped Monday")
        await expectEventually { routes.pendingQueries.contains { $0.departAt == Fixtures.instant(2026, 11, 16, 9, 50) } }

        let presentation = try XCTUnwrap(model.detail)
        model.showInDetails(next)
        XCTAssertEqual(model.detail?.id, presentation.id, "The open sheet stays and shows the next occurrence")
        XCTAssertEqual(model.detail?.occurrenceID, next.id)
    }

    // MARK: Places, failures, and keys

    func testAnActivityAtHomeHasNoTripBack() async throws {
        let atHome = try XCTUnwrap(Place(name: "Study at home", coordinate: Place.sampleHome.coordinate))
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab(destination: .place(atHome))])
        let lab = try openLab(model)
        await settle()
        let plan = model.returnPlan(for: lab)
        XCTAssertEqual(plan.skipReason, .sameAsHome)
        XCTAssertTrue(plan.options.isEmpty, "No times to compare for a trip that does not exist")
        XCTAssertNil(plan.recommended)
        XCTAssertEqual(routes.totalRequests, 0)
        XCTAssertEqual(model.outboundStatus(for: lab), .plan(.notNeeded(.sameAsHome)))
    }

    func testRoutingFailuresOnTheWayHomeAreShownAndTryAgainAsksAgain() async throws {
        for (failure, issue) in [(TomTomFailure.noRouteFound, CommuteIssue.noRoute), (.invalidLocation, .invalidLocation), (.offline, .offline)] {
            let routes = FixedRoutes(.failure(failure))
            let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab()])
            let lab = try openLab(model)
            await expectEventually("\(failure)") { model.returnPlan(for: lab).sharedIssue == issue }
            XCTAssertNil(model.returnPlan(for: lab).recommended)
            XCTAssertEqual(model.activities.count, 1, "The schedule is kept when routing fails")

            routes.set(.success(Fixtures.estimate(minutes: 20, timeOfDay: true)))
            model.retryReturnTrips(for: lab)
            await expectEventually("\(failure)") { model.returnPlan(for: lab).recommended != nil }
        }
    }

    /// When TomTom stops answering, the last times home stay (marked out of date) and the card
    /// says why, instead of hiding the failure behind the old estimates.
    func testATripHomeThatCannotBeUpdatedSaysWhyAndKeepsTheLastEstimates() async throws {
        let routes = FixedRoutes(.success(Fixtures.estimate(minutes: 25, timeOfDay: true)))
        let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab()])
        let lab = try openLab(model)
        await expectEventually { self.allAnswered(model, lab) }

        routes.set(.failure(.rateLimited))
        clock.advance(by: 61 * 60)
        model.tick()
        await expectEventually { model.returnPlan(for: lab).sharedIssue == .rateLimited }
        let limited = model.returnPlan(for: lab)
        XCTAssertNotNil(limited.recommended, "The last estimates stay, marked out of date")
        XCTAssertTrue(limited.canRetry)

        model.removeAPIKey()
        XCTAssertEqual(model.returnPlan(for: lab).sharedIssue, .missingKey)
    }

    func testANewHomeOrCampusMovesTheTripHome() async throws {
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab()])
        let lab = try openLab(model)
        await expectEventually { routes.pendingCount == 10 }

        let newHome = try XCTUnwrap(Place(name: "Apartment", coordinate: Fixtures.coordinate(38.58, -121.49)))
        model.setPlace(newHome, for: .home)
        XCTAssertEqual(Set(model.returnPlan(for: lab).options.map(\.trip.destination)), [newHome.coordinate])
        await expectEventually { routes.pendingQueries.filter { $0.departAt != nil && $0.destination == newHome.coordinate }.count == 9 }

        let newCampus = try XCTUnwrap(Place(name: "North campus", coordinate: Fixtures.coordinate(38.64, -121.30)))
        model.setPlace(newCampus, for: .campus)
        XCTAssertEqual(Set(model.returnPlan(for: lab).options.map(\.trip.origin)), [newCampus.coordinate], "A campus activity leaves from the campus set now")
        await expectEventually { routes.pendingQueries.filter { $0.departAt != nil && $0.origin == newCampus.coordinate }.count == 9 }
    }

    func testWithoutAKeyNothingIsAskedForTheTripHome() async throws {
        let routes = FixedRoutes(.success(Fixtures.estimate(minutes: 25)))
        let model = await makeModel(clock: clock, routes: routes, key: nil, activities: [tuesdayLab()])
        let lab = try openLab(model)
        await settle()
        XCTAssertEqual(model.returnPlan(for: lab).sharedIssue, .missingKey)
        XCTAssertEqual(routes.requestCount, 0)
    }

    // MARK: Refreshing

    func testOpeningDetailsRefreshesAnEstimateMoreThanFiveMinutesOld() async throws {
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab()])
        let lab = try openLab(model)
        await expectEventually { routes.pendingCount == 10 }
        routes.answerAll(with: .success(Fixtures.estimate(minutes: 25, timeOfDay: true)))
        await expectEventually { self.allAnswered(model, lab) }
        let leaveAt: (RouteQuery) -> Bool = { $0.departAt != nil }
        XCTAssertEqual(routes.receivedQueries.filter(leaveAt).count, 9)

        model.detail = nil
        clock.advance(by: 4 * 60)
        model.showDetails(lab)
        await settle()
        XCTAssertEqual(routes.receivedQueries.filter(leaveAt).count, 9, "Four minutes old: kept")

        model.detail = nil
        clock.advance(by: 2 * 60)
        model.showDetails(lab)
        await expectEventually { routes.receivedQueries.filter(leaveAt).count == 18 }
        XCTAssertFalse(routes.receivedQueries.dropFirst(10).contains { $0.arriveAt != nil }, "The details ask nothing about the trip there")
    }

    func testChangingTheEndTimeMovesTheWindowAndOldAnswersNeverLand() async throws {
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [tuesdayLab()])
        let lab = try openLab(model)
        await expectEventually { routes.pendingCount == 10 }

        model.beginEditing(lab, scope: .wholeSeries)
        var draft = try XCTUnwrap(model.editor?.draft)
        draft.endTime = Fixtures.time(18, 0)
        model.updateDraft(draft)
        let saved = await model.saveDraft()
        XCTAssertTrue(saved)
        let edited = try XCTUnwrap(model.detail.flatMap { model.occurrence(for: $0.occurrenceID) })
        XCTAssertEqual(model.returnPlan(for: edited).schedule.planned, tuesday(17, 0)...tuesday(19, 0))
        await expectEventually { routes.pendingQueries.contains { $0.departAt == tuesday(19, 0) } }

        routes.answer(where: { $0.departAt == tuesday(16, 15) }, with: .success(Fixtures.estimate(minutes: 5)))
        await settle()
        XCTAssertFalse(model.returnPlan(for: edited).options.contains { $0.travelTime == 5 * 60 }, "An answer for the old window's time never lands on the new one")
    }

    func testAnOvernightActivityInAnotherZoneAsksAboutItsRealEnd() async throws {
        let denver = try XCTUnwrap(TimeZone(identifier: "America/Denver"))
        let shift = Fixtures.oneTime("Night shift", on: Fixtures.date(2026, 11, 3), start: Fixtures.time(22, 0), end: Fixtures.time(1, 0), arrival: Fixtures.time(21, 30), zone: denver.identifier)
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [shift])
        let occurrence = try XCTUnwrap(model.upcomingTrips.first)
        model.showDetails(occurrence)
        await expectEventually { routes.pendingQueries.filter { $0.departAt != nil }.count == 9 }
        let times = routes.pendingQueries.compactMap(\.departAt).sorted()
        XCTAssertEqual(times.first, Fixtures.instant(2026, 11, 4, 0, 0, in: denver))
        XCTAssertEqual(times.last, Fixtures.instant(2026, 11, 4, 2, 0, in: denver))
        XCTAssertEqual(routes.pendingQueries.compactMap(\.arriveAt), [Fixtures.instant(2026, 11, 3, 21, 30, in: denver)])
    }
}
