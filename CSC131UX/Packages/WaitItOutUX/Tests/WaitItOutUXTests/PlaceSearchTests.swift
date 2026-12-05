import XCTest
@testable import WaitItOutUX

/// The Map's From and To place search through the team backend's GET /places: the request
/// (query encoding, the `near` pair, the length limits), the mapping of the answer, the
/// failures, and the model's search state (debounce, stale answers, choosing a place, and the
/// Demo data mode, which never searches).
final class PlaceSearchWireTests: XCTestCase {
    private let clock = FixedWallClock(TestFixtures.fridayNoon)
    private let campus = CommutePlaces.sample.campus.coordinate

    private func search(_ transport: ScriptedHTTPTransport) -> BackendPlaceSearch {
        BackendPlaceSearch(client: TestBackend.client(transport: transport, clock: clock))
    }

    private static let sacState = #"{"places":[{"id":"alias-sac-state","name":"Sacramento State","address":"6000 J Street, Sacramento, CA 95819","lat":38.5593,"lng":-121.4237}]}"#

    /// A `PlaceSearchFailure`, a provider failure kind, or `nil` when the call succeeded.
    private func failure(for reply: ScriptedReply) async -> String? {
        do {
            _ = try await search(ScriptedHTTPTransport(reply)).places(matching: "sac state", near: nil)
            return nil
        } catch let failure as PlaceSearchFailure {
            return "\(failure)"
        } catch let failure as CommuteProviderFailure {
            return "\(failure.kind)"
        } catch {
            return "other"
        }
    }

    // MARK: Request

