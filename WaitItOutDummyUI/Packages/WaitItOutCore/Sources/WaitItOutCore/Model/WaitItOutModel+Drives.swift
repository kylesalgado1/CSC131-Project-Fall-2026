import Foundation
import TomTomKit

/// Drives home the person records: their own observed travel durations, kept on this device
/// and compared with forecasts for later occurrences. TomTom's estimates are never recorded.
extension WaitItOutModel {
    /// The drive recorded after `occurrence`, if any. There is at most one per occurrence.
    public func recordedDrive(after occurrence: Occurrence) -> RecordedDrive? {
        recordedDrives.last { $0.occurrenceID == occurrence.id }
    }

    /// Records (or replaces) the drive home after `occurrence`, from the activity's place to
    /// home as they are now. Checked first; saved before it is shown. Nil when saved.
    public func recordDrive(after occurrence: Occurrence, departedAt: Date, arrivedAt: Date) async -> RecordedDriveIssue? {
        let now = dependencies.now()
        let existing = recordedDrive(after: occurrence)
        let made = RecordedDrive.make(
            id: existing?.id ?? UUID(),
            after: occurrence,
            from: destination(for: occurrence).coordinate,
            to: preferences.home.coordinate,
            departedAt: departedAt,
            arrivedAt: arrivedAt,
            now: now
        )
        switch made {
        case .failure(let issue):
            return issue
        case .success(let drive):
            let saved = await changeRecordedDrives { drives in
                drives.filter { $0.occurrenceID != occurrence.id } + [drive]
            }
            return saved ? nil : .saveFailed
        }
    }

    @discardableResult
    public func deleteRecordedDrive(after occurrence: Occurrence) async -> Bool {
        await changeRecordedDrives { drives in drives.filter { $0.occurrenceID != occurrence.id } }
    }

    @discardableResult
    public func deleteAllRecordedDrives() async -> Bool {
        await changeRecordedDrives { _ in [] }
    }

    /// Writes one change at a time, each on top of the last, and shows it only once saved.
    func changeRecordedDrives(_ change: @escaping @MainActor ([RecordedDrive]) -> [RecordedDrive]) async -> Bool {
        guard recordedDrivesProblem == nil else { return false }
        let previous = driveWrite
        let store = dependencies.store
        let write = Task { @MainActor [weak self] () -> Bool in
            await previous?.value
            guard let self else { return false }
            let updated = change(self.recordedDrives)
            do {
                try await store.saveRecordedDrives(updated)
            } catch {
                return false
            }
            self.recordedDrives = updated
            return true
        }
        driveWrite = Task { _ = await write.value }
        return await write.value
    }
}
