import XCTest
@testable import WaitItOutUX

/// Traffic Radar contract, sections 4.5 and 4.6: the range presets, the arc table row by row,
/// the automatic range with its 5 mph hysteresis on a speed band that is remembered apart from
/// the range, the zone and short-route rules, and when the driver may change the range. The
/// automatic cases are the ones the React Native suite runs against `automaticRadarRange`.
final class RadarRangeTests: XCTestCase {
    /// The last pick of a drive in the given speed band, with that band's own range.
    private func pick(band: Int) -> RadarAutoRange {
        RadarAutoRange(rangeMiles: RadarRange.speedBands[band].miles, band: band)
    }

    /// The automatic range on a long, clear road. `band` is the speed band of the last pick.
    private func speedOnly(_ speed: Double?, band: Int? = nil) -> Double {
        RadarRange.automatic(speedMph: speed, remainingMiles: 100, nextZoneAheadMiles: nil, current: band.map(pick(band:))).rangeMiles
    }

    // MARK: Presets and arcs

    func testThePresets() {
        XCTAssertEqual(RadarRange.presets, [1, 3, 5, 10, 15, 25])
        XCTAssertEqual(RadarRange.defaultMiles, 5)
        XCTAssertEqual(RadarRange.maximumMiles, 25)
        XCTAssertEqual(RadarRange.nearestPreset(to: 5), 5)
        XCTAssertEqual(RadarRange.nearestPreset(to: 7), 5)
        XCTAssertEqual(RadarRange.nearestPreset(to: 8), 10)
        XCTAssertEqual(RadarRange.nearestPreset(to: 2), 1, "Of two equally close, the smaller")
        XCTAssertEqual(RadarRange.nearestPreset(to: 0), 1)
        XCTAssertEqual(RadarRange.nearestPreset(to: 400), 25)
        XCTAssertEqual(RadarRange.nearestPreset(to: .nan), 5)
        XCTAssertEqual(RadarRange.smallestPreset(covering: 0), 1)
        XCTAssertEqual(RadarRange.smallestPreset(covering: 1), 1)
        XCTAssertEqual(RadarRange.smallestPreset(covering: 1.01), 3)
        XCTAssertEqual(RadarRange.smallestPreset(covering: 8.4), 10)
        XCTAssertEqual(RadarRange.smallestPreset(covering: 18.2), 25)
        XCTAssertEqual(RadarRange.smallestPreset(covering: 26), 25, "Nothing reaches further than the largest preset")
    }

    func testEveryRowOfTheArcTable() {
        XCTAssertEqual(RadarRange.arcs(forRange: 1), [0.25, 0.5, 0.75, 1])
        XCTAssertEqual(RadarRange.arcs(forRange: 3), [1, 2, 3])
        XCTAssertEqual(RadarRange.arcs(forRange: 5), [1, 2, 3, 4, 5])
        XCTAssertEqual(RadarRange.arcs(forRange: 10), [2, 4, 6, 8, 10])
        XCTAssertEqual(RadarRange.arcs(forRange: 15), [3, 6, 9, 12, 15])
        XCTAssertEqual(RadarRange.arcs(forRange: 25), [5, 10, 15, 20, 25])
        for preset in RadarRange.presets {
            XCTAssertEqual(RadarRange.arcs(forRange: preset).last, preset, "The outermost arc is the range itself")
        }
        XCTAssertEqual(RadarRange.arcs(forRange: 12), [2, 4, 6, 8, 10], "A range between presets gets the nearest preset's arcs")
    }

    // MARK: Automatic, rule 1: speed

    func testTheSpeedTable() {
        XCTAssertEqual(speedOnly(nil), 5, "Unknown speed")
        XCTAssertEqual(speedOnly(0), 5)
        XCTAssertEqual(speedOnly(4.9), 5)
        XCTAssertEqual(speedOnly(5), 3)
        XCTAssertEqual(speedOnly(24.9), 3)
        XCTAssertEqual(speedOnly(25), 5)
        XCTAssertEqual(speedOnly(44.9), 5)
        XCTAssertEqual(speedOnly(45), 10)
        XCTAssertEqual(speedOnly(59.9), 10)
        XCTAssertEqual(speedOnly(60), 15)
        XCTAssertEqual(speedOnly(80), 15)
    }

