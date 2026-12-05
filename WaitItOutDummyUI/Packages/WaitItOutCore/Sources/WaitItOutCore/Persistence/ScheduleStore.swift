import Foundation
import Synchronization

/// Everything read at launch.
public struct StoredSnapshot: Sendable {
    public var activities: [Activity] = []
    public var preferences = Preferences()
    /// Drives home the person recorded. Their own observations, never TomTom answers.
    public var recordedDrives: [RecordedDrive] = []
    public var activitiesProblem: StorageProblem?
    public var preferencesProblem: StorageProblem?
    public var recordedDrivesProblem: StorageProblem?
    /// Plain-language notes about conversions, shown once in Settings.
    public var notes: [String] = []

    public init() {}
}

public enum StorageError: Error, Equatable, Sendable {
    /// The file on disk could not be read, so it is not overwritten until it is set aside.
    case unreadableDataProtected
    case writeFailed
}

/// The persistence boundary. Only committed activities, preferences, and drives the person
/// recorded are stored: never drafts, departures, forecasts or other TomTom answers (TomTom's
/// terms do not allow keeping them beyond their cache headers or building a database from
/// them), loading states, or reminder previews.
public protocol ScheduleStoring: Sendable {
    func load(now: Date) async -> StoredSnapshot
    func saveActivities(_ activities: [Activity]) async throws
    func savePreferences(_ preferences: Preferences) async throws
    func saveRecordedDrives(_ drives: [RecordedDrive]) async throws
    /// Renames unreadable files next to themselves (never deletes them) so saving works again.
    func setAsideUnreadableFiles(now: Date) async throws
}

/// JSON files in one folder. Writes are atomic, and a file that could not be read is never
/// overwritten until `setAsideUnreadableFiles` renames it.
public actor FileScheduleStore: ScheduleStoring {
    public static let folderEnvironmentKey = "WAIT_IT_OUT_STORAGE_FOLDER"
    public static let defaultFolderName = "WaitItOutUX"

    private let folder: URL
    private var protectedKinds: Set<String> = []

    public init(folder: URL) {
        self.folder = folder
    }

    /// `Application Support/WaitItOutUX`, or another plain folder name from
    /// `WAIT_IT_OUT_STORAGE_FOLDER` so tests and demos can start empty.
    public static func applicationSupportFolder(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        var name = defaultFolderName
        if let requested = environment[folderEnvironmentKey],
           requested.range(of: "^[A-Za-z0-9._-]{1,64}$", options: .regularExpression) != nil,
           !requested.hasPrefix(".") {
            name = requested
        }
        return base.appendingPathComponent(name, isDirectory: true)
    }

    public func load(now: Date) async -> StoredSnapshot {
        var snapshot = StoredSnapshot()
        protectedKinds.removeAll()

        switch read(.activities) {
        case .success(nil):
            break
        case .success(let data?):
            switch StoredFileCoding.decodeActivities(data) {
            case .success(let loaded):
                snapshot.activities = loaded.activities
                if loaded.convertedCount > 0 {
                    snapshot.notes.append("Converted \(loaded.convertedCount) saved \(loaded.convertedCount == 1 ? "activity" : "activities") from the earlier format. Times, destinations, and repeat days are unchanged.")
                }
            case .failure(let problem):
                snapshot.activitiesProblem = problem
                protectedKinds.insert(StoredFileKind.activities.rawValue)
            }
        case .failure(let problem):
            snapshot.activitiesProblem = problem
            protectedKinds.insert(StoredFileKind.activities.rawValue)
        }

        switch read(.preferences) {
        case .success(nil):
            break
        case .success(let data?):
            switch StoredFileCoding.decodePreferences(data) {
            case .success(let preferences):
                snapshot.preferences = preferences
            case .failure(let problem):
                snapshot.preferencesProblem = problem
                protectedKinds.insert(StoredFileKind.preferences.rawValue)
            }
        case .failure(let problem):
            snapshot.preferencesProblem = problem
            protectedKinds.insert(StoredFileKind.preferences.rawValue)
        }

        switch read(.recordedDrives) {
        case .success(nil):
            break
        case .success(let data?):
            switch StoredFileCoding.decodeRecordedDrives(data) {
            case .success(let drives):
                snapshot.recordedDrives = drives
            case .failure(let problem):
                snapshot.recordedDrivesProblem = problem
                protectedKinds.insert(StoredFileKind.recordedDrives.rawValue)
            }
        case .failure(let problem):
            snapshot.recordedDrivesProblem = problem
            protectedKinds.insert(StoredFileKind.recordedDrives.rawValue)
        }
        return snapshot
    }

    public func saveActivities(_ activities: [Activity]) async throws {
        try write(StoredFileCoding.encode(activities, as: .activities), to: .activities)
    }

    public func savePreferences(_ preferences: Preferences) async throws {
        try write(StoredFileCoding.encode(preferences, as: .preferences), to: .preferences)
    }

    public func saveRecordedDrives(_ drives: [RecordedDrive]) async throws {
        try write(StoredFileCoding.encode(drives, as: .recordedDrives), to: .recordedDrives)
    }

    public func setAsideUnreadableFiles(now: Date) async throws {
        let stamp = Int(now.timeIntervalSince1970)
        for kind in StoredFileKind.allCases where protectedKinds.contains(kind.rawValue) {
            let source = url(kind)
            if FileManager.default.fileExists(atPath: source.path) {
                let target = folder.appendingPathComponent("\(kind.rawValue).unreadable-\(stamp).json")
                do {
                    try FileManager.default.moveItem(at: source, to: target)
                } catch {
                    throw StorageError.writeFailed
                }
            }
            protectedKinds.remove(kind.rawValue)
        }
    }

    private func url(_ kind: StoredFileKind) -> URL {
        folder.appendingPathComponent(kind.fileName)
    }

    private func read(_ kind: StoredFileKind) -> Result<Data?, StorageProblem> {
        let url = url(kind)
        guard FileManager.default.fileExists(atPath: url.path) else { return .success(nil) }
        do {
            return .success(try Data(contentsOf: url))
        } catch {
            return .failure(.readFailed)
        }
    }

    private func write(_ data: Data, to kind: StoredFileKind) throws {
        guard !protectedKinds.contains(kind.rawValue) else { throw StorageError.unreadableDataProtected }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: url(kind), options: .atomic)
        } catch {
            throw StorageError.writeFailed
        }
    }
}

