import Foundation

/// One route answer as the radar keeps it (Traffic Radar contract, section 4.1): the geometry,
/// the congestion that came in the same answer, and when the device received it. The three
/// always travel together, so zones from one answer are never drawn on another answer's route.
struct RadarSnapshot: Equatable, Sendable {
    /// The answer's geometry, whatever the Map still draws.
    let geometry: RouteGeometry
    /// The route measure of that geometry, or `nil` when it cannot be measured.
    let route: RadarRoute?
    /// The answer's congestion, or `nil` when traffic was not reported. Always `nil` for a
    /// fallback route, whose traffic was not considered.
    let congestion: RouteCongestion?
    /// When the device received the answer. Expiry is judged on the device clock from this
    /// or from the congestion's own check time, whichever is earlier (`isExpired(at:)`).
    let receivedAt: Date
    /// The answer's turn-by-turn directions, or `nil` when the routing service gave none.
    /// Directions are not traffic, so a fallback route keeps its own.
    let guidance: RouteGuidance?
    /// The answer's drive time with traffic, for the driving map's arrival estimate.
    let traffic: TrafficReading?

    init(answer: RouteAnswer, receivedAt: Date) {
        geometry = answer.geometry
        route = RadarRoute(geometry: answer.geometry)
        congestion = answer.geometry.isFallback ? nil : answer.congestion
        guidance = answer.guidance
        traffic = answer.traffic
        self.receivedAt = receivedAt
    }

    /// True once the answer is too old to show at `now`, or the device clock reads earlier
    /// than its receipt (`RouteCongestion.isExpired`).
    func isExpired(at now: Date) -> Bool {
        RouteCongestion.isExpired(receivedAt: receivedAt, checkedAt: congestion?.checkedAt, at: now)
    }
}

/// Where loading the route stands while the radar has no snapshot to show.
enum RadarRouteLoad: Equatable, Sendable {
    /// The first answer has not arrived.
    case loading
    /// The route could not be loaded, which includes a server without the route service.
    case failed
    /// There is no driving route to wait for.
    case noRoute

    /// The reason traffic is unknown meanwhile.
    var reason: RadarUnknownReason {
        switch self {
        case .loading: return .loading
        case .failed: return .failed
        case .noRoute: return .noRoute
        }
    }
}

/// Bookkeeping for the Traffic Radar. Not observed and never stored.
struct RadarTracking {
    /// The kind of session that is open.
    enum Session: Equatable, Sendable {
        case simulation
        case live
    }

    /// The open session, or `nil` while the radar is closed.
    var session: Session?
    /// Unique per open and close, so a position report for an earlier session is dropped.
    var token: UInt64 = 0
    /// The newest route answer for the current places, kept whether or not the radar is open,
    /// so opening it does not cost a request while that answer is fresh.
    var snapshot: RadarSnapshot?
    /// A newer answer for the same trip whose path differs from the snapshot's, held back
    /// while the vehicle is placed on the snapshot's path and not on this one. It replaces
    /// the snapshot whole when a fix lands on its path, when the snapshot is out of date, or
    /// when the radar closes. Never shown, and never mixed with the snapshot, meanwhile.
    var pendingSnapshot: RadarSnapshot?
    /// The simulated drive of a simulation session.
    var simulation: RadarSimulation?
    /// Places the vehicle on the snapshot's route in a live session.
    var tracker: VehicleTracker?
    /// The newest usable position report of the session, replayed onto a new route.
    var lastFix: VehicleFix?
    /// The location authorization as the locator last reported it.
    var authorization: VehicleLocationAuthorization = .notDetermined
    /// The voice alert policy. Fed every reading, voice on or off.
    var announcer = RadarAnnouncer()
    /// The last automatic range pick, whose speed band is held for the whole session: a new
    /// route or a new range setting does not clear it.
    var autoRange: RadarAutoRange?
    /// Whether the vehicle was moving when a speed was last known in this session
    /// (`RadarRange.isMoving`). Keeps the range locked while the speed is lost.
    var wasMoving = false
    /// When the last tick ran.
    var lastTickAt: Date?
    /// True once this session's first accurate fix was offered as the trip's start, so a
    /// trip from the current location pins its start once and never follows the vehicle.
    var hasPinnedStart = false
}

