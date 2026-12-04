import Foundation
import TomTomKit
import XCTest
@testable import WaitItOutCore

final class DepartureCalculatorTests: XCTestCase {
    func testLeaveHomeIsArrivalMinusTravelTime() throws {
        let arrival = Fixtures.instant(2026, 11, 4, 8, 15)
        let trip = TripKey(origin: Place.sampleHome.coordinate, destination: Place.sampleCampus.coordinate, arriveAt: arrival)
        let departure = try XCTUnwrap(DepartureCalculator.departure(for: trip, estimate: Fixtures.estimate(minutes: 23, delay: 4), fetchedAt: Fixtures.monday7AM))
        XCTAssertEqual(departure.leaveAt, Fixtures.instant(2026, 11, 4, 7, 52))
        XCTAssertEqual(departure.arrival, arrival)
        XCTAssertEqual(departure.trafficDelay, 240)
        XCTAssertEqual(departure.basis, .typical, "Two days ahead without time-of-day traffic: a typical estimate")
    }

    /// The trip back leaves at a chosen time and arrives one travel time later.
    func testLeaveAtTripArrivesOneTravelTimeLater() throws {
        let leave = Fixtures.instant(2026, 11, 4, 17, 30)
        let trip = TripKey(origin: Place.sampleCampus.coordinate, destination: Place.sampleHome.coordinate, timing: .departAt(leave))
        let departure = try XCTUnwrap(DepartureCalculator.departure(for: trip, estimate: Fixtures.estimate(minutes: 22), fetchedAt: Fixtures.monday7AM))
        XCTAssertEqual(departure.leaveAt, leave)
        XCTAssertEqual(departure.arrival, Fixtures.instant(2026, 11, 4, 17, 52))
    }

    func testLeaveNowTripLeavesWhenTomTomAnswered() throws {
        let answered = Fixtures.instant(2026, 11, 2, 18, 3)
        let trip = TripKey(origin: Place.sampleCampus.coordinate, destination: Place.sampleHome.coordinate, timing: .departNow)
        let departure = try XCTUnwrap(DepartureCalculator.departure(for: trip, estimate: Fixtures.estimate(minutes: 20, timeOfDay: true), fetchedAt: answered))
        XCTAssertEqual(departure.leaveAt, answered)
        XCTAssertEqual(departure.arrival, Fixtures.instant(2026, 11, 2, 18, 23))
        XCTAssertEqual(departure.basis, .current)
    }

    /// TomTom's time-of-day (historic) traffic time is what makes a later trip a forecast.
    func testTimeOfDayTrafficMakesALaterTripAForecast() throws {
        let trip = TripKey(origin: Place.sampleHome.coordinate, destination: Place.sampleCampus.coordinate, arriveAt: Fixtures.instant(2026, 11, 3, 8, 15))
        let forecast = try XCTUnwrap(DepartureCalculator.departure(for: trip, estimate: Fixtures.estimate(minutes: 25, timeOfDay: true), fetchedAt: Fixtures.monday7AM))
        XCTAssertEqual(forecast.basis, .forecast, "Tomorrow, with TomTom's time-of-day traffic")
        let typical = try XCTUnwrap(DepartureCalculator.departure(for: trip, estimate: Fixtures.estimate(minutes: 25), fetchedAt: Fixtures.monday7AM))
        XCTAssertEqual(typical.basis, .typical, "Tomorrow, without it")
    }

    func testTripTimesPassButLeavingNowNeverDoes() {
        let home = Place.sampleHome.coordinate
        let campus = Place.sampleCampus.coordinate
        let at = Fixtures.instant(2026, 11, 2, 17, 0)
        let arriveBy = TripKey(origin: home, destination: campus, arriveAt: at)
        let leaveAt = TripKey(origin: campus, destination: home, timing: .departAt(at))
        let leaveNow = TripKey(origin: campus, destination: home, timing: .departNow)
        for trip in [arriveBy, leaveAt] {
            XCTAssertFalse(trip.hasPassed(now: at.addingTimeInterval(-1)))
            XCTAssertTrue(trip.hasPassed(now: at))
        }
        XCTAssertFalse(leaveNow.hasPassed(now: .distantFuture))
    }

    func testLeaveHomeAcrossTheFallBackChangeUsesElapsedTime() {
        // Arrive 1:30 AM PST (the second 1:30) after a 60-minute drive: leave at 1:30 AM PDT.
        let secondOneThirty = Fixtures.instant(2026, 11, 1, 1, 30).addingTimeInterval(3_600)
        let leave = DepartureCalculator.leaveHome(arrival: secondOneThirty, travelTime: 3_600)
        XCTAssertEqual(leave, Fixtures.instant(2026, 11, 1, 1, 30))
    }

