import Foundation

/// The voice alert policy of the Traffic Radar (contract section 4.7). A value type with no
/// clock and no speech of its own: the caller hands it each new reading and the current time,
/// and speaks whatever sentence comes back. Voice alerts are optional and off by default; that
/// switch is the caller's.
///
/// - One alert when a zone first becomes the upcoming primary zone, and one when the vehicle
///   enters a zone.
/// - Never the same zone and phase twice. "The same zone" is the same id, or a stretch that
///   overlaps one already announced in the same phase: the same jam can come back under a
///   new id in a later answer, when the traffic service gave none and its ends moved.
/// - Never two alerts less than `minimumGap` apart. An alert that falls inside the gap is
///   dropped, not queued: it counts as given and is not spoken later.
/// - Nothing for clear or unknown traffic.
///
/// One announcer serves one trip. A new path for the same trip keeps what was announced and
/// the gap; the caller calls `reset()` only for a new trip or a new drive.
public struct RadarAnnouncer: Equatable, Sendable {
    /// Which of a zone's two alerts has been given.
    enum Moment: Equatable, Hashable, Sendable {
        /// The zone became the upcoming primary zone.
        case upcoming
        /// The vehicle entered the zone.
        case entering
    }

    /// One alert that has been given, spoken or dropped.
    struct Given: Equatable, Hashable, Sendable {
        /// The zone the alert was about.
        let zoneID: String
        /// Which of its two alerts it was.
        let moment: Moment
        /// Where that zone began, in route miles.
        let startMiles: Double
        /// Where that zone ended, in route miles.
        let endMiles: Double

        /// True when this alert already covers `zone` in `moment`: the same id, or a stretch
        /// that overlaps this one. Stretches that only touch do not overlap.
        func covers(_ zone: CongestionZone, in moment: Moment) -> Bool {
            guard self.moment == moment else { return false }
            return zoneID == zone.id || (startMiles < zone.endMiles && zone.startMiles < endMiles)
        }
    }

    /// The least time between two spoken alerts, in seconds.
    public static let minimumGap: TimeInterval = 30

    /// Every alert given so far, spoken or dropped.
    private var given: [Given] = []
    /// When the last alert was spoken, or `nil` before the first.
    private var lastSpokenAt: Date?

    /// An announcer that has said nothing yet.
    public init() {}

    /// The sentence to speak for this reading at `now`, or `nil` when nothing is to be said.
    /// Call it for every new reading; it remembers what it has already answered.
    public mutating func announcement(for reading: RadarReading, at now: Date) -> String? {
        let moment: Moment
        let zone: CongestionZone
        let sentence: String
        switch reading.phase {
        case .upcoming(let upcoming, let milesAhead):
            moment = .upcoming
            zone = upcoming
            sentence = RadarText.upcomingAnnouncement(roadName: upcoming.roadName, milesAhead: milesAhead, delayMinutes: upcoming.delayMinutes)
        case .current(let current, _):
            moment = .entering
            zone = current
            sentence = RadarText.enteringAnnouncement(severity: current.severity, roadName: current.roadName, delayMinutes: current.delayMinutes)
        case .clear, .unknown:
            return nil
        }
        guard !given.contains(where: { $0.covers(zone, in: moment) }) else { return nil }
        given.append(Given(zoneID: zone.id, moment: moment, startMiles: zone.startMiles, endMiles: zone.endMiles))
        if let lastSpokenAt {
            // A clock that was set back must not silence the alerts for as long as it jumped.
            let elapsed = now.timeIntervalSince(lastSpokenAt)
            if elapsed >= 0, elapsed < Self.minimumGap {
                return nil
            }
        }
        lastSpokenAt = now
        return sentence
    }

    /// Forgets everything, so the next reading is treated as new. For a new trip or a new
    /// drive, never for a new path of the same trip.
    public mutating func reset() {
        given = []
        lastSpokenAt = nil
    }
}
