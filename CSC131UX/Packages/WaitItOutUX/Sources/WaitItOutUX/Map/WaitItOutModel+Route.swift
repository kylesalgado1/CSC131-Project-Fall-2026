import Foundation

/// The two points a route is asked for.
struct RoutePair: Equatable, Sendable {
    let origin: GeoCoordinate
    let destination: GeoCoordinate
}

/// Bookkeeping for the Map's route request. Not observed and never stored.
struct RouteTracking {
    /// The pair the current `routeState` answers or is being asked for.
    var pair: RoutePair?
    /// Unique per request, so a late answer for an earlier pair or source is dropped.
    var token: UInt64 = 0
    /// When the route on screen arrived.
    var loadedAt: Date?
    /// When the last request started, or when it failed.
    var attemptedAt: Date?
    /// Consecutive failed attempts for `pair`.
    var failedAttempts = 0
    /// True when the last failure can clear on its own, so the minute ticks retry it.
    var lastFailureIsTransient = false
    /// True when the server has no route feature: the Map does not ask again until the server
    /// address or the data mode changes. Only an open Traffic Radar asks such a server again,
    /// at its own five minutes, and an answer clears this.
    var isUnsupported = false
    /// When the last "not found" for a route on screen arrived. The foreground refresh then
    /// waits one `routeLifetime` before asking again, so a stray answer does not cost a request
    /// on every return to the app; the Traffic Radar's own re-asks are not held back by it.
    var unsupportedAt: Date?
    /// True while the running request is a traffic re-ask. A forced route request (the
    /// foreground's, or a retry) replaces it instead of being dropped behind it.
    var runningIsTrafficOnly = false
    /// Passing failures in a row for this trip's asks: the Traffic Radar's shorter waits follow
    /// only these (`RadarAskPolicy`).
    var passingFailureStreak = 0
    /// How the last ask for this trip ended, or nil before any ask.
    var lastAskOutcome: RadarAskOutcome?
}

/// The Map's driving route (live backend only). The model asks the injected `RouteProviding`
/// for home to campus and publishes the answer as `routeState`; the Map draws a route only
/// when one arrived, and the dashed schematic line with its schematic labels in every other
/// state. Requests are token-guarded like leave-home requests: a late answer for old places
/// or another source is dropped. Triggers: the first settings load, a home or campus change, a
/// data-mode or server-address change, the return to the foreground when the route is older
/// than `routeLifetime` or missing, and the minute ticks after a transient failure.
///
/// The traffic reading that comes with a route is published separately as `routeTraffic`
/// (with `routeTrafficReceivedAt`). It is cleared whenever the route is, and the Map's minute
/// tick asks again once it is older than `TrafficReading.lifetime` (`refreshTrafficIfDue(at:)`).
/// That traffic re-ask updates only the reading and the request bookkeeping: the route already
/// on screen for the same pair stays exactly as it is, even when the answer's geometry differs
/// (another TomTom path, or the backend's fallback router), so the Map never redraws the line
/// or refits the camera for a traffic update. The route keeps its own `routeLifetime`.
extension WaitItOutModel {
    /// How long a loaded route is kept before the foreground asks for it again: 30 minutes.
    static let routeLifetime: TimeInterval = 30 * 60

    /// Brings `routeState` in line with the data mode and the places. Asks only when there is
    /// something new to ask: a different pair, or `force`. While the same pair is asked again,
    /// the route already on screen stays visible. Without the live backend or a route provider
    /// the state is `.schematic` and nothing is asked. With `trafficOnly`, an answer for the
    /// same pair while a route is shown updates only the traffic reading (see the type note).
    /// `retriesUnsupported` lets a forced request through to a server that answered it has no
    /// route feature; only the open Traffic Radar passes it, so the Map itself never does.
    func refreshRoute(force: Bool = false, trafficOnly: Bool = false, retriesUnsupported: Bool = false) {
        // A start that follows the device but has no position yet is not asked from the old one.
        guard usesLiveBackend, let provider = liveBackend?.routeProvider, !isStartPending else {
            clearRoute()
            return
        }
        let pair = RoutePair(origin: places.home.coordinate, destination: places.campus.coordinate)
        let samePair = routeTracking.pair == pair
        if samePair {
            // Already loading, unsupported by this server, or nothing new to ask. A running
            // traffic re-ask does not hold back a forced route request.
            let replacesTrafficReask = force && !trafficOnly && routeTracking.runningIsTrafficOnly
            let isHeldBack = routeTracking.isUnsupported && !retriesUnsupported
            if (routeTask != nil && !replacesTrafficReask) || isHeldBack || !force { return }
        }
        routeTask?.cancel()
        routeTracking.token &+= 1
        let token = routeTracking.token
        if !samePair {
            routeTracking.failedAttempts = 0
            routeTracking.lastFailureIsTransient = false
            routeTracking.passingFailureStreak = 0
            routeTracking.lastAskOutcome = nil
            routeTracking.isUnsupported = false
            routeTracking.loadedAt = nil
            // A reading for other places is never shown between the new pins.
            setRouteTraffic(nil, receivedAt: nil)
        }
        routeTracking.pair = pair
        routeTracking.attemptedAt = currentDate()
        let keepsRoute = samePair && routeState.geometry != nil
        if !keepsRoute, routeState != .loading {
            routeState = .loading
        }
        let updatesTrafficOnly = trafficOnly && keepsRoute
        routeTracking.runningIsTrafficOnly = updatesTrafficOnly
        if !samePair {
            radarRouteDidReset()
        }
        routeTask = Task { [weak self] in
            let outcome = await WaitItOutModel.resolveRoute(pair, using: provider)
            guard !Task.isCancelled else { return }
            self?.applyRoute(outcome, token: token, trafficOnly: updatesTrafficOnly)
        }
    }

