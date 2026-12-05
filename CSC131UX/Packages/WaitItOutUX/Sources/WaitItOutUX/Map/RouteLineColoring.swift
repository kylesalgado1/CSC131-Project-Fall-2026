import Foundation

/// One stretch of the Map's route line in a traffic colour: green, yellow or red.
public struct RouteLineStretch: Equatable, Hashable, Sendable, Identifiable {
    /// What the stretch says about traffic: `.clear`, `.moderate` or `.heavy`, never `.unknown`.
    public let tone: RadarScene.Tone
    /// Where the stretch begins along the route.
    public let startMiles: Double
    /// Where the stretch ends along the route.
    public let endMiles: Double
    /// The stretch's points on the route, start to end: at least two.
    public let coordinates: [GeoCoordinate]

    /// Keyed on the points too: MapKit can keep drawing an earlier line when only a line's
    /// coordinates change, so a stretch of another route must be a new line.
    public var id: Int {
        hashValue
    }
}

/// One stretch the overview line marks: a zone the backend reported, or a minor stretch when
/// the trip's delay could be placed along the route (`RouteLinePlan.Basis.attributed`).
public struct RouteLineMark: Equatable, Sendable {
    /// What the backend reported the stretch as. Only names the stretch in the legend; the
    /// colour it is drawn in is `tone`.
    public enum Kind: Int, Equatable, Comparable, Sendable, CaseIterable {
        /// A minor stretch: slower than free flow, lighter than a zone.
        case minor
        /// A moderate zone.
        case moderate
        /// A heavy zone.
        case heavy

        /// Heavy is greater than moderate, and moderate than minor.
        public static func < (lhs: Kind, rhs: Kind) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// What the backend reported the stretch as.
    public let kind: Kind
    /// Where the stretch begins along the route.
    public let startMiles: Double
    /// Where the stretch ends along the route.
    public let endMiles: Double
    /// Extra travel time on the stretch in minutes, or `nil` when the backend gave none.
    public let delayMinutes: Double?
    /// The display name of the stretch's road, or `nil` when unknown.
    public let roadName: String?
    /// The colour the stretch is drawn in: its own colour (`ownTone`) or the base's, whichever
    /// is worse, raised to the trip's colour when the floor applies (`RouteLinePlan.floorApplied`).
    public let tone: RadarScene.Tone

    /// The stretch's own colour: red for a heavy zone, yellow for a moderate zone and for a
    /// minor stretch.
    public var ownTone: RadarScene.Tone {
        kind == .heavy ? .heavy : .moderate
    }
}

/// What the overview line shows and why, before it is cut into stretches: one value the
/// line (`RouteLineColoring.stretches`), the legend (`MapRouteText.lineLegend`) and the spoken
/// summary (`MapRouteText.lineSpokenSummary`) all read, so the three never disagree.
public struct RouteLinePlan: Equatable, Sendable {
    /// Where the line's colours come from.
    public enum Basis: Equatable, Sendable {
        /// No current congestion for the route on screen: the whole line is in the trip's
        /// colour, and where the delay lies is not known.
        case levelOnly
        /// The base is the trip's colour and the zones can only make a stretch worse. Used on a
        /// light trip, and on a slower trip whose congestion has no usable minor-stretch
        /// extension (an older server, a reading the congestion did not come with, or an
        /// unmarked level worse than the trip's), or whose zones and minor stretches are all too
        /// short to draw.
        case zones
        /// A moderate or heavy trip whose delay the backend placed along the route: zones and
        /// minor stretches are marked, and the base is the level of the delay no stretch
        /// carries, or the trip's colour when nothing is marked.
        case attributed
    }

    /// The trip's level, as the traffic row shows it.
    public let level: TrafficLevel
    /// Where the line's colours come from.
    public let basis: Basis
    /// The colour of every part of the line no mark covers.
    public let baseTone: RadarScene.Tone
    /// The marked stretches in the order the backend reported them along the route: zones
    /// first, then minor stretches, each by where they start.
    public let marks: [RouteLineMark]
    /// True when no mark and not the base reached the trip's colour on their own, so the marks
    /// below it were raised to it: together they make the trip as slow as the row says.
    public let floorApplied: Bool
    /// The backend's level for the delay no stretch carries, when `basis` is `.attributed`.
    public let unmarkedLevel: TrafficLevel?
    /// The minutes of delay no stretch carries, when `basis` is `.attributed` and the backend
    /// sent them.
    public let unmarkedDelayMinutes: Double?
    /// The current congestion the plan was made from, or `nil` for `.levelOnly`.
    public let congestion: RouteCongestion?

