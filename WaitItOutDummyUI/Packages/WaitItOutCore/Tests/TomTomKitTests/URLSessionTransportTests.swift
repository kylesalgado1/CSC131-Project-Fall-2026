import Foundation
import Synchronization
import XCTest
@testable import TomTomKit

/// Intercepts every request of a session configured with it, so `URLSessionTransport` runs without network.
final class InterceptingURLProtocol: URLProtocol {
    enum Outcome: Sendable {
        case respond(status: Int, body: String)
        case fail(URLError)
    }

    static let outcome = Mutex<Outcome>(.fail(URLError(.unknown)))
    static let seen = Mutex<[URLRequest]>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.seen.withLock { $0.append(request) }
        switch Self.outcome.withLock({ $0 }) {
        case .respond(let status, let body):
            let url = request.url ?? URL(fileURLWithPath: "/")
            guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case .fail(let error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class URLSessionTransportTests: XCTestCase {
    private func interceptedTransport(_ outcome: InterceptingURLProtocol.Outcome) -> URLSessionTransport {
        InterceptingURLProtocol.outcome.withLock { $0 = outcome }
        InterceptingURLProtocol.seen.withLock { $0 = [] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [InterceptingURLProtocol.self]
        return URLSessionTransport(session: URLSession(configuration: configuration))
    }

    func testSendsTheBuiltRequestAndParsesTheAnswer() async throws {
        let transport = interceptedTransport(.respond(status: 200, body: Fixtures.routeSuccess))
        let client = TomTomRoutingClient(transport: transport)
        let estimate = try await client.estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now).get()
        XCTAssertEqual(estimate.travelTime, 161)
        let seen = InterceptingURLProtocol.seen.withLock { $0 }
        XCTAssertEqual(seen.count, 1)
        XCTAssertEqual(seen.first?.url, client.urlRequest(for: try sampleQuery(), key: try sampleKey())?.url)
    }

    func testCapsTheTimeoutAtFifteenSeconds() async throws {
        let transport = interceptedTransport(.respond(status: 204, body: ""))
        let url = try XCTUnwrap(URL(string: "https://api.tomtom.com/ping"))
        _ = try await transport.send(URLRequest(url: url, timeoutInterval: 60))
        _ = try await transport.send(URLRequest(url: url, timeoutInterval: 5))
        let timeouts = InterceptingURLProtocol.seen.withLock { $0.map(\.timeoutInterval) }
        XCTAssertEqual(timeouts, [15, 5])
    }

    func testSessionErrorsMapToFailures() async throws {
        let offline = interceptedTransport(.fail(URLError(.notConnectedToInternet)))
        let offlineResult = await TomTomRoutingClient(transport: offline).estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now)
        XCTAssertEqual(offlineResult.failure, .offline)
        let slow = interceptedTransport(.fail(URLError(.timedOut)))
        let slowResult = await TomTomSearchClient(transport: slow).suggestions(for: "campus", near: nil, key: try sampleKey())
        XCTAssertEqual(slowResult.failure, .timedOut)
    }
}
