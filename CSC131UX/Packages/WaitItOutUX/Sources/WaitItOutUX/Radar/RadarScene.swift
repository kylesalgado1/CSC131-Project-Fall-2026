import Foundation

/// Everything the radar draws (Traffic Radar contract, section 4.5), in unit coordinates that
/// do not depend on the view's size. Pure and `Equatable`, so the geometry is tested and a
/// view only scales and places what `make` returns.
///
/// The frame: the vehicle is at the origin and points up; `x` grows to the right and `y`
/// grows **up** the screen, so a view flips `y`. A point `d` miles ahead along the route lies
/// at distance `d / range` from the origin, so everything within range is inside the unit
/// circle and a marker 8.4 miles ahead always sits between the 5 and 10 mile arcs. That is
/// distance along the route, not a straight line. A point's angle is its bearing from the
/// vehicle relative to the route's heading at the vehicle, softened by `angleFactor` and kept
/// within `maximumAngleDegrees` either side; left of the heading draws left.
public struct RadarScene: Equatable, Sendable {
    /// A position in the scene's unit frame.
    public struct Point: Equatable, Sendable {
        /// To the right of the vehicle, where 1 is the radar's reach.
        public let x: Double
        /// Ahead of the vehicle, up the screen, where 1 is the radar's reach.
        public let y: Double

        /// A position in the unit frame.
        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }

        /// The vehicle's position.
        public static let origin = Point(x: 0, y: 0)

        /// The distance from the vehicle, where 1 is the radar's reach.
        public var radius: Double {
            (x * x + y * y).squareRoot()
        }

