import Foundation

/// One position report for the vehicle, as a location source gave it. A plain value: this
/// package names no location API, so whoever owns the location source builds these.
public struct VehicleFix: Equatable, Sendable {
    /// Where the source placed the vehicle.
    public let coordinate: GeoCoordinate
    /// The radius of uncertainty in metres. A negative value marks the fix as invalid.
    public let horizontalAccuracyMeters: Double
    /// The speed in metres per second, or `nil` when the source gave none. A negative value
    /// is the usual way a source says the speed is invalid, and reads as none.
    public let speedMetersPerSecond: Double?
    /// When the position was measured.
    public let timestamp: Date

    /// A fix as the source gave it. Nothing is checked here; see `isValid`.
    public init(coordinate: GeoCoordinate, horizontalAccuracyMeters: Double, speedMetersPerSecond: Double? = nil, timestamp: Date) {
        self.coordinate = coordinate
        self.horizontalAccuracyMeters = horizontalAccuracyMeters
        self.speedMetersPerSecond = speedMetersPerSecond
        self.timestamp = timestamp
    }

    /// True when the coordinate is a real place and the accuracy is a finite number that is
    /// not negative. Anything else is ignored by the tracker.
    public var isValid: Bool {
        coordinate.isValid && horizontalAccuracyMeters.isFinite && horizontalAccuracyMeters >= 0
    }

    /// The speed in miles per hour, or `nil` when the fix has no usable speed: none given,
    /// negative, or not a number.
    public var speedMph: Double? {
        guard let speedMetersPerSecond, speedMetersPerSecond.isFinite, speedMetersPerSecond >= 0 else { return nil }
        return speedMetersPerSecond * VehicleTracker.mphPerMeterPerSecond
    }
}

/// Places the vehicle on the route (Traffic Radar contract, section 4.1). A pure state machine:
/// it takes position fixes and the current time, and answers the vehicle's progress in route
/// miles, its speed, and what is wrong with the position, if anything. It reads no clock and
/// owns no location source.
///
/// By the contract's numbers:
/// - A fix whose accuracy is worse than `weakAccuracyMeters` never moves the vehicle. Once
///   every fix has been that weak for `gracePeriod`, the problem is `lowAccuracy`; until then
///   the last good progress stands.
/// - A good fix farther from the route than `max(offRouteFloorMeters, offRouteAccuracyFactor
///   * accuracy)` does not move the vehicle either. `offRouteFixCount` of them in a row give
///   `offRoute`; one good fix on the route clears it. A fix is placed near the last progress
///   first, and on the whole route before it counts as away.
/// - With no fix yet, or none for `gracePeriod`, the problem is `noPosition`. After such a
///   silence the vehicle counts as not placed until a fix places it on the route again
///   (`isPlaced`): a weak fix, or one away from the route, does not bring the old position
///   back. A clock that reads earlier than the newest fix counts as that silence.
/// - Progress does not move backwards for less than `jitterMeters`, so a parked or slow
///   vehicle does not creep back and forth with the noise of the signal.
/// - A vehicle that moves back along the route is `offRoute` too, because the traffic was
///   asked for the other direction: after `backwardFixCount` fixes on the route in a row that
///   each moved the progress back, or once the progress has moved back `backwardMeters` in
///   all. A fix that the jitter rule held, a weak fix and a fix away from the route neither
///   count nor start the count again; any fix that moves the progress forward does.
public struct VehicleTracker: Equatable, Sendable {
    /// What is wrong with the vehicle's position.
    public enum Problem: Equatable, Hashable, Sendable, CaseIterable {
        /// No usable position yet, or none for `gracePeriod`.
        case noPosition
        /// Every fix has been too inaccurate for `gracePeriod`.
        case lowAccuracy
        /// `offRouteFixCount` fixes in a row were away from the route.
        case offRoute

        /// The reason the radar gives for unknown traffic while this problem lasts.
        public var reason: RadarUnknownReason {
            switch self {
            case .noPosition: return .noPosition
            case .lowAccuracy: return .lowAccuracy
            case .offRoute: return .offRoute
            }
        }
    }