/// The Traffic Radar's state (contract in `docs/TRAFFIC_RADAR.md`): what is ahead on the
/// route while driving. The radar reports congestion a traffic service reported; it does not
/// see the road, and nothing here implies that it does.
///
/// Two kinds of session, never mixed:
/// - **Simulation**, in the Demo data mode: a `RadarSimulation`, paused at mile 0, every value
///   labeled "Simulated drive, not live traffic". No request, no location source.
/// - **Live**, on the team backend: the route answer the Map's route request already makes,
///   and the device's position from the host's `VehicleLocating`.
///
/// Rules of the live session:
/// - The moving position is used only on this device, to place the vehicle on the route the
///   app already has, and is never sent to the backend. The route is asked for the trip's
///   start and destination, so one cached answer serves the whole drive. One exception: when
///   the start follows the device's current location, the session's first accurate fix pins
///   that start once (`pinTripStartIfNeeded(with:)`), so the route begins where the trip does;
///   it is not moved again during the trip.
/// - There is no automatic re-routing. A vehicle away from the route reads "You are off the
///   planned route" and traffic is unknown until it is back on it.
/// - Location access is requested by `openRadar()` in the live mode, and again in that same
///   session when the app becomes active with the access back at "not asked", which is where
///   an access given for one use ends up (`radarAppActivityDidChange(isActive:)`). The only
///   other request is the start's: when the start follows the device's current location, the
///   Map asks while it reads the start (`refreshStartLocation()`), so the radar usually finds
///   the access already answered.
/// - The radar shows a snapshot: the geometry, the congestion and the receipt time of one
///   answer. The Map's traffic re-ask keeps its old line on screen; the radar takes the whole
///   new answer, and when its route differs the tracker starts again on it. One exception:
///   while the vehicle is placed on the snapshot's path and its newest fix is not on the new
///   answer's path, the snapshot on hand is kept whole, until it is out of date or a fix
///   lands on the new path.
/// - The voice alerts and the 30 second gap belong to the trip, not to the path: only other
///   places, or a new session, start them again.
/// - Unknown traffic is never shown as clear. Every reason that holds is handed to
///   `RadarTraffic.resolve`, and the one the contract names first is shown in words.
/// - While open, the route is asked again once the last request, whoever made it, is
///   `radarRouteInterval` old, through the Map's own request so the two never double up,
///   and that never stops for the rest of the session, whatever the last request came to.
///   Only a transient failure with no traffic on hand is retried sooner, by the
///   `DepartureRetry` backoff. A device clock that reads earlier than the last request
///   makes the next one due at once.
/// - The display is kept awake from opening to closing (`RadarDisplayWaking`).
///
/// `radarTick(at:)` is the only clock entry point; the screen calls it from a task it owns.
extension WaitItOutModel {
    /// How often the route is asked again while the radar is open: 5 minutes, the time the
    /// backend keeps one traffic answer.
    static let radarRouteInterval: TimeInterval = 5 * 60

    /// The most real time one tick lets pass in the simulation, so a tick loop that was
    /// suspended does not throw the drive forward when it resumes.
    static let radarMaximumTickSeconds: TimeInterval = 1

    // MARK: Availability and settings

    /// Whether the radar can be opened: the simulated drive in the Demo data mode; live when
    /// the team backend is in use with a route provider and a location source; otherwise
    /// unavailable, with the reason in plain words.
    public var radarAvailability: RadarAvailability {
        RadarAvailability.resolve(
            usesLiveBackend: usesLiveBackend,
            hasRouteProvider: liveBackend?.routeProvider != nil,
            hasVehicleLocator: vehicleLocator != nil
        )
    }

    /// True when the radar would read the device's position: the team backend is in use and
    /// the host supplied both a driving route and a location source. Every sentence about
    /// whether the app uses the device's location takes this, so the Demo data mode and a
    /// build without a location source keep saying, truthfully, that none is used.
    public var radarLocatesVehicle: Bool {
        radarAvailability == .live
    }

    /// True while a radar session is open.
    public var isRadarOpen: Bool {
        radarTracking.session != nil
    }

