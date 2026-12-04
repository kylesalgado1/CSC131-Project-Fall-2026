import XCTest
@testable import WaitItOutUX

/// The Traffic Radar's simulated drive, through the model: `openRadar()`, `radarTick(at:)`
/// and the simulation controls. The contract's scenario table (section 7) is walked here with
/// its exact values. A simulated drive never asks a server, never reads the device's position,
/// and always says that it is simulated.
///
/// Fixture clock: Mon 2026-10-26 07:00 PDT.
@MainActor
final class WaitItOutModelRadarSimulationTests: XCTestCase {
    private let start = TestFixtures.date(2026, 10, 26, 7, 0)

    private func openModel(
        clock: ManualWallClock,
        locator: ScriptedVehicleLocator? = nil,
        speaker: RecordingRadarSpeaker? = nil,
        store: any PreferencesStoring = InMemoryPreferencesStore()
    ) async -> WaitItOutModel {
        let model = RadarModelFixtures.makeDemoModel(clock: clock, locator: locator, speaker: speaker, store: store)
        await model.loadPreferences()
        model.openRadar()
        return model
    }

    /// Lets `seconds` of real time pass and ticks once.
    private func tick(_ model: WaitItOutModel, _ clock: ManualWallClock, seconds: TimeInterval) {
        clock.advance(by: seconds)
        model.radarTick(at: clock.now())
    }

    private func assertShows(_ model: WaitItOutModel, _ row: RadarTestFixtures.Row, file: StaticString = #filePath, line: UInt = #line) throws {
        let presentation = try XCTUnwrap(model.radarPresentation, file: file, line: line)
        XCTAssertEqual(presentation.progressMiles, row.progress, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(presentation.rangeMiles, row.range, file: file, line: line)
        XCTAssertEqual(presentation.lamp, row.lamp, file: file, line: line)
        RadarTestFixtures.assert(presentation.reading, matches: row, file: file, line: line)
        XCTAssertEqual(presentation.simulationLabel, "Simulated drive, not live traffic", file: file, line: line)
    }

    // MARK: Opening and closing

    func testTheRadarIsClosedUntilItIsOpenedAndOpensPausedAtTheStart() async throws {
        let clock = ManualWallClock(start)
        let model = RadarModelFixtures.makeDemoModel(clock: clock)
        await model.loadPreferences()
        XCTAssertEqual(model.radarAvailability, .simulation)
        XCTAssertFalse(model.isRadarOpen)
        XCTAssertNil(model.radarPresentation)

        model.openRadar()
        XCTAssertTrue(model.isRadarOpen)
        let presentation = try XCTUnwrap(model.radarPresentation)
        XCTAssertTrue(presentation.isSimulation)
        XCTAssertEqual(presentation.simulationLabel, "Simulated drive, not live traffic")
        XCTAssertEqual(presentation.sourceNote { _ in "never asked" }, "Simulated drive, not live traffic")
        XCTAssertEqual(presentation.route, RadarSimulation.mainRoute)
        XCTAssertEqual(presentation.progressMiles, 0)
        XCTAssertEqual(presentation.simulation?.isRunning, false)
        XCTAssertEqual(presentation.rangePreference, .automatic)
        XCTAssertEqual(presentation.rangeMiles, RadarSimulation().rangeMiles(current: nil))
        XCTAssertFalse(presentation.voiceAlertsEnabled, "Voice alerts are off by default")

        // Paused: time passing moves nothing.
        tick(model, clock, seconds: 1)
        tick(model, clock, seconds: 1)
        XCTAssertEqual(model.radarPresentation?.progressMiles, 0)

        model.closeRadar()
        XCTAssertFalse(model.isRadarOpen)
        XCTAssertNil(model.radarPresentation)
        model.radarTick(at: clock.now())
        XCTAssertNil(model.radarPresentation, "A tick does nothing while the radar is closed")
    }

    func testOpeningTwiceKeepsTheDriveAndReopeningStartsAgain() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        model.scrubRadarSimulation(toMiles: 12)
        model.openRadar()
        XCTAssertEqual(model.radarPresentation?.progressMiles, 12, "Already open: nothing changes")

        model.closeRadar()
        model.openRadar()
        XCTAssertEqual(model.radarPresentation?.progressMiles, 0)
        XCTAssertEqual(model.radarPresentation?.simulation?.isRunning, false)
    }

