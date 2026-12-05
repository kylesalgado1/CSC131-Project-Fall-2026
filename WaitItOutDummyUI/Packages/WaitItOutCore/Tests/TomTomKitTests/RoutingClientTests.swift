import Foundation
import XCTest
@testable import TomTomKit

final class RoutingRequestTests: XCTestCase {
    func testBuildsTheDocumentedCalculateRouteURL() throws {
        let client = TomTomRoutingClient(transport: StubTransport([]))
        let request = try XCTUnwrap(client.urlRequest(for: try sampleQuery(), key: try sampleKey()))
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://api.tomtom.com/routing/1/calculateRoute/38.4088,-121.3716:38.561,-121.4237/json"
                + "?key=\(Sample.keyText)&travelMode=car&routeType=fastest&traffic=true"
                + "&arriveAt=2026-11-04T16:30:00%2B00:00&computeTravelTimeFor=all&routeRepresentation=polyline"
        )
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.timeoutInterval, 15)
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
    }

    func testOffsetPlusIsPercentEncodedSoItCannotBecomeASpace() throws {
        let client = TomTomRoutingClient(transport: StubTransport([]))
        let url = try XCTUnwrap(client.urlRequest(for: try sampleQuery(), key: try sampleKey())?.url)
        let query = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery)
        XCTAssertFalse(query.contains("+"))
        XCTAssertTrue(query.contains("arriveAt=2026-11-04T16:30:00%2B00:00"))
        let decoded = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "arriveAt" }?.value
        XCTAssertEqual(decoded, "2026-11-04T16:30:00+00:00")
    }

    func testArrivalIsWrittenInUTCWithWholeSecondsWhateverTheDeviceZone() throws {
        let client = TomTomRoutingClient(transport: StubTransport([]))
        let query = try sampleQuery(arriveAt: Sample.arrival.addingTimeInterval(59.9))
        let url = try XCTUnwrap(client.urlRequest(for: query, key: try sampleKey())?.url?.absoluteString)
        XCTAssertTrue(url.contains("arriveAt=2026-11-04T16:30:59%2B00:00"))
    }

    func testFormatsCoordinatesWithoutExponentsOrNegativeZero() throws {
        let client = TomTomRoutingClient(transport: StubTransport([]))
        let tiny = try XCTUnwrap(GeoCoordinate(latitude: -0.0000001, longitude: 0.00001))
        let corner = try XCTUnwrap(GeoCoordinate(latitude: -90, longitude: 180))
        let query = RouteQuery(origin: tiny, destination: corner, arriveAt: Sample.arrival)
        let url = try XCTUnwrap(client.urlRequest(for: query, key: try sampleKey())?.url?.absoluteString)
        XCTAssertTrue(url.contains("/calculateRoute/0,0.00001:-90,180/json?"), url.replacingOccurrences(of: Sample.keyText, with: "K"))
    }

    func testCustomBaseURLKeepsItsPathPrefix() throws {
        let base = try XCTUnwrap(URL(string: "https://proxy.example.test/tomtom/"))
        let client = TomTomRoutingClient(transport: StubTransport([]), baseURL: base)
        let url = try XCTUnwrap(client.urlRequest(for: try sampleQuery(), key: try sampleKey())?.url?.absoluteString)
        XCTAssertTrue(url.hasPrefix("https://proxy.example.test/tomtom/routing/1/calculateRoute/38.4088,-121.3716:38.561,-121.4237/json?key="))
    }

    func testBaseURLWithoutHostBuildsNoRequestAndSendsNothing() async throws {
        let transport = StubTransport([])
        let client = TomTomRoutingClient(transport: transport, baseURL: try XCTUnwrap(URL(string: "relative/path")))
        XCTAssertNil(client.urlRequest(for: try sampleQuery(), key: try sampleKey()))
        let result = await client.estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now)
        XCTAssertEqual(result.failure, .invalidRequest(code: nil))
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testNonFiniteArrivalBuildsNoRequest() throws {
        let client = TomTomRoutingClient(transport: StubTransport([]))
        let query = try sampleQuery(arriveAt: Date(timeIntervalSinceReferenceDate: .infinity))
        XCTAssertNil(client.urlRequest(for: query, key: try sampleKey()))
    }

    /// The trip back from an activity leaves at a chosen time, so it sends `departAt` in the
    /// arrival's place and never both (TomTom refuses the pair).
    func testLeaveAtTripSendsDepartAtInsteadOfArriveAt() throws {
        let client = TomTomRoutingClient(transport: StubTransport([]))
        let query = RouteQuery(origin: try XCTUnwrap(Sample.campus), destination: try XCTUnwrap(Sample.home), timing: .departAt(Sample.arrival))
        let request = try XCTUnwrap(client.urlRequest(for: query, key: try sampleKey()))
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://api.tomtom.com/routing/1/calculateRoute/38.561,-121.4237:38.4088,-121.3716/json"
                + "?key=\(Sample.keyText)&travelMode=car&routeType=fastest&traffic=true"
                + "&departAt=2026-11-04T16:30:00%2B00:00&computeTravelTimeFor=all&routeRepresentation=polyline"
        )
    }

    /// TomTom documents `now` as the default departure, so "leave now" sends no time at all.
    func testLeaveNowSendsNoTimeSoTomTomUsesItsDefaultOfNow() throws {
        let client = TomTomRoutingClient(transport: StubTransport([]))
        let query = RouteQuery(origin: try XCTUnwrap(Sample.campus), destination: try XCTUnwrap(Sample.home), timing: .departNow)
        let request = try XCTUnwrap(client.urlRequest(for: query, key: try sampleKey()))
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://api.tomtom.com/routing/1/calculateRoute/38.561,-121.4237:38.4088,-121.3716/json"
                + "?key=\(Sample.keyText)&travelMode=car&routeType=fastest&traffic=true"
                + "&computeTravelTimeFor=all&routeRepresentation=polyline"
        )
    }

    func testNonFiniteDepartureBuildsNoRequest() throws {
        let client = TomTomRoutingClient(transport: StubTransport([]))
        let query = RouteQuery(origin: try XCTUnwrap(Sample.campus), destination: try XCTUnwrap(Sample.home), timing: .departAt(Date(timeIntervalSinceReferenceDate: .infinity)))
        XCTAssertNil(client.urlRequest(for: query, key: try sampleKey()))
    }
}

