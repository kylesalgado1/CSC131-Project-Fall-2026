import Foundation
import XCTest
@testable import TomTomKit

final class SearchRequestTests: XCTestCase {
    private let client = TomTomSearchClient(transport: StubTransport([]))

    func testBuildsATypeaheadFuzzySearchURLWithPositionBias() throws {
        let request = try XCTUnwrap(client.urlRequest(for: "  Sac State ", near: Sample.campus, limit: 8, key: try sampleKey()))
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://api.tomtom.com/search/2/search/Sac%20State.json?key=\(Sample.keyText)&typeahead=true&limit=8&lat=38.561&lon=-121.4237"
        )
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.timeoutInterval, 15)
    }

    func testOmitsTheBiasWithoutAPosition() throws {
        let url = try XCTUnwrap(client.urlRequest(for: "library", near: nil, limit: 8, key: try sampleKey())?.url?.absoluteString)
        XCTAssertFalse(url.contains("lat="))
        XCTAssertFalse(url.contains("lon="))
    }

    func testEncodesReservedAndNonASCIICharactersInsideOnePathSegment() throws {
        let text = "Tom's Caf\u{E9} / Bar & Grill #1 100% + \u{6771}\u{4EAC}"
        let url = try XCTUnwrap(client.urlRequest(for: text, near: nil, limit: 8, key: try sampleKey())?.url)
        let expectedSegment = "Tom%27s%20Caf%C3%A9%20%2F%20Bar%20%26%20Grill%20%231%20100%25%20%2B%20%E6%9D%B1%E4%BA%AC"
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.percentEncodedPath, "/search/2/search/\(expectedSegment).json")
        XCTAssertNil(components.fragment)
        XCTAssertEqual(components.queryItems?.map(\.name), ["key", "typeahead", "limit"])
        // Foundation's decoded `pathComponents` would split at %2F; the request line uses the encoded path.
        let encodedSegments = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: false)
        XCTAssertEqual(encodedSegments.count, 5, "the slash in the text must not add a path segment")
    }

    func testClampsTheLimitToTheDocumentedRange() throws {
        let key = try sampleKey()
        XCTAssertTrue(try XCTUnwrap(client.urlRequest(for: "ab", near: nil, limit: 0, key: key)?.url?.absoluteString).contains("&limit=1"))
        XCTAssertTrue(try XCTUnwrap(client.urlRequest(for: "ab", near: nil, limit: 500, key: key)?.url?.absoluteString).contains("&limit=100"))
    }

    func testShortTextBuildsNoRequest() throws {
        let key = try sampleKey()
        for text in ["", " ", "a", "  a  ", "\u{E9}", "\n\t"] {
            XCTAssertNil(client.urlRequest(for: text, near: nil, limit: 8, key: key))
        }
        XCTAssertNotNil(client.urlRequest(for: "a b", near: nil, limit: 8, key: key))
    }
}

final class SearchClientTests: XCTestCase {
    private func run(_ reply: StubTransport.Reply, text: String = "pizza", key: TomTomAPIKey?? = .none)
        async throws -> (Result<[PlaceSuggestion], TomTomFailure>, StubTransport) {
        let transport = StubTransport([reply])
        let client = TomTomSearchClient(transport: transport)
        let usedKey: TomTomAPIKey? = try key ?? sampleKey()
        let result = await client.suggestions(for: text, near: Sample.campus, key: usedKey)
        if let failure = result.failure {
            assertNoKey(in: String(reflecting: failure))
        }
        return (result, transport)
    }

    func testParsesTheDocumentedShapeAndSkipsUnusableResults() async throws {
        let (result, transport) = try await run(.http(status: 200, body: Fixtures.searchSuccess))
        let suggestions = try result.get()
        XCTAssertEqual(suggestions, [
            PlaceSuggestion(
                id: "g6JpZK84NDAwNjEwMDE4NjUxNDKhY6NVU0GhdqdVbmlmaWVk",
                name: "Upper Crust Pizza & Pasta",
                address: "2501 Soquel Dr, Santa Cruz, CA 95065",
                coordinate: try XCTUnwrap(GeoCoordinate(latitude: 36.98844, longitude: -121.97483))
            ),
            PlaceSuggestion(
                id: "synthetic-geography-1",
                name: "Sacramento, CA",
                address: nil,
                coordinate: try XCTUnwrap(Sample.campus)
            )
        ])
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testRespectsTheLimitEvenIfTheServerSendsMore() async throws {
        let transport = StubTransport(status: 200, body: Fixtures.searchSuccess)
        let client = TomTomSearchClient(transport: transport)
        let suggestions = try await client.suggestions(for: "pizza", near: nil, limit: 1, key: try sampleKey()).get()
        XCTAssertEqual(suggestions.map(\.name), ["Upper Crust Pizza & Pasta"])
    }

    func testEmptyResultListIsSuccess() async throws {
        let body = "{\"summary\":{\"query\":\"zzzz\",\"numResults\":0},\"results\":[]}"
        let (result, _) = try await run(.http(status: 200, body: body))
        XCTAssertEqual(try result.get(), [])
    }

    func testShortTextSucceedsEmptyWithoutARequestEvenWithoutAKey() async throws {
        let (result, transport) = try await run(.http(status: 200, body: Fixtures.searchSuccess), text: " a ", key: .some(nil))
        XCTAssertEqual(try result.get(), [])
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testMissingKeySendsNothing() async throws {
        let (result, transport) = try await run(.http(status: 200, body: Fixtures.searchSuccess), key: .some(nil))
        XCTAssertEqual(result.failure, .missingAPIKey)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testFailureMapping() async throws {
        let cases: [(StubTransport.Reply, TomTomFailure)] = [
            (.http(status: 400, body: Fixtures.searchBadRequest), .invalidRequest(code: "BadRequest")),
            (.http(status: 401, body: Fixtures.unauthorized), .invalidAPIKey),
            (.http(status: 403, body: ""), .invalidAPIKey),
            (.http(status: 429, body: ""), .rateLimited),
            (.http(status: 503, body: ""), .serviceUnavailable(status: 503)),
            (.http(status: 200, body: "<html></html>"), .unexpectedResponse),
            (.http(status: 200, body: "{\"summary\":{}}"), .unexpectedResponse),
            (.failure(URLError(.notConnectedToInternet)), .offline),
            (.failure(URLError(.timedOut)), .timedOut),
            (.failure(URLError(.cancelled)), .cancelled)
        ]
        for (reply, expected) in cases {
            let (result, _) = try await run(reply)
            XCTAssertEqual(result.failure, expected)
        }
    }
}