    func testUnusableTravelTimesAreRejected() {
        for seconds in [0, -60, .nan, .infinity, 86_400] as [TimeInterval] {
            XCTAssertNil(DepartureCalculator.validatedTravelTime(seconds), "\(seconds)")
        }
    }

    func testLiveForecastOrTypicalTraffic() {
        let asked = Fixtures.monday7AM
        let soon = asked.addingTimeInterval(40 * 60)
        let later = asked.addingTimeInterval(3 * 3_600)
        XCTAssertEqual(TrafficBasis.basis(leavingAt: soon, requestedAt: asked, hasTimeOfDayTraffic: false), .current)
        XCTAssertEqual(TrafficBasis.basis(leavingAt: soon, requestedAt: asked, hasTimeOfDayTraffic: true), .current)
        XCTAssertEqual(TrafficBasis.basis(leavingAt: later, requestedAt: asked, hasTimeOfDayTraffic: true), .forecast)
        XCTAssertEqual(TrafficBasis.basis(leavingAt: later, requestedAt: asked, hasTimeOfDayTraffic: false), .typical)
    }

    func testFreshnessDependsOnHowSoonTheTripLeaves() {
        let fetched = Fixtures.monday7AM
        let soon = Departure(leaveAt: fetched.addingTimeInterval(3_600), arrival: fetched.addingTimeInterval(5_000), travelTime: 1_400, trafficDelay: 0, lengthInMeters: 1, basis: .current, fetchedAt: fetched, path: [])
        XCTAssertFalse(EstimateFreshness.isOutOfDate(soon, now: fetched.addingTimeInterval(9 * 60)))
        XCTAssertTrue(EstimateFreshness.isOutOfDate(soon, now: fetched.addingTimeInterval(10 * 60)))
        let later = Departure(leaveAt: fetched.addingTimeInterval(86_400), arrival: fetched.addingTimeInterval(88_000), travelTime: 1_400, trafficDelay: 0, lengthInMeters: 1, basis: .typical, fetchedAt: fetched, path: [])
        XCTAssertFalse(EstimateFreshness.isOutOfDate(later, now: fetched.addingTimeInterval(59 * 60)))
        XCTAssertTrue(EstimateFreshness.isOutOfDate(later, now: fetched.addingTimeInterval(60 * 60)))
    }

    func testEveryFailureMapsToAnActionableIssue() {
        XCTAssertEqual(CommuteIssue(.missingAPIKey)?.recovery, .openSettings)
        XCTAssertEqual(CommuteIssue(.invalidAPIKey)?.recovery, .openSettings)
        XCTAssertEqual(CommuteIssue(.rateLimited)?.recovery, .retry)
        XCTAssertEqual(CommuteIssue(.noRouteFound)?.recovery, .checkPlaces)
        XCTAssertEqual(CommuteIssue(.invalidLocation)?.recovery, .checkPlaces)
        XCTAssertEqual(CommuteIssue(.offline)?.retriesAutomatically, true)
        XCTAssertEqual(CommuteIssue(.serviceUnavailable(status: 503)), .serviceUnavailable)
        XCTAssertEqual(CommuteIssue(.invalidRequest(code: "BAD_INPUT")), .rejected)
        XCTAssertNil(CommuteIssue(.cancelled))
        XCTAssertNil(CommuteIssue(.arrivalNotInFuture))
    }
}

@MainActor
final class ModelDepartureTests: XCTestCase {
    private let clock = TestClock(Fixtures.monday7AM)

    private func wednesdayClass() -> Activity {
        Fixtures.oneTime("CSC 131", on: Fixtures.date(2026, 11, 4), start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(8, 15))
    }

    func testSavedTripGetsATomTomLeaveHomeTime() async throws {
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [wednesdayClass()])
        let occurrence = try XCTUnwrap(model.nextTrip)
        XCTAssertEqual(model.departureState(for: occurrence), .loading)
        await expectEventually { routes.pendingCount == 1 }
        let query = try XCTUnwrap(routes.pendingQueries.first)
        XCTAssertEqual(query.origin, Place.sampleHome.coordinate)
        XCTAssertEqual(query.destination, Place.sampleCampus.coordinate)
        XCTAssertEqual(query.arriveAt, Fixtures.instant(2026, 11, 4, 8, 15))

