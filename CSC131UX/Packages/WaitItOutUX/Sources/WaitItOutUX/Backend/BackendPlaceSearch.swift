import Foundation

/// Place search through the team backend's GET /places, which asks its own search services
/// (and its list of short names such as "csus"), so no search key reaches the phone.
public struct BackendPlaceSearch: PlaceSearching {
    /// The most places one answer lists.
    public static let maximumResults = 8

    private let client: BackendClient

    public init(client: BackendClient) {
        self.client = client
    }

    public func places(matching query: String, near: GeoCoordinate?) async throws -> [PlaceSuggestion] {
        let response = try await client.places(query: query, near: near)
        return Self.suggestions(from: response)
    }

    /// Maps the wire answer. An entry without a name or a usable coordinate is dropped, an
    /// entry without an id gets one from its position, a repeated id keeps its first place,
    /// and at most `maximumResults` are kept. An empty list is "nothing matched", not a failure.
    static func suggestions(from response: WirePlacesResponse) -> [PlaceSuggestion] {
        var seen = Set<String>()
        var suggestions: [PlaceSuggestion] = []
        for (index, wire) in response.places.enumerated() {
            guard suggestions.count < maximumResults,
                  let name = wire.name, let latitude = wire.lat, let longitude = wire.lng else { continue }
            let trimmedID = wire.id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let id = trimmedID.isEmpty ? "place-\(index)" : trimmedID
            guard !seen.contains(id),
                  let suggestion = PlaceSuggestion(
                    id: id,
                    name: name,
                    address: wire.address,
                    coordinate: GeoCoordinate(latitude: latitude, longitude: longitude)
                  ) else { continue }
            seen.insert(id)
            suggestions.append(suggestion)
        }
        return suggestions
    }
}
