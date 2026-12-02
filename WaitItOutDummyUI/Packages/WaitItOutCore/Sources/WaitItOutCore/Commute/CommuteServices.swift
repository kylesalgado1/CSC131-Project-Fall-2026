import Foundation
import TomTomKit

/// Travel-time estimates. The app composes `TomTomRoutingClient`; tests inject their own.
public protocol RouteEstimating: Sendable {
    func estimate(_ query: RouteQuery, key: TomTomAPIKey?, now: Date) async -> Result<RouteEstimate, TomTomFailure>
}

/// Destination search. The app composes `TomTomSearchClient`; tests inject their own.
public protocol PlaceSearching: Sendable {
    func suggestions(for text: String, near: GeoCoordinate?, limit: Int, key: TomTomAPIKey?) async -> Result<[PlaceSuggestion], TomTomFailure>
}

/// Traffic incidents around a place. The app composes `TomTomTrafficClient`; tests inject their own.
public protocol AreaTrafficFetching: Sendable {
    func incidents(in query: TrafficQuery, key: TomTomAPIKey?) async -> Result<[TrafficIncident], TomTomFailure>
}

/// Names the municipality around a point. The app composes `TomTomReverseGeocodeClient`; tests inject their own.
public protocol NearbyCityFinding: Sendable {
    func municipality(at point: GeoCoordinate, radiusMeters: Int, key: TomTomAPIKey?) async -> Result<Municipality?, TomTomFailure>
}

/// The default when nothing is composed: answers that traffic is unavailable and sends nothing, so a
/// model built without a traffic client never reaches the network.
public struct UnconfiguredAreaTraffic: AreaTrafficFetching {
    public init() {}

    public func incidents(in query: TrafficQuery, key: TomTomAPIKey?) async -> Result<[TrafficIncident], TomTomFailure> {
        guard key != nil else { return .failure(.missingAPIKey) }
        return .failure(.serviceUnavailable(status: 503))
    }
}

/// The default when nothing is composed: answers that city names are unavailable and sends nothing.
public struct UnconfiguredCityFinding: NearbyCityFinding {
    public init() {}

    public func municipality(at point: GeoCoordinate, radiusMeters: Int, key: TomTomAPIKey?) async -> Result<Municipality?, TomTomFailure> {
        guard key != nil else { return .failure(.missingAPIKey) }
        return .failure(.serviceUnavailable(status: 503))
    }
}

extension TomTomRoutingClient: RouteEstimating {}
extension TomTomTrafficClient: AreaTrafficFetching {}
extension TomTomSearchClient: PlaceSearching {}
extension TomTomReverseGeocodeClient: NearbyCityFinding {}

extension Place {
    /// A place from a TomTom search result, keeping the result's validated coordinate and id.
    public init?(suggestion: PlaceSuggestion) {
        self.init(name: suggestion.name, address: suggestion.address, coordinate: suggestion.coordinate, tomTomID: suggestion.id)
    }
}