    /// The marks drawn in another colour than the base: the ones a person can see.
    public var visibleMarks: [RouteLineMark] {
        marks.filter { $0.tone != baseTone }
    }
}

/// How the Map's overview route line is coloured by traffic. Pure.
///
/// The line never looks better than the traffic row above the legend: its worst colour is
/// never better than the whole trip's level, as the backend graded it (`TrafficReading.level`,
/// shown by `TrafficStatus`). Green is light, yellow moderate, red heavy. The device never
/// grades a level or a severity itself; every colour comes from a level or severity the
/// backend sent.
///
/// - **Light trip, or no usable extension** (`RouteLinePlan.Basis.zones`): the base is the
///   trip's colour, and a zone can only make a stretch worse. A heavy zone is red on a yellow
///   line, a moderate zone yellow on a green one, and a zone no worse than the base adds
///   nothing visible (the legend names it instead). Minor stretches are never drawn on a light
///   trip.
/// - **Moderate or heavy trip with the minor-stretch extension**
///   (`RouteLinePlan.Basis.attributed`): the zones (yellow or red) and the minor stretches
///   (yellow) are marked, and the rest of the line takes the backend's level for the delay
///   no stretch carries (`RouteCongestion.unmarkedLevel`). With nothing marked, the whole line
///   is the trip's colour. A mark is drawn in its own colour or the base's, whichever is
///   worse. When neither the base nor any mark reaches the trip's colour, every mark below it
///   is raised to it (the floor): together the marks make the trip that slow.
///
/// The extension is used only when all of it came: the minor-stretch list, an unmarked level
/// no worse than the trip's, and congestion checked at the same moment as the reading the row
/// grades. Anything else falls back to the zones rule, exactly as the line was drawn before
/// the extension existed. So does a trip whose zones and minor stretches are all too short to
/// draw (`DrivingHighlights.minimumMiles`): the legend still names its zones rather than
/// saying the backend placed none of the delay.
///
/// The base colour is needed because the two measures differ: the trip's level counts the
/// whole trip's delay, while a zone is only a single stretch the backend found slow enough on
/// its own. Many small slowdowns make a moderate trip with no zone at all, and "no zone" must
/// not be drawn as clear.
///
/// While the traffic row is neutral (no reading, a fallback route, an out-of-date reading, or
/// the demo) the line keeps its usual colour: no stretches. Congestion is used only while it
/// is current by the radar's rule (`RouteCongestion.isExpired`, judged from the later of `now`
/// and the receipt, since `now` is the Map's last minute tick) and belongs to the route on
/// screen.
///
/// This is the overview before a trip; the driving map colours only the radar's scan ahead of
/// the vehicle (`DrivingHighlights`), from zones alone.
public enum RouteLineColoring {
    /// The line's base tone for a trip level.
    public static func baseTone(for level: TrafficLevel) -> RadarScene.Tone {
        switch level {
        case .light: return .clear
        case .moderate: return .moderate
        case .heavy: return .heavy
        }
    }

    /// What the line shows for `geometry`, or `nil` while the trip's level is not known and
    /// the line keeps its usual colour. `readingCheckedAt` is the server's stamp on the traffic
    /// reading the row grades; the minor-stretch extension is used only when the congestion
    /// carries the same stamp.
    public static func plan(
        geometry: RouteGeometry,
        level: TrafficLevel?,
        congestion: RouteCongestion?,
        receivedAt: Date?,
        now: Date,
        readingCheckedAt: Date? = nil
    ) -> RouteLinePlan? {
        guard let level, geometry.points.count >= 2 else { return nil }
        let tripTone = baseTone(for: level)
        guard let current = currentCongestion(congestion, receivedAt: receivedAt, now: now),
              let route = RadarRoute(geometry: geometry) else {
            return RouteLinePlan(level: level, basis: .levelOnly, baseTone: tripTone, marks: [], floorApplied: false,
                                 unmarkedLevel: nil, unmarkedDelayMinutes: nil, congestion: nil)
        }
        // The zones on the trip's colour.
        let zonesPlan = RouteLinePlan(
            level: level, basis: .zones, baseTone: tripTone,
            marks: current.zones.map { mark($0, tone: worse(.tone(for: $0.severity), tripTone)) },
            floorApplied: false, unmarkedLevel: nil, unmarkedDelayMinutes: nil, congestion: current
        )
        guard level != .light,
              let minorStretches = current.minorStretches,
              let unmarked = current.unmarkedLevel,
              rank(baseTone(for: unmarked)) <= rank(tripTone),
              let readingCheckedAt, current.checkedAt == readingCheckedAt else {
            return zonesPlan
        }
        // Only marks long enough to draw count: one that cannot be seen must not turn the
        // rest of a slow trip green.
        let candidates = current.zones.map { mark($0, tone: .tone(for: $0.severity)) }
            + minorStretches.map { mark($0) }
        let drawable = candidates.compactMap { clipped($0, toMiles: route.totalMiles) }
        if drawable.isEmpty, !candidates.isEmpty {
            // The backend placed some of the delay, but on stretches too short to draw. The
            // zones rule still names the zones, rather than saying nothing was placed.
            return zonesPlan
        }
        let base = drawable.isEmpty ? tripTone : baseTone(for: unmarked)
        var marks = drawable.map { $0.with(tone: worse($0.ownTone, base)) }
        var floorApplied = false
        if !marks.isEmpty, rank(base) < rank(tripTone), !marks.contains(where: { rank($0.tone) >= rank(tripTone) }) {
            marks = marks.map { rank($0.tone) < rank(tripTone) ? $0.with(tone: tripTone) : $0 }
            floorApplied = true
        }
        return RouteLinePlan(level: level, basis: .attributed, baseTone: base, marks: marks, floorApplied: floorApplied,
                             unmarkedLevel: unmarked, unmarkedDelayMinutes: current.unmarkedDelayMinutes, congestion: current)
    }

