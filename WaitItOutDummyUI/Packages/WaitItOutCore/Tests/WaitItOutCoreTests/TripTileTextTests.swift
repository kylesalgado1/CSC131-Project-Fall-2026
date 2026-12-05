import Foundation
import XCTest
@testable import WaitItOutCore

final class TripTileTextTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func countdown(_ offset: TimeInterval) -> TripTileText.Countdown? {
        TripTileText.countdown(to: now.addingTimeInterval(offset), now: now)
    }

    func testWithinAMinuteReadsNow() {
        XCTAssertEqual(countdown(0)?.text, "now")
        XCTAssertEqual(countdown(59)?.text, "now")
        XCTAssertEqual(countdown(-59)?.text, "now")
        XCTAssertEqual(countdown(59)?.spoken, "now")
    }

    func testAMinuteAwayIsNoLongerNow() {
        XCTAssertEqual(countdown(60)?.text, "in 1 min")
        XCTAssertEqual(countdown(60)?.spoken, "in 1 minute")
        XCTAssertEqual(countdown(-60)?.text, "1 min ago")
        XCTAssertEqual(countdown(-60)?.spoken, "1 minute ago")
    }

    func testFutureAndPastWording() {
        XCTAssertEqual(countdown(25 * 60)?.text, "in 25 min")
        XCTAssertEqual(countdown(-5 * 60)?.text, "5 min ago")
        XCTAssertEqual(countdown(65 * 60)?.text, "in 1 hr 5 min")
        XCTAssertEqual(countdown(65 * 60)?.spoken, "in 1 hour 5 minutes")
    }

    func testNoCountdownAtAndBeyondADay() {
        XCTAssertNotNil(countdown(24 * 3_600 - 1))
        XCTAssertNil(countdown(24 * 3_600))
        XCTAssertNil(countdown(-24 * 3_600))
        XCTAssertNotNil(countdown(-(24 * 3_600 - 1)))
    }

    func testLeavingNowShowsInsideTheTwoHourWindowAndWhenPassed() {
        XCTAssertTrue(TripTileText.showsLeavingNow(leaveAt: now.addingTimeInterval(-600), now: now), "Leave time has passed")
        XCTAssertTrue(TripTileText.showsLeavingNow(leaveAt: now, now: now))
        XCTAssertTrue(TripTileText.showsLeavingNow(leaveAt: now.addingTimeInterval(2 * 3_600), now: now), "Exactly two hours is inside")
        XCTAssertFalse(TripTileText.showsLeavingNow(leaveAt: now.addingTimeInterval(2 * 3_600 + 1), now: now))
    }

    func testLeavingNowArrivalIsOneDriveAfterTheClock() {
        XCTAssertEqual(TripTileText.leavingNowArrival(now: now, travelTime: 1_320), now.addingTimeInterval(1_320))
    }

    func testMarginBeforeAtAndAfterTheStart() {
        let start = now.addingTimeInterval(3_600)
        let before = TripTileText.margin(arrival: start.addingTimeInterval(-5 * 60), start: start)
        XCTAssertEqual(before.text, "About 5 minutes before it starts")
        XCTAssertFalse(before.isWarning)

        let at = TripTileText.margin(arrival: start, start: start)
        XCTAssertEqual(at.text, "About when it starts")
        XCTAssertTrue(at.isWarning)

        let after = TripTileText.margin(arrival: start.addingTimeInterval(60), start: start)
        XCTAssertEqual(after.text, "About 1 minute after it starts")
        XCTAssertTrue(after.isWarning)
    }

    func testMarginRoundsToTheNearestMinute() {
        let start = now.addingTimeInterval(3_600)
        // 29 seconds early rounds to the start; 31 seconds early rounds to one minute.
        XCTAssertEqual(TripTileText.margin(arrival: start.addingTimeInterval(-29), start: start).text, "About when it starts")
        XCTAssertEqual(TripTileText.margin(arrival: start.addingTimeInterval(-31), start: start).text, "About 1 minute before it starts")
    }

    func testSpokenDistanceAndDrive() {
        XCTAssertEqual(TripTileText.spokenDistance(meters: 11_587), "7.2 miles")
        XCTAssertEqual(TripTileText.spokenDrive(36 * 60 + 36), "37 minutes")
        XCTAssertEqual(TripTileText.spokenDrive(60), "1 minute")
    }
}
