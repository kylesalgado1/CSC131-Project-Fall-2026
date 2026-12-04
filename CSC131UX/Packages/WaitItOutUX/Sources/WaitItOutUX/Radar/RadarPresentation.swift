import Foundation

/// Whether the Traffic Radar can be opened, and what it would show.
public enum RadarAvailability: Equatable, Sendable {
    /// The Demo data mode: the labeled simulated drive. Never live traffic.
    case simulation
    /// The team backend with a driving route and the device's position.
    case live
    /// The radar cannot be opened, with the reason in plain words.
    case unavailable(reason: String)

    /// The reason when the live backend was composed without driving routes.
    public static let withoutRoutesReason = "The radar needs a driving route from the team backend, and this build has none."
    /// The reason when the host supplied no location source.
    public static let withoutPositionReason = "The radar needs your position on the route, and this build cannot read it."

    /// True when `openRadar()` would open something.
    public var canOpen: Bool {
        switch self {
        case .simulation, .live: return true
        case .unavailable: return false
        }
    }

    /// Why the radar cannot be opened, or `nil` when it can.
    public var unavailableReason: String? {
        if case .unavailable(let reason) = self { return reason }
        return nil
    }

    /// Resolves the rule in one place: the simulated drive whenever the team backend is not
    /// the data source in use; live when it is and both a route provider and a location source
    /// exist; otherwise unavailable, naming what is missing.
    public static func resolve(usesLiveBackend: Bool, hasRouteProvider: Bool, hasVehicleLocator: Bool) -> RadarAvailability {
        guard usesLiveBackend else { return .simulation }
        guard hasRouteProvider else { return .unavailable(reason: withoutRoutesReason) }
        guard hasVehicleLocator else { return .unavailable(reason: withoutPositionReason) }
        return .live
    }
}

/// Everything the Traffic Radar screen shows, as one pure value: the screen places it and
/// decides nothing. The model publishes one while the radar is open (`radarPresentation`).
///
/// The radar is an awareness aid for road congestion a traffic service reported. Unknown
/// traffic is never shown as clear: `reading` then has no lamp and says why in words, and the
/// scene draws the route gray.
public struct RadarPresentation: Equatable, Sendable {
    /// Which kind of session this is.
    public enum Mode: Equatable, Hashable, Sendable, CaseIterable {
        /// The simulated drive of the Demo data mode.
        case simulation
        /// A real drive on the team backend's route.
        case live
    }

    /// Where the congestion on show came from, for the note under the radar.
    public enum Source: Equatable, Sendable {
        /// The simulated drive. Its note carries no time; nothing was checked.
        case simulation
        /// The live traffic service, read at `checkedAt` by the server's stamp.
        case tomTom(checkedAt: Date)
        /// The backend's made-up test data, read at `checkedAt`. Never called live.
        case fixture(checkedAt: Date)

        /// The source of a congestion report.
        public init(_ congestion: RouteCongestion) {
            switch congestion.origin {
            case .tomTom: self = .tomTom(checkedAt: congestion.checkedAt)
            case .fixture: self = .fixture(checkedAt: congestion.checkedAt)
            case .simulation: self = .simulation
            }
        }

        /// The note in the contract's words. `timeText` formats the check time for people.
        public func note(timeText: (Date) -> String) -> String {
            switch self {
            case .simulation: return RadarText.simulationSourceNote
            case .tomTom(let checkedAt): return RadarText.liveSourceNote(checkedTime: timeText(checkedAt))
            case .fixture(let checkedAt): return RadarText.fixtureSourceNote(checkedTime: timeText(checkedAt))
            }
        }
    }

    /// The state of the simulated drive's controls. Present only in a simulation session.
    public struct SimulationControls: Equatable, Sendable {
        /// One zone of the route being driven and what it is set to.
        public struct Zone: Equatable, Sendable, Identifiable {
            /// The zone's id, which `cycleRadarSimulationZone(id:)` takes.
            public let id: String
            /// The zone's road name, or "Current route" without one.
            public let name: String
            /// Moderate, heavy or cleared.
            public let setting: RadarSimulation.ZoneSetting
        }

