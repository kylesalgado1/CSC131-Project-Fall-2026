import Foundation

/// Short phrases the Trip tiles build from times. Pure, so no view decides a number or a boundary.
public enum TripTileText {
    public struct Countdown: Hashable, Sendable {
        public let text: String
        public let spoken: String
    }

    /// A time this close to now reads "now".
    public static let nowWindow: TimeInterval = 60
    /// A time this far from now (or more) gets no countdown.
    public static let countdownLimit: TimeInterval = 24 * 3_600

    /// "in 25 min", "now", "5 min ago"; nil for a time a day or more away.
    public static func countdown(to date: Date, now: Date) -> Countdown? {
        let seconds = date.timeIntervalSince(now)
        if abs(seconds) < nowWindow { return Countdown(text: "now", spoken: "now") }
        if abs(seconds) >= countdownLimit { return nil }
        let short = Fmt.shortDuration(abs(seconds))
        let spoken = Fmt.duration(minutes: Int((abs(seconds) / 60).rounded()))
        return seconds > 0
            ? Countdown(text: "in \(short)", spoken: "in \(spoken)")
            : Countdown(text: "\(short) ago", spoken: "\(spoken) ago")
    }

    /// Leaving now shows only when the leave time is close or has passed; a trip hours away would
    /// compare against traffic that will have changed.
    public static func showsLeavingNow(leaveAt: Date, now: Date) -> Bool {
        leaveAt.timeIntervalSince(now) <= EstimateFreshness.soonWindow
    }

    /// Leaving at `now` arrives one drive after the clock, not after TomTom answered.
    public static func leavingNowArrival(now: Date, travelTime: TimeInterval) -> Date {
        now.addingTimeInterval(travelTime)
    }

    /// How an arrival compares with the start of the activity.
    public struct StartMargin: Hashable, Sendable {
        public let text: String
        public let isWarning: Bool
    }

    public static func margin(arrival: Date, start: Date) -> StartMargin {
        let minutes = Int((start.timeIntervalSince(arrival) / 60).rounded())
        if minutes > 0 { return StartMargin(text: "About \(Fmt.duration(minutes: minutes)) before it starts", isWarning: false) }
        if minutes == 0 { return StartMargin(text: "About when it starts", isWarning: true) }
        return StartMargin(text: "About \(Fmt.duration(minutes: -minutes)) after it starts", isWarning: true)
    }

    /// "7.2 mi" read as words.
    public static func spokenDistance(meters: Int) -> String {
        Fmt.distance(meters: meters).replacingOccurrences(of: " mi", with: " miles")
    }

    public static func spokenDrive(_ interval: TimeInterval) -> String {
        Fmt.duration(minutes: Fmt.driveMinutes(interval))
    }
}
