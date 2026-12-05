import XCTest
@testable import WaitItOutUX

/// `RadarPresentation`, the one pure value the Traffic Radar screen shows, and
/// `RadarAvailability`, the rule for when the radar can be opened. Unknown traffic never
/// becomes clear here, whatever is passed in, and a simulated drive always says that it is one.
final class RadarPresentationTests: XCTestCase {
    private let checked = RadarTestFixtures.checked

    private func route() throws -> RadarRoute {
        try XCTUnwrap(RadarRoute(geometry: RadarModelFixtures.northGeometry()))
    }

    private func congestion(_ zones: [CongestionZone] = [RadarModelFixtures.zoneA, RadarModelFixtures.zoneB], origin: RouteCongestion.Origin = .tomTom) -> RouteCongestion {
        RadarModelFixtures.congestion(zones, checkedAt: checked, origin: origin)
    }

    private func live(
        route: RadarRoute?,
        progress: Double?,
        speed: Double? = nil,
        wasMoving: Bool = false,
        reasons: [RadarUnknownReason] = [],
        congestion: RouteCongestion?,
        range: RadarRangePreference = .fixed(25),
        autoRange: RadarAutoRange? = nil,
        voice: Bool = false,
        canSpeak: Bool = false
    ) -> RadarPresentation {
        .live(
            route: route,
            progressMiles: progress,
            speedMph: speed,
            wasMoving: wasMoving,
            reasons: reasons,
            congestion: congestion,
            rangePreference: range,
            autoRange: autoRange,
            voiceAlertsEnabled: voice,
            canSpeakAlerts: canSpeak
        )
    }

    private func assertUnknown(_ presentation: RadarPresentation, _ reason: RadarUnknownReason, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(presentation.traffic, .unknown(reason), file: file, line: line)
        XCTAssertNil(presentation.lamp, "No lamp is lit for unknown traffic", file: file, line: line)
        RadarTestFixtures.assert(presentation.reading, matches: RadarTestFixtures.unknownRow(reason), file: file, line: line)
    }

    // MARK: Availability

    func testTheRadarIsTheSimulatedDriveWheneverTheTeamBackendIsNotInUse() {
        for hasRoutes in [false, true] {
            for hasLocator in [false, true] {
                XCTAssertEqual(RadarAvailability.resolve(usesLiveBackend: false, hasRouteProvider: hasRoutes, hasVehicleLocator: hasLocator), .simulation)
            }
        }
        XCTAssertTrue(RadarAvailability.simulation.canOpen)
        XCTAssertNil(RadarAvailability.simulation.unavailableReason)
    }

    func testTheLiveRadarNeedsARouteProviderAndALocationSource() {
        XCTAssertEqual(RadarAvailability.resolve(usesLiveBackend: true, hasRouteProvider: true, hasVehicleLocator: true), .live)
        XCTAssertTrue(RadarAvailability.live.canOpen)

        let withoutRoutes = RadarAvailability.resolve(usesLiveBackend: true, hasRouteProvider: false, hasVehicleLocator: true)
        XCTAssertEqual(withoutRoutes, .unavailable(reason: RadarAvailability.withoutRoutesReason))
        XCTAssertFalse(withoutRoutes.canOpen)
        let withoutPosition = RadarAvailability.resolve(usesLiveBackend: true, hasRouteProvider: true, hasVehicleLocator: false)
        XCTAssertEqual(withoutPosition.unavailableReason, RadarAvailability.withoutPositionReason)
        XCTAssertFalse(withoutPosition.canOpen)
        let neither = RadarAvailability.resolve(usesLiveBackend: true, hasRouteProvider: false, hasVehicleLocator: false)
        XCTAssertEqual(neither.unavailableReason, RadarAvailability.withoutRoutesReason, "The route is named first")
    }

    // MARK: A real drive