        /// The label every simulated value carries: "Simulated drive, not live traffic".
        public let label: String
        /// Which of the two routes is driven.
        public let course: RadarSimulation.Course
        /// True while the drive moves.
        public let isRunning: Bool
        /// True once the drive has reached the end of the route.
        public let isAtEnd: Bool
        /// Where the drive is, in route miles, for the scrub control.
        public let progressMiles: Double
        /// The route's length, the scrub control's upper end.
        public let routeMiles: Double
        /// The speed the drive is set to, in miles per hour.
        public let speedMph: Double
        /// The fastest the drive can be set to. The slowest is 0.
        public let maximumSpeedMph: Double
        /// How many times faster than real time the drive runs.
        public let timeScale: Double
        /// The time scales that can be chosen.
        public let timeScales: [Double]
        /// How far one step forward moves, in miles.
        public let stepMiles: Double
        /// False while all congestion is switched off (confirmed clear).
        public let isCongestionOn: Bool
        /// False while the drive plays "traffic data unavailable" (unknown).
        public let isTrafficAvailable: Bool
        /// The zones of the route being driven, in route order.
        public let zones: [Zone]

        /// The controls of a simulation as it stands.
        public init(_ simulation: RadarSimulation) {
            label = RadarText.simulationSourceNote
            course = simulation.course
            isRunning = simulation.isRunning
            isAtEnd = simulation.isAtEnd
            progressMiles = simulation.progressMiles
            routeMiles = simulation.route.totalMiles
            speedMph = simulation.speedMph
            maximumSpeedMph = RadarSimulation.maximumSpeedMph
            timeScale = simulation.timeScale
            timeScales = RadarSimulation.timeScales
            stepMiles = RadarSimulation.stepMiles
            isCongestionOn = simulation.isCongestionOn
            isTrafficAvailable = simulation.isTrafficAvailable
            zones = simulation.definedZones.map { zone in
                Zone(
                    id: zone.id,
                    name: RadarText.title(roadName: zone.roadName),
                    setting: simulation.setting(ofZone: zone.id) ?? RadarSimulation.ZoneSetting(zone.severity)
                )
            }
        }
    }

    /// Simulated drive or real drive.
    public let mode: Mode
    /// The lamp and the four lines of words.
    public let reading: RadarReading
    /// What is known about traffic on the route, which also colours the scene's route.
    public let traffic: RadarTraffic
    /// The route to draw, or `nil` when there is none to draw: no route yet, or the vehicle
    /// has not been placed on it, in which case nothing may suggest where the vehicle is.
    public let route: RadarRoute?
    /// The vehicle's progress in route miles. 0 while the vehicle has not been placed.
    public let progressMiles: Double
    /// The vehicle's speed in miles per hour, or `nil` when none is known.
    public let speedMph: Double?
    /// The range in use, in miles: always one of `RadarRange.presets`.
    public let rangeMiles: Double
    /// The automatic pick behind `rangeMiles`, or `nil` with a fixed range. The model hands it
    /// back for the next pick, so the speed band is held.
    public let autoRange: RadarAutoRange?
    /// The label under the radar: "5 MI TRAFFIC SCAN".
    public let rangeLabel: String
    /// Where the congestion on show came from, or `nil` when no traffic data is on hand: the
    /// source note then says "No traffic data received" and the reading's detail line says
    /// why. A simulation always carries `.simulation`.
    public let source: Source?
    /// The driver's range setting: Automatic or a preset.
    public let rangePreference: RadarRangePreference
    /// True while the range may be changed: only while stopped, or before any speed is known.
    /// A speed that was lost after the vehicle was moving keeps it false.
    public let canChangeRange: Bool
    /// True when the driver has voice alerts on. They are off by default.
    public let voiceAlertsEnabled: Bool
    /// True when this device can speak the alerts at all, so the setting can be offered.
    public let canSpeakAlerts: Bool
    /// The simulated drive's controls, or `nil` in a live session.
    public let simulation: SimulationControls?

