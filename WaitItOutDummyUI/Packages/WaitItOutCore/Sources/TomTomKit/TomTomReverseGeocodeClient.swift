import Foundation

/// A city, town, or other municipality that TomTom Reverse Geocode found near a point.
///
/// `position` is TomTom's `position` for the result. TomTom does not document it as the municipality's
/// centre, so callers use it only as a reference point and never present it as an exact centre. It is nil
/// when TomTom sent none or a value that is not a finite, in-range coordinate; the municipality is still
/// usable then.
public struct Municipality: Hashable, Sendable {
    public let name: String
    /// `countrySubdivision`, such as "CA"; nil when TomTom sent none.
    public let state: String?
    /// `countryCode`, such as "US"; nil when TomTom sent none.
    public let countryCode: String?
    public let position: GeoCoordinate?

    public init(name: String, state: String?, countryCode: String?, position: GeoCoordinate?) {
        self.name = name
        self.state = state
        self.countryCode = countryCode
        self.position = position
    }

    public static let maximumTextLength = 80

    /// What makes two results the same municipality: name, state, and country, ignoring letter case.
    public var identity: String {
        [name, state ?? "", countryCode ?? ""].map { $0.lowercased() }.joined(separator: "|")
    }

    /// "Davis, CA", or just "Davis" when TomTom sent no state.
    public var displayName: String {
        guard let state else { return name }
        return "\(name), \(state)"
    }
}

/// Finds the municipality around a point with TomTom Search API v2 Reverse Geocode
/// (GET /search/2/reverseGeocode/{lat},{lon}.json?entityType=Municipality). One request per call and one
/// result at most: TomTom's answer has no list of nearby cities, so callers ask about several points.
public struct TomTomReverseGeocodeClient: Sendable {
    /// How far from the point TomTom may look: about 4 km, enough for a probe in open land to reach a
    /// nearby town but not a distant one.
    public static let defaultRadiusMeters = 4_000
    public static let maximumRadiusMeters = 50_000

    private let exchange: TomTomExchange
    private let base: URLComponents?

    /// `baseURL` defaults to https://api.tomtom.com; a proxy base may carry a path prefix.
    public init(transport: any HTTPTransport, gate: TomTomRequestGate? = nil, baseURL: URL? = nil) {
        exchange = TomTomExchange(transport: transport, gate: gate)
        base = TomTomEndpoint.base(baseURL)
    }

    /// Nil for a radius that is not above zero. The radius is whole meters, at most `maximumRadiusMeters`.
    public func urlRequest(at point: GeoCoordinate, radiusMeters: Int, key: TomTomAPIKey) -> URLRequest? {
        guard radiusMeters > 0 else { return nil }
        return TomTomEndpoint.request(
            base: base,
            encodedPath: "/search/2/reverseGeocode/\(URLText.location(point)).json",
            query: [
                ("key", key.rawValue),
                ("entityType", "Municipality"),
                ("radius", String(min(radiusMeters, Self.maximumRadiusMeters))),
                ("language", "en-US")
            ]
        )
    }

    /// The municipality at or near `point`, or nil inside `.success` when TomTom found none: zero results is
    /// an answer, not an error.
    public func municipality(
        at point: GeoCoordinate,
        radiusMeters: Int = TomTomReverseGeocodeClient.defaultRadiusMeters,
        key: TomTomAPIKey?
    ) async -> Result<Municipality?, TomTomFailure> {
        guard let key else { return .failure(.missingAPIKey) }
        guard let request = urlRequest(at: point, radiusMeters: radiusMeters, key: key) else {
            return .failure(.invalidRequest(code: nil))
        }
        return await exchange.perform(request, key: key).flatMap { Municipality.parse($0) }
    }
}

extension Municipality {
    /// Parses a Reverse Geocode body. `.unexpectedResponse` means the body is not JSON, or has neither an
    /// `addresses` list nor a `numResults` of 0. An empty list, or `numResults` 0 without one, is "found
    /// nothing" (`.success(nil)`). TomTom sends one result at most; of several, the first with a usable name
    /// wins. A bad `position` is dropped, not the municipality.
    static func parse(_ data: Data) -> Result<Municipality?, TomTomFailure> {
        guard let body = try? JSONDecoder().decode(ReverseGeocodeBody.self, from: data) else { return .failure(.unexpectedResponse) }
        guard let addresses = body.addresses else {
            return body.summary?.numResults == 0 ? .success(nil) : .failure(.unexpectedResponse)
        }
        return .success(addresses.compactMap { $0.value?.municipality }.first)
    }

    /// "38.5449,-121.7405", with optional spaces around the comma. Nil unless both parts are finite and in range.
    static func coordinate(_ text: String?) -> GeoCoordinate? {
        guard let parts = text?.split(separator: ",", omittingEmptySubsequences: false), parts.count == 2,
              let latitude = Double(parts[0].trimmingCharacters(in: .whitespaces)),
              let longitude = Double(parts[1].trimmingCharacters(in: .whitespaces)) else { return nil }
        return GeoCoordinate(latitude: latitude, longitude: longitude)
    }

    private static func text(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maximumTextLength))
    }

    fileprivate init?(item: ReverseGeocodeBody.Item) {
        guard let address = item.address, let name = Self.text(address.municipality) else { return nil }
        self.init(
            name: name,
            state: Self.text(address.countrySubdivision),
            countryCode: Self.text(address.countryCode),
            position: Self.coordinate(item.position)
        )
    }
}

/// The subset of the documented Reverse Geocode response this package reads. Every field is optional and
/// a field of the wrong type reads as absent, so one oddity never fails the answer.
private struct ReverseGeocodeBody: Decodable {
    struct Lossy<Value: Decodable>: Decodable {
        let value: Value?

        init(from decoder: any Decoder) throws {
            value = try? Value(from: decoder)
        }
    }

    struct Summary: Decodable {
        let numResults: Int?

        private enum CodingKeys: String, CodingKey {
            case numResults
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            numResults = try? container.decodeIfPresent(Int.self, forKey: .numResults)
        }
    }

    struct Address: Decodable {
        let municipality: String?
        let countrySubdivision: String?
        let countryCode: String?

        private enum CodingKeys: String, CodingKey {
            case municipality, countrySubdivision, countryCode
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            municipality = try? container.decodeIfPresent(String.self, forKey: .municipality)
            countrySubdivision = try? container.decodeIfPresent(String.self, forKey: .countrySubdivision)
            countryCode = try? container.decodeIfPresent(String.self, forKey: .countryCode)
        }
    }

    struct Item: Decodable {
        let address: Address?
        let position: String?

        var municipality: Municipality? { Municipality(item: self) }

        private enum CodingKeys: String, CodingKey {
            case address, position
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            address = try? container.decodeIfPresent(Address.self, forKey: .address)
            position = try? container.decodeIfPresent(String.self, forKey: .position)
        }
    }

    let summary: Summary?
    let addresses: [Lossy<Item>]?

    private enum CodingKeys: String, CodingKey {
        case summary, addresses
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        summary = try? container.decodeIfPresent(Summary.self, forKey: .summary)
        addresses = try? container.decodeIfPresent([Lossy<Item>].self, forKey: .addresses)
    }
}