final class RoutingResponseTests: XCTestCase {
    func testParsesTheDocumentedSuccessShape() async throws {
        let transport = StubTransport(status: 200, body: Fixtures.routeSuccess)
        let client = TomTomRoutingClient(transport: transport)
        let estimate = try await client.estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now).get()
        XCTAssertEqual(estimate.travelTime, 161)
        XCTAssertEqual(estimate.trafficDelay, 15)
        XCTAssertEqual(estimate.lengthInMeters, 1147)
        XCTAssertEqual(estimate.noTrafficTravelTime, 120)
        XCTAssertEqual(estimate.historicTrafficTravelTime, 157)
        XCTAssertEqual(estimate.liveTrafficIncidentsTravelTime, 161)
        // 2015-04-02T15:01:57+02:00 and 2015-04-02T15:04:38+02:00.
        XCTAssertEqual(estimate.departureTime, Date(timeIntervalSince1970: 1_427_979_717))
        XCTAssertEqual(estimate.arrivalTime, Date(timeIntervalSince1970: 1_427_979_878))
        XCTAssertEqual(estimate.path, [
            try XCTUnwrap(GeoCoordinate(latitude: 52.50931, longitude: 13.42937)),
            try XCTUnwrap(GeoCoordinate(latitude: 52.50904, longitude: 13.42912))
        ])
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testOptionalFieldsDefaultWhenAbsent() async throws {
        let body = Fixtures.route(summary: "\"lengthInMeters\": 21000, \"travelTimeInSeconds\": 1500")
        let client = TomTomRoutingClient(transport: StubTransport(status: 200, body: body))
        let estimate = try await client.estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now).get()
        XCTAssertEqual(estimate.travelTime, 1500)
        XCTAssertEqual(estimate.trafficDelay, 0)
        XCTAssertNil(estimate.departureTime)
        XCTAssertNil(estimate.noTrafficTravelTime)
        XCTAssertNil(estimate.historicTrafficTravelTime)
        XCTAssertNil(estimate.liveTrafficIncidentsTravelTime)
        XCTAssertEqual(estimate.path, [])
    }

    func testInvalidComparisonTimesBecomeNilButTheEstimateSurvives() async throws {
        let body = Fixtures.route(summary: """
        "lengthInMeters": 21000, "travelTimeInSeconds": 1500, "noTrafficTravelTimeInSeconds": -3,
        "historicTrafficTravelTimeInSeconds": 0, "liveTrafficIncidentsTravelTimeInSeconds": 90000
        """)
        let client = TomTomRoutingClient(transport: StubTransport(status: 200, body: body))
        let estimate = try await client.estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now).get()
        XCTAssertNil(estimate.noTrafficTravelTime)
        XCTAssertNil(estimate.historicTrafficTravelTime)
        XCTAssertNil(estimate.liveTrafficIncidentsTravelTime)
    }

    func testDownsamplesLongPathsToFourHundredKeepingBothEnds() async throws {
        for (count, expected) in [(2, 2), (400, 400), (401, 400), (5_000, 400)] {
            let client = TomTomRoutingClient(transport: StubTransport(status: 200, body: Fixtures.routeWithPoints(count)))
            let path = try await client.estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now).get().path
            XCTAssertEqual(path.count, expected, "count \(count)")
            XCTAssertEqual(path.first?.latitude ?? 0, 38.4088, accuracy: 1e-9)
            XCTAssertEqual(path.last?.latitude ?? 0, 38.561, accuracy: 1e-9)
            XCTAssertEqual(path.map(\.latitude), path.map(\.latitude).sorted(), "order must be preserved")
        }
    }

    func testDownsampleIndicesAreEvenAndDistinct() throws {
        let points = try (0..<1_000).map { try XCTUnwrap(GeoCoordinate(latitude: Double($0) / 100, longitude: 0)) }
        let sampled = RouteEstimate.downsample(points, limit: 400)
        XCTAssertEqual(sampled.count, 400)
        XCTAssertEqual(Set(sampled).count, 400)
        XCTAssertEqual(sampled.first, points.first)
        XCTAssertEqual(sampled.last, points.last)
    }

    func testCodableRoundTripAndDecodingValidation() async throws {
        let client = TomTomRoutingClient(transport: StubTransport(status: 200, body: Fixtures.routeSuccess))
        let estimate = try await client.estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now).get()
        let data = try JSONEncoder().encode(estimate)
        XCTAssertEqual(try JSONDecoder().decode(RouteEstimate.self, from: data), estimate)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["travelTime"] = -1
        let tampered = try JSONSerialization.data(withJSONObject: object)
        XCTAssertThrowsError(try JSONDecoder().decode(RouteEstimate.self, from: tampered))
    }
}