    /// A fix with an accuracy worse than this many metres cannot place the vehicle.
    public static let weakAccuracyMeters: Double = 100
    /// How long weak fixes, or no fixes, are tolerated before the problem is reported: 20 seconds.
    public static let gracePeriod: TimeInterval = 20
    /// How many fixes in a row must be away from the route before the vehicle is off it.
    public static let offRouteFixCount: Int = 3
    /// A fix is away from the route when it is farther than this many metres from it, or
    /// farther than `offRouteAccuracyFactor` times its own accuracy when that is more.
    public static let offRouteFloorMeters: Double = 75
    /// The share of a fix's own accuracy that it may lie from the route before it is away.
    public static let offRouteAccuracyFactor: Double = 1.5
    /// Progress moves backwards only for at least this many metres along the route.
    public static let jitterMeters: Double = 30
    /// How many fixes in a row must each move the progress back before the vehicle counts as
    /// driving against the route.
    public static let backwardFixCount: Int = 3
    /// The vehicle also counts as driving against the route once the progress has moved back
    /// this many metres in all since it last moved forward.
    public static let backwardMeters: Double = 200
    /// Miles per hour in one metre per second.
    public static let mphPerMeterPerSecond: Double = 3_600 / RadarRoute.metersPerMile

    /// The route the vehicle is placed on.
    public private(set) var route: RadarRoute
    /// The vehicle's progress in route miles, or `nil` before the first fix that placed it.
    /// While a problem lasts this is the last progress that was known.
    public private(set) var progressMiles: Double?
    /// The vehicle's speed in miles per hour, or `nil` when no fix has given one or the
    /// position has gone silent.
    public private(set) var speedMph: Double?
    /// What is wrong with the position, or `nil` when the vehicle is placed on the route.
    public private(set) var problem: Problem? = .noPosition

    /// When the newest accepted fix was measured.
    private var lastFixAt: Date?
    /// When the first of the unbroken run of weak fixes was measured.
    private var weakSince: Date?
    /// How many good fixes in a row were away from the route.
    private var offRouteStreak: Int = 0
    /// True from a silence of `gracePeriod` until a fix places the vehicle on the route again.
    private var awaitingPlacement = false
    /// How many fixes in a row each moved the progress back.
    private var backwardStreak: Int = 0
    /// Where the progress stood when it began to move back, or `nil` while it does not.
    private var backwardFromMiles: Double?

    /// A tracker with no position yet on `route`.
    public init(route: RadarRoute) {
        self.route = route
    }

    /// Why traffic is unknown because of the position, or `nil` when the vehicle is placed.
    public var reason: RadarUnknownReason? {
        problem?.reason
    }

    /// The miles left on the route from the vehicle, or `nil` before the vehicle is placed.
    public var remainingMiles: Double? {
        progressMiles.map { max(0, route.totalMiles - $0) }
    }

    /// True while `progressMiles` is where a fix put the vehicle and no silence of
    /// `gracePeriod` has passed since. False before the first placing fix, and from such a
    /// silence until the next fix that places the vehicle on the route.
    public var isPlaced: Bool {
        progressMiles != nil && !awaitingPlacement
    }

    /// How far a fix of this accuracy may lie from the route before it is away from it.
    public static func offRouteLimitMeters(accuracyMeters: Double) -> Double {
        max(offRouteFloorMeters, offRouteAccuracyFactor * accuracyMeters)
    }

    /// True when `fix` alone would place a vehicle on `route`: it is valid, its accuracy is
    /// not worse than `weakAccuracyMeters`, and it lies within its off-route limit of some
    /// point of the route. The model asks this of a route it is not tracking on yet.
    public static func places(_ fix: VehicleFix, on route: RadarRoute) -> Bool {
        guard fix.isValid, fix.horizontalAccuracyMeters <= weakAccuracyMeters,
              let snap = route.snap(fix.coordinate) else { return false }
        return snap.distanceMeters <= offRouteLimitMeters(accuracyMeters: fix.horizontalAccuracyMeters)
    }

    /// Starts again on a new route. Nothing is kept from the old one: no progress, no speed,
    /// no fix, so the problem is `noPosition` until the next fix places the vehicle.
    public mutating func reset(onto route: RadarRoute) {
        self = VehicleTracker(route: route)
    }

