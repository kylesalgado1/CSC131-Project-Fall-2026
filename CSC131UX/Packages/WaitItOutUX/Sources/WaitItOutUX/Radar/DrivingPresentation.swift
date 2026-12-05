import Foundation

/// Where the driving map's camera looks (Traffic Radar contract, section 4.8): heading-up at
/// a fixed driving zoom, centred a little ahead of the vehicle so more of the road ahead is in
/// view. The zoom never changes for traffic: a slowdown beyond the visible map is told by the
/// light's words, not by zooming out. Pure; the view only converts it.
public struct DrivingCamera: Equatable, Sendable {
    /// The point the camera looks at.
    public let center: GeoCoordinate
    /// Degrees clockwise from north that point up the screen: the route's direction.
    public let heading: Double
    /// The camera's distance from `center`, in metres: the driving zoom.
    public let distanceMeters: Double
    /// The camera's tilt in degrees.
    public let pitch: Double

    /// The driving zoom: about a mile of road in view on an iPhone held upright.
    public static let distanceMeters: Double = 1_600
    /// The tilt, so the road ahead recedes as on a navigation screen.
    public static let pitch: Double = 40
    /// How far ahead of the vehicle the camera looks, in metres: enough to show more road
    /// ahead than behind, little enough that the vehicle stays above the bottom bar.
    public static let leadMeters: Double = 110
    /// How far to the right of the route the camera looks, in metres, so the route ahead runs a
    /// little left of the middle of the screen, clear of the traffic light on the right edge.
    public static let lateralMeters: Double = 70
    /// How far ahead the route's direction is read, in miles: enough to ignore a kink in the
    /// line, short enough to turn with the road.
    public static let headingLookAheadMiles: Double = 0.05

    /// A camera as given. Views take theirs from `make`.
    public init(center: GeoCoordinate, heading: Double, distanceMeters: Double, pitch: Double) {
        self.center = center
        self.heading = heading
        self.distanceMeters = distanceMeters
        self.pitch = pitch
    }

    /// The camera for a vehicle at `vehicle` heading `heading` degrees.
    public static func make(vehicle: GeoCoordinate, heading: Double) -> DrivingCamera {
        DrivingCamera(
            center: vehicle
                .moved(meters: leadMeters, bearing: heading)
                .moved(meters: lateralMeters, bearing: heading + 90),
            heading: heading,
            distanceMeters: distanceMeters,
            pitch: pitch
        )
    }
}

/// The vehicle on the driving map: where it is placed on the route and which way the road
/// runs there. Only a vehicle the tracker placed on the route has one; the device's own
/// location is never drawn.
public struct DrivingVehicle: Equatable, Sendable {
    /// The vehicle's place on the route.
    public let coordinate: GeoCoordinate
    /// The route's direction there, degrees clockwise from north.
    public let heading: Double
}

/// Everything the driving map shows while a trip is under way, as one pure value (Traffic
/// Radar contract, section 4.8). Built from the radar's presentation, so the lamp, the
/// highlights and the words all come from the same reading, plus the directions and the drive
/// time that came with the same route answer. The map places it and decides nothing.
public struct DrivingPresentation: Equatable, Sendable {
    /// The radar's presentation this is built from.
    public let radar: RadarPresentation
    /// The route to draw: the radar's route, which the highlights are measured on. `nil` while
    /// the vehicle has not been placed on it; the map then keeps its usual route line.
    public let route: RadarRoute?
    /// The coloured stretches ahead of the vehicle; empty while traffic is unknown.
    public let highlights: [DrivingHighlight]
    /// The stretches of the route ahead that no highlight covers, each a line of at least two
    /// points, drawn in the route's usual colour: past the scan distance, and the whole route
    /// ahead while traffic is unknown. With the highlights they cover the route ahead once, so
    /// no line is drawn over another and the map's drawing order cannot hide a highlight.
    public let usualRouteAhead: [[GeoCoordinate]]
    /// The vehicle, or `nil` while it is not placed on the route.
    public let vehicle: DrivingVehicle?
    /// The camera to follow with, or `nil` while there is no vehicle to follow.
    public let camera: DrivingCamera?
    /// The light and its two lines.
    public let light: DrivingLight
    /// The turn banner, or `nil` while there is no route to give directions on.
    public let instruction: DrivingInstruction?
    /// The arrival estimate, or `nil` while there is no route.
    public let arrival: DrivingArrival?
    /// The small label for traffic that is not live: "Simulated traffic" for the simulated
    /// drive, "Test traffic data" for the backend's fixture; `nil` for live traffic or none.
    public let dataLabel: String?
    /// The banner's text while there is no instruction: why, in the contract's words.
    public let waitingText: String?