/// Keeps everything in memory: previews and tests. Writes can be made to fail.
public final class InMemoryScheduleStore: ScheduleStoring {
    private struct State {
        var snapshot = StoredSnapshot()
        var failsWrites = false
        var activityWrites = 0
        var preferenceWrites = 0
        var driveWrites = 0
    }

    private let state: Mutex<State>

    public init(snapshot: StoredSnapshot = StoredSnapshot()) {
        state = Mutex(State(snapshot: snapshot))
    }

    public var failsWrites: Bool {
        get { state.withLock { $0.failsWrites } }
        set { state.withLock { $0.failsWrites = newValue } }
    }

    public var activityWriteCount: Int { state.withLock { $0.activityWrites } }
    public var preferenceWriteCount: Int { state.withLock { $0.preferenceWrites } }
    public var storedActivities: [Activity] { state.withLock { $0.snapshot.activities } }
    public var storedPreferences: Preferences { state.withLock { $0.snapshot.preferences } }
    public var storedRecordedDrives: [RecordedDrive] { state.withLock { $0.snapshot.recordedDrives } }
    public var driveWriteCount: Int { state.withLock { $0.driveWrites } }

    public func load(now: Date) async -> StoredSnapshot {
        state.withLock { $0.snapshot }
    }

    public func saveActivities(_ activities: [Activity]) async throws {
        try state.withLock { state in
            guard !state.failsWrites else { throw StorageError.writeFailed }
            state.snapshot.activities = activities
            state.activityWrites += 1
        }
    }

    public func savePreferences(_ preferences: Preferences) async throws {
        try state.withLock { state in
            guard !state.failsWrites else { throw StorageError.writeFailed }
            state.snapshot.preferences = preferences
            state.preferenceWrites += 1
        }
    }

    public func saveRecordedDrives(_ drives: [RecordedDrive]) async throws {
        try state.withLock { state in
            guard !state.failsWrites else { throw StorageError.writeFailed }
            state.snapshot.recordedDrives = drives
            state.driveWrites += 1
        }
    }

    public func setAsideUnreadableFiles(now: Date) async throws {
        state.withLock { state in
            state.snapshot.activitiesProblem = nil
            state.snapshot.preferencesProblem = nil
            state.snapshot.recordedDrivesProblem = nil
        }
    }
}
