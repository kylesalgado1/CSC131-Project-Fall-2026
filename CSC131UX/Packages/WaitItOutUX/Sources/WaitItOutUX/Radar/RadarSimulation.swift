import Foundation

/// The simulated drive of the Traffic Radar (contract section 7.1), for development and the
/// Demo data mode only. A pure value type: it supplies a route, zones and a progress, and the
/// same engine as a real drive turns them into the reading and the scene. It reads no clock;
/// whoever shows it calls `advance` with the real seconds that passed.
///
/// Everything it yields is simulated and must be labeled `RadarText.simulationSourceNote`.
/// Its congestion carries the origin `.simulation`, never a live one.
public struct RadarSimulation: Equatable, Sendable {
    /// Which of the two fixed routes is driven.
    public enum Course: Equatable, Hashable, Sendable, CaseIterable {
        /// The 26 mile route with two zones.
        case main
        /// The 24 mile route a recalculation switches to, with one zone.
        case recalculated

        /// The route a recalculation switches to from this one.
        public var other: Course {
            switch self {
            case .main: return .recalculated
            case .recalculated: return .main
            }
        }
    }

    /// What a zone is set to. Cycling goes moderate, heavy, cleared, and round again.
    public enum ZoneSetting: Equatable, Hashable, Sendable, CaseIterable {
        /// The zone is moderate.
        case moderate
        /// The zone is heavy.
        case heavy
        /// The zone is gone: that stretch is confirmed clear.
        case cleared

        /// The setting a zone of this severity starts with.
        public init(_ severity: CongestionSeverity) {
            switch severity {
            case .moderate: self = .moderate
            case .heavy: self = .heavy
            }
        }

        /// The next setting in the cycle.
        public var next: ZoneSetting {
            switch self {
            case .moderate: return .heavy
            case .heavy: return .cleared
            case .cleared: return .moderate
            }
        }

        /// The severity the zone has, or `nil` when it is cleared.
        public var severity: CongestionSeverity? {
            switch self {
            case .moderate: return .moderate
            case .heavy: return .heavy
            case .cleared: return nil
            }
        }
    }

    // MARK: The fixed scenario

    /// The speed the drive starts with, in miles per hour.
    public static let defaultSpeedMph: Double = 60
    /// The fastest the drive can be set to, in miles per hour. The slowest is 0.
    public static let maximumSpeedMph: Double = 75
    /// How many times faster than real time the drive can run.
    public static let timeScales: [Double] = [1, 10, 30]
    /// The time scale the drive starts with, so the whole drive takes under a minute.
    public static let defaultTimeScale: Double = 30
    /// How far one step forward moves the vehicle, in miles.
    public static let stepMiles: Double = 0.5
    /// Both routes have this many points: `i` from 0 through 60.
    public static let pointCount: Int = 61
    /// The driving distance of the main route.
    public static let mainMiles: Double = 26
    /// The driving distance of the recalculated route.
    public static let recalculatedMiles: Double = 24
    /// The stamp simulated congestion carries. Never shown: the simulation's source note has
    /// no time, because nothing was checked.
    public static let checkedAt = Date(timeIntervalSinceReferenceDate: 0)

    /// The main route, from the contract's formula.
    public static let mainRoute: RadarRoute = makeRoute(.main)
    /// The recalculated route, from the contract's formula.
    public static let recalculatedRoute: RadarRoute = makeRoute(.recalculated)

    /// The main route's zones: the two of the contract's scenario table.
    public static let mainZones: [CongestionZone] = [
        CongestionZone(id: "simulation.us-50-east", startMiles: 8.4, endMiles: 10.6, severity: .moderate, delayMinutes: 6, roadName: "US-50 East", direction: .east, kind: .jam),
        CongestionZone(id: "simulation.i-80-east", startMiles: 18.2, endMiles: 21.0, severity: .heavy, delayMinutes: 18, roadName: "I-80 East", direction: .east, kind: .jam)
    ]
    /// The recalculated route's one zone.
    public static let recalculatedZones: [CongestionZone] = [
        CongestionZone(id: "simulation.business-80-east", startMiles: 4.0, endMiles: 5.5, severity: .heavy, delayMinutes: 9, roadName: "Business 80 East", direction: .east, kind: .jam)
    ]

