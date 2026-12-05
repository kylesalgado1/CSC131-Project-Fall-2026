import XCTest
@testable import WaitItOutUX

/// The Traffic Radar's two stored settings: the range (Automatic by default) and voice alerts
/// (off by default). Each is written only when it differs from its default, so a settings file
/// that never used the radar keeps exactly the keys it always had, and anything unreadable
/// falls back to the default instead of failing the load.
@MainActor
final class RadarPreferencesTests: XCTestCase {
    private func payload(_ preferences: UserPreferences) throws -> [String: Any] {
        let data = try JSONEncoder().encode(preferences)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func decoded(changing change: (inout [String: Any]) -> Void) throws -> UserPreferences {
        var object = try payload(UserPreferences(appearance: .dark, leaveHomeRemindersEnabled: true))
        change(&object)
        return try JSONDecoder().decode(UserPreferences.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func testTheDefaultsAreAutomaticAndSilent() {
        XCTAssertEqual(UserPreferences.default.radarRangePreference, .automatic)
        XCTAssertFalse(UserPreferences.default.radarVoiceAlerts)
    }

    func testDefaultsWriteNoRadarKeys() throws {
        let keys = Set(try payload(.default).keys)
        XCTAssertEqual(
            keys,
            ["appearance", "testCommuteDuration", "testCommuteScenario", "places", "leaveHomeRemindersEnabled", "simulatesReminderFailure"],
            "A settings file that never used the radar keeps the keys it always had"
        )
        let explicit = try payload(UserPreferences(radarRangePreference: .automatic, radarVoiceAlerts: false))
        XCTAssertNil(explicit["radarRangePreference"])
        XCTAssertNil(explicit["radarVoiceAlerts"])
    }

    func testNonDefaultsAreWrittenAndReadBack() throws {
        for miles in RadarRange.presets {
            let preferences = UserPreferences(appearance: .dark, radarRangePreference: .fixed(miles), radarVoiceAlerts: true)
            let object = try payload(preferences)
            XCTAssertEqual(object["radarRangePreference"] as? String, String(Int(miles)))
            XCTAssertEqual(object["radarVoiceAlerts"] as? Bool, true)
            let back = try JSONDecoder().decode(UserPreferences.self, from: JSONEncoder().encode(preferences))
            XCTAssertEqual(back, preferences)
        }
    }

    func testEachSettingIsWrittenOnItsOwn() throws {
        let rangeOnly = try payload(UserPreferences(radarRangePreference: .fixed(10)))
        XCTAssertEqual(rangeOnly["radarRangePreference"] as? String, "10")
        XCTAssertNil(rangeOnly["radarVoiceAlerts"])
        let voiceOnly = try payload(UserPreferences(radarVoiceAlerts: true))
        XCTAssertNil(voiceOnly["radarRangePreference"])
        XCTAssertEqual(voiceOnly["radarVoiceAlerts"] as? Bool, true)
    }

    func testARangeThatIsNoPresetIsStoredAsTheNearestOne() throws {
        let object = try payload(UserPreferences(radarRangePreference: .fixed(7)))
        XCTAssertEqual(object["radarRangePreference"] as? String, "5")
    }

    func testUnreadableRadarSettingsFallBackWithoutCostingTheRest() throws {
        let badRanges: [Any] = ["7", "automatic", "", "5.0", 5, true, ["auto"]]
        for garbage in badRanges {
            let preferences = try decoded { $0["radarRangePreference"] = garbage }
            XCTAssertEqual(preferences.radarRangePreference, .automatic, "\(garbage)")
            XCTAssertEqual(preferences.appearance, .dark, "The other settings are kept")
            XCTAssertTrue(preferences.leaveHomeRemindersEnabled)
        }
        let badSwitches: [Any] = ["yes", 1.5, ["on"]]
        for garbage in badSwitches {
            let preferences = try decoded { $0["radarVoiceAlerts"] = garbage }
            XCTAssertFalse(preferences.radarVoiceAlerts, "\(garbage)")
            XCTAssertEqual(preferences.appearance, .dark)
        }
        let stored = try decoded {
            $0["radarRangePreference"] = "auto"
            $0["radarVoiceAlerts"] = true
        }
        XCTAssertEqual(stored.radarRangePreference, .automatic)
        XCTAssertTrue(stored.radarVoiceAlerts)
    }

    func testTheModelLoadsAndSavesBothSettings() async throws {
        let clock = ManualWallClock(TestFixtures.date(2026, 10, 26, 7, 0))
        let store = RecordingPreferencesStore(initial: UserPreferences(radarRangePreference: .fixed(3), radarVoiceAlerts: true))
        let model = RadarModelFixtures.makeDemoModel(clock: clock, store: store)
        XCTAssertEqual(model.radarRangePreference, .automatic, "Before the load the defaults apply")
        XCTAssertFalse(model.radarVoiceAlerts)
        await model.loadPreferences()
        XCTAssertEqual(model.radarRangePreference, .fixed(3))
        XCTAssertTrue(model.radarVoiceAlerts)

        // Both can be set while the radar is closed, as a settings screen would.
        XCTAssertTrue(model.canChangeRadarRange)
        model.setRadarRangePreference(.fixed(25))
        await model.flushPendingSaves()
        model.setRadarVoiceAlerts(false)
        await model.flushPendingSaves()
        var saved = await store.saved
        XCTAssertEqual(saved.last?.radarRangePreference, .fixed(25))
        XCTAssertEqual(saved.last?.radarVoiceAlerts, false)
        XCTAssertNil(model.radarPresentation, "Changing a setting does not open the radar")

        // Setting the value it already has writes nothing.
        let writes = saved.count
        model.setRadarRangePreference(.fixed(25))
        model.setRadarVoiceAlerts(false)
        await model.flushPendingSaves()
        saved = await store.saved
        XCTAssertEqual(saved.count, writes)

        model.openRadar()
        XCTAssertEqual(model.radarPresentation?.rangeMiles, 25)
        XCTAssertEqual(model.radarPresentation?.voiceAlertsEnabled, false)
    }
}
