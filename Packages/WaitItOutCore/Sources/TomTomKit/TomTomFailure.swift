import Foundation

/// Why a TomTom request produced no usable answer. No case ever carries the API key.
public enum TomTomFailure: Error, Hashable, Sendable {
    case missingAPIKey
    /// HTTP 401 or 403. TomTom answers a missing or wrong key with 401 even though its docs list 403.
    case invalidAPIKey
    /// HTTP 403 from an API the key is valid for elsewhere but not enabled on, such as Traffic. Only the
    /// Traffic client produces it; Routing and Search treat 403 as `invalidAPIKey`.
    case notPermitted
    case rateLimited
    case noRouteFound
    case invalidLocation
    /// The requested arrival is not after `now`; detected before any request is sent.
    case arrivalNotInFuture
    /// The requested departure is not after `now`; detected before any request is sent.
    case departureNotInFuture
    /// Any other rejected request; `code` is TomTom's detailed error code when the body carried one.
    case invalidRequest(code: String?)
    case offline
    /// The connection timed out, or TomTom reported COMPUTE_TIME_LIMIT_EXCEEDED.
    case timedOut
    case serviceUnavailable(status: Int)
    case unexpectedResponse
    case cancelled
}
