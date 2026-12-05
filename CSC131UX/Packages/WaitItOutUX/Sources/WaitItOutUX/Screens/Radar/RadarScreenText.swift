import Foundation

/// The Traffic Radar screen's own words, kept apart from the views so they are tested. The
/// lamp, the four lines, the range label and the source note come from `RadarText` and
/// `RadarPresentation`; this adds the screen's titles, its controls and the spoken description
/// of the scope.
///
/// The radar reports congestion a traffic service reported for the route. Nothing here says
/// or implies that it sees the road, other vehicles or obstacles.
enum RadarScreenText {
    /// The small title at the top of the screen.
    static let appTitle = "Wait It Out"

    // MARK: Opening and closing

    /// The Map's button that starts a trip on the driving map, radar included.
    static let openLabel = "Start Directions"
    /// The scan details' close button.
    static let closeLabel = "Close traffic scan"
    /// What the close button does.
    static let closeHint = "Returns to the driving map"

    /// What the Map's button starts. A simulated drive is named as one before it starts.
    static func openHint(for availability: RadarAvailability) -> String {
        switch availability {
        case .simulation: return "Starts a simulated drive on the map, not live traffic"
        case .live, .unavailable: return "Starts the trip on the map with traffic on your route"
        }
    }

    // MARK: A radar that is not open

    /// The four lines for a radar that has no session: traffic is unknown, and the last line
    /// says why the radar cannot be opened when a reason is known.
    static func closedReading(reason: String?) -> RadarReading {
        RadarReading(
            lamp: nil,
            heading: RadarText.unknownHeading,
            title: RadarText.currentRoute,
            distanceLine: RadarText.unknownDistanceLine,
            detail: reason ?? RadarUnknownReason.noRoute.detail,
            phase: .unknown(.noRoute)
        )
    }

    // MARK: Traffic that is not live

    /// The line the screen pins under its header while the traffic on show is made up, or
    /// `nil` when it is not: "Simulated drive, not live traffic" for the simulated drive, and
    /// the source note itself for the backend's test data ("Test fixture, not live traffic,
    /// checked 9:41 AM"). Live traffic, and a radar with no traffic data on hand, have none;
    /// the note under the radar names those. `timeText` formats the check time for people.
    static func dataLabel(for presentation: RadarPresentation, timeText: (Date) -> String) -> String? {
        if let label = presentation.simulationLabel {
            return label
        }
        switch presentation.source {
        case .simulation: return RadarText.simulationSourceNote
        case .fixture(let checkedAt): return RadarText.fixtureSourceNote(checkedTime: timeText(checkedAt))
        case .tomTom, .none: return nil
        }
    }

    // MARK: Options

    /// The range control's title.
    static let rangeTitle = "Range"
    /// The voice alerts switch's title.
    static let voiceTitle = "Voice alerts"
    /// What the voice alerts switch does.
    static let voiceHint = "Speaks one alert when congestion comes up on the route and one when you enter it"

    /// One choice of the range control: "Automatic", "1 mile", "10 miles".
    static func rangeOption(_ preference: RadarRangePreference) -> String {
        guard let miles = preference.fixedMiles else { return "Automatic" }
        return RadarText.distance(miles: miles)
    }

    /// The range control read aloud: the choice, and the range in use when that is automatic.
    static func rangeValue(preference: RadarRangePreference, rangeMiles: Double) -> String {
        guard preference.isAutomatic else { return rangeOption(preference) }
        return "Automatic, now \(RadarText.distance(miles: rangeMiles))"
    }

    // MARK: The scope

    /// The scope as one spoken description: the range, then what is on the route ahead in
    /// words. Unknown traffic is said to be unknown, never left to sound clear.
    static func scopeLabel(for presentation: RadarPresentation) -> String {
        let opening = "Radar scope, range \(RadarText.distance(miles: presentation.rangeMiles))."
        guard let congestion = presentation.traffic.congestion else {
            let drawing = presentation.route == nil ? "No route is drawn." : "The route ahead is drawn in gray."
            return "\(opening) Traffic on the route is unknown. \(drawing)"
        }
        var sentences: [String] = []
        if case .current(let zone, let milesToEnd) = presentation.reading.phase {
            sentences.append("\(RadarText.severity(zone.severity)) on \(RadarText.spokenRoad(zone.roadName)) now, ending in \(RadarText.distance(miles: milesToEnd)).")
        }
        for marker in presentation.scene.markers {
            let road = congestion.zones.first { $0.id == marker.zoneID }?.roadName
            sentences.append("\(RadarText.severity(marker.severity)) \(RadarText.distance(miles: marker.milesAhead)) ahead on \(RadarText.spokenRoad(road)).")
        }
        if sentences.isEmpty {
            sentences.append("No congestion is reported within range.")
        }
        return ([opening] + sentences).joined(separator: " ")
    }

    // MARK: The simulated drive's panel

    /// The panel's title. Every build that shows the panel is a development build.
    static let simulationTitle = "Simulated drive (development only)"
    /// What the panel's title button does.
    static let simulationToggleHint = "Shows or hides the simulated drive's controls"
    static let simulationStart = "Start"
    static let simulationPause = "Pause"
    static let simulationReset = "Reset"
    static let simulationRecalculate = "Recalculate route"
    static let simulationCongestion = "Congestion"
    static let simulationTrafficAvailable = "Traffic data available"
    static let simulationTimeScaleTitle = "Time"
    static let simulationRangeTitle = "Range"
    static let simulationZonesTitle = "Zones"

    /// The step button: "Step 0.5 mi".
    static func simulationStep(miles: Double) -> String {
        "Step \(RadarText.shortDistance(miles: miles))"
    }

    /// Where the simulated drive is: "Mile 8.5 of 26".
    static func simulationProgress(miles: Double, routeMiles: Double) -> String {
        "Mile \(RadarText.decimal(RadarText.usable(miles), places: 1)) of \(RadarText.decimal(RadarText.usable(routeMiles), places: 1))"
    }

    /// The simulated speed: "Speed 60 mph".
    static func simulationSpeed(mph: Double) -> String {
        "Speed \(RadarText.decimal(RadarText.usable(mph), places: 0)) mph"
    }

    /// One choice of the time scale: "30x".
    static func simulationTimeScale(_ scale: Double) -> String {
        "\(RadarText.decimal(RadarText.usable(scale), places: 0))x"
    }

    /// A simulated zone's setting in a word.
    static func simulationZoneSetting(_ setting: RadarSimulation.ZoneSetting) -> String {
        switch setting {
        case .moderate: return "Moderate"
        case .heavy: return "Heavy"
        case .cleared: return "Cleared"
        }
    }

    /// A simulated zone's button: "US-50 East: Moderate". Pressing it moves to the next setting.
    static func simulationZone(_ zone: RadarPresentation.SimulationControls.Zone) -> String {
        "\(zone.name): \(simulationZoneSetting(zone.setting))"
    }
}
