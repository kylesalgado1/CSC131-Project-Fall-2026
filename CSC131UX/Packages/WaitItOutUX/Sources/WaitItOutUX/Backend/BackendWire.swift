import Foundation

/// The wire contract between the app and the team backend: JSON bodies exactly as the backend
/// sends and expects them. Internal to the package; the providers map these to the app's own
/// types explicitly, so a wire spelling never leaks into the domain. Unknown fields are
/// ignored, and every field the backend may omit is optional here and checked by the mapper.

/// Dates on the wire: ISO-8601 with a zone designator, as JavaScript's `Date.toISOString()`
/// writes them ("2026-11-20T15:30:00.000Z"). Parsing accepts them with or without fractional
/// seconds; writing always uses milliseconds and "Z".
enum BackendDate {
    static func parse(_ text: String) -> Date? {
        if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(text) {
            return date
        }
        return try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(text)
    }

    static func string(from date: Date) -> String {
        Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date)
    }
}

/// JSON coding for the wire: dates through `BackendDate`.
enum BackendJSON {
    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = BackendDate.parse(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO-8601 date with a zone designator")
            }
            return date
        }
        return decoder
    }

    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(BackendDate.string(from: date))
        }
        return encoder
    }
}

/// `{ lat, lng }`.
struct WirePoint: Codable, Equatable, Sendable {
    let lat: Double
    let lng: Double

    init(_ coordinate: GeoCoordinate) {
        lat = coordinate.latitude
        lng = coordinate.longitude
    }

    var coordinate: GeoCoordinate {
        GeoCoordinate(latitude: lat, longitude: lng)
    }
}

/// POST /verdict request. No preferences are sent: the server derives the arrive-by goal from
/// `arriveBy` and applies its own defaults.
struct WireVerdictRequest: Encodable, Sendable {
    let origin: WirePoint
    let destination: WirePoint
    let arriveBy: Date
}

/// One departure of a verdict: leave at `departAt`, arrive at `arriveAt`.
struct WireDeparture: Decodable, Sendable {
    let departAt: Date
    let arriveAt: Date
    let driveMinutes: Double?
}

struct WireDeadline: Decodable, Sendable {
    let marginMinutes: Double?
}

/// The verdict of POST /verdict. `action` and `confidence` stay strings here and are mapped
/// explicitly by `BackendCommuteProvider`.
struct WireVerdict: Decodable, Sendable {
    let action: String
    let reason: String?
    let leaveNow: WireDeparture?
    let recommended: WireDeparture?
    let lateByMinutes: Double?
    let deadline: WireDeadline?
    let confidence: String?
    let confidenceReason: String?
    let notes: [String]?
    let generatedAt: Date?
}

/// Where the backend's figures came from. Absent on servers that predate the field.
struct WireSource: Decodable, Sendable {
    let baseline: String?
    let fallback: Bool?
    let live: Bool?
}

/// POST /verdict response. `slots` is not read.
struct WireVerdictResponse: Decodable, Sendable {
    let verdict: WireVerdict
    let source: WireSource?
}

/// POST /route request.
struct WireRouteRequest: Encodable, Sendable {
    let origin: WirePoint
    let destination: WirePoint
}

/// POST /route response.
struct WireRouteResponse: Decodable, Sendable {
    struct Point: Decodable, Sendable {
        let lat: Double?
        let lng: Double?
    }

    let points: [Point]
    let distanceMiles: Double?
    let source: String?
    let fallback: Bool?
    /// Optional traffic level (absent on older servers, `null` without one). Decoded leniently:
    /// a malformed value reads as no traffic and never breaks the route.
    let traffic: WireTraffic?
    /// Optional congestion along the route for the Traffic Radar (absent on older servers,
    /// `null` when the server has none). Decoded leniently: anything that is not an object
    /// reads as no congestion and never breaks the route.
    let congestion: WireCongestion?
    /// Optional turn-by-turn directions (Traffic Radar contract, section 2.1; absent on older
    /// servers, `null` when the router gave none). Independent of traffic: a fallback route may
    /// carry them too. Decoded leniently: anything that is not an object reads as no guidance
    /// and never breaks the route.
    let guidance: WireGuidance?