    func testAnUnusableSpeedIsUnknown() {
        XCTAssertEqual(speedOnly(-1), 5, "A location source reports an invalid speed as negative")
        XCTAssertEqual(speedOnly(.nan), 5)
        XCTAssertEqual(speedOnly(.infinity), 5)
        XCTAssertEqual(speedOnly(nil, band: 4), 5, "No hysteresis without a speed")
        XCTAssertEqual(speedOnly(-1, band: 1), 5)
        let unknown = RadarRange.automatic(speedMph: nil, remainingMiles: 100, nextZoneAheadMiles: nil, current: pick(band: 4))
        XCTAssertEqual(unknown, RadarAutoRange(rangeMiles: 5, band: 0), "An unknown speed is the slowest band")
    }

    func testEveryPickNamesItsSpeedBand() {
        func band(_ speed: Double?) -> Int {
            RadarRange.automatic(speedMph: speed, remainingMiles: 100, nextZoneAheadMiles: nil, current: nil).band
        }
        XCTAssertEqual(RadarRange.speedBands.count, 5)
        XCTAssertEqual(band(0), 0)
        XCTAssertEqual(band(4.9), 0)
        XCTAssertEqual(band(5), 1)
        XCTAssertEqual(band(25), 2)
        XCTAssertEqual(band(45), 3)
        XCTAssertEqual(band(60), 4)
        XCTAssertEqual(band(500), 4)
    }

    func testABandIsLeftOnlyFiveMphPastItsEdge() {
        // From the 5 to 25 band, which gives 3.
        XCTAssertEqual(speedOnly(25, band: 1), 3)
        XCTAssertEqual(speedOnly(27, band: 1), 3)
        XCTAssertEqual(speedOnly(29.9, band: 1), 3)
        XCTAssertEqual(speedOnly(30, band: 1), 5, "Exactly 5 past the edge leaves the band")
        XCTAssertEqual(speedOnly(4, band: 1), 3)
        XCTAssertEqual(speedOnly(0.5, band: 1), 3)
        XCTAssertEqual(speedOnly(0, band: 1), 5, "A standstill is 5 below the band's lower edge")

        // From the 25 to 45 band, which gives 5.
        XCTAssertEqual(speedOnly(22, band: 2), 5)
        XCTAssertEqual(speedOnly(20.1, band: 2), 5)
        XCTAssertEqual(speedOnly(20, band: 2), 3)
        XCTAssertEqual(speedOnly(49.9, band: 2), 5)
        XCTAssertEqual(speedOnly(50, band: 2), 10)

        // From the standstill band, which also gives 5.
        XCTAssertEqual(speedOnly(7, band: 0), 5)
        XCTAssertEqual(speedOnly(9.9, band: 0), 5)
        XCTAssertEqual(speedOnly(10, band: 0), 3)
        XCTAssertEqual(speedOnly(15, band: 0), 3)

        // From the 45 to 60 band, which gives 10.
        XCTAssertEqual(speedOnly(62, band: 3), 10)
        XCTAssertEqual(speedOnly(64.9, band: 3), 10)
        XCTAssertEqual(speedOnly(65, band: 3), 15)
        XCTAssertEqual(speedOnly(41, band: 3), 10)
        XCTAssertEqual(speedOnly(40, band: 3), 5)

        // From the top band, which gives 15.
        XCTAssertEqual(speedOnly(56, band: 4), 15)
        XCTAssertEqual(speedOnly(55, band: 4), 10)
        XCTAssertEqual(speedOnly(90, band: 4), 15)
    }

    func testADriveLeavesEachBandOnlyFiveMphPastItsEdge() {
        // The React Native suite's drive, pick handed back to pick.
        var current: RadarAutoRange?
        func drive(_ speed: Double?) -> Double {
            let next = RadarRange.automatic(speedMph: speed, remainingMiles: 100, nextZoneAheadMiles: nil, current: current)
            current = next
            return next.rangeMiles
        }
        XCTAssertEqual(drive(20), 3)
        XCTAssertEqual(drive(27), 3)
        XCTAssertEqual(drive(29.9), 3)
        XCTAssertEqual(drive(30), 5)
        XCTAssertEqual(drive(22), 5)
        XCTAssertEqual(drive(20.1), 5)
        XCTAssertEqual(drive(20), 3)
        // Up through the faster bands, and back down.
        XCTAssertEqual(drive(35), 5)
        XCTAssertEqual(drive(49), 5)
        XCTAssertEqual(drive(50), 10)
        XCTAssertEqual(drive(64.9), 10)
        XCTAssertEqual(drive(65), 15)
        XCTAssertEqual(drive(56), 15)
        XCTAssertEqual(drive(55), 10)
        // A jump lands in the band the speed is plainly in.
        XCTAssertEqual(drive(10), 3)
        XCTAssertEqual(drive(70), 15)
    }

