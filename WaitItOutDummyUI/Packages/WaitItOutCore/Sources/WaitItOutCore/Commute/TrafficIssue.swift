import Foundation
import TomTomKit

/// Why the area traffic tile has no answer, worded for the person. The key is never part of any
/// message. Kept apart from `CommuteIssue` because a rejected key means different things here: the
/// Traffic API can be switched off for a key that routes fine.
public enum TrafficIssue: Hashable, Sendable {
    case missingKey
    /// TomTom did not accept the key at all (HTTP 401).
    case invalidKey
    /// The key is valid but the Traffic API is not enabled for it (HTTP 403 on this API).
    case notEnabled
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
        case .invalidAPIKey: self = .invalidKey
        case .notPermitted: self = .notEnabled
        case .rateLimited: self = .rateLimited
        case .offline: self = .offline
        case .timedOut: self = .timedOut
        case .serviceUnavailable: self = .serviceUnavailable
        case .unexpectedResponse: self = .unreadableAnswer
        case .invalidRequest, .noRouteFound, .invalidLocation, .arrivalNotInFuture, .departureNotInFuture: self = .rejected
        case .cancelled: return nil
        }
    }

    public var title: String {
        switch self {
        case .missingKey: return "TomTom is not set up"
        case .invalidKey: return "TomTom rejected the API key"
        case .notEnabled: return "Traffic is not enabled for this key"
        case .rateLimited: return "TomTom request limit reached"
        case .offline: return "You are offline"
        case .timedOut: return "TomTom did not answer in time"
        case .serviceUnavailable: return "TomTom is unavailable"
        case .unreadableAnswer: return "Unexpected answer from TomTom"
        case .rejected: return "TomTom could not check traffic"
        }
    }

    public var message: String {
        switch self {
        case .missingKey:
            return "Add a TomTom API key in Settings to see traffic around home."
        case .invalidKey:
            return "Check the key in Settings. It needs the Traffic API enabled."
        case .notEnabled:
            return "TomTom accepted the key but not for traffic. Turn on the Traffic API for this key in your TomTom account, then try again."
        case .rateLimited:
            return "This API key sent too many requests. Wait a minute, then try again."
        case .offline:
            return "Connect to the internet to see traffic around home."
        case .timedOut:
            return "Try again in a moment."
        case .serviceUnavailable:
            return "TomTom had a problem on its side. Try again in a few minutes."
        case .unreadableAnswer:
            return "The app could not read TomTom's traffic answer. Try again."
        case .rejected:
            return "TomTom turned down the traffic request. Try again later, or check home in Settings."
        }
    }

    public var recovery: CommuteRecovery {
        switch self {
        case .missingKey, .invalidKey, .notEnabled: return .openSettings
        case .rateLimited, .offline, .timedOut, .serviceUnavailable, .unreadableAnswer, .rejected: return .retry
        }
    }

    /// Asking again on an appearance, foreground, or refresh can help (once a minute has passed since the
    /// last try). A key problem waits for a changed key, home, or radius, or the refresh button, so a
    /// repeated failure never burns the monthly request quota.
    public var retriesOnRefresh: Bool {
        switch self {
        case .missingKey, .invalidKey, .notEnabled, .rejected: return false
        case .rateLimited, .offline, .timedOut, .serviceUnavailable, .unreadableAnswer: return true
        }
    }

    /// SF Symbol for the issue row.
    public var symbol: String {
        switch self {
        case .missingKey, .invalidKey, .notEnabled: return "key"
        case .offline: return "wifi.slash"
        case .rateLimited: return "hourglass"
        case .timedOut, .serviceUnavailable, .unreadableAnswer, .rejected: return "exclamationmark.triangle"
        }
    }
}