    private enum CodingKeys: String, CodingKey {
        case points, distanceMiles, source, fallback, traffic, congestion, guidance
    }

    init(
        points: [Point],
        distanceMiles: Double?,
        source: String?,
        fallback: Bool?,
        traffic: WireTraffic? = nil,
        congestion: WireCongestion? = nil,
        guidance: WireGuidance? = nil
    ) {
        self.points = points
        self.distanceMiles = distanceMiles
        self.source = source
        self.fallback = fallback
        self.traffic = traffic
        self.congestion = congestion
        self.guidance = guidance
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        points = try container.decode([Point].self, forKey: .points)
        distanceMiles = try container.decodeIfPresent(Double.self, forKey: .distanceMiles)
        source = try container.decodeIfPresent(String.self, forKey: .source)
        fallback = try container.decodeIfPresent(Bool.self, forKey: .fallback)
        traffic = try? container.decodeIfPresent(WireTraffic.self, forKey: .traffic)
        congestion = try? container.decodeIfPresent(WireCongestion.self, forKey: .congestion)
        guidance = try? container.decodeIfPresent(WireGuidance.self, forKey: .guidance)
    }
}

/// `traffic` on POST /route and POST /verdict: `{ level, liveMinutes, freeFlowMinutes,
/// checkedAt, source }` or `null`. Every field is optional and read without throwing; the
/// mapper decides whether the whole reading is usable. `checkedAt` stays text here because the
/// decoder's date strategy throws on a malformed date.
struct WireTraffic: Decodable, Sendable {
    let level: String?
    let liveMinutes: Double?
    let freeFlowMinutes: Double?
    let checkedAt: String?
    let source: String?

    private enum CodingKeys: String, CodingKey {
        case level, liveMinutes, freeFlowMinutes, checkedAt, source
    }

    init(level: String?, liveMinutes: Double?, freeFlowMinutes: Double?, checkedAt: String?, source: String?) {
        self.level = level
        self.liveMinutes = liveMinutes
        self.freeFlowMinutes = freeFlowMinutes
        self.checkedAt = checkedAt
        self.source = source
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        level = try? container.decodeIfPresent(String.self, forKey: .level)
        liveMinutes = try? container.decodeIfPresent(Double.self, forKey: .liveMinutes)
        freeFlowMinutes = try? container.decodeIfPresent(Double.self, forKey: .freeFlowMinutes)
        checkedAt = try? container.decodeIfPresent(String.self, forKey: .checkedAt)
        source = try? container.decodeIfPresent(String.self, forKey: .source)
    }
}

/// `congestion` on POST /route (Traffic Radar contract, section 2): `{ checkedAt, source,
/// lengthMeters, zones, roads, minorStretches, unmarkedDelaySeconds, unmarkedLevel }` or
/// `null`. The last three are the minor-stretch extension, absent on older servers. Every
/// field is optional and read without throwing;
/// the mapper decides what is usable. `checkedAt` stays text here because the decoder's date
/// strategy throws on a malformed date. `zones` and `roads` are `nil` when the member is
/// missing or is not a list, and an element of either list that is not an object is read as an
/// element with no fields.
///
/// The two lists are read differently, because a zone must never be lost without a trace: the
/// stretch it covered would then be drawn as clear. Every element of `zones` is kept, a `null`
/// one as a zone with no fields, so the mapper sees it and reports no traffic at all. A road
/// that cannot be read only costs its own name. `minorStretches` is read like `zones`, in full
/// or not at all, because a minor stretch dropped on its own would lose its delay.
struct WireCongestion: Decodable, Sendable {
    /// One congested stretch: `{ id, startMeters, endMeters, severity, delaySeconds, roadName,
    /// direction, kind }`. Offsets are metres along the points the server sent. A minor
    /// stretch has the same members without `severity`, and is read with this shape too; any
    /// `severity` it carries is ignored.
    struct Zone: Decodable, Sendable {
        let id: String?
        let startMeters: Double?
        let endMeters: Double?
        let severity: String?
        let delaySeconds: Double?
        let roadName: String?
        let direction: String?
        let kind: String?

        private enum CodingKeys: String, CodingKey {
            case id, startMeters, endMeters, severity, delaySeconds, roadName, direction, kind
        }

