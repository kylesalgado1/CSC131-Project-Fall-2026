import Foundation

/// Route geometry from the team backend's POST /route.
public struct BackendRouteProvider: RouteProviding {
    private let client: BackendClient

    public init(client: BackendClient) {
        self.client = client
    }

    public func route(from origin: GeoCoordinate, to destination: GeoCoordinate) async throws -> RouteGeometry {
        let response = try await client.route(origin: origin, destination: destination)
        return try Self.geometry(from: response)
    }

    /// The route with the traffic reading, the congestion and the turn-by-turn guidance the
    /// backend sent with it, if any. Only the geometry can fail the answer; an unusable
    /// reading, congestion or guidance is `nil`.
    public func routeAnswer(from origin: GeoCoordinate, to destination: GeoCoordinate) async throws -> RouteAnswer {
        let response = try await client.route(origin: origin, destination: destination)
        return try Self.answer(from: response)
    }

    /// Maps one whole wire answer. The congestion is read only when the answer itself says
    /// the route is not a fallback route (`fallback: false`). A missing `fallback` leaves that
    /// unsaid, as an older server does, and traffic is then not reported; the Map's own
    /// reading of the geometry (`isFallback`) is not changed by this. The guidance is read
    /// whatever `fallback` says: directions are not traffic, and a fallback route still has
    /// the directions of the router that drew it.
    static func answer(from response: WireRouteResponse) throws -> RouteAnswer {
        let geometry = try geometry(from: response)
        return RouteAnswer(
            geometry: geometry,
            traffic: traffic(from: response.traffic),
            congestion: response.fallback == false ? congestion(from: response.congestion, geometry: geometry) : nil,
            guidance: guidance(from: response.guidance, geometry: geometry)
        )
    }

    /// Maps the wire answer. Points that are missing a component or out of range are dropped;
    /// fewer than two usable points, or a distance that is not a finite, non-negative number,
    /// is an unreadable answer.
    static func geometry(from response: WireRouteResponse) throws -> RouteGeometry {
        let points = response.points.compactMap { point -> GeoCoordinate? in
            guard let latitude = point.lat, let longitude = point.lng else { return nil }
            let coordinate = GeoCoordinate(latitude: latitude, longitude: longitude)
            return coordinate.isValid ? coordinate : nil
        }
        guard points.count >= 2, let distance = response.distanceMiles, distance.isFinite, distance >= 0 else {
            throw CommuteProviderFailure(.invalidResponse)
        }
        let source = response.source?.lowercased()
        return RouteGeometry(
            points: points,
            distanceMiles: distance,
            sourceLabel: sourceLabel(for: source),
            isFallback: response.fallback ?? false,
            isFixture: source == "fixture"
        )
    }

    /// Maps the optional traffic reading. Anything unusable is `nil`, never an error, so a bad
    /// reading cannot cost the route: an unknown level or source, a missing or unparsable
    /// `checkedAt`, or minutes that are not finite numbers above zero.
    static func traffic(from wire: WireTraffic?) -> TrafficReading? {
        guard let wire,
              let level = trafficLevel(for: wire.level),
              let live = wire.liveMinutes, live.isFinite, live > 0,
              let freeFlow = wire.freeFlowMinutes, freeFlow.isFinite, freeFlow > 0,
              let text = wire.checkedAt, let checkedAt = BackendDate.parse(text) else {
            return nil
        }
        let isFixture: Bool
        switch wire.source?.lowercased() {
        case "tomtom":
            isFixture = false
        case "fixture":
            isFixture = true
        default:
            // An unnamed source is never presented as live traffic.
            return nil
        }
        return TrafficReading(level: level, liveMinutes: live, freeFlowMinutes: freeFlow, checkedAt: checkedAt, isFixture: isFixture)
    }

    /// The wire's level spelling, mapped explicitly. Unknown spellings are no level.
    static func trafficLevel(for spelling: String?) -> TrafficLevel? {
        switch spelling?.lowercased() {
        case "light": return .light
        case "moderate": return .moderate
        case "heavy": return .heavy
        default: return nil
        }
    }

    // MARK: Congestion (Traffic Radar contract, section 2)

