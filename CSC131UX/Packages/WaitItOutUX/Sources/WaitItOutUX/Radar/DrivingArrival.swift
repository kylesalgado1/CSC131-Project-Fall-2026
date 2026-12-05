import Foundation

/// The arrival estimate on the driving map (Traffic Radar contract, section 4.8): the miles
/// left along the route always, and the minutes and the arrival time only when there is a
/// drive time to scale. Pure.
///
/// - A real drive scales the backend's own drive time with traffic (`TrafficReading
///   .liveMinutes`, which came with the same route answer) by the share of the route still
///   ahead, and only while that reading is current (`TrafficReading.lifetime`). Otherwise the
///   time is not shown: the miles alone are.
/// - The simulated drive uses its set speed and the delays of the zones still ahead, and is
///   labeled simulated with everything else it shows. While its traffic is unknown the time
///   is not shown, since the delays ahead are not known.
/// - Within `DrivingInstruction.arrivalMiles` of the end, where the banner says the vehicle
///   has arrived, there is no time left to show: the miles alone are.
public struct DrivingArrival: Equatable, Sendable {
    /// What the minutes were scaled from.
    public enum Basis: Equatable, Sendable {
        /// The backend's drive time with traffic for the whole route.
        case liveTraffic(TrafficReading)
        /// The simulated drive at its set speed, in miles per hour.
        case simulation(speedMph: Double)
    }

    /// Miles left along the route.
    public let milesLeft: Double
    /// Minutes left, or `nil` when there is no current drive time to scale, while the
    /// simulated drive's traffic is unknown, and once the vehicle has arrived.
    public let minutesLeft: Double?
    /// When the vehicle should arrive, or `nil` without `minutesLeft`.
    public let arrival: Date?
    /// True for the simulated drive and the backend's test data: never called live.
    public let isSimulatedOrTest: Bool

    /// An estimate as given. Views take theirs from `make`.
    public init(milesLeft: Double, minutesLeft: Double?, arrival: Date?, isSimulatedOrTest: Bool) {
        self.milesLeft = milesLeft
        self.minutesLeft = minutesLeft
        self.arrival = arrival
        self.isSimulatedOrTest = isSimulatedOrTest
    }

    /// "12.4 mi".
    public var milesText: String {
        RadarText.shortDistance(miles: milesLeft)
    }

    /// "18 min", "1 h 5 min", or `nil` without minutes.
    public var minutesText: String? {
        minutesLeft.map(Self.durationText)
    }

    /// A duration in whole minutes, at least 1: "18 min", "1 h", "1 h 5 min".
    public static func durationText(_ minutes: Double) -> String {
        let whole = RadarText.wholeMinutes(minutes)
        guard whole >= 60 else { return "\(whole) min" }
        let hours = whole / 60
        let rest = whole % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// The estimate for a vehicle at `progressMiles`.
    ///
    /// - `basis` `nil`, a live reading the device received `TrafficReading.lifetime` ago or
    ///   longer (or with a device clock earlier than its receipt), or minutes that are not a
    ///   positive finite number: miles only.
    /// - A simulation at a speed of 0, or with `zones` `nil`: miles only.
    /// - Within `DrivingInstruction.arrivalMiles` of the end, on either drive: miles only, as
    ///   the banner says the vehicle has arrived.
    /// - `zones` are the zones of the known traffic, for the simulation's delays, or `nil`
    ///   while traffic is unknown. An empty list is traffic confirmed clear. A zone ahead adds
    ///   its whole delay, the zone the vehicle is in the share of it still ahead. The live
    ///   drive does not use them: its drive time already counts the traffic.
    public static func make(
        basis: Basis?,
        receivedAt: Date?,
        progressMiles: Double,
        routeMiles: Double,
        zones: [CongestionZone]?,
        now: Date
    ) -> DrivingArrival {
        let total = routeMiles.isFinite ? max(0, routeMiles) : 0
        let progress = progressMiles.isFinite ? min(max(progressMiles, 0), total) : 0
        let left = total - progress
        let isSimulatedOrTest: Bool
        switch basis {
        case .none: isSimulatedOrTest = false
        case .liveTraffic(let reading): isSimulatedOrTest = reading.isFixture
        case .simulation: isSimulatedOrTest = true
        }
        let milesOnly = DrivingArrival(milesLeft: left, minutesLeft: nil, arrival: nil, isSimulatedOrTest: isSimulatedOrTest)
        // The same test as the banner's "You have arrived", so the two change together.
        if left <= DrivingInstruction.arrivalMiles {
            return milesOnly
        }
        switch basis {
        case .none:
            return milesOnly
        case .liveTraffic(let reading):
            let isCurrent = receivedAt.map { now >= $0 && !TrafficReading.isExpired(receivedAt: $0, at: now) } ?? false
            guard isCurrent, total > 0, reading.liveMinutes.isFinite, reading.liveMinutes > 0 else {
                return milesOnly
            }
            let minutes = reading.liveMinutes * left / total
            return DrivingArrival(milesLeft: left, minutesLeft: minutes, arrival: now.addingTimeInterval(minutes * 60), isSimulatedOrTest: isSimulatedOrTest)
        case .simulation(let speedMph):
            guard speedMph.isFinite, speedMph > 0, let zones else {
                return milesOnly
            }
            let delays = zones.reduce(0.0) { sum, zone in
                guard let delay = RadarText.knownDelay(zone.delayMinutes), zone.endMiles > progress else { return sum }
                if zone.startMiles >= progress { return sum + delay }
                let length = zone.endMiles - zone.startMiles
                return sum + delay * (zone.endMiles - progress) / length
            }
            let minutes = left / speedMph * 60 + delays
            return DrivingArrival(milesLeft: left, minutesLeft: minutes, arrival: now.addingTimeInterval(minutes * 60), isSimulatedOrTest: isSimulatedOrTest)
        }
    }
}
