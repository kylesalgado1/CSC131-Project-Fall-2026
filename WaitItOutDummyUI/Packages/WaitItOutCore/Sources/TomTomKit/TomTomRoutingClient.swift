import Foundation

/// Estimates car trips with TomTom Routing API v1 Calculate Route
/// (GET /routing/1/calculateRoute/{origin}:{destination}/json): arriving by a time, leaving at a
/// time, or leaving now.
public struct TomTomRoutingClient: Sendable {
    private let exchange: TomTomExchange
    private let base: URLComponents?

    /// `baseURL` defaults to https://api.tomtom.com; a proxy base may carry a path prefix.
    public init(transport: any HTTPTransport, gate: TomTomRequestGate? = nil, baseURL: URL? = nil) {
        exchange = TomTomExchange(transport: transport, gate: gate)
        base = TomTomEndpoint.base(baseURL)
    }

    /// Car, fastest, traffic considered, with the extra travel-time comparisons. The trip's time is
    /// `arriveAt` or `departAt`; leaving now sends neither, because TomTom's default departure is now.
    public func urlRequest(for query: RouteQuery, key: TomTomAPIKey) -> URLRequest? {
        var timing: [(name: String, value: String)] = []
        switch query.timing {
        case .arriveAt(let date):
            guard let text = URLText.dateTime(date) else { return nil }
            timing = [("arriveAt", text)]
        case .departAt(let date):
            guard let text = URLText.dateTime(date) else { return nil }
            timing = [("departAt", text)]
        case .departNow:
            break
        }
        let locations = URLText.location(query.origin) + ":" + URLText.location(query.destination)
        return TomTomEndpoint.request(
            base: base,
            encodedPath: "/routing/1/calculateRoute/\(locations)/json",
            query: [
                ("key", key.rawValue),
                ("travelMode", "car"),
                ("routeType", "fastest"),
                ("traffic", "true")
            ] + timing + [
                ("computeTravelTimeFor", "all"),
                ("routeRepresentation", "polyline")
            ]
        )
    }

    public func estimate(_ query: RouteQuery, key: TomTomAPIKey?, now: Date) async -> Result<RouteEstimate, TomTomFailure> {
        guard let key else { return .failure(.missingAPIKey) }
        switch query.timing {
        case .arriveAt(let date):
            guard date > now else { return .failure(.arrivalNotInFuture) }
        case .departAt(let date):
            guard date > now else { return .failure(.departureNotInFuture) }
        case .departNow:
            break
        }
        guard let request = urlRequest(for: query, key: key) else { return .failure(.invalidRequest(code: nil)) }
        return await exchange.perform(request, key: key).flatMap { data in
            guard let estimate = RouteEstimate.parse(data) else { return .failure(.unexpectedResponse) }
            return .success(estimate)
        }
    }
}
