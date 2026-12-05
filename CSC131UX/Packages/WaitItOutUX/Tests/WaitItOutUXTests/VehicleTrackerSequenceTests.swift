import Foundation
import XCTest
@testable import WaitItOutUX

// Traffic Radar sequences, run by both test suites. The React Native suite
// (src/lib/__tests__/radarSequences.test.ts) runs the same rows, in the same order and under
// the same names. Contract section 7.2 lists them. Change a row in both files together.
// The rows are generated from one table; see section 7.2 for the expected values.

private enum SequenceAction {
    case fix(at: Double, mile: Double, sideMeters: Double, accuracy: Double, stamp: Double?)
    case quiet(at: Double)
    case expect(placed: Bool, reason: String, miles: Double?)
}

private func fix(_ at: Double, _ mile: Double, side: Double = 0, accuracy: Double = 5, stamp: Double? = nil) -> SequenceAction {
    .fix(at: at, mile: mile, sideMeters: side, accuracy: accuracy, stamp: stamp)
}

private func weakFix(_ at: Double, _ mile: Double) -> SequenceAction {
    .fix(at: at, mile: mile, sideMeters: 0, accuracy: 150, stamp: nil)
}

private func quiet(_ at: Double) -> SequenceAction {
    .quiet(at: at)
}

private func expectState(_ placed: Bool, _ reason: String, _ miles: Double? = nil) -> SequenceAction {
    .expect(placed: placed, reason: reason, miles: miles)
}

private struct TrackerSequence {
    let name: String
    let actions: [SequenceAction]
}

private struct ExpirySequence {
    let name: String
    let receipt: Double
    let checkedAt: Double?
    let now: Double
    let expired: Bool
}

private struct RetrySequence {
    let name: String
    let outcomes: [RadarAskOutcome]
    let minutes: Double
}

final class VehicleTrackerSequenceTests: XCTestCase {
    /// The fixture clock: device time zero, in seconds since 1970.
    private let base: TimeInterval = 1_800_000_000
    /// Metres per degree of latitude; the same constant the React Native suite uses.
    private let metersPerDegree: Double = 111_195.08023353292
    /// Longitude of the far end of the ten-mile route, in degrees.
    private let eastDegrees: Double = 0.14473158314379028
    private let totalMiles: Double = 10
    private let metersPerMile: Double = 1_609.344

    private func route() -> RadarRoute? {
        RadarRoute(points: [
            GeoCoordinate(latitude: 0, longitude: 0),
            GeoCoordinate(latitude: 0, longitude: eastDegrees),
        ], totalMiles: totalMiles)
    }

    private func coordinate(mile: Double, sideMeters: Double) -> GeoCoordinate {
        GeoCoordinate(latitude: sideMeters / metersPerDegree, longitude: mile / totalMiles * eastDegrees)
    }

    private func reasonName(_ reason: RadarUnknownReason?) -> String {
        guard let reason else { return "none" }
        return String(describing: reason)
    }

    private func runTracker(_ sequence: TrackerSequence) {
        guard let route = route() else {
            XCTFail("the test route did not build")
            return
        }
        var tracker = VehicleTracker(route: route)
        for (index, action) in sequence.actions.enumerated() {
            let label = "\(sequence.name), step \(index)"
            switch action {
            case let .fix(at, mile, sideMeters, accuracy, stamp):
                let fix = VehicleFix(
                    coordinate: coordinate(mile: mile, sideMeters: sideMeters),
                    horizontalAccuracyMeters: accuracy,
                    speedMetersPerSecond: nil,
                    timestamp: Date(timeIntervalSince1970: base + (stamp ?? at))
                )
                tracker.accept(fix, at: Date(timeIntervalSince1970: base + at))
            case let .quiet(at):
                tracker.evaluate(at: Date(timeIntervalSince1970: base + at))
            case let .expect(placed, reason, miles):
                XCTAssertEqual(tracker.isPlaced, placed, label)
                XCTAssertEqual(reasonName(tracker.reason), reason, label)
                if placed, let miles, let progress = tracker.progressMiles {
                    XCTAssertEqual((progress * 1000).rounded() / 1000, miles, label)
                }
            }
        }
    }

