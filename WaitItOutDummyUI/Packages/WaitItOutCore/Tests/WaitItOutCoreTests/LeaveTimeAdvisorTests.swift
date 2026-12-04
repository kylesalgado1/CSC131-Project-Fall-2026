import Foundation
import TomTomKit
import XCTest
@testable import WaitItOutCore

/// Monday, November 2, 2026 at `hour`:`minute` Pacific.
private func monday(_ hour: Int, _ minute: Int, _ second: TimeInterval = 0) -> Date {
    Fixtures.instant(2026, 11, 2, hour, minute).addingTimeInterval(second)
}

/// The leave-time advice on its own: leave now, wait, or leave early, from the compared times.
final class LeaveTimeAdvisorTests: XCTestCase {
    /// A class from the brief: it ends at 9:50 AM.
    private let end = monday(9, 50)
    private let trip = TripKey(origin: Place.sampleCampus.coordinate, destination: Place.sampleHome.coordinate, timing: .departNow)

    private func option(
        _ timing: ReturnTiming,
        minutes: Double?,
        early: Bool? = nil,
        now: Date,
        outOfDate: Bool = false,
        fetchedAt: Date? = nil,
        basis: TrafficBasis = .forecast
    ) -> ReturnOption {
        let state: DepartureState
        if let minutes {
            let leave = timing.instant ?? now
            state = .estimate(DepartureStatus(
                departure: Departure(leaveAt: leave, arrival: leave.addingTimeInterval(minutes * 60), travelTime: minutes * 60, trafficDelay: 0,
                                     lengthInMeters: 11_000, basis: basis, fetchedAt: fetchedAt ?? now, path: []),
                isOutOfDate: outOfDate, isUpdating: false, issue: nil
            ))
        } else {
            state = .loading
        }
        return ReturnOption(timing: timing, trip: trip, state: state, requiresLeavingEarly: early ?? ((timing.instant ?? now) < end))
    }

    /// A time whose request failed: no estimate, and not loading either.
    private func failed(_ timing: ReturnTiming, now: Date) -> ReturnOption {
        ReturnOption(timing: timing, trip: trip, state: .unavailable(.timedOut), requiresLeavingEarly: (timing.instant ?? now) < end)
    }

    private func options(_ minutes: [(Date, Double?)], now: Date) -> [ReturnOption] {
        minutes.map { option(.at($0.0), minutes: $0.1, now: now) }
    }

    private func advise(_ options: [ReturnOption], now: Date, early: Bool = false, wait: Int = 60) -> LeaveTimeAdvice? {
        LeaveTimeAdvisor.advise(options, activityEnd: end, now: now, allowsLeavingEarly: early, waitLimit: WaitLimit(minutes: wait) ?? .standard)
    }

    private func labels(_ options: [ReturnOption], now: Date) -> [ReturnTiming: String] {
        Dictionary(uniqueKeysWithValues: zip(options.map(\.id), Fmt.optionTimes(options.map { $0.leaveAt(now: now) }, reference: now)))
    }

    // MARK: Waiting

    /// The brief's example: leaving when class ends takes 30 minutes; 15 minutes later it takes
    /// 22. Waiting is worth it, and 10:05 and 10:20 drive about the same, so that is the window.
    func testWaitingIsSuggestedWhenItSavesEnoughAndTheWindowSpansSimilarDrives() throws {
        let now = monday(7, 0)
        let compared = options([(monday(9, 50), 30), (monday(10, 5), 22), (monday(10, 20), 22.5), (monday(10, 35), 26), (monday(10, 50), 30)], now: now)
        let advice = try XCTUnwrap(advise(compared, now: now))
        XCTAssertEqual(advice.kind, .wait)
        XCTAssertEqual(advice.recommended.timing, .at(monday(10, 5)))
        XCTAssertEqual(advice.baseline?.timing, .at(monday(9, 50)))
        XCTAssertEqual(advice.window.map(\.timing), [.at(monday(10, 5)), .at(monday(10, 20))])
        XCTAssertEqual(advice.windowRange(now: now), monday(10, 5)...monday(10, 20))
        XCTAssertEqual(advice.drivingMinutesSaved, 8)
        XCTAssertEqual(advice.arrivalMinutesLater(now: now), 7, "Home at 10:27 instead of 10:20")
        XCTAssertEqual(advice.comparedCount, 5)

        let names = labels(compared, now: now)
        XCTAssertEqual(LeaveTimeText.headline(advice, labels: names, now: now), "Estimated best window: 10:05–10:20 AM")
        XCTAssertEqual(LeaveTimeText.tradeoff(advice, now: now, activityEnded: false),
                       "Waiting about 15 minutes after it ends may save 8 minutes of driving. You'd get home about 7 minutes later.")
        XCTAssertEqual(LeaveTimeText.driveLine(advice.recommended, now: now), "22 min drive · home about 10:27 AM")
        XCTAssertEqual(LeaveTimeText.qualifier(advice), "Best estimate among 5 times compared, not a guaranteed best time. It's up to you: leave earlier, leave now, or wait.")
    }