        /// The angle from straight up in degrees, positive to the right.
        public var angleDegrees: Double {
            atan2(x, y) * 180 / .pi
        }
    }

    /// One distance arc: a circle around the vehicle at a fixed number of miles.
    public struct Arc: Equatable, Sendable {
        /// The arc's distance from the vehicle in miles.
        public let miles: Double
        /// The arc's radius, where 1 is the radar's reach.
        public let radius: Double
        /// "5 mi", "0.5 mi".
        public let label: String

        /// An arc as given. Views take theirs from `RadarScene.make`.
        public init(miles: Double, radius: Double, label: String) {
            self.miles = miles
            self.radius = radius
            self.label = label
        }
    }

    /// One point of the visible route.
    public struct RoutePoint: Equatable, Sendable {
        /// Where the point is drawn.
        public let position: Point
        /// The point's route mile.
        public let miles: Double
        /// How far ahead of the vehicle the point is along the route.
        public let milesAhead: Double

        /// A route point as given. Views take theirs from `RadarScene.make`.
        public init(position: Point, miles: Double, milesAhead: Double) {
            self.position = position
            self.miles = miles
            self.milesAhead = milesAhead
        }
    }

    /// What colour a stretch of the route has.
    public enum Tone: Equatable, Hashable, Sendable, CaseIterable {
        /// Known traffic and no zone: green.
        case clear
        /// A moderate zone: yellow.
        case moderate
        /// A heavy zone: red.
        case heavy
        /// Unknown traffic: gray. Never drawn as clear.
        case unknown

        /// The stretch's colour: the existing lighting colours, and the neutral gray.
        public var tint: LightingTint {
            switch self {
            case .clear: return .green
            case .moderate: return .yellow
            case .heavy: return .red
            case .unknown: return .neutral
            }
        }

        /// The tone of a zone of this severity.
        public static func tone(for severity: CongestionSeverity) -> Tone {
            switch severity {
            case .moderate: return .moderate
            case .heavy: return .heavy
            }
        }
    }

    /// A stretch of the visible route in one colour. Neighbouring runs share the point where
    /// they meet, so the line has no gap at a zone's edge.
    public struct Run: Equatable, Sendable {
        /// The stretch's colour.
        public let tone: Tone
        /// The stretch's points in order, from the vehicle outwards.
        public let points: [RoutePoint]

        /// A run as given. Views take theirs from `RadarScene.make`.
        public init(tone: Tone, points: [RoutePoint]) {
            self.tone = tone
            self.points = points
        }
    }

    /// The diamond at the start of a zone that starts ahead within range.
    public struct Marker: Equatable, Sendable, Identifiable {
        /// The id of the zone the marker stands for.
        public let zoneID: String
        /// Where the diamond is drawn: on the route, where the zone starts.
        public let position: Point
        /// The zone's severity, which gives the diamond its colour.
        public let severity: CongestionSeverity
        /// How far ahead of the vehicle the zone starts along the route.
        public let milesAhead: Double
        /// "8.4 mi".
        public let label: String

        /// A marker as given. Views take theirs from `RadarScene.make`.
        public init(zoneID: String, position: Point, severity: CongestionSeverity, milesAhead: Double, label: String) {
            self.zoneID = zoneID
            self.position = position
            self.severity = severity
            self.milesAhead = milesAhead
            self.label = label
        }

        /// The zone's id, so a marker keeps its identity while it moves.
        public var id: String { zoneID }
    }

    /// How much of a point's relative bearing is drawn, so bends read as bends without the
    /// route leaving the radar.
    public static let angleFactor: Double = 0.65
    /// The furthest a point is drawn to either side of straight up, in degrees.
    public static let maximumAngleDegrees: Double = 45
    /// The heading looks at least this far ahead along the route, in miles.
    public static let minimumLookAheadMiles: Double = 0.03
    /// The heading looks this share of the range ahead when that is further.
    public static let lookAheadRangeShare: Double = 0.02
    /// The most points the visible route is sampled at, before the exact cuts at zone edges
    /// are added, so drawing stays cheap however dense the route is.
    public static let maximumRoutePoints: Int = 160
    /// The visible route is also sampled at this many even steps, so a route with few points
    /// still bends smoothly in the radar's frame.
    public static let evenSteps: Int = 48

    /// The range the scene is drawn at. While a change of range animates this lies between
    /// two presets.
    public let rangeMiles: Double
    /// The preset whose arcs and label are shown.
    public let arcRangeMiles: Double
    /// The route's heading at the vehicle in degrees clockwise from north, which is straight
    /// up in the scene. `nil` without a route or a direction.
    public let headingDegrees: Double?
    /// The distance arcs, nearest first. Arcs beyond `rangeMiles` are left out.
    public let arcs: [Arc]
    /// The visible route in order, from the vehicle to the range limit or the route's end.
    public let route: [RoutePoint]
    /// The same route as coloured stretches, split exactly at zone edges.
    public let runs: [Run]
    /// One marker per zone that starts ahead within range, nearest first.
    public let markers: [Marker]
    /// "25 MI TRAFFIC SCAN".
    public let rangeLabel: String

    /// A scene as given. Views take theirs from `make`.
    public init(
        rangeMiles: Double,
        arcRangeMiles: Double,
        headingDegrees: Double?,
        arcs: [Arc],
        route: [RoutePoint],
        runs: [Run],
        markers: [Marker],
        rangeLabel: String
    ) {
        self.rangeMiles = rangeMiles
        self.arcRangeMiles = arcRangeMiles
        self.headingDegrees = headingDegrees
        self.arcs = arcs
        self.route = route
        self.runs = runs
        self.markers = markers
        self.rangeLabel = rangeLabel
    }

    /// Builds the scene for a vehicle at `progressMiles`.
    ///
    /// `rangeMiles` is the range to draw at and may be any positive number, since a change of
    /// range is animated between presets. `arcRangeMiles` is the preset whose arcs and label
    /// are shown. Without a route the scene has its arcs and label only. With unknown traffic
    /// the whole route is one gray run with no markers; with known traffic it is green outside
    /// zones, yellow in a moderate zone and red in a heavy one, and where zones overlap the
    /// heavier colour shows. A zone the vehicle is in has no marker; the route under the
    /// vehicle carries its colour.
    public static func make(
        route: RadarRoute?,
        progressMiles: Double,
        rangeMiles: Double,
        arcRangeMiles: Double,
        traffic: RadarTraffic
    ) -> RadarScene {
        let arcRange = RadarRange.nearestPreset(to: arcRangeMiles)
        let range = rangeMiles.isFinite && rangeMiles > 0 ? rangeMiles : arcRange
        let arcs = RadarRange.arcs(forRange: arcRange)
            .filter { $0 <= range * (1 + 1e-9) }
            .map { Arc(miles: $0, radius: min(1, $0 / range), label: RadarText.arcLabel(miles: $0)) }
        let label = RadarText.rangeLabel(miles: arcRange)
        guard let route else {
            return RadarScene(rangeMiles: range, arcRangeMiles: arcRange, headingDegrees: nil, arcs: arcs, route: [], runs: [], markers: [], rangeLabel: label)
        }

        let progress = route.clamped(progressMiles)
        let end = min(route.totalMiles, progress + range)
        let lookAhead = max(minimumLookAheadMiles, lookAheadRangeShare * range)
        let projection = Projection(
            route: route,
            progress: progress,
            range: range,
            vehicle: route.coordinate(atMile: progress),
            heading: route.bearing(atMile: progress, lookAheadMiles: lookAhead)
        )
        let zones = traffic.congestion?.zones ?? []

        // Where the colour may change: the two ends, and every zone edge strictly between.
        var cuts = [progress, end]
        for zone in zones {
            for edge in [zone.startMiles, zone.endMiles] where edge > progress && edge < end {
                cuts.append(edge)
            }
        }
        cuts = sortedUnique(cuts)
        let points = sortedUnique(sampleMiles(route: route, from: progress, to: end) + cuts).map { projection.point(atMile: $0) }

        var runs: [Run] = []
        for index in cuts.indices.dropLast() {
            let low = cuts[index]
            let high = cuts[index + 1]
            let runTone = tone(atMile: (low + high) / 2, zones: zones, isKnown: traffic.isKnown)
            let stretch = points.filter { $0.miles >= low && $0.miles <= high }
            if let last = runs.last, last.tone == runTone {
                runs[runs.count - 1] = Run(tone: runTone, points: last.points + stretch.dropFirst())
            } else {
                runs.append(Run(tone: runTone, points: stretch))
            }
        }

        let markers = zones
            .filter { $0.startMiles > progress && $0.startMiles - progress <= range && $0.startMiles <= route.totalMiles }
            .map { zone in
                Marker(
                    zoneID: zone.id,
                    position: projection.point(atMile: zone.startMiles).position,
                    severity: zone.severity,
                    milesAhead: zone.startMiles - progress,
                    label: RadarText.shortDistance(miles: zone.startMiles - progress)
                )
            }

        return RadarScene(
            rangeMiles: range,
            arcRangeMiles: arcRange,
            headingDegrees: projection.heading,
            arcs: arcs,
            route: points,
            runs: runs,
            markers: markers,
            rangeLabel: label
        )
    }

    /// The angle a point is drawn at, in degrees from straight up and positive to the right,
    /// for its bearing relative to the heading: softened by `angleFactor` and kept within
    /// `maximumAngleDegrees`.
    public static func screenAngle(relativeBearing: Double) -> Double {
        guard relativeBearing.isFinite else { return 0 }
        return min(max(relativeBearing * angleFactor, -maximumAngleDegrees), maximumAngleDegrees)
    }

    // MARK: Parts

    /// Turns route miles into scene points for one vehicle position.
    private struct Projection {
        /// The route being drawn.
        let route: RadarRoute
        /// The vehicle's route mile.
        let progress: Double
        /// The range being drawn at, in miles.
        let range: Double
        /// Where the vehicle is.
        let vehicle: GeoCoordinate
        /// The route's heading at the vehicle, or `nil` when it has none.
        let heading: Double?

        /// The scene point of a route mile ahead of the vehicle.
        func point(atMile mile: Double) -> RoutePoint {
            let milesAhead = max(0, mile - progress)
            let radius = min(1, milesAhead / range)
            var angle = 0.0
            if let heading, let bearing = RouteHeading.bearing(from: vehicle, to: route.coordinate(atMile: mile)) {
                // The signed difference of two bearings, in -180...180.
                angle = RadarScene.screenAngle(relativeBearing: MapCameraFit.longitudeDifference(from: heading, to: bearing))
            }
            let radians = angle * .pi / 180
            return RoutePoint(
                position: Point(x: radius * sin(radians), y: radius * cos(radians)),
                miles: mile,
                milesAhead: milesAhead
            )
        }
    }

    /// The route miles the visible route is sampled at, before the cuts are added. A stretch
    /// with few route points keeps them all and adds even steps between; a dense one is
    /// sampled evenly instead, so there are never more than `maximumRoutePoints`.
    private static func sampleMiles(route: RadarRoute, from start: Double, to end: Double) -> [Double] {
        guard end > start else { return [start] }
        let span = end - start
        let own = route.points(fromMile: start, toMile: end).map(\.miles)
        if own.count > maximumRoutePoints - evenSteps {
            let steps = maximumRoutePoints - 1
            return [start] + (1..<steps).map { start + span * Double($0) / Double(steps) } + [end]
        }
        return own + (1..<evenSteps).map { start + span * Double($0) / Double(evenSteps) }
    }

    /// The values in ascending order, each once.
    private static func sortedUnique(_ values: [Double]) -> [Double] {
        var result: [Double] = []
        for value in values.sorted() where result.last != value {
            result.append(value)
        }
        return result
    }

    /// The colour of the route at a route mile: gray while traffic is unknown, otherwise the
    /// heaviest zone that covers the mile, or clear.
    private static func tone(atMile mile: Double, zones: [CongestionZone], isKnown: Bool) -> Tone {
        guard isKnown else { return .unknown }
        guard let heaviest = zones.filter({ $0.contains(mile: mile) }).map(\.severity).max() else { return .clear }
        return .tone(for: heaviest)
    }
}