    /// The main route's directions (iOS only, contract section 4.8): made up for the simulated
    /// drive and placed where its line bends, labeled simulated with everything else.
    public static let mainSteps: [RouteStep] = [
        RouteStep(atMiles: 0, maneuver: .depart, road: "Capitol Mall"),
        RouteStep(atMiles: 6.2, maneuver: .slightLeft, road: "Stockton Boulevard"),
        RouteStep(atMiles: 7.5, maneuver: .turnRight, road: "US-50 East"),
        RouteStep(atMiles: 17.9, maneuver: .turnLeft, road: "I-80 East"),
        RouteStep(atMiles: mainMiles, maneuver: .arrive)
    ]
    /// The recalculated route's directions, from the vehicle's place where it was recalculated.
    public static let recalculatedSteps: [RouteStep] = [
        RouteStep(atMiles: 0, maneuver: .depart, road: "Business 80 East"),
        RouteStep(atMiles: 7.5, maneuver: .keepLeft, road: "Capital City Freeway"),
        RouteStep(atMiles: recalculatedMiles, maneuver: .arrive)
    ]

    /// The point of a route for `t` from 0 at its start to 1 at its end: the contract's formula.
    public static func coordinate(of course: Course, at t: Double) -> GeoCoordinate {
        switch course {
        case .main:
            return GeoCoordinate(
                latitude: 38.5550 + 0.1400 * t + 0.0200 * sin(2 * Double.pi * t),
                longitude: -121.4500 + 0.3600 * t + 0.0300 * sin(4 * Double.pi * t)
            )
        case .recalculated:
            return GeoCoordinate(
                latitude: 38.5550 + 0.1400 * t - 0.0250 * sin(Double.pi * t),
                longitude: -121.4500 + 0.3600 * t + 0.0200 * sin(3 * Double.pi * t)
            )
        }
    }

    /// The driving distance of a route.
    public static func miles(of course: Course) -> Double {
        switch course {
        case .main: return mainMiles
        case .recalculated: return recalculatedMiles
        }
    }

    /// Builds one of the fixed routes. The formula always yields a measurable route; should
    /// that ever stop being true, the straight line between its two ends stands in, and the
    /// tests that count the points fail.
    private static func makeRoute(_ course: Course) -> RadarRoute {
        let last = pointCount - 1
        let points = (0...last).map { coordinate(of: course, at: Double($0) / Double(last)) }
        let total = miles(of: course)
        if let route = RadarRoute(points: points, totalMiles: total) {
            return route
        }
        let start = coordinate(of: course, at: 0)
        let end = coordinate(of: course, at: 1)
        return RadarRoute(measuredPoints: [start, end], mileposts: [0, total], measuredMeters: start.distance(to: end), totalMiles: total)
    }

    // MARK: State

    /// Which route is driven.
    public private(set) var course: Course = .main
    /// The vehicle's progress in route miles.
    public private(set) var progressMiles: Double = 0
    /// The speed the drive is set to, in miles per hour.
    public private(set) var speedMph: Double = RadarSimulation.defaultSpeedMph
    /// True while the drive moves when time is advanced.
    public private(set) var isRunning: Bool = false
    /// How many times faster than real time the drive runs.
    public private(set) var timeScale: Double = RadarSimulation.defaultTimeScale
    /// The range setting.
    public private(set) var rangePreference: RadarRangePreference = .automatic
    /// False while the simulation plays "traffic data unavailable".
    public private(set) var isTrafficAvailable: Bool = true
    /// False while all congestion is switched off, which is confirmed clear and not unknown.
    public private(set) var isCongestionOn: Bool = true
    /// What each zone has been cycled to, by zone id. A zone without an entry is as defined.
    public private(set) var zoneSettings: [String: ZoneSetting] = [:]

    /// A paused drive at the start of the main route, with everything at its default.
    public init() {}

    // MARK: What it yields

    /// The route being driven.
    public var route: RadarRoute {
        switch course {
        case .main: return Self.mainRoute
        case .recalculated: return Self.recalculatedRoute
        }
    }

    /// The zones of the route being driven, as defined, whatever they have been cycled to.
    public var definedZones: [CongestionZone] {
        switch course {
        case .main: return Self.mainZones
        case .recalculated: return Self.recalculatedZones
        }
    }

    /// What a zone of the route being driven is set to, or `nil` for an id that is not one.
    public func setting(ofZone id: String) -> ZoneSetting? {
        guard let zone = definedZones.first(where: { $0.id == id }) else { return nil }
        return zoneSettings[id] ?? ZoneSetting(zone.severity)
    }

    /// The directions of the route being driven, labeled simulated.
    public var guidance: RouteGuidance {
        switch course {
        case .main: return RouteGuidance(steps: Self.mainSteps, origin: .simulation)
        case .recalculated: return RouteGuidance(steps: Self.recalculatedSteps, origin: .simulation)
        }
    }

    /// The traffic the simulation yields right now: unknown with the reason `failed` while
    /// traffic data is switched to unavailable; otherwise known, with the zones as they are
    /// set, or with none while all congestion is off.
    public var traffic: RadarTraffic {
        guard isTrafficAvailable else { return .unknown(.failed) }
        let zones: [CongestionZone] = isCongestionOn
            ? definedZones.compactMap { zone in
                setting(ofZone: zone.id)?.severity.map { zone.with(severity: $0) }
            }
            : []
        return .known(RouteCongestion(zones: zones, roads: [], checkedAt: Self.checkedAt, origin: .simulation))
    }

