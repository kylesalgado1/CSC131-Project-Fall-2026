import Foundation
import Synchronization
import XCTest
@testable import TomTomKit

/// Answers requests from a script and records every request it was asked to send. No network is used.
final class StubTransport: HTTPTransport {
    enum Reply: Sendable {
        case http(status: Int, body: String)
        /// Cancels the calling task, then answers, like a response that lands just after cancellation.
        case httpAfterCancelling(status: Int, body: String)
        case nonHTTP(body: String)
        case failure(any Error & Sendable)
    }

    private struct State {
        var replies: [Reply]
        var requests: [URLRequest] = []
    }

    private let state: Mutex<State>

    init(_ replies: [Reply]) {
        state = Mutex(State(replies: replies))
    }

    convenience init(status: Int, body: String) {
        self.init([.http(status: status, body: body)])
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let reply = state.withLock { state -> Reply? in
            state.requests.append(request)
            return state.replies.isEmpty ? nil : state.replies.removeFirst()
        }
        let url = request.url ?? URL(fileURLWithPath: "/")
        switch reply {
        case .http(let status, let body):
            guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
                throw URLError(.badServerResponse)
            }
            return (Data(body.utf8), response)
        case .httpAfterCancelling(let status, let body):
            withUnsafeCurrentTask { $0?.cancel() }
            guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil) else {
                throw URLError(.badServerResponse)
            }
            return (Data(body.utf8), response)
        case .nonHTTP(let body):
            return (Data(body.utf8), URLResponse(url: url, mimeType: nil, expectedContentLength: body.utf8.count, textEncodingName: nil))
        case .failure(let error):
            throw error
        case nil:
            throw URLError(.resourceUnavailable)
        }
    }
}

/// A manual clock for `TomTomRequestGate`: sleeping advances time instantly and is recorded.
final class FakeClock: Sendable {
    private struct State {
        var now: TimeInterval = 1_000
        var sleeps: [TimeInterval] = []
    }

    private let state = Mutex(State())

    var now: TimeInterval { state.withLock { $0.now } }
    var sleeps: [TimeInterval] { state.withLock { $0.sleeps } }

    func advance(by seconds: TimeInterval) {
        state.withLock { $0.now += seconds }
    }

    /// Records a wait without advancing time, for tests where concurrent sleepers must not move the clock.
    func record(_ seconds: TimeInterval) {
        state.withLock { $0.sleeps.append(seconds) }
    }

    func sleep(_ seconds: TimeInterval) async throws {
        try Task.checkCancellation()
        state.withLock {
            $0.now += seconds
            $0.sleeps.append(seconds)
        }
    }

    func makeGate(spacing: TimeInterval = 0.25, cooldown: TimeInterval = 60) -> TomTomRequestGate {
        TomTomRequestGate(spacing: spacing, cooldown: cooldown, now: { self.now }, sleep: { try await self.sleep($0) })
    }
}

enum Sample {
    /// Demo coordinates from the brief (Sacramento, CA); not anyone's address.
    static let home = GeoCoordinate(latitude: 38.4088, longitude: -121.3716)
    static let campus = GeoCoordinate(latitude: 38.5610, longitude: -121.4237)

    /// A fake key; it only has to look like one. Long enough that descriptions show a suffix.
    static let keyText = "TESTKEYnotReal0123456789abcdWXYZ"
    static let key = TomTomAPIKey(keyText)

    /// 2026-11-04T16:30:00Z.
    static let arrival = Date(timeIntervalSince1970: 1_793_809_800)
    static let now = arrival.addingTimeInterval(-3_600)
}

extension XCTestCase {
    func sampleKey() throws -> TomTomAPIKey {
        try XCTUnwrap(Sample.key)
    }

    func sampleQuery(arriveAt: Date = Sample.arrival) throws -> RouteQuery {
        RouteQuery(origin: try XCTUnwrap(Sample.home), destination: try XCTUnwrap(Sample.campus), arriveAt: arriveAt)
    }

    func assertNoKey(in text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(text.contains(Sample.keyText), "Key leaked", file: file, line: line)
        XCTAssertFalse(text.contains(String(Sample.keyText.prefix(12))), "Key prefix leaked", file: file, line: line)
    }
}
