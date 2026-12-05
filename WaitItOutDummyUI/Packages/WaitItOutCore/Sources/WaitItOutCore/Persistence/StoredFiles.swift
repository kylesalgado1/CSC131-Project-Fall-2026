import Foundation
import TomTomKit

/// File format versions. Every file is an envelope: `{"kind", "payload", "schemaVersion"}`.
public enum StorageSchema {
    /// 2: wall-clock activities with destinations and series exceptions, preferences with the
    /// preferred calendar view, and (added without a version change, since older builds never
    /// read it) the drives home the person recorded.
    /// 1: the earlier prototype's format (instants, test-commute settings). Read and converted,
    /// never written.
    public static let currentVersion = 2
}

/// Why a saved file could not be used. The file is then protected from being overwritten.
public enum StorageProblem: Error, Hashable, Sendable {
    case damaged
    case newerVersion(Int)
    case readFailed

    public var message: String {
        switch self {
        case .damaged: return "The saved file is damaged or is not a WAIT IT OUT file."
        case .newerVersion(let version): return "The saved file comes from a newer version of the app (format \(version))."
        case .readFailed: return "The saved file could not be read."
        }
    }
}

enum StoredFileKind: String, CaseIterable {
    case activities, preferences, recordedDrives

    var fileName: String { "\(rawValue).json" }
}

/// What reading the files found.
public struct LoadedActivities: Sendable {
    public var activities: [Activity]
    /// Activities converted from format 1.
    public var convertedCount: Int
}

enum StoredFileCoding {
    private struct Header: Decodable {
        let schemaVersion: Int
        let kind: String
    }

    private struct Envelope<Payload: Encodable>: Encodable {
        let kind: String
        let payload: Payload
        let schemaVersion: Int
    }

    private struct Body<Payload: Decodable>: Decodable {
        let payload: Payload
    }

    static func encode<Payload: Encodable>(_ payload: Payload, as kind: StoredFileKind) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Envelope(kind: kind.rawValue, payload: payload, schemaVersion: StorageSchema.currentVersion))
    }

    private static func header(_ data: Data, kind: StoredFileKind) -> Result<Int, StorageProblem> {
        guard let header = try? JSONDecoder().decode(Header.self, from: data), header.kind == kind.rawValue else {
            return .failure(.damaged)
        }
        guard header.schemaVersion <= StorageSchema.currentVersion else {
            return .failure(.newerVersion(header.schemaVersion))
        }
        return .success(header.schemaVersion)
    }

    static func decodeActivities(_ data: Data) -> Result<LoadedActivities, StorageProblem> {
        switch header(data, kind: .activities) {
        case .failure(let problem):
            return .failure(problem)
        case .success(1):
            guard let body = try? JSONDecoder().decode(Body<[LegacyActivityV1]>.self, from: data) else { return .failure(.damaged) }
            let converted = body.payload.compactMap { $0.converted() }
            guard converted.count == body.payload.count else { return .failure(.damaged) }
            return .success(LoadedActivities(activities: converted, convertedCount: converted.count))
        case .success:
            guard let body = try? JSONDecoder().decode(Body<[Activity]>.self, from: data) else { return .failure(.damaged) }
            return .success(LoadedActivities(activities: body.payload, convertedCount: 0))
        }
    }

    static func decodeRecordedDrives(_ data: Data) -> Result<[RecordedDrive], StorageProblem> {
        switch header(data, kind: .recordedDrives) {
        case .failure(let problem):
            return .failure(problem)
        case .success:
            let decoder = JSONDecoder()
            guard let body = try? decoder.decode(Body<[RecordedDrive]>.self, from: data) else { return .failure(.damaged) }
            return .success(body.payload)
        }
    }

    static func decodePreferences(_ data: Data) -> Result<Preferences, StorageProblem> {
        switch header(data, kind: .preferences) {
        case .failure(let problem):
            return .failure(problem)
        case .success(1):
            guard let body = try? JSONDecoder().decode(Body<LegacyPreferencesV1>.self, from: data) else { return .failure(.damaged) }
            return .success(body.payload.converted())
        case .success:
            guard let body = try? JSONDecoder().decode(Body<Preferences>.self, from: data) else { return .failure(.damaged) }
            return .success(body.payload)
        }
    }
}

