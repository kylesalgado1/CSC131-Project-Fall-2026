import Foundation
import TomTomKit
import XCTest
@testable import WaitItOutCore

final class PersistenceTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("WaitItOutCoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func write(_ text: String, to name: String) throws {
        try Data(text.utf8).write(to: folder.appendingPathComponent(name))
    }

    func testActivitiesAndPreferencesRoundTrip() async throws {
        let store = FileScheduleStore(folder: folder)
        var series = Fixtures.weekly(firstDate: Fixtures.date(2026, 11, 2), days: [2, 4], start: Fixtures.time(9, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(8, 15))
        series.skippedDates = [Fixtures.date(2026, 11, 4)]
        let library = try XCTUnwrap(Fixtures.elsewhere)
        let single = Activity(
            title: "Moved", date: Fixtures.date(2026, 11, 5), startTime: Fixtures.time(22, 0), endTime: Fixtures.time(1, 0),
            arrivalTime: Fixtures.time(21, 40), timeZoneIdentifier: "America/Denver", destination: .place(library),
            detachedFrom: SeriesLink(seriesID: series.id, originalDate: Fixtures.date(2026, 11, 4))
        )
        var preferences = Preferences()
        preferences.calendarMode = .week
        preferences.appearance = .dark
        preferences.leaveHomeRemindersEnabled = true

        try await store.saveActivities([series, single])
        try await store.savePreferences(preferences)

        let loaded = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertEqual(loaded.activities, [series, single])
        XCTAssertEqual(loaded.preferences, preferences)
        XCTAssertNil(loaded.activitiesProblem)
        XCTAssertTrue(loaded.notes.isEmpty)

        let text = try String(contentsOf: folder.appendingPathComponent("activities.json"), encoding: .utf8)
        XCTAssertTrue(text.contains("\"schemaVersion\" : 2"))
        XCTAssertTrue(text.contains("tt-library"), "A TomTom destination keeps its id, name, and coordinates")
        XCTAssertFalse(text.contains("leaveHome"), "Departures are never stored on an activity")
    }

    func testFormatOneActivitiesAreConvertedWithoutChangingTheirTimes() async throws {
        // The earlier prototype's file, as documented in CSC131UX docs/TEAM_INTEGRATION.md.
        try write("""
        {
          "kind" : "activities",
          "payload" : [
            {
              "destination" : { "coordinate" : { "latitude" : 38.561, "longitude" : -121.4237 }, "id" : "demo-campus", "name" : "Sample campus" },
              "end" : 815334600,
              "id" : "5A170002-0000-4000-8000-0000000000A1",
              "idealArrival" : 815328900,
              "repeatWeekdays" : [ 2, 4, 6 ],
              "source" : "sample",
              "start" : 815331600,
              "timeZoneIdentifier" : "America/Los_Angeles",
              "title" : "Sample morning class"
            },
            {
              "destination" : { "coordinate" : { "latitude" : 38.58, "longitude" : -121.49 }, "id" : "gym", "name" : "Gym" },
              "end" : 815360400,
              "id" : "5A170002-0000-4000-8000-0000000000A2",
              "idealArrival" : 815355900,
              "source" : "user",
              "start" : 815356800,
              "timeZoneIdentifier" : "America/Los_Angeles",
              "title" : "Swim"
            }
          ],
          "schemaVersion" : 1
        }
        """, to: "activities.json")
        let loaded = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertNil(loaded.activitiesProblem)
        XCTAssertEqual(loaded.activities.count, 2)
        let sample = try XCTUnwrap(loaded.activities.first)
        XCTAssertEqual(sample.date, Fixtures.date(2026, 11, 2))
        XCTAssertEqual(sample.startTime, Fixtures.time(9, 0))
        XCTAssertEqual(sample.endTime, Fixtures.time(9, 50))
        XCTAssertEqual(sample.arrivalTime, Fixtures.time(8, 15))
        XCTAssertEqual(sample.repeatWeekdays, [2, 4, 6])
        XCTAssertEqual(sample.destination, .campus)
        XCTAssertTrue(sample.isSample)
        let swim = loaded.activities[1]
        XCTAssertEqual(swim.startTime, Fixtures.time(16, 0))
        XCTAssertEqual(swim.endTime, Fixtures.time(17, 0))
        XCTAssertEqual(swim.arrivalTime, Fixtures.time(15, 45))
        guard case .place(let gym) = swim.destination else { return XCTFail("Expected a stored place") }
        XCTAssertEqual(gym.name, "Gym")
        XCTAssertTrue(loaded.notes.first?.contains("Converted 2 saved activities") ?? false)
    }

    func testFormatOnePreferencesKeepUnrelatedSettingsAndRetireTheTestProvider() async throws {
        try write("""
        {
          "kind" : "preferences",
          "payload" : {
            "appearance" : "dark",
            "leaveHomeRemindersEnabled" : true,
            "places" : {
              "campus" : { "coordinate" : { "latitude" : 38.56, "longitude" : -121.42 }, "name" : "My campus" },
              "home" : { "coordinate" : { "latitude" : 999, "longitude" : -121.37 }, "name" : "Broken home" }
            },
            "simulatesReminderFailure" : false,
            "testCommuteDuration" : 2700,
            "testCommuteScenario" : "slow"
          },
          "schemaVersion" : 1
        }
        """, to: "preferences.json")
        let loaded = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertNil(loaded.preferencesProblem)
        XCTAssertEqual(loaded.preferences.appearance, .dark)
        XCTAssertTrue(loaded.preferences.leaveHomeRemindersEnabled)
        XCTAssertEqual(loaded.preferences.campus.name, "My campus")
        XCTAssertEqual(loaded.preferences.home, .sampleHome, "An unusable place falls back on its own")
        XCTAssertEqual(loaded.preferences.retiredTestCommute, RetiredTestCommute(minutes: 45, scenario: "slow"))
        XCTAssertEqual(loaded.preferences.calendarMode, .day)
    }

    @MainActor
    func testRetiredTestCommuteIsNeverShownAsATomTomEstimate() async throws {
        var preferences = Preferences()
        preferences.retiredTestCommute = RetiredTestCommute(minutes: 60, scenario: "normal")
        var snapshot = StoredSnapshot()
        snapshot.preferences = preferences
        snapshot.activities = [Fixtures.oneTime(on: Fixtures.date(2026, 11, 4), start: Fixtures.time(9, 0), end: Fixtures.time(10, 0), arrival: Fixtures.time(8, 15))]
        let model = await makeModel(clock: TestClock(Fixtures.monday7AM), store: InMemoryScheduleStore(snapshot: snapshot), routes: ControlledRoutes(), key: nil)
        let occurrence = try XCTUnwrap(model.nextTrip)
        XCTAssertEqual(model.departureState(for: occurrence), .unavailable(.missingKey))
        XCTAssertNotNil(model.preferences.retiredTestCommute)
    }

    /// TomTom's terms do not allow keeping its answers beyond their cache headers, so estimates
    /// stay in memory: after one arrives, the folder still holds only the two settings files.
    @MainActor
    func testTomTomAnswersAreNeverWrittenToDisk() async throws {
        let store = FileScheduleStore(folder: folder)
        let activity = Fixtures.oneTime(on: Fixtures.date(2026, 11, 4), start: Fixtures.time(9, 0), end: Fixtures.time(10, 0), arrival: Fixtures.time(8, 15))
        try await store.saveActivities([activity])
        let model = WaitItOutModel(dependencies: .init(
            now: { Fixtures.monday7AM },
            store: store,
            routes: FixedRoutes(.success(Fixtures.estimate(minutes: 25))),
            places: StubPlaces(),
            keyStore: InMemoryAPIKeyStore(key: testAPIKey),
            draftEstimateDelay: .zero
        ))
        await model.load()
        let occurrence = try XCTUnwrap(model.nextTrip)
        await expectEventually { model.departureState(for: occurrence).departure != nil }
        model.setCalendarMode(.week)
        await model.flushPendingWrites()

        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(names, ["activities.json", "preferences.json"])
        for name in names {
            let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            XCTAssertFalse(text.contains("travelTime"), name)
            XCTAssertFalse(text.contains(testAPIKey), "The key never reaches the saved files")
        }
    }

    func testUnreadableFilesAreProtectedUntilSetAside() async throws {
        try write("{ not json", to: "activities.json")
        try write(#"{"kind":"preferences","payload":{},"schemaVersion":9}"#, to: "preferences.json")
        let store = FileScheduleStore(folder: folder)
        let loaded = await store.load(now: Fixtures.monday7AM)
        XCTAssertEqual(loaded.activitiesProblem, .damaged)
        XCTAssertEqual(loaded.preferencesProblem, .newerVersion(9))

        do {
            try await store.saveActivities([])
            XCTFail("A damaged file must not be overwritten")
        } catch {
            XCTAssertEqual(error as? StorageError, .unreadableDataProtected)
        }
        let damaged = try String(contentsOf: folder.appendingPathComponent("activities.json"), encoding: .utf8)
        XCTAssertEqual(damaged, "{ not json")

        try await store.setAsideUnreadableFiles(now: Fixtures.monday7AM)
        try await store.saveActivities([])
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("activities.unreadable-") })
        XCTAssertTrue(names.contains { $0.hasPrefix("preferences.unreadable-") })
        XCTAssertTrue(names.contains("activities.json"))
    }

    func testReturnWindowIsRememberedAndAnUnofferedSizeFallsBackAlone() async throws {
        let store = FileScheduleStore(folder: folder)
        var preferences = Preferences()
        preferences.returnWindow = try XCTUnwrap(ReturnWindow(minutesBefore: 30, minutesAfter: 120))
        try await store.savePreferences(preferences)
        let saved = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertEqual(saved.preferences.returnWindow, ReturnWindow(minutesBefore: 30, minutesAfter: 120))

        try write("""
        {
          "kind" : "preferences",
          "payload" : {
            "appearance" : "dark",
            "calendarMode" : "week",
            "returnWindow" : { "minutesBefore" : 20, "minutesAfter" : 60 }
          },
          "schemaVersion" : 2
        }
        """, to: "preferences.json")
        let tampered = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertNil(tampered.preferencesProblem)
        XCTAssertEqual(tampered.preferences.returnWindow, .standard)
        XCTAssertEqual(tampered.preferences.appearance, .dark, "One bad value never costs the other settings")
        XCTAssertEqual(tampered.preferences.calendarMode, .week)

        try write(#"{"kind":"preferences","payload":{"appearance":"light"},"schemaVersion":2}"#, to: "preferences.json")
        let older = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertEqual(older.preferences.returnWindow, .standard, "Files from before the setting start with one hour either side")
    }

    func testTrafficRadiusIsRememberedAndAnUnofferedValueFallsBackAlone() async throws {
        XCTAssertEqual(Preferences().trafficRadius, .default, "The default is 15 miles")
        let store = FileScheduleStore(folder: folder)
        var preferences = Preferences()
        preferences.trafficRadius = .ten
        try await store.savePreferences(preferences)
        let saved = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertEqual(saved.preferences.trafficRadius, .ten)

        // Every offered radius round-trips, and the two values the earlier two-button picker saved still load.
        for radius in TrafficRadius.allowed {
            preferences.trafficRadius = radius
            try await store.savePreferences(preferences)
            let reloaded = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
            XCTAssertEqual(reloaded.preferences.trafficRadius, radius, radius.title)
        }
        for earlier in [10, 15] {
            try write(#"{"kind":"preferences","payload":{"trafficRadius":\#(earlier)},"schemaVersion":2}"#, to: "preferences.json")
            let loaded = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
            XCTAssertEqual(loaded.preferences.trafficRadius.miles, earlier)
        }

        for unusable in ["12", "7", "0", "-5", "55", "100", "\"15\"", "null", "[10]", "15.5"] {
            try write("""
            {
              "kind" : "preferences",
              "payload" : { "appearance" : "dark", "trafficRadius" : \(unusable), "calendarMode" : "week" },
              "schemaVersion" : 2
            }
            """, to: "preferences.json")
            let tampered = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
            XCTAssertNil(tampered.preferencesProblem, unusable)
            XCTAssertEqual(tampered.preferences.trafficRadius, .default, unusable)
            XCTAssertEqual(tampered.preferences.appearance, .dark, "One bad value never costs the other settings")
            XCTAssertEqual(tampered.preferences.calendarMode, .week)
        }

        try write(#"{"kind":"preferences","payload":{"appearance":"light"},"schemaVersion":2}"#, to: "preferences.json")
        let older = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertEqual(older.preferences.trafficRadius, .default, "Files from before the setting start with 15 miles")
    }

    func testWrongKindIsDamaged() async throws {
        try write(#"{"kind":"preferences","payload":[],"schemaVersion":2}"#, to: "activities.json")
        let loaded = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertEqual(loaded.activitiesProblem, .damaged)
    }

    func testStorageFolderOverrideAcceptsOnlyPlainNames() {
        let key = FileScheduleStore.folderEnvironmentKey
        XCTAssertEqual(FileScheduleStore.applicationSupportFolder(environment: [key: "UITest-1"])?.lastPathComponent, "UITest-1")
        XCTAssertEqual(FileScheduleStore.applicationSupportFolder(environment: [key: "../escape"])?.lastPathComponent, "WaitItOutUX")
        XCTAssertEqual(FileScheduleStore.applicationSupportFolder(environment: [:])?.lastPathComponent, "WaitItOutUX")
    }

    @MainActor
    func testUnreadableActivitiesBlockSavingUntilSetAside() async throws {
        var snapshot = StoredSnapshot()
        snapshot.activitiesProblem = .damaged
        let store = InMemoryScheduleStore(snapshot: snapshot)
        let model = await makeModel(clock: TestClock(Fixtures.monday7AM), store: store)
        model.beginNewActivity()
        var draft = try XCTUnwrap(model.editor?.draft)
        draft.title = "Blocked"
        model.updateDraft(draft)
        let saved = await model.saveDraft()
        XCTAssertFalse(saved)
        XCTAssertNotNil(model.editor?.failureMessage)
        XCTAssertEqual(store.activityWriteCount, 0)
        let setAside = await model.setAsideUnreadableStorage()
        XCTAssertTrue(setAside)
        let retried = await model.saveDraft()
        XCTAssertTrue(retried)
    }
}
