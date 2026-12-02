import Foundation

/// Sends one HTTP request. Tests inject a stub, so nothing in them touches the network.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, URLResponse)
}

/// The production transport, backed by `URLSession`; it caps every request's timeout at 15 seconds.
public struct URLSessionTransport: HTTPTransport {
    static let maximumTimeout: TimeInterval = 15

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        var bounded = request
        bounded.timeoutInterval = min(request.timeoutInterval, Self.maximumTimeout)
        return try await session.data(for: bounded)
    }
}
