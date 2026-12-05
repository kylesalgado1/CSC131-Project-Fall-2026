import XCTest

/// The Traffic Radar in the Demo data mode. The Map's Start button turns the Map into the
/// driving map (turn banner, route highlights, the small vertical light and the arrival bar)
/// with no other screen, and starts the simulated drive. The driving bar's Scan button opens
/// the radar's scan details as a sheet, whose simulated drive panel (development builds only)
/// resets the drive and then walks the scenario of
/// `docs/TRAFFIC_RADAR.md`, section 7, on the main simulated route: 26 miles with moderate
/// congestion on US-50 East from mile 8.4 to 10.6 and heavy congestion on I-80 East from mile
/// 18.2 to 21. The test resets the drive, which leaves it paused, and moves it half a mile at a
/// time, so every reading is exact; after each move it closes the sheet and reads the driving
/// map's light as well. Paused, the automatic range is 5 miles, stretched to the
/// smallest preset that reaches the next zone.
///
/// Identifier strings mirror `AccessibilityID` in the WaitItOutUX package because a UI test
/// cannot import it. The four lines of words are read by their own identifiers; VoiceOver,
/// which is off in a UI test, reads them as one element instead. Both traffic lights are read
/// by their labels, which say the lamp the model hands the light (the radar's light from its
/// lamp, the driving map's light card from the model's `DrivingLight`), not what is drawn, so
/// every step checks the lamp on the real screen in words: one lamp while traffic is known,
/// none while it is not. Which lens is drawn lit is checked by the pixel tests in the package
/// (`RadarTrafficLightPixelTests` and `DrivingTrafficLightPixelTests`).
final class TrafficRadarUITests: XCTestCase {
    private var app: XCUIApplication = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["TZ"] = "America/Los_Angeles"
        // A fresh storage folder per test, so the range setting starts at Automatic.
        app.launchEnvironment["WAIT_IT_OUT_STORAGE_FOLDER"] = "UITest-" + UUID().uuidString
        // The standalone demo composition: the radar is the simulated drive, never live traffic.
        app.launchEnvironment["WAIT_IT_OUT_DATA_MODE"] = "demo"
        app.launch()
    }

    func testTheSimulatedDriveWalksTheContractScenario() throws {
        startTrip()
        openScan()
        showSimulationControls()
        app.buttons["radar.sim.reset"].tap()
        assertLabel("radar.sim.progress", is: "Mile 0 of 26")
        hideSimulationControls()

        // Mile 0: the yellow lamp's words, and the automatic range that reaches the zone.
        assertReading(heading: "UPCOMING CONGESTION AT", title: "US-50 East", distance: "8.4 miles ahead", detail: "Moderate congestion \u{00B7} +6 min delay")
        assertLabel("radar.light", is: "Traffic light: yellow.")
        assertLabel("radar.rangeLabel", is: "10 MI TRAFFIC SCAN")
        assertLabel("radar.sourceNote", is: "Simulated drive, not live traffic")
        assertLabel("radar.dataLabel", is: "Simulated drive, not live traffic")
        XCTAssertTrue(element("radar.scope").label.contains("Moderate congestion 8.4 miles ahead on US-50 East"), element("radar.scope").label)
        attachScreenshot(named: "radar-yellow")
        closeScan()
        assertDriving(light: "Traffic light: yellow. US-50 East. Moderate \u{00B7} 8.4 mi ahead.", distance: "6.2 mi", turn: "Bear left onto Stockton Boulevard")
        attachScreenshot(named: "driving-yellow")

        // Mile 8.5: inside the moderate zone, which ends at mile 10.6.
        openScan()
        showSimulationControls()
        step(17)
        assertLabel("radar.sim.progress", is: "Mile 8.5 of 26")
        assertReading(heading: "CURRENT CONGESTION AT", title: "US-50 East", distance: "Ends in 2.1 miles", detail: "Moderate congestion \u{00B7} +6 min delay")
        assertLabel("radar.light", is: "Traffic light: yellow.")
        hideSimulationControls()
        closeScan()
        assertDriving(light: "Traffic light: yellow. US-50 East. Moderate \u{00B7} 2.1 mi remaining.", distance: "9.4 mi", turn: "Turn left onto I-80 East")
        attachScreenshot(named: "driving-inside-moderate")

        // Mile 11: past it, with the heavy zone 7.2 miles ahead.
        openScan()
        showSimulationControls()
        step(5)
        assertReading(heading: "UPCOMING CONGESTION AT", title: "I-80 East", distance: "7.2 miles ahead", detail: "Heavy congestion \u{00B7} +18 min delay")
        assertLabel("radar.light", is: "Traffic light: red.")
        assertLabel("radar.rangeLabel", is: "10 MI TRAFFIC SCAN")
        hideSimulationControls()
        closeScan()
        assertDriving(light: "Traffic light: red. I-80 East. Heavy \u{00B7} 7.2 mi ahead.", distance: "6.9 mi", turn: "Turn left onto I-80 East")

        // Mile 18.5: inside the heavy zone, which ends at mile 21.
        openScan()
        showSimulationControls()
        step(15)
        assertReading(heading: "CURRENT CONGESTION AT", title: "I-80 East", distance: "Ends in 2.5 miles", detail: "Heavy congestion \u{00B7} +18 min delay")
        assertLabel("radar.light", is: "Traffic light: red.")
        hideSimulationControls()
        attachScreenshot(named: "radar-red")
        closeScan()
        assertDrivingLight("Traffic light: red. I-80 East. Heavy \u{00B7} 2.5 mi remaining.")
        attachScreenshot(named: "driving-red")
        openScan()

        // Mile 21: a clear stretch to the end of the route.
        showSimulationControls()
        step(5)
        assertReading(heading: "TRAFFIC CLEAR", title: "Current route", distance: "Next 5 miles", detail: "Normal traffic flow")
        assertLabel("radar.light", is: "Traffic light: green.")
        assertLabel("radar.rangeLabel", is: "5 MI TRAFFIC SCAN")
        XCTAssertTrue(element("radar.scope").label.contains("No congestion is reported within range"), element("radar.scope").label)
        hideSimulationControls()
        attachScreenshot(named: "radar-green")
        closeScan()
        assertDrivingLight("Traffic light: green. I-80 East. Clear \u{00B7} next 5 mi.")
        openScan()

        // Traffic data unavailable: unknown is said in words, never shown as clear, and the
        // light on the screen has no lamp lit, where a moment ago the green one was.
        showSimulationControls()
        setSwitch(app.switches.matching(identifier: "radar.sim.trafficAvailable").firstMatch, on: false)
        assertReading(heading: "TRAFFIC DATA UNAVAILABLE", title: "Current route", distance: "Unable to verify upcoming conditions", detail: "Traffic could not be loaded")
        assertLabel("radar.light", is: "Traffic light: no lamp lit.")
        assertLabel("radar.sourceNote", is: "Simulated drive, not live traffic")
        XCTAssertTrue(element("radar.scope").label.contains("Traffic on the route is unknown"), element("radar.scope").label)
        hideSimulationControls()
        attachScreenshot(named: "radar-unknown")
        closeScan()
        let light = element("driving.light")
        let unknown = NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@", "Traffic light: no lamp lit.", "Traffic unavailable")
        if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: unknown, object: light)], timeout: 10) != .completed {
            XCTFail("driving.light reads \"\(light.label)\"")
        }
        attachScreenshot(named: "driving-unknown")

        endTrip()
    }

    /// The trip keeps going while another tab is shown: the radar's clock runs above the tabs,
    /// so coming back to the Map shows the drive further along, still on the driving map.
    func testTheTripKeepsRunningWhileAnotherTabIsShown() throws {
        startTrip()
        let remaining = element("driving.remaining")
        XCTAssertTrue(remaining.waitForExistence(timeout: 10))
        let before = try milesLeft(remaining.label)
        app.floatingTabBar.buttons["Calendar"].tap()
        XCTAssertTrue(element("calendar.timeGrid").waitForExistence(timeout: 10), "The Calendar is shown")
        // The simulated drive covers half a mile a second at its default time scale, so five
        // seconds on the Calendar is about 2.5 miles. A clock that stopped with the Map would
        // move it at most half a mile on its first tick back.
        Thread.sleep(forTimeInterval: 5)
        app.floatingTabBar.buttons["Map"].tap()
        XCTAssertTrue(element("driving.banner").waitForExistence(timeout: 10), "Back on the driving map")
        let after = try milesLeft(remaining.label)
        XCTAssertGreaterThan(before - after, 2, "The drive moved on while the Calendar was shown: \(before) then \(after) miles left")
        endTrip()
    }

    /// The miles in the bar's "48 min · 23.9 mi left".
    private func milesLeft(_ label: String) throws -> Double {
        let words = label.components(separatedBy: " ")
        let index = try XCTUnwrap(words.firstIndex(of: "mi"), "No miles in \(label)")
        return try XCTUnwrap(Double(words[words.index(before: index)]), "No number before mi in \(label)")
    }

    func testTheRangeIsLockedWhileTheSimulatedDriveMoves() throws {
        startTrip()
        openScan()
        showSimulationControls()
        app.buttons["radar.sim.reset"].tap()
        let range = element("radar.rangePicker")
        XCTAssertTrue(range.waitForExistence(timeout: 10))
        XCTAssertTrue(range.isEnabled, "Stopped, the range can be changed")
        XCTAssertFalse(element("radar.rangeLockNote").exists, "Stopped, nothing says the range is locked")

        // The slowest time scale, so the drive stays far from the first zone meanwhile.
        app.buttons["1x"].tap()
        app.buttons["radar.sim.start"].tap()
        let note = element("radar.rangeLockNote")
        XCTAssertTrue(note.waitForExistence(timeout: 10), "Moving, the lock is said in words")
        XCTAssertEqual(note.label, "Range can be changed only while stopped")
        XCTAssertFalse(range.isEnabled, "Moving, the range control is disabled")

        app.buttons["radar.sim.pause"].tap()
        assertGone(note)
        XCTAssertTrue(range.isEnabled, "Stopped again, the range can be changed")
        closeScan()
        endTrip()
    }

    /// At accessibility text sizes, in portrait. On the driving map, the turn banner, the light
    /// and the bottom bar do not cover one another, and the End button can be pressed. In the
    /// scan sheet, the app name keeps clear of the Close button, which is the sheet's way back,
    /// and the words that say the drive is simulated are on screen without scrolling. The note
    /// under the radar says the same, but at these sizes it is scrolled out of sight below the
    /// scope. Checked at the first accessibility size, a middle one and the largest. Every size
    /// is checked even when an earlier one fails.
    func testAtAccessibilityTextSizesTheTitleKeepsClearOfCloseAndTheSimulatedLabelStaysOnScreen() throws {
        continueAfterFailure = true
        for size in ["UICTContentSizeCategoryAccessibilityM", "UICTContentSizeCategoryAccessibilityXL", "UICTContentSizeCategoryAccessibilityXXXL"] {
            app.terminate()
            app.launchArguments = app.launchArguments.filter { !$0.contains("ContentSizeCategory") }
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", size]
            app.launch()
            startTrip()
            let screen = app.windows.firstMatch.frame
            let banner = element("driving.banner")
            let light = element("driving.light")
            let bar = element("driving.bar")
            XCTAssertTrue(light.waitForExistence(timeout: 10), "\(size): the light is shown")
            XCTAssertFalse(banner.frame.intersects(light.frame), "\(size): the light \(light.frame) is below the banner \(banner.frame)")
            XCTAssertFalse(bar.frame.intersects(light.frame), "\(size): the light \(light.frame) is above the bar \(bar.frame)")
            XCTAssertTrue(screen.contains(light.frame), "\(size): the light \(light.frame) is on the screen \(screen)")
            XCTAssertTrue(app.buttons["driving.endTrip"].isHittable, "\(size): End can be pressed")
            let vehicle = element("driving.vehicle")
            if vehicle.exists {
                XCTAssertFalse(bar.frame.intersects(vehicle.frame), "\(size): the vehicle \(vehicle.frame) is above the bar \(bar.frame)")
                XCTAssertFalse(banner.frame.intersects(vehicle.frame), "\(size): the vehicle \(vehicle.frame) is below the banner \(banner.frame)")
            }
            attachScreenshot(named: "driving-\(size)")
            openScan()

            let close = app.buttons["radar.close"]
            let title = element("radar.appTitle")
            XCTAssertTrue(title.waitForExistence(timeout: 10), "\(size): the app name is shown")
            XCTAssertEqual(title.label, "Wait It Out")
            XCTAssertFalse(close.frame.intersects(title.frame), "\(size): the app name \(title.frame) is clear of the Close button \(close.frame)")
            XCTAssertTrue(screen.contains(title.frame), "\(size): the app name \(title.frame) is on the screen \(screen)")
            XCTAssertTrue(screen.contains(close.frame), "\(size): the Close button \(close.frame) is on the screen \(screen)")
            XCTAssertTrue(close.isHittable, "\(size): the Close button can be pressed")

            let simulated = app.staticTexts.matching(NSPredicate(format: "label == %@", "Simulated drive, not live traffic")).allElementsBoundByIndex
            let onScreen = simulated.filter { $0.isHittable && screen.contains($0.frame) }
            XCTAssertFalse(onScreen.isEmpty, "\(size): the words that say the drive is simulated are on screen without scrolling; found at \(simulated.map(\.frame)) on \(screen)")
            attachScreenshot(named: "radar-\(size)")
        }
    }

    // MARK: - Helpers

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Starts a trip from the Map's button: the Map itself becomes the driving map, with the
    /// simulated traffic labeled. The radar is not a tab and no other screen opens.
    private func startTrip() {
        let start = app.buttons["map.startTrip"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "The Demo data mode offers a trip on the Map")
        XCTAssertEqual(start.label, "Start Directions")
        XCTAssertEqual(app.floatingTabBar.buttons.count, 3, "The radar is not a tab")
        start.tap()
        XCTAssertTrue(element("driving.banner").waitForExistence(timeout: 10), "The turn banner is on the Map")
        XCTAssertTrue(element("driving.light").exists, "The light is on the Map")
        XCTAssertTrue(element("map.mapView").exists, "Still the Map, with no other screen over it")
        XCTAssertFalse(element("radar.screen").exists, "No radar screen opens")
        assertLabel("driving.dataLabel", is: "Simulated traffic")
        XCTAssertEqual(app.floatingTabBar.buttons.count, 3, "The tabs stay")
    }

    /// Ends the trip: the Map is the overview again.
    private func endTrip() {
        let end = app.buttons["driving.endTrip"]
        XCTAssertTrue(end.waitForExistence(timeout: 10))
        end.tap()
        assertGone(element("driving.banner"))
        XCTAssertTrue(app.buttons["map.startTrip"].waitForExistence(timeout: 10), "Ending the trip returns to the Map's overview")
    }

    /// Opens the scan details over the driving map from the bar's Scan button.
    private func openScan() {
        let scan = app.buttons["driving.scan"]
        XCTAssertTrue(scan.waitForExistence(timeout: 10))
        scan.tap()
        XCTAssertTrue(element("radar.screen").waitForExistence(timeout: 10), "The scan details open")
        XCTAssertTrue(app.buttons["radar.close"].exists)
        XCTAssertTrue(element("radar.sim.panel").waitForExistence(timeout: 10), "A development build shows the simulated drive's panel")
    }

    /// Closes the scan details: the driving map is still there.
    private func closeScan() {
        let close = app.buttons["radar.close"]
        XCTAssertEqual(close.label, "Close traffic scan")
        close.tap()
        assertGone(element("radar.screen"))
        XCTAssertTrue(element("driving.banner").waitForExistence(timeout: 10), "Closing returns to the driving map")
    }

    private func assertDrivingLight(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        assertLabel("driving.light", is: label, file: file, line: line)
    }

    /// The driving map's light, and the turn banner's distance and words.
    private func assertDriving(light: String, distance: String, turn: String, file: StaticString = #filePath, line: UInt = #line) {
        assertDrivingLight(light, file: file, line: line)
        // The banner is one element for VoiceOver: its label holds the distance and the turn.
        let banner = element("driving.banner")
        let reads = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS[c] %@", distance, turn)
        if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: reads, object: banner)], timeout: 10) != .completed {
            XCTFail("driving.banner reads \"\(banner.label)\", expected \(distance) and \(turn)", file: file, line: line)
        }
    }

    private func showSimulationControls() {
        let stepButton = app.buttons["radar.sim.step"]
        if !stepButton.exists {
            app.buttons["radar.sim.toggle"].tap()
        }
        XCTAssertTrue(stepButton.waitForExistence(timeout: 10), "The panel opens to its controls")
    }

    private func hideSimulationControls() {
        let stepButton = app.buttons["radar.sim.step"]
        if stepButton.exists {
            app.buttons["radar.sim.toggle"].tap()
        }
        assertGone(stepButton)
    }

    /// Moves the paused drive forward half a mile per tap.
    private func step(_ count: Int) {
        let stepButton = app.buttons["radar.sim.step"]
        for _ in 0..<count {
            stepButton.tap()
        }
    }

    private func assertLabel(_ identifier: String, is expected: String, file: StaticString = #filePath, line: UInt = #line) {
        let target = element(identifier)
        XCTAssertTrue(target.waitForExistence(timeout: 10), "\(identifier) is shown", file: file, line: line)
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", expected), object: target)
        if XCTWaiter().wait(for: [matches], timeout: 10) != .completed {
            XCTFail("\(identifier) reads \"\(target.label)\", expected \"\(expected)\"", file: file, line: line)
        }
    }

    private func assertReading(heading: String, title: String, distance: String, detail: String, file: StaticString = #filePath, line: UInt = #line) {
        assertLabel("radar.heading", is: heading, file: file, line: line)
        assertLabel("radar.title", is: title, file: file, line: line)
        assertLabel("radar.distance", is: distance, file: file, line: line)
        assertLabel("radar.detail", is: detail, file: file, line: line)
    }

    private func isOn(_ toggle: XCUIElement) -> Bool {
        (toggle.value as? String) == "1"
    }

    private func waitForSwitch(_ toggle: XCUIElement, isOn expected: Bool, timeout: TimeInterval = 10) -> Bool {
        let state = NSPredicate(format: "value == %@", expected ? "1" : "0")
        let expectation = XCTNSPredicateExpectation(predicate: state, object: toggle)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Sets a toggle the way the other UI tests do: taps the inner switch when iOS exposes one
    /// and the row otherwise, then the switch end of the row if the value has not changed.
    private func setSwitch(_ toggle: XCUIElement, on wantsOn: Bool) {
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), "\(toggle) is shown")
        guard isOn(toggle) != wantsOn else { return }
        let control = toggle.switches.firstMatch
        if control.exists {
            control.tap()
        } else {
            toggle.tap()
        }
        if waitForSwitch(toggle, isOn: wantsOn, timeout: 3) == false {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        }
        XCTAssertTrue(waitForSwitch(toggle, isOn: wantsOn), "\(toggle) is \(wantsOn ? "on" : "off")")
    }

    private func assertGone(_ target: XCUIElement) {
        wait(for: [expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: target)], timeout: 10)
    }

    /// Keeps a picture of the whole screen with the test's results, whatever the outcome.
    private func attachScreenshot(named name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