    /// The coloured stretches for `geometry`, or none while the trip's level is not known.
    /// Ordered so the heavier is drawn on top. See `plan` for `readingCheckedAt`.
    public static func stretches(
        geometry: RouteGeometry,
        level: TrafficLevel?,
        congestion: RouteCongestion?,
        receivedAt: Date?,
        now: Date,
        readingCheckedAt: Date? = nil
    ) -> [RouteLineStretch] {
        guard let plan = plan(geometry: geometry, level: level, congestion: congestion, receivedAt: receivedAt, now: now, readingCheckedAt: readingCheckedAt) else {
            return []
        }
        return stretches(geometry: geometry, plan: plan)
    }

    /// The coloured stretches that draw `plan` on `geometry`, heavier last.
    public static func stretches(geometry: RouteGeometry, plan: RouteLinePlan) -> [RouteLineStretch] {
        guard geometry.points.count >= 2 else { return [] }
        let wholeLine = [RouteLineStretch(tone: plan.baseTone, startMiles: 0, endMiles: geometry.distanceMiles, coordinates: geometry.points)]
        guard let congestion = plan.congestion, let route = RadarRoute(geometry: geometry) else {
            // The level alone: the whole line in its colour.
            return wholeLine
        }
        let unordered: [RouteLineStretch]
        switch plan.basis {
        case .levelOnly:
            return wholeLine
        case .zones:
            // The zones' own stretches, as the driving map cuts them over the whole route.
            // Their green gaps are not "confirmed clear" here: they take the base colour.
            unordered = DrivingHighlights.make(route: route, traffic: .known(congestion), progressMiles: 0, rangeMiles: route.totalMiles)
                .map { RouteLineStretch(tone: worse($0.tone, plan.baseTone), startMiles: $0.startMiles, endMiles: $0.endMiles, coordinates: $0.coordinates) }
        case .attributed:
            let marks = plan.marks.enumerated()
                .sorted { ($0.element.startMiles, $0.offset) < ($1.element.startMiles, $1.offset) }
                .map(\.element)
            let gaps = DrivingHighlights.clearGaps(from: 0, to: route.totalMiles, around: marks.map { ($0.startMiles, $0.endMiles) })
            unordered = gaps.compactMap { line(on: route, from: $0.start, to: $0.end, tone: plan.baseTone) }
                + marks.compactMap { line(on: route, from: $0.startMiles, to: $0.endMiles, tone: $0.tone) }
        }
        return unordered
            .enumerated()
            .sorted { (rank($0.element.tone), $0.offset) < (rank($1.element.tone), $1.offset) }
            .map(\.element)
    }

    /// The congestion when it is current at `now`, else `nil`.
    public static func currentCongestion(_ congestion: RouteCongestion?, receivedAt: Date?, now: Date) -> RouteCongestion? {
        guard let congestion, let receivedAt,
              !RouteCongestion.isExpired(receivedAt: receivedAt, checkedAt: congestion.checkedAt, at: max(now, receivedAt)) else {
            return nil
        }
        return congestion
    }