    /// The driver's range setting: Automatic by default, or a preset.
    public var radarRangePreference: RadarRangePreference {
        preferences.radarRangePreference
    }

    /// Whether voice alerts are on. Off by default.
    public var radarVoiceAlerts: Bool {
        preferences.radarVoiceAlerts
    }

    /// True when this device can speak the alerts, so the setting is worth offering.
    public var canSpeakRadarAlerts: Bool {
        radarSpeaker != nil
    }

    /// True while the range may be changed: always while the radar is closed, and while it is
    /// open only when the vehicle is stopped or no speed is known yet. On a real drive a speed
    /// that is lost after the vehicle was moving keeps the range locked, until a fix under
    /// 3 mph or a new session.
    public var canChangeRadarRange: Bool {
        switch radarTracking.session {
        case .none:
            return true
        case .simulation:
            return RadarRange.canChange(speedMph: radarTracking.simulation?.vehicleSpeedMph)
        case .live:
            return RadarRange.canChange(speedMph: radarTracking.tracker?.speedMph, wasMoving: radarTracking.wasMoving)
        }
    }

    /// Chooses Automatic or a preset and stores the choice. One setting serves the real drive
    /// and the simulated drive alike. Ignored while the vehicle moves (`canChangeRadarRange`),
    /// because the range is not changed while driving.
    public func setRadarRangePreference(_ preference: RadarRangePreference) {
        let chosen: RadarRangePreference = preference.fixedMiles.map(RadarRangePreference.fixed) ?? .automatic
        guard canChangeRadarRange, preferences.radarRangePreference != chosen else { return }
        preferences.radarRangePreference = chosen
        persistPreferences()
        updateRadar(at: currentDate())
    }

    /// Turns voice alerts on or off and stores the choice. Turning them off stops any alert
    /// being spoken. Turning them on mid-drive does not repeat alerts for zones already
    /// reported on screen, because the alert policy was kept up to date meanwhile.
    public func setRadarVoiceAlerts(_ isOn: Bool) {
        guard preferences.radarVoiceAlerts != isOn else { return }
        preferences.radarVoiceAlerts = isOn
        persistPreferences()
        if !isOn {
            radarSpeaker?.stop()
        }
        updateRadar(at: currentDate())
    }

    // MARK: Opening and closing

    /// Opens the radar. Does nothing while it is open or unavailable. From here until
    /// `closeRadar()` the display is kept awake, so a drive never needs a touch to keep the
    /// radar on screen.
    ///
    /// In the Demo data mode this starts the simulated drive, paused at mile 0. On the team
    /// backend it starts the location source, which asks the driver for location access unless
    /// the Map already did for the start, places a tracker on the route the app has, and asks for the route
    /// again only when the last request is `radarRouteInterval` old or there is none.
    public func openRadar() {
        guard radarTracking.session == nil else { return }
        let now = currentDate()
        switch radarAvailability {
        case .unavailable:
            return
        case .simulation:
            stopLocatingStart()
            beginRadarSession(.simulation, at: now)
            var simulation = RadarSimulation()
            simulation.setRangePreference(preferences.radarRangePreference)
            radarTracking.simulation = simulation
        case .live:
            guard let vehicleLocator else { return }
            // The trip's own fixes take over from the start's one-shot read.
            stopLocatingStart()
            beginRadarSession(.live, at: now)
            placeRadarTracker(at: now)
            startRadarLocator(vehicleLocator)
            refreshRadarRouteIfDue(at: now)
        }
        updateRadar(at: now)
    }

    /// Closes the radar: stops the location source and any speech, lets the display dim and
    /// lock again, and drops the session. The newest route answer stays with the Map's route,
    /// so opening again soon costs no request.
    public func closeRadar() {
        guard let session = radarTracking.session else { return }
        if session == .live {
            vehicleLocator?.stop()
        }
        radarSpeaker?.stop()
        radarDisplayWaker?.setKeptAwake(false)
        radarTracking.token &+= 1
        radarTracking.session = nil
        // The newest answer is the one kept for the next opening.
        if let pending = radarTracking.pendingSnapshot {
            radarTracking.snapshot = pending
            radarTracking.pendingSnapshot = nil
        }
        radarTracking.simulation = nil
        radarTracking.tracker = nil
        radarTracking.lastFix = nil
        radarTracking.authorization = .notDetermined
        radarTracking.announcer = RadarAnnouncer()
        radarTracking.autoRange = nil
        radarTracking.wasMoving = false
        radarTracking.lastTickAt = nil
        radarTracking.hasPinnedStart = false
        if radarPresentation != nil {
            radarPresentation = nil
        }
        if drivingPresentation != nil {
            drivingPresentation = nil
        }
        // The trip may have ended far from where it started: the start follows the device
        // again (a no-op when it does not, or outside the team backend).
        refreshStartLocation()
    }

