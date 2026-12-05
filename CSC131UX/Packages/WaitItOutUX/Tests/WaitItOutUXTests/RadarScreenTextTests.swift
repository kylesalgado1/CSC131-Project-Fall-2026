import XCTest
@testable import WaitItOutUX

/// The Traffic Radar screen's own words (`RadarScreenText`): the spoken description of the
/// scope in each state, the controls, and the simulated drive's panel. The scenes are moments
/// of the simulated drive (`RadarPreviewState`), so no model or clock is involved.
final class RadarScreenTextTests: XCTestCase {
    // MARK: The scope in words

    func testTheScopeListsTheZonesAheadInWords() {
        let both = RadarPresentation.preview(.yellow, range: .fixed(25))
        XCTAssertEqual(
            RadarScreenText.scopeLabel(for: both),
            "Radar scope, range 25 miles. Moderate congestion 8.4 miles ahead on US-50 East. Heavy congestion 18.2 miles ahead on I-80 East."
        )
        let automatic = RadarPresentation.preview(.yellow)
        XCTAssertEqual(automatic.rangeMiles, 10)
        XCTAssertEqual(
            RadarScreenText.scopeLabel(for: automatic),
            "Radar scope, range 10 miles. Moderate congestion 8.4 miles ahead on US-50 East."
        )
    }

    func testTheScopeSaysWhichCongestionTheVehicleIsIn() {
        XCTAssertEqual(
            RadarScreenText.scopeLabel(for: .preview(.red, range: .fixed(25))),
            "Radar scope, range 25 miles. Heavy congestion on I-80 East now, ending in 2 miles."
        )
    }

    func testAClearScopeSaysWhatWasReportedNotThatTheRoadIsSafe() {
        let label = RadarScreenText.scopeLabel(for: .preview(.green, range: .fixed(5)))
        XCTAssertEqual(label, "Radar scope, range 5 miles. No congestion is reported within range.")
    }

    func testUnknownTrafficIsSaidToBeUnknownNeverClear() {
        let label = RadarScreenText.scopeLabel(for: .preview(.unknown, range: .fixed(25)))
        XCTAssertEqual(label, "Radar scope, range 25 miles. Traffic on the route is unknown. The route ahead is drawn in gray.")
        XCTAssertFalse(label.lowercased().contains("clear"))
        XCTAssertFalse(label.contains("No congestion"))
    }

    func testAScopeWithoutARouteSaysSo() {
        let presentation = RadarPresentation.live(
            route: nil,
            progressMiles: nil,
            speedMph: nil,
            reasons: [.loading],
            congestion: nil,
            rangePreference: .automatic,
            autoRange: nil,
            voiceAlertsEnabled: false,
            canSpeakAlerts: false
        )
        XCTAssertEqual(
            RadarScreenText.scopeLabel(for: presentation),
            "Radar scope, range 5 miles. Traffic on the route is unknown. No route is drawn."
        )
    }

    // MARK: Traffic that is not live

    private func liveScope(_ congestion: RouteCongestion?) -> RadarPresentation {
        .live(
            route: RadarSimulation.mainRoute,
            progressMiles: 0,
            speedMph: 0,
            reasons: [],
            congestion: congestion,
            rangePreference: .fixed(5),
            autoRange: nil,
            voiceAlertsEnabled: false,
            canSpeakAlerts: false
        )
    }

    func testASimulatedDriveAndTestDataArePinnedAsNotLiveAndLiveTrafficIsNot() {
        let time: (Date) -> String = { _ in "9:41 AM" }
        let checkedAt = Date(timeIntervalSince1970: 0)
        // Every state of the simulated drive, the unknown one included.
        for state in RadarPreviewState.allCases {
            XCTAssertEqual(RadarScreenText.dataLabel(for: .preview(state), timeText: time), "Simulated drive, not live traffic", state.rawValue)
        }
        // The backend's test data on a real drive: the note itself, so it is never called live.
        let fixture = liveScope(RouteCongestion(zones: [], checkedAt: checkedAt, origin: .fixture))
        XCTAssertEqual(RadarScreenText.dataLabel(for: fixture, timeText: time), "Test fixture, not live traffic, checked 9:41 AM")
        XCTAssertEqual(RadarScreenText.dataLabel(for: fixture, timeText: time), fixture.sourceNote(timeText: time), "The same words as the note under the radar")
        // Live traffic, and no traffic data at all, are not made up: no pinned line.
        XCTAssertNil(RadarScreenText.dataLabel(for: liveScope(RouteCongestion(zones: [], checkedAt: checkedAt, origin: .tomTom)), timeText: time))
        XCTAssertNil(RadarScreenText.dataLabel(for: liveScope(nil), timeText: time))
    }

    func testAZoneWithoutARoadNameIsOnYourRoute() {
        let route = RadarSimulation.mainRoute
        let congestion = RouteCongestion(
            zones: [CongestionZone(id: "a", startMiles: 2, endMiles: 3, severity: .moderate)],
            checkedAt: Date(timeIntervalSince1970: 0),
            origin: .tomTom
        )
        let presentation = RadarPresentation.live(
            route: route,
            progressMiles: 0,
            speedMph: 0,
            reasons: [],
            congestion: congestion,
            rangePreference: .fixed(5),
            autoRange: nil,
            voiceAlertsEnabled: false,
            canSpeakAlerts: false
        )
        XCTAssertEqual(RadarScreenText.scopeLabel(for: presentation), "Radar scope, range 5 miles. Moderate congestion 2 miles ahead on your route.")
    }

    // MARK: Opening, closing, options

