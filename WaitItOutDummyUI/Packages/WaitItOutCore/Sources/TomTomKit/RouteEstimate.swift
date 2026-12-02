import Foundation

/// One car trip to estimate: arriving by a time, leaving at a time, or leaving now.
public struct RouteQuery: Hashable, Sendable {
    /// When the trip happens. TomTom refuses `arriveAt` together with `departAt`, so a trip has one.
    public enum Timing: Hashable, Sendable {
        /// Arrive by this instant (TomTom `arriveAt`), such as the trip to an activity.
        case arriveAt(Date)
        /// Leave at this instant (TomTom `departAt`), such as a later trip home.
        case departAt(Date)
        /// Leave now. No time is sent, so TomTom uses its documented default departure, now.
        case departNow
    }

    public let origin: GeoCoordinate
    public let destination: GeoCoordinate
    public let timing: Timing

    public init(origin: GeoCoordinate, destination: GeoCoordinate, timing: Timing) {
        self.origin = origin
        self.destination = destination
        self.timing = timing
    }

    public init(origin: GeoCoordinate, destination: GeoCoordinate, arriveAt: Date) {
        self.init(origin: origin, destination: destination, timing: .arriveAt(arriveAt))
    }

    /// The requested arrival of an arrive-by trip; nil for a trip that leaves at a time or now.
    public var arriveAt: Date? {
        if case .arriveAt(let date) = timing { return date }
        return nil
    }

    /// The requested departure of a leave-at trip; nil for an arrive-by or leave-now trip.
    public var departAt: Date? {
        if case .departAt(let date) = timing { return date }
        return nil
    }
}

/// A validated Calculate Route answer for the first (best) route.
/// TomTom's terms forbid storing results beyond the response's cache headers, so do not persist this.
public struct RouteEstimate: Hashable, Codable, Sendable {
    /// `summary.travelTimeInSeconds`: finite, above zero, under 24 hours.
    public let travelTime: TimeInterval
    /// `summary.trafficDelayInSeconds` (delay against free flow from real-time traffic); 0 when absent.
    public let trafficDelay: TimeInterval
    public let lengthInMeters: Int
    public let departureTime: Date?
    public let arrivalTime: Date?
    /// The three comparison times requested with `computeTravelTimeFor=all`; nil when absent or invalid.
    public let noTrafficTravelTime: TimeInterval?
    public let historicTrafficTravelTime: TimeInterval?
    public let liveTrafficIncidentsTravelTime: TimeInterval?
    /// Route points from every leg, downsampled to at most `maximumPathPoints` (first and last kept).
    public let path: [GeoCoordinate]

    /// Values are taken as given; `parse` and `Decodable` are the validating paths. Callers that
    /// build an estimate themselves, such as adapters and tests, validate the travel time before use.
    public init(
        travelTime: TimeInterval,
        trafficDelay: TimeInterval,
        lengthInMeters: Int,
        departureTime: Date?,
        arrivalTime: Date?,
        noTrafficTravelTime: TimeInterval?,
        historicTrafficTravelTime: TimeInterval?,
        liveTrafficIncidentsTravelTime: TimeInterval?,
        path: [GeoCoordinate]
    ) {
        self.travelTime = travelTime
        self.trafficDelay = trafficDelay
        self.lengthInMeters = lengthInMeters
        self.departureTime = departureTime
        self.arrivalTime = arrivalTime
        self.noTrafficTravelTime = noTrafficTravelTime
        self.historicTrafficTravelTime = historicTrafficTravelTime
        self.liveTrafficIncidentsTravelTime = liveTrafficIncidentsTravelTime
        self.path = path
    }

    public static let maximumPathPoints = 400
    static let maximumTravelTime: TimeInterval = 24 * 60 * 60
    static let maximumLengthInMeters = 100_000_000
}

extension RouteEstimate {
    private enum CodingKeys: String, CodingKey {
        case travelTime, trafficDelay, lengthInMeters, departureTime, arrivalTime
        case noTrafficTravelTime, historicTrafficTravelTime, liveTrafficIncidentsTravelTime, path
    }