    /// The source changed: forget the route and everything known about the old server, then ask.
    func restartRoute() {
        clearRoute()
        refreshRoute()
    }

    /// The app returned to the foreground: ask again when the route on screen is older than
    /// `routeLifetime`, or when the last request failed.
    func refreshRouteOnForeground() {
        let isDue: Bool
        switch routeState {
        case .route:
            let now = currentDate()
            let loadedAt = routeTracking.loadedAt ?? .distantPast
            let routeIsOld = now.timeIntervalSince(loadedAt) >= Self.routeLifetime
            // A "not found" answered within the last lifetime waits for the next one.
            let recentlyUnsupported = routeTracking.unsupportedAt.map { now.timeIntervalSince($0) < Self.routeLifetime } ?? false
            isDue = routeIsOld && !recentlyUnsupported
        case .unavailable:
            isDue = true
        case .schematic, .loading:
            isDue = false
        }
        refreshRoute(force: isDue)
    }

    /// Minute ticks: after a transient failure the route is asked again with the same backoff
    /// as leave-home requests (`DepartureRetry`). Other failures wait for a trigger.
    func retryRouteIfDue(at now: Date) {
        guard usesLiveBackend, routeState == .unavailable, routeTask == nil,
              routeTracking.lastFailureIsTransient, !routeTracking.isUnsupported,
              let attemptedAt = routeTracking.attemptedAt,
              now.timeIntervalSince(attemptedAt) >= DepartureRetry.delay(afterAttempt: routeTracking.failedAttempts) else {
            return
        }
        refreshRoute(force: true)
    }

    /// The Map's minute tick: with the live backend and a route on screen, asks again once the
    /// last answer, and so its traffic reading, is older than `TrafficReading.lifetime`, judged
    /// on the device clock from when it arrived. Nothing is asked while a request runs, for a
    /// server without routes, after a failure that cannot clear on its own (like
    /// `retryRouteIfDue(at:)`, those wait for a trigger), or, after a transient failure, before
    /// the `DepartureRetry` backoff has passed. The answer updates only the traffic reading; the
    /// route on screen is kept as it is.
    func refreshTrafficIfDue(at now: Date) {
        guard usesLiveBackend, routeState.geometry != nil, routeTask == nil, !routeTracking.isUnsupported,
              routeTracking.failedAttempts == 0 || routeTracking.lastFailureIsTransient,
              let receivedAt = routeTrafficReceivedAt,
              TrafficReading.isExpired(receivedAt: receivedAt, at: now) else {
            return
        }
        if routeTracking.failedAttempts > 0, let attemptedAt = routeTracking.attemptedAt,
           now.timeIntervalSince(attemptedAt) < DepartureRetry.delay(afterAttempt: routeTracking.failedAttempts) {
            return
        }
        refreshRoute(force: true, trafficOnly: true)
    }

    /// Waits for the running route request. Tests use this; the UI never needs to.
    func waitForRoute() async {
        while let task = routeTask {
            await task.value
            if routeTask == task {
                routeTask = nil
            }
        }
    }

    private func clearRoute() {
        routeTask?.cancel()
        routeTask = nil
        let token = routeTracking.token &+ 1
        routeTracking = RouteTracking()
        routeTracking.token = token
        if routeState != .schematic {
            routeState = .schematic
        }
        setRouteTraffic(nil, receivedAt: nil)
        setRouteCongestion(nil)
        radarRouteDidReset()
    }