    func testTheMapButtonNamesASimulatedDriveBeforeItOpens() {
        XCTAssertEqual(RadarScreenText.openLabel, "Start Directions")
        XCTAssertEqual(RadarScreenText.openHint(for: .simulation), "Starts a simulated drive on the map, not live traffic")
        XCTAssertEqual(RadarScreenText.openHint(for: .live), "Starts the trip on the map with traffic on your route")
        XCTAssertEqual(RadarScreenText.closeLabel, "Close traffic scan")
    }

    func testARadarWithoutASessionReadsAsUnknownWithItsReason() {
        let plain = RadarScreenText.closedReading(reason: nil)
        XCTAssertNil(plain.lamp, "No lamp is lit")
        XCTAssertEqual(plain.heading, "TRAFFIC DATA UNAVAILABLE")
        XCTAssertEqual(plain.title, "Current route")
        XCTAssertEqual(plain.distanceLine, "Unable to verify upcoming conditions")
        XCTAssertEqual(plain.detail, "No driving route to scan")
        let reasoned = RadarScreenText.closedReading(reason: RadarAvailability.withoutPositionReason)
        XCTAssertNil(reasoned.lamp)
        XCTAssertEqual(reasoned.detail, RadarAvailability.withoutPositionReason)
    }

    func testRangeChoicesReadInWords() {
        XCTAssertEqual(RadarRangePreference.allOptions.map(RadarScreenText.rangeOption), ["Automatic", "1 mile", "3 miles", "5 miles", "10 miles", "15 miles", "25 miles"])
        XCTAssertEqual(RadarScreenText.rangeValue(preference: .automatic, rangeMiles: 10), "Automatic, now 10 miles")
        XCTAssertEqual(RadarScreenText.rangeValue(preference: .fixed(3), rangeMiles: 3), "3 miles")
    }

    // MARK: The simulated drive's panel

    func testThePanelSaysItIsASimulatedDriveForDevelopmentOnly() {
        XCTAssertEqual(RadarScreenText.simulationTitle, "Simulated drive (development only)")
    }

    func testThePanelsControlsReadTheirValues() {
        XCTAssertEqual(RadarScreenText.simulationStep(miles: RadarSimulation.stepMiles), "Step 0.5 mi")
        XCTAssertEqual(RadarScreenText.simulationProgress(miles: 8.5, routeMiles: 26), "Mile 8.5 of 26")
        XCTAssertEqual(RadarScreenText.simulationProgress(miles: 0, routeMiles: 26), "Mile 0 of 26")
        XCTAssertEqual(RadarScreenText.simulationProgress(miles: 12.34, routeMiles: 24), "Mile 12.3 of 24")
        XCTAssertEqual(RadarScreenText.simulationSpeed(mph: 60), "Speed 60 mph")
        XCTAssertEqual(RadarSimulation.timeScales.map(RadarScreenText.simulationTimeScale), ["1x", "10x", "30x"])
        XCTAssertEqual(RadarSimulation.ZoneSetting.allCases.map(RadarScreenText.simulationZoneSetting), ["Moderate", "Heavy", "Cleared"])
    }

    func testAZoneButtonNamesItsRoadAndSetting() throws {
        var simulation = RadarSimulation()
        var controls = RadarPresentation.SimulationControls(simulation)
        XCTAssertEqual(controls.zones.map(RadarScreenText.simulationZone), ["US-50 East: Moderate", "I-80 East: Heavy"])
        simulation.cycleSeverity(ofZone: try XCTUnwrap(controls.zones.first).id)
        controls = RadarPresentation.SimulationControls(simulation)
        XCTAssertEqual(controls.zones.map(RadarScreenText.simulationZone), ["US-50 East: Heavy", "I-80 East: Heavy"])
    }

    // MARK: What the radar is

    /// The radar reports congestion a traffic service reported. No sentence of the screen may
    /// suggest that it sees the road or keeps anyone safe.
    func testNoSentenceImpliesDetectionOrSafety() {
        var sentences = [
            RadarScreenText.appTitle, RadarScreenText.openLabel, RadarScreenText.closeLabel, RadarScreenText.closeHint,
            RadarScreenText.openHint(for: .simulation), RadarScreenText.openHint(for: .live),
            RadarScreenText.rangeTitle, RadarScreenText.voiceTitle, RadarScreenText.voiceHint,
            RadarScreenText.simulationTitle, RadarScreenText.simulationToggleHint,
            RadarScreenText.closedReading(reason: nil).accessibilityLabel
        ]
        for state in RadarPreviewState.allCases {
            sentences.append(RadarScreenText.scopeLabel(for: .preview(state, range: .fixed(25))))
            sentences.append(RadarScreenText.scopeLabel(for: .preview(state)))
        }
        let forbidden = ["obstacle", "collision", "safe", "detect", "hazard", "vehicle ahead", "brake", "warning"]
        for sentence in sentences {
            for word in forbidden {
                XCTAssertFalse(sentence.lowercased().contains(word), "\"\(sentence)\" must not say \"\(word)\"")
            }
        }
    }

    // MARK: The preview states

    func testThePreviewStatesAreTheFourLampStates() {
        XCTAssertEqual(RadarPresentation.preview(.yellow).lamp, .yellow)
        XCTAssertEqual(RadarPresentation.preview(.red).lamp, .red)
        XCTAssertEqual(RadarPresentation.preview(.green).lamp, .green)
        XCTAssertNil(RadarPresentation.preview(.unknown).lamp)
        for state in RadarPreviewState.allCases {
            let presentation = RadarPresentation.preview(state)
            XCTAssertTrue(presentation.isSimulation)
            XCTAssertEqual(presentation.sourceNote(timeText: { _ in "never shown" }), "Simulated drive, not live traffic", "Every preview is labeled as simulated")
        }
    }
}
