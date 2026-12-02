import Foundation
import TomTomKit

/// Why the nearby city names are missing, worded for the person. The key is never part of any text. Kept
/// apart from `TrafficIssue`, which speaks about the Traffic API: city names come from TomTom Search.
public enum CityDiscoveryIssue: Hashable, Sendable {
    case missingKey
    /// TomTom did not accept the key (HTTP 401 or 403).
    case invalidKey
    case rateLimited
    case offline
    case timedOut
    case serviceUnavailable
    case unreadableAnswer
    case rejected

    /// `nil` for a cancelled request, which is nothing to report.
    public init?(_ failure: TomTomFailure) {
        switch failure {
        case .missingAPIKey: self = .missingKey
        case .invalidAPIKey, .notPermitted: self = .invalidKey
        case .rateLimited: self = .rateLimited
        case .offline: self = .offline
        case .timedOut: self = .timedOut
        case .serviceUnavailable: self = .serviceUnavailable
        case .unexpectedResponse: self = .unreadableAnswer
        case .invalidRequest, .noRouteFound, .invalidLocation, .arrivalNotInFuture, .departureNotInFuture: self = .rejected
        case .cancelled: return nil
        }
    }

    /// A few words, for the middle of a sentence.
    public var reason: String {
        switch self {
        case .missingKey: return "no TomTom key"
        case .invalidKey: return "TomTom rejected the API key"
        case .rateLimited: return "TomTom request limit reached"
        case .offline: return "you are offline"
        case .timedOut: return "TomTom did not answer in time"
        case .serviceUnavailable: return "TomTom is unavailable"
        case .unreadableAnswer: return "TomTom's answer could not be read"
        case .rejected: return "TomTom turned down the request"
        }
    }

    /// The short note under the rows: "City names unavailable (you are offline). Showing directions instead."
    public var note: String {
        "City names unavailable (\(reason)). Showing directions instead."
    }

    /// A key problem is fixed in Settings; the others by trying again with the refresh button.
    public var recovery: CommuteRecovery {
        switch self {
        case .missingKey, .invalidKey: return .openSettings
        case .rateLimited, .offline, .timedOut, .serviceUnavailable, .unreadableAnswer, .rejected: return .retry
        }
    }
}
