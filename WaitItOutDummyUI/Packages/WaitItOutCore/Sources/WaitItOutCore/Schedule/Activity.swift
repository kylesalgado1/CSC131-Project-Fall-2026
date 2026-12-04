import Foundation
import TomTomKit

public enum ScheduleDefaults {
    /// Sacramento. New activities start in this zone, and the Calendar shows every time in it.
    public static let campusTimeZone = TimeZone(identifier: "America/Los_Angeles") ?? TimeZone.current
    /// Trips the Trip tab, the departures, and the reminder preview look ahead to.
    public static let departureHorizon: TimeInterval = 7 * 86_400
    public static let maximumTitleLength = 80
}

/// A named location with validated coordinates: home, the campus, or a destination picked from
/// TomTom search. A place cannot exist with an empty name or an unusable coordinate.
public struct Place: Hashable, Sendable {
    public let name: String
    public let address: String?
    public let coordinate: GeoCoordinate
    /// The TomTom search result this place came from, when it came from search.
    public let tomTomID: String?

    public init?(name: String, address: String? = nil, coordinate: GeoCoordinate, tomTomID: String? = nil) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }
        let trimmedAddress = address?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.name = trimmedName
        self.address = trimmedAddress.isEmpty || trimmedAddress == trimmedName ? nil : trimmedAddress
        self.coordinate = coordinate
        self.tomTomID = tomTomID
    }

    private init(sampleName: String, latitude: Double, longitude: Double) {
        name = sampleName
        address = nil
        coordinate = .clamped(latitude: latitude, longitude: longitude)
        tomTomID = nil
    }

    /// Demo locations in Sacramento, not anyone's address.
    public static let sampleHome = Place(sampleName: "Sample home", latitude: 38.4088, longitude: -121.3716)
    public static let sampleCampus = Place(sampleName: "Sample campus", latitude: 38.5610, longitude: -121.4237)

    /// "38.5610, -121.4237"
    public var coordinateText: String {
        String(format: "%.4f, %.4f", coordinate.latitude, coordinate.longitude)
    }
}

extension Place: Codable {
    private enum CodingKeys: String, CodingKey {
        case name, address, coordinate, tomTomID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .name)
        let coordinate = try container.decode(GeoCoordinate.self, forKey: .coordinate)
        let address = try container.decodeIfPresent(String.self, forKey: .address)
        let tomTomID = try container.decodeIfPresent(String.self, forKey: .tomTomID)
        guard let place = Place(name: name, address: address, coordinate: coordinate, tomTomID: tomTomID) else {
            throw DecodingError.dataCorruptedError(forKey: .name, in: container, debugDescription: "A place needs a name")
        }
        self = place
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(address, forKey: .address)
        try container.encode(coordinate, forKey: .coordinate)
        try container.encodeIfPresent(tomTomID, forKey: .tomTomID)
    }
}

/// Where an activity takes place.
public enum Destination: Hashable, Sendable {
    /// The campus set in Settings, looked up whenever a trip is planned, so changing the campus
    /// moves every campus activity without rewriting them.
    case campus
    /// A place picked from TomTom search, stored with its validated coordinates.
    case place(Place)

    public func resolved(campus: Place) -> Place {
        switch self {
        case .campus: return campus
        case .place(let place): return place
        }
    }

    public var isCampus: Bool {
        if case .campus = self { return true }
        return false
    }
}

extension Destination: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, place
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(String.self, forKey: .kind) {
        case "campus":
            self = .campus
        case "place":
            self = .place(try container.decode(Place.self, forKey: .place))
        default:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "Unknown destination kind")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .campus:
            try container.encode("campus", forKey: .kind)
        case .place(let place):
            try container.encode("place", forKey: .kind)
            try container.encode(place, forKey: .place)
        }
    }
}

/// Marks a one-time activity made by changing a single occurrence of a weekly series. The
/// series skips `originalDate`, so the occurrence is never shown twice.
public struct SeriesLink: Hashable, Codable, Sendable {
    public let seriesID: UUID
    public let originalDate: LocalDate

    public init(seriesID: UUID, originalDate: LocalDate) {
        self.seriesID = seriesID
        self.originalDate = originalDate
    }
}