    /// Takes one fix at `now`. An invalid fix, and a fix measured before the newest one
    /// already taken, is ignored. A fix stamped later than `now` counts as measured at `now`.
    public mutating func accept(_ fix: VehicleFix, at now: Date) {
        defer { evaluate(at: now) }
        guard fix.isValid else { return }
        noteSilence(at: now)
        let measuredAt = min(fix.timestamp, now)
        if let lastFixAt, measuredAt < lastFixAt { return }
        lastFixAt = measuredAt

        guard fix.horizontalAccuracyMeters <= Self.weakAccuracyMeters else {
            if weakSince == nil {
                weakSince = measuredAt
            }
            return
        }
        weakSince = nil
        if let speed = fix.speedMph {
            speedMph = speed
        }
        guard var snap = route.snap(fix.coordinate, near: progressMiles) else { return }
        let limit = Self.offRouteLimitMeters(accuracyMeters: fix.horizontalAccuracyMeters)
        // The stretch around the last progress is only a preference: before the fix counts
        // as away, the whole route is tried.
        if snap.distanceMeters > limit, progressMiles != nil, let whole = route.snap(fix.coordinate) {
            snap = whole
        }
        guard snap.distanceMeters <= limit else {
            offRouteStreak += 1
            return
        }
        offRouteStreak = 0
        // The first fix that places the vehicle after a silence sets the place, whichever way it
        // lies from the old progress, and starts the backward count again.
        let wasPlaced = isPlaced
        awaitingPlacement = false
        guard wasPlaced, let previous = progressMiles, snap.miles <= previous else {
            // The first placement, or a step forward: the vehicle is not moving back.
            backwardStreak = 0
            backwardFromMiles = nil
            progressMiles = snap.miles
            return
        }
        guard (previous - snap.miles) * RadarRoute.metersPerMile >= Self.jitterMeters else { return }
        backwardStreak += 1
        if backwardFromMiles == nil {
            backwardFromMiles = previous
        }
        progressMiles = snap.miles
    }

    /// Judges the position again at `now` without a new fix, so that silence turns into
    /// `noPosition` and a run of weak fixes into `lowAccuracy` when their time is up. Call it
    /// on the screen's own tick.
    public mutating func evaluate(at now: Date) {
        noteSilence(at: now)
        guard let lastFixAt else {
            problem = .noPosition
            return
        }
        if now.timeIntervalSince(lastFixAt) >= Self.gracePeriod {
            problem = .noPosition
            return
        }
        if let weakSince, now.timeIntervalSince(weakSince) >= Self.gracePeriod {
            problem = .lowAccuracy
            return
        }
        if offRouteStreak >= Self.offRouteFixCount || isMovingBack {
            problem = .offRoute
            return
        }
        problem = isPlaced ? nil : .noPosition
    }

    /// True once the progress has moved back often enough, or far enough, to say that the
    /// vehicle drives against the route.
    private var isMovingBack: Bool {
        if backwardStreak >= Self.backwardFixCount { return true }
        guard let backwardFromMiles, let progressMiles else { return false }
        return (backwardFromMiles - progressMiles) * RadarRoute.metersPerMile >= Self.backwardMeters
    }

    /// Records a silence that has lasted `gracePeriod` at `now`: the speed is unknown again
    /// and the vehicle is no longer placed. A clock that reads earlier than the newest fix
    /// is such a silence too, and the fix times before it are forgotten, because nothing
    /// measured on the old clock can be compared with the new one.
    private mutating func noteSilence(at now: Date) {
        guard let lastFixAt else { return }
        let elapsed = now.timeIntervalSince(lastFixAt)
        guard elapsed < 0 || elapsed >= Self.gracePeriod else { return }
        if elapsed < 0 {
            self.lastFixAt = nil
        }
        // A silence starts afresh: the speed, the weak-accuracy time, the count of fixes away
        // from the route and the backward count are all forgotten.
        speedMph = nil
        weakSince = nil
        offRouteStreak = 0
        backwardStreak = 0
        backwardFromMiles = nil
        awaitingPlacement = true
    }
}