    func testASimulatedDriveNeverStartsTheLocationSource() async throws {
        let clock = ManualWallClock(start)
        let locator = ScriptedVehicleLocator(authorization: .notDetermined, answerWhenAsked: .authorized)
        let model = await openModel(clock: clock, locator: locator)
        model.startRadarSimulation()
        tick(model, clock, seconds: 1)
        model.closeRadar()
        XCTAssertEqual(locator.startCount, 0)
        XCTAssertEqual(locator.askCount, 0, "The simulated drive never asks for location access")
        XCTAssertEqual(locator.stopCount, 0)
    }

    // MARK: The contract's scenario table

    func testTheScenarioTableThroughTheTickAndTheControls() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        let rows = RadarTestFixtures.scenarioRows
        model.setRadarRangePreference(.fixed(25))
        try assertShows(model, rows[0])

        // 60 mph at 30 times real time is half a mile for each real second.
        model.startRadarSimulation()
        for _ in 0..<6 {
            tick(model, clock, seconds: 1)
        }
        try assertShows(model, rows[1])

        // The range is not changed while the drive moves.
        XCTAssertFalse(model.canChangeRadarRange)
        XCTAssertEqual(model.radarPresentation?.rangeLockNote, "Range can be changed only while stopped")
        model.setRadarRangePreference(.fixed(5))
        XCTAssertEqual(model.radarRangePreference, .fixed(25))
        try assertShows(model, rows[1])

        model.pauseRadarSimulation()
        XCTAssertTrue(model.canChangeRadarRange)
        model.setRadarRangePreference(.fixed(5))
        try assertShows(model, rows[2])

        model.setRadarRangePreference(.fixed(25))
        for row in rows[3...] {
            model.scrubRadarSimulation(toMiles: row.progress)
            try assertShows(model, row)
        }