    /// The label of the simulated drive's traffic.
    public static let simulatedLabel = "Simulated traffic"
    /// The label of the backend's fixture traffic.
    public static let fixtureLabel = "Test traffic data"

    /// The scan distance the highlights and the light use, in miles.
    public var scanMiles: Double {
        radar.rangeMiles
    }

    /// The presentation for a radar presentation. `guidance` and `arrivalBasis` came with the
    /// same route answer as the radar's route (or from the simulated drive); `receivedAt` is
    /// when the device received that answer. `destinationName` names the arrival.
    public static func make(
        radar: RadarPresentation,
        guidance: RouteGuidance?,
        arrivalBasis: DrivingArrival.Basis?,
        receivedAt: Date?,
        destinationName: String?,
        now: Date
    ) -> DrivingPresentation {
        let route = radar.route
        let progress = radar.progressMiles
        let roadName = route.flatMap { _ in currentRoad(at: progress, traffic: radar.traffic, guidance: guidance) }
        let vehicle: DrivingVehicle? = route.map { route in
            let coordinate = route.coordinate(atMile: progress)
            let heading = route.bearing(atMile: progress, lookAheadMiles: DrivingCamera.headingLookAheadMiles) ?? 0
            return DrivingVehicle(coordinate: coordinate, heading: heading)
        }
        let highlights = route.map {
            DrivingHighlights.make(route: $0, traffic: radar.traffic, progressMiles: progress, rangeMiles: radar.rangeMiles)
        } ?? []
        let usualRouteAhead = route.map {
            DrivingHighlights.uncovered(route: $0, by: highlights, progressMiles: progress)
        } ?? []
        let instruction = route.map {
            DrivingInstruction.make(guidance: guidance, progressMiles: progress, routeMiles: $0.totalMiles, roadName: roadName, destinationName: destinationName)
        }
        let arrival = route.map {
            DrivingArrival.make(
                basis: arrivalBasis,
                receivedAt: receivedAt,
                progressMiles: progress,
                routeMiles: $0.totalMiles,
                zones: radar.traffic.congestion?.zones,
                now: now
            )
        }
        return DrivingPresentation(
            radar: radar,
            route: route,
            highlights: highlights,
            usualRouteAhead: usualRouteAhead,
            vehicle: vehicle,
            camera: vehicle.map { DrivingCamera.make(vehicle: $0.coordinate, heading: $0.heading) },
            light: DrivingLight.make(reading: radar.reading, roadName: roadName),
            instruction: instruction,
            arrival: arrival,
            dataLabel: dataLabel(for: radar),
            waitingText: route == nil ? radar.reading.detail : nil
        )
    }

    /// The road at a route mile: the congestion's own road names first, then the road of the
    /// last direction step at or before it (the arrival step aside), whether or not that step
    /// names one. A step without a road means the road is not known: an earlier step's road is
    /// never carried onto it. `nil` when neither names one.
    static func currentRoad(at mile: Double, traffic: RadarTraffic, guidance: RouteGuidance?) -> String? {
        if let name = traffic.congestion?.roadName(atMile: mile) {
            return name
        }
        return guidance?.steps.last(where: { $0.atMiles <= mile && $0.maneuver != .arrive })?.road
    }

    /// The label for traffic that is not live, from where the congestion came from.
    static func dataLabel(for radar: RadarPresentation) -> String? {
        if radar.isSimulation { return simulatedLabel }
        switch radar.source {
        case .fixture: return fixtureLabel
        case .simulation: return simulatedLabel
        case .tomTom, .none: return nil
        }
    }
}

extension GeoCoordinate {
    /// The point `meters` away along `bearing` degrees clockwise from north, on a sphere.
    /// Longitude is kept within plus or minus 180 degrees.
    public func moved(meters: Double, bearing: Double) -> GeoCoordinate {
        let radius = 6_371_008.8
        let angular = meters / radius
        let theta = bearing * .pi / 180
        let phi1 = latitude * .pi / 180
        let lambda1 = longitude * .pi / 180
        let phi2 = asin(sin(phi1) * cos(angular) + cos(phi1) * sin(angular) * cos(theta))
        let lambda2 = lambda1 + atan2(sin(theta) * sin(angular) * cos(phi1), cos(angular) - sin(phi1) * sin(phi2))
        return GeoCoordinate(latitude: phi2 * 180 / .pi, longitude: MapCameraFit.normalized(lambda2 * 180 / .pi))
    }
}