    /// The app became active or stopped being active while the radar may be open. The screen
    /// calls it for every change of the scene phase. The display is kept awake only while the
    /// radar is open and the app is in the foreground; closed, this does nothing.
    ///
    /// On a real drive, becoming active also asks for location access again when the access
    /// is back at "not asked". That is where an access the driver gave for one use ends up
    /// once the app has been out of use, and without asking again the radar would wait for a
    /// position for the rest of the drive. Starting the location source again is what asks;
    /// the session, the route and what was announced stay as they are.
    public func radarAppActivityDidChange(isActive: Bool) {
        guard let session = radarTracking.session else { return }
        radarDisplayWaker?.setKeptAwake(isActive)
        if isActive, session == .live, let vehicleLocator, vehicleLocator.authorization == .notDetermined {
            radarTracking.authorization = .notDetermined
            startRadarLocator(vehicleLocator)
            updateRadar(at: currentDate())
        }
    }

    /// Starts the location source for the open live session, which is what asks the driver
    /// for access when they have not been asked. Its reports carry the session's token, so
    /// one that arrives after the radar closed is dropped.
    private func startRadarLocator(_ vehicleLocator: any VehicleLocating) {
        let token = radarTracking.token
        vehicleLocator.start { [weak self] event in
            self?.radarLocationDidReport(event, token: token)
        }
        // Read after starting: a locator that answers at once has already said so.
        if radarTracking.authorization == .notDetermined {
            radarTracking.authorization = vehicleLocator.authorization
        }
    }

    private func beginRadarSession(_ session: RadarTracking.Session, at now: Date) {
        radarTracking.token &+= 1
        radarTracking.session = session
        radarTracking.simulation = nil
        radarTracking.tracker = nil
        radarTracking.lastFix = nil
        radarTracking.authorization = .notDetermined
        radarTracking.announcer = RadarAnnouncer()
        radarTracking.autoRange = nil
        radarTracking.wasMoving = false
        radarTracking.lastTickAt = now
        radarTracking.hasPinnedStart = false
        radarDisplayWaker?.setKeptAwake(true)
    }

    // MARK: The clock

    /// The radar's one clock entry point. The screen calls it from a task it owns, about ten
    /// times a second for the simulated drive and once a second for a real one, with
    /// `currentDate()`. Does nothing while the radar is closed.
    ///
    /// The simulated drive advances by the real time since the last tick, at most
    /// `radarMaximumTickSeconds` of it. A real drive judges the position again, so silence
    /// and a weak signal are noticed without a new fix, lets the traffic expire
    /// `RouteCongestion.lifetime` after the earlier of its receipt and its check time, takes a
    /// held-back answer once the one on hand is out of date, and asks for the route again
    /// when that is due.
    public func radarTick(at now: Date) {
        guard let session = radarTracking.session else { return }
        let elapsed = radarTracking.lastTickAt.map { now.timeIntervalSince($0) } ?? 0
        radarTracking.lastTickAt = now
        switch session {
        case .simulation:
            if elapsed.isFinite, elapsed > 0 {
                radarTracking.simulation?.advance(bySeconds: min(elapsed, Self.radarMaximumTickSeconds))
            }
        case .live:
            adoptPendingRadarSnapshotIfOutOfDate(at: now)
            radarTracking.tracker?.evaluate(at: now)
            refreshRadarRouteIfDue(at: now)
        }
        updateRadar(at: now)
    }

    // MARK: The simulated drive's controls

    /// Starts or resumes the simulated drive. Like every control below, it does nothing
    /// outside a simulation session.
    public func startRadarSimulation() {
        radarTracking.lastTickAt = currentDate()
        changeRadarSimulation { $0.start() }
    }