    func testTheRangeDoesNotFlipAtABandsEdge() {
        // A speed wandering around 45 mph, starting below it.
        var current: RadarAutoRange?
        var seen: [Double] = []
        for speed in [43.0, 46, 44, 47, 44.5, 49, 45.5, 51, 46, 44, 41, 39.5, 44, 46] {
            let next = RadarRange.automatic(speedMph: speed, remainingMiles: 100, nextZoneAheadMiles: nil, current: current)
            seen.append(next.rangeMiles)
            current = next
        }
        XCTAssertEqual(seen, [5, 5, 5, 5, 5, 5, 5, 10, 10, 10, 10, 5, 5, 5])
    }

    func testItGoesBackToFiveMilesWhenTheVehicleStops() {
        let moving = RadarRange.automatic(speedMph: 15, remainingMiles: 100, nextZoneAheadMiles: nil, current: nil)
        XCTAssertEqual(moving, RadarAutoRange(rangeMiles: 3, band: 1))
        func next(_ speed: Double?) -> Double {
            RadarRange.automatic(speedMph: speed, remainingMiles: 100, nextZoneAheadMiles: nil, current: moving).rangeMiles
        }
        XCTAssertEqual(next(2), 3)
        XCTAssertEqual(next(0), 5)
        XCTAssertEqual(next(nil), 5)
    }

    func testTwoBandsGiveFiveMilesAndEachIsHeldOnItsOwn() {
        let stopped = RadarRange.automatic(speedMph: 0, remainingMiles: 100, nextZoneAheadMiles: nil, current: nil)
        XCTAssertEqual(stopped, RadarAutoRange(rangeMiles: 5, band: 0))
        let creeping = RadarRange.automatic(speedMph: 9.9, remainingMiles: 100, nextZoneAheadMiles: nil, current: stopped)
        XCTAssertEqual(creeping, RadarAutoRange(rangeMiles: 5, band: 0), "The slowest band holds until 10 mph")
        XCTAssertEqual(
            RadarRange.automatic(speedMph: 10, remainingMiles: 100, nextZoneAheadMiles: nil, current: creeping),
            RadarAutoRange(rangeMiles: 3, band: 1)
        )
        // 30 mph gives 5 miles too, from another band: it holds down to 20 mph.
        let cruising = RadarRange.automatic(speedMph: 30, remainingMiles: 100, nextZoneAheadMiles: nil, current: nil)
        XCTAssertEqual(cruising, RadarAutoRange(rangeMiles: 5, band: 2))
        XCTAssertEqual(RadarRange.automatic(speedMph: 21, remainingMiles: 100, nextZoneAheadMiles: nil, current: cruising).rangeMiles, 5)
        XCTAssertEqual(
            RadarRange.automatic(speedMph: 21, remainingMiles: 100, nextZoneAheadMiles: nil, current: stopped).rangeMiles,
            3,
            "The same range from the standstill band is not held at 21 mph"
        )
    }