    /// Decoding applies the same rules as parsing, so invalid values cannot enter through `Codable`.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let travelTime = try container.decode(TimeInterval.self, forKey: .travelTime)
        let trafficDelay = try container.decode(TimeInterval.self, forKey: .trafficDelay)
        let lengthInMeters = try container.decode(Int.self, forKey: .lengthInMeters)
        let path = try container.decode([GeoCoordinate].self, forKey: .path)
        guard Self.validDuration(travelTime) != nil,
              Self.validDelay(trafficDelay) != nil,
              (0...Self.maximumLengthInMeters).contains(lengthInMeters),
              path.count <= Self.maximumPathPoints else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Route estimate values are out of range.")
            )
        }
        self.init(
            travelTime: travelTime,
            trafficDelay: trafficDelay,
            lengthInMeters: lengthInMeters,
            departureTime: try container.decodeIfPresent(Date.self, forKey: .departureTime),
            arrivalTime: try container.decodeIfPresent(Date.self, forKey: .arrivalTime),
            noTrafficTravelTime: Self.validDuration(try container.decodeIfPresent(TimeInterval.self, forKey: .noTrafficTravelTime)),
            historicTrafficTravelTime: Self.validDuration(try container.decodeIfPresent(TimeInterval.self, forKey: .historicTrafficTravelTime)),
            liveTrafficIncidentsTravelTime: Self.validDuration(
                try container.decodeIfPresent(TimeInterval.self, forKey: .liveTrafficIncidentsTravelTime)
            ),
            path: path
        )
    }

    /// Parses a Calculate Route JSON body; nil means "unexpected response".
    static func parse(_ data: Data) -> RouteEstimate? {
        guard let body = try? JSONDecoder().decode(CalculateRouteBody.self, from: data),
              let route = body.routes?.first,
              let summary = route.summary,
              let travelTime = validDuration(summary.travelTimeInSeconds),
              let trafficDelay = validDelay(summary.trafficDelayInSeconds ?? 0),
              let length = summary.lengthInMeters, length.isFinite, length >= 0,
              let lengthInMeters = Int(exactly: length.rounded()),
              lengthInMeters <= maximumLengthInMeters else { return nil }
        let points = (route.legs ?? [])
            .flatMap { $0.points ?? [] }
            .compactMap { point -> GeoCoordinate? in
                guard let latitude = point.latitude, let longitude = point.longitude else { return nil }
                return GeoCoordinate(latitude: latitude, longitude: longitude)
            }
        return RouteEstimate(
            travelTime: travelTime,
            trafficDelay: trafficDelay,
            lengthInMeters: lengthInMeters,
            departureTime: summary.departureTime.flatMap(URLText.parseDateTime),
            arrivalTime: summary.arrivalTime.flatMap(URLText.parseDateTime),
            noTrafficTravelTime: validDuration(summary.noTrafficTravelTimeInSeconds),
            historicTrafficTravelTime: validDuration(summary.historicTrafficTravelTimeInSeconds),
            liveTrafficIncidentsTravelTime: validDuration(summary.liveTrafficIncidentsTravelTimeInSeconds),
            path: downsample(points, limit: maximumPathPoints)
        )
    }

    /// Evenly spaced indices from first to last; a route never loses its endpoints.
    static func downsample(_ points: [GeoCoordinate], limit: Int) -> [GeoCoordinate] {
        guard limit >= 2, points.count > limit else { return points }
        let lastIndex = points.count - 1
        return (0..<limit).map { points[$0 * lastIndex / (limit - 1)] }
    }

    static func validDuration(_ seconds: Double?) -> TimeInterval? {
        guard let seconds, seconds.isFinite, seconds > 0, seconds < maximumTravelTime else { return nil }
        return seconds
    }

    static func validDelay(_ seconds: Double) -> TimeInterval? {
        guard seconds.isFinite, seconds >= 0, seconds < maximumTravelTime else { return nil }
        return seconds
    }
}

/// The subset of the documented Calculate Route response this package reads.
private struct CalculateRouteBody: Decodable {
    struct Route: Decodable {
        let summary: Summary?
        let legs: [Leg]?
    }

    struct Summary: Decodable {
        let lengthInMeters: Double?
        let travelTimeInSeconds: Double?
        let trafficDelayInSeconds: Double?
        let departureTime: String?
        let arrivalTime: String?
        let noTrafficTravelTimeInSeconds: Double?
        let historicTrafficTravelTimeInSeconds: Double?
        let liveTrafficIncidentsTravelTimeInSeconds: Double?
    }

    struct Leg: Decodable {
        let points: [Point]?
    }

    struct Point: Decodable {
        let latitude: Double?
        let longitude: Double?
    }

    let routes: [Route]?
}
