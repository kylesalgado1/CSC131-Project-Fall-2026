import Foundation

/// TomTom's `magnitudeOfDelay`: how bad an incident's delay is.
public enum TrafficMagnitude: Int, Hashable, Sendable {
    case unknown = 0
    case minor = 1
    case moderate = 2
    case major = 3
    /// Road closures and delays with no end in sight.
    case undefined = 4

    /// Order from least to most serious. `undefined` (a closure) ranks above `moderate` and below
    /// `major`, which matches how the levels built on it are ordered. Not the raw value.
    public var severityRank: Int {
        switch self {
        case .unknown: return 0
        case .minor: return 1
        case .moderate: return 2
        case .undefined: return 3
        case .major: return 4
        }
    }
}

/// TomTom's `iconCategory`. A number this package does not know is `unknown`.
public enum TrafficIncidentCategory: Int, Hashable, Sendable {
    case unknown = 0
    case accident = 1
    case fog = 2
    case dangerousConditions = 3
    case rain = 4
    case ice = 5
    case jam = 6
    case laneClosed = 7
    case roadClosed = 8
    case roadWorks = 9
    case wind = 10
    case flooding = 11
    case brokenDownVehicle = 14

    public var title: String {
        switch self {
        case .unknown: return "Traffic incident"
        case .accident: return "Accident"
        case .fog: return "Fog"
        case .dangerousConditions: return "Dangerous conditions"
        case .rain: return "Rain"
        case .ice: return "Ice"
        case .jam: return "Traffic jam"
        case .laneClosed: return "Lane closed"
        case .roadClosed: return "Road closed"
        case .roadWorks: return "Road works"
        case .wind: return "Wind"
        case .flooding: return "Flooding"
        case .brokenDownVehicle: return "Broken down vehicle"
        }
    }
}

/// One incident from Traffic Incident Details v5, validated. TomTom's terms forbid storing
/// results beyond the response's cache headers, so do not persist this.
public struct TrafficIncident: Identifiable, Hashable, Sendable {
    public let id: String
    public let magnitude: TrafficMagnitude
    public let category: TrafficIncidentCategory
    /// Seconds of delay TomTom reports; 0 when it reports none (closures carry none).
    public let delay: TimeInterval
    /// The affected stretch in meters; nil when TomTom did not say.
    public let lengthInMeters: Int?
    /// Road names or numbers such as "I-80", at most `maximumRoads`.
    public let roads: [String]
    public let from: String?
    public let to: String?
    /// The first event description TomTom sent, such as "Stationary traffic".
    public let eventDescription: String?
    /// The incident's line or point as latitude/longitude (converted from GeoJSON longitude, latitude),
    /// never empty and at most `maximumPointsPerIncident` points.
    public let geometry: [GeoCoordinate]

    public init(
        id: String,
        magnitude: TrafficMagnitude,
        category: TrafficIncidentCategory,
        delay: TimeInterval,
        lengthInMeters: Int?,
        roads: [String],
        from: String?,
        to: String?,
        eventDescription: String?,
        geometry: [GeoCoordinate]
    ) {
        self.id = id
        self.magnitude = magnitude
        self.category = category
        self.delay = delay
        self.lengthInMeters = lengthInMeters
        self.roads = roads
        self.from = from
        self.to = to
        self.eventDescription = eventDescription
        self.geometry = geometry
    }

    /// Magnitude `undefined`: TomTom's marker for road closures and delays with no end in sight.
    public var isClosure: Bool { magnitude == .undefined }

    public static let maximumIncidents = 500
    public static let maximumPointsPerIncident = 200
    public static let maximumRoads = 5
    public static let maximumTextLength = 200
    static let maximumDelay: TimeInterval = 24 * 60 * 60
    static let maximumLengthInMeters = 1_000_000.0
}

extension TrafficIncident {
    /// Parses an Incident Details body. Nil means "unexpected response": the body is not JSON or has no
    /// `incidents` list. Inside the list a missing or null field is fine, and an incident with no usable
    /// geometry, an unusable magnitude, delay, or length, or that is not an object is dropped alone.
    /// A repeated id keeps the first. Beyond `maximumIncidents` the most serious are kept, in answer order.
    static func parse(_ data: Data) -> [TrafficIncident]? {
        guard let body = try? JSONDecoder().decode(IncidentDetailsBody.self, from: data) else { return nil }
        var seen = Set<String>()
        var incidents: [TrafficIncident] = []
        for (index, feature) in body.incidents.enumerated() {
            guard let incident = feature.value?.incident(index: index), seen.insert(incident.id).inserted else { continue }
            incidents.append(incident)
        }
        return cappedToMaximum(incidents)
    }
}

/// A field that is absent or null, present but unusable, or a value.
private enum Field<Value> {
    case absent
    case invalid
    case value(Value)

    var value: Value? {
        if case .value(let value) = self { return value }
        return nil
    }
}

extension KeyedDecodingContainer {
    fileprivate func field<Value: Decodable>(_ type: Value.Type, _ key: Key) -> Field<Value> {
        guard contains(key), (try? decodeNil(forKey: key)) != true else { return .absent }
        if let value = try? decode(Value.self, forKey: key) { return .value(value) }
        return .invalid
    }
}

/// Decodes to nil instead of throwing, so one malformed element never fails its list.
private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// The subset of the documented Incident Details v5 response this package reads.
private struct IncidentDetailsBody: Decodable {
    let incidents: [Lossy<Feature>]

    struct Feature: Decodable {
        let geometry: Field<Geometry>
        let properties: Field<Properties>