        init(
            id: String? = nil,
            startMeters: Double? = nil,
            endMeters: Double? = nil,
            severity: String? = nil,
            delaySeconds: Double? = nil,
            roadName: String? = nil,
            direction: String? = nil,
            kind: String? = nil
        ) {
            self.id = id
            self.startMeters = startMeters
            self.endMeters = endMeters
            self.severity = severity
            self.delaySeconds = delaySeconds
            self.roadName = roadName
            self.direction = direction
            self.kind = kind
        }

        /// Never throws: a value that is not an object reads as a zone with no fields.
        init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            func text(_ key: CodingKeys) -> String? {
                guard let container else { return nil }
                return try? container.decodeIfPresent(String.self, forKey: key)
            }
            func number(_ key: CodingKeys) -> Double? {
                guard let container else { return nil }
                return try? container.decodeIfPresent(Double.self, forKey: key)
            }
            id = text(.id)
            startMeters = number(.startMeters)
            endMeters = number(.endMeters)
            severity = text(.severity)
            delaySeconds = number(.delaySeconds)
            roadName = text(.roadName)
            direction = text(.direction)
            kind = text(.kind)
        }
    }

    /// The name of the road the route follows over a stretch: `{ startMeters, endMeters, name }`.
    struct Road: Decodable, Sendable {
        let startMeters: Double?
        let endMeters: Double?
        let name: String?

        private enum CodingKeys: String, CodingKey {
            case startMeters, endMeters, name
        }

        init(startMeters: Double? = nil, endMeters: Double? = nil, name: String? = nil) {
            self.startMeters = startMeters
            self.endMeters = endMeters
            self.name = name
        }

        /// Never throws: a value that is not an object reads as a road with no fields.
        init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            func number(_ key: CodingKeys) -> Double? {
                guard let container else { return nil }
                return try? container.decodeIfPresent(Double.self, forKey: key)
            }
            startMeters = number(.startMeters)
            endMeters = number(.endMeters)
            if let container {
                name = try? container.decodeIfPresent(String.self, forKey: .name)
            } else {
                name = nil
            }
        }
    }

    let checkedAt: String?
    let source: String?
    let lengthMeters: Double?
    /// `nil` when the member is missing, is not a list, or could not be read to its end:
    /// traffic is then not reported. An element that is no zone is still an element here.
    let zones: [Zone]?
    /// `nil` when the member is missing or is not a list: there are then no road names.
    let roads: [Road]?
    /// `nil` when the member is missing (an older server), is not a list, or could not be read
    /// to its end. An element that is no stretch is still an element here.
    let minorStretches: [Zone]?
    /// `nil` when the member is missing or `null`, and when it is not a number.
    let unmarkedDelaySeconds: Double?
    /// `nil` when the member is missing or `null`, and when it is not text.
    let unmarkedLevel: String?
    /// True when `unmarkedDelaySeconds` or `unmarkedLevel` is present and not `null` but is not
    /// the type the contract gives it: the extension is then not readable as a whole.
    let unmarkedIsMalformed: Bool

    private enum CodingKeys: String, CodingKey {
        case checkedAt, source, lengthMeters, zones, roads, minorStretches, unmarkedDelaySeconds, unmarkedLevel
    }

    init(
        checkedAt: String?,
        source: String?,
        lengthMeters: Double?,
        zones: [Zone]?,
        roads: [Road]? = nil,
        minorStretches: [Zone]? = nil,
        unmarkedDelaySeconds: Double? = nil,
        unmarkedLevel: String? = nil,
        unmarkedIsMalformed: Bool = false
    ) {
        self.checkedAt = checkedAt
        self.source = source
        self.lengthMeters = lengthMeters
        self.zones = zones
        self.roads = roads
        self.minorStretches = minorStretches
        self.unmarkedDelaySeconds = unmarkedDelaySeconds
        self.unmarkedLevel = unmarkedLevel
        self.unmarkedIsMalformed = unmarkedIsMalformed
    }

    /// Throws only when `congestion` itself is not an object; the route reads that as none.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        checkedAt = try? container.decodeIfPresent(String.self, forKey: .checkedAt)
        source = try? container.decodeIfPresent(String.self, forKey: .source)
        lengthMeters = try? container.decodeIfPresent(Double.self, forKey: .lengthMeters)
        zones = Self.list(of: Zone.self, in: container, forKey: .zones, nullElement: Zone())
        roads = Self.list(of: Road.self, in: container, forKey: .roads, nullElement: nil)
        minorStretches = Self.list(of: Zone.self, in: container, forKey: .minorStretches, nullElement: Zone())
        let delay = Self.value(of: Double.self, in: container, forKey: .unmarkedDelaySeconds)
        let level = Self.value(of: String.self, in: container, forKey: .unmarkedLevel)
        unmarkedDelaySeconds = delay.value
        unmarkedLevel = level.value
        unmarkedIsMalformed = delay.isMalformed || level.isMalformed
    }

    /// Reads one optional member without throwing. `isMalformed` is true only when the member
    /// is present, is not `null`, and is not of `type`.
    private static func value<Value: Decodable>(
        of type: Value.Type,
        in container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> (value: Value?, isMalformed: Bool) {
        guard container.contains(key), (try? container.decodeNil(forKey: key)) == false else { return (nil, false) }
        guard let value = try? container.decode(Value.self, forKey: key) else { return (nil, true) }
        return (value, false)
    }

    /// Reads a list whose elements never fail to decode. `nil` when the member is missing,
    /// `null`, or not a list.
    ///
    /// With a `nullElement` the list is read in full or not at all: a `null` element becomes
    /// `nullElement`, and should an element fail after all, the answer is `nil`, never a list
    /// cut short. Without one the reading is lenient: a `null` element is skipped, and after
    /// a failure what was read so far is kept.
    private static func list<Element: Decodable>(
        of type: Element.Type,
        in container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys,
        nullElement: Element?
    ) -> [Element]? {
        guard var elements = try? container.nestedUnkeyedContainer(forKey: key) else { return nil }
        var result: [Element] = []
        while !elements.isAtEnd {
            let index = elements.currentIndex
            if (try? elements.decodeNil()) == true {
                // A reader that reports `null` without moving past it would never finish.
                if elements.currentIndex == index { return nullElement == nil ? result : nil }
                if let nullElement {
                    result.append(nullElement)
                }
                continue
            }
            guard let element = try? elements.decode(Element.self) else {
                return nullElement == nil ? result : nil
            }
            result.append(element)
        }
        return result
    }
}

