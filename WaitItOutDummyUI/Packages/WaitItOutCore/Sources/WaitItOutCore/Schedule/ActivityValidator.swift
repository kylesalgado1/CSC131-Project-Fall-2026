import Foundation
import TomTomKit

/// One problem with a draft, tied to the editor field it belongs to. Errors block saving;
/// warnings are shown but saving is allowed.
public struct ActivityIssue: Hashable, Sendable {
    public enum Field: Hashable, Sendable {
        case title, destination, time, arrival, repeatDays, timeZone
    }

    public enum Severity: Hashable, Sendable {
        case error, warning
    }

    public let field: Field
    public let severity: Severity
    public let message: String

    public init(field: Field, severity: Severity, message: String) {
        self.field = field
        self.severity = severity
        self.message = message
    }
}

/// Every check runs before a write; all issues are reported at once.
public enum ActivityValidator {
    /// Within this distance of home the destination counts as home itself.
    public static let samePlaceDistance: Double = 50

    public static func issues(for draft: ActivityDraft, home: Place, campus: Place) -> [ActivityIssue] {
        var issues: [ActivityIssue] = []
        let title = draft.trimmedTitle
        if title.isEmpty {
            issues.append(ActivityIssue(field: .title, severity: .error, message: "Enter a title."))
        } else if title.count > ScheduleDefaults.maximumTitleLength {
            issues.append(ActivityIssue(field: .title, severity: .error, message: "Use \(ScheduleDefaults.maximumTitleLength) characters or fewer."))
        }

        let zoneIsValid = TimeZone(identifier: draft.timeZoneIdentifier) != nil
        if !zoneIsValid {
            issues.append(ActivityIssue(field: .timeZone, severity: .error, message: "Choose a time zone."))
        }

        let destination = draft.destination.resolved(campus: campus)
        if distance(home.coordinate, destination.coordinate) < samePlaceDistance {
            issues.append(ActivityIssue(
                field: .destination,
                severity: .warning,
                message: "\(destination.name) is at home, so there is no trip and no leave-home time."
            ))
        }

        if draft.startTime == draft.endTime {
            issues.append(ActivityIssue(field: .time, severity: .error, message: "End time must be different from the start time."))
        } else if zoneIsValid {
            issues += timeIssues(for: draft)
        }

        if draft.repeats && draft.allowsRepeat {
            if draft.repeatWeekdays.isEmpty {
                issues.append(ActivityIssue(field: .repeatDays, severity: .error, message: "Choose at least one day."))
            } else if zoneIsValid {
                let weekday = draft.date.weekday(in: .gregorian(in: draft.timeZone))
                if !draft.repeatWeekdays.contains(weekday) {
                    issues.append(ActivityIssue(
                        field: .repeatDays,
                        severity: .error,
                        message: "Include \(Fmt.weekdayName(weekday)), the day of the first occurrence."
                    ))
                }
            }
        }
        return issues
    }

    public static func hasErrors(_ issues: [ActivityIssue]) -> Bool {
        issues.contains { $0.severity == .error }
    }

    private static func timeIssues(for draft: ActivityDraft) -> [ActivityIssue] {
        guard let occurrence = draft.previewOccurrence else {
            return [ActivityIssue(field: .time, severity: .error, message: "These times do not exist on this date in this time zone.")]
        }
        var issues: [ActivityIssue] = []
        let calendar = Calendar.gregorian(in: draft.timeZone)
        if LocalTimeResolver.isSkipped(draft.startTime, on: draft.date, in: calendar) {
            issues.append(ActivityIssue(
                field: .time,
                severity: .warning,
                message: "\(Fmt.wallTime(draft.startTime)) does not exist on \(Fmt.shortDay(occurrence.start, in: draft.timeZone)) because the clocks spring forward, so it starts at \(Fmt.time(occurrence.start, in: draft.timeZone))."
            ))
        }
        if occurrence.idealArrival >= occurrence.end {
            issues.append(ActivityIssue(field: .arrival, severity: .error, message: "Ideal arrival must be before the activity ends."))
        } else if occurrence.idealArrival > occurrence.start {
            let minutes = Int((occurrence.idealArrival.timeIntervalSince(occurrence.start) / 60).rounded())
            issues.append(ActivityIssue(
                field: .arrival,
                severity: .warning,
                message: "Ideal arrival is \(Fmt.duration(minutes: minutes)) after the activity starts."
            ))
        }
        return issues
    }

    /// Great-circle distance in meters.
    public static func distance(_ a: GeoCoordinate, _ b: GeoCoordinate) -> Double {
        let radius = 6_371_000.0
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * radius * asin(min(1, sqrt(h)))
    }
}
