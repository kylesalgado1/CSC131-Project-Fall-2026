import Foundation

/// A rectangle in EPSG:4326 for Traffic Incident Details v5's `bbox` parameter.
public struct TrafficBoundingBox: Hashable, Sendable {
    public let minLongitude: Double
    public let minLatitude: Double
    public let maxLongitude: Double
    public let maxLatitude: Double

    /// TomTom's documented maximum bbox area.
    public static let documentedMaximumAreaSquareKilometers = 10_000.0
    /// The largest area this package will send: 10 % under the documented maximum, so a rounding
    /// difference can never reach TomTom's limit (the docs do not say what a too-large bbox returns).
    public static let maximumAreaSquareKilometers = 9_000.0
    static let earthRadius = 6_371_000.0

    /// The square around `center` that holds the circle of `radiusMeters`, within what one request may cover:
    /// see `enclosingSquare`. Nil when that square is over `maximumAreaSquareKilometers`; `TrafficAreaPlan`
    /// covers such a circle with several boxes instead.
    public static func around(_ center: GeoCoordinate, radiusMeters: Double) -> TrafficBoundingBox? {
        guard let box = enclosingSquare(around: center, radiusMeters: radiusMeters),
              box.areaSquareKilometers <= maximumAreaSquareKilometers else { return nil }
        return box
    }

    /// The square around `center` that holds the circle of `radiusMeters`, of any size: half a side is the
    /// radius, scaled by 1/cos(latitude) in longitude, then clamped to valid coordinates (a box that meets the
    /// antimeridian or a pole is cut there). Nil for a radius that is not finite and above zero, or near a
    /// pole where the longitude width explodes.
    static func enclosingSquare(around center: GeoCoordinate, radiusMeters: Double) -> TrafficBoundingBox? {
        guard radiusMeters.isFinite, radiusMeters > 0 else { return nil }
        let latitudeRadians = center.latitude * .pi / 180
        let cosine = cos(latitudeRadians)
        guard cosine >= 0.05 else { return nil }
        let latitudeDelta = radiusMeters / earthRadius * 180 / .pi
        let longitudeDelta = latitudeDelta / cosine
        return TrafficBoundingBox(
            minLongitude: max(-180, center.longitude - longitudeDelta),
            minLatitude: max(-90, center.latitude - latitudeDelta),
            maxLongitude: min(180, center.longitude + longitudeDelta),
            maxLatitude: min(90, center.latitude + latitudeDelta)
        )
    }

    /// Area on a sphere of the Earth's mean radius.
    public var areaSquareKilometers: Double {
        let width = (maxLongitude - minLongitude) * .pi / 180
        let height = sin(maxLatitude * .pi / 180) - sin(minLatitude * .pi / 180)
        return Self.earthRadius * Self.earthRadius * width * height / 1_000_000
    }

    /// `minLon,minLat,maxLon,maxLat`, the order TomTom documents.
    var parameterValue: String {
        [minLongitude, minLatitude, maxLongitude, maxLatitude].map(URLText.decimal).joined(separator: ",")
    }
}

/// One request to Traffic Incident Details about a circle around a center: it covers one box, the circle's
/// bounding square or one tile of it (see `TrafficAreaPlan`). The circle itself is applied afterwards,
/// because the API cannot filter by one.
public struct TrafficQuery: Hashable, Sendable {
    public static let metersPerMile = 1_609.344

    public let center: GeoCoordinate
    public let radiusMeters: Double
    public let boundingBox: TrafficBoundingBox

    /// One request around the whole circle. Nil when the radius is unusable or its square is too large to
    /// send in one request (see `TrafficBoundingBox.around`); `TrafficAreaPlan` splits those.
    public init?(center: GeoCoordinate, radiusMeters: Double) {
        guard let box = TrafficBoundingBox.around(center, radiusMeters: radiusMeters) else { return nil }
        self.init(center: center, radiusMeters: radiusMeters, boundingBox: box)
    }

    /// One request for one box of a plan. The plan has checked the box against the area limit.
    init(center: GeoCoordinate, radiusMeters: Double, boundingBox: TrafficBoundingBox) {
        self.center = center
        self.radiusMeters = radiusMeters
        self.boundingBox = boundingBox
    }

    public init?(center: GeoCoordinate, radiusMiles: Double) {
        self.init(center: center, radiusMeters: radiusMiles * Self.metersPerMile)
    }
}

/// Lists traffic incidents around a place with TomTom Traffic API Incident Details v5
/// (GET /traffic/services/5/incidentDetails). One request per call, counted against a small free
/// monthly quota, so callers ask rarely.
public struct TomTomTrafficClient: Sendable {
    /// The fields requested: only what `TrafficIncident` reads.
    static let fields = "{incidents{type,geometry{type,coordinates},properties{id,iconCategory,magnitudeOfDelay,"
        + "events{description,code,iconCategory},from,to,length,delay,roadNumbers,timeValidity}}}"

    private let exchange: TomTomExchange
    private let base: URLComponents?

    /// `baseURL` defaults to https://api.tomtom.com; a proxy base may carry a path prefix.
    public init(transport: any HTTPTransport, gate: TomTomRequestGate? = nil, baseURL: URL? = nil) {
        exchange = TomTomExchange(transport: transport, gate: gate)
        base = TomTomEndpoint.base(baseURL)
    }

    /// Incidents that are valid now (`timeValidityFilter=present`), described in English.
    public func urlRequest(for query: TrafficQuery, key: TomTomAPIKey) -> URLRequest? {
        TomTomEndpoint.request(
            base: base,
            encodedPath: "/traffic/services/5/incidentDetails",
            query: [
                ("key", key.rawValue),
                ("bbox", query.boundingBox.parameterValue),
                ("fields", Self.fields),
                ("language", "en-US"),
                ("timeValidityFilter", "present")
            ]
        )
    }

    /// Every usable incident in the query's bounding square, which may reach past its circle. HTTP 403
    /// is `.notPermitted` here: on this API it means the key is valid but Traffic is not enabled for it.
    public func incidents(in query: TrafficQuery, key: TomTomAPIKey?) async -> Result<[TrafficIncident], TomTomFailure> {
        guard let key else { return .failure(.missingAPIKey) }
        guard let request = urlRequest(for: query, key: key) else { return .failure(.invalidRequest(code: nil)) }
        return await exchange.perform(request, key: key, forbiddenAs: .notPermitted).flatMap { data in
            guard let incidents = TrafficIncident.parse(data) else { return .failure(.unexpectedResponse) }
            return .success(incidents)
        }
    }
}