        // The table's last row: with traffic data unavailable, every progress reads unknown.
        model.setRadarSimulationTrafficAvailable(false)
        for progress in [0, 3, 8.4, 19, 25.97] {
            model.scrubRadarSimulation(toMiles: progress)
            try assertShows(model, RadarTestFixtures.unknownRow(.failed, progress: progress))
            XCTAssertEqual(model.radarPresentation?.traffic, .unknown(.failed))
        }
        model.setRadarSimulationTrafficAvailable(true)
        model.scrubRadarSimulation(toMiles: 19)
        try assertShows(model, rows[5])
    }

    // MARK: The clock

    func testADriveAdvancesByRealTimeTimesTheTimeScale() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        model.setRadarSimulationSpeed(mph: 30)
        model.setRadarSimulationTimeScale(1)
        model.startRadarSimulation()
        tick(model, clock, seconds: 1)
        XCTAssertEqual(try XCTUnwrap(model.radarPresentation).progressMiles, 30.0 / 3_600, accuracy: 1e-12)
        XCTAssertEqual(model.radarPresentation?.speedMph, 30)

        model.setRadarSimulationTimeScale(10)
        tick(model, clock, seconds: 0.5)
        XCTAssertEqual(try XCTUnwrap(model.radarPresentation).progressMiles, 30.0 / 3_600 + 30.0 * 5 / 3_600, accuracy: 1e-12)

        model.setRadarSimulationTimeScale(7)
        XCTAssertEqual(model.radarPresentation?.simulation?.timeScale, 10, "Only 1, 10 and 30 are taken")
        model.setRadarSimulationSpeed(mph: 200)
        XCTAssertEqual(model.radarPresentation?.simulation?.speedMph, 75)
        model.setRadarSimulationSpeed(mph: -5)
        XCTAssertEqual(model.radarPresentation?.simulation?.speedMph, 0)
    }

    func testALongGapBetweenTicksCountsAsOneSecondAndABackwardClockAsNothing() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        model.startRadarSimulation()
        tick(model, clock, seconds: 600)
        XCTAssertEqual(try XCTUnwrap(model.radarPresentation).progressMiles, 0.5, accuracy: 1e-9, "Ten minutes away is not 300 miles")

        clock.advance(by: -3_600)
        model.radarTick(at: clock.now())
        XCTAssertEqual(try XCTUnwrap(model.radarPresentation).progressMiles, 0.5, accuracy: 1e-9)
        tick(model, clock, seconds: 1)
        XCTAssertEqual(try XCTUnwrap(model.radarPresentation).progressMiles, 1, accuracy: 1e-9, "The next tick counts from the clock as it is now")
    }

    func testTimeSpentPausedIsNotDrivenWhenTheDriveResumes() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        clock.advance(by: 0.9)
        model.startRadarSimulation()
        tick(model, clock, seconds: 0.1)
        XCTAssertEqual(try XCTUnwrap(model.radarPresentation).progressMiles, 0.05, accuracy: 1e-5, "Only the tenth of a second since Start")
    }

    func testTheDriveStopsAtTheEndAndStartsAgainFromTheBeginning() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        model.scrubRadarSimulation(toMiles: 25.8)
        model.startRadarSimulation()
        tick(model, clock, seconds: 1)
        let controls = try XCTUnwrap(model.radarPresentation?.simulation)
        XCTAssertEqual(controls.progressMiles, 26)
        XCTAssertTrue(controls.isAtEnd)
        XCTAssertFalse(controls.isRunning)
        XCTAssertTrue(model.canChangeRadarRange, "Arrived, so the vehicle stands")

        model.startRadarSimulation()
        XCTAssertEqual(model.radarPresentation?.progressMiles, 0)
        XCTAssertEqual(model.radarPresentation?.simulation?.isRunning, true)
    }

    // MARK: The other controls

    func testStepScrubAndReset() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        model.stepRadarSimulation()
        model.stepRadarSimulation()
        XCTAssertEqual(model.radarPresentation?.progressMiles, 1)
        model.scrubRadarSimulation(toMiles: 99)
        XCTAssertEqual(model.radarPresentation?.progressMiles, 26, "Kept on the route")
        model.scrubRadarSimulation(toMiles: -4)
        XCTAssertEqual(model.radarPresentation?.progressMiles, 0)
        model.scrubRadarSimulation(toMiles: .nan)
        XCTAssertEqual(model.radarPresentation?.progressMiles, 0)

        model.scrubRadarSimulation(toMiles: 14)
        model.cycleRadarSimulationZone(id: "simulation.us-50-east")
        model.setRadarSimulationCongestion(on: false)
        model.setRadarSimulationTrafficAvailable(false)
        model.recalculateRadarSimulation()
        model.startRadarSimulation()
        model.resetRadarSimulation()
        let controls = try XCTUnwrap(model.radarPresentation?.simulation)
        XCTAssertEqual(controls.course, .main)
        XCTAssertEqual(controls.progressMiles, 0)
        XCTAssertFalse(controls.isRunning)
        XCTAssertTrue(controls.isCongestionOn)
        XCTAssertTrue(controls.isTrafficAvailable)
        XCTAssertEqual(controls.zones.map(\.setting), [.moderate, .heavy])
    }

    func testCyclingAZoneGoesModerateHeavyClearedAndRoundAgain() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        model.setRadarRangePreference(.fixed(25))
        XCTAssertEqual(model.radarPresentation?.lamp, .yellow)

        model.cycleRadarSimulationZone(id: "simulation.us-50-east")
        XCTAssertEqual(model.radarPresentation?.lamp, .red)
        XCTAssertEqual(model.radarPresentation?.reading.detail, "Heavy congestion \u{00B7} +6 min delay")
        XCTAssertEqual(model.radarPresentation?.simulation?.zones.first?.setting, .heavy)

        model.cycleRadarSimulationZone(id: "simulation.us-50-east")
        XCTAssertEqual(model.radarPresentation?.simulation?.zones.first?.setting, .cleared)
        XCTAssertEqual(model.radarPresentation?.reading.title, "I-80 East", "The cleared zone is gone, so the next one is ahead")
        XCTAssertEqual(model.radarPresentation?.reading.distanceLine, "18.2 miles ahead")

        model.cycleRadarSimulationZone(id: "simulation.us-50-east")
        XCTAssertEqual(model.radarPresentation?.lamp, .yellow)
        XCTAssertEqual(model.radarPresentation?.reading.title, "US-50 East")

        let before = model.radarPresentation
        model.cycleRadarSimulationZone(id: "no-such-zone")
        XCTAssertEqual(model.radarPresentation, before)
    }

    func testAllCongestionOffIsConfirmedClearAndUnavailableIsUnknown() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        model.setRadarSimulationCongestion(on: false)
        XCTAssertEqual(model.radarPresentation?.lamp, .green)
        XCTAssertEqual(model.radarPresentation?.reading.heading, "TRAFFIC CLEAR")
        XCTAssertEqual(model.radarPresentation?.traffic.isKnown, true)

        model.setRadarSimulationTrafficAvailable(false)
        XCTAssertNil(try XCTUnwrap(model.radarPresentation).lamp, "Unknown is never shown as clear")
        XCTAssertEqual(model.radarPresentation?.reading.heading, "TRAFFIC DATA UNAVAILABLE")
        XCTAssertEqual(model.radarPresentation?.reading.detail, "Traffic could not be loaded")
    }

    func testRecalculateDrivesTheOtherRouteFromItsStart() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        model.setRadarRangePreference(.fixed(25))
        model.scrubRadarSimulation(toMiles: 9)
        model.recalculateRadarSimulation()
        let presentation = try XCTUnwrap(model.radarPresentation)
        XCTAssertEqual(presentation.simulation?.course, .recalculated)
        XCTAssertEqual(presentation.route, RadarSimulation.recalculatedRoute)
        XCTAssertEqual(presentation.simulation?.routeMiles, 24)
        XCTAssertEqual(presentation.progressMiles, 0)
        XCTAssertEqual(presentation.reading.title, "Business 80 East")
        XCTAssertEqual(presentation.reading.distanceLine, "4 miles ahead")
        XCTAssertEqual(presentation.lamp, .red)
        XCTAssertEqual(presentation.simulation?.zones.map(\.id), ["simulation.business-80-east"])

        model.recalculateRadarSimulation()
        XCTAssertEqual(model.radarPresentation?.simulation?.course, .main)
        XCTAssertEqual(model.radarPresentation?.reading.title, "US-50 East")
    }

    func testTheControlsDoNothingWhileTheRadarIsClosed() async throws {
        let clock = ManualWallClock(start)
        let model = RadarModelFixtures.makeDemoModel(clock: clock)
        await model.loadPreferences()
        model.startRadarSimulation()
        model.pauseRadarSimulation()
        model.resetRadarSimulation()
        model.stepRadarSimulation()
        model.scrubRadarSimulation(toMiles: 5)
        model.setRadarSimulationSpeed(mph: 20)
        model.setRadarSimulationTimeScale(1)
        model.cycleRadarSimulationZone(id: "simulation.us-50-east")
        model.setRadarSimulationCongestion(on: false)
        model.setRadarSimulationTrafficAvailable(false)
        model.recalculateRadarSimulation()
        XCTAssertNil(model.radarPresentation)
        XCTAssertFalse(model.isRadarOpen)

        // Nothing was kept for later either: the next drive is the scenario as defined.
        model.openRadar()
        let controls = try XCTUnwrap(model.radarPresentation?.simulation)
        XCTAssertEqual(controls.progressMiles, 0)
        XCTAssertEqual(controls.speedMph, 60)
        XCTAssertEqual(controls.timeScale, 30)
        XCTAssertEqual(controls.course, .main)
        XCTAssertTrue(controls.isCongestionOn)
        XCTAssertTrue(controls.isTrafficAvailable)
        XCTAssertEqual(controls.zones.map(\.setting), [.moderate, .heavy])
    }

    // MARK: Range

    func testTheAutomaticRangeHoldsItsSpeedBandBetweenTicks() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        model.setRadarSimulationCongestion(on: false)
        model.setRadarSimulationTimeScale(1)
        model.setRadarSimulationSpeed(mph: 50)
        model.startRadarSimulation()
        tick(model, clock, seconds: 1)
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 10, "45 to 60 mph looks 10 miles ahead")
        XCTAssertEqual(model.radarPresentation?.autoRange?.band, 3)

        // 42 mph is under the band's edge, but not by 5 mph: the band is held.
        model.setRadarSimulationSpeed(mph: 42)
        tick(model, clock, seconds: 1)
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 10)
        model.setRadarSimulationSpeed(mph: 40)
        tick(model, clock, seconds: 1)
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 5)
        XCTAssertEqual(model.radarPresentation?.autoRange?.band, 2)
    }

    func testTheRangeSettingIsOneStoredSettingForBothKindsOfDrive() async throws {
        let clock = ManualWallClock(start)
        let store = RecordingPreferencesStore()
        let model = await openModel(clock: clock, store: store)
        model.setRadarRangePreference(.fixed(15))
        XCTAssertEqual(model.radarRangePreference, .fixed(15))
        XCTAssertEqual(model.radarPresentation?.rangePreference, .fixed(15))
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 15)
        XCTAssertEqual(model.radarPresentation?.rangeLabel, RadarText.rangeLabel(miles: 15))
        await model.flushPendingSaves()
        let saved = await store.saved
        XCTAssertEqual(saved.last?.radarRangePreference, .fixed(15))

        // A range that is no preset is kept to the nearest one.
        model.setRadarRangePreference(.fixed(7))
        XCTAssertEqual(model.radarRangePreference, .fixed(5))

        model.closeRadar()
        model.openRadar()
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 5, "The next drive starts with the stored setting")
        model.setRadarRangePreference(.automatic)
        XCTAssertEqual(model.radarPresentation?.rangePreference, .automatic)
        XCTAssertNotNil(model.radarPresentation?.autoRange)
    }

    // MARK: Voice alerts

    func testVoiceAlertsAreOffByDefaultAndNothingIsSpoken() async throws {
        let clock = ManualWallClock(start)
        let speaker = RecordingRadarSpeaker()
        let model = await openModel(clock: clock, speaker: speaker)
        XCTAssertFalse(model.radarVoiceAlerts)
        XCTAssertTrue(model.canSpeakRadarAlerts)
        XCTAssertEqual(model.radarPresentation?.canSpeakAlerts, true)
        for mile in [0, 5, 9, 12, 19, 22] as [Double] {
            clock.advance(by: 60)
            model.scrubRadarSimulation(toMiles: mile)
            model.radarTick(at: clock.now())
        }
        XCTAssertEqual(speaker.spoken, [])
    }

    func testEachZoneAndPhaseIsSpokenOnceAndNeverInsideTheGap() async throws {
        let clock = ManualWallClock(start)
        let speaker = RecordingRadarSpeaker()
        let model = RadarModelFixtures.makeDemoModel(clock: clock, speaker: speaker)
        await model.loadPreferences()
        model.setRadarVoiceAlerts(true)
        model.openRadar()
        XCTAssertEqual(model.radarPresentation?.voiceAlertsEnabled, true)
        // Every alert of the simulated drive is spoken after the words that say it is simulated.
        let upcoming = "Simulated drive, not live traffic. Upcoming congestion on US-50 East, 8 miles ahead. Estimated delay of 6 minutes."
        XCTAssertEqual(speaker.spoken, [upcoming])

        // The same reading again and again says nothing more.
        for _ in 0..<5 {
            tick(model, clock, seconds: 10)
        }
        XCTAssertEqual(speaker.spoken, [upcoming])

        model.scrubRadarSimulation(toMiles: 9)
        let entering = "Simulated drive, not live traffic. Entering moderate congestion on US-50 East. Estimated delay of 6 minutes."
        XCTAssertEqual(speaker.spoken, [upcoming, entering])

        // Ten seconds later the next zone comes up: inside the 30 second gap it is dropped,
        // and it is not spoken later either.
        clock.advance(by: 10)
        model.scrubRadarSimulation(toMiles: 11)
        XCTAssertEqual(model.radarPresentation?.reading.title, "I-80 East")
        XCTAssertEqual(speaker.spoken, [upcoming, entering])
        tick(model, clock, seconds: 120)
        XCTAssertEqual(speaker.spoken, [upcoming, entering], "Dropped, not queued")

        model.scrubRadarSimulation(toMiles: 19)
        XCTAssertEqual(speaker.spoken.count, 3)
        XCTAssertEqual(speaker.spoken.last, "Simulated drive, not live traffic. Entering heavy congestion on I-80 East. Estimated delay of 18 minutes.")

        // A new drive: the alerts start again.
        model.resetRadarSimulation()
        XCTAssertEqual(speaker.spoken.count, 4)
        XCTAssertEqual(speaker.spoken.last, upcoming)
    }

    /// Recalculating is the same drive on another path, as a new path is on a real drive:
    /// what was announced stays announced, and the 30 seconds between alerts still hold. Only
    /// a reset, which is a new drive, starts the alerts again.
    func testRecalculatingKeepsWhatWasAnnouncedAndTheGapBetweenAlerts() async throws {
        let clock = ManualWallClock(start)
        let speaker = RecordingRadarSpeaker()
        let model = RadarModelFixtures.makeDemoModel(clock: clock, speaker: speaker)
        await model.loadPreferences()
        model.setRadarVoiceAlerts(true)
        model.openRadar()
        let upcoming = "Simulated drive, not live traffic. Upcoming congestion on US-50 East, 8 miles ahead. Estimated delay of 6 minutes."
        XCTAssertEqual(speaker.spoken, [upcoming])

        // Ten seconds later the other route comes up with a zone of its own: inside the gap.
        clock.advance(by: 10)
        model.recalculateRadarSimulation()
        XCTAssertEqual(model.radarPresentation?.reading.title, "Business 80 East")
        XCTAssertEqual(speaker.spoken, [upcoming], "Ten seconds after the last alert: dropped, not spoken")

        // Back on the first route a minute later: its zone was announced in this drive.
        clock.advance(by: 60)
        model.recalculateRadarSimulation()
        XCTAssertEqual(model.radarPresentation?.reading.title, "US-50 East")
        XCTAssertEqual(speaker.spoken, [upcoming], "Never the same zone and phase twice in one drive")

        // Entering it is the zone's other alert.
        model.scrubRadarSimulation(toMiles: 9)
        XCTAssertEqual(speaker.spoken.count, 2)

        model.resetRadarSimulation()
        XCTAssertEqual(speaker.spoken.count, 3)
        XCTAssertEqual(speaker.spoken.last, upcoming, "A new drive starts the alerts again")
    }

    func testTurningVoiceOnInTheMiddleOfAZoneDoesNotRepeatItsAlert() async throws {
        let clock = ManualWallClock(start)
        let speaker = RecordingRadarSpeaker()
        let model = await openModel(clock: clock, speaker: speaker)
        model.scrubRadarSimulation(toMiles: 9)
        XCTAssertEqual(speaker.spoken, [])

        clock.advance(by: 60)
        model.setRadarVoiceAlerts(true)
        tick(model, clock, seconds: 60)
        XCTAssertEqual(speaker.spoken, [], "The zone was reported on screen while voice was off")
        XCTAssertEqual(speaker.stopCount, 0)

        model.setRadarVoiceAlerts(false)
        XCTAssertEqual(speaker.stopCount, 1, "Turning voice off stops any alert being spoken")
        model.closeRadar()
        XCTAssertEqual(speaker.stopCount, 2, "Closing the radar stops speech as well")
    }

    func testWithoutASpeakerTheVoiceSettingStillWorksAndNothingCrashes() async throws {
        let clock = ManualWallClock(start)
        let model = await openModel(clock: clock)
        XCTAssertFalse(model.canSpeakRadarAlerts)
        model.setRadarVoiceAlerts(true)
        model.scrubRadarSimulation(toMiles: 9)
        XCTAssertEqual(model.radarPresentation?.voiceAlertsEnabled, true)
        XCTAssertEqual(model.radarPresentation?.canSpeakAlerts, false)
    }
}