/// `guidance` on POST /route (Traffic Radar contract, section 2.1): `{ source, lengthMeters,
/// steps }` or `null`. Every field is optional and read without throwing; the mapper decides
/// what is usable. `steps` is `nil` when the member is missing or is not a list.
///
/// Like a congestion zone, a step must never be lost without a trace: a turn dropped on its own
/// would leave the driver without it. Every element of `steps` is kept, a `null` one or one
/// that is not an object as a step with no fields, so the mapper sees it and reports no
/// guidance at all.
struct WireGuidance: Decodable, Sendable {
    /// One maneuver: `{ atMeters, maneuver, road }`. `atMeters` is metres along the points the
    /// server sent, on the same measure as `lengthMeters`.
    struct Step: Decodable, Sendable {
        let atMeters: Double?
        let maneuver: String?
        let road: String?

        private enum CodingKeys: String, CodingKey {
            case atMeters, maneuver, road
        }

        init(atMeters: Double? = nil, maneuver: String? = nil, road: String? = nil) {
            self.atMeters = atMeters
            self.maneuver = maneuver
            self.road = road
        }

        /// Never throws: a value that is not an object reads as a step with no fields, and a
        /// member of the wrong type reads as missing.
        init(from decoder: Decoder) throws {
            let container = try? decoder.container(keyedBy: CodingKeys.self)
            atMeters = container.flatMap { try? $0.decodeIfPresent(Double.self, forKey: .atMeters) }
            maneuver = container.flatMap { try? $0.decodeIfPresent(String.self, forKey: .maneuver) }
            road = container.flatMap { try? $0.decodeIfPresent(String.self, forKey: .road) }
        }
    }

    let source: String?
    let lengthMeters: Double?
    /// `nil` when the member is missing, is not a list, or could not be read to its end: there
    /// is then no guidance. An element that is no step is still an element here.
    let steps: [Step]?

