import Foundation

/// Every word and number format of the Traffic Radar (contract sections 4.4, 4.5 and 4.7).
/// Pure, so the exact text is tested, and identical on both platforms; the views only place
/// it. Numbers are formatted here by hand and never through the device's locale, so a
/// distance reads the same everywhere.
///
/// The radar reports congestion a traffic service reported for the route. No wording here
/// implies that vehicles or obstacles are detected.
public enum RadarText {
    // MARK: Fixed lines

    /// The heading above a zone that starts ahead.
    public static let upcomingHeading = "UPCOMING CONGESTION AT"
    /// The heading above the zone the vehicle is in.
    public static let currentHeading = "CURRENT CONGESTION AT"
    /// The heading when traffic is known and nothing is congested in range.
    public static let clearHeading = "TRAFFIC CLEAR"
    /// The heading when traffic is unknown.
    public static let unknownHeading = "TRAFFIC DATA UNAVAILABLE"
    /// The title when no road name is known.
    public static let currentRoute = "Current route"
    /// The detail line of the clear reading.
    public static let clearDetail = "Normal traffic flow"
    /// The distance line of the unknown reading.
    public static let unknownDistanceLine = "Unable to verify upcoming conditions"
    /// The source note of the simulated drive. It carries no time; nothing was checked.
    public static let simulationSourceNote = "Simulated drive, not live traffic"
    /// What the spoken alerts say in place of a road name.
    public static let spokenRouteName = "your route"

    /// What is spoken for an alert of the simulated drive: the words that say it is simulated,
    /// then the alert, so that a simulated zone is never heard as real traffic.
    public static func spokenSimulatedAlert(_ sentence: String) -> String {
        simulationSourceNote + ". " + sentence
    }

    /// Feet in one statute mile.
    public static let feetPerMile: Double = 5_280
    /// Below this many miles a distance is given in feet.
    public static let feetBelowMiles: Double = 0.1
    /// Feet are rounded to the nearest multiple of this, and never read less than it.
    public static let feetStep: Double = 50

    // MARK: Title

