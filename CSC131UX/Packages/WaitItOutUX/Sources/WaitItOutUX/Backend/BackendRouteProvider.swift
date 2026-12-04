import Foundation

/// Route geometry from the team backend's POST /route.
public struct BackendRouteProvider: RouteProviding {
    private let client: BackendClient

    public init(client: BackendClient) {
        self.client = client
    }

    public func route(from origin: GeoCoordinate, to destination: GeoCoordinate) async throws -> RouteGeometry {
        let response = try await client.route(origin: origin, destination: destination)
        return try Self.geometry(from: response)
    }

    /// The route and the traffic reading the backend sent with it, if any.
    public func routeAnswer(from origin: GeoCoordinate, to destination: GeoCoordinate) async throws -> RouteAnswer {
        let response = try await client.route(origin: origin, destination: destination)
        return RouteAnswer(geometry: try Self.geometry(from: response), traffic: Self.traffic(from: response.traffic))
    }

    /// Maps the wire answer. Points that are missing a component or out of range are dropped;
    /// fewer than two usable points, or a distance that is not a finite, non-negative number,
    /// is an unreadable answer.
    static func geometry(from response: WireRouteResponse) throws -> RouteGeometry {
        let points = response.points.compactMap { point -> GeoCoordinate? in
            guard let latitude = point.lat, let longitude = point.lng else { return nil }
            let coordinate = GeoCoordinate(latitude: latitude, longitude: longitude)
            return coordinate.isValid ? coordinate : nil
        }
        guard points.count >= 2, let distance = response.distanceMiles, distance.isFinite, distance >= 0 else {
            throw CommuteProviderFailure(.invalidResponse)
        }
        let source = response.source?.lowercased()
        return RouteGeometry(
            points: points,
            distanceMiles: distance,
            sourceLabel: sourceLabel(for: source),
            isFallback: response.fallback ?? false,
            isFixture: source == "fixture"
        )
    }

    /// Maps the optional traffic reading. Anything unusable is `nil`, never an error, so a bad
    /// reading cannot cost the route: an unknown level or source, a missing or unparsable
    /// `checkedAt`, or minutes that are not finite numbers above zero.
    static func traffic(from wire: WireTraffic?) -> TrafficReading? {
        guard let wire,
              let level = trafficLevel(for: wire.level),
              let live = wire.liveMinutes, live.isFinite, live > 0,
              let freeFlow = wire.freeFlowMinutes, freeFlow.isFinite, freeFlow > 0,
              let text = wire.checkedAt, let checkedAt = BackendDate.parse(text) else {
            return nil
        }
        let isFixture: Bool
        switch wire.source?.lowercased() {
        case "tomtom":
            isFixture = false
        case "fixture":
            isFixture = true
        default:
            // An unnamed source is never presented as live traffic.
            return nil
        }
        return TrafficReading(level: level, liveMinutes: live, freeFlowMinutes: freeFlow, checkedAt: checkedAt, isFixture: isFixture)
    }

    /// The wire's level spelling, mapped explicitly. Unknown spellings are no level.
    static func trafficLevel(for spelling: String?) -> TrafficLevel? {
        switch spelling?.lowercased() {
        case "light": return .light
        case "moderate": return .moderate
        case "heavy": return .heavy
        default: return nil
        }
    }

    /// The wire's route source spelled for people. An unknown or missing source is not a failure.
    static func sourceLabel(for source: String?) -> String {
        switch source {
        case "tomtom":
            return "TomTom"
        case "osrm":
            return "OpenStreetMap (OSRM)"
        case "fixture":
            return "Test fixture"
        default:
            return RouteGeometry.unknownSourceLabel
        }
    }
}
