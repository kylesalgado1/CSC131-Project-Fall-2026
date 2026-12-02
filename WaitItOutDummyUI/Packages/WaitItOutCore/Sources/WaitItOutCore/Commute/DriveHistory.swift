import Foundation
import TomTomKit

/// A drive home the person recorded after an occurrence: when they left and when they got
/// home. It is an observed travel duration and their own data, saved on this device.
///
/// Forecasts and observations never mix: TomTom's estimates are never recorded as drives (its
/// terms forbid storing results or building a database from them, §11.4 and §11.6.1), and a
/// recorded drive is never shown as a TomTom estimate.
public struct RecordedDrive: Identifiable, Hashable, Sendable {
    public let id: UUID
    /// The occurrence the drive followed; its date gives the weekday it is compared on.
    public let occurrenceID: OccurrenceID
    /// Where the drive started (the activity's place) and ended (home), as they were then.
    public let origin: GeoCoordinate
    public let destination: GeoCoordinate
    public let departedAt: Date
    public let arrivedAt: Date
    /// The activity's zone, so the weekday and time of day are those of the place.
    public let timeZoneIdentifier: String
    public let recordedAt: Date

    public init(
        id: UUID = UUID(),
        occurrenceID: OccurrenceID,
        origin: GeoCoordinate,
        destination: GeoCoordinate,
        departedAt: Date,
        arrivedAt: Date,
        timeZoneIdentifier: String,
        recordedAt: Date
    ) {
        self.id = id
        self.occurrenceID = occurrenceID
        self.origin = origin
        self.destination = destination
        self.departedAt = departedAt
        self.arrivedAt = arrivedAt
        self.timeZoneIdentifier = timeZoneIdentifier
        self.recordedAt = recordedAt
    }

    public var duration: TimeInterval { arrivedAt.timeIntervalSince(departedAt) }

    public var timeZone: TimeZone {
        TimeZone(identifier: timeZoneIdentifier) ?? ScheduleDefaults.campusTimeZone
    }

    /// A drive no shorter than a minute and no longer than this is believable.
    public static let longestDrive: TimeInterval = 4 * 60 * 60
    /// A drive home can be recorded up to this long after the activity ends.
    public static let latestDepartureAfterEnd: TimeInterval = 12 * 60 * 60

    /// Checks what the person entered against the occurrence it follows. `now` keeps a drive
    /// from ending in the future.
    public static func make(
        id: UUID = UUID(),
        after occurrence: Occurrence,
        from origin: GeoCoordinate,
        to destination: GeoCoordinate,
        departedAt: Date,
        arrivedAt: Date,
        now: Date
    ) -> Result<RecordedDrive, RecordedDriveIssue> {
        guard arrivedAt > departedAt else { return .failure(.arrivalNotAfterDeparture) }
        let duration = arrivedAt.timeIntervalSince(departedAt)
        guard duration >= 60 else { return .failure(.tooShort) }
        guard duration <= longestDrive else { return .failure(.tooLong) }
        guard arrivedAt <= now.addingTimeInterval(60) else { return .failure(.inTheFuture) }
        guard departedAt >= min(occurrence.start, occurrence.idealArrival) else { return .failure(.beforeActivity) }
        guard departedAt <= occurrence.end.addingTimeInterval(latestDepartureAfterEnd) else { return .failure(.longAfterActivity) }
        return .success(RecordedDrive(
            id: id,
            occurrenceID: occurrence.id,
            origin: origin,
            destination: destination,
            departedAt: departedAt,
            arrivedAt: arrivedAt,
            timeZoneIdentifier: occurrence.activity.timeZoneIdentifier,
            recordedAt: now
        ))
    }
}

/// Why a recorded drive was not saved, worded for the person.
public enum RecordedDriveIssue: Error, Hashable, Sendable {
    case arrivalNotAfterDeparture
    case tooShort
    case tooLong
    case inTheFuture
    case beforeActivity
    case longAfterActivity
    case saveFailed

    public var message: String {
        switch self {
        case .arrivalNotAfterDeparture: return "Getting home has to be after leaving."
        case .tooShort: return "A drive has to take at least a minute."
        case .tooLong: return "A drive home can take at most 4 hours."
        case .inTheFuture: return "That time has not come yet. Record the drive once you are home."
        case .beforeActivity: return "Leaving has to be after you got there (the ideal arrival or the start)."
        case .longAfterActivity: return "Leaving has to be within 12 hours of the activity's end."
        case .saveFailed: return "The drive could not be saved. Nothing changed."
        }
    }
}

extension RecordedDrive: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, occurrenceID, origin, destination, departedAt, arrivedAt, timeZoneIdentifier, recordedAt
    }

    /// Decoding applies the same limits as recording, so a damaged entry cannot enter history.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let departedAt = try container.decode(Date.self, forKey: .departedAt)
        let arrivedAt = try container.decode(Date.self, forKey: .arrivedAt)
        let duration = arrivedAt.timeIntervalSince(departedAt)
        let zone = try container.decode(String.self, forKey: .timeZoneIdentifier)
        guard duration >= 60, duration <= RecordedDrive.longestDrive, TimeZone(identifier: zone) != nil else {
            throw DecodingError.dataCorruptedError(forKey: .arrivedAt, in: container, debugDescription: "Not a believable drive")
        }
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            occurrenceID: try container.decode(OccurrenceID.self, forKey: .occurrenceID),
            origin: try container.decode(GeoCoordinate.self, forKey: .origin),
            destination: try container.decode(GeoCoordinate.self, forKey: .destination),
            departedAt: departedAt,
            arrivedAt: arrivedAt,
            timeZoneIdentifier: zone,
            recordedAt: try container.decode(Date.self, forKey: .recordedAt)
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(occurrenceID, forKey: .occurrenceID)
        try container.encode(origin, forKey: .origin)
        try container.encode(destination, forKey: .destination)
        try container.encode(departedAt, forKey: .departedAt)
        try container.encode(arrivedAt, forKey: .arrivedAt)
        try container.encode(timeZoneIdentifier, forKey: .timeZoneIdentifier)
        try container.encode(recordedAt, forKey: .recordedAt)
    }
}