    /// Pauses the simulated drive where it is.
    public func pauseRadarSimulation() {
        changeRadarSimulation { $0.pause() }
    }

    /// Returns the simulated drive to the start of the main route, paused, with every zone as
    /// defined. It is a new drive, so the voice alerts start again with it.
    public func resetRadarSimulation() {
        changeRadarSimulation(startsAgain: true) { $0.reset() }
    }

    /// Moves the simulated vehicle half a mile forward.
    public func stepRadarSimulation() {
        changeRadarSimulation { $0.stepForward() }
    }

    /// Moves the simulated vehicle to a route mile, kept on the route.
    public func scrubRadarSimulation(toMiles miles: Double) {
        changeRadarSimulation { $0.scrub(toMiles: miles) }
    }

    /// Sets the simulated speed, kept between 0 and 75 miles per hour.
    public func setRadarSimulationSpeed(mph: Double) {
        changeRadarSimulation { $0.setSpeed(mph: mph) }
    }

    /// Sets how fast simulated time runs: 1, 10 or 30 times real time.
    public func setRadarSimulationTimeScale(_ scale: Double) {
        changeRadarSimulation { $0.setTimeScale(scale) }
    }

    /// Cycles one simulated zone: moderate, heavy, cleared, and round again.
    public func cycleRadarSimulationZone(id: String) {
        changeRadarSimulation { $0.cycleSeverity(ofZone: id) }
    }

    /// Switches all simulated congestion on or off. Off is confirmed clear, not unknown.
    public func setRadarSimulationCongestion(on isOn: Bool) {
        changeRadarSimulation { $0.setCongestion(on: isOn) }
    }

    /// Switches the simulated traffic data between available and unavailable. Unavailable is
    /// unknown: no lamp, a gray route, and the reason in words.
    public func setRadarSimulationTrafficAvailable(_ isAvailable: Bool) {
        changeRadarSimulation { $0.setTrafficAvailable(isAvailable) }
    }

    /// Recalculates the simulated route: the other route, from its start. It is the same
    /// drive on another path, so what was announced and the 30 second gap are kept, as they
    /// are for a new path on a real drive.
    public func recalculateRadarSimulation() {
        changeRadarSimulation { $0.recalculate() }
    }

    /// `startsAgain` is for a new drive only: it clears what the voice alerts announced. The
    /// range's speed band is kept either way, for the whole session.
    private func changeRadarSimulation(startsAgain: Bool = false, _ change: (inout RadarSimulation) -> Void) {
        guard radarTracking.session == .simulation, var simulation = radarTracking.simulation else { return }
        change(&simulation)
        radarTracking.simulation = simulation
        if startsAgain {
            radarTracking.announcer.reset()
        }
        updateRadar(at: currentDate())
    }

    // MARK: The route (called from `WaitItOutModel+Route.swift`)

    /// The route was cleared, or is being asked for other places: nothing known about the old
    /// one is kept, so its zones are never shown on the next route. It is a new trip, so the
    /// voice alerts start again as well.
    func radarRouteDidReset() {
        radarTracking.snapshot = nil
        radarTracking.pendingSnapshot = nil
        guard radarTracking.session == .live else { return }
        let now = currentDate()
        radarTracking.announcer.reset()
        placeRadarTracker(at: now)
        updateRadar(at: now)
    }

    /// A route answer arrived, for the Map's route or for a traffic re-ask alike. The radar
    /// takes the whole answer as its snapshot, and when its route differs from the one the
    /// vehicle was being placed on, the tracker starts again on the new one.
    ///
    /// One answer is held back instead (contract section 4.1): a different path for the same
    /// trip, while the vehicle is placed on the path on hand and its newest fix is not on the
    /// new one. The driver is on the road the radar shows, and the traffic on hand is still
    /// current for it; taking the new answer would read "off the planned route" to a driver
    /// who never left it. See `adoptPendingRadarSnapshotIfOutOfDate(at:)` and
    /// `radarLocationDidReport(_:token:)` for when the held-back answer is taken.
    func radarDidReceive(_ answer: RouteAnswer, receivedAt: Date) {
        let snapshot = RadarSnapshot(answer: answer, receivedAt: receivedAt)
        guard radarTracking.session == .live else {
            radarTracking.snapshot = snapshot
            radarTracking.pendingSnapshot = nil
            return
        }
        radarTracking.tracker?.evaluate(at: receivedAt)
        if radarKeepsSnapshotOnHand(insteadOf: snapshot, at: receivedAt) {
            radarTracking.pendingSnapshot = snapshot
        } else {
            adoptRadarSnapshot(snapshot, at: receivedAt)
        }
        updateRadar(at: receivedAt)
    }