    func testAPlacedVehicleWithKnownTrafficReadsTheZoneAhead() throws {
        let route = try route()
        let reported = congestion()
        let presentation = live(route: route, progress: 1, speed: 30, congestion: reported, range: .fixed(5))
        XCTAssertEqual(presentation.mode, .live)
        XCTAssertFalse(presentation.isSimulation)
        XCTAssertNil(presentation.simulation)
        XCTAssertNil(presentation.simulationLabel)
        XCTAssertEqual(presentation.traffic, .known(reported))
        XCTAssertEqual(presentation.reading, RadarReading.make(traffic: .known(reported), progressMiles: 1, rangeMiles: 5, routeMiles: 10))
        XCTAssertEqual(presentation.lamp, .yellow)
        XCTAssertEqual(presentation.reading.heading, "UPCOMING CONGESTION AT")
        XCTAssertEqual(presentation.reading.title, "US-50 East")
        XCTAssertEqual(presentation.reading.distanceLine, "3 miles ahead")
        XCTAssertEqual(presentation.route, route)
        XCTAssertEqual(presentation.progressMiles, 1)
        XCTAssertEqual(presentation.speedMph, 30)
        XCTAssertEqual(presentation.rangeMiles, 5)
        XCTAssertNil(presentation.autoRange, "A fixed range has no automatic pick")
        XCTAssertEqual(presentation.rangeLabel, RadarText.rangeLabel(miles: 5))
        XCTAssertEqual(presentation.rangePreference, .fixed(5))
        XCTAssertEqual(presentation.scene, RadarScene.make(route: route, progressMiles: 1, rangeMiles: 5, arcRangeMiles: 5, traffic: .known(reported)))
        XCTAssertEqual(presentation.scene(drawnRangeMiles: 8), RadarScene.make(route: route, progressMiles: 1, rangeMiles: 8, arcRangeMiles: 5, traffic: .known(reported)))
    }

    func testKnownTrafficWithNoZonesIsClearAndGreen() throws {
        let presentation = live(route: try route(), progress: 2, congestion: congestion([]))
        XCTAssertEqual(presentation.lamp, .green)
        XCTAssertEqual(presentation.reading.heading, "TRAFFIC CLEAR")
    }

    func testWithoutARouteTrafficIsUnknownWhateverElseIsPassed() {
        let presentation = live(route: nil, progress: 3, speed: 40, congestion: congestion([]))
        assertUnknown(presentation, .noRoute)
        XCTAssertNil(presentation.route)
        XCTAssertEqual(presentation.progressMiles, 0)
        XCTAssertEqual(presentation.scene.route, [], "Nothing is drawn")
    }

    func testWithoutARouteLoadingAndFailedAreSaidAsGiven() {
        let loading = live(route: nil, progress: nil, reasons: [.loading, .noPosition], congestion: nil)
        assertUnknown(loading, .loading)
        XCTAssertNil(loading.route)
        let failed = live(route: nil, progress: 2, reasons: [.failed], congestion: congestion([]))
        assertUnknown(failed, .failed)
        let noRoute = live(route: nil, progress: nil, reasons: [.noRoute, .loading], congestion: nil)
        assertUnknown(noRoute, .noRoute)
        let neither = live(route: nil, progress: nil, reasons: [.locationDenied, .offRoute], congestion: congestion([]))
        assertUnknown(neither, .noRoute)
    }

    func testAVehicleThatWasNeverPlacedReadsWaitingAndDrawsNoRoute() throws {
        let presentation = live(route: try route(), progress: nil, congestion: congestion([]))
        assertUnknown(presentation, .noPosition)
        XCTAssertNil(presentation.route, "Nothing may suggest where the vehicle is")
        XCTAssertEqual(presentation.scene.route, [])
        XCTAssertEqual(presentation.scene.markers, [])
    }

