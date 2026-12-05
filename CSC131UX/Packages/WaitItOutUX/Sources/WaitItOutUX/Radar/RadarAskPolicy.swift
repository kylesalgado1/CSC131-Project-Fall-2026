import Foundation

/// How one route ask ended, as the Traffic Radar's re-ask schedule sees it (contract section 4.1).
public enum RadarAskOutcome: Equatable, Sendable {
    /// The route came back.
    case success
    /// A failure that can clear on its own: no connection, a timeout, or a server error of 500
    /// and above.
    case passingFailure
    /// Any other failure, one that cannot clear on its own included.
    case otherFailure
}

/// When the route is asked for again while the Traffic Radar is open (contract section 4.1).
/// After a passing failure the next ask comes after one minute, after a second passing failure
/// in a row after two minutes, and from the third on after the usual five minutes, whether or
/// not an answer is on hand. Every other outcome waits the usual five minutes, and a success or
/// another failure ends a run of passing failures.
public enum RadarAskPolicy {
    /// The usual wait between asks, in seconds.
    public static let usualInterval: TimeInterval = 5 * 60

    /// The count of passing failures in a row after an ask ended with `outcome`.
    public static func failureStreak(after streak: Int, outcome: RadarAskOutcome) -> Int {
        outcome == .passingFailure ? streak + 1 : 0
    }

    /// The seconds to wait before the next ask. `streak` is the run of passing failures so far,
    /// this outcome included.
    public static func wait(afterStreak streak: Int, outcome: RadarAskOutcome) -> TimeInterval {
        guard outcome == .passingFailure else { return usualInterval }
        switch streak {
        case ...1:
            return 60
        case 2:
            return 2 * 60
        default:
            return usualInterval
        }
    }
}