/// A saved activity. Times are wall-clock times in the activity's own time zone, so a 9:00 AM
/// class stays at 9:00 AM across daylight-saving changes. A weekly series stores its first
/// occurrence's date; there is no end date. The leave-home time is never stored: it is
/// calculated from the ideal arrival and a TomTom travel time.
public struct Activity: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    /// The only date of a one-time activity, or the first date of a weekly series.
    public var date: LocalDate
    public var startTime: LocalTime
    /// At or before `startTime` means the activity runs past midnight into the next day.
    public var endTime: LocalTime
    public var arrivalTime: LocalTime
    /// Day of the ideal arrival relative to the start day: -1, 0, or 1.
    public var arrivalDayOffset: Int
    public var timeZoneIdentifier: String
    public var destination: Destination
    /// Calendar weekdays in the activity's zone, 1 (Sunday) to 7 (Saturday). Empty for a
    /// one-time activity.
    public var repeatWeekdays: Set<Int>
    /// Series dates removed on their own: deleted, or changed into a separate one-time activity.
    public var skippedDates: Set<LocalDate>
    public var detachedFrom: SeriesLink?
    public var isSample: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        date: LocalDate,
        startTime: LocalTime,
        endTime: LocalTime,
        arrivalTime: LocalTime,
        arrivalDayOffset: Int = 0,
        timeZoneIdentifier: String = ScheduleDefaults.campusTimeZone.identifier,
        destination: Destination = .campus,
        repeatWeekdays: Set<Int> = [],
        skippedDates: Set<LocalDate> = [],
        detachedFrom: SeriesLink? = nil,
        isSample: Bool = false
    ) {
        self.id = id
        self.title = title
        self.date = date
        self.startTime = startTime
        self.endTime = endTime
        self.arrivalTime = arrivalTime
        self.arrivalDayOffset = min(1, max(-1, arrivalDayOffset))
        self.timeZoneIdentifier = timeZoneIdentifier
        self.destination = destination
        self.repeatWeekdays = repeatWeekdays.filter { (1...7).contains($0) }
        self.skippedDates = skippedDates
        self.detachedFrom = detachedFrom
        self.isSample = isSample
    }

    public var isRepeating: Bool { !repeatWeekdays.isEmpty }

    public var endsNextDay: Bool { endTime <= startTime }

    public var timeZone: TimeZone {
        TimeZone(identifier: timeZoneIdentifier) ?? ScheduleDefaults.campusTimeZone
    }

    public var calendar: Calendar { .gregorian(in: timeZone) }

    /// True when `date` is one of this activity's occurrence dates.
    public func occurs(on date: LocalDate) -> Bool {
        guard isRepeating else { return date == self.date }
        return date >= self.date
            && !skippedDates.contains(date)
            && repeatWeekdays.contains(date.weekday(in: calendar))
    }
}

extension Activity: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, title, date, startTime, endTime, arrivalTime, arrivalDayOffset, timeZoneIdentifier
        case destination, repeatWeekdays, skippedDates, detachedFrom, isSample
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            title: try container.decode(String.self, forKey: .title),
            date: try container.decode(LocalDate.self, forKey: .date),
            startTime: try container.decode(LocalTime.self, forKey: .startTime),
            endTime: try container.decode(LocalTime.self, forKey: .endTime),
            arrivalTime: try container.decode(LocalTime.self, forKey: .arrivalTime),
            arrivalDayOffset: try container.decodeIfPresent(Int.self, forKey: .arrivalDayOffset) ?? 0,
            timeZoneIdentifier: try container.decode(String.self, forKey: .timeZoneIdentifier),
            destination: try container.decode(Destination.self, forKey: .destination),
            repeatWeekdays: Set(try container.decodeIfPresent([Int].self, forKey: .repeatWeekdays) ?? []),
            skippedDates: Set(try container.decodeIfPresent([LocalDate].self, forKey: .skippedDates) ?? []),
            detachedFrom: try container.decodeIfPresent(SeriesLink.self, forKey: .detachedFrom),
            isSample: try container.decodeIfPresent(Bool.self, forKey: .isSample) ?? false
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(date, forKey: .date)
        try container.encode(startTime, forKey: .startTime)
        try container.encode(endTime, forKey: .endTime)
        try container.encode(arrivalTime, forKey: .arrivalTime)
        try container.encode(arrivalDayOffset, forKey: .arrivalDayOffset)
        try container.encode(timeZoneIdentifier, forKey: .timeZoneIdentifier)
        try container.encode(destination, forKey: .destination)
        if isRepeating {
            try container.encode(repeatWeekdays.sorted(), forKey: .repeatWeekdays)
        }
        if !skippedDates.isEmpty {
            try container.encode(skippedDates.sorted(), forKey: .skippedDates)
        }
        try container.encodeIfPresent(detachedFrom, forKey: .detachedFrom)
        if isSample {
            try container.encode(true, forKey: .isSample)
        }
    }
}