    /// A route request failed. A snapshot the radar already has stays until it is out of date.
    func radarRouteDidFail() {
        guard radarTracking.session == .live else { return }
        updateRadar(at: currentDate())
    }

    /// True when `newer` must wait: the snapshot on hand is not out of date, the vehicle is
    /// placed on its route with nothing wrong with the position, `newer` has another route,
    /// and the newest position report does not place the vehicle on that one.
    private func radarKeepsSnapshotOnHand(insteadOf newer: RadarSnapshot, at now: Date) -> Bool {
        guard let held = radarTracking.snapshot, let heldRoute = held.route, heldRoute != newer.route,
              !held.isExpired(at: now),
              let tracker = radarTracking.tracker, tracker.route == heldRoute,
              tracker.isPlaced, tracker.reason == nil else {
            return false
        }
        guard let newRoute = newer.route, let fix = radarTracking.lastFix else { return true }
        return !VehicleTracker.places(fix, on: newRoute)
    }

    /// Makes `snapshot` the one on show, whole. The tracker starts again when the route is
    /// another one; an answer for the same route keeps the vehicle where it is.
    private func adoptRadarSnapshot(_ snapshot: RadarSnapshot, at now: Date) {
        let previous = radarTracking.snapshot
        radarTracking.snapshot = snapshot
        radarTracking.pendingSnapshot = nil
        if previous?.route != snapshot.route || radarTracking.tracker?.route != snapshot.route {
            placeRadarTracker(at: now)
        }
    }

    /// Takes the held-back answer once the snapshot on hand is out of date: old traffic is
    /// never kept in front of a newer answer.
    private func adoptPendingRadarSnapshotIfOutOfDate(at now: Date) {
        guard let pending = radarTracking.pendingSnapshot, let held = radarTracking.snapshot, held.isExpired(at: now) else { return }
        adoptRadarSnapshot(pending, at: now)
    }

    /// Starts tracking again on the snapshot's route, or on none. The newest position report
    /// is replayed, since the vehicle is where it was whatever the route is; the tracker
    /// itself ignores one that is too old. What the voice alerts announced, the 30 second gap
    /// and the range's speed band are kept: they belong to the trip and the session.
    private func placeRadarTracker(at now: Date) {
        guard let route = radarTracking.snapshot?.route else {
            radarTracking.tracker = nil
            return
        }
        var tracker = VehicleTracker(route: route)
        if let fix = radarTracking.lastFix {
            tracker.accept(fix, at: now)
        } else {
            tracker.evaluate(at: now)
        }
        radarTracking.tracker = tracker
    }

    /// True while the radar has traffic it can show: a snapshot that is not out of date.
    private func radarHasSnapshotOnHand(at now: Date) -> Bool {
        guard let snapshot = radarTracking.snapshot else { return false }
        return !snapshot.isExpired(at: now)
    }

    /// Asks for the route again when that is due. One request at a time, shared with the
    /// Map: nothing is asked while a request runs, or before the last request, whoever made
    /// it, is `radarRouteInterval` old. That holds after every outcome, so the re-asks never
    /// stop: a failure that cannot clear on its own, and a server that said it has no route
    /// service, are asked again after the same five minutes.
    ///
    /// After a passing failure the wait is one minute, then two, then five, whether or not a
    /// snapshot is on hand (`RadarAskPolicy`); every other outcome waits five minutes. Opening
    /// the radar follows the same rule as a tick. A device clock that reads earlier than the
    /// last request says nothing about how long ago it was, so the request is due.
    ///
    /// The request is the Map's traffic re-ask: for the same home and campus, never for the
    /// vehicle's position, and the line on the Map stays as it is.
    private func refreshRadarRouteIfDue(at now: Date) {
        guard radarTracking.session == .live, usesLiveBackend, liveBackend?.routeProvider != nil,
              routeTask == nil else {
            return
        }
        if let attemptedAt = routeTracking.attemptedAt {
            let age = now.timeIntervalSince(attemptedAt)
            let wait = RadarAskPolicy.wait(
                afterStreak: routeTracking.passingFailureStreak,
                outcome: routeTracking.lastAskOutcome ?? .success
            )
            guard age < 0 || age >= wait else { return }
        }
        refreshRoute(force: true, trafficOnly: true, retriesUnsupported: true)
    }