    static func worse(_ lhs: RadarScene.Tone, _ rhs: RadarScene.Tone) -> RadarScene.Tone {
        rank(lhs) >= rank(rhs) ? lhs : rhs
    }

    static func rank(_ tone: RadarScene.Tone) -> Int {
        switch tone {
        case .unknown: return 0
        case .clear: return 1
        case .moderate: return 2
        case .heavy: return 3
        }
    }

    private static func mark(_ zone: CongestionZone, tone: RadarScene.Tone) -> RouteLineMark {
        RouteLineMark(
            kind: zone.severity == .heavy ? .heavy : .moderate,
            startMiles: zone.startMiles,
            endMiles: zone.endMiles,
            delayMinutes: zone.delayMinutes,
            roadName: zone.roadName,
            tone: tone
        )
    }

    private static func mark(_ stretch: MinorStretch) -> RouteLineMark {
        RouteLineMark(
            kind: .minor,
            startMiles: stretch.startMiles,
            endMiles: stretch.endMiles,
            delayMinutes: stretch.delayMinutes,
            roadName: stretch.roadName,
            tone: .moderate
        )
    }

    /// The mark kept on the route, or `nil` when what is left is too short to draw
    /// (`DrivingHighlights.minimumMiles`).
    private static func clipped(_ mark: RouteLineMark, toMiles total: Double) -> RouteLineMark? {
        let start = max(mark.startMiles, 0)
        let end = min(mark.endMiles, total)
        guard end - start >= DrivingHighlights.minimumMiles else { return nil }
        return RouteLineMark(kind: mark.kind, startMiles: start, endMiles: end, delayMinutes: mark.delayMinutes, roadName: mark.roadName, tone: mark.tone)
    }

    private static func line(on route: RadarRoute, from start: Double, to end: Double, tone: RadarScene.Tone) -> RouteLineStretch? {
        let coordinates = route.points(fromMile: start, toMile: end).map(\.coordinate)
        guard coordinates.count >= 2 else { return nil }
        return RouteLineStretch(tone: tone, startMiles: start, endMiles: end, coordinates: coordinates)
    }
}

extension RouteLineMark {
    /// The same mark drawn in another colour.
    func with(tone: RadarScene.Tone) -> RouteLineMark {
        RouteLineMark(kind: kind, startMiles: startMiles, endMiles: endMiles, delayMinutes: delayMinutes, roadName: roadName, tone: tone)
    }
}

extension WaitItOutModel {
    /// The trip level the traffic row shows at `now`, or `nil` while it is neutral.
    func routeTrafficLevel(at now: Date) -> TrafficLevel? {
        TrafficStatus.make(
            reading: routeTraffic,
            receivedAt: routeTrafficReceivedAt,
            now: now,
            usesLiveBackend: usesLiveBackend,
            routeState: routeState,
            timeText: { _ in "" }
        ).level
    }

    /// What the route line on screen shows at `now`, or `nil` while it keeps its usual colour
    /// (`RouteLineColoring.plan`).
    func routeLinePlan(at now: Date) -> RouteLinePlan? {
        guard let geometry = routeState.geometry else { return nil }
        return RouteLineColoring.plan(
            geometry: geometry,
            level: routeTrafficLevel(at: now),
            congestion: routeCongestion,
            receivedAt: routeTrafficReceivedAt,
            now: now,
            readingCheckedAt: routeTraffic?.checkedAt
        )
    }

    /// The traffic-coloured stretches of the route on screen at `now`, or none while the line
    /// keeps its usual colour (`RouteLineColoring`).
    public func routeLineStretches(at now: Date) -> [RouteLineStretch] {
        guard let geometry = routeState.geometry, let plan = routeLinePlan(at: now) else { return [] }
        return RouteLineColoring.stretches(geometry: geometry, plan: plan)
    }

    /// What the Route card says about the coloured line at `now`, or `nil` while the line
    /// keeps its usual colour.
    public func routeLineLegend(at now: Date) -> String? {
        guard let plan = routeLinePlan(at: now), let reading = routeTraffic else { return nil }
        return MapRouteText.lineLegend(
            plan: plan,
            delayMinutes: reading.liveMinutes - reading.freeFlowMinutes,
            isTestData: reading.isFixture || (routeCongestion.map { $0.origin != .tomTom } ?? false)
        )
    }

    /// The short phrase for the map's spoken description at `now`, or `nil` while the line
    /// keeps its usual colour.
    public func routeLineSpokenSummary(at now: Date) -> String? {
        routeLinePlan(at: now).map(MapRouteText.lineSpokenSummary(plan:))
    }
}
