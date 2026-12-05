import XCTest
@testable import WaitItOutUX

/// Traffic Radar contract, section 4.7: the voice alert policy. One alert when a zone becomes
/// the upcoming primary zone and one when the vehicle enters it, never the same zone and phase
/// twice, never two alerts less than 30 seconds apart (the later one is dropped, not queued),
/// and nothing for clear or unknown traffic. The clock is passed in; the fixture time is
/// 2026-10-26 07:30 Pacific.
final class RadarAnnouncerTests: XCTestCase {
    private let start = TestFixtures.date(2026, 10, 26, 7, 30)
    private let traffic = RadarTestFixtures.scenarioTraffic

    private func reading(at progress: Double, range: Double = 25, traffic: RadarTraffic? = nil) -> RadarReading {
        RadarReading.make(traffic: traffic ?? self.traffic, progressMiles: progress, rangeMiles: range, routeMiles: RadarTestFixtures.scenarioMiles)
    }

    private func after(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    func testTheUpcomingAlertIsSpokenOnce() {
        var announcer = RadarAnnouncer()
        XCTAssertEqual(
            announcer.announcement(for: reading(at: 0), at: start),
            "Upcoming congestion on US-50 East, 8 miles ahead. Estimated delay of 6 minutes."
        )
        XCTAssertNil(announcer.announcement(for: reading(at: 0), at: after(1)))
        XCTAssertNil(announcer.announcement(for: reading(at: 0), at: after(40)), "The same reading after the gap is still the same zone and phase")
        XCTAssertNil(announcer.announcement(for: reading(at: 3), at: after(180)), "Nearer, but the same zone and phase")
        XCTAssertNil(announcer.announcement(for: reading(at: 8.3), at: after(500)))
    }

    func testEnteringAZoneIsSpokenOnce() {
        var announcer = RadarAnnouncer()
        XCTAssertNotNil(announcer.announcement(for: reading(at: 0), at: start))
        XCTAssertEqual(
            announcer.announcement(for: reading(at: 8.4), at: after(504)),
            "Entering moderate congestion on US-50 East. Estimated delay of 6 minutes."
        )
        XCTAssertNil(announcer.announcement(for: reading(at: 9), at: after(540)))
        XCTAssertNil(announcer.announcement(for: reading(at: 10.5), at: after(630)))
    }

    func testTheWholeScenarioDriveSpeaksFourAlerts() {
        var announcer = RadarAnnouncer()
        var spoken: [String] = []
        // One reading a second at 60 mph: a mile a minute.
        for second in 0...1_560 {
            if let sentence = announcer.announcement(for: reading(at: Double(second) / 60), at: after(Double(second))) {
                spoken.append(sentence)
            }
        }
        XCTAssertEqual(spoken, [
            "Upcoming congestion on US-50 East, 8 miles ahead. Estimated delay of 6 minutes.",
            "Entering moderate congestion on US-50 East. Estimated delay of 6 minutes.",
            "Upcoming congestion on I-80 East, 8 miles ahead. Estimated delay of 18 minutes.",
            "Entering heavy congestion on I-80 East. Estimated delay of 18 minutes."
        ])
    }

    func testAnAlertInsideTheGapIsDroppedNotQueued() {
        var announcer = RadarAnnouncer()
        XCTAssertNotNil(announcer.announcement(for: reading(at: 8.3), at: start), "Upcoming, 0.1 miles ahead")
        XCTAssertNil(announcer.announcement(for: reading(at: 8.4), at: after(10)), "Entering, 10 seconds after the last alert: dropped")
        XCTAssertNil(announcer.announcement(for: reading(at: 8.5), at: after(29.9)))
        XCTAssertNil(announcer.announcement(for: reading(at: 8.6), at: after(40)), "Not spoken later either: it was dropped, not queued")
        XCTAssertNil(announcer.announcement(for: reading(at: 9), at: after(300)))
        // The next zone is a new alert and is spoken.
        XCTAssertEqual(
            announcer.announcement(for: reading(at: 10.6), at: after(310)),
            "Upcoming congestion on I-80 East, 8 miles ahead. Estimated delay of 18 minutes."
        )
    }

    func testExactlyThirtySecondsApartIsAllowed() {
        XCTAssertEqual(RadarAnnouncer.minimumGap, 30)
        var announcer = RadarAnnouncer()
        XCTAssertNotNil(announcer.announcement(for: reading(at: 8.3), at: start))
        XCTAssertNotNil(announcer.announcement(for: reading(at: 8.4), at: after(30)))

        var early = RadarAnnouncer()
        XCTAssertNotNil(early.announcement(for: reading(at: 8.3), at: start))
        XCTAssertNil(early.announcement(for: reading(at: 8.4), at: after(29.999)))
    }

    func testADroppedAlertDoesNotRestartTheGap() {
        var announcer = RadarAnnouncer()
        XCTAssertNotNil(announcer.announcement(for: reading(at: 8.3), at: start))
        XCTAssertNil(announcer.announcement(for: reading(at: 8.4), at: after(20)), "Dropped")
        // 35 seconds after the last spoken alert, 15 after the dropped one.
        XCTAssertNotNil(announcer.announcement(for: reading(at: 10.6), at: after(35)))
    }

    func testNothingIsSpokenForClearOrUnknownTraffic() {
        var announcer = RadarAnnouncer()
        XCTAssertNil(announcer.announcement(for: reading(at: 21), at: start), "Clear")
        XCTAssertNil(announcer.announcement(for: reading(at: 3, range: 5), at: after(60)), "Clear: the zone is out of range")
        XCTAssertNil(announcer.announcement(for: reading(at: 3, traffic: RadarTestFixtures.known([])), at: after(120)))
        for (index, reason) in RadarUnknownReason.allCases.enumerated() {
            XCTAssertNil(announcer.announcement(for: reading(at: 3, traffic: .unknown(reason)), at: after(180 + Double(index) * 60)), "\(reason)")
        }
        // None of that counted as an alert: the first real one is spoken at once.
        XCTAssertNotNil(announcer.announcement(for: reading(at: 3), at: after(1_000)))
    }

    func testAZoneThatComesIntoRangeIsAnnouncedThen() {
        var announcer = RadarAnnouncer()
        XCTAssertNil(announcer.announcement(for: reading(at: 3, range: 5), at: start), "5.4 miles ahead, 5 mile range")
        XCTAssertEqual(
            announcer.announcement(for: reading(at: 3.5, range: 5), at: after(30)),
            "Upcoming congestion on US-50 East, 5 miles ahead. Estimated delay of 6 minutes."
        )
    }

    func testAlertsWithoutARoadNameOrADelay() {
        let bare = RadarTestFixtures.known([CongestionZone(id: "bare", startMiles: 0.4, endMiles: 3, severity: .heavy)])
        var announcer = RadarAnnouncer()
        XCTAssertEqual(
            announcer.announcement(for: reading(at: 0, traffic: bare), at: start),
            "Upcoming congestion on your route, 0.4 miles ahead."
        )
        XCTAssertEqual(
            announcer.announcement(for: reading(at: 0.4, traffic: bare), at: after(60)),
            "Entering heavy congestion on your route."
        )
    }

    func testADelayOfZeroOrLessIsNoDelayInBothAlerts() {
        for (index, delay) in [0.0, -5, .nan, .infinity].enumerated() {
            let zone = CongestionZone(id: "zone-\(index)", startMiles: 2, endMiles: 3, severity: .moderate, delayMinutes: delay, roadName: "J Street")
            let traffic = RadarTestFixtures.known([zone])
            var announcer = RadarAnnouncer()
            XCTAssertEqual(
                announcer.announcement(for: reading(at: 0, traffic: traffic), at: start),
                "Upcoming congestion on J Street, 2 miles ahead.",
                "delay \(delay)"
            )
            XCTAssertEqual(
                announcer.announcement(for: reading(at: 2, traffic: traffic), at: after(60)),
                "Entering moderate congestion on J Street.",
                "delay \(delay)"
            )
        }
    }

    func testAVehicleThatStartsInsideAZoneHearsTheEnteringAlert() {
        var announcer = RadarAnnouncer()
        XCTAssertEqual(
            announcer.announcement(for: reading(at: 19), at: start),
            "Entering heavy congestion on I-80 East. Estimated delay of 18 minutes."
        )
    }

    func testDifferentZonesAreToldApartByTheirID() {
        let first = CongestionZone(id: "a", startMiles: 2, endMiles: 3, severity: .moderate, roadName: "J Street")
        let second = CongestionZone(id: "b", startMiles: 5, endMiles: 6, severity: .moderate, roadName: "J Street")
        let known = RadarTestFixtures.known([first, second])
        var announcer = RadarAnnouncer()
        XCTAssertNotNil(announcer.announcement(for: reading(at: 0, traffic: known), at: start))
        XCTAssertNotNil(announcer.announcement(for: reading(at: 3, traffic: known), at: after(60)), "The same road, another zone")
        // The same zone reported again in a new answer, with the same id, is not announced again.
        let again = RadarTestFixtures.known([second.with(severity: .heavy)])
        XCTAssertNil(announcer.announcement(for: reading(at: 3.5, traffic: again), at: after(120)))
    }

    /// The backend names a jam the traffic service gave no id after its offsets, so the id
    /// changes whenever an end of the jam moves between two answers.
    func testTheSameJamUnderANewIDIsNotAnnouncedAgain() {
        let first = CongestionZone(id: "jam-29291-33796", startMiles: 18.2, endMiles: 21.0, severity: .heavy, delayMinutes: 18, roadName: "I-80 East")
        let grown = CongestionZone(id: "jam-29291-34010", startMiles: 18.2, endMiles: 21.13, severity: .heavy, delayMinutes: 19, roadName: "I-80 East")
        let moved = CongestionZone(id: "jam-28900-33100", startMiles: 17.96, endMiles: 20.57, severity: .heavy, delayMinutes: 17, roadName: "I-80 East")
        var announcer = RadarAnnouncer()
        XCTAssertNotNil(announcer.announcement(for: reading(at: 12, traffic: RadarTestFixtures.known([first])), at: start), "Upcoming")
        XCTAssertNil(announcer.announcement(for: reading(at: 14, traffic: RadarTestFixtures.known([grown])), at: after(300)), "The same jam, five minutes on, one end moved")
        XCTAssertNotNil(announcer.announcement(for: reading(at: 19, traffic: RadarTestFixtures.known([grown])), at: after(600)), "Entering is another phase")
        XCTAssertNil(announcer.announcement(for: reading(at: 19.5, traffic: RadarTestFixtures.known([moved])), at: after(900)), "Still inside it, under a third id")
        XCTAssertNil(announcer.announcement(for: reading(at: 19.6, traffic: RadarTestFixtures.known([first])), at: after(1_200)))
    }

    func testStretchesThatOnlyTouchAreDifferentZones() {
        let first = CongestionZone(id: "a", startMiles: 2, endMiles: 3, severity: .moderate, roadName: "J Street")
        let next = CongestionZone(id: "b", startMiles: 3, endMiles: 4, severity: .heavy, roadName: "J Street")
        let known = RadarTestFixtures.known([first, next])
        var announcer = RadarAnnouncer()
        XCTAssertNotNil(announcer.announcement(for: reading(at: 2.5, traffic: known), at: start), "Entering the first")
        XCTAssertEqual(
            announcer.announcement(for: reading(at: 3, traffic: known), at: after(60)),
            "Entering heavy congestion on J Street.",
            "The next zone begins where the first ends: a new zone, announced"
        )
    }

    func testAfterAResetEverythingIsNewAgain() {
        var announcer = RadarAnnouncer()
        XCTAssertNotNil(announcer.announcement(for: reading(at: 0), at: start))
        XCTAssertNil(announcer.announcement(for: reading(at: 0), at: after(5)))
        announcer.reset()
        XCTAssertEqual(announcer, RadarAnnouncer())
        XCTAssertNotNil(announcer.announcement(for: reading(at: 0), at: after(6)), "No gap is carried over either")
    }

    func testAClockSetBackDoesNotSilenceTheAlerts() {
        var announcer = RadarAnnouncer()
        XCTAssertNotNil(announcer.announcement(for: reading(at: 8.3), at: start))
        XCTAssertNotNil(announcer.announcement(for: reading(at: 8.4), at: after(-3_600)))
    }
}