    // MARK: The position

    /// The location source reported. Used only here, on the device: the fix places the
    /// vehicle on the route and goes nowhere else. A report for a session that has ended, or
    /// that arrives after the radar closed, is dropped. A fix that lands on the path of a
    /// held-back answer takes that answer first, and is then placed on it.
    private func radarLocationDidReport(_ event: VehicleLocationEvent, token: UInt64) {
        guard radarTracking.session == .live, token == radarTracking.token else { return }
        let now = currentDate()
        switch event {
        case .authorization(let authorization):
            radarTracking.authorization = authorization
        case .fix(let fix):
            // A trip from the current location starts where its first accurate fix is. Moving
            // the start asks for the route from there and resets the radar's route; the fix
            // is kept and placed on the new route once it arrives.
            if pinTripStartIfNeeded(with: fix) {
                radarTracking.lastFix = fix
                break
            }
            // Before this fix is the newest: a tracker that starts again in here replays the
            // one before it, so no fix is ever counted twice.
            adoptPendingRadarSnapshotIfOutOfDate(at: now)
            if fix.isValid {
                radarTracking.lastFix = fix
            }
            if let pending = radarTracking.pendingSnapshot, let route = pending.route, VehicleTracker.places(fix, on: route) {
                // The tracker starts again on the new path and replays this very fix.
                adoptRadarSnapshot(pending, at: now)
            } else {
                radarTracking.tracker?.accept(fix, at: now)
            }
        }
        updateRadar(at: now)
    }

    // MARK: What is shown

    /// Where loading the route stands, for a radar without a snapshot.
    private var radarRouteLoad: RadarRouteLoad {
        // A server without the route service could not give the route: that is a failure to
        // load, not the absence of a road between the two places.
        if routeTracking.isUnsupported {
            return .failed
        }
        switch routeState {
        case .unavailable: return .failed
        case .schematic: return .noRoute
        case .loading, .route: return .loading
        }
    }

    /// Every condition that makes traffic unknown on a real drive right now, in the
    /// contract's order. All of them are listed, so `RadarTraffic.resolve` picks the first.
    ///
    /// - Without a snapshot: where loading stands (`noRoute`, `loading` or `failed`).
    /// - With one: `noRoute` when its geometry cannot be measured, `notReported` for a
    ///   fallback route (a missing congestion is added by `resolve` itself), and `outOfDate`
    ///   once `RouteCongestion.lifetime` has passed on the device clock since the earlier of
    ///   its receipt and its check time, or the clock reads earlier than the receipt.
    /// - `locationDenied` when access is denied or restricted.
    /// - `approximateLocation` when only approximate location is allowed.
    /// - The tracker's own reason: `noPosition`, `lowAccuracy` or `offRoute`.
    nonisolated static func radarReasons(
        snapshot: RadarSnapshot?,
        routeLoad: RadarRouteLoad,
        authorization: VehicleLocationAuthorization,
        trackerReason: RadarUnknownReason?,
        now: Date
    ) -> [RadarUnknownReason] {
        var reasons: [RadarUnknownReason] = []
        if let snapshot {
            if snapshot.route == nil {
                reasons.append(.noRoute)
            }
            if snapshot.geometry.isFallback {
                reasons.append(.notReported)
            }
            if snapshot.isExpired(at: now) {
                reasons.append(.outOfDate)
            }
        } else {
            reasons.append(routeLoad.reason)
        }
        if authorization.isRefused {
            reasons.append(.locationDenied)
        }
        if authorization.isApproximate {
            reasons.append(.approximateLocation)
        }
        if let trackerReason {
            reasons.append(trackerReason)
        }
        return reasons
    }