    func testLeavingWhenItEndsWinsWhenWaitingWouldNotShortenTheDrive() throws {
        let now = monday(7, 0)
        let compared = options([(monday(9, 50), 22), (monday(10, 5), 22.5), (monday(10, 20), 23.5), (monday(10, 35), 30)], now: now)
        let advice = try XCTUnwrap(advise(compared, now: now))
        XCTAssertEqual(advice.kind, .leaveRightAway)
        XCTAssertEqual(advice.recommended.timing, .at(monday(9, 50)))
        XCTAssertEqual(advice.window.map(\.timing), [.at(monday(9, 50)), .at(monday(10, 5)), .at(monday(10, 20))])
        let names = labels(compared, now: now)
        XCTAssertEqual(LeaveTimeText.headline(advice, labels: names, now: now), "Estimated best window: 9:50–10:20 AM")
        XCTAssertEqual(LeaveTimeText.tradeoff(advice, now: now, activityEnded: false),
                       "Waiting would not shorten the drive among the times compared, so leaving when it ends is the best estimate.")
    }

    /// After the end, leaving now is the baseline. Saving 4 minutes for a 20-minute wait is not
    /// enough, so the card says leave now and shows what waiting would have saved.
    func testAfterTheEndLeaveNowUnlessWaitingSavesEnough() throws {
        let now = monday(10, 40)
        let compared = [
            option(.now, minutes: 24, now: now, basis: .current),
            option(.at(monday(10, 45)), minutes: 27, now: now),
            option(.at(monday(11, 0)), minutes: 20, now: now),
            option(.at(monday(11, 15)), minutes: 26, now: now),
        ]
        let advice = try XCTUnwrap(advise(compared, now: now))
        XCTAssertEqual(advice.kind, .leaveRightAway)
        XCTAssertEqual(advice.recommended.timing, .now)
        XCTAssertEqual(advice.window.map(\.timing), [.now])
        XCTAssertEqual(advice.bestAlternative?.timing, .at(monday(11, 0)))
        let names = labels(compared, now: now)
        XCTAssertEqual(LeaveTimeText.headline(advice, labels: names, now: now), "Leave now")
        XCTAssertEqual(LeaveTimeText.tradeoff(advice, now: now, activityEnded: true),
                       "Waiting about 20 minutes would save only 4 minutes of driving, so leaving now is the best estimate.")
        XCTAssertNil(LeaveTimeText.flexibility(advice, labels: names, now: now), "10:45 is three minutes longer, so no window")
    }

    func testLeavingNowSaysHowLongItStaysAsGood() throws {
        let now = monday(10, 40)
        let compared = [
            option(.now, minutes: 24, now: now, basis: .current),
            option(.at(monday(10, 45)), minutes: 23, now: now),
            option(.at(monday(11, 0)), minutes: 25.5, now: now),
            option(.at(monday(11, 15)), minutes: 31, now: now),
        ]
        let advice = try XCTUnwrap(advise(compared, now: now))
        XCTAssertEqual(advice.kind, .leaveRightAway)
        XCTAssertEqual(LeaveTimeText.flexibility(advice, labels: labels(compared, now: now), now: now), "Any time until 11:00 AM gives about the same drive.")
    }

    // MARK: Limits

    func testTheWaitLimitBoundsWhatIsSuggested() throws {
        let now = monday(7, 0)
        let compared = options([(monday(9, 50), 30), (monday(10, 5), 22), (monday(10, 20), 22.5), (monday(10, 35), 26), (monday(10, 50), 30)], now: now)
        XCTAssertEqual(advise(compared, now: now, wait: 0)?.kind, .leaveRightAway, "Not willing to wait")
        let fifteen = try XCTUnwrap(advise(compared, now: now, wait: 15))
        XCTAssertEqual(fifteen.recommended.timing, .at(monday(10, 5)))
        XCTAssertEqual(fifteen.window.map(\.timing), [.at(monday(10, 5))], "10:20 is past the limit, so the window stops")
        XCTAssertEqual(LeaveTimeText.headline(fifteen, labels: labels(compared, now: now), now: now), "Estimated best time: About 10:05 AM")
        XCTAssertTrue(LeaveTimeAdvisor.exceedsWaitLimit(compared[2], activityEnd: end, now: now, waitLimit: WaitLimit(minutes: 15) ?? .standard))
    }