    func testTheBandIsRememberedWhenAZoneOrAShortRouteChangedTheRange() {
        // 47 mph in the 25 to 45 band's margin; a zone 18 miles ahead widens the range to 25.
        let widened = RadarRange.automatic(speedMph: 47, remainingMiles: 100, nextZoneAheadMiles: 18, current: pick(band: 2))
        XCTAssertEqual(widened, RadarAutoRange(rangeMiles: 25, band: 2), "The range is the zone's; the band is still the speed's")
        // The zone is passed: the held band still decides, although no band gives 25 miles.
        let after = RadarRange.automatic(speedMph: 47, remainingMiles: 100, nextZoneAheadMiles: nil, current: widened)
        XCTAssertEqual(after, RadarAutoRange(rangeMiles: 5, band: 2))

        // The short-route cap narrows the range and keeps the band.
        let capped = RadarRange.automatic(speedMph: 70, remainingMiles: 0.4, nextZoneAheadMiles: nil, current: nil)
        XCTAssertEqual(capped, RadarAutoRange(rangeMiles: 1, band: 4))
        let slower = RadarRange.automatic(speedMph: 57, remainingMiles: 100, nextZoneAheadMiles: nil, current: capped)
        XCTAssertEqual(slower, RadarAutoRange(rangeMiles: 15, band: 4), "57 mph is within 5 mph of the top band, which is held")
    }

    func testABandThatIsNoBandIsIgnored() {
        for band in [-1, 5, 99] {
            let odd = RadarAutoRange(rangeMiles: 10, band: band)
            XCTAssertEqual(
                RadarRange.automatic(speedMph: 30, remainingMiles: 100, nextZoneAheadMiles: nil, current: odd),
                RadarAutoRange(rangeMiles: 5, band: 2),
                "band \(band)"
            )
        }
    }

    // MARK: Automatic, rule 2: the nearest zone ahead

    func testAZoneBeyondTheSpeedRangeWidensItToTheSmallestPresetThatReaches() {
        func automatic(zone: Double?) -> Double {
            RadarRange.automatic(speedMph: 30, remainingMiles: 100, nextZoneAheadMiles: zone, current: nil).rangeMiles
        }
        XCTAssertEqual(automatic(zone: nil), 5)
        XCTAssertEqual(automatic(zone: 4), 5, "Already in range")
        XCTAssertEqual(automatic(zone: 5), 5)
        XCTAssertEqual(automatic(zone: 5.4), 10)
        XCTAssertEqual(automatic(zone: 8.4), 10)
        XCTAssertEqual(automatic(zone: 10), 10)
        XCTAssertEqual(automatic(zone: 10.1), 15)
        XCTAssertEqual(automatic(zone: 15.2), 25)
        XCTAssertEqual(automatic(zone: 18.2), 25)
        XCTAssertEqual(automatic(zone: 25), 25)
        XCTAssertEqual(automatic(zone: 25.1), 5, "A zone further than 25 miles does not widen the range")
        XCTAssertEqual(automatic(zone: .nan), 5)
        XCTAssertEqual(
            RadarRange.automatic(speedMph: 70, remainingMiles: 100, nextZoneAheadMiles: 8.4, current: nil).rangeMiles,
            15,
            "A zone inside the speed range never narrows it"
        )
        XCTAssertEqual(RadarRange.automatic(speedMph: 10, remainingMiles: 100, nextZoneAheadMiles: 4, current: nil).rangeMiles, 5, "3 from speed, widened to reach 4 miles")
    }

    // MARK: Automatic, rule 3: the miles left

    func testTheRangeNeverExceedsTheSmallestPresetCoveringTheMilesLeft() {
        func automatic(remaining: Double, zone: Double? = nil, speed: Double = 70) -> Double {
            RadarRange.automatic(speedMph: speed, remainingMiles: remaining, nextZoneAheadMiles: zone, current: nil).rangeMiles
        }
        XCTAssertEqual(automatic(remaining: 100), 15)
        XCTAssertEqual(automatic(remaining: .infinity), 15, "No route to cap by")
        XCTAssertEqual(automatic(remaining: 30), 15)
        XCTAssertEqual(automatic(remaining: 12), 15, "15 is the smallest preset that covers 12 miles")
        XCTAssertEqual(automatic(remaining: 10), 10)
        XCTAssertEqual(automatic(remaining: 7), 10)
        XCTAssertEqual(automatic(remaining: 2.5), 3)
        XCTAssertEqual(automatic(remaining: 1), 1)
        XCTAssertEqual(automatic(remaining: 0.4), 1)
        XCTAssertEqual(automatic(remaining: 0), 1)
        XCTAssertEqual(automatic(remaining: -3), 1)
        XCTAssertEqual(automatic(remaining: .nan), 1)
        XCTAssertEqual(automatic(remaining: 2.5, speed: 10), 3)
        XCTAssertEqual(automatic(remaining: 0.4, speed: 10), 1)
        XCTAssertEqual(automatic(remaining: 4, zone: 3.5, speed: 10), 5, "Widened to the zone, and 5 covers the 4 miles left")
        XCTAssertEqual(automatic(remaining: 9, zone: 8.4, speed: 30), 10)
    }