    /// A source note is always shown: with no traffic on hand it says so and names no source.
    func testMissingCongestionIsNotReportedAndTheSourceNoteSaysNothingWasReceived() throws {
        let presentation = live(route: try route(), progress: 1, congestion: nil)
        assertUnknown(presentation, .notReported)
        XCTAssertNil(presentation.source)
        XCTAssertEqual(presentation.sourceNote { _ in "7:20 AM" }, "No traffic data received")
        XCTAssertEqual(
            presentation.spokenDescription { _ in "7:20 AM" },
            RadarText.spokenDescription(reading: presentation.reading, sourceNote: "No traffic data received"),
            "The note is part of the spoken description"
        )
        XCTAssertEqual(presentation.scene.markers, [], "No zone is marked")

        for reasons in [[.loading], [.failed], [.noRoute]] as [[RadarUnknownReason]] {
            let nothing = live(route: nil, progress: nil, reasons: reasons, congestion: nil)
            XCTAssertEqual(nothing.sourceNote { _ in "7:20 AM" }, "No traffic data received", "\(reasons)")
            XCTAssertTrue(nothing.spokenDescription { _ in "7:20 AM" }.contains("No traffic data received"), "\(reasons)")
        }
    }

    /// A vehicle that could not be placed says why when a reason is known: a weak signal and
    /// being away from the route come before the plain wait for a position.
    func testAVehicleThatCannotBePlacedSaysWhyBeforeItSaysWaiting() throws {
        let route = try route()
        let reported = congestion()
        let weak = live(route: route, progress: nil, reasons: [.lowAccuracy], congestion: reported)
        assertUnknown(weak, .lowAccuracy)
        XCTAssertNil(weak.route, "Still nothing suggests where the vehicle is")
        XCTAssertEqual(weak.scene.route, [])
        let away = live(route: route, progress: nil, reasons: [.offRoute], congestion: reported)
        assertUnknown(away, .offRoute)
        XCTAssertNil(away.route)
        // With neither, and with a reason that says nothing about placing, it is the wait.
        assertUnknown(live(route: route, progress: nil, reasons: [], congestion: reported), .noPosition)
        assertUnknown(live(route: route, progress: nil, reasons: [.noPosition], congestion: reported), .noPosition)
        // Reasons the contract names earlier still win.
        assertUnknown(live(route: route, progress: nil, reasons: [.offRoute, .locationDenied], congestion: reported), .locationDenied)
        assertUnknown(live(route: route, progress: nil, reasons: [.lowAccuracy, .approximateLocation], congestion: reported), .approximateLocation)
    }

    // MARK: Showing a change at once

    /// A route change or a jump of more than a quarter mile is shown at once, not moved to.
    func testARouteChangeOrAJumpOfProgressReplacesThePicture() throws {
        let route = try route()
        let reported = congestion()
        let at1 = live(route: route, progress: 1, congestion: reported)
        XCTAssertEqual(RadarPresentation.progressJumpMiles, 0.25)
        XCTAssertTrue(at1.replacesPicture(of: nil), "Nothing was on show before")
        XCTAssertFalse(live(route: route, progress: 1.25, congestion: reported).replacesPicture(of: at1), "A quarter mile is still driving")
        XCTAssertFalse(live(route: route, progress: 0.75, congestion: reported).replacesPicture(of: at1))
        XCTAssertTrue(live(route: route, progress: 1.26, congestion: reported).replacesPicture(of: at1))
        XCTAssertTrue(live(route: route, progress: 0.7, congestion: reported).replacesPicture(of: at1), "Backward as well")
        XCTAssertFalse(live(route: route, progress: 1, reasons: [.outOfDate], congestion: nil).replacesPicture(of: at1), "Other traffic on the same route at the same place")

        let other = try XCTUnwrap(RadarRoute(geometry: RadarModelFixtures.eastGeometry()))
        XCTAssertTrue(live(route: other, progress: 1, congestion: reported).replacesPicture(of: at1), "Another route")
        let unplaced = live(route: route, progress: nil, congestion: reported)
        XCTAssertTrue(at1.replacesPicture(of: unplaced), "The vehicle was placed: the route appears, it is not moved to")
        XCTAssertTrue(unplaced.replacesPicture(of: at1))

        let simulated = RadarPresentation.simulation(RadarSimulation(), autoRange: nil, voiceAlertsEnabled: false, canSpeakAlerts: false)
        XCTAssertTrue(simulated.replacesPicture(of: at1), "Another kind of session")
        XCTAssertFalse(simulated.replacesPicture(of: simulated))
    }