    func testTheRequestIsAGetWithTheQueryAndTheNearPair() async throws {
        let transport = ScriptedHTTPTransport(.http(status: 200, body: Self.sacState))
        let places = try await search(transport).places(matching: "  sac state  ", near: campus)

        let requests = await transport.requests
        let sent = try XCTUnwrap(requests.first)
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(sent.method, "GET")
        XCTAssertEqual(sent.path, "/places")
        XCTAssertNil(sent.body, "A search sends no body")
        XCTAssertNil(sent.headers["Authorization"], "Place search is unauthenticated")
        let items = try XCTUnwrap(URLComponents(url: sent.url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.map(\.name), ["q", "lat", "lng"])
        XCTAssertEqual(items.first?.value, "sac state", "The text is trimmed")
        XCTAssertEqual(items[1].value, "38.561")
        XCTAssertEqual(items[2].value, "-121.4237")

        XCTAssertEqual(places.count, 1)
        XCTAssertEqual(places.first?.name, "Sacramento State")
        XCTAssertEqual(places.first?.address, "6000 J Street, Sacramento, CA 95819")
        XCTAssertEqual(places.first?.coordinate, GeoCoordinate(latitude: 38.5593, longitude: -121.4237))
    }

    func testTypedTextCannotAddAParameterOrTurnIntoASpace() async throws {
        let transport = ScriptedHTTPTransport(.http(status: 200, body: #"{"places":[]}"#))
        _ = try await search(transport).places(matching: "A&B+C=D #1/2?é", near: nil)

        let requests = await transport.requests
        let sent = try XCTUnwrap(requests.first)
        let query = try XCTUnwrap(sent.url.query(percentEncoded: true))
        XCTAssertEqual(query, "q=A%26B%2BC%3DD%20%231%2F2%3F%C3%A9")
        let items = try XCTUnwrap(URLComponents(url: sent.url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.count, 1, "No lat or lng without a near point, and nothing smuggled in")
        XCTAssertEqual(items.first?.value, "A&B+C=D #1/2?é")
    }

    func testCoordinatesAreWrittenAsPlainDecimals() {
        XCTAssertEqual(BackendClient.coordinateText(38.5593), "38.5593")
        XCTAssertEqual(BackendClient.coordinateText(-121.42370004), "-121.4237")
        XCTAssertEqual(BackendClient.coordinateText(0.00000001), "0")
        XCTAssertEqual(BackendClient.coordinateText(-0.000123), "-0.000123")
        XCTAssertEqual(BackendClient.coordinateText(179.9999999), "180")
    }

    func testTooShortTextIsNeverSentAndLongTextIsCut() async throws {
        let transport = ScriptedHTTPTransport(.http(status: 200, body: Self.sacState))
        let none = try await search(transport).places(matching: " a ", near: campus)
        XCTAssertEqual(none, [])
        let count = await transport.requestCount()
        XCTAssertEqual(count, 0, "The backend refuses fewer than two characters")

        _ = try await search(transport).places(matching: String(repeating: "x", count: 250), near: nil)
        let requests = await transport.requests
        let value = try XCTUnwrap(URLComponents(url: try XCTUnwrap(requests.first).url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value)
        XCTAssertEqual(value.count, PlaceSearchQuery.maximumLength, "Cut to what the backend accepts")
    }

    func testLongTextIsCutByScalarsLikeTheBackendCounts() async throws {
        // 99 letters and a flag: 100 characters but 101 scalars, which the backend's schema refuses.
        let flagged = String(repeating: "x", count: 99) + "\u{1F1FA}\u{1F1F8}" + " more"
        // An accent written as two scalars counts twice too.
        let decomposed = String(repeating: "e\u{0301}", count: 60)
        for text in [flagged, decomposed] {
            let transport = ScriptedHTTPTransport(.http(status: 200, body: Self.sacState))
            _ = try await search(transport).places(matching: text, near: nil)
            let requests = await transport.requests
            let value = try XCTUnwrap(URLComponents(url: try XCTUnwrap(requests.first).url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value)
            XCTAssertLessThanOrEqual(value.unicodeScalars.count, PlaceSearchQuery.maximumLength)
            XCTAssertTrue(text.hasPrefix(value))
            XCTAssertLessThanOrEqual(PlaceSearchQuery.normalized(text)?.unicodeScalars.count ?? 0, PlaceSearchQuery.maximumLength)
        }
    }

    func testAnUnusableNearPointIsLeftOut() async throws {
        let transport = ScriptedHTTPTransport(.http(status: 200, body: Self.sacState))
        _ = try await search(transport).places(matching: "sac state", near: GeoCoordinate(latitude: 91, longitude: 0))
        let requests = await transport.requests
        let items = try XCTUnwrap(URLComponents(url: try XCTUnwrap(requests.first).url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.map(\.name), ["q"], "Both or neither: never one without the other")
    }

    func testTheBaseAddressPathIsKept() async throws {
        let transport = ScriptedHTTPTransport(.http(status: 200, body: Self.sacState))
        let client = TestBackend.client(transport: transport, clock: clock, baseURL: URL(string: "https://example.test/api/"))
        _ = try await BackendPlaceSearch(client: client).places(matching: "sac", near: nil)
        let requests = await transport.requests
        XCTAssertEqual(requests.first?.url.absoluteString, "https://example.test/api/places?q=sac")
    }

    // MARK: Failures

    func testFailuresAreToldApart() async {
        let notSetUp = await failure(for: .http(status: 503, body: #"{"error":"search_unavailable","message":"Place search is not set up on this server."}"#))
        XCTAssertEqual(notSetUp, "notSupported")
        let olderServer = await failure(for: .http(status: 404, body: #"{"message":"Route GET:/places not found","error":"Not Found","statusCode":404}"#))
        XCTAssertEqual(olderServer, "notSupported", "A server that predates place search")
        let upstream = await failure(for: .http(status: 502, body: #"{"error":"search_unavailable","message":"Place search is not available right now."}"#))
        XCTAssertEqual(upstream, "server(status: 502)", "The search service behind the backend failed: transient")
        let busy = await failure(for: .http(status: 503, body: #"{"error":"temporarily_unavailable","message":"Try again shortly."}"#))
        XCTAssertEqual(busy, "server(status: 503)")
        let internalError = await failure(for: .http(status: 500, body: #"{"error":"internal","message":"Something went wrong."}"#))
        XCTAssertEqual(internalError, "server(status: 500)")
        let offline = await failure(for: .urlError(.notConnectedToInternet))
        XCTAssertEqual(offline, "offline")
        let unreadable = await failure(for: .http(status: 200, body: #"{"results":[]}"#))
        XCTAssertEqual(unreadable, "invalidResponse")
        let refused = await failure(for: .http(status: 400, body: #"{"error":"bad_request","message":"Invalid request."}"#))
        XCTAssertEqual(refused, "refused", "The same text would be refused again")
    }

    func testWithoutAnAddressNothingIsSent() async {
        let transport = ScriptedHTTPTransport(.http(status: 200, body: Self.sacState))
        let client = TestBackend.client(transport: transport, clock: clock, baseURL: nil)
        do {
            _ = try await BackendPlaceSearch(client: client).places(matching: "sac state", near: nil)
            XCTFail("Expected notConfigured")
        } catch let failure as CommuteProviderFailure {
            XCTAssertEqual(failure.kind, .notConfigured)
        } catch {
            XCTFail("Unexpected \(error)")
        }
        let count = await transport.requestCount()
        XCTAssertEqual(count, 0)
    }

    // MARK: Mapping

    func testUnusableEntriesAreDroppedNotFatal() async throws {
        let body = #"""
        {"places":[
          {"id":"a","name":"  Good place  ","address":"1 Main St","lat":38.5,"lng":-121.4},
          {"id":"b","name":"","address":"No name","lat":38.5,"lng":-121.4},
          {"id":"c","name":"Out of range","address":"x","lat":95,"lng":-121.4},
          {"id":"d","name":"No longitude","address":"x","lat":38.5},
          {"id":"a","name":"Repeated id","address":"x","lat":38.6,"lng":-121.5},
          "not an object",
          {"id":7,"name":"Numeric id","address":"2 Main St","lat":"38.7","lng":-121.6},
          {"name":"No id","address":"3 Main St","lat":38.8,"lng":-121.7},
          {"id":"e","name":"Same text","address":"Same text","lat":38.9,"lng":-121.8}
        ]}
        """#
        let places = try await search(ScriptedHTTPTransport(.http(status: 200, body: body))).places(matching: "place", near: nil)

        XCTAssertEqual(places.map(\.name), ["Good place", "No id", "Same text"])
        XCTAssertEqual(places.map(\.id), ["a", "place-7", "e"])
        XCTAssertEqual(places[0].address, "1 Main St")
        XCTAssertEqual(places[1].address, "3 Main St")
        XCTAssertNil(places[2].address, "An address that only repeats the name is not shown twice")
    }

    func testAtMostEightPlacesAreKept() {
        let entries = (0..<12).map { index in
            WirePlacesResponse.Place(id: "p\(index)", name: "Place \(index)", address: nil, lat: 38, lng: -121)
        }
        let places = BackendPlaceSearch.suggestions(from: WirePlacesResponse(places: entries))
        XCTAssertEqual(places.count, BackendPlaceSearch.maximumResults)
        XCTAssertEqual(places.last?.name, "Place 7")
    }

    // MARK: Domain values and words

    func testASuggestionIsValidByConstruction() throws {
        XCTAssertNil(PlaceSuggestion(id: "x", name: "   ", address: nil, coordinate: campus))
        XCTAssertNil(PlaceSuggestion(id: "x", name: "Name", address: nil, coordinate: GeoCoordinate(latitude: .nan, longitude: 0)))
        let long = try XCTUnwrap(PlaceSuggestion(id: "x", name: String(repeating: "n", count: 300), address: " ", coordinate: campus))
        XCTAssertEqual(long.name.count, PlaceSuggestion.maximumNameLength)
        XCTAssertNil(long.address)
        let place = try XCTUnwrap(long.place)
        XCTAssertEqual(place.coordinate, campus)
    }

    func testTheQueryNeedsThreeCharacters() {
        XCTAssertNil(PlaceSearchQuery.normalized(""))
        XCTAssertNil(PlaceSearchQuery.normalized("  ab  "))
        XCTAssertEqual(PlaceSearchQuery.normalized("  abc "), "abc")
        XCTAssertEqual(PlaceSearchQuery.normalized(String(repeating: "y", count: 150))?.count, 100)
        XCTAssertEqual(PlaceSearchQuery.bounded(String(repeating: "z", count: 98) + " \u{1F1FA}\u{1F1F8}"), String(repeating: "z", count: 98), "A flag is never cut in half, and a cut never ends in a space")
    }

    func testFailureMessages() {
        XCTAssertEqual(PlaceSearchText.message(for: PlaceSearchFailure.notSupported), "This server does not offer place search. Enter the coordinates instead.")
        XCTAssertEqual(PlaceSearchText.message(for: PlaceSearchFailure.refused), "The team backend could not search for this text. Try other words.")
        XCTAssertEqual(PlaceSearchText.message(for: CommuteProviderFailure(.offline)), "The team backend could not be reached. Check the connection and try again.")
        XCTAssertEqual(PlaceSearchText.message(for: CommuteProviderFailure(.timedOut)), "The team backend took too long to answer. Try again.")
        XCTAssertEqual(PlaceSearchText.message(for: CommuteProviderFailure(.server(status: 502))), "Place search is not available on the team backend right now. Try again shortly.")
        XCTAssertEqual(PlaceSearchText.message(for: CommuteProviderFailure(.server(status: 500))), "Place search did not work. Try again.")
        XCTAssertEqual(PlaceSearchText.message(for: CommuteProviderFailure(.notConfigured)), "No server address is set. Add one in Settings under Data source.")
        XCTAssertEqual(PlaceSearchText.noMatches(for: "zzqx"), "No places match \u{201C}zzqx\u{201D}. Try a fuller name or a street address.")
    }

    func testTripBarWords() {
        XCTAssertEqual(MapTripBarText.caption(for: .home), "From \u{00B7} Home")
        XCTAssertEqual(MapTripBarText.caption(for: .campus), "To \u{00B7} Campus")
        XCTAssertEqual(MapTripBarText.accessibilityLabel(for: .home, name: "Sample home", isSample: true), "From, Home: Sample home, sample location")
        XCTAssertEqual(MapTripBarText.accessibilityLabel(for: .campus, name: "Sacramento State", isSample: false), "To, Campus: Sacramento State")
        XCTAssertEqual(MapTripBarText.hint(for: .campus, canSearch: true), "Searches the team backend for a new destination")
        XCTAssertEqual(MapTripBarText.hint(for: .home, canSearch: false), "Opens the coordinates of the starting point")
    }

    @MainActor
    func testTheBarAndThePanelNeverCoverTheMap() {
        // iPhone portrait, a large-text bar at its cap, and a short screen.
        for (height, bar) in [(CGFloat(730), CGFloat(160)), (730, 730 * MapScreen.tripBarHeightFraction), (340, 160), (200, 220)] {
            let panel = MapScreen.panelMaxHeight(height: height, tripBar: bar)
            XCTAssertGreaterThanOrEqual(panel, 0)
            XCTAssertLessThan(bar + panel, max(height, bar) + 0.5, "Some map is always left between them")
            if height > bar {
                XCTAssertEqual(panel, (height - bar) * MapScreen.panelHeightFraction, accuracy: 0.01)
            }
        }
    }
}

/// A place search that answers from a closure, records each query, and can hold an answer
/// until the test releases it.
actor ScriptedPlaceSearch: PlaceSearching {
    typealias Responder = @Sendable (String, GeoCoordinate?) throws -> [PlaceSuggestion]

    private let responder: Responder
    private(set) var queries: [String] = []
    private(set) var nearPoints: [GeoCoordinate?] = []
    private var heldQuery: String?
    private var held: CheckedContinuation<Void, Never>?

    init(_ responder: @escaping Responder) {
        self.responder = responder
    }

    /// The next request for `query` waits for `release()`.
    func hold(_ query: String) {
        heldQuery = query
    }

    func release() {
        held?.resume()
        held = nil
        heldQuery = nil
    }

    func queryCount() -> Int {
        queries.count
    }

    func places(matching query: String, near: GeoCoordinate?) async throws -> [PlaceSuggestion] {
        queries.append(query)
        nearPoints.append(near)
        if query == heldQuery {
            await withCheckedContinuation { continuation in
                held = continuation
            }
        }
        return try responder(query, near)
    }
}

@MainActor
final class WaitItOutModelPlaceSearchTests: XCTestCase {
    private func clock() -> ManualWallClock {
        ManualWallClock(TestFixtures.date(2026, 10, 26, 6, 0))
    }

    private func idleBackend() -> ScriptedCommuteEstimator {
        ScriptedCommuteEstimator { _ in .unavailable(message: "No trips in this test.") }
    }

    /// One usable suggestion per name, all at Sacramento State.
    private nonisolated static func list(_ names: String...) -> [PlaceSuggestion] {
        names.compactMap { name in
            PlaceSuggestion(id: name, name: name, address: "\(name) address", coordinate: GeoCoordinate(latitude: 38.5593, longitude: -121.4237))
        }
    }

    private func makeModel(search: (any PlaceSearching)?, dataMode: DataMode = .live) async -> WaitItOutModel {
        let model = TestBackend.makeLiveModel(
            clock: clock(),
            liveEstimator: idleBackend(),
            placeSearch: search,
            store: InMemoryPreferencesStore(initial: UserPreferences(dataMode: dataMode))
        )
        await model.loadPreferences()
        return model
    }

    func testTypingSearchesAfterThePauseAndListsTheResults() async {
        let search = ScriptedPlaceSearch { query, _ in Self.list("Result for \(query)") }
        let model = await makeModel(search: search)
        XCTAssertTrue(model.canSearchPlaces)
        XCTAssertEqual(WaitItOutModel.placeSearchDebounce, .milliseconds(350))

        model.searchPlaces("sa", for: .campus, debounce: .zero)
        XCTAssertEqual(model.placeSearch, .idle, "Two characters are not asked about")

        model.searchPlaces("sac", for: .campus, debounce: .zero)
        XCTAssertEqual(model.placeSearch, .searching(query: "sac", earlier: []))
        await model.waitForPlaceSearch()
        XCTAssertEqual(model.placeSearch, .results(query: "sac", places: Self.list("Result for sac")))

        // The same text again asks nothing new.
        model.searchPlaces(" sac ", for: .campus, debounce: .zero)
        await model.waitForPlaceSearch()
        let count = await search.queryCount()
        XCTAssertEqual(count, 1)

        // The next search ranks results near the trip's other end: home for the campus.
        let near = await search.nearPoints
        XCTAssertEqual(near, [CommutePlaces.sample.home.coordinate])
    }

    func testTheDebounceAsksOnceForTheLastText() async {
        let search = ScriptedPlaceSearch { query, _ in Self.list(query) }
        let model = await makeModel(search: search)

        model.searchPlaces("sac", for: .home, debounce: .milliseconds(200))
        model.searchPlaces("sac s", for: .home, debounce: .milliseconds(200))
        model.searchPlaces("sac st", for: .home, debounce: .milliseconds(200))
        await model.waitForPlaceSearch()

        let queries = await search.queries
        XCTAssertEqual(queries, ["sac st"], "Only the text typing paused on is sent")
        XCTAssertEqual(model.placeSearch.places.map(\.name), ["sac st"])
        let near = await search.nearPoints
        XCTAssertEqual(near, [CommutePlaces.sample.campus.coordinate], "Home is ranked near the campus")
    }

    func testALateAnswerForEarlierTextIsDropped() async {
        let search = ScriptedPlaceSearch { query, _ in Self.list(query) }
        await search.hold("old text")
        let model = await makeModel(search: search)

        model.searchPlaces("old text", for: .campus, debounce: .zero)
        // Let the held request reach the search.
        while await search.queryCount() == 0 {
            await Task.yield()
        }
        let stale = model.placeSearchTask
        model.searchPlaces("new text", for: .campus, debounce: .zero)
        await model.waitForPlaceSearch()
        XCTAssertEqual(model.placeSearch, .results(query: "new text", places: Self.list("new text")))

        // The old answer arrives and its task runs to the end before the check.
        await search.release()
        await stale?.value
        XCTAssertEqual(model.placeSearch, .results(query: "new text", places: Self.list("new text")), "The old answer never replaces the new one")
    }

    func testTheSearchKeyAsksAtOnceDuringThePause() async {
        let search = ScriptedPlaceSearch { query, _ in Self.list(query) }
        let model = await makeModel(search: search)
        let start = ContinuousClock.now
        model.searchPlaces("sac state", for: .campus, debounce: .seconds(30))
        model.searchPlaces("sac state", for: .campus, debounce: .zero)
        await model.waitForPlaceSearch()
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(10), "Search does not wait out the pause")
        XCTAssertEqual(model.placeSearch, .results(query: "sac state", places: Self.list("sac state")))

        // Once a request is on its way, Search does not send it twice.
        await search.hold("sac state")
        model.searchPlaces("sac state", for: .home, debounce: .zero)
        while await search.queryCount() < 2 {
            await Task.yield()
        }
        model.searchPlaces("sac state", for: .home, debounce: .zero)
        await search.release()
        await model.waitForPlaceSearch()
        let queries = await search.queries
        XCTAssertEqual(queries, ["sac state", "sac state"])
    }

    func testARefusedTextOffersNoTryAgain() async {
        let search = ScriptedPlaceSearch { _, _ in throw PlaceSearchFailure.refused }
        let model = await makeModel(search: search)
        model.searchPlaces("sac state", for: .campus, debounce: .zero)
        await model.waitForPlaceSearch()
        XCTAssertEqual(model.placeSearch, .failed(query: "sac state", message: "The team backend could not search for this text. Try other words.", isRetryable: false))
    }

    func testWithoutAnAddressTryAgainIsNotOffered() async {
        // Only Settings can add the address, so Try Again would fail the same way every time.
        let search = ScriptedPlaceSearch { _, _ in throw CommuteProviderFailure(.notConfigured) }
        let model = await makeModel(search: search)
        model.searchPlaces("sac state", for: .campus, debounce: .zero)
        await model.waitForPlaceSearch()
        XCTAssertEqual(model.placeSearch, .failed(query: "sac state", message: "No server address is set. Add one in Settings under Data source.", isRetryable: false))
    }

    func testOnlyFailuresThatCanClearOfferTryAgain() {
        XCTAssertFalse(WaitItOutModel.placeSearchCanBeRetried(after: PlaceSearchFailure.notSupported))
        XCTAssertFalse(WaitItOutModel.placeSearchCanBeRetried(after: PlaceSearchFailure.refused))
        XCTAssertFalse(WaitItOutModel.placeSearchCanBeRetried(after: CommuteProviderFailure(.notConfigured)))
        XCTAssertTrue(WaitItOutModel.placeSearchCanBeRetried(after: CommuteProviderFailure(.offline)))
        XCTAssertTrue(WaitItOutModel.placeSearchCanBeRetried(after: CommuteProviderFailure(.timedOut)))
        XCTAssertTrue(WaitItOutModel.placeSearchCanBeRetried(after: CommuteProviderFailure(.server(status: 502))))
        XCTAssertTrue(WaitItOutModel.placeSearchCanBeRetried(after: CommuteProviderFailure(.invalidResponse)))
    }

    func testEarlierResultsStayListedWhileTheNextSearchRuns() async {
        let search = ScriptedPlaceSearch { query, _ in Self.list(query) }
        let model = await makeModel(search: search)
        model.searchPlaces("first", for: .campus, debounce: .zero)
        await model.waitForPlaceSearch()

        model.searchPlaces("second", for: .campus, debounce: .milliseconds(50))
        XCTAssertEqual(model.placeSearch, .searching(query: "second", earlier: Self.list("first")))
        // Another field never shows this field's results.
        model.searchPlaces("third", for: .home, debounce: .milliseconds(50))
        XCTAssertEqual(model.placeSearch, .searching(query: "third", earlier: []))
        await model.waitForPlaceSearch()
    }

    func testFailuresAndTryAgain() async {
        let attempts = Counter()
        let search = ScriptedPlaceSearch { query, _ in
            if attempts.next() == 1 { throw CommuteProviderFailure(.offline) }
            return Self.list(query)
        }
        let model = await makeModel(search: search)
        model.searchPlaces("sac state", for: .campus, debounce: .zero)
        await model.waitForPlaceSearch()
        XCTAssertEqual(model.placeSearch, .failed(query: "sac state", message: "The team backend could not be reached. Check the connection and try again.", isRetryable: true))

        model.retryPlaceSearch()
        await model.waitForPlaceSearch()
        XCTAssertEqual(model.placeSearch, .results(query: "sac state", places: Self.list("sac state")))
    }

    func testAServerWithoutSearchOffersNoTryAgain() async {
        let search = ScriptedPlaceSearch { _, _ in throw PlaceSearchFailure.notSupported }
        let model = await makeModel(search: search)
        model.searchPlaces("sac state", for: .campus, debounce: .zero)
        await model.waitForPlaceSearch()
        XCTAssertEqual(model.placeSearch, .failed(query: "sac state", message: "This server does not offer place search. Enter the coordinates instead.", isRetryable: false))
    }

    func testChoosingAResultSetsThePlaceAndAsksAgain() async throws {
        let search = ScriptedPlaceSearch { _, _ in Self.list("Sacramento State") }
        let routes = ScriptedRouteProvider { _, _ in TestBackend.route() }
        let model = TestBackend.makeLiveModel(clock: clock(), liveEstimator: idleBackend(), routeProvider: routes, placeSearch: search)
        await model.loadPreferences()
        await model.waitForRoute()

        model.searchPlaces("sac state", for: .campus, debounce: .zero)
        await model.waitForPlaceSearch()
        let chosen = try XCTUnwrap(model.placeSearch.places.first)
        XCTAssertTrue(model.choosePlace(chosen, for: .campus))

        XCTAssertEqual(model.places.campus.name, "Sacramento State")
        XCTAssertEqual(model.places.campus.coordinate, GeoCoordinate(latitude: 38.5593, longitude: -121.4237))
        XCTAssertFalse(model.isSamplePlace(.campus))
        XCTAssertEqual(model.places.home, CommutePlaces.sample.home, "The other end is untouched")
        XCTAssertEqual(model.placeSearch, .idle, "Choosing ends the search")

        await model.waitForRoute()
        let asked = await routes.requests
        XCTAssertEqual(asked.last, RoutePair(origin: CommutePlaces.sample.home.coordinate, destination: chosen.coordinate), "The route is asked for the new trip")
    }

    func testTheDemoNeverSearches() async {
        let search = ScriptedPlaceSearch { query, _ in Self.list(query) }
        let demo = await makeModel(search: search, dataMode: .demo)
        XCTAssertFalse(demo.canSearchPlaces)
        demo.searchPlaces("sac state", for: .campus, debounce: .zero)
        await demo.waitForPlaceSearch()
        XCTAssertEqual(demo.placeSearch, .idle)

        let standalone = TestFixtures.makeModel()
        await standalone.loadPreferences()
        XCTAssertFalse(standalone.canSearchPlaces)

        let withoutSearch = await makeModel(search: nil)
        XCTAssertFalse(withoutSearch.canSearchPlaces, "A live backend without a place search")

        let count = await search.queryCount()
        XCTAssertEqual(count, 0)
    }

    func testSwitchingToTheDemoCancelsARunningSearch() async {
        let search = ScriptedPlaceSearch { query, _ in Self.list(query) }
        await search.hold("sac state")
        let model = await makeModel(search: search)
        model.searchPlaces("sac state", for: .campus, debounce: .zero)
        while await search.queryCount() == 0 {
            await Task.yield()
        }
        let stale = model.placeSearchTask
        model.setDataMode(.demo)
        XCTAssertEqual(model.placeSearch, .idle)
        await search.release()
        await stale?.value
        XCTAssertEqual(model.placeSearch, .idle, "An answer from the old source is never shown")
    }

    func testCancellingClearsTheSearch() async {
        let search = ScriptedPlaceSearch { query, _ in Self.list(query) }
        let model = await makeModel(search: search)
        model.searchPlaces("sac state", for: .campus, debounce: .zero)
        await model.waitForPlaceSearch()
        model.cancelPlaceSearch()
        XCTAssertEqual(model.placeSearch, .idle)
        model.retryPlaceSearch()
        XCTAssertEqual(model.placeSearch, .idle, "Nothing to try again after the search closed")
    }
}

/// A thread-safe counter for responders that change their answer.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}
