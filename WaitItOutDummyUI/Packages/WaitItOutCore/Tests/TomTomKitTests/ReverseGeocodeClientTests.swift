import Foundation
import XCTest
@testable import TomTomKit

extension Fixtures {
    /// The Reverse Geocode shape as the design brief records it from TomTom's Search API v2 reference
    /// (entityType=Municipality): `summary.numResults`, `addresses[].address` with `municipality`,
    /// `countrySubdivision`, `countryCode`, `boundingBox` ("lat,lon" strings), and `position` as a
    /// "lat,lon" string. No real request was made and every value is synthetic.
    static let municipalityFound = """
    {
      "summary": { "queryTime": 12, "numResults": 1 },
      "addresses": [
        {
          "address": {
            "municipality": "Davis",
            "countrySubdivision": "CA",
            "countrySubdivisionName": "California",
            "countryCode": "US",
            "freeformAddress": "Davis, CA",
            "boundingBox": { "northEast": "38.5900,-121.6900", "southWest": "38.5100,-121.8000" }
          },
          "position": "38.5449,-121.7405",
          "entityType": "Municipality"
        }
      ]
    }
    """

    static let municipalityNone = #"{"summary":{"queryTime":3,"numResults":0},"addresses":[]}"#
}

final class ReverseGeocodeRequestTests: XCTestCase {
    private let client = TomTomReverseGeocodeClient(transport: StubTransport([]))

    func testBuildsAMunicipalityReverseGeocodeURL() throws {
        let point = try XCTUnwrap(GeoCoordinate(latitude: 38.4088, longitude: -121.3716))
        let request = try XCTUnwrap(client.urlRequest(at: point, radiusMeters: 4_000, key: try sampleKey()))
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://api.tomtom.com/search/2/reverseGeocode/38.4088,-121.3716.json?key=\(Sample.keyText)"
                + "&entityType=Municipality&radius=4000&language=en-US"
        )
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.timeoutInterval, 15)
    }

    func testRadiusMustBePositiveAndIsCapped() throws {
        let key = try sampleKey()
        let point = try XCTUnwrap(Sample.home)
        XCTAssertNil(client.urlRequest(at: point, radiusMeters: 0, key: key))
        XCTAssertNil(client.urlRequest(at: point, radiusMeters: -5, key: key))
        let capped = try XCTUnwrap(client.urlRequest(at: point, radiusMeters: 9_000_000, key: key)?.url?.absoluteString)
        XCTAssertTrue(capped.contains("&radius=\(TomTomReverseGeocodeClient.maximumRadiusMeters)&"))
    }

    func testSouthernAndWesternCoordinatesKeepTheirSign() throws {
        let point = try XCTUnwrap(GeoCoordinate(latitude: -33.8688, longitude: 151.2093))
        let url = try XCTUnwrap(client.urlRequest(at: point, radiusMeters: 4_000, key: try sampleKey())?.url?.absoluteString)
        XCTAssertTrue(url.contains("/search/2/reverseGeocode/-33.8688,151.2093.json?"))
    }

    func testABaseURLWithAPathPrefixIsKept() throws {
        let proxy = TomTomReverseGeocodeClient(transport: StubTransport([]), baseURL: URL(string: "https://proxy.example/tomtom/"))
        let url = try XCTUnwrap(proxy.urlRequest(at: try XCTUnwrap(Sample.home), radiusMeters: 4_000, key: try sampleKey())?.url?.absoluteString)
        XCTAssertTrue(url.hasPrefix("https://proxy.example/tomtom/search/2/reverseGeocode/38.4088,-121.3716.json?key="))
    }
}

final class ReverseGeocodeParsingTests: XCTestCase {
    private func parse(_ body: String) -> Result<Municipality?, TomTomFailure> {
        Municipality.parse(Data(body.utf8))
    }

    func testParsesTheDocumentedShape() throws {
        let municipality = try XCTUnwrap(try parse(Fixtures.municipalityFound).get())
        XCTAssertEqual(municipality.name, "Davis")
        XCTAssertEqual(municipality.state, "CA")
        XCTAssertEqual(municipality.countryCode, "US")
        XCTAssertEqual(municipality.position, GeoCoordinate(latitude: 38.5449, longitude: -121.7405))
        XCTAssertEqual(municipality.displayName, "Davis, CA")
        XCTAssertEqual(municipality.identity, "davis|ca|us")
    }