    // MARK: What the screen reads

    /// The lit lamp, or `nil` when traffic is unknown and no lamp is lit.
    public var lamp: RadarLamp? {
        reading.lamp
    }

    /// True for the simulated drive, whose every value is labeled as simulated.
    public var isSimulation: Bool {
        mode == .simulation
    }

    /// The label the screen shows over a simulated drive, or `nil` for a real one.
    public var simulationLabel: String? {
        simulation?.label
    }

    /// What the range control says while it is disabled, or `nil` while it can be used.
    public var rangeLockNote: String? {
        canChangeRange ? nil : RadarText.rangeLockedNote
    }

    /// The radar scene at the range in use. Nothing is drawn of a route the vehicle has not
    /// been placed on.
    public var scene: RadarScene {
        scene(drawnRangeMiles: rangeMiles)
    }

    /// The radar scene drawn at another range, for the moments a change of range is animated.
    /// The arcs and the label stay those of the range in use.
    public func scene(drawnRangeMiles: Double) -> RadarScene {
        RadarScene.make(route: route, progressMiles: progressMiles, rangeMiles: drawnRangeMiles, arcRangeMiles: rangeMiles, traffic: traffic)
    }

    /// The note under the radar. A note is always shown (contract section 4.4), so this is
    /// never `nil`: with no traffic data on hand it reads "No traffic data received". It stays
    /// optional only for the callers that already unwrap it. `timeText` formats the traffic
    /// service's check time for people.
    public func sourceNote(timeText: (Date) -> String) -> String? {
        source?.note(timeText: timeText) ?? RadarText.noSourceNote
    }

    /// The whole radar as one spoken description: the lamp in words, the four lines, and the
    /// source note, which is always part of it.
    public func spokenDescription(timeText: (Date) -> String) -> String {
        RadarText.spokenDescription(reading: reading, sourceNote: source?.note(timeText: timeText) ?? RadarText.noSourceNote)
    }

    /// A change of progress larger than this many miles between two presentations is a jump,
    /// not driving: the radar opened in the middle of the route, or the vehicle was placed
    /// again somewhere else.
    public static let progressJumpMiles: Double = 0.25

    /// True when the scope must show this presentation at once instead of moving to it from
    /// `previous` (contract section 4.5): there is no earlier picture, the kind of session or
    /// the route changed, or the progress jumped by more than `progressJumpMiles`. Animating
    /// through the miles in between would show positions the vehicle never had.
    public func replacesPicture(of previous: RadarPresentation?) -> Bool {
        guard let previous, previous.mode == mode, previous.route == route else { return true }
        return abs(progressMiles - previous.progressMiles) > Self.progressJumpMiles
    }

    // MARK: Building

    /// The presentation of a simulated drive as it stands. `autoRange` is the last automatic
    /// pick, or `nil` when there is none.
    public static func simulation(
        _ simulation: RadarSimulation,
        autoRange: RadarAutoRange?,
        voiceAlertsEnabled: Bool,
        canSpeakAlerts: Bool
    ) -> RadarPresentation {
        let traffic = simulation.traffic
        let pick = simulation.rangePreference.isAutomatic ? simulation.automaticRange(current: autoRange) : nil
        let range = simulation.rangePreference.fixedMiles ?? pick?.rangeMiles ?? RadarRange.defaultMiles
        return RadarPresentation(
            mode: .simulation,
            reading: RadarReading.make(traffic: traffic, progressMiles: simulation.progressMiles, rangeMiles: range, routeMiles: simulation.route.totalMiles),
            traffic: traffic,
            route: simulation.route,
            progressMiles: simulation.progressMiles,
            speedMph: simulation.vehicleSpeedMph,
            rangeMiles: range,
            autoRange: pick,
            rangeLabel: RadarText.rangeLabel(miles: range),
            source: .simulation,
            rangePreference: simulation.rangePreference,
            canChangeRange: RadarRange.canChange(speedMph: simulation.vehicleSpeedMph),
            voiceAlertsEnabled: voiceAlertsEnabled,
            canSpeakAlerts: canSpeakAlerts,
            simulation: SimulationControls(simulation)
        )
    }