    /// The reading's title: the road's name, or "Current route" when there is none or it is
    /// blank.
    public static func title(roadName: String?) -> String {
        guard let roadName, !roadName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return currentRoute
        }
        return roadName
    }

    // MARK: Distances

    /// A distance in words: under 0.1 mile in feet rounded to the nearest 50 and at least 50
    /// ("250 feet"); otherwise in miles rounded to one decimal ("8.4 miles"), where a zero
    /// decimal is dropped ("2 miles") and one mile is singular ("1 mile"). A distance that is
    /// negative or not a number reads as zero.
    public static func distance(miles: Double) -> String {
        let value = usable(miles)
        if value < feetBelowMiles {
            return "\(feet(value)) feet"
        }
        let number = decimal(value, places: 1)
        return number == "1" ? "1 mile" : "\(number) miles"
    }

    /// The same number with a short unit, for a marker's label: "8.4 mi", "2 mi", "250 ft".
    public static func shortDistance(miles: Double) -> String {
        let value = usable(miles)
        if value < feetBelowMiles {
            return "\(feet(value)) ft"
        }
        return "\(decimal(value, places: 1)) mi"
    }

    /// The distance line of an upcoming zone: "8.4 miles ahead".
    public static func ahead(miles: Double) -> String {
        "\(distance(miles: miles)) ahead"
    }

    /// The distance line of the zone the vehicle is in: "Ends in 2.2 miles".
    public static func endsIn(miles: Double) -> String {
        "Ends in \(distance(miles: miles))"
    }

    /// The distance line of the clear reading: "Next 5 miles".
    public static func next(miles: Double) -> String {
        "Next \(distance(miles: miles))"
    }

    // MARK: Severity and delay

    /// A delay in whole minutes: rounded, and at least 1.
    public static func wholeMinutes(_ minutes: Double) -> Int {
        guard minutes.isFinite else { return 1 }
        return Int(min(max(minutes.rounded(), 1), 100_000))
    }

    /// The delay as it follows the severity: "+6 min delay".
    public static func delay(minutes: Double) -> String {
        "+\(wholeMinutes(minutes)) min delay"
    }

    /// "Moderate congestion" or "Heavy congestion".
    public static func severity(_ severity: CongestionSeverity) -> String {
        switch severity {
        case .moderate: return "Moderate congestion"
        case .heavy: return "Heavy congestion"
        }
    }

    /// A zone's delay when one is known: a finite number of minutes above zero. A delay of
    /// zero or less, one that is not a number, and none at all are all "no delay", so no line
    /// and no alert ever states a delay the traffic service did not report.
    public static func knownDelay(_ delayMinutes: Double?) -> Double? {
        guard let delayMinutes, delayMinutes.isFinite, delayMinutes > 0 else { return nil }
        return delayMinutes
    }

    /// The detail line of a zone: the severity, then the delay when one is known:
    /// "Moderate congestion · +6 min delay". A delay of zero or less is no delay.
    public static func detail(severity: CongestionSeverity, delayMinutes: Double?) -> String {
        guard let known = knownDelay(delayMinutes) else { return self.severity(severity) }
        return "\(self.severity(severity)) \u{00B7} \(delay(minutes: known))"
    }

    // MARK: The radar scene

    /// The label under the radar: "25 MI TRAFFIC SCAN".
    public static func rangeLabel(miles: Double) -> String {
        "\(decimal(usable(miles), places: 1)) MI TRAFFIC SCAN"
    }

    /// A distance arc's label: "5 mi", "0.5 mi". The quarter-mile arcs of the 1 mile range
    /// keep their second decimal ("0.25 mi", "0.75 mi"), because rounding them to one decimal
    /// would print a distance the arc is not at.
    public static func arcLabel(miles: Double) -> String {
        "\(decimal(usable(miles), places: 2)) mi"
    }

    /// What the range control says while the vehicle moves and the control is disabled. The
    /// contract lets the driver change the range only while stopped.
    public static let rangeLockedNote = "Range can be changed only while stopped"

    // MARK: Source notes

    /// The source note for live traffic: "TomTom, checked 7:20 AM". `checkedTime` is the
    /// already formatted time the traffic service was read.
    public static func liveSourceNote(checkedTime: String) -> String {
        "TomTom, checked \(checkedTime)"
    }

    /// The source note for the backend's test data: "Test fixture, not live traffic, checked
    /// 7:20 AM".
    public static func fixtureSourceNote(checkedTime: String) -> String {
        "Test fixture, not live traffic, checked \(checkedTime)"
    }

    /// The source note when no traffic data is on hand: no answer yet, or none that could be
    /// read. A note is always shown, so the radar never leaves the source unsaid.
    public static let noSourceNote = "No traffic data received"

    /// The source note for congestion of the given origin. The simulated drive's note carries
    /// no time.
    public static func sourceNote(origin: RouteCongestion.Origin, checkedTime: String) -> String {
        switch origin {
        case .tomTom: return liveSourceNote(checkedTime: checkedTime)
        case .fixture: return fixtureSourceNote(checkedTime: checkedTime)
        case .simulation: return simulationSourceNote
        }
    }

    // MARK: Spoken

    /// The traffic light in words, since the lamp's colour must never be the only signal:
    /// "Traffic light: yellow." or, with no lamp, "Traffic light: no lamp lit."
    public static func lampSentence(_ lamp: RadarLamp?) -> String {
        guard let lamp else { return "Traffic light: no lamp lit." }
        return "Traffic light: \(lamp.name)."
    }

    /// The whole spoken description of the radar: the reading's own sentence, then the source
    /// note, which is always part of it.
    public static func spokenDescription(reading: RadarReading, sourceNote: String) -> String {
        "\(reading.accessibilityLabel) \(sourceNote)."
    }

    /// A distance as a voice alert says it: at 1.5 miles or more in whole miles ("8 miles"),
    /// from 0.95 up to 1.5 as "1 mile", and below that in the display format ("0.4 miles",
    /// "250 feet").
    public static func spokenDistance(miles: Double) -> String {
        let value = usable(miles)
        if value >= 1.5 {
            return "\(decimal(value, places: 0)) miles"
        }
        if value >= 0.95 {
            return "1 mile"
        }
        return distance(miles: value)
    }

    /// The alert for a zone that has just become the upcoming primary zone: "Upcoming
    /// congestion on US-50 East, 8 miles ahead. Estimated delay of 6 minutes." Without a road
    /// name it says "on your route"; without a delay, or with one of zero or less, the second
    /// sentence is left out.
    public static func upcomingAnnouncement(roadName: String?, milesAhead: Double, delayMinutes: Double?) -> String {
        "Upcoming congestion on \(spokenRoad(roadName)), \(spokenDistance(miles: milesAhead)) ahead." + spokenDelay(delayMinutes)
    }

    /// The alert for a zone the vehicle has just entered: "Entering moderate congestion on
    /// US-50 East. Estimated delay of 6 minutes."
    public static func enteringAnnouncement(severity: CongestionSeverity, roadName: String?, delayMinutes: Double?) -> String {
        let grade: String
        switch severity {
        case .moderate: grade = "moderate"
        case .heavy: grade = "heavy"
        }
        return "Entering \(grade) congestion on \(spokenRoad(roadName))." + spokenDelay(delayMinutes)
    }

    // MARK: Parts

    /// The road name as spoken, or "your route" when there is none.
    static func spokenRoad(_ roadName: String?) -> String {
        guard let roadName, !roadName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return spokenRouteName
        }
        return roadName
    }

    /// The second sentence of an alert, with its leading space, or nothing without a delay.
    /// A delay of zero or less is no delay.
    static func spokenDelay(_ delayMinutes: Double?) -> String {
        guard let known = knownDelay(delayMinutes) else { return "" }
        let minutes = wholeMinutes(known)
        return " Estimated delay of \(minutes) \(minutes == 1 ? "minute" : "minutes")."
    }

    /// A distance that can be formatted: zero for a negative value or one that is not a
    /// number, and capped far beyond any route so the conversion to whole numbers is safe.
    static func usable(_ miles: Double) -> Double {
        guard miles.isFinite else { return 0 }
        return min(max(miles, 0), 1_000_000)
    }

    /// Feet for a distance under 0.1 mile: rounded to the nearest 50, and at least 50.
    static func feet(_ miles: Double) -> Int {
        let rounded = (miles * feetPerMile / feetStep).rounded() * feetStep
        return Int(max(feetStep, rounded))
    }

    /// A number rounded half away from zero to at most `places` decimals, with trailing zeros
    /// and a bare decimal point dropped: 8.4 gives "8.4", 2.04 gives "2", 0.25 at two places
    /// gives "0.25". Always a period, whatever the device's region.
    static func decimal(_ value: Double, places: Int) -> String {
        var scale = 1
        for _ in 0..<max(0, places) {
            scale *= 10
        }
        let scaled = Int((value * Double(scale)).rounded())
        let whole = scaled / scale
        var fraction = scaled % scale
        guard fraction != 0 else { return "\(whole)" }
        var digits = max(0, places)
        while fraction % 10 == 0 {
            fraction /= 10
            digits -= 1
        }
        let text = String(fraction)
        return "\(whole)." + String(repeating: "0", count: max(0, digits - text.count)) + text
    }
}