    func testOfSeveralReasonsTheOneTheContractNamesFirstIsShown() throws {
        let route = try route()
        let reported = congestion()
        let all = RadarUnknownReason.allCases
        for index in all.indices {
            // Every reason from this one on holds, handed over back to front.
            let holding = Array(all[index...].reversed())
            let presentation = live(route: route, progress: 1, reasons: holding, congestion: reported)
            assertUnknown(presentation, all[index])
        }
        let unplaced = live(route: route, progress: nil, reasons: [.offRoute, .outOfDate], congestion: reported)
        assertUnknown(unplaced, .outOfDate)
    }

    func testEveryReasonKeepsTheLampDarkEvenOverAConfirmedClearRoute() throws {
        let route = try route()
        for reason in RadarUnknownReason.allCases {
            let presentation = live(route: route, progress: 1, reasons: [reason], congestion: congestion([]))
            assertUnknown(presentation, reason)
            XCTAssertNotEqual(presentation.reading.heading, "TRAFFIC CLEAR", "\(reason)")
        }
    }

    func testTheSourceNoteNamesTheServiceAndItsCheckTime() throws {
        let route = try route()
        let tomTom = live(route: route, progress: 1, congestion: congestion())
        XCTAssertEqual(tomTom.source, .tomTom(checkedAt: checked))
        XCTAssertEqual(tomTom.sourceNote { date in date == self.checked ? "7:20 AM" : "another time" }, "TomTom, checked 7:20 AM")
        XCTAssertEqual(
            tomTom.spokenDescription { _ in "7:20 AM" },
            RadarText.spokenDescription(reading: tomTom.reading, sourceNote: "TomTom, checked 7:20 AM")
        )

        let fixture = live(route: route, progress: 1, congestion: congestion(origin: .fixture))
        XCTAssertEqual(fixture.source, .fixture(checkedAt: checked))
        XCTAssertEqual(fixture.sourceNote { _ in "7:20 AM" }, "Test fixture, not live traffic, checked 7:20 AM")

        // Unknown for another reason: the note still says what was checked and when.
        let weak = live(route: route, progress: 1, reasons: [.lowAccuracy], congestion: congestion())
        assertUnknown(weak, .lowAccuracy)
        XCTAssertEqual(weak.sourceNote { _ in "7:20 AM" }, "TomTom, checked 7:20 AM")
    }

