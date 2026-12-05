import Foundation

/// A driving route between home and campus, as a provider reported it. The Map draws it only
/// when a provider supplies one; a straight line is never presented as a route.
public struct RouteGeometry: Equatable, Sendable {
    /// What an unnamed source is called.
    public static let unknownSourceLabel = "the team backend"

    /// The path from start to end: at least two valid points.
    public let points: [GeoCoordinate]
    public let distanceMiles: Double
    /// Who planned the route: "TomTom", "OpenStreetMap (OSRM)", "Test fixture", or
    /// `unknownSourceLabel`.
    public let sourceLabel: String
    /// True when the backend's primary router failed and its fallback answered, so traffic was
    /// not considered.
    public let isFallback: Bool
    /// True for test fixture data.
    public let isFixture: Bool

    public init(points: [GeoCoordinate], distanceMiles: Double, sourceLabel: String, isFallback: Bool, isFixture: Bool) {
        self.points = points
        self.distanceMiles = distanceMiles
        self.sourceLabel = sourceLabel
        self.isFallback = isFallback
        self.isFixture = isFixture
    }

    /// The point halfway along the list of points, where the Map puts the route's label.
    public var middlePoint: GeoCoordinate? {
        points.isEmpty ? nil : points[points.count / 2]
    }
}

/// Why a route provider could not answer.
public enum RouteProviderFailure: Error, Equatable, Sendable {
    /// The server has no route feature. Asking again cannot help until the server address or
    /// the data mode changes.
    case notSupported
}

/// The route-geometry boundary. The host injects `BackendRouteProvider`; without a provider
/// the Map keeps its schematic line.
///
/// Throw `RouteProviderFailure.notSupported` when the server cannot provide routes at all, a
/// `CommuteProviderFailure` for network and service failures (the model retries the transient
/// kinds), and honor task cancellation.
///
/// `routeAnswer(from:to:)` adds the traffic reading the backend may send with the route. It has
/// a default that answers the plain route with no reading, so an implementation without
/// traffic needs only `route(from:to:)`. The model asks through `routeAnswer(from:to:)`.
public protocol RouteProviding: Sendable {
    func route(from origin: GeoCoordinate, to destination: GeoCoordinate) async throws -> RouteGeometry
    func routeAnswer(from origin: GeoCoordinate, to destination: GeoCoordinate) async throws -> RouteAnswer
}

extension RouteProviding {
    public func routeAnswer(from origin: GeoCoordinate, to destination: GeoCoordinate) async throws -> RouteAnswer {
        RouteAnswer(geometry: try await route(from: origin, to: destination), traffic: nil)
    }
}

/// What the Map shows between home and campus.
public enum RouteState: Equatable, Sendable {
    /// No route is requested: demo data mode, or no route provider. The dashed schematic line.
    case schematic
    /// A route was requested and has not arrived. The dashed schematic line meanwhile.
    case loading
    /// A provider's driving route.
    case route(RouteGeometry)
    /// The route could not be loaded. The dashed schematic line, with its schematic labels.
    case unavailable

    /// The route to draw, or `nil` when the schematic line applies.
    public var geometry: RouteGeometry? {
        if case .route(let geometry) = self { return geometry }
        return nil
    }
}

/// Words for the Map's line between home and campus and its status. Pure, so the exact
/// sentences are testable; the views only place them.
public enum MapRouteText {
    /// The label on the map for a real route: "Route via TomTom".
    public static func annotation(for route: RouteGeometry) -> String {
        "Route via \(route.sourceLabel)"
    }

    /// The route section's note for a real route: "Driving route from the team backend (TomTom),
    /// 12 mi." with ", test fixture data" for a fixture and "; fallback route, traffic not
    /// considered" for a fallback. `distance` is the already formatted road distance.
    public static func note(for route: RouteGeometry, distance: String) -> String {
        var text = "Driving route from the team backend"
        if route.sourceLabel != RouteGeometry.unknownSourceLabel {
            text += " (\(route.sourceLabel))"
        }
        text += ", \(distance)"
        if route.isFixture {
            text += ", test fixture data"
        }
        if route.isFallback {
            text += "; fallback route, traffic not considered"
        }
        return text + "."
    }

    /// The route section's note for the dashed line. `distance` is the straight-line distance.
    public static func schematicNote(distance: String) -> String {
        "The dashed line is a schematic connection, not a driving route. Straight-line distance \(distance)."
    }

    /// The route section's note while the start waits for the device's position
    /// (`WaitItOutModel.isStartPending`): no line is drawn and no route is asked.
    public static let pendingStartNote = "No route yet: the trip starts at your current location, which is not available yet."

    /// The map's spoken description while the start is pending: only the destination is shown.
    public static func pendingStartMapDescription(destination: String) -> String {
        "Map with destination \(destination). No route yet: the trip starts at your current location, which is not available yet."
    }

    /// The map's spoken description of the line between the two pins.
    public static func mapLineDescription(for state: RouteState) -> String {
        if let route = state.geometry {
            return "joined by the driving route from the team backend via \(route.sourceLabel)"
        }
        return "joined by a schematic line that is not a driving route"
    }

    /// The route section's status line. In the demo it says that nothing is looked up; with the
    /// live backend it says what comes from the backend and what the dashed line means while no
    /// route is shown. With `locatesVehicle` (`radarLocatesVehicle`) it no longer says that no
    /// device location is used: the pins are still not a position, and the Traffic Radar's
    /// use of the location is stated instead.
    /// With `startPending` only the destination is drawn and nothing is asked for the route, so
    /// the line says that instead.
    public static func status(showsBothPlaces: Bool, usesLiveBackend: Bool, route: RouteState, locatesVehicle: Bool = false, startPending: Bool = false) -> String {
        if startPending, usesLiveBackend {
            let position = showsBothPlaces ? "The destination is in view." : "Panned away from the destination."
            let location = locatesVehicle ? " " + DataSourceWording.vehicleLocationSentence : ""
            return position + " The start is your current location, which is not available yet; once it is, leave-home times and the driving route come from the team backend over the network." + location + " Map tiles need a network connection too."
        }
        let position = showsBothPlaces
            ? "Home and campus are both in view."
            : "Panned away from home and campus."
        guard usesLiveBackend else {
            return position + " Pins are the home and campus shown in the From and To bar; no device location, routing, or live traffic is used. Map tiles need a network connection; the trip summary works without them."
        }
        let line: String
        switch route {
        case .route:
            line = "Leave-home times and the driving route come from the team backend over the network."
        case .loading:
            line = "Leave-home times come from the team backend over the network. The driving route is loading; until it arrives the dashed line is only a schematic connection."
        case .unavailable:
            line = "Leave-home times come from the team backend over the network. The driving route could not be loaded, so the dashed line is only a schematic connection."
        case .schematic:
            line = "Leave-home times come from the team backend over the network. This server setup provides no driving route, so the dashed line is only a schematic connection."
        }
        let pins = locatesVehicle
            ? " Pins are the start and destination shown in the From and To bar, not your live position. " + DataSourceWording.vehicleLocationSentence + " "
            : " Pins are the home and campus shown in the From and To bar; no device location is used. "
        return position + pins + line + " Map tiles need a network connection too."
    }
}