final class RoutingFailureTests: XCTestCase {
    private func estimate(
        replies: [StubTransport.Reply],
        key: TomTomAPIKey?? = .none,
        arriveAt: Date = Sample.arrival,
        now: Date = Sample.now
    ) async throws -> (TomTomFailure?, StubTransport) {
        let transport = StubTransport(replies)
        let client = TomTomRoutingClient(transport: transport)
        let usedKey: TomTomAPIKey? = try key ?? sampleKey()
        let result = await client.estimate(try sampleQuery(arriveAt: arriveAt), key: usedKey, now: now)
        if let failure = result.failure {
            assertNoKey(in: String(describing: failure))
            assertNoKey(in: String(reflecting: failure))
        }
        return (result.failure, transport)
    }

    private func failure(status: Int, body: String = "") async throws -> TomTomFailure? {
        try await estimate(replies: [.http(status: status, body: body)]).0
    }

    func testMissingKeySendsNothing() async throws {
        let (failure, transport) = try await estimate(replies: [], key: .some(nil))
        XCTAssertEqual(failure, .missingAPIKey)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testArrivalThatIsNotInTheFutureSendsNothing() async throws {
        for arriveAt in [Sample.now, Sample.now.addingTimeInterval(-60)] {
            let (failure, transport) = try await estimate(replies: [.http(status: 200, body: Fixtures.routeSuccess)], arriveAt: arriveAt)
            XCTAssertEqual(failure, .arrivalNotInFuture)
            XCTAssertTrue(transport.requests.isEmpty)
        }
    }

    func testDepartureThatIsNotInTheFutureSendsNothing() async throws {
        for departAt in [Sample.now, Sample.now.addingTimeInterval(-60)] {
            let transport = StubTransport([.http(status: 200, body: Fixtures.routeSuccess)])
            let client = TomTomRoutingClient(transport: transport)
            let query = RouteQuery(origin: try XCTUnwrap(Sample.campus), destination: try XCTUnwrap(Sample.home), timing: .departAt(departAt))
            let result = await client.estimate(query, key: try sampleKey(), now: Sample.now)
            XCTAssertEqual(result.failure, .departureNotInFuture)
            XCTAssertTrue(transport.requests.isEmpty)
        }
    }

    func testLeaveNowIsSentWhateverTheClockSays() async throws {
        let transport = StubTransport(status: 200, body: Fixtures.routeSuccess)
        let client = TomTomRoutingClient(transport: transport)
        let query = RouteQuery(origin: try XCTUnwrap(Sample.campus), destination: try XCTUnwrap(Sample.home), timing: .departNow)
        let estimate = try await client.estimate(query, key: try sampleKey(), now: Sample.arrival.addingTimeInterval(86_400)).get()
        XCTAssertEqual(estimate.travelTime, 161)
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testKeyRejectionsMapToInvalidAPIKey() async throws {
        let unauthorized = try await failure(status: 401, body: Fixtures.unauthorized)
        XCTAssertEqual(unauthorized, .invalidAPIKey)
        let forbidden = try await failure(status: 403)
        XCTAssertEqual(forbidden, .invalidAPIKey)
    }

    func testTooManyRequestsMapsToRateLimited() async throws {
        let limited = try await failure(status: 429)
        XCTAssertEqual(limited, .rateLimited)
    }

    func testBadRequestDetailedCodes() async throws {
        let noRoute = try await failure(status: 400, body: Fixtures.noRouteFound)
        XCTAssertEqual(noRoute, .noRouteFound)
        let mapMatching = try await failure(status: 400, body: Fixtures.mapMatchingFailure)
        XCTAssertEqual(mapMatching, .invalidLocation)
        let badInput = try await failure(status: 400, body: Fixtures.badInput)
        XCTAssertEqual(badInput, .invalidRequest(code: "BAD_INPUT"))
        let compute = try await failure(status: 400, body: Fixtures.computeTimeLimitExceeded)
        XCTAssertEqual(compute, .timedOut)
        let other = try await failure(status: 400, body: Fixtures.routingError(code: "CANNOT_RESTORE_BASEROUTE", message: "x"))
        XCTAssertEqual(other, .invalidRequest(code: "CANNOT_RESTORE_BASEROUTE"))
    }

    func testEngineCodeInsideTheMessageWins() async throws {
        let body = Fixtures.routingError(code: "400", message: "Engine error while executing route request: NO_ROUTE_FOUND")
        let found = try await failure(status: 400, body: body)
        XCTAssertEqual(found, .noRouteFound)
    }

    func testBadRequestWithoutAUsableBody() async throws {
        let empty = try await failure(status: 400)
        XCTAssertEqual(empty, .invalidRequest(code: nil))
        let html = try await failure(status: 404, body: "<html>Not Found</html>")
        XCTAssertEqual(html, .invalidRequest(code: nil))
        let serviceNotFound = try await failure(status: 596)
        XCTAssertEqual(serviceNotFound, .invalidRequest(code: nil))
        let requestTimeout = try await failure(status: 408)
        XCTAssertEqual(requestTimeout, .timedOut)
    }

    func testAnEchoedKeyNeverReachesTheFailureCode() async throws {
        let body = Fixtures.routingError(code: "BAD_\(Sample.keyText)", message: "no engine code")
        let echoed = try await failure(status: 400, body: body)
        XCTAssertEqual(echoed, .invalidRequest(code: nil))
        let freeText = try await failure(status: 400, body: Fixtures.routingError(code: "has spaces & symbols", message: "m"))
        XCTAssertEqual(freeText, .invalidRequest(code: nil))
    }

    func testServerErrors() async throws {
        for status in [500, 502, 503, 504] {
            let outcome = try await failure(status: status)
            XCTAssertEqual(outcome, .serviceUnavailable(status: status))
        }
        let computeLimit = try await failure(status: 500, body: Fixtures.computeTimeLimitExceeded)
        XCTAssertEqual(computeLimit, .timedOut)
    }

    func testTransportErrors() async throws {
        let offline: [URLError.Code] = [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                                        .cannotConnectToHost, .dataNotAllowed, .dnsLookupFailed]
        for code in offline {
            let outcome = try await estimate(replies: [.failure(URLError(code))]).0
            XCTAssertEqual(outcome, .offline, "\(code)")
        }
        let timedOut = try await estimate(replies: [.failure(URLError(.timedOut))]).0
        XCTAssertEqual(timedOut, .timedOut)
        let cancelled = try await estimate(replies: [.failure(URLError(.cancelled))]).0
        XCTAssertEqual(cancelled, .cancelled)
        let cancellation = try await estimate(replies: [.failure(CancellationError())]).0
        XCTAssertEqual(cancellation, .cancelled)
        let tls = try await estimate(replies: [.failure(URLError(.secureConnectionFailed))]).0
        XCTAssertEqual(tls, .unexpectedResponse)
    }

    func testCancelledTaskSendsNothing() async throws {
        let transport = StubTransport([.http(status: 200, body: Fixtures.routeSuccess)])
        let client = TomTomRoutingClient(transport: transport)
        let query = try sampleQuery()
        let key = try sampleKey()
        let result = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await client.estimate(query, key: key, now: Sample.now)
        }.value
        XCTAssertEqual(result.failure, .cancelled)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testUnusableSuccessBodies() async throws {
        let bodies = [
            "garbage, not JSON",
            "{\"formatVersion\":\"0.0.12\",\"routes\":[]}",
            "{\"formatVersion\":\"0.0.12\"}",
            "{\"routes\":[{\"legs\":[]}]}",
            Fixtures.route(summary: "\"lengthInMeters\": 100, \"travelTimeInSeconds\": -5"),
            Fixtures.route(summary: "\"lengthInMeters\": 100, \"travelTimeInSeconds\": 0"),
            Fixtures.route(summary: "\"lengthInMeters\": 100, \"travelTimeInSeconds\": \"NaN\""),
            Fixtures.route(summary: "\"lengthInMeters\": 100, \"travelTimeInSeconds\": 1e999"),
            Fixtures.route(summary: "\"lengthInMeters\": 100, \"travelTimeInSeconds\": 86400"),
            Fixtures.route(summary: "\"lengthInMeters\": 100"),
            Fixtures.route(summary: "\"lengthInMeters\": -1, \"travelTimeInSeconds\": 60"),
            Fixtures.route(summary: "\"travelTimeInSeconds\": 60"),
            Fixtures.route(summary: "\"lengthInMeters\": 100, \"travelTimeInSeconds\": 60, \"trafficDelayInSeconds\": -1")
        ]
        for body in bodies {
            let outcome = try await failure(status: 200, body: body)
            XCTAssertEqual(outcome, .unexpectedResponse, body)
        }
        let nonHTTP = try await estimate(replies: [.nonHTTP(body: Fixtures.routeSuccess)]).0
        XCTAssertEqual(nonHTTP, .unexpectedResponse)
        let redirect = try await failure(status: 302)
        XCTAssertEqual(redirect, .unexpectedResponse)
    }
}

extension Result {
    var failure: Failure? {
        if case .failure(let failure) = self { return failure }
        return nil
    }
}