        private enum CodingKeys: String, CodingKey {
            case geometry, properties
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            geometry = container.field(Geometry.self, .geometry)
            properties = container.field(Properties.self, .properties)
        }

        func incident(index: Int) -> TrafficIncident? {
            guard let points = geometry.value?.points, !points.isEmpty else { return nil }
            let properties = properties.value ?? Properties.empty
            guard properties.isUsable else { return nil }
            let event = properties.events.first { $0.description != nil } ?? properties.events.first
            return TrafficIncident(
                id: properties.id ?? "incident-\(index)",
                magnitude: properties.magnitude,
                category: properties.category ?? event?.category ?? .unknown,
                delay: properties.delay,
                lengthInMeters: properties.lengthInMeters,
                roads: properties.roads,
                from: properties.from,
                to: properties.to,
                eventDescription: event?.description,
                geometry: RouteEstimate.downsample(points, limit: TrafficIncident.maximumPointsPerIncident)
            )
        }
    }

    /// GeoJSON geometry. Only the coordinates matter: a flat `[lon, lat]` is a Point and a list of
    /// pairs a LineString; anything else yields no points.
    struct Geometry: Decodable {
        let points: [GeoCoordinate]

        private enum CodingKeys: String, CodingKey {
            case coordinates
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let shape = container.field(Shape.self, .coordinates).value
            points = (shape?.pairs ?? []).compactMap { pair in
                guard pair.count >= 2 else { return nil }
                return GeoCoordinate(latitude: pair[1], longitude: pair[0])
            }
        }
    }

    struct Shape: Decodable {
        let pairs: [[Double]]

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let point = try? container.decode([Double].self) {
                pairs = [point]
            } else {
                pairs = try container.decode([Lossy<[Double]>].self).compactMap(\.value)
            }
        }
    }

    struct Event: Decodable {
        let description: String?
        let category: TrafficIncidentCategory?

        private enum CodingKeys: String, CodingKey {
            case description, iconCategory
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            description = Properties.text(container.field(String.self, .description).value)
            category = container.field(Double.self, .iconCategory).value.flatMap(Properties.category)
        }
    }

    /// `isUsable` is false when a field that was sent has an unusable value (a magnitude that is not
    /// 0 through 4, or a delay or length that is negative, not finite, or out of range). Fields that are
    /// missing or null take their defaults.
    struct Properties: Decodable {
        let id: String?
        let magnitude: TrafficMagnitude
        let category: TrafficIncidentCategory?
        let delay: TimeInterval
        let lengthInMeters: Int?
        let roads: [String]
        let from: String?
        let to: String?
        let events: [Event]
        let isUsable: Bool

        static let empty = Properties()

        private init() {
            id = nil
            magnitude = .unknown
            category = nil
            delay = 0
            lengthInMeters = nil
            roads = []
            from = nil
            to = nil
            events = []
            isUsable = true
        }

        private enum CodingKeys: String, CodingKey {
            case id, iconCategory, magnitudeOfDelay, events, from, to, length, delay, roadNumbers
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = Self.text(container.field(String.self, .id).value)
            category = container.field(Double.self, .iconCategory).value.flatMap(Self.category)
            roads = (container.field([Lossy<String>].self, .roadNumbers).value ?? [])
                .compactMap { Self.text($0.value) }
                .prefix(TrafficIncident.maximumRoads)
                .map { $0 }
            from = Self.text(container.field(String.self, .from).value)
            to = Self.text(container.field(String.self, .to).value)
            events = (container.field([Lossy<Event>].self, .events).value ?? []).compactMap(\.value)

            let magnitude = Self.checked(container.field(Double.self, .magnitudeOfDelay), Self.magnitude)
            let delay = Self.checked(container.field(Double.self, .delay), Self.delay)
            let length = Self.checked(container.field(Double.self, .length), Self.length)
            self.magnitude = magnitude.value ?? .unknown
            self.delay = delay.value ?? 0
            lengthInMeters = length.value
            isUsable = magnitude.isUsable && delay.isUsable && length.isUsable
        }

        /// Absent or null is usable and has no value; a value is usable when `convert` accepts it; a
        /// field that was sent but is the wrong type is not usable.
        private static func checked<Value>(_ field: Field<Double>, _ convert: (Double) -> Value?) -> (value: Value?, isUsable: Bool) {
            switch field {
            case .absent: return (nil, true)
            case .invalid: return (nil, false)
            case .value(let number):
                let converted = convert(number)
                return (converted, converted != nil)
            }
        }

        /// Trimmed, non-empty, and at most `maximumTextLength` characters.
        static func text(_ text: String?) -> String? {
            guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            return String(trimmed.prefix(TrafficIncident.maximumTextLength))
        }

        static func category(_ number: Double) -> TrafficIncidentCategory? {
            guard let raw = wholeNumber(number) else { return nil }
            return TrafficIncidentCategory(rawValue: raw)
        }

        private static func wholeNumber(_ number: Double) -> Int? {
            guard number.isFinite, number == number.rounded() else { return nil }
            return Int(exactly: number)
        }

        private static func magnitude(_ number: Double) -> TrafficMagnitude? {
            wholeNumber(number).flatMap(TrafficMagnitude.init(rawValue:))
        }

        private static func delay(_ seconds: Double) -> TimeInterval? {
            guard seconds.isFinite, seconds >= 0, seconds < TrafficIncident.maximumDelay else { return nil }
            return seconds
        }

        private static func length(_ meters: Double) -> Int? {
            guard meters.isFinite, meters >= 0, meters <= TrafficIncident.maximumLengthInMeters else { return nil }
            return Int(exactly: meters.rounded())
        }
    }
}