    /// Maps the optional congestion into route miles of the same answer's geometry. `nil`
    /// means traffic is not reported, which the radar states in words and never shows as
    /// clear; it is never an error, so a malformed `congestion` cannot cost the route.
    ///
    /// `nil` for: no `congestion` (missing, `null`, or not an object), a fallback route, a
    /// `checkedAt` that is not a time, a source other than "tomtom" and "fixture", a length or
    /// a driving distance that is not a finite number above zero, geometry that cannot be
    /// measured, `zones` that is missing or not a list, or **any zone in it that cannot be
    /// read**: one that is not an object, whose severity is not "moderate" or "heavy" (the app
    /// never guesses a severity), whose offsets are not finite numbers, or whose stretch is
    /// empty or reversed once it is kept inside the route, which includes one wholly outside
    /// it. A zone is never dropped on its own, because the stretch it covered would then be
    /// drawn as clear. An empty `zones` list is a statement, confirmed clear, and stays a value.
    ///
    /// The other members are read leniently. Offsets are kept inside the route, so a zone
    /// that runs past the end is kept up to the end. A delay that is not a finite number above
    /// zero is no delay, a blank road name is no name, an unknown direction is no direction,
    /// an unknown kind is `.other`, and a zone without an id is named after its offsets. A
    /// road that cannot be read is left out, and missing `roads` is no road names.
    ///
    /// The minor-stretch extension (`minorStretches`, `unmarkedDelaySeconds`, `unmarkedLevel`)
    /// is read by `minorExtension` after the zones, and never changes them: an extension that
    /// cannot be read leaves only its own three members `nil`.
    static func congestion(from wire: WireCongestion?, geometry: RouteGeometry) -> RouteCongestion? {
        guard let wire, !geometry.isFallback,
              let text = wire.checkedAt, let checkedAt = BackendDate.parse(text),
              let origin = congestionOrigin(for: wire.source),
              let length = wire.lengthMeters, length.isFinite, length > 0,
              let wireZones = wire.zones,
              let route = RadarRoute(geometry: geometry) else {
            return nil
        }
        var zones: [CongestionZone] = []
        for zone in wireZones {
            guard let severity = congestionSeverity(for: zone.severity),
                  let stretch = stretch(from: zone.startMeters, to: zone.endMeters, lengthMeters: length, on: route) else {
                return nil
            }
            zones.append(CongestionZone(
                id: displayName(zone.id) ?? "zone-\(wholeNumber(stretch.startMeters))-\(wholeNumber(stretch.endMeters))",
                startMiles: stretch.startMiles,
                endMiles: stretch.endMiles,
                severity: severity,
                delayMinutes: zone.delaySeconds.flatMap { $0.isFinite && $0 > 0 ? $0 / 60 : nil },
                roadName: displayName(zone.roadName),
                direction: compassDirection(for: zone.direction),
                kind: congestionKind(for: zone.kind)
            ))
        }
        let roads = (wire.roads ?? []).compactMap { road -> RoadStretch? in
            guard let name = displayName(road.name),
                  let stretch = stretch(from: road.startMeters, to: road.endMeters, lengthMeters: length, on: route) else {
                return nil
            }
            return RoadStretch(startMiles: stretch.startMiles, endMiles: stretch.endMiles, name: name)
        }
        let minor = minorExtension(from: wire, lengthMeters: length, on: route)
        return RouteCongestion(
            zones: zones.sorted { ($0.startMiles, $0.endMiles) < ($1.startMiles, $1.endMiles) },
            roads: roads.sorted { ($0.startMiles, $0.endMiles) < ($1.startMiles, $1.endMiles) },
            checkedAt: checkedAt,
            origin: origin,
            minorStretches: minor?.stretches,
            unmarkedLevel: minor?.unmarkedLevel,
            unmarkedDelayMinutes: minor?.unmarkedDelayMinutes
        )
    }

    /// The minor-stretch extension of one congestion answer, read as one unit.
    struct MinorExtension: Equatable {
        /// The minor stretches, ordered by where they start; empty when the backend found none.
        let stretches: [MinorStretch]
        /// The backend's level for the delay no stretch carries, or `nil` when it sent none.
        let unmarkedLevel: TrafficLevel?
        /// That delay in minutes, or `nil` when the backend sent none.
        let unmarkedDelayMinutes: Double?
    }

