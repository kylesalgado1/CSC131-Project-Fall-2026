import Foundation
import TomTomKit
import XCTest
@testable import WaitItOutCore

/// Recorded drives: the person's own observed travel durations, kept apart from forecasts.
final class DriveHistoryTests: XCTestCase {
    private let campus = Place.sampleCampus.coordinate
    private let home = Place.sampleHome.coordinate
    /// Monday, Wednesday, and Friday 8:00 to 9:50 AM, from Monday, October 5, 2026.
    private let series = Fixtures.weekly("CSC 131", firstDate: Fixtures.date(2026, 10, 5), days: [2, 4, 6], start: Fixtures.time(8, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(7, 45))

    private func occurrence(_ year: Int, _ month: Int, _ day: Int, of activity: Activity? = nil) throws -> Occurrence {
        try XCTUnwrap(OccurrenceExpander.occurrence(of: activity ?? series, on: Fixtures.date(year, month, day)))
    }

    /// A drive after the occurrence on that date, leaving at `hour`:`minute` and taking `minutes`.
    private func drive(_ year: Int, _ month: Int, _ day: Int, leaving hour: Int, _ minute: Int, minutes: Double, from origin: GeoCoordinate? = nil, to destination: GeoCoordinate? = nil, of activity: Activity? = nil) throws -> RecordedDrive {
        let after = try occurrence(year, month, day, of: activity)
        let zone = (activity ?? series).timeZone
        let left = Fixtures.instant(year, month, day, hour, minute, in: zone)
        return try RecordedDrive.make(after: after, from: origin ?? campus, to: destination ?? home, departedAt: left, arrivedAt: left.addingTimeInterval(minutes * 60), now: Fixtures.instant(2026, 11, 6, 12, 0)).get()
    }

    // MARK: Recording

    func testARecordedDriveIsCheckedAgainstItsOccurrence() throws {
        let class2 = try occurrence(2026, 11, 2)
        let now = Fixtures.instant(2026, 11, 2, 12, 0)
        func make(_ left: Date, _ arrived: Date, now: Date = now) -> RecordedDriveIssue? {
            if case .failure(let issue) = RecordedDrive.make(after: class2, from: campus, to: home, departedAt: left, arrivedAt: arrived, now: now) { return issue }
            return nil
        }
        let ten = Fixtures.instant(2026, 11, 2, 10, 0)
        XCTAssertNil(make(ten, ten.addingTimeInterval(24 * 60)))
        XCTAssertEqual(make(ten, ten), .arrivalNotAfterDeparture)
        XCTAssertEqual(make(ten, ten.addingTimeInterval(30)), .tooShort)
        XCTAssertEqual(make(ten, ten.addingTimeInterval(5 * 3_600)), .tooLong)
        XCTAssertEqual(make(Fixtures.instant(2026, 11, 2, 11, 50), Fixtures.instant(2026, 11, 2, 12, 20)), .inTheFuture)
        XCTAssertEqual(make(Fixtures.instant(2026, 11, 2, 7, 0), Fixtures.instant(2026, 11, 2, 7, 30)), .beforeActivity)
        let lateLeave = Fixtures.instant(2026, 11, 2, 9, 50).addingTimeInterval(13 * 3_600)
        XCTAssertEqual(make(lateLeave, lateLeave.addingTimeInterval(30 * 60), now: Fixtures.instant(2026, 11, 3, 12, 0)), .longAfterActivity)

        let saved = try RecordedDrive.make(after: class2, from: campus, to: home, departedAt: ten, arrivedAt: ten.addingTimeInterval(24 * 60), now: now).get()
        XCTAssertEqual(saved.occurrenceID, class2.id)
        XCTAssertEqual(saved.duration, 24 * 60)
        XCTAssertEqual(saved.timeZoneIdentifier, "America/Los_Angeles")
    }

    // MARK: Matching

    /// Forecasting Wednesday, November 11, leaving around 9:50 to 10:50 AM.
    func testDrivesOnTheSameWeekdayRouteAndTimeOfDayMatch() throws {
        let target = try occurrence(2026, 11, 11)
        let drives = [
            try drive(2026, 11, 4, leaving: 10, 5, minutes: 23),       // Wednesday, matches
            try drive(2026, 10, 28, leaving: 9, 55, minutes: 21),      // Wednesday, matches
            try drive(2026, 10, 21, leaving: 10, 40, minutes: 26),     // Wednesday, matches
            try drive(2026, 11, 2, leaving: 10, 0, minutes: 30),       // Monday: another weekday
            try drive(2026, 11, 4, leaving: 15, 0, minutes: 40),       // Wednesday afternoon: another time
            try drive(2026, 11, 4, leaving: 10, 10, minutes: 19, from: Fixtures.coordinate(38.64, -121.30)), // Wednesday, from elsewhere
            try drive(2026, 10, 28, leaving: 10, 0, minutes: 35, to: Fixtures.coordinate(38.58, -121.49)),   // Wednesday, to another home
        ]
        let summary = try XCTUnwrap(DriveHistory.summary(of: drives, from: campus, to: home, occurrence: target,
                                                          departures: target.end...target.end.addingTimeInterval(3_600), now: Fixtures.instant(2026, 11, 6, 12, 0)))
        XCTAssertEqual(summary.similarity, .sameWeekday(4))
        XCTAssertEqual(summary.drives.map(\.departedAt), [drives[0].departedAt, drives[1].departedAt, drives[2].departedAt], "Most recent first")
        XCTAssertEqual(summary.typical, 23 * 60)
        XCTAssertEqual(summary.dayText, "on Wednesdays")
        XCTAssertEqual(summary.durationText, "21–26 min, typically 23 min (3 drives)")
    }

    func testWithoutThatWeekdayDrivesOnTheSameKindOfDayCount() throws {
        let target = try occurrence(2026, 11, 11)
        let monday = try drive(2026, 11, 2, leaving: 10, 0, minutes: 30)
        let summary = try XCTUnwrap(DriveHistory.summary(of: [monday], from: campus, to: home, occurrence: target,
                                                          departures: target.end...target.end.addingTimeInterval(3_600), now: Fixtures.instant(2026, 11, 6, 12, 0)))
        XCTAssertEqual(summary.similarity, .sameKindOfDay(weekdays: true))
        XCTAssertEqual(summary.dayText, "on weekdays")
        XCTAssertEqual(summary.durationText, "30 min (1 drive)")

        let saturdayClass = Fixtures.weekly("Lab", firstDate: Fixtures.date(2026, 10, 3), days: [7], start: Fixtures.time(8, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(7, 45))
        let saturday = try drive(2026, 10, 31, leaving: 10, 0, minutes: 18, of: saturdayClass)
        XCTAssertNil(DriveHistory.summary(of: [saturday], from: campus, to: home, occurrence: target,
                                          departures: target.end...target.end.addingTimeInterval(3_600), now: Fixtures.instant(2026, 11, 6, 12, 0)),
                     "A weekend drive says nothing about a weekday")
    }

    func testMissingHistoryIsNil() throws {
        let target = try occurrence(2026, 11, 11)
        XCTAssertNil(DriveHistory.summary(of: [], from: campus, to: home, occurrence: target, departures: target.end...target.end, now: Fixtures.instant(2026, 11, 6, 12, 0)))
    }

    func testOldDrivesAndDrivesAfterTheSameOccurrenceAreLeftOut() throws {
        let target = try occurrence(2026, 11, 4)
        let old = Fixtures.weekly("CSC 131", firstDate: Fixtures.date(2026, 1, 7), days: [4], start: Fixtures.time(8, 0), end: Fixtures.time(9, 50), arrival: Fixtures.time(7, 45))
        let january = try drive(2026, 1, 7, leaving: 10, 0, minutes: 20, of: old)
        let same = try drive(2026, 11, 4, leaving: 10, 0, minutes: 25)
        XCTAssertNil(DriveHistory.summary(of: [january, same], from: campus, to: home, occurrence: target,
                                          departures: target.end...target.end.addingTimeInterval(3_600), now: Fixtures.instant(2026, 11, 6, 12, 0)))
    }

    /// A window that crosses midnight still matches a drive just after it.
    func testTimesOfDayWrapAroundMidnight() throws {
        let night = Fixtures.weekly("Night lab", firstDate: Fixtures.date(2026, 10, 6), days: [3], start: Fixtures.time(21, 0), end: Fixtures.time(23, 30), arrival: Fixtures.time(20, 45))
        let target = try occurrence(2026, 11, 10, of: night)
        let leftAt = Fixtures.instant(2026, 11, 4, 0, 15)
        let lateDrive = try RecordedDrive.make(after: occurrence(2026, 11, 3, of: night), from: campus, to: home, departedAt: leftAt, arrivedAt: leftAt.addingTimeInterval(20 * 60), now: Fixtures.instant(2026, 11, 6, 12, 0)).get()
        let summary = DriveHistory.summary(of: [lateDrive], from: campus, to: home, occurrence: target,
                                           departures: target.end...target.end.addingTimeInterval(3_600), now: Fixtures.instant(2026, 11, 6, 12, 0))
        XCTAssertEqual(summary?.count, 1, "12:15 AM is inside 11:30 PM to 12:30 AM")
    }

    /// Weekday and time of day are those of the activity's own zone.
    func testAnotherZoneComparesItsOwnLocalTimes() throws {
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let eastern = Fixtures.weekly("Seminar", firstDate: Fixtures.date(2026, 10, 5), days: [2], start: Fixtures.time(11, 0), end: Fixtures.time(12, 50), arrival: Fixtures.time(10, 45), zone: newYork.identifier)
        let target = try occurrence(2026, 11, 9, of: eastern)
        let lastMonday = try drive(2026, 11, 2, leaving: 13, 0, minutes: 22, of: eastern)
        let summary = try XCTUnwrap(DriveHistory.summary(of: [lastMonday], from: campus, to: home, occurrence: target,
                                                          departures: target.end...target.end.addingTimeInterval(3_600), now: Fixtures.instant(2026, 11, 6, 12, 0)))
        XCTAssertEqual(summary.similarity, .sameWeekday(2))
    }

    // MARK: Storage

    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("DriveHistoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testRecordedDrivesRoundTripInTheirOwnFileWithoutTomTomData() async throws {
        let store = FileScheduleStore(folder: folder)
        let drives = [try drive(2026, 11, 4, leaving: 10, 5, minutes: 23), try drive(2026, 11, 2, leaving: 10, 0, minutes: 30)]
        try await store.saveRecordedDrives(drives)
        let loaded = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertEqual(loaded.recordedDrives, drives)
        XCTAssertNil(loaded.recordedDrivesProblem)
        let text = try String(contentsOf: folder.appendingPathComponent("recordedDrives.json"), encoding: .utf8)
        XCTAssertTrue(text.contains("\"kind\" : \"recordedDrives\""))
        for field in ["travelTime", "trafficDelay", "historic", "basis", "path"] {
            XCTAssertFalse(text.contains(field), "Only what the person entered is stored, never a TomTom answer (\(field))")
        }
    }

    func testAnUnreadableDriveFileIsProtectedUntilSetAside() async throws {
        try Data("{ not json".utf8).write(to: folder.appendingPathComponent("recordedDrives.json"))
        let store = FileScheduleStore(folder: folder)
        let loaded = await store.load(now: Fixtures.monday7AM)
        XCTAssertEqual(loaded.recordedDrivesProblem, .damaged)
        do {
            try await store.saveRecordedDrives([])
            XCTFail("A damaged file must not be overwritten")
        } catch {
            XCTAssertEqual(error as? StorageError, .unreadableDataProtected)
        }
        try await store.setAsideUnreadableFiles(now: Fixtures.monday7AM)
        try await store.saveRecordedDrives([])
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("recordedDrives.unreadable-") })
    }

