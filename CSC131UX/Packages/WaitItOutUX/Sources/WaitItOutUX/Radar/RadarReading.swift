import Foundation

/// The radar's primary reading (Traffic Radar contract, sections 4.2 to 4.4): which lamp is
/// lit and the four lines of words next to it. Pure, so every row of the contract's scenario
/// table is tested; the views only place what `make` returns.
///
/// The lamp is never the only signal: every reading carries its words, and
/// `accessibilityLabel` states the lamp in words too.
public struct RadarReading: Equatable, Sendable {
    /// What the reading is about, with the numbers behind its words.
    public enum Phase: Equatable, Sendable {
        /// The nearest zone that starts ahead within range, and how far ahead it starts.
        case upcoming(zone: CongestionZone, milesAhead: Double)
        /// The zone the vehicle is in, and how far ahead it ends.
        case current(zone: CongestionZone, milesToEnd: Double)
        /// Traffic is known and no zone is in range; the miles the statement covers.
        case clear(miles: Double)
        /// Traffic is unknown.
        case unknown(RadarUnknownReason)
    }

    /// The lit lamp, or `nil` when traffic is unknown and no lamp is lit.
    public let lamp: RadarLamp?
    /// The first line, in capitals: "UPCOMING CONGESTION AT".
    public let heading: String
    /// The second line: the road's name, or "Current route".
    public let title: String
    /// The third line: "8.4 miles ahead", "Ends in 2.2 miles", "Next 5 miles".
    public let distanceLine: String
    /// The fourth line: the severity and delay, "Normal traffic flow", or why traffic is unknown.
    public let detail: String
    /// What the reading is about, with the zone and the miles behind its words.
    public let phase: Phase

    /// A reading as given. Views take theirs from `make`.
    public init(lamp: RadarLamp?, heading: String, title: String, distanceLine: String, detail: String, phase: Phase) {
        self.lamp = lamp
        self.heading = heading
        self.title = title
        self.distanceLine = distanceLine
        self.detail = detail
        self.phase = phase
    }

    /// The primary zone, or `nil` for the clear and unknown readings.
    public var zone: CongestionZone? {
        switch phase {
        case .upcoming(let zone, _), .current(let zone, _): return zone
        case .clear, .unknown: return nil
        }
    }

    /// The reading as one spoken sentence: the lamp in words, then the four lines. A heading
    /// that ends in "AT" runs on into the road's name: "Traffic light: yellow. UPCOMING
    /// CONGESTION AT US-50 East. 8.4 miles ahead. Moderate congestion · +6 min delay."
    public var accessibilityLabel: String {
        let opening: String
        switch phase {
        case .upcoming, .current: opening = "\(heading) \(title)."
        case .clear, .unknown: opening = "\(heading). \(title)."
        }
        return "\(RadarText.lampSentence(lamp)) \(opening) \(distanceLine). \(detail)."
    }

    /// Resolves the reading for a vehicle at `progressMiles` on a route `routeMiles` long,
    /// looking `rangeMiles` ahead.
    ///
    /// With known traffic: zones that end at or before the vehicle are passed. The current
    /// zone is one the vehicle is in; of several, the heavier, then the one that starts
    /// earlier. The upcoming zone is the one with the smallest start ahead of the vehicle, if
    /// that start is within range. The primary zone is the current one, else the upcoming
    /// one, else none, which is clear. A zone that starts beyond the range is not shown and
    /// lights no lamp.
    public static func make(traffic: RadarTraffic, progressMiles: Double, rangeMiles: Double, routeMiles: Double) -> RadarReading {
        guard case .known(let congestion) = traffic else {
            let reason = traffic.unknownReason ?? .notReported
            return RadarReading(
                lamp: nil,
                heading: RadarText.unknownHeading,
                title: RadarText.currentRoute,
                distanceLine: RadarText.unknownDistanceLine,
                detail: reason.detail,
                phase: .unknown(reason)
            )
        }
        let total = routeMiles.isFinite ? max(0, routeMiles) : 0
        let progress = progressMiles.isFinite ? min(max(progressMiles, 0), total) : 0
        let range = rangeMiles.isFinite ? max(0, rangeMiles) : 0
        let ahead = congestion.zones.filter { $0.endMiles > progress }

        if let current = currentZone(in: ahead, at: progress) {
            let milesToEnd = current.endMiles - progress
            return RadarReading(
                lamp: .lamp(for: current.severity),
                heading: RadarText.currentHeading,
                title: RadarText.title(roadName: current.roadName),
                distanceLine: RadarText.endsIn(miles: milesToEnd),
                detail: RadarText.detail(severity: current.severity, delayMinutes: current.delayMinutes),
                phase: .current(zone: current, milesToEnd: milesToEnd)
            )
        }
        if let upcoming = upcomingZone(in: ahead, at: progress, range: range) {
            let milesAhead = upcoming.startMiles - progress
            return RadarReading(
                lamp: .lamp(for: upcoming.severity),
                heading: RadarText.upcomingHeading,
                title: RadarText.title(roadName: upcoming.roadName),
                distanceLine: RadarText.ahead(miles: milesAhead),
                detail: RadarText.detail(severity: upcoming.severity, delayMinutes: upcoming.delayMinutes),
                phase: .upcoming(zone: upcoming, milesAhead: milesAhead)
            )
        }
        let clearMiles = min(range, total - progress)
        return RadarReading(
            lamp: .green,
            heading: RadarText.clearHeading,
            title: RadarText.title(roadName: congestion.roadName(atMile: progress)),
            distanceLine: RadarText.next(miles: clearMiles),
            detail: RadarText.clearDetail,
            phase: .clear(miles: clearMiles)
        )
    }

    /// The zone the vehicle is in: of several, the heavier, then the earlier start, then the
    /// one reported first.
    static func currentZone(in zones: [CongestionZone], at progress: Double) -> CongestionZone? {
        var best: CongestionZone?
        for zone in zones where zone.contains(mile: progress) {
            guard let chosen = best else {
                best = zone
                continue
            }
            if zone.severity > chosen.severity || (zone.severity == chosen.severity && zone.startMiles < chosen.startMiles) {
                best = zone
            }
        }
        return best
    }

    /// The zone with the smallest start ahead of the vehicle, when that start is within range.
    /// Of several that start at the same mile, the heavier.
    static func upcomingZone(in zones: [CongestionZone], at progress: Double, range: Double) -> CongestionZone? {
        var best: CongestionZone?
        for zone in zones where zone.startMiles > progress {
            guard let chosen = best else {
                best = zone
                continue
            }
            if zone.startMiles < chosen.startMiles || (zone.startMiles == chosen.startMiles && zone.severity > chosen.severity) {
                best = zone
            }
        }
        guard let best, best.startMiles - progress <= range else { return nil }
        return best
    }
}
