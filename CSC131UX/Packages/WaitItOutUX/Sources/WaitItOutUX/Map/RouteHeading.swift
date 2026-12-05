import Foundation

/// Which way the route runs, for the vehicle drawn at its middle point. Pure, so the angles are
/// testable; the Map only rotates the supplied vehicle art (which faces up, north) by the result.
public enum RouteHeading {
    /// Initial great-circle bearing from `start` to `end` in degrees clockwise from north,
    /// in the half-open range 0 up to 360. `nil` when the two points are the same, where no
    /// direction exists.
    public static func bearing(from start: GeoCoordinate, to end: GeoCoordinate) -> Double? {
        let deltaLongitude = (end.longitude - start.longitude) * .pi / 180
        let startLatitude = start.latitude * .pi / 180
        let endLatitude = end.latitude * .pi / 180
        let east = sin(deltaLongitude) * cos(endLatitude)
        let north = cos(startLatitude) * sin(endLatitude) - sin(startLatitude) * cos(endLatitude) * cos(deltaLongitude)
        guard abs(east) > 1e-12 || abs(north) > 1e-12 else { return nil }
        return normalized(atan2(east, north) * 180 / .pi)
    }

    /// The route's direction at `RouteGeometry.middlePoint`: from the point before it to the
    /// point after it, or across the nearest pair that differs. `nil` for fewer than two
    /// points or when every neighbour is identical.
    public static func middleBearing(of points: [GeoCoordinate]) -> Double? {
        guard points.count >= 2 else { return nil }
        let middle = points.count / 2
        let candidates = [
            (max(0, middle - 1), min(points.count - 1, middle + 1)),
            (middle, min(points.count - 1, middle + 1)),
            (max(0, middle - 1), middle)
        ]
        for (from, to) in candidates where from != to {
            if let bearing = bearing(from: points[from], to: points[to]) {
                return bearing
            }
        }
        return nil
    }

    /// The on-screen rotation for art that faces up: the route's bearing less the map camera's
    /// heading, so the vehicle still follows the road when the map is rotated. 0 without a
    /// bearing.
    public static func screenRotation(bearing: Double?, cameraHeading: Double) -> Double {
        guard let bearing else { return 0 }
        let heading = cameraHeading.isFinite ? cameraHeading : 0
        return normalized(bearing - heading)
    }

    static func normalized(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }
}
