import Foundation

/// The turn banner at the top of the driving map (Traffic Radar contract, section 4.8): the
/// next maneuver of the route's directions and how far along the route it is. Pure.
///
/// The directions come only from the routing service, with the same answer as the route
/// (`RouteGuidance`), or from the simulated drive. Without them the banner names the road and
/// the distance to the destination and never shows a turn: the device does not guess turns
/// from the shape of the line.
public struct DrivingInstruction: Equatable, Sendable {
    /// What the banner is about.
    public enum Kind: Equatable, Sendable {
        /// The next maneuver ahead, `milesAway` along the route.
        case step(RouteStep, milesAway: Double)
        /// No directions are on hand: keep to the route, `milesLeft` to the destination.
        case followRoute(milesLeft: Double)
        /// The vehicle has reached the end of the route.
        case arrived
    }

    /// What the banner is about.
    public let kind: Kind
    /// The SF Symbol name for the maneuver's arrow.
    public let symbol: String
    /// "0.4 mi", "250 ft", or empty once arrived.
    public let distance: String
    /// "Turn right onto J Street", "Follow the route", "You have arrived".
    public let text: String
    /// The line under it: the road to follow without directions, or `nil`.
    public let detail: String?

    /// A banner as given. Views take theirs from `make`.
    public init(kind: Kind, symbol: String, distance: String, text: String, detail: String?) {
        self.kind = kind
        self.symbol = symbol
        self.distance = distance
        self.text = text
        self.detail = detail
    }

    /// The banner in one sentence for assistive technology: "In 0.4 mi, turn right onto J
    /// Street."
    public var accessibilityLabel: String {
        switch kind {
        case .arrived:
            return "\(text)."
        case .step, .followRoute:
            let lowered = text.prefix(1).lowercased() + text.dropFirst()
            let sentence = "In \(distance), \(lowered)."
            return detail.map { "\(sentence) \($0)." } ?? sentence
        }
    }

    /// The vehicle counts as arrived this close to the end of the route.
    public static let arrivalMiles: Double = 0.02
    /// A step this close behind the vehicle is still shown, so a maneuver does not vanish a
    /// moment before the driver makes it.
    public static let passedMiles: Double = 0.01

    /// The banner for a vehicle at `progressMiles` on a route `routeMiles` long.
    ///
    /// - With directions: the first step that is not the start and is not yet passed. A
    ///   step at the end of the route is the arrival: "Arrive at <destination>".
    /// - Without: "Follow the route", the road the vehicle is on, and the miles left.
    /// - Within `arrivalMiles` of the end: "You have arrived".
    public static func make(guidance: RouteGuidance?, progressMiles: Double, routeMiles: Double, roadName: String?, destinationName: String?) -> DrivingInstruction {
        let total = routeMiles.isFinite ? max(0, routeMiles) : 0
        let progress = progressMiles.isFinite ? min(max(progressMiles, 0), total) : 0
        if total - progress <= arrivalMiles {
            return DrivingInstruction(kind: .arrived, symbol: "flag.checkered", distance: "", text: arrivedText, detail: nil)
        }
        if let guidance,
           let step = guidance.steps.first(where: { $0.maneuver != .depart && $0.atMiles > progress - passedMiles && $0.atMiles <= total + passedMiles }) {
            let away = max(0, step.atMiles - progress)
            return DrivingInstruction(
                kind: .step(step, milesAway: away),
                symbol: symbol(for: step.maneuver),
                distance: RadarText.shortDistance(miles: away),
                text: text(for: step, destinationName: destinationName),
                detail: nil
            )
        }
        let left = total - progress
        return DrivingInstruction(
            kind: .followRoute(milesLeft: left),
            symbol: "arrow.up",
            distance: RadarText.shortDistance(miles: left),
            text: followText,
            detail: roadName.flatMap(cleaned).map { "On \($0) to \(destinationName.flatMap(cleaned) ?? "your destination")" }
                ?? "To \(destinationName.flatMap(cleaned) ?? "your destination")"
        )
    }

    /// The banner once the end of the route is reached.
    public static let arrivedText = "You have arrived"
    /// The banner without directions.
    public static let followText = "Follow the route"

    /// The words for one step. A step without a road leaves the road out.
    public static func text(for step: RouteStep, destinationName: String?) -> String {
        let road = step.road.flatMap(cleaned)
        func onto(_ verb: String) -> String {
            road.map { "\(verb) onto \($0)" } ?? verb
        }
        switch step.maneuver {
        case .depart: return road.map { "Head out on \($0)" } ?? "Head out"
        case .straight: return road.map { "Continue onto \($0)" } ?? "Continue straight"
        case .slightLeft: return onto("Bear left")
        case .slightRight: return onto("Bear right")
        case .turnLeft: return onto("Turn left")
        case .turnRight: return onto("Turn right")
        case .sharpLeft: return onto("Make a sharp left")
        case .sharpRight: return onto("Make a sharp right")
        case .keepLeft: return onto("Keep left")
        case .keepRight: return onto("Keep right")
        case .uTurn: return onto("Make a U-turn")
        case .roundabout: return road.map { "At the roundabout, exit onto \($0)" } ?? "Go through the roundabout"
        case .merge: return onto("Merge")
        case .rampLeft: return road.map { "Take the ramp on the left to \($0)" } ?? "Take the ramp on the left"
        case .rampRight: return road.map { "Take the ramp on the right to \($0)" } ?? "Take the ramp on the right"
        case .arrive: return "Arrive at \(destinationName.flatMap(cleaned) ?? "your destination")"
        }
    }

    /// The arrow for one maneuver.
    public static func symbol(for maneuver: RouteManeuver) -> String {
        switch maneuver {
        case .depart, .straight: return "arrow.up"
        case .slightLeft: return "arrow.up.left"
        case .slightRight: return "arrow.up.right"
        case .turnLeft, .sharpLeft: return "arrow.turn.up.left"
        case .turnRight, .sharpRight: return "arrow.turn.up.right"
        case .keepLeft, .rampLeft: return "arrow.up.left"
        case .keepRight, .rampRight: return "arrow.up.right"
        case .uTurn: return "arrow.uturn.down"
        case .roundabout: return "arrow.triangle.2.circlepath"
        case .merge: return "arrow.triangle.merge"
        case .arrive: return "mappin.and.ellipse"
        }
    }

    private static func cleaned(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