    /// Each 5 minutes of waiting has to save a minute of driving: an hour's wait needs 12.
    func testALongWaitForASmallSavingIsNotSuggested() throws {
        let now = monday(7, 0)
        let small = options([(monday(9, 50), 30), (monday(10, 5), 29), (monday(10, 50), 22)], now: now)
        XCTAssertEqual(advise(small, now: now)?.kind, .leaveRightAway, "8 minutes saved for an hour's wait")
        let large = options([(monday(9, 50), 30), (monday(10, 5), 29), (monday(10, 50), 17)], now: now)
        XCTAssertEqual(advise(large, now: now)?.recommended.timing, .at(monday(10, 50)), "13 minutes saved is worth the hour")
        XCTAssertEqual(LeaveTimeAdvisor.requiredSaving(forShift: 15 * 60), 5 * 60)
        XCTAssertEqual(LeaveTimeAdvisor.requiredSaving(forShift: 60 * 60), 12 * 60)
        XCTAssertEqual(LeaveTimeAdvisor.requiredSaving(forShift: -30 * 60), 6 * 60, "Leaving early is held to the same rule")
    }

    // MARK: Leaving early

    func testLeavingEarlyIsSuggestedOnlyWhenAllowedAndWorthIt() throws {
        let now = monday(7, 0)
        let compared = options([(monday(9, 20), 12), (monday(9, 35), 25), (monday(9, 50), 27), (monday(10, 5), 22)], now: now)
        XCTAssertEqual(compared.map(\.requiresLeavingEarly), [true, true, false, false])
        let notAllowed = try XCTUnwrap(advise(compared, now: now))
        XCTAssertEqual(notAllowed.recommended.timing, .at(monday(10, 5)), "Early times are never suggested unless allowed")

        let allowed = try XCTUnwrap(advise(compared, now: now, early: true))
        XCTAssertEqual(allowed.kind, .leaveEarly)
        XCTAssertEqual(allowed.recommended.timing, .at(monday(9, 20)))
        XCTAssertTrue(allowed.recommended.requiresLeavingEarly)
        XCTAssertEqual(LeaveTimeText.tradeoff(allowed, now: now, activityEnded: false),
                       "Leaving about 30 minutes early may save 15 minutes of driving. You'd get home about 45 minutes sooner.")

        let barely = options([(monday(9, 20), 21), (monday(9, 50), 27), (monday(10, 5), 22)], now: now)
        XCTAssertEqual(advise(barely, now: now, early: true)?.recommended.timing, .at(monday(10, 5)),
                       "When waiting is about as good, the shorter wait beats leaving 30 minutes early")
    }

    // MARK: Time and missing estimates

    func testAPassedTimeIsNeverRecommended() throws {
        let now = monday(10, 51)
        let compared = [
            option(.now, minutes: 25, now: now, basis: .current),
            option(.at(monday(10, 50)), minutes: 10, now: now),
            option(.at(monday(11, 5)), minutes: 24, now: now),
        ]
        let advice = try XCTUnwrap(advise(compared, now: now))
        XCTAssertEqual(advice.recommended.timing, .now)
        XCTAssertFalse(advice.window.contains { ($0.timing.instant ?? now) < now })
        XCTAssertNotEqual(advice.bestAlternative?.timing, .at(monday(10, 50)))
    }

    /// While leaving right away is still being asked about, there is no advice yet: it could
    /// overturn whatever the other answers suggest.
    func testNoAdviceUntilLeavingRightAwayHasAnAnswer() {
        let now = monday(10, 40)
        let compared = [
            option(.now, minutes: nil, now: now),
            option(.at(monday(10, 45)), minutes: 22, now: now),
        ]
        XCTAssertNil(advise(compared, now: now))
    }

    func testWithoutAnEstimateForLeavingRightAwayTheShortestDriveIsShownWithoutAComparison() throws {
        let now = monday(10, 40)
        let compared = [
            failed(.now, now: now),
            option(.at(monday(10, 45)), minutes: 22, now: now),
            option(.at(monday(11, 0)), minutes: 21, now: now),
        ]
        let advice = try XCTUnwrap(advise(compared, now: now))
        XCTAssertEqual(advice.kind, .shortestAvailable)
        XCTAssertNil(advice.baseline)
        XCTAssertEqual(advice.recommended.timing, .at(monday(10, 45)), "21 and 22 minutes are alike, so the earlier")
        XCTAssertNil(advice.drivingMinutesSaved, "Nothing is claimed about savings without a comparison")
        XCTAssertEqual(LeaveTimeText.tradeoff(advice, now: now, activityEnded: true),
                       "Leaving now has no estimate yet, so this is the shortest drive among the times that have one.")
    }