    func testTheAutomaticRangeFollowsTheEngineAndHandsItsPickBack() throws {
        let route = try route()
        let reported = congestion([])
        let first = live(route: route, progress: 1, speed: 50, congestion: reported, range: .automatic)
        let expected = RadarRange.automatic(speedMph: 50, remainingMiles: 9, nextZoneAheadMiles: nil, current: nil)
        XCTAssertEqual(first.autoRange, expected)
        XCTAssertEqual(first.rangeMiles, expected.rangeMiles)
        XCTAssertEqual(first.rangeMiles, 10)
        XCTAssertEqual(first.rangeLabel, RadarText.rangeLabel(miles: 10))
        XCTAssertEqual(first.rangePreference, .automatic)

        // 42 mph is in the next band down, but within 5 mph of the edge the band is held.
        let held = live(route: route, progress: 1, speed: 42, congestion: reported, range: .automatic, autoRange: first.autoRange)
        XCTAssertEqual(held.autoRange?.band, first.autoRange?.band)
        XCTAssertEqual(held.rangeMiles, 10)
        let fresh = live(route: route, progress: 1, speed: 42, congestion: reported, range: .automatic, autoRange: nil)
        XCTAssertEqual(fresh.rangeMiles, 5, "Without the last pick there is nothing to hold")

        // A zone ahead beyond the speed's range widens it; the miles left cap it.
        let zoneAhead = live(route: route, progress: 0, speed: 10, congestion: congestion(), range: .automatic)
        XCTAssertEqual(zoneAhead.rangeMiles, 5, "Zone A starts 4 miles ahead")
        let nearTheEnd = live(route: route, progress: 9.5, speed: 70, congestion: reported, range: .automatic)
        XCTAssertEqual(nearTheEnd.rangeMiles, 1, "Half a mile is left")

        let unplaced = live(route: nil, progress: nil, congestion: nil, range: .automatic)
        XCTAssertEqual(unplaced.rangeMiles, RadarRange.defaultMiles, "No route caps nothing")
    }

    func testTheRangeCanBeChangedOnlyWhileStopped() throws {
        let route = try route()
        let moving = live(route: route, progress: 1, speed: 30, congestion: congestion())
        XCTAssertFalse(moving.canChangeRange)
        XCTAssertEqual(moving.rangeLockNote, "Range can be changed only while stopped")
        for speed in [nil, 0, 2.9] as [Double?] {
            let stopped = live(route: route, progress: 1, speed: speed, congestion: congestion())
            XCTAssertTrue(stopped.canChangeRange)
            XCTAssertNil(stopped.rangeLockNote)
        }
    }

    /// A speed that is lost after the vehicle was moving keeps the range locked.
    func testTheRangeStaysLockedWhileTheSpeedOfAMovingVehicleIsLost() throws {
        let route = try route()
        let lost = live(route: route, progress: 1, speed: nil, wasMoving: true, congestion: congestion())
        XCTAssertFalse(lost.canChangeRange)
        XCTAssertEqual(lost.rangeLockNote, "Range can be changed only while stopped")
        let unplaced = live(route: route, progress: nil, speed: nil, wasMoving: true, congestion: congestion())
        XCTAssertFalse(unplaced.canChangeRange, "Also while the position is lost with it")
        let stopped = live(route: route, progress: 1, speed: 2, wasMoving: true, congestion: congestion())
        XCTAssertTrue(stopped.canChangeRange, "A known speed under 3 mph is stopped, whatever was before")
        let moving = live(route: route, progress: 1, speed: 30, wasMoving: false, congestion: congestion())
        XCTAssertFalse(moving.canChangeRange)
    }

    func testTheVoiceSettingIsCarriedAsGiven() throws {
        let route = try route()
        let off = live(route: route, progress: 1, congestion: congestion())
        XCTAssertFalse(off.voiceAlertsEnabled)
        XCTAssertFalse(off.canSpeakAlerts)
        let on = live(route: route, progress: 1, congestion: congestion(), voice: true, canSpeak: true)
        XCTAssertTrue(on.voiceAlertsEnabled)
        XCTAssertTrue(on.canSpeakAlerts)
    }

    func testProgressIsKeptOnTheRoute() throws {
        let presentation = live(route: try route(), progress: 99, congestion: congestion([]))
        XCTAssertEqual(presentation.progressMiles, 10)
    }

    // MARK: A simulated drive