    /// Publishes the traffic reading only when something changed.
    private func setRouteTraffic(_ traffic: TrafficReading?, receivedAt: Date?) {
        if routeTraffic != traffic {
            routeTraffic = traffic
        }
        if routeTrafficReceivedAt != receivedAt {
            routeTrafficReceivedAt = receivedAt
        }
    }

    /// Publishes the route's congestion only when it changed.
    private func setRouteCongestion(_ congestion: RouteCongestion?) {
        if routeCongestion != congestion {
            routeCongestion = congestion
        }
    }

    private func applyRoute(_ outcome: RouteOutcome, token: UInt64, trafficOnly: Bool) {
        guard token == routeTracking.token else { return }
        routeTask = nil
        routeTracking.runningIsTrafficOnly = false
        switch outcome {
        case .route(let answer):
            // An answer that cannot be used as a route, while the radar has one on hand, is a
            // failed re-ask (contract section 4.4): the route on hand stays until it is out of date.
            if radarTracking.snapshot?.route != nil, RadarRoute(geometry: answer.geometry) == nil {
                applyRoute(.failed(isTransient: false, isUnsupported: false), token: token, trafficOnly: trafficOnly)
                return
            }
            let receivedAt = currentDate()
            routeTracking.failedAttempts = 0
            routeTracking.lastFailureIsTransient = false
            routeTracking.passingFailureStreak = 0
            routeTracking.lastAskOutcome = .success
            // A server that answers with a route has the route feature after all.
            routeTracking.isUnsupported = false
            routeTracking.unsupportedAt = nil
            // The Traffic Radar takes the whole answer, also for a traffic re-ask.
            radarDidReceive(answer, receivedAt: receivedAt)
            if trafficOnly, routeState.geometry != nil {
                // A traffic re-ask: the route on screen, its age, and so the camera stay as
                // they are, even for different geometry or a fallback answer. A fallback's
                // missing reading makes the indicator neutral.
                setRouteTraffic(answer.traffic, receivedAt: receivedAt)
                // Congestion is measured along its own answer's route: it colours the line on
                // screen only when that is the same route, and never a different road.
                setRouteCongestion(answer.geometry == routeState.geometry ? answer.congestion : nil)
                return
            }
            let geometry = answer.geometry
            routeTracking.loadedAt = receivedAt
            // Identical geometry is not published again, so the Map does not redraw for nothing.
            if routeState != .route(geometry) {
                routeState = .route(geometry)
            }
            setRouteTraffic(answer.traffic, receivedAt: receivedAt)
            setRouteCongestion(answer.congestion)
        case .failed(let isTransient, let isUnsupported):
            routeTracking.failedAttempts += 1
            routeTracking.lastFailureIsTransient = isTransient
            // The retry wait counts from the failure, not from when the ask began (contract section 4.4).
            routeTracking.attemptedAt = currentDate()
            let askOutcome: RadarAskOutcome = isTransient ? .passingFailure : .otherFailure
            routeTracking.passingFailureStreak = RadarAskPolicy.failureStreak(
                after: routeTracking.passingFailureStreak,
                outcome: askOutcome
            )
            routeTracking.lastAskOutcome = askOutcome
            // A server that already gave this route has the route feature: one "not found"
            // from something between the app and the server is then an ordinary failure.
            routeTracking.isUnsupported = isUnsupported && routeState.geometry == nil
            routeTracking.unsupportedAt = isUnsupported ? currentDate() : nil
            // A route already on screen for this pair is still a route; only a missing one
            // falls back to the schematic line.
            if routeState.geometry == nil, routeState != .unavailable {
                routeState = .unavailable
            }
            radarRouteDidFail()
        }
    }

    private enum RouteOutcome: Sendable {
        case route(RouteAnswer)
        case failed(isTransient: Bool, isUnsupported: Bool)
    }

    /// Asks the provider off the main actor and classifies a failure.
    private nonisolated static func resolveRoute(_ pair: RoutePair, using provider: any RouteProviding) async -> RouteOutcome {
        do {
            return .route(try await provider.routeAnswer(from: pair.origin, to: pair.destination))
        } catch RouteProviderFailure.notSupported {
            return .failed(isTransient: false, isUnsupported: true)
        } catch let failure as CommuteProviderFailure {
            return .failed(isTransient: failure.kind.isTransient, isUnsupported: false)
        } catch {
            return .failed(isTransient: false, isUnsupported: false)
        }
    }
}