    func testNoEstimateMeansNoAdvice() {
        let now = monday(7, 0)
        XCTAssertNil(advise(options([(monday(9, 50), nil), (monday(10, 5), nil)], now: now), now: now))
    }

    /// A window never claims a time nobody has an estimate for.
    func testAWindowStopsAtATimeWithoutAnEstimate() throws {
        let now = monday(7, 0)
        let compared = options([(monday(9, 50), 30), (monday(10, 5), 22), (monday(10, 20), nil), (monday(10, 35), 22)], now: now)
        XCTAssertEqual(try XCTUnwrap(advise(compared, now: now)).window.map(\.timing), [.at(monday(10, 5))])
    }

    /// The best estimate is among every time evaluated, early ones and those past the limit too.
    func testTheQualifierCountsEveryEvaluatedTime() throws {
        let now = monday(7, 0)
        let compared = options([(monday(9, 20), 28), (monday(9, 35), 28), (monday(9, 50), 30), (monday(10, 5), 22), (monday(10, 50), 25)], now: now)
        let advice = try XCTUnwrap(advise(compared, now: now, wait: 15))
        XCTAssertEqual(advice.comparedCount, 2, "9:50 and 10:05 fit the limits")
        XCTAssertEqual(advice.evaluatedCount, 5)
        XCTAssertTrue(LeaveTimeText.qualifier(advice).hasPrefix("Best estimate among 5 times compared"))
    }

    func testOutOfDateEstimatesAreFlaggedWithTheOldestUpdate() throws {
        let now = monday(7, 30)
        let compared = [
            option(.at(monday(9, 50)), minutes: 30, now: now, outOfDate: true, fetchedAt: monday(6, 10)),
            option(.at(monday(10, 5)), minutes: 22, now: now, fetchedAt: monday(7, 20)),
        ]
        let advice = try XCTUnwrap(advise(compared, now: now))
        XCTAssertTrue(advice.usesOutOfDateEstimates)
        XCTAssertEqual(advice.updatedAt, monday(6, 10))
    }

    // MARK: Labels

    func testWindowRangesShareTheirHalfOfTheDayAndKeepDaysAndZones() {
        XCTAssertEqual(Fmt.windowRange("9:50 AM", "10:10 AM"), "9:50–10:10 AM")
        XCTAssertEqual(Fmt.windowRange("11:50 AM", "12:10 PM"), "11:50 AM–12:10 PM")
        XCTAssertEqual(Fmt.windowRange("11:45 PM", "Wed 12:15 AM"), "11:45 PM–Wed 12:15 AM")
        XCTAssertEqual(Fmt.windowRange("1:00 AM PST", "1:15 AM PST"), "1:00 AM PST–1:15 AM PST")
        XCTAssertEqual(Fmt.windowRange("now", "10:20 AM"), "now–10:20 AM")
    }

    /// Clocks fall back at 2:00 AM on November 1, 2026: the window names which 1:00 AM it means.
    func testAWindowInTheRepeatedHourNamesItsZone() throws {
        let fallBackEnd = Fixtures.instant(2026, 11, 1, 1, 30)
        let schedule = ReturnPlanner.schedule(activityStart: fallBackEnd.addingTimeInterval(-3 * 3_600), activityEnd: fallBackEnd, window: .standard, now: Fixtures.instant(2026, 10, 31, 22, 0))
        let now = Fixtures.instant(2026, 10, 31, 22, 0)
        let minutes: [Double] = [30, 30, 30, 30, 30, 30, 21, 21.5, 30]
        let compared = zip(schedule.timings, minutes).map { timing, drive in
            ReturnOption(timing: timing, trip: trip, state: option(timing, minutes: drive, now: now).state, requiresLeavingEarly: (timing.instant ?? now) < fallBackEnd)
        }
        let advice = try XCTUnwrap(LeaveTimeAdvisor.advise(compared, activityEnd: fallBackEnd, now: now, allowsLeavingEarly: false, waitLimit: .standard))
        let plan = ReturnPlan(
            from: .sampleCampus, to: .sampleHome, activityStart: fallBackEnd.addingTimeInterval(-3 * 3_600), activityEnd: fallBackEnd, phase: .upcoming, window: .standard, waitLimit: .standard,
            schedule: schedule, options: compared, advice: advice, allowsLeavingEarly: false, skipReason: nil
        )
        XCTAssertEqual(advice.window.compactMap(\.timing.instant), [fallBackEnd.addingTimeInterval(1_800), fallBackEnd.addingTimeInterval(2_700)])
        XCTAssertEqual(LeaveTimeText.headline(advice, labels: plan.labelsByTiming(now: now), now: now), "Estimated best window: 1:00 AM PST–1:15 AM PST")
    }
}