    private enum CodingKeys: String, CodingKey {
        case source, lengthMeters, steps
    }

    init(source: String?, lengthMeters: Double?, steps: [Step]?) {
        self.source = source
        self.lengthMeters = lengthMeters
        self.steps = steps
    }

    /// Throws only when `guidance` itself is not an object; the route reads that as none.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try? container.decodeIfPresent(String.self, forKey: .source)
        lengthMeters = try? container.decodeIfPresent(Double.self, forKey: .lengthMeters)
        steps = Self.steps(in: container)
    }

    /// Reads `steps` in full or not at all: a `null` element becomes a step with no fields, and
    /// should an element fail after all, the answer is `nil`, never a list cut short. `nil` when
    /// the member is missing, `null`, or not a list.
    private static func steps(in container: KeyedDecodingContainer<CodingKeys>) -> [Step]? {
        guard var elements = try? container.nestedUnkeyedContainer(forKey: .steps) else { return nil }
        var result: [Step] = []
        while !elements.isAtEnd {
            let index = elements.currentIndex
            if (try? elements.decodeNil()) == true {
                // A reader that reports `null` without moving past it would never finish.
                if elements.currentIndex == index { return nil }
                result.append(Step())
                continue
            }
            guard let step = try? elements.decode(Step.self) else { return nil }
            result.append(step)
        }
        return result
    }
}

/// Every backend error: `{ "error": "snake_code", "message": "Human sentence." }`.
struct WireErrorBody: Decodable, Sendable {
    let error: String?
    let message: String?
}

// MARK: Devices and trips

/// POST /devices request.
struct WireRegisterRequest: Encodable, Sendable {
    let platform: String
}

/// The server's monitoring numbers. Every field is optional so an older server still decodes.
struct WireLimits: Decodable, Sendable {
    let planningHorizonMinutes: Double?
    let monitorLeadMinutes: Double?
    let headsUpLeadMinutes: Double?
    let meaningfulShiftMinutes: Double?
    let maxTrips: Int?
}

/// POST /devices response. The token is shown this once.
struct WireRegistration: Decodable, Sendable {
    let deviceId: String
    let token: String
    let limits: WireLimits?
}

/// PUT /devices/me/push request. `apnsToken` is always written, as `null` when there is none,
/// because the server requires the field.
struct WirePushRequest: Encodable, Sendable {
    let apnsToken: String?
    let environment: String
    let authorized: Bool

    private enum CodingKeys: String, CodingKey {
        case apnsToken
        case environment
        case authorized
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if let apnsToken {
            try container.encode(apnsToken, forKey: .apnsToken)
        } else {
            try container.encodeNil(forKey: .apnsToken)
        }
        try container.encode(environment, forKey: .environment)
        try container.encode(authorized, forKey: .authorized)
    }
}

/// Whether alerts can reach this device, as the server sees it.
struct WirePushStatus: Decodable, Sendable {
    struct Failure: Decodable, Sendable {
        let reason: String?
    }

    let configured: Bool?
    let registered: Bool?
    let authorized: Bool?
    let lastFailure: Failure?
}

/// PUT /devices/me/push response.
struct WirePushResponse: Decodable, Sendable {
    let push: WirePushStatus
}

/// Whether anything checks trips while the app is closed.
struct WireMonitorHealth: Decodable, Sendable {
    let enabled: Bool?
    let dependable: Bool?
    let lastTickAt: Date?
}

/// One trip of a snapshot, as the app sends it: only the fields the server uses. The
/// contract's optional `destinationName` and `startsAt` are never sent, because the server
/// does nothing with them.
struct WireTripInput: Encodable, Equatable, Sendable {
    let id: String
    let title: String
    let origin: WirePoint
    let destination: WirePoint
    let arriveBy: Date
    let timeZone: String
}

/// PUT /trips request: the complete set of trips the device wants monitored.
struct WireSyncRequest: Encodable, Sendable {
    let revision: Int
    let trips: [WireTripInput]
}