    func testTrackerSequences() {
        for sequence in Self.trackerSequences {
            runTracker(sequence)
        }
    }

    func testExpirySequences() {
        for row in Self.expirySequences {
            let expired = RouteCongestion.isExpired(
                receivedAt: Date(timeIntervalSince1970: base + row.receipt),
                checkedAt: row.checkedAt.map { Date(timeIntervalSince1970: base + $0) },
                at: Date(timeIntervalSince1970: base + row.now)
            )
            XCTAssertEqual(expired, row.expired, row.name)
        }
    }

    func testAskSequences() {
        for row in Self.retrySequences {
            var streak = 0
            var wait: TimeInterval = -1
            for outcome in row.outcomes {
                streak = RadarAskPolicy.failureStreak(after: streak, outcome: outcome)
                wait = RadarAskPolicy.wait(afterStreak: streak, outcome: outcome)
            }
            XCTAssertEqual(wait, row.minutes * 60, row.name)
        }
    }

    private static let trackerSequences: [TrackerSequence] = [
        TrackerSequence(name: "first placement", actions: [
            fix(0.0, 2.0),
            expectState(true, "none", 2.0),
        ]),
        TrackerSequence(name: "a weak fix does not move a placed vehicle", actions: [
            fix(0.0, 1.0),
            expectState(true, "none", 1.0),
            weakFix(5.0, 2.0),
            expectState(true, "none", 1.0),
        ]),
        TrackerSequence(name: "twenty seconds of weak fixes give low accuracy", actions: [
            fix(0.0, 1.0),
            expectState(true, "none", 1.0),
            weakFix(5.0, 2.0),
            expectState(true, "none", 1.0),
            weakFix(15.0, 2.0),
            expectState(true, "none", 1.0),
            weakFix(24.0, 2.0),
            expectState(true, "none", 1.0),
            weakFix(25.0, 2.0),
            expectState(true, "lowAccuracy", 1.0),
        ]),
        TrackerSequence(name: "three fixes away give off route", actions: [
            fix(0.0, 1.0),
            expectState(true, "none", 1.0),
            fix(5.0, 1.1, side: 150.0),
            expectState(true, "none", 1.0),
            fix(10.0, 1.1, side: 150.0),
            expectState(true, "none", 1.0),
            fix(15.0, 1.1, side: 150.0),
            expectState(true, "offRoute", 1.0),
        ]),
        TrackerSequence(name: "a fix on the route beyond the window is found by the whole route", actions: [
            fix(0.0, 1.0),
            expectState(true, "none", 1.0),
            fix(5.0, 6.0),
            expectState(true, "none", 6.0),
        ]),
        TrackerSequence(name: "twenty seconds of silence then a weak fix then an away fix then a good fix", actions: [
            fix(0.0, 1.0),
            expectState(true, "none", 1.0),
            quiet(20.0),
            expectState(false, "noPosition", nil),
            weakFix(21.0, 2.0),
            expectState(false, "noPosition", nil),
            fix(22.0, 2.1, side: 150.0),
            expectState(false, "noPosition", nil),
            fix(23.0, 2.2),
            expectState(true, "none", 2.2),
        ]),
        TrackerSequence(name: "fixes away before a silence are forgotten", actions: [
            fix(0.0, 1.0),
            expectState(true, "none", 1.0),
            fix(3.0, 1.1, side: 150.0),
            expectState(true, "none", 1.0),
            fix(6.0, 1.1, side: 150.0),
            expectState(true, "none", 1.0),
            quiet(26.0),
            expectState(false, "noPosition", nil),
            fix(30.0, 1.1, side: 150.0),
            expectState(false, "noPosition", nil),
            fix(31.0, 1.1, side: 150.0),
            expectState(false, "noPosition", nil),
            fix(32.0, 1.1, side: 150.0),
            expectState(false, "offRoute", nil),
        ]),
        TrackerSequence(name: "the weak-accuracy time is forgotten by a silence", actions: [
            fix(0.0, 1.0),
            expectState(true, "none", 1.0),
            weakFix(5.0, 1.0),
            expectState(true, "none", 1.0),
            quiet(25.0),
            expectState(false, "noPosition", nil),
            weakFix(26.0, 1.0),
            expectState(false, "noPosition", nil),
            weakFix(36.0, 1.0),
            expectState(false, "noPosition", nil),
            weakFix(46.0, 1.0),
            expectState(false, "lowAccuracy", nil),
        ]),
        TrackerSequence(name: "a fix stamped in the future counts when it arrives", actions: [
            fix(0.0, 1.0),
            expectState(true, "none", 1.0),
            fix(5.0, 1.1, stamp: 65.0),
            expectState(true, "none", 1.1),
            fix(6.0, 1.2, stamp: 6.0),
            expectState(true, "none", 1.2),
            quiet(25.0),
            expectState(true, "none", 1.2),
            quiet(26.0),
            expectState(false, "noPosition", nil),
        ]),
        TrackerSequence(name: "a backward step of 10 m is held", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            fix(5.0, 4.993786288077627),
            expectState(true, "none", 5.0),
        ]),
        TrackerSequence(name: "a backward step of 29 m is held", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            fix(5.0, 4.981980235425118),
            expectState(true, "none", 5.0),
        ]),
        TrackerSequence(name: "a backward step of 30.5 m counts once and moves the progress back", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            fix(5.0, 4.981048178636762),
            expectState(true, "none", 4.981),
        ]),
        TrackerSequence(name: "a backward step of 100 m counts once and moves the progress back", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            fix(5.0, 4.937862880776267),
            expectState(true, "none", 4.938),
        ]),
        TrackerSequence(name: "three backward steps of 30.5 m give off route", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            fix(5.0, 4.981048178636762),
            expectState(true, "none", 4.981),
            fix(10.0, 4.962096357273523),
            expectState(true, "none", 4.962),
            fix(15.0, 4.943144535910284),
            expectState(true, "offRoute", 4.943),
        ]),
        TrackerSequence(name: "two backward steps of 100 m give off route at 200 m", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            fix(5.0, 4.937862880776267),
            expectState(true, "none", 4.938),
            fix(10.0, 4.875725761552533),
            expectState(true, "offRoute", 4.876),
        ]),
        TrackerSequence(name: "a forward fix restarts the backward count", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            fix(5.0, 4.981048178636762),
            expectState(true, "none", 4.981),
            fix(10.0, 5.2),
            expectState(true, "none", 5.2),
            fix(15.0, 5.181048178636762),
            expectState(true, "none", 5.181),
            fix(20.0, 5.162096357273523),
            expectState(true, "none", 5.162),
            fix(25.0, 5.1431445359102845),
            expectState(true, "offRoute", 5.143),
        ]),
        TrackerSequence(name: "a weak fix does not break the backward count", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            fix(5.0, 4.981048178636762),
            expectState(true, "none", 4.981),
            weakFix(10.0, 4.95),
            expectState(true, "none", 4.981),
            fix(15.0, 4.962096357273523),
            expectState(true, "none", 4.962),
            fix(20.0, 4.943144535910284),
            expectState(true, "offRoute", 4.943),
        ]),
        TrackerSequence(name: "a held fix does not break the backward count", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            fix(5.0, 4.981048178636762),
            expectState(true, "none", 4.981),
            fix(10.0, 4.974834466714388),
            expectState(true, "none", 4.981),
            fix(15.0, 4.962096357273523),
            expectState(true, "none", 4.962),
            fix(20.0, 4.943144535910284),
            expectState(true, "offRoute", 4.943),
        ]),
        TrackerSequence(name: "a silence restarts the backward count", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            fix(5.0, 4.981048178636762),
            expectState(true, "none", 4.981),
            quiet(25.0),
            expectState(false, "noPosition", nil),
            fix(30.0, 4.962096357273523),
            expectState(true, "none", 4.962),
            fix(35.0, 4.943144535910284),
            expectState(true, "none", 4.943),
            fix(40.0, 4.924192714547045),
            expectState(true, "none", 4.924),
        ]),
        TrackerSequence(name: "the first fix after a silence sets the place even under 30 m behind", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            quiet(25.0),
            expectState(false, "noPosition", nil),
            fix(30.0, 4.993786288077627),
            expectState(true, "none", 4.994),
        ]),
        TrackerSequence(name: "a clock set back is a silence and forgets the backward count", actions: [
            fix(0.0, 5.0),
            expectState(true, "none", 5.0),
            fix(5.0, 4.981048178636762),
            expectState(true, "none", 4.981),
            quiet(3.0),
            expectState(false, "noPosition", nil),
            fix(4.0, 4.962096357273523),
            expectState(true, "none", 4.962),
            fix(5.0, 4.943144535910284),
            expectState(true, "none", 4.943),
            fix(6.0, 4.924192714547045),
            expectState(true, "none", 4.924),
        ]),
        TrackerSequence(name: "a clock set back forgets the count of fixes away", actions: [
            fix(0.0, 1.0),
            expectState(true, "none", 1.0),
            fix(5.0, 1.1, side: 150.0),
            expectState(true, "none", 1.0),
            fix(6.0, 1.1, side: 150.0),
            expectState(true, "none", 1.0),
            quiet(3.0),
            expectState(false, "noPosition", nil),
            fix(4.0, 1.1, side: 150.0),
            expectState(false, "noPosition", nil),
            fix(5.0, 1.1, side: 150.0),
            expectState(false, "noPosition", nil),
        ]),
        TrackerSequence(name: "a return trip at 60 mph with one fix a second", actions: [
            fix(0.0, 9.0),
            expectState(true, "none", 9.0),
            fix(1.0, 8.983333333333333),
            expectState(true, "none", 9.0),
            fix(2.0, 8.966666666666667),
            expectState(true, "none", 8.967),
            fix(3.0, 8.95),
            expectState(true, "none", 8.967),
            fix(4.0, 8.933333333333334),
            expectState(true, "none", 8.933),
            fix(5.0, 8.916666666666666),
            expectState(true, "none", 8.933),
            fix(6.0, 8.9),
            expectState(true, "offRoute", 8.9),
        ]),
        TrackerSequence(name: "never placed and off the route", actions: [
            fix(0.0, 3.0, side: 150.0),
            expectState(false, "noPosition", nil),
            fix(1.0, 3.0, side: 150.0),
            expectState(false, "noPosition", nil),
            fix(2.0, 3.0, side: 150.0),
            expectState(false, "offRoute", nil),
        ]),
        TrackerSequence(name: "never placed with weak fixes", actions: [
            weakFix(0.0, 1.0),
            expectState(false, "noPosition", nil),
            weakFix(10.0, 1.0),
            expectState(false, "noPosition", nil),
            weakFix(20.0, 1.0),
            expectState(false, "lowAccuracy", nil),
        ]),
        TrackerSequence(name: "twenty seconds of silence is no position and nineteen is not", actions: [
            fix(0.0, 1.0),
            expectState(true, "none", 1.0),
            quiet(19.0),
            expectState(true, "none", 1.0),
            quiet(20.0),
            expectState(false, "noPosition", nil),
        ]),
    ]

    private static let expirySequences: [ExpirySequence] = [
        ExpirySequence(name: "a fresh answer", receipt: 1000.0, checkedAt: nil, now: 1000.0, expired: false),
        ExpirySequence(name: "just under ten minutes after receipt", receipt: 1000.0, checkedAt: nil, now: 1599.0, expired: false),
        ExpirySequence(name: "exactly ten minutes after receipt", receipt: 1000.0, checkedAt: nil, now: 1600.0, expired: true),
        ExpirySequence(name: "checkedAt six minutes before receipt and nine minutes after receipt", receipt: 1000.0, checkedAt: 640.0, now: 1539.0, expired: false),
        ExpirySequence(name: "checkedAt six minutes before receipt and exactly fifteen minutes after it", receipt: 1000.0, checkedAt: 640.0, now: 1540.0, expired: true),
        ExpirySequence(name: "checkedAt ten minutes before receipt and fourteen minutes after it", receipt: 1000.0, checkedAt: 400.0, now: 1299.0, expired: false),
        ExpirySequence(name: "checkedAt ten minutes before receipt and fifteen minutes after it", receipt: 1000.0, checkedAt: 400.0, now: 1300.0, expired: true),
        ExpirySequence(name: "checkedAt equal to receipt and ten minutes later", receipt: 1000.0, checkedAt: 1000.0, now: 1600.0, expired: true),
        ExpirySequence(name: "checkedAt later than receipt is not believed", receipt: 1000.0, checkedAt: 1100.0, now: 1599.0, expired: false),
        ExpirySequence(name: "checkedAt later than receipt and ten minutes after receipt", receipt: 1000.0, checkedAt: 1100.0, now: 1600.0, expired: true),
        ExpirySequence(name: "checkedAt long before receipt is out of date on arrival", receipt: 1000.0, checkedAt: 100.0, now: 1000.0, expired: true),
        ExpirySequence(name: "clock set back before receipt", receipt: 1000.0, checkedAt: nil, now: 999.0, expired: true),
        ExpirySequence(name: "clock set back before receipt with a checkedAt", receipt: 1000.0, checkedAt: 640.0, now: 999.0, expired: true),
    ]

    private static let retrySequences: [RetrySequence] = [
        RetrySequence(name: "a success asks again in five minutes", outcomes: [.success], minutes: 5.0),
        RetrySequence(name: "one passing failure asks again in one minute", outcomes: [.passingFailure], minutes: 1.0),
        RetrySequence(name: "two passing failures in a row ask again in two minutes", outcomes: [.passingFailure, .passingFailure], minutes: 2.0),
        RetrySequence(name: "three passing failures in a row fall back to five minutes", outcomes: [.passingFailure, .passingFailure, .passingFailure], minutes: 5.0),
        RetrySequence(name: "a fourth passing failure stays at five minutes", outcomes: [.passingFailure, .passingFailure, .passingFailure, .passingFailure], minutes: 5.0),
        RetrySequence(name: "an other failure asks again in five minutes", outcomes: [.otherFailure], minutes: 5.0),
        RetrySequence(name: "a passing failure then an other failure asks in five minutes", outcomes: [.passingFailure, .otherFailure], minutes: 5.0),
        RetrySequence(name: "an other failure breaks the passing run", outcomes: [.passingFailure, .otherFailure, .passingFailure], minutes: 1.0),
        RetrySequence(name: "a success breaks the passing run", outcomes: [.passingFailure, .passingFailure, .success, .passingFailure], minutes: 1.0),
        RetrySequence(name: "two passing failures after an other failure", outcomes: [.passingFailure, .passingFailure, .otherFailure, .passingFailure, .passingFailure], minutes: 2.0),
        RetrySequence(name: "a passing failure after an other failure starts again", outcomes: [.otherFailure, .passingFailure], minutes: 1.0),
        RetrySequence(name: "a passing failure after a success asks again in one minute", outcomes: [.success, .passingFailure], minutes: 1.0),
        RetrySequence(name: "a success ends the run of three", outcomes: [.passingFailure, .passingFailure, .passingFailure, .success], minutes: 5.0),
        RetrySequence(name: "a success after two passing failures asks in five minutes", outcomes: [.passingFailure, .passingFailure, .success], minutes: 5.0),
    ]
}