    /// Builds the presentation for `now`, hands the reading to the voice alert policy, speaks
    /// what it returns when voice alerts are on, and publishes the presentation when it
    /// changed. The policy hears every reading, voice on or off, so switching voice on in the
    /// middle of a zone does not repeat an alert for it.
    private func updateRadar(at now: Date) {
        guard let session = radarTracking.session else { return }
        let presentation: RadarPresentation
        switch session {
        case .simulation:
            guard var simulation = radarTracking.simulation else { return }
            if simulation.rangePreference != preferences.radarRangePreference {
                simulation.setRangePreference(preferences.radarRangePreference)
                radarTracking.simulation = simulation
            }
            presentation = .simulation(
                simulation,
                autoRange: radarTracking.autoRange,
                voiceAlertsEnabled: preferences.radarVoiceAlerts,
                canSpeakAlerts: radarSpeaker != nil
            )
        case .live:
            let snapshot = radarTracking.snapshot
            let tracker = radarTracking.tracker
            let wasMoving = RadarRange.isMoving(speedMph: tracker?.speedMph, wasMoving: radarTracking.wasMoving)
            radarTracking.wasMoving = wasMoving
            presentation = .live(
                route: snapshot?.route,
                // A vehicle that is not placed has no progress to show: before the first
                // placing fix, and from a silence until a fix places it again.
                progressMiles: tracker.flatMap { $0.isPlaced ? $0.progressMiles : nil },
                speedMph: tracker?.speedMph,
                wasMoving: wasMoving,
                reasons: Self.radarReasons(
                    snapshot: snapshot,
                    routeLoad: radarRouteLoad,
                    authorization: radarTracking.authorization,
                    trackerReason: tracker?.reason,
                    now: now
                ),
                congestion: snapshot?.congestion,
                rangePreference: preferences.radarRangePreference,
                autoRange: radarTracking.autoRange,
                voiceAlertsEnabled: preferences.radarVoiceAlerts,
                canSpeakAlerts: radarSpeaker != nil
            )
        }
        // The speed band is followed under a preset too, so that Automatic, when it is chosen
        // again, continues from the band the vehicle is in and not from an old one.
        radarTracking.autoRange = presentation.autoRange ?? RadarAutoRange(
            rangeMiles: presentation.rangeMiles,
            band: RadarRange.speedBand(speedMph: presentation.speedMph, current: radarTracking.autoRange?.band)
        )
        if let sentence = radarTracking.announcer.announcement(for: presentation.reading, at: now),
           preferences.radarVoiceAlerts {
            // A simulated zone is said to be simulated, as it is on the screen.
            radarSpeaker?.speak(session == .simulation ? RadarText.spokenSimulatedAlert(sentence) : sentence)
        }
        if radarPresentation != presentation {
            radarPresentation = presentation
        }
        let driving = drivingPresentation(for: presentation, session: session, at: now)
        if drivingPresentation != driving {
            drivingPresentation = driving
        }
    }

    /// The driving map's presentation for a radar presentation: the directions and the drive
    /// time of the snapshot the radar's route came from, or the simulated drive's own.
    private func drivingPresentation(for presentation: RadarPresentation, session: RadarTracking.Session, at now: Date) -> DrivingPresentation {
        switch session {
        case .simulation:
            let simulation = radarTracking.simulation
            return DrivingPresentation.make(
                radar: presentation,
                guidance: simulation?.guidance,
                arrivalBasis: simulation.map { .simulation(speedMph: $0.speedMph) },
                receivedAt: nil,
                destinationName: nil,
                now: now
            )
        case .live:
            // The radar's route is the snapshot's; its directions and drive time came with it.
            let snapshot = radarTracking.snapshot.flatMap { $0.route == presentation.route ? $0 : nil }
            return DrivingPresentation.make(
                radar: presentation,
                guidance: snapshot?.guidance,
                arrivalBasis: snapshot?.traffic.map { .liveTraffic($0) },
                receivedAt: snapshot?.receivedAt,
                destinationName: places.campus.name,
                now: now
            )
        }
    }
}