/// The server's recommendation for a monitored trip. `action` and `confidence` stay strings
/// here and are mapped explicitly by `BackendSession`.
struct WireRecommendation: Decodable, Sendable {
    let action: String
    let departAt: Date
    let arriveAt: Date
    let driveMinutes: Double?
    let reason: String?
    let confidence: String?
    let confidenceReason: String?
    let notes: [String]?
    let lateByMinutes: Double?
    let marginMinutes: Double?
    let evaluatedAt: Date
    let source: WireSource?
    let stale: Bool?
}

/// The last alert queued for a trip, and what became of it.
struct WireLastAlert: Decodable, Sendable {
    let kind: String?
    let status: String?
    let at: Date?
    let reason: String?
}

/// The monitoring times of one trip.
struct WireTripMonitoring: Decodable, Sendable {
    let startsAt: Date?
    let startedAt: Date?
    let headsUpAt: Date?
    let headsUpSentAt: Date?
    let leaveAlertSentAt: Date?
    let endsAt: Date?
    let nextCheckAt: Date?
    let lastAlert: WireLastAlert?
}

struct WireTripError: Decodable, Sendable {
    let code: String?
    let at: Date?
}

/// Everything the server tells about one monitored trip. `phase` stays a string here.
struct WireTripState: Decodable, Sendable {
    let id: String
    let arriveBy: Date
    let phase: String
    let recommendation: WireRecommendation?
    let noPlanReason: String?
    let planAvailableAt: Date?
    let monitoring: WireTripMonitoring?
    let lastError: WireTripError?
}

/// The answer to PUT /trips and GET /trips.
struct WireSyncResponse: Decodable, Sendable {
    let revision: Int
    let applied: Bool?
    let serverTime: Date
    let limits: WireLimits?
    let push: WirePushStatus?
    let monitor: WireMonitorHealth?
    let trips: [WireTripState]
}

/// The answer to GET /trips/:id.
struct WireTripDetail: Decodable, Sendable {
    let trip: WireTripState
}

/// POST /trips/:id/departed request: which arrival time the user left for.
struct WireDepartedRequest: Encodable, Sendable {
    let arriveBy: Date
}

/// POST /trips/:id/departed response.
struct WireDepartedResponse: Decodable, Sendable {
    let trip: WireTripState
}

/// The extra field of a 409 `revision_conflict` body: the revision the server holds.
struct WireRevisionConflict: Decodable, Sendable {
    let revision: Int?
}

/// GET /places response: `{ places: [{ id, name, address, lat, lng }] }`. Every field is
/// optional here; `BackendPlaceSearch` drops an entry it cannot use instead of failing the
/// whole answer.
struct WirePlacesResponse: Decodable, Sendable {
    struct Place: Decodable, Sendable {
        let id: String?
        let name: String?
        let address: String?
        let lat: Double?
        let lng: Double?

        private enum CodingKeys: String, CodingKey {
            case id, name, address, lat, lng
        }

        init(id: String?, name: String?, address: String?, lat: Double?, lng: Double?) {
            self.id = id
            self.name = name
            self.address = address
            self.lat = lat
            self.lng = lng
        }

        /// Lenient per field: a value of the wrong type reads as missing.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try? container.decodeIfPresent(String.self, forKey: .id)
            name = try? container.decodeIfPresent(String.self, forKey: .name)
            address = try? container.decodeIfPresent(String.self, forKey: .address)
            lat = try? container.decodeIfPresent(Double.self, forKey: .lat)
            lng = try? container.decodeIfPresent(Double.self, forKey: .lng)
        }
    }

    let places: [Place]

    private enum CodingKeys: String, CodingKey {
        case places
    }

    init(places: [Place]) {
        self.places = places
    }

    /// The list is required; an entry that is not an object reads as an empty entry, which the
    /// mapper drops.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var list = try container.nestedUnkeyedContainer(forKey: .places)
        var places: [Place] = []
        while !list.isAtEnd {
            if let place = try? list.decode(Place.self) {
                places.append(place)
            } else {
                // Skips the unreadable entry so the next one can be read.
                _ = try? list.decode(SkippedValue.self)
                places.append(Place(id: nil, name: nil, address: nil, lat: nil, lng: nil))
            }
        }
        self.places = places
    }

    /// Decodes and discards any one JSON value.
    private struct SkippedValue: Decodable {
        init(from decoder: any Decoder) throws {}
    }
}