    func testAnImpossibleStoredDriveMakesTheFileDamagedRatherThanEnteringHistory() async throws {
        let id = UUID().uuidString
        try Data("""
        {"kind":"recordedDrives","schemaVersion":2,"payload":[{"id":"\(id)","occurrenceID":{"activityID":"\(id)","date":"2026-11-02"},
        "origin":{"latitude":38.56,"longitude":-121.42},"destination":{"latitude":38.4,"longitude":-121.37},
        "departedAt":800000000,"arrivedAt":799999000,"timeZoneIdentifier":"America/Los_Angeles","recordedAt":800000000}]}
        """.utf8).write(to: folder.appendingPathComponent("recordedDrives.json"))
        let loaded = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertEqual(loaded.recordedDrivesProblem, .damaged)
        XCTAssertTrue(loaded.recordedDrives.isEmpty)
    }

    func testTheWaitLimitIsRememberedAndAnUnofferedValueFallsBackAlone() async throws {
        let store = FileScheduleStore(folder: folder)
        var preferences = Preferences()
        preferences.waitLimit = try XCTUnwrap(WaitLimit(minutes: 30))
        try await store.savePreferences(preferences)
        let saved = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertEqual(saved.preferences.waitLimit, WaitLimit(minutes: 30))

        try Data(#"{"kind":"preferences","payload":{"appearance":"dark","waitLimit":17},"schemaVersion":2}"#.utf8)
            .write(to: folder.appendingPathComponent("preferences.json"))
        let tampered = await FileScheduleStore(folder: folder).load(now: Fixtures.monday7AM)
        XCTAssertEqual(tampered.preferences.waitLimit, .standard)
        XCTAssertEqual(tampered.preferences.appearance, .dark)
        XCTAssertNil(WaitLimit(minutes: 17))
    }
}
