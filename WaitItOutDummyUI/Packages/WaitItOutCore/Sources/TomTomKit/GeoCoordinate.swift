import Foundation

/// A WGS 84 latitude/longitude pair that is always finite and in range.
public struct GeoCoordinate: Hashable, Codable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init?(latitude: Double, longitude: Double) {
        guard latitude.isFinite, longitude.isFinite,
              (-90.0...90.0).contains(latitude),
              (-180.0...180.0).contains(longitude) else { return nil }
        self.latitude = latitude
        self.longitude = longitude
    }

    private init(checked latitude: Double, _ longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Always a coordinate: values are clamped into range and non-finite values become 0. For
    /// fixed coordinates written in code, such as sample places.
    public static func clamped(latitude: Double, longitude: Double) -> GeoCoordinate {
        GeoCoordinate(
            checked: latitude.isFinite ? min(90, max(-90, latitude)) : 0,
            longitude.isFinite ? min(180, max(-180, longitude)) : 0
        )
    }

    private enum CodingKeys: String, CodingKey {
        case latitude, longitude
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let latitude = try container.decode(Double.self, forKey: .latitude)
        let longitude = try container.decode(Double.self, forKey: .longitude)
        guard let coordinate = GeoCoordinate(latitude: latitude, longitude: longitude) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Coordinate is not finite or out of range.")
            )
        }
        self = coordinate
    }
}