    /// True once the vehicle has reached the end of the route.
    public var isAtEnd: Bool {
        progressMiles >= route.totalMiles
    }

    /// The miles left on the route.
    public var remainingMiles: Double {
        max(0, route.totalMiles - progressMiles)
    }

    /// The speed the vehicle is moving at right now: the set speed while running, 0 while
    /// paused. The range control follows this, so it can be used whenever the drive stands.
    public var vehicleSpeedMph: Double {
        isRunning ? speedMph : 0
    }

    /// The automatic range for the simulated speed, the miles left and the nearest zone
    /// ahead, whatever the range setting is. `current` is the last automatic pick, whose speed
    /// band is held; hand the answer back next time.
    public func automaticRange(current: RadarAutoRange?) -> RadarAutoRange {
        RadarRange.automatic(
            speedMph: vehicleSpeedMph,
            remainingMiles: remainingMiles,
            nextZoneAheadMiles: traffic.congestion?.nextZoneAheadMiles(from: progressMiles),
            current: current
        )
    }

    /// The range in use: the fixed preset, or the automatic range's miles. `current` is the
    /// last automatic pick, or `nil` when there is none.
    public func rangeMiles(current: RadarAutoRange?) -> Double {
        if let fixed = rangePreference.fixedMiles {
            return fixed
        }
        return automaticRange(current: current).rangeMiles
    }

    // MARK: Controls

    /// Starts or resumes the drive. At the end of the route it starts again from the beginning.
    public mutating func start() {
        if isAtEnd {
            progressMiles = 0
        }
        isRunning = true
    }

    /// Pauses the drive where it is.
    public mutating func pause() {
        isRunning = false
    }

    /// Returns to the scenario as defined: the start of the main route, paused, every zone as
    /// defined, congestion on and traffic data available. The speed, the time scale and the
    /// range setting are the viewer's own and are kept.
    public mutating func reset() {
        course = .main
        progressMiles = 0
        isRunning = false
        isTrafficAvailable = true
        isCongestionOn = true
        zoneSettings = [:]
    }

    /// Moves the vehicle `stepMiles` forward, running or paused.
    public mutating func stepForward() {
        move(to: progressMiles + Self.stepMiles)
    }

    /// Moves the vehicle to a route mile, kept on the route. A value that is not a number is
    /// ignored.
    public mutating func scrub(toMiles miles: Double) {
        guard !miles.isNaN else { return }
        move(to: miles)
    }

    /// Chooses Automatic or a preset.
    public mutating func setRangePreference(_ preference: RadarRangePreference) {
        rangePreference = preference
    }

    /// Cycles one zone of the route being driven: moderate, heavy, cleared, and round again.
    /// An id that is not one of its zones is ignored.
    public mutating func cycleSeverity(ofZone id: String) {
        guard let setting = setting(ofZone: id) else { return }
        zoneSettings[id] = setting.next
    }

    /// Switches all congestion on or off. Off is confirmed clear: traffic stays known.
    public mutating func setCongestion(on isOn: Bool) {
        isCongestionOn = isOn
    }

    /// Switches traffic data between available and unavailable. Unavailable is unknown.
    public mutating func setTrafficAvailable(_ isAvailable: Bool) {
        isTrafficAvailable = isAvailable
    }

    /// Recalculates the route: switches to the other route with progress 0, since a
    /// recalculated route starts at the vehicle. Whether the drive is running does not change.
    public mutating func recalculate() {
        course = course.other
        progressMiles = 0
    }

    /// Sets the speed, kept between 0 and `maximumSpeedMph`. A value that is not a number is
    /// ignored.
    public mutating func setSpeed(mph: Double) {
        guard !mph.isNaN else { return }
        speedMph = min(max(mph, 0), Self.maximumSpeedMph)
    }

    /// Sets how fast time runs. Only the values of `timeScales` are taken.
    public mutating func setTimeScale(_ scale: Double) {
        guard Self.timeScales.contains(scale) else { return }
        timeScale = scale
    }

    /// Lets `seconds` of real time pass. While running, the vehicle moves by the set speed
    /// over that time multiplied by the time scale. At the end of the route the drive stops.
    public mutating func advance(bySeconds seconds: Double) {
        guard isRunning, seconds.isFinite, seconds > 0 else { return }
        move(to: progressMiles + speedMph * (seconds * timeScale) / 3_600)
    }

    /// Puts the vehicle at a route mile, kept on the route, and stops the drive at the end.
    private mutating func move(to miles: Double) {
        progressMiles = route.clamped(miles)
        if isAtEnd {
            isRunning = false
        }
    }
}