    func testTheScenarioDriveAtSixtyMilesAnHour() {
        // The contract's 26 mile route with zones at 8.4 and 18.2, driven at 60 mph.
        func automatic(at progress: Double, zoneAt: Double?) -> Double {
            RadarRange.automatic(speedMph: 60, remainingMiles: 26 - progress, nextZoneAheadMiles: zoneAt.map { $0 - progress }, current: pick(band: 4)).rangeMiles
        }
        XCTAssertEqual(automatic(at: 0, zoneAt: 8.4), 15)
        XCTAssertEqual(automatic(at: 2, zoneAt: 18.2), 25, "16.2 miles ahead: the smallest preset that reaches it, and 25 covers the 24 miles left")
        XCTAssertEqual(automatic(at: 12, zoneAt: 18.2), 15)
        XCTAssertEqual(automatic(at: 21, zoneAt: nil), 5, "5 miles left")
        XCTAssertEqual(automatic(at: 25.5, zoneAt: nil), 1)
    }

    // MARK: Resolving a preference

    func testAFixedPreferenceIsUsedAsItIsAndAutomaticFollowsTheRules() {
        func resolve(_ preference: RadarRangePreference) -> Double {
            RadarRange.resolve(preference: preference, speedMph: 70, remainingMiles: 2, nextZoneAheadMiles: 20, current: nil)
        }
        XCTAssertEqual(resolve(.fixed(25)), 25, "A chosen preset is not capped or widened")
        XCTAssertEqual(resolve(.fixed(1)), 1)
        XCTAssertEqual(resolve(.fixed(7)), 5, "Kept to the nearest preset")
        XCTAssertEqual(resolve(.automatic), 3)
    }

    // MARK: Changing the range

    func testTheRangeCanBeChangedOnlyWhileStopped() {
        XCTAssertTrue(RadarRange.canChange(speedMph: nil), "No speed yet")
        XCTAssertTrue(RadarRange.canChange(speedMph: 0))
        XCTAssertTrue(RadarRange.canChange(speedMph: 2.9))
        XCTAssertFalse(RadarRange.canChange(speedMph: 3))
        XCTAssertFalse(RadarRange.canChange(speedMph: 60))
        XCTAssertTrue(RadarRange.canChange(speedMph: -1), "An invalid speed is no speed")
        XCTAssertTrue(RadarRange.canChange(speedMph: .nan))
        XCTAssertEqual(RadarRange.stoppedBelowMph, 3)
        XCTAssertEqual(RadarRange.hysteresisMph, 5)
    }

    /// The lock is remembered through a loss of speed: locked until a speed under 3 mph is
    /// known. A new session starts from "not moving".
    func testTheLockIsRememberedWhileNoSpeedIsKnown() {
        XCTAssertFalse(RadarRange.isMoving(speedMph: nil, wasMoving: false), "No speed yet")
        XCTAssertTrue(RadarRange.isMoving(speedMph: 3, wasMoving: false))
        XCTAssertTrue(RadarRange.isMoving(speedMph: nil, wasMoving: true), "The speed was lost while moving")
        XCTAssertTrue(RadarRange.isMoving(speedMph: -1, wasMoving: true), "An invalid speed says nothing")
        XCTAssertTrue(RadarRange.isMoving(speedMph: .nan, wasMoving: true))
        XCTAssertTrue(RadarRange.isMoving(speedMph: .infinity, wasMoving: true))
        XCTAssertFalse(RadarRange.isMoving(speedMph: 2.9, wasMoving: true), "A known speed under 3 mph")
        XCTAssertFalse(RadarRange.isMoving(speedMph: 0, wasMoving: true))

        XCTAssertFalse(RadarRange.canChange(speedMph: nil, wasMoving: true))
        XCTAssertTrue(RadarRange.canChange(speedMph: nil, wasMoving: false))
        XCTAssertTrue(RadarRange.canChange(speedMph: 2.9, wasMoving: true))
        XCTAssertFalse(RadarRange.canChange(speedMph: 3, wasMoving: false))

        // A drive: moving, the speed is lost, it comes back slow, it is lost again.
        var wasMoving = false
        var locked: [Bool] = []
        for speed in [nil, 30, nil, nil, 2, nil, 12, nil] as [Double?] {
            wasMoving = RadarRange.isMoving(speedMph: speed, wasMoving: wasMoving)
            locked.append(wasMoving)
        }
        XCTAssertEqual(locked, [false, true, true, true, false, false, true, true])
    }
}