    /// Reads the minor-stretch extension. `nil`, which the Map reads as an older server, when
    /// `minorStretches` is missing or is not a list, or when anything in the extension is
    /// present but cannot be read: a minor stretch that is not an object, whose offsets are not
    /// finite numbers, or whose stretch is empty or reversed once it is kept inside the route;
    /// an `unmarkedLevel` that is not exactly "light", "moderate" or "heavy"; or an
    /// `unmarkedDelaySeconds` that is not a finite number of at least zero. A minor stretch is
    /// never dropped on its own, because its delay would then be told nowhere.
    ///
    /// A `null` or missing `unmarkedLevel` or `unmarkedDelaySeconds` is no value, and the
    /// stretches are still read. The other members of a stretch are read as a zone's are: a
    /// delay that is not a finite number above zero is no delay, a blank road name is no name,
    /// an unknown direction is no direction, an unknown kind is `.other`, and a stretch without
    /// an id is named after its offsets. Any `severity` it carries is ignored.
    static func minorExtension(from wire: WireCongestion, lengthMeters: Double, on route: RadarRoute) -> MinorExtension? {
        guard let wireStretches = wire.minorStretches, !wire.unmarkedIsMalformed else { return nil }
        var level: TrafficLevel?
        if let spelling = wire.unmarkedLevel {
            guard let exact = unmarkedLevel(for: spelling) else { return nil }
            level = exact
        }
        var delayMinutes: Double?
        if let seconds = wire.unmarkedDelaySeconds {
            guard seconds.isFinite, seconds >= 0 else { return nil }
            delayMinutes = seconds / 60
        }
        var stretches: [MinorStretch] = []
        stretches.reserveCapacity(wireStretches.count)
        for item in wireStretches {
            guard let stretch = stretch(from: item.startMeters, to: item.endMeters, lengthMeters: lengthMeters, on: route) else {
                return nil
            }
            stretches.append(MinorStretch(
                id: displayName(item.id) ?? "minor-\(wholeNumber(stretch.startMeters))-\(wholeNumber(stretch.endMeters))",
                startMiles: stretch.startMiles,
                endMiles: stretch.endMiles,
                delayMinutes: item.delaySeconds.flatMap { $0.isFinite && $0 > 0 ? $0 / 60 : nil },
                roadName: displayName(item.roadName),
                direction: compassDirection(for: item.direction),
                kind: congestionKind(for: item.kind)
            ))
        }
        return MinorExtension(
            stretches: stretches.sorted { ($0.startMiles, $0.endMiles) < ($1.startMiles, $1.endMiles) },
            unmarkedLevel: level,
            unmarkedDelayMinutes: delayMinutes
        )
    }

    /// The wire's level for the unmarked delay, by its exact spelling. Unlike the trip's own
    /// level (`trafficLevel(for:)`), no other casing is accepted: anything else is unreadable.
    static func unmarkedLevel(for spelling: String) -> TrafficLevel? {
        switch spelling {
        case "light": return .light
        case "moderate": return .moderate
        case "heavy": return .heavy
        default: return nil
        }
    }

    // MARK: Guidance (Traffic Radar contract, section 2.1)

    /// Maps the optional turn-by-turn directions into route miles of the same answer's
    /// geometry. `nil` means the router gave no directions, and the driving map then never
    /// shows a turn; it is never an error, so malformed guidance cannot cost the route. Read
    /// independently of `fallback`.
    ///
    /// `nil` for: no `guidance` (missing, `null`, or not an object), a source other than
    /// "tomtom", "osrm" and "fixture", a length that is not a finite number above zero,
    /// geometry that cannot be measured, `steps` that is missing or not a list, or **any step
    /// in it that cannot be read**: one that is not an object, whose `atMeters` is not a finite
    /// number, or whose maneuver is not one of the contract's exact spellings. A step is never
    /// dropped on its own, because a missing turn must never be silent. An empty `steps` list
    /// is kept as guidance with no steps.
    ///
    /// `atMeters` is kept inside the route. A blank road is no road, and a road that is not
    /// text is no road.
    static func guidance(from wire: WireGuidance?, geometry: RouteGeometry) -> RouteGuidance? {
        guard let wire,
              let origin = guidanceOrigin(for: wire.source),
              let length = wire.lengthMeters, length.isFinite, length > 0,
              let wireSteps = wire.steps,
              let route = RadarRoute(geometry: geometry) else {
            return nil
        }
        var steps: [RouteStep] = []
        steps.reserveCapacity(wireSteps.count)
        for step in wireSteps {
            guard let atMeters = step.atMeters, atMeters.isFinite,
                  let maneuver = routeManeuver(for: step.maneuver),
                  let atMiles = route.routeMiles(ofMeters: min(max(atMeters, 0), length), lengthMeters: length) else {
                return nil
            }
            steps.append(RouteStep(atMiles: atMiles, maneuver: maneuver, road: displayName(step.road)))
        }
        let guidance = RouteGuidance(steps: steps, origin: origin)
        // `RouteGuidance` drops a step it cannot place; none may be lost without a trace.
        return guidance.steps.count == steps.count ? guidance : nil
    }

