import Foundation

/// A destination candidate from TomTom search.
public struct PlaceSuggestion: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    /// The POI name, or the formatted address when the result is not a POI.
    public let name: String
    /// The formatted address; nil when it would only repeat `name`.
    public let address: String?
    public let coordinate: GeoCoordinate

    public init(id: String, name: String, address: String?, coordinate: GeoCoordinate) {
        self.id = id
        self.name = name
        self.address = address
        self.coordinate = coordinate
    }
}

/// Suggests destinations for typed text with TomTom Search API v2 Fuzzy Search in typeahead mode
/// (GET /search/2/search/{query}.json?typeahead=true).
public struct TomTomSearchClient: Sendable {
    static let minimumMeaningfulCharacters = 2
    static let maximumLimit = 100

    private let exchange: TomTomExchange
    private let base: URLComponents?

    public init(transport: any HTTPTransport, gate: TomTomRequestGate? = nil, baseURL: URL? = nil) {
        exchange = TomTomExchange(transport: transport, gate: gate)
        base = TomTomEndpoint.base(baseURL)
    }

    /// Nil for fewer than two non-space characters. The text becomes one fully percent-encoded path segment;
    /// `near` adds lat/lon without a radius, which biases ranking without filtering.
    public func urlRequest(for text: String, near: GeoCoordinate?, limit: Int, key: TomTomAPIKey) -> URLRequest? {
        guard let searchText = Self.searchText(text) else { return nil }
        var query: [(name: String, value: String)] = [
            ("key", key.rawValue),
            ("typeahead", "true"),
            ("limit", String(Self.clampedLimit(limit)))
        ]
        if let near {
            query.append(("lat", URLText.decimal(near.latitude)))
            query.append(("lon", URLText.decimal(near.longitude)))
        }
        return TomTomEndpoint.request(
            base: base,
            encodedPath: "/search/2/search/\(URLText.encode(searchText)).json",
            query: query
        )
    }

    public func suggestions(
        for text: String,
        near: GeoCoordinate?,
        limit: Int = 8,
        key: TomTomAPIKey?
    ) async -> Result<[PlaceSuggestion], TomTomFailure> {
        guard Self.searchText(text) != nil else { return .success([]) }
        guard let key else { return .failure(.missingAPIKey) }
        guard let request = urlRequest(for: text, near: near, limit: limit, key: key) else {
            return .failure(.invalidRequest(code: nil))
        }
        let limit = Self.clampedLimit(limit)
        return await exchange.perform(request, key: key).flatMap { data in
            guard let suggestions = PlaceSuggestion.parse(data, limit: limit) else { return .failure(.unexpectedResponse) }
            return .success(suggestions)
        }
    }

    static func searchText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.filter { !$0.isWhitespace }.count >= minimumMeaningfulCharacters ? trimmed : nil
    }

    static func clampedLimit(_ limit: Int) -> Int {
        min(max(limit, 1), maximumLimit)
    }
}

extension PlaceSuggestion {
    /// Skips results without an id, a usable name, or a valid position; keeps the first of any repeated id.
    static func parse(_ data: Data, limit: Int) -> [PlaceSuggestion]? {
        guard let body = try? JSONDecoder().decode(FuzzySearchBody.self, from: data) else { return nil }
        var seen = Set<String>()
        var suggestions: [PlaceSuggestion] = []
        for result in body.results.compactMap(\.value) {
            if suggestions.count >= limit { break }
            guard let id = result.id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty,
                  !seen.contains(id),
                  let position = result.position,
                  let coordinate = GeoCoordinate(latitude: position.lat, longitude: position.lon) else { continue }
            let poiName = nonEmpty(result.poi?.name)
            let freeform = nonEmpty(result.address?.freeformAddress)
            guard let name = poiName ?? freeform else { continue }
            seen.insert(id)
            suggestions.append(PlaceSuggestion(id: id, name: name, address: freeform == name ? nil : freeform, coordinate: coordinate))
        }
        return suggestions
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// The subset of the documented Fuzzy Search response this package reads. One malformed result is skipped
/// instead of failing the whole list.
private struct FuzzySearchBody: Decodable {
    struct Lossy<Value: Decodable>: Decodable {
        let value: Value?

        init(from decoder: any Decoder) throws {
            value = try? Value(from: decoder)
        }
    }

    struct Item: Decodable {
        struct POI: Decodable {
            let name: String?
        }

        struct Address: Decodable {
            let freeformAddress: String?
        }

        struct Position: Decodable {
            let lat: Double
            let lon: Double
        }

        let id: String?
        let poi: POI?
        let address: Address?
        let position: Position?
    }

    let results: [Lossy<Item>]
}