/// Traffic Radar contract, section 4.6: the range preference, Automatic or one preset, and its
/// compact stored form.
final class RadarRangePreferenceTests: XCTestCase {
    func testTheStoredSpellings() {
        XCTAssertEqual(RadarRangePreference.automatic.rawValue, "auto")
        XCTAssertEqual(RadarRange.presets.map { RadarRangePreference.fixed($0).rawValue }, ["1", "3", "5", "10", "15", "25"])
        XCTAssertEqual(RadarRangePreference(rawValue: "auto"), .automatic)
        XCTAssertEqual(RadarRangePreference(rawValue: "5"), .fixed(5))
        XCTAssertEqual(RadarRangePreference(rawValue: "25"), .fixed(25))
        for option in RadarRangePreference.allOptions {
            XCTAssertEqual(RadarRangePreference(rawValue: option.rawValue), option, option.rawValue)
        }
    }

    func testOnlyAutomaticAndThePresetsAreRead() {
        for stored in ["", "Auto", "automatic", "7", "0", "-5", "5.0", "5 ", "five", "100"] {
            XCTAssertNil(RadarRangePreference(rawValue: stored), stored)
        }
    }

    func testTheOptionsAreAutomaticThenThePresets() {
        XCTAssertEqual(RadarRangePreference.allOptions, [.automatic, .fixed(1), .fixed(3), .fixed(5), .fixed(10), .fixed(15), .fixed(25)])
        XCTAssertTrue(RadarRangePreference.automatic.isAutomatic)
        XCTAssertNil(RadarRangePreference.automatic.fixedMiles)
        XCTAssertFalse(RadarRangePreference.fixed(10).isAutomatic)
        XCTAssertEqual(RadarRangePreference.fixed(10).fixedMiles, 10)
    }

    func testAFixedRangeIsKeptToAPreset() {
        XCTAssertEqual(RadarRangePreference.fixed(7).fixedMiles, 5)
        XCTAssertEqual(RadarRangePreference.fixed(7).rawValue, "5")
        XCTAssertEqual(RadarRangePreference.fixed(1_000).fixedMiles, 25)
        XCTAssertEqual(RadarRangePreference.fixed(.nan).fixedMiles, 5)
        XCTAssertEqual(RadarRangePreference.preset(nearest: 7), .fixed(5))
        XCTAssertEqual(RadarRangePreference.preset(nearest: 14), .fixed(15))
    }

    func testItIsStoredAsOneShortString() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let stored = try encoder.encode(["a": RadarRangePreference.automatic, "b": .fixed(5), "c": .fixed(25)])
        XCTAssertEqual(String(decoding: stored, as: UTF8.self), #"{"a":"auto","b":"5","c":"25"}"#)

        let decoded = try JSONDecoder().decode([RadarRangePreference].self, from: Data(#"["auto","1","15"]"#.utf8))
        XCTAssertEqual(decoded, [.automatic, .fixed(1), .fixed(15)])
        for option in RadarRangePreference.allOptions {
            let data = try JSONEncoder().encode([option])
            XCTAssertEqual(try JSONDecoder().decode([RadarRangePreference].self, from: data), [option])
        }
    }

    func testAnUnknownStoredValueIsAnErrorForTheReaderToDefault() {
        XCTAssertThrowsError(try JSONDecoder().decode([RadarRangePreference].self, from: Data(#"["7"]"#.utf8)))
        XCTAssertThrowsError(try JSONDecoder().decode([RadarRangePreference].self, from: Data("[5]".utf8)), "A number is not the stored form")
        let tolerant = (try? JSONDecoder().decode([RadarRangePreference].self, from: Data(#"["later"]"#.utf8)))?.first ?? .automatic
        XCTAssertEqual(tolerant, .automatic)
    }
}