    /// The wire's guidance source, by its exact spelling. Anything else is no source, and
    /// directions without a named source are never shown.
    static func guidanceOrigin(for source: String?) -> RouteGuidance.Origin? {
        switch source {
        case "tomtom", "osrm": return .service
        case "fixture": return .fixture
        default: return nil
        }
    }

    /// The wire's maneuver, by its exact spelling. Anything else is no maneuver; the app never
    /// guesses a turn.
    static func routeManeuver(for spelling: String?) -> RouteManeuver? {
        switch spelling {
        case "depart": return .depart
        case "straight": return .straight
        case "slight_left": return .slightLeft
        case "slight_right": return .slightRight
        case "turn_left": return .turnLeft
        case "turn_right": return .turnRight
        case "sharp_left": return .sharpLeft
        case "sharp_right": return .sharpRight
        case "keep_left": return .keepLeft
        case "keep_right": return .keepRight
        case "u_turn": return .uTurn
        case "roundabout": return .roundabout
        case "merge": return .merge
        case "ramp_left": return .rampLeft
        case "ramp_right": return .rampRight
        case "arrive": return .arrive
        default: return nil
        }
    }

    /// A stretch's offsets kept inside the route, in metres and in route miles.
    struct Stretch: Equatable {
        let startMeters: Double
        let endMeters: Double
        let startMiles: Double
        let endMiles: Double
    }

    /// Offsets the server measured along its points, kept between 0 and `lengthMeters`, with
    /// their route miles. `nil` when an offset is missing or not a finite number, and when the
    /// stretch is empty or reversed once it is kept on the route.
    static func stretch(from startMeters: Double?, to endMeters: Double?, lengthMeters: Double, on route: RadarRoute) -> Stretch? {
        guard let startMeters, let endMeters, startMeters.isFinite, endMeters.isFinite else { return nil }
        let start = min(max(startMeters, 0), lengthMeters)
        let end = min(max(endMeters, 0), lengthMeters)
        guard start < end,
              let startMiles = route.routeMiles(ofMeters: start, lengthMeters: lengthMeters),
              let endMiles = route.routeMiles(ofMeters: end, lengthMeters: lengthMeters),
              startMiles < endMiles else {
            return nil
        }
        return Stretch(startMeters: start, endMeters: end, startMiles: startMiles, endMiles: endMiles)
    }

    /// The wire's congestion source, by its exact spelling. Anything else is no source, and
    /// congestion without a named source is never shown.
    static func congestionOrigin(for source: String?) -> RouteCongestion.Origin? {
        switch source {
        case "tomtom": return .tomTom
        case "fixture": return .fixture
        default: return nil
        }
    }

    /// The wire's severity, by its exact spelling. Anything else is no severity.
    static func congestionSeverity(for spelling: String?) -> CongestionSeverity? {
        switch spelling {
        case "moderate": return .moderate
        case "heavy": return .heavy
        default: return nil
        }
    }

    /// The wire's direction of travel, by its exact spelling. Anything else is no direction.
    static func compassDirection(for spelling: String?) -> CompassDirection? {
        switch spelling {
        case "north": return .north
        case "east": return .east
        case "south": return .south
        case "west": return .west
        default: return nil
        }
    }

    /// The wire's kind of congestion, by its exact spelling. Anything else is `.other`.
    static func congestionKind(for spelling: String?) -> CongestionKind {
        switch spelling {
        case "jam": return .jam
        case "road_work": return .roadWork
        case "closure": return .closure
        default: return .other
        }
    }

    /// A name with something in it, trimmed; `nil` for a missing or blank one.
    static func displayName(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// A number of metres rounded to a whole number, as text for a generated zone id.
    static func wholeNumber(_ value: Double) -> String {
        let rounded = value.rounded()
        if let whole = Int(exactly: rounded) {
            return String(whole)
        }
        return String(rounded)
    }

    /// The wire's route source spelled for people. An unknown or missing source is not a failure.
    static func sourceLabel(for source: String?) -> String {
        switch source {
        case "tomtom":
            return "TomTom"
        case "osrm":
            return "OpenStreetMap (OSRM)"
        case "fixture":
            return "Test fixture"
        default:
            return RouteGeometry.unknownSourceLabel
        }
    }
}
