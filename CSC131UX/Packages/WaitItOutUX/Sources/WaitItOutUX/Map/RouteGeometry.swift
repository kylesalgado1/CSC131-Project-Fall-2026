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

    /// The Route card's legend while the line is coloured by traffic, read from the same plan
    /// the line is drawn from (`RouteLineColoring.plan`), so the words and the colours agree.
    ///
    /// It always leads with the whole trip's level, the level the traffic row shows. On a
    /// light trip it names the zones. On a slower trip it says where the delay lies only as
    /// far as the backend placed it: with no current congestion that where is not known; with
    /// zones alone it names them, or says the traffic service marked no single stretch; with
    /// the delay placed along the route it names the marked stretches and what the rest of the
    /// line means. It never calls any part of a slower trip close to normal unless the backend
    /// graded the delay left over there as light.
    ///
    /// `delayMinutes` is the live time less the time without traffic, both as the backend
    /// reported them; it is said only when it rounds to at least a minute. Stretches are named
    /// heavy first, then moderate, then minor, each by where it starts, at most three. Test
    /// data is never called live.
    public static func lineLegend(plan: RouteLinePlan, delayMinutes: Double, isTestData: Bool) -> String {
        let level = plan.level
        let name = levelName(level)
        // "moderate for the whole trip, about 9 min slower than without traffic."
        var trip = "\(name) for the whole trip"
        if let delay = wholeMinutes(delayMinutes) {
            trip += ", about \(delay) min slower than without traffic"
        }
        trip += "."
        let colour = level == .heavy ? "Red" : "Yellow"
        var text: String
        switch (level, plan.basis) {
        case (.light, _):
            text = plan.marks.isEmpty
                ? "Green line: traffic is light along the route."
                : "Green line: traffic is light overall. Yellow marks a moderate stretch, red a heavy one: " + stretchList(plan.marks) + "."
        case (_, .levelOnly):
            text = "\(colour) line: traffic is \(trip) Where along the route is not known right now."
        case (_, .zones):
            text = "\(colour) line: traffic is \(trip)"
            if plan.marks.isEmpty {
                text += " The traffic service marked no single stretch as moderate or heavy."
            } else {
                text += " Slowest " + (plan.marks.count == 1 ? "stretch" : "stretches") + ": " + stretchList(plan.marks) + "."
            }
        case (_, .attributed):
            text = attributedLegend(plan: plan, trip: trip, colour: colour)
        }
        if isTestData {
            text += " Test data, not live traffic."
        }
        return text
    }

    /// The legend of a moderate or heavy trip whose delay the backend placed along the route.
    /// `trip` is the level and delay, such as "heavy for the whole trip.".
    private static func attributedLegend(plan: RouteLinePlan, trip: String, colour: String) -> String {
        // The floor raised every mark to red: none of them was heavy by itself.
        let floor: String
        if !plan.floorApplied {
            floor = ""
        } else if plan.marks.count == 1 {
            floor = " It is not heavy on its own, but with the rest of the delay it makes the trip heavy."
        } else {
            floor = " None of these is heavy on its own; together they make the trip heavy."
        }
        let unmarked = wholeMinutes(plan.unmarkedDelayMinutes)
        if plan.marks.isEmpty {
            // The whole line is the trip's colour: nothing was tied to a stretch.
            return "\(colour) line: traffic is \(trip) The traffic service did not tie the delay to any one stretch of the route."
        }
        if plan.baseTone == .clear {
            let tones = Set(plan.marks.map(\.tone))
            let meaning: String
            if tones == [.moderate] {
                meaning = "Yellow marks where the delay is"
            } else if tones == [.heavy] {
                meaning = "Red marks where the delay is"
            } else {
                meaning = "Red marks a heavy stretch, yellow a minor or moderate one"
            }
            return "Traffic is \(trip) \(meaning): \(stretchList(plan.marks)).\(floor) The rest of the route is green: close to normal."
        }
        if plan.baseTone == RouteLineColoring.baseTone(for: plan.level) {
            var text = "\(colour) line: traffic is \(trip)"
            if let unmarked {
                text += " About \(unmarked) min of it is not tied to any one stretch."
            }
            text += " Slowest " + (plan.marks.count == 1 ? "spot" : "spots") + ": " + stretchList(plan.marks) + "."
            if plan.level == .moderate, plan.marks.contains(where: { $0.kind == .heavy }) {
                text += " Red marks a heavy stretch."
            }
            return text
        }
        // A heavy trip on a yellow base: the red marks stand out, and the yellow ones are named
        // too, so the minutes said for the rest are only the delay no stretch carries.
        let red = plan.marks.filter { $0.tone == .heavy }
        let yellow = plan.marks.filter { $0.tone != .heavy }
        var text = "Traffic is \(trip) Red marks where it is worst: \(stretchList(red))."
        if !yellow.isEmpty {
            text += " Also slow, in yellow: \(stretchList(yellow))."
        }
        text += floor
        text += unmarked.map { " The rest of the route is yellow: about \($0) min of the delay is spread along it." }
            ?? " The rest of the route is yellow: moderate traffic spread along it."
        return text
    }

    /// "J St (heavy), I-80 Bus East (moderate, about 4 min) and K St (minor)": heavy first, then
    /// moderate, then minor, each by where it starts; at most three, then "and 2 more".
    static func stretchList(_ marks: [RouteLineMark]) -> String {
        let ordered = marks.enumerated()
            .sorted { ($1.element.kind, $0.element.startMiles, $0.offset) < ($0.element.kind, $1.element.startMiles, $1.offset) }
            .map(\.element)
        let shown = ordered.prefix(3).map { mark -> String in
            let road = mark.roadName ?? "an unnamed road"
            var detail: String
            switch mark.kind {
            case .heavy: detail = "heavy"
            case .moderate: detail = "moderate"
            case .minor: detail = "minor"
            }
            if let delay = wholeMinutes(mark.delayMinutes) {
                detail += ", about \(delay) min"
            }
            return "\(road) (\(detail))"
        }
        var parts = Array(shown)
        if ordered.count > 3 {
            parts.append("\(ordered.count - 3) more")
        }
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + (parts.last ?? "")
    }

    /// The short phrase for the map's spoken description: "colored by traffic, moderate for
    /// the whole trip, 1 stretch marked". Only the marks drawn in another colour than the rest
    /// of the line are counted. On a slower trip it adds ", the rest close to normal" when the
    /// rest of the line is green, and ", location not known" when there is no current
    /// congestion to say where the delay lies.
    public static func lineSpokenSummary(plan: RouteLinePlan) -> String {
        let count = plan.visibleMarks.count
        let marked: String
        switch count {
        case 0: marked = "no stretch marked"
        case 1: marked = "1 stretch marked"
        default: marked = "\(count) stretches marked"
        }
        var text = "colored by traffic, \(levelName(plan.level)) for the whole trip, \(marked)"
        if plan.level != .light {
            if plan.basis == .attributed, plan.baseTone == .clear {
                text += ", the rest close to normal"
            }
            if plan.basis == .levelOnly {
                text += ", location not known"
            }
        }
        return text
    }

    /// The level's word: "light", "moderate" or "heavy".
    private static func levelName(_ level: TrafficLevel) -> String {
        switch level {
        case .light: return "light"
        case .moderate: return "moderate"
        case .heavy: return "heavy"
        }
    }

    /// Minutes rounded to a whole number, or `nil` when there are none to say: no value, not a
    /// finite number, or less than one once rounded.
    private static func wholeMinutes(_ minutes: Double?) -> Int? {
        guard let minutes, minutes.isFinite else { return nil }
        let rounded = minutes.rounded()
        guard rounded >= 1, rounded < Double(Int.max) else { return nil }
        return Int(rounded)
    }

    /// The map's spoken description of the line between the two pins. With `coloring`
    /// (`lineSpokenSummary`) the line is said to be coloured by traffic.
    public static func mapLineDescription(for state: RouteState, coloring: String? = nil) -> String {
        if let route = state.geometry {
            let line = "joined by the driving route from the team backend via \(route.sourceLabel)"
            guard let coloring else { return line }
            return line + ", " + coloring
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