    func testNoResultsIsASuccessWithNoCity() throws {
        XCTAssertNil(try parse(Fixtures.municipalityNone).get())
        XCTAssertNil(try parse(#"{"summary":{"numResults":0},"addresses":[]}"#).get())
        XCTAssertNil(try parse(#"{"summary":{"numResults":0}}"#).get(), "No list at all, but TomTom said zero")
        XCTAssertNil(try parse(#"{"addresses":[]}"#).get())
    }

    func testAMissingStateIsAllowed() throws {
        let body = #"{"summary":{"numResults":1},"addresses":[{"address":{"municipality":"Villa","countryCode":"IT"},"position":"45.4,9.1"}]}"#
        let municipality = try XCTUnwrap(try parse(body).get())
        XCTAssertEqual(municipality.name, "Villa")
        XCTAssertNil(municipality.state)
        XCTAssertEqual(municipality.displayName, "Villa")
        XCTAssertEqual(municipality.identity, "villa||it")
    }

    func testABadPositionDropsTheCoordinateNotTheCity() throws {
        let positions = ["", "38.5", "a,b", "91,0", "0,181", "nan,nan", "inf,0", "38.5,-121.7,5", "38.5;-121.7", ",", "-91.0,0"]
        for position in positions {
            let body = #"{"addresses":[{"address":{"municipality":"Davis","countrySubdivision":"CA"},"position":"\#(position)"}]}"#
            let municipality = try XCTUnwrap(try parse(body).get(), position)
            XCTAssertEqual(municipality.name, "Davis")
            XCTAssertNil(municipality.position, "\(position) is not a usable coordinate")
        }
        let spaced = #"{"addresses":[{"address":{"municipality":"Davis"},"position":" 38.5449 , -121.7405 "}]}"#
        XCTAssertEqual(try parse(spaced).get()?.position, GeoCoordinate(latitude: 38.5449, longitude: -121.7405))
        let missing = #"{"addresses":[{"address":{"municipality":"Davis"}}]}"#
        XCTAssertNil(try parse(missing).get()?.position)
        let wrongType = #"{"addresses":[{"address":{"municipality":"Davis"},"position":{"lat":38.5,"lon":-121.7}}]}"#
        XCTAssertNil(try parse(wrongType).get()?.position)
        XCTAssertEqual(try parse(wrongType).get()?.name, "Davis")
    }

    func testOnlyAUsableNameCounts() throws {
        for name in [#""""#, #""   ""#, "null", "7", "[]"] {
            let body = #"{"summary":{"numResults":1},"addresses":[{"address":{"municipality":\#(name)},"position":"38.5,-121.7"}]}"#
            XCTAssertNil(try parse(body).get(), "A result with no usable name is no city (\(name))")
        }
        let street = #"{"addresses":[{"address":{"streetName":"Elm St","freeformAddress":"Elm St"},"position":"38.5,-121.7"}]}"#
        XCTAssertNil(try parse(street).get())
        let padded = #"{"addresses":[{"address":{"municipality":"  Davis  ","countrySubdivision":" CA "}}]}"#
        XCTAssertEqual(try parse(padded).get()?.displayName, "Davis, CA")
        let long = String(repeating: "x", count: 500)
        let huge = #"{"addresses":[{"address":{"municipality":"\#(long)"}}]}"#
        XCTAssertEqual(try parse(huge).get()?.name.count, Municipality.maximumTextLength)
    }

    func testTheFirstUsableResultWinsAndAMalformedOneIsSkipped() throws {
        let body = """
        {"addresses":[
          "not an object",
          {"address":{"municipality":""}},
          {"address":{"municipality":"Dixon","countrySubdivision":"CA","countryCode":"US"},"position":"38.4455,-121.8233"},
          {"address":{"municipality":"Vacaville","countrySubdivision":"CA","countryCode":"US"},"position":"38.35,-121.98"}
        ]}
        """
        XCTAssertEqual(try parse(body).get()?.name, "Dixon")
    }

    func testUnreadableBodiesAreUnexpectedResponses() {
        let bodies = ["", "<html></html>", "[]", "{}", #"{"summary":{}}"#, #"{"summary":{"numResults":1}}"#, #"{"addresses":"none"}"#, "null", "42"]
        for body in bodies {
            XCTAssertEqual(parse(body).failure, .unexpectedResponse, body)
        }
    }

    func testIdentityIgnoresCaseAndSpacingAroundTheFields() {
        let first = Municipality(name: "Davis", state: "CA", countryCode: "US", position: nil)
        let second = Municipality(name: "DAVIS", state: "ca", countryCode: "us", position: Sample.home)
        XCTAssertEqual(first.identity, second.identity)
        let otherState = Municipality(name: "Davis", state: "OK", countryCode: "US", position: nil)
        XCTAssertNotEqual(first.identity, otherState.identity)
    }
}

final class ReverseGeocodeClientTests: XCTestCase {
    private func run(_ reply: StubTransport.Reply, key: TomTomAPIKey?? = .none)
        async throws -> (Result<Municipality?, TomTomFailure>, StubTransport) {
        let transport = StubTransport([reply])
        let client = TomTomReverseGeocodeClient(transport: transport)
        let usedKey: TomTomAPIKey? = try key ?? sampleKey()
        let result = await client.municipality(at: try XCTUnwrap(Sample.home), key: usedKey)
        if let failure = result.failure {
            assertNoKey(in: String(reflecting: failure))
        }
        return (result, transport)
    }

    func testReturnsTheMunicipalityAndSendsOneRequest() async throws {
        let (result, transport) = try await run(.http(status: 200, body: Fixtures.municipalityFound))
        XCTAssertEqual(try result.get()?.displayName, "Davis, CA")
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests.first?.url?.path, "/search/2/reverseGeocode/38.4088,-121.3716.json")
        let query = transport.requests.first?.url?.query ?? ""
        XCTAssertTrue(query.contains("entityType=Municipality"))
        XCTAssertTrue(query.contains("radius=4000"))
    }

    func testNothingFoundIsNotAnError() async throws {
        let (result, _) = try await run(.http(status: 200, body: Fixtures.municipalityNone))
        XCTAssertNil(try result.get())
    }

    func testMissingKeySendsNothing() async throws {
        let (result, transport) = try await run(.http(status: 200, body: Fixtures.municipalityFound), key: .some(nil))
        XCTAssertEqual(result.failure, .missingAPIKey)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testAnUnusableRadiusSendsNothing() async throws {
        let transport = StubTransport([.http(status: 200, body: Fixtures.municipalityFound)])
        let client = TomTomReverseGeocodeClient(transport: transport)
        let result = await client.municipality(at: try XCTUnwrap(Sample.home), radiusMeters: 0, key: try sampleKey())
        XCTAssertEqual(result.failure, .invalidRequest(code: nil))
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testFailureMappingMatchesTheOtherSearchCalls() async throws {
        let cases: [(StubTransport.Reply, TomTomFailure)] = [
            (.http(status: 400, body: Fixtures.searchBadRequest), .invalidRequest(code: "BadRequest")),
            (.http(status: 401, body: Fixtures.unauthorized), .invalidAPIKey),
            (.http(status: 403, body: ""), .invalidAPIKey),
            (.http(status: 429, body: ""), .rateLimited),
            (.http(status: 503, body: ""), .serviceUnavailable(status: 503)),
            (.http(status: 200, body: "<html></html>"), .unexpectedResponse),
            (.http(status: 200, body: "{}"), .unexpectedResponse),
            (.failure(URLError(.notConnectedToInternet)), .offline),
            (.failure(URLError(.timedOut)), .timedOut),
            (.failure(URLError(.cancelled)), .cancelled)
        ]
        for (reply, expected) in cases {
            let (result, _) = try await run(reply)
            XCTAssertEqual(result.failure, expected)
        }
    }

    func testNoFailureTextCarriesTheKeyEvenWhenTheBodyEchoesIt() async throws {
        let echoing = #"{"detailedError":{"code":"Forbidden","message":"key=\#(Sample.keyText) is not valid"}}"#
        let (result, _) = try await run(.http(status: 400, body: echoing))
        let text = String(reflecting: try XCTUnwrap(result.failure))
        assertNoKey(in: text)
        XCTAssertEqual(
            TomTomRedaction.redact("https://api.tomtom.com/search/2/reverseGeocode/1,2.json?key=\(Sample.keyText)&radius=4000"),
            "https://api.tomtom.com/search/2/reverseGeocode/1,2.json?key=REDACTED&radius=4000"
        )
    }

    func testSharesTheGateWithTheOtherClients() async throws {
        let clock = FakeClock()
        let gate = clock.makeGate()
        let transport = StubTransport([
            .http(status: 200, body: Fixtures.municipalityFound),
            .http(status: 429, body: ""),
            .http(status: 200, body: Fixtures.searchSuccess)
        ])
        let geocode = TomTomReverseGeocodeClient(transport: transport, gate: gate)
        let search = TomTomSearchClient(transport: transport, gate: gate)
        let key = try sampleKey()
        let point = try XCTUnwrap(Sample.home)
        _ = try await geocode.municipality(at: point, key: key).get()
        let limited = await geocode.municipality(at: point, key: key)
        XCTAssertEqual(limited.failure, .rateLimited)
        XCTAssertEqual(clock.sleeps, [0.25], "The second request waits for its slot")
        let blocked = await search.suggestions(for: "pizza", near: nil, key: key)
        XCTAssertEqual(blocked.failure, .rateLimited, "A reverse-geocode 429 pauses search too")
        let again = await geocode.municipality(at: point, key: key)
        XCTAssertEqual(again.failure, .rateLimited)
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testCancellationDuringTheGateWaitSendsNothing() async throws {
        let transport = StubTransport([.http(status: 200, body: Fixtures.municipalityFound)])
        let gate = TomTomRequestGate(spacing: 10, now: { 0 }, sleep: { _ in throw CancellationError() })
        _ = await gate.admit()
        let client = TomTomReverseGeocodeClient(transport: transport, gate: gate)
        let result = await client.municipality(at: try XCTUnwrap(Sample.home), key: try sampleKey())
        XCTAssertEqual(result.failure, .cancelled)
        XCTAssertTrue(transport.requests.isEmpty)
    }
}