/// An activity as format 1 stored it: instants plus the activity's zone.
struct LegacyActivityV1: Decodable {
    struct LegacyDestination: Decodable {
        let id: String?
        let name: String
        let coordinate: GeoCoordinate
    }

    static let legacyCampusID = "demo-campus"

    let id: UUID
    let title: String
    let start: Date
    let end: Date
    let idealArrival: Date
    let timeZoneIdentifier: String
    let destination: LegacyDestination
    let repeatWeekdays: [Int]?
    let source: String?

    /// The same activity in wall-clock form, in its own zone. The campus destination keeps
    /// following the campus in Settings; any other destination keeps its stored coordinates.
    func converted() -> Activity? {
        guard end > start, let zone = TimeZone(identifier: timeZoneIdentifier) else { return nil }
        let calendar = Calendar.gregorian(in: zone)
        let date = LocalDate(start, in: calendar)
        let arrivalDay = date.days(until: LocalDate(idealArrival, in: calendar), in: calendar)
        let place: Destination
        if destination.id == LegacyActivityV1.legacyCampusID {
            place = .campus
        } else if let saved = Place(name: destination.name, coordinate: destination.coordinate) {
            place = .place(saved)
        } else {
            return nil
        }
        return Activity(
            id: id,
            title: title,
            date: date,
            startTime: LocalTime(start, in: calendar),
            endTime: LocalTime(end, in: calendar),
            arrivalTime: LocalTime(idealArrival, in: calendar),
            arrivalDayOffset: min(1, max(-1, arrivalDay)),
            timeZoneIdentifier: zone.identifier,
            destination: place,
            repeatWeekdays: Set(repeatWeekdays ?? []),
            isSample: source == "sample"
        )
    }
}

/// Settings as format 1 stored them, read field by field. The test-commute duration and
/// scenario belonged to the simulated provider TomTom replaces; they are retired, not converted.
struct LegacyPreferencesV1: Decodable {
    private struct Places: Decodable {
        let home: Place?
        let campus: Place?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            home = try? container.decodeIfPresent(Place.self, forKey: .home)
            campus = try? container.decodeIfPresent(Place.self, forKey: .campus)
        }

        private enum CodingKeys: String, CodingKey {
            case home, campus
        }
    }

    private enum CodingKeys: String, CodingKey {
        case appearance, places, leaveHomeRemindersEnabled, testCommuteDuration, testCommuteScenario, simulatesReminderFailure
    }

    private var appearance: AppearancePreference?
    private var places: Places?
    private var remindersEnabled: Bool?
    private var simulatesReminderFailure: Bool?
    private var testDuration: TimeInterval?
    private var testScenario: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        appearance = try? container.decodeIfPresent(AppearancePreference.self, forKey: .appearance)
        places = try? container.decodeIfPresent(Places.self, forKey: .places)
        remindersEnabled = try? container.decodeIfPresent(Bool.self, forKey: .leaveHomeRemindersEnabled)
        simulatesReminderFailure = try? container.decodeIfPresent(Bool.self, forKey: .simulatesReminderFailure)
        testDuration = try? container.decodeIfPresent(TimeInterval.self, forKey: .testCommuteDuration)
        testScenario = try? container.decodeIfPresent(String.self, forKey: .testCommuteScenario)
    }

    func converted() -> Preferences {
        var preferences = Preferences()
        if let appearance { preferences.appearance = appearance }
        if let home = places?.home { preferences.home = home }
        if let campus = places?.campus { preferences.campus = campus }
        if let remindersEnabled { preferences.leaveHomeRemindersEnabled = remindersEnabled }
        if let simulatesReminderFailure { preferences.simulatesReminderFailure = simulatesReminderFailure }
        if testDuration != nil || testScenario != nil {
            let minutes = testDuration.flatMap { $0.isFinite ? Int(($0 / 60).rounded()) : nil }
            preferences.retiredTestCommute = RetiredTestCommute(minutes: minutes, scenario: testScenario)
        }
        return preferences
    }
}