    func testASimulatedDriveAlwaysSaysThatItIsOne() {
        let simulation = RadarSimulation()
        let presentation = RadarPresentation.simulation(simulation, autoRange: nil, voiceAlertsEnabled: false, canSpeakAlerts: true)
        XCTAssertEqual(presentation.mode, .simulation)
        XCTAssertTrue(presentation.isSimulation)
        XCTAssertEqual(presentation.simulationLabel, "Simulated drive, not live traffic")
        XCTAssertEqual(presentation.source, .simulation)
        XCTAssertEqual(presentation.sourceNote { _ in "never asked" }, "Simulated drive, not live traffic")
        XCTAssertEqual(presentation.traffic, simulation.traffic)
        XCTAssertEqual(presentation.route, RadarSimulation.mainRoute)
        XCTAssertEqual(presentation.progressMiles, 0)
        XCTAssertEqual(presentation.speedMph, 0, "Paused, so the vehicle stands")
        XCTAssertTrue(presentation.canChangeRange)
        XCTAssertTrue(presentation.canSpeakAlerts)
        XCTAssertEqual(presentation.rangeMiles, simulation.rangeMiles(current: nil))
        XCTAssertEqual(presentation.autoRange, simulation.automaticRange(current: nil))
        XCTAssertEqual(
            presentation.reading,
            RadarReading.make(traffic: simulation.traffic, progressMiles: 0, rangeMiles: presentation.rangeMiles, routeMiles: 26)
        )
    }

    func testTheSimulationControlsReflectTheDrive() throws {
        var simulation = RadarSimulation()
        simulation.setSpeed(mph: 45)
        simulation.setTimeScale(10)
        simulation.scrub(toMiles: 7)
        simulation.cycleSeverity(ofZone: "simulation.us-50-east")
        simulation.setCongestion(on: false)
        simulation.setRangePreference(.fixed(15))
        simulation.start()
        let presentation = RadarPresentation.simulation(simulation, autoRange: nil, voiceAlertsEnabled: true, canSpeakAlerts: false)
        let controls = try XCTUnwrap(presentation.simulation)
        XCTAssertEqual(controls.label, "Simulated drive, not live traffic")
        XCTAssertEqual(controls.course, .main)
        XCTAssertTrue(controls.isRunning)
        XCTAssertFalse(controls.isAtEnd)
        XCTAssertEqual(controls.progressMiles, 7)
        XCTAssertEqual(controls.routeMiles, 26)
        XCTAssertEqual(controls.speedMph, 45)
        XCTAssertEqual(controls.maximumSpeedMph, 75)
        XCTAssertEqual(controls.timeScale, 10)
        XCTAssertEqual(controls.timeScales, [1, 10, 30])
        XCTAssertEqual(controls.stepMiles, 0.5)
        XCTAssertFalse(controls.isCongestionOn)
        XCTAssertTrue(controls.isTrafficAvailable)
        XCTAssertEqual(controls.zones.map(\.id), ["simulation.us-50-east", "simulation.i-80-east"])
        XCTAssertEqual(controls.zones.map(\.name), ["US-50 East", "I-80 East"])
        XCTAssertEqual(controls.zones.map(\.setting), [.heavy, .heavy])

        XCTAssertEqual(presentation.rangeMiles, 15)
        XCTAssertNil(presentation.autoRange)
        XCTAssertEqual(presentation.speedMph, 45)
        XCTAssertFalse(presentation.canChangeRange, "The drive is moving")
        XCTAssertTrue(presentation.voiceAlertsEnabled)
        XCTAssertEqual(presentation.lamp, .green, "All congestion off is confirmed clear")
    }

    func testSimulatedUnavailableTrafficIsUnknownNotClear() {
        var simulation = RadarSimulation()
        simulation.setTrafficAvailable(false)
        let presentation = RadarPresentation.simulation(simulation, autoRange: nil, voiceAlertsEnabled: false, canSpeakAlerts: false)
        XCTAssertEqual(presentation.traffic, .unknown(.failed))
        XCTAssertNil(presentation.lamp)
        XCTAssertEqual(presentation.reading.heading, "TRAFFIC DATA UNAVAILABLE")
        XCTAssertEqual(presentation.simulation?.isTrafficAvailable, false)
        XCTAssertEqual(presentation.simulationLabel, "Simulated drive, not live traffic")
    }
}
