import Foundation
import TomTomKit

/// What the person can do about an issue.
public enum CommuteRecovery: Hashable, Sendable {
    /// Add or fix the TomTom API key in Settings.
    case openSettings
    /// Ask TomTom again.
    case retry
    /// Change the destination or home; asking again would get the same answer.
    case checkPlaces
}

/// Why TomTom has no estimate or search results, worded for the person. The key is never part
/// of any message.
public enum CommuteIssue: Hashable, Sendable {
    case missingKey
    case invalidKey
    case rateLimited
    case noRoute
    case invalidLocation
    case offline
    case timedOut
    case serviceUnavailable
    case unreadableAnswer
    case rejected

    /// `nil` for a cancelled request (nothing to report) and for an arrival or departure that
    /// has passed, which is not a failure.
    public init?(_ failure: TomTomFailure) {
        switch failure {
        case .missingAPIKey: self = .missingKey
        case .invalidAPIKey, .notPermitted: self = .invalidKey
        case .rateLimited: self = .rateLimited
        case .noRouteFound: self = .noRoute
        case .invalidLocation: self = .invalidLocation
        case .offline: self = .offline
        case .timedOut: self = .timedOut
        case .serviceUnavailable: self = .serviceUnavailable
        case .unexpectedResponse: self = .unreadableAnswer
        case .invalidRequest: self = .rejected
        case .arrivalNotInFuture, .departureNotInFuture, .cancelled: return nil
        }
    }

    public var title: String {
        switch self {
        case .missingKey: return "TomTom is not set up"
        case .invalidKey: return "TomTom rejected the API key"
        case .rateLimited: return "TomTom request limit reached"
        case .noRoute: return "No driving route found"
        case .invalidLocation: return "Location is not near a road"
        case .offline: return "You are offline"
        case .timedOut: return "TomTom did not answer in time"
        case .serviceUnavailable: return "TomTom is unavailable"
        case .unreadableAnswer: return "Unexpected answer from TomTom"
        case .rejected: return "TomTom could not plan this trip"
        }
    }

    public var message: String {
        switch self {
        case .missingKey:
            return "Add a TomTom API key in Settings to calculate leave-home times and search for destinations."
        case .invalidKey:
            return "Check the key in Settings. It needs the Routing and Search APIs enabled."
        case .rateLimited:
            return "This API key sent too many requests. Wait a minute, then try again."
        case .noRoute:
            return "TomTom found no driving route from home to this destination. Check the destination and home."
        case .invalidLocation:
            return "TomTom could not match home or the destination to a road. Pick the destination from search or check home in Settings."
        case .offline:
            return "Connect to the internet to update travel times. It tries again automatically."
        case .timedOut:
            return "Try again in a moment."
        case .serviceUnavailable:
            return "TomTom had a problem on its side. Try again in a few minutes."
        case .unreadableAnswer:
            return "The app could not read TomTom's answer. Try again."
        case .rejected:
            return "TomTom turned down the request for this trip. Check its times, destination, and home."
        }
    }

    public var recovery: CommuteRecovery {
        switch self {
        case .missingKey, .invalidKey: return .openSettings
        case .noRoute, .invalidLocation, .rejected: return .checkPlaces
        case .rateLimited, .offline, .timedOut, .serviceUnavailable, .unreadableAnswer: return .retry
        }
    }

    /// Issues the minute tick asks about again on its own. Others wait for Try Again or a change.
    public var retriesAutomatically: Bool {
        switch self {
        case .offline, .timedOut, .serviceUnavailable: return true
        default: return false
        }
    }

    /// SF Symbol for the issue row.
    public var symbol: String {
        switch self {
        case .missingKey, .invalidKey: return "key"
        case .offline: return "wifi.slash"
        case .rateLimited: return "hourglass"
        case .noRoute, .invalidLocation: return "mappin.slash"
        case .timedOut, .serviceUnavailable, .unreadableAnswer, .rejected: return "exclamationmark.triangle"
        }
    }
}