    /// The presentation of a real drive.
    ///
    /// - `route` is the route of the one answer `congestion` came with, or `nil` without one.
    ///   Without a route traffic is always unknown: `loading` or `failed` when `reasons` says
    ///   so, otherwise `noRoute`.
    /// - `progressMiles` is where the vehicle is placed on that route, or `nil` while it is
    ///   not placed: before the first placing fix, and from a silence until the next one.
    ///   `speedMph` is its speed when known, and `wasMoving` whether it was moving when a
    ///   speed was last known (`RadarRange.isMoving`), which keeps the range locked while the
    ///   speed is lost.
    /// - `reasons` are the conditions that hold now and make traffic unknown, in any order;
    ///   the one the contract names first wins. Having no `congestion` is itself "not reported".
    ///   A vehicle that is not placed reads `noPosition` unless `reasons` already says why it
    ///   cannot be placed (`lowAccuracy`, `offRoute`): those outrank the plain "not yet placed".
    /// - `autoRange` is the last automatic pick, or `nil` when there is none.
    ///
    /// The congestion's source is named even while traffic is unknown for another reason, such
    /// as a weak position, because the note still says truthfully what was checked and when.
    public static func live(
        route: RadarRoute?,
        progressMiles: Double?,
        speedMph: Double?,
        wasMoving: Bool = false,
        reasons: [RadarUnknownReason],
        congestion: RouteCongestion?,
        rangePreference: RadarRangePreference,
        autoRange: RadarAutoRange?,
        voiceAlertsEnabled: Bool,
        canSpeakAlerts: Bool
    ) -> RadarPresentation {
        // Without a route there is nothing to scan: the caller says when one is still loading
        // or could not be loaded, and with neither there is none. A vehicle that was never
        // placed on the route has no traffic ahead of it. Both hold whatever else was passed.
        let placed = route.flatMap { route in progressMiles.map(route.clamped) }
        var holding = reasons
        if route == nil {
            if !holding.contains(.loading), !holding.contains(.failed) {
                holding.append(.noRoute)
            }
        } else if placed == nil, !holding.contains(.lowAccuracy), !holding.contains(.offRoute) {
            holding.append(.noPosition)
        }
        let traffic = RadarTraffic.resolve(reasons: holding, congestion: congestion)
        let progress = placed ?? 0
        let pick: RadarAutoRange? = rangePreference.isAutomatic
            ? RadarRange.automatic(
                speedMph: speedMph,
                remainingMiles: route.map { $0.totalMiles - progress } ?? .infinity,
                nextZoneAheadMiles: traffic.congestion?.nextZoneAheadMiles(from: progress),
                current: autoRange
            )
            : nil
        let range = rangePreference.fixedMiles ?? pick?.rangeMiles ?? RadarRange.defaultMiles
        return RadarPresentation(
            mode: .live,
            reading: RadarReading.make(traffic: traffic, progressMiles: progress, rangeMiles: range, routeMiles: route?.totalMiles ?? 0),
            traffic: traffic,
            route: placed == nil ? nil : route,
            progressMiles: progress,
            speedMph: speedMph,
            rangeMiles: range,
            autoRange: pick,
            rangeLabel: RadarText.rangeLabel(miles: range),
            source: congestion.map(Source.init),
            rangePreference: rangePreference,
            canChangeRange: RadarRange.canChange(speedMph: speedMph, wasMoving: wasMoving),
            voiceAlertsEnabled: voiceAlertsEnabled,
            canSpeakAlerts: canSpeakAlerts,
            simulation: nil
        )
    }
}