/// Recorded drives that resemble one trip: the same route, a similar day, and a similar time of
/// day, with what they took.
public struct DriveHistorySummary: Hashable, Sendable {
    public enum Similarity: Hashable, Sendable {
        /// Drives after occurrences on the same weekday (1 is Sunday).
        case sameWeekday(Int)
        /// None on that weekday, so drives on the same kind of day: Monday to Friday, or the weekend.
        case sameKindOfDay(weekdays: Bool)
    }

    public let similarity: Similarity
    /// Most recent first, at most `DriveHistory.maximumDrives`.
    public let drives: [RecordedDrive]

    public init(similarity: Similarity, drives: [RecordedDrive]) {
        self.similarity = similarity
        self.drives = drives
    }

    public var count: Int { drives.count }
    public var shortest: TimeInterval { drives.map(\.duration).min() ?? 0 }
    public var longest: TimeInterval { drives.map(\.duration).max() ?? 0 }

    /// The median drive: what the person's drives typically took.
    public var typical: TimeInterval {
        let sorted = drives.map(\.duration).sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// "on Wednesdays" or "on weekdays".
    public var dayText: String {
        switch similarity {
        case .sameWeekday(let weekday): return "on \(Fmt.weekdayName(weekday))s"
        case .sameKindOfDay(let weekdays): return weekdays ? "on weekdays" : "on weekends"
        }
    }

    /// "21–26 min, typically 23 min (3 drives)" or "23 min (1 drive)".
    public var durationText: String {
        let count = "\(drives.count) drive\(drives.count == 1 ? "" : "s")"
        let low = Fmt.driveMinutes(shortest)
        let high = Fmt.driveMinutes(longest)
        if drives.count == 1 || low == high {
            return "\(Fmt.drive(typical)) (\(count))"
        }
        return "\(low)–\(high) min, typically \(Fmt.drive(typical)) (\(count))"
    }
}

/// Finds recorded drives like a trip, for the forecast of a later occurrence and as labeled
/// fallback data when TomTom has nothing. Pure: everything comes in as arguments.
public enum DriveHistory {
    /// Starts and ends this close count as the same route.
    public static let sameRouteDistance: Double = 300
    /// A drive counts when it left within this many minutes of the compared departures.
    public static let timeOfDayMargin = 30
    /// Older drives say little about today's roads.
    public static let maximumAge: TimeInterval = 180 * 86_400
    public static let maximumDrives = 12

    /// Drives from `from` to `to` after other occurrences on the same weekday as `occurrence`
    /// (or, with none, the same kind of day), that left at a local time of day within
    /// `timeOfDayMargin` minutes of `departures`, most recent first. Nil when none match.
    public static func summary(
        of drives: [RecordedDrive],
        from origin: GeoCoordinate,
        to destination: GeoCoordinate,
        occurrence: Occurrence,
        departures: ClosedRange<Date>,
        now: Date
    ) -> DriveHistorySummary? {
        let calendar = occurrence.activity.calendar
        let weekday = occurrence.id.date.weekday(in: calendar)
        let startMinute = minuteOfDay(departures.lowerBound, in: calendar)
        let span = min(1_440, Int((departures.upperBound.timeIntervalSince(departures.lowerBound) / 60).rounded()))
        let candidates = drives.filter { drive in
            drive.occurrenceID != occurrence.id
                && drive.departedAt < now
                && now.timeIntervalSince(drive.departedAt) <= maximumAge
                && ActivityValidator.distance(drive.origin, origin) <= sameRouteDistance
                && ActivityValidator.distance(drive.destination, destination) <= sameRouteDistance
                && leftNear(drive, startMinute: startMinute, span: span)
        }
        let byRecency = candidates.sorted { $0.departedAt > $1.departedAt }
        let sameDay = byRecency.filter { $0.occurrenceID.date.weekday(in: $0.timeZone.gregorianCalendar) == weekday }
        if !sameDay.isEmpty {
            return DriveHistorySummary(similarity: .sameWeekday(weekday), drives: Array(sameDay.prefix(maximumDrives)))
        }
        let isWeekday = (2...6).contains(weekday)
        let sameKind = byRecency.filter { (2...6).contains($0.occurrenceID.date.weekday(in: $0.timeZone.gregorianCalendar)) == isWeekday }
        guard !sameKind.isEmpty else { return nil }
        return DriveHistorySummary(similarity: .sameKindOfDay(weekdays: isWeekday), drives: Array(sameKind.prefix(maximumDrives)))
    }

    static func minuteOfDay(_ instant: Date, in calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: instant)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// The drive's local departure time lies within the compared departures' times of day,
    /// widened by the margin; windows that cross midnight wrap around.
    static func leftNear(_ drive: RecordedDrive, startMinute: Int, span: Int) -> Bool {
        let minute = minuteOfDay(drive.departedAt, in: drive.timeZone.gregorianCalendar)
        let widened = span + 2 * timeOfDayMargin
        guard widened < 1_440 else { return true }
        let offset = ((minute - (startMinute - timeOfDayMargin)) % 1_440 + 1_440) % 1_440
        return offset <= widened
    }
}

extension TimeZone {
    var gregorianCalendar: Calendar { .gregorian(in: self) }
}
