import Foundation
import XCTest
@testable import TomTomKit

final class GeoCoordinateTests: XCTestCase {
    func testAcceptsRangeLimitsAndRejectsEverythingElse() {
        XCTAssertNotNil(GeoCoordinate(latitude: 90, longitude: -180))
        XCTAssertNotNil(GeoCoordinate(latitude: -90, longitude: 180))
        XCTAssertNil(GeoCoordinate(latitude: 90.000001, longitude: 0))
        XCTAssertNil(GeoCoordinate(latitude: 0, longitude: -180.000001))
        XCTAssertNil(GeoCoordinate(latitude: .nan, longitude: 0))
        XCTAssertNil(GeoCoordinate(latitude: 0, longitude: .infinity))
        XCTAssertNil(GeoCoordinate(latitude: -.infinity, longitude: 0))
    }

    func testDecodingRejectsInvalidValuesInsteadOfConstructingThem() throws {
        let decoder = JSONDecoder()
        XCTAssertThrowsError(try decoder.decode(GeoCoordinate.self, from: Data(#"{"latitude":95,"longitude":0}"#.utf8)))
        XCTAssertThrowsError(try decoder.decode(GeoCoordinate.self, from: Data(#"{"latitude":0,"longitude":-200}"#.utf8)))
        XCTAssertThrowsError(try decoder.decode(GeoCoordinate.self, from: Data(#"{"latitude":0}"#.utf8)))
        let coordinate = try XCTUnwrap(Sample.campus)
        let roundTrip = try decoder.decode(GeoCoordinate.self, from: JSONEncoder().encode(coordinate))
        XCTAssertEqual(roundTrip, coordinate)
    }
}

final class TomTomAPIKeyTests: XCTestCase {
    func testTrimsAndAcceptsURLSafeKeys() throws {
        let key = try XCTUnwrap(TomTomAPIKey("  \(Sample.keyText)\n"))
        XCTAssertEqual(key.rawValue, Sample.keyText)
        XCTAssertNotNil(TomTomAPIKey("abc-DEF_123.x~y"))
    }

    func testRejectsEmptyWhitespaceControlAndURLUnsafeCharacters() {
        let rejected = ["", "   ", "\n\t", "abc def", "abc\u{0}def", "abc\u{7F}", "a&b", "a=b", "a/b", "a?b", "a#b",
                        "a%b", "a+b", "a:b", "a\"b", "caf\u{E9}", "\u{6771}\u{4EAC}"]
        for raw in rejected {
            XCTAssertNil(TomTomAPIKey(raw), "accepted \(raw.unicodeScalars.map { $0.value })")
        }
    }

    func testEveryTextualFormIsRedacted() throws {
        let key = try sampleKey()
        XCTAssertEqual(key.description, "TomTom API key ending WXYZ")
        var dumped = ""
        dump(key, to: &dumped)
        for text in [key.description, key.debugDescription, "\(key)", String(describing: key), String(reflecting: key), dumped,
                     String(describing: RouteQueryHolder(key: key)), String(reflecting: RouteQueryHolder(key: key))] {
            assertNoKey(in: text)
        }
    }

    func testShortKeysRevealNoCharacters() throws {
        let key = try XCTUnwrap(TomTomAPIKey("abc123"))
        XCTAssertEqual(key.description, "TomTom API key (redacted)")
        XCTAssertFalse(key.debugDescription.contains("123"))
    }

    /// A value that holds a key, the way an app's dependency container might.
    private struct RouteQueryHolder {
        let key: TomTomAPIKey
    }
}

final class TomTomRedactionTests: XCTestCase {
    func testRedactsKeyParametersAnywhereButLeavesOtherNamesAlone() {
        XCTAssertEqual(
            TomTomRedaction.redact("https://api.tomtom.com/x/json?key=abc123&traffic=true"),
            "https://api.tomtom.com/x/json?key=REDACTED&traffic=true"
        )
        XCTAssertEqual(TomTomRedaction.redact("GET /x?traffic=true&KEY=abc%2B1#frag"), "GET /x?traffic=true&KEY=REDACTED#frag")
        XCTAssertEqual(TomTomRedaction.redact("key=abc and key=def"), "key=REDACTED and key=REDACTED")
        XCTAssertEqual(TomTomRedaction.redact("?monkey=banana&key="), "?monkey=banana&key=REDACTED")
        XCTAssertEqual(TomTomRedaction.redact("no keys here"), "no keys here")
    }

    func testRedactsTheKeyFromABuiltRequestURL() throws {
        let client = TomTomRoutingClient(transport: StubTransport([]))
        let url = try XCTUnwrap(client.urlRequest(for: try sampleQuery(), key: try sampleKey())?.url)
        XCTAssertTrue(url.absoluteString.contains(Sample.keyText))
        let redacted = TomTomRedaction.redact(url.absoluteString)
        assertNoKey(in: redacted)
        XCTAssertTrue(redacted.contains("?key=REDACTED&travelMode=car"))
    }
}