        routes.answer(with: .success(Fixtures.estimate(minutes: 25)))
        await expectEventually { model.departureState(for: occurrence).departure != nil }
        guard case .estimate(let status) = model.departureState(for: occurrence) else { return XCTFail("No estimate") }
        XCTAssertEqual(status.departure.leaveAt, Fixtures.instant(2026, 11, 4, 7, 50))
        XCTAssertFalse(status.isOutOfDate)
        XCTAssertNil(status.issue)
    }

    func testALateAnswerForAnEditedDraftNeverReplacesTheNewTrip() async throws {
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes)
        model.select(Fixtures.date(2026, 11, 4))
        model.beginNewActivity()
        var draft = try XCTUnwrap(model.editor?.draft)
        draft.title = "Lab"
        draft.arrivalTime = Fixtures.time(8, 0)
        model.updateDraft(draft)
        let firstArrival = Fixtures.instant(2026, 11, 4, 8, 0)
        await expectEventually { routes.pendingQueries.contains { $0.arriveAt == firstArrival } }

        // The person changes the arrival before TomTom answers the first request.
        draft.arrivalTime = Fixtures.time(8, 40)
        model.updateDraft(draft)
        let secondArrival = Fixtures.instant(2026, 11, 4, 8, 40)
        XCTAssertEqual(model.draftTrip?.arriveAt, secondArrival)
        await expectEventually { routes.pendingQueries.contains { $0.arriveAt == secondArrival } }

        // The old answer arrives late: the preview still waits for the new trip.
        routes.answer(arriveAt: firstArrival, with: .success(Fixtures.estimate(minutes: 10)))
        await settle()
        XCTAssertEqual(model.draftDepartureState, .loading)

        routes.answer(arriveAt: secondArrival, with: .success(Fixtures.estimate(minutes: 30)))
        await expectEventually { model.draftDepartureState?.departure != nil }
        XCTAssertEqual(model.draftDepartureState?.departure?.leaveAt, Fixtures.instant(2026, 11, 4, 8, 10))
    }

    func testAnOlderAnswerForTheSameTripIsIgnored() async throws {
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [wednesdayClass()])
        let occurrence = try XCTUnwrap(model.nextTrip)
        await expectEventually { routes.pendingCount == 1 }
        routes.answer(with: .success(Fixtures.estimate(minutes: 25)))
        await expectEventually { model.departureState(for: occurrence).departure != nil }

        // An hour later the estimate is out of date; the tick asks again and shows the old one meanwhile.
        clock.advance(by: 3_600)
        model.tick()
        await expectEventually { routes.pendingCount == 1 }
        guard case .estimate(let refreshing) = model.departureState(for: occurrence) else { return XCTFail("Expected the kept estimate") }
        XCTAssertTrue(refreshing.isOutOfDate)
        XCTAssertTrue(refreshing.isUpdating)

        let trip = model.tripKey(for: occurrence)
        // A stray answer with an old token changes nothing.
        model.finish(trip, token: UUID(), result: .success(Fixtures.estimate(minutes: 90)))
        XCTAssertEqual(model.departureState(for: occurrence).departure?.travelTime, 25 * 60)
        routes.answer(with: .success(Fixtures.estimate(minutes: 35)))
        await expectEventually { model.departureState(for: occurrence).departure?.travelTime == 35 * 60 }
    }

    func testOfflineKeepsTheLastEstimateMarkedOutOfDateAndTheSchedule() async throws {
        let routes = FixedRoutes(.success(Fixtures.estimate(minutes: 25)))
        let store = InMemoryScheduleStore()
        let model = await makeModel(clock: clock, store: store, routes: routes, activities: [wednesdayClass()])
        let occurrence = try XCTUnwrap(model.nextTrip)
        await expectEventually { model.departureState(for: occurrence).departure != nil }
        let fetchedAt = try XCTUnwrap(model.departureState(for: occurrence).departure?.fetchedAt)

        routes.set(.failure(.offline))
        clock.advance(by: 2 * 3_600)
        model.tick()
        await expectEventually {
            if case .estimate(let status) = model.departureState(for: occurrence) { return status.issue == .offline }
            return false
        }
        guard case .estimate(let status) = model.departureState(for: occurrence) else { return XCTFail("Expected the kept estimate") }
        XCTAssertTrue(status.isOutOfDate)
        XCTAssertEqual(status.departure.fetchedAt, fetchedAt, "Shows when it was last updated")
        XCTAssertEqual(model.activities, [wednesdayClass()].map { activity -> Activity in
            var copy = activity
            copy.id = model.activities[0].id
            return copy
        })
        XCTAssertEqual(store.storedActivities.count, 1)
    }

    func testEachTomTomFailureBecomesAnUnavailableState() async throws {
        let cases: [(TomTomFailure, CommuteIssue)] = [
            (.invalidAPIKey, .invalidKey),
            (.rateLimited, .rateLimited),
            (.noRouteFound, .noRoute),
            (.invalidLocation, .invalidLocation),
            (.timedOut, .timedOut),
            (.serviceUnavailable(status: 503), .serviceUnavailable),
            (.unexpectedResponse, .unreadableAnswer),
        ]
        for (failure, issue) in cases {
            let model = await makeModel(clock: clock, routes: FixedRoutes(.failure(failure)), activities: [wednesdayClass()])
            let occurrence = try XCTUnwrap(model.nextTrip)
            await expectEventually("\(failure)") { model.departureState(for: occurrence) == .unavailable(issue) }
            XCTAssertEqual(model.activities.count, 1, "The schedule is kept when routing fails")
        }
    }

    func testMissingKeyAsksNothingAndSaysWhatToDo() async throws {
        let routes = FixedRoutes(.success(Fixtures.estimate(minutes: 25)))
        let model = await makeModel(clock: clock, routes: routes, key: nil, activities: [wednesdayClass()])
        let occurrence = try XCTUnwrap(model.nextTrip)
        await settle()
        XCTAssertEqual(routes.requestCount, 0)
        XCTAssertEqual(model.departureState(for: occurrence), .unavailable(.missingKey))
        XCTAssertNil(model.keyStatus)

        XCTAssertFalse(model.saveAPIKey("   "))
        XCTAssertTrue(model.saveAPIKey(testAPIKey))
        XCTAssertEqual(model.keyStatus, APIKeyStatus(source: .settings, suffix: "abcd"))
        await expectEventually { model.departureState(for: occurrence).departure != nil }
    }

    func testRateLimitPausesAutomaticRequestsUntilTryAgain() async throws {
        let routes = FixedRoutes(.failure(.rateLimited))
        let model = await makeModel(clock: clock, routes: routes, activities: [wednesdayClass()])
        let occurrence = try XCTUnwrap(model.nextTrip)
        await expectEventually { model.departureState(for: occurrence) == .unavailable(.rateLimited) }
        let count = routes.requestCount
        clock.advance(by: 30)
        model.tick()
        await settle()
        XCTAssertEqual(routes.requestCount, count, "No automatic request during the cooldown")

        routes.set(.success(Fixtures.estimate(minutes: 20)))
        model.retryDeparture(for: occurrence)
        await expectEventually { model.departureState(for: occurrence).departure != nil }
    }

    func testChangingHomeIsANewTripThatStartsOver() async throws {
        let routes = ControlledRoutes()
        let model = await makeModel(clock: clock, routes: routes, activities: [wednesdayClass()])
        let occurrence = try XCTUnwrap(model.nextTrip)
        await expectEventually { routes.pendingCount == 1 }
        routes.answer(with: .success(Fixtures.estimate(minutes: 25)))
        await expectEventually { model.departureState(for: occurrence).departure != nil }

        let newHome = try XCTUnwrap(Place(name: "Apartment", coordinate: Fixtures.coordinate(38.58, -121.49)))
        model.setPlace(newHome, for: .home)
        XCTAssertEqual(model.departureState(for: occurrence), .loading, "The old home's estimate is never shown for the new home")
        await expectEventually { routes.pendingQueries.first?.origin == newHome.coordinate }
    }

    func testSeriesDraftEstimatesItsNextOccurrence() async throws {
        let routes = ControlledRoutes()
        let series = Fixtures.weekly("CSC 131", firstDate: Fixtures.date(2026, 10, 26), days: [2, 4], start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(8, 15))
        let model = await makeModel(clock: clock, routes: routes, activities: [series])
        let older = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 10, 26)).first)
        model.beginEditing(older, scope: .wholeSeries)
        // Monday, November 2 at 7 AM: the next class is that morning.
        XCTAssertEqual(model.draftEstimateOccurrence?.id.date, Fixtures.date(2026, 11, 2))
        XCTAssertEqual(model.draftTrip?.arriveAt, Fixtures.instant(2026, 11, 2, 8, 15))
    }

    func testPassedArrivalNeedsNoEstimate() async throws {
        let model = await makeModel(clock: clock, routes: ControlledRoutes(), activities: [
            Fixtures.oneTime(on: Fixtures.date(2026, 10, 30), start: Fixtures.time(9, 0), end: Fixtures.time(10, 0), arrival: Fixtures.time(8, 30)),
        ])
        let past = try XCTUnwrap(model.blocks(on: Fixtures.date(2026, 10, 30)).first)
        XCTAssertEqual(model.departureState(for: past), .notNeeded(.arrivalPassed))
    }

    func testReminderPreviewsUseCurrentEstimatesOnly() async throws {
        let routes = FixedRoutes(.success(Fixtures.estimate(minutes: 25)))
        let model = await makeModel(clock: clock, routes: routes, activities: [wednesdayClass()])
        XCTAssertTrue(model.reminderPreviews.isEmpty, "Off until the wish is on")
        model.setRemindersEnabled(true)
        await expectEventually { model.reminderPreviews.count == 1 }
        XCTAssertEqual(model.reminderPreviews.first?.leaveHome, Fixtures.instant(2026, 11, 4, 7, 50))
    }
}
