import XCTest
@testable import WaitItOutUX

/// The optional `guidance` member of POST /route (Traffic Radar contract, section 2.1) and its
/// mapping into the app's `RouteGuidance` in route miles. Missing, null or malformed guidance
/// is "no directions" and never costs the route answer. A step that cannot be read makes the
/// whole guidance `nil`, because a turn dropped on its own would be a silent missing turn.
/// Guidance is read independently of `fallback`: directions are not traffic.
///
/// The bodies here are written by hand from the contract. They were not captured from a
/// running server.
final class RouteGuidanceWireTests: XCTestCase {
    private let clock = ManualWallClock(TestFixtures.date(2026, 10, 26, 7, 0))
    private let home = CommutePlaces.sample.home.coordinate
    private let campus = CommutePlaces.sample.campus.coordinate

    /// The contract's sixteen maneuver spellings and what each one means in the app.
    private static let spellings: [(String, RouteManeuver)] = [
        ("depart", .depart),
        ("straight", .straight),
        ("slight_left", .slightLeft),
        ("slight_right", .slightRight),
        ("turn_left", .turnLeft),
        ("turn_right", .turnRight),
        ("sharp_left", .sharpLeft),
        ("sharp_right", .sharpRight),
        ("keep_left", .keepLeft),
        ("keep_right", .keepRight),
        ("u_turn", .uTurn),
        ("roundabout", .roundabout),
        ("merge", .merge),
        ("ramp_left", .rampLeft),
        ("ramp_right", .rampRight),
        ("arrive", .arrive)
    ]

    /// A route of two points whose driving distance is 12.5 miles. The guidance's length is
    /// 20,000 metres, so 1,600 metres of offset are one route mile.
    private func body(
        guidance: String?,
        distanceMiles: String = "12.5",
        fallback: Bool? = false,
        source: String = "tomtom",
        congestion: String? = nil
    ) -> String {
        let points = #"[{"lat":38.4,"lng":-121.3},{"lat":38.5,"lng":-121.4}]"#
        let member = guidance.map { #","guidance":"# + $0 } ?? ""
        let congestionMember = congestion.map { #","congestion":"# + $0 } ?? ""
        let fallbackMember = fallback.map { #","fallback":"# + String($0) } ?? ""
        return #"{"points":"# + points + #","distanceMiles":"# + distanceMiles + #","source":""# + source + "\""
            + fallbackMember + congestionMember + member + "}"
    }

    /// One step; a `nil` member is left out of the object.
    private func step(at: String? = "1600", maneuver: String? = #""turn_left""#, road: String? = #""J Street""#) -> String {
        var members: [String] = []
        if let at { members.append(#""atMeters":"# + at) }
        if let maneuver { members.append(#""maneuver":"# + maneuver) }
        if let road { members.append(#""road":"# + road) }
        return "{" + members.joined(separator: ",") + "}"
    }

    /// The guidance object; a `nil` member is left out of the object.
    private func guidance(source: String? = #""tomtom""#, length: String? = "20000", steps: String? = "[]") -> String {
        var members: [String] = []
        if let source { members.append(#""source":"# + source) }
        if let length { members.append(#""lengthMeters":"# + length) }
        if let steps { members.append(#""steps":"# + steps) }
        return "{" + members.joined(separator: ",") + "}"
    }

    private func answer(_ body: String) async throws -> RouteAnswer {
        let provider = BackendRouteProvider(client: TestBackend.client(transport: ScriptedHTTPTransport(.http(status: 200, body: body)), clock: clock))
        return try await provider.routeAnswer(from: home, to: campus)
    }

    private func steps(_ list: String) async throws -> [RouteStep] {
        let result = try await answer(body(guidance: guidance(steps: list)))
        return try XCTUnwrap(result.guidance, "The guidance is usable").steps
    }

    /// Asserts the route itself survived whatever was wrong with the guidance.
    private func assertRouteKept(_ result: RouteAnswer, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.geometry.points.count, 2, message, file: file, line: line)
        XCTAssertEqual(result.geometry.distanceMiles, 12.5, message, file: file, line: line)
    }

    // MARK: Whole bodies

    /// One whole answer as the backend writes it with TomTom directions next to the traffic:
    /// every step lands in route miles of the same geometry, roads are trimmed, and a blank road
    /// is no road.
    func testAFullAnswerIsMappedIntoRouteMiles() async throws {
        let body = """
        {
          "points": [
            {"lat": 38.5449, "lng": -121.7405},
            {"lat": 38.5512, "lng": -121.6208},
            {"lat": 38.5668, "lng": -121.5101},
            {"lat": 38.5605, "lng": -121.4234}
          ],
          "distanceMiles": 18.6,
          "source": "tomtom",
          "fallback": false,
          "traffic": {"level": "moderate", "liveMinutes": 33, "freeFlowMinutes": 25, "checkedAt": "2026-10-26T14:20:00.000Z", "source": "tomtom"},
          "congestion": {
            "checkedAt": "2026-10-26T14:20:00.000Z",
            "source": "tomtom",
            "lengthMeters": 29934.2,
            "zones": [
              {"id": "TTI-4411", "startMeters": 6100.5, "endMeters": 9480.25, "severity": "moderate", "delaySeconds": 372, "roadName": "I-80 East", "direction": "east", "kind": "jam"}
            ],
            "roads": []
          },
          "guidance": {
            "source": "tomtom",
            "lengthMeters": 29934.2,
            "steps": [
              {"atMeters": 0, "maneuver": "depart", "road": "Russell Blvd"},
              {"atMeters": 1200.5, "maneuver": "turn_right", "road": "  J Street "},
              {"atMeters": 6100.5, "maneuver": "merge", "road": "I-80 East"},
              {"atMeters": 14967.1, "maneuver": "ramp_right", "road": "US-50 East"},
              {"atMeters": 21010, "maneuver": "keep_left", "road": null},
              {"atMeters": 29934.2, "maneuver": "arrive", "road": ""}
            ]
          }
        }
        """
        let result = try await answer(body)
        XCTAssertEqual(result.geometry.points.count, 4)
        XCTAssertEqual(result.geometry.distanceMiles, 18.6)
        XCTAssertEqual(result.traffic?.level, .moderate, "The Map's reading is still read")
        XCTAssertEqual(result.congestion?.zones.map(\.id), ["TTI-4411"], "The congestion is still read")

        let guidance = try XCTUnwrap(result.guidance)
        XCTAssertEqual(guidance.origin, .service)
        XCTAssertEqual(guidance.steps.count, 6, "No step is lost")
        let milesPerMeter = 18.6 / 29_934.2
        XCTAssertEqual(guidance.steps.map(\.maneuver), [.depart, .turnRight, .merge, .rampRight, .keepLeft, .arrive])
        XCTAssertEqual(guidance.steps.map(\.road), ["Russell Blvd", "J Street", "I-80 East", "US-50 East", nil, nil])
        let expectedMeters: [Double] = [0, 1_200.5, 6_100.5, 14_967.1, 21_010, 29_934.2]
        for (step, meters) in zip(guidance.steps, expectedMeters) {
            XCTAssertEqual(step.atMiles, meters * milesPerMeter, accuracy: 1e-9, "\(step.maneuver)")
        }
        XCTAssertEqual(guidance.steps.last?.atMiles ?? -1, 18.6, accuracy: 1e-9, "Arrive is at the end of the route")
        XCTAssertEqual(
            guidance.steps[2].atMiles,
            try XCTUnwrap(result.congestion?.zones.first).startMiles,
            accuracy: 1e-9,
            "Guidance and congestion offsets on the same measure land on the same route mile"
        )
    }

    /// The fixture server's directions are test data and never presented as the router's.
    func testFixtureDirectionsKeepTheirFixtureOrigin() async throws {
        let list = "[" + step(at: "0", maneuver: #""depart""#) + "," + step(at: "20000", maneuver: #""arrive""#, road: "null") + "]"
        let result = try await answer(body(guidance: guidance(source: #""fixture""#, steps: list), source: "fixture"))
        XCTAssertTrue(result.geometry.isFixture)
        let guidance = try XCTUnwrap(result.guidance)
        XCTAssertEqual(guidance.origin, .fixture)
        XCTAssertEqual(guidance.steps.map(\.maneuver), [.depart, .arrive])
        XCTAssertEqual(guidance.steps.map(\.atMiles), [0, 12.5])
    }

    func testTomTomAndOSRMAreTheRoutingService() async throws {
        for source in [#""tomtom""#, #""osrm""#] {
            let result = try await answer(body(guidance: guidance(source: source, steps: "[" + step() + "]")))
            XCTAssertEqual(result.guidance?.origin, .service, source)
            XCTAssertEqual(result.guidance?.steps.count, 1, source)
        }
    }

    // MARK: Independent of traffic

    /// A fallback route has no traffic, but it still has the directions of the router that
    /// drew it.
    func testAFallbackRouteKeepsItsGuidance() async throws {
        let zones = #"{"checkedAt":"2026-10-26T14:20:00.000Z","source":"tomtom","lengthMeters":20000,"zones":[],"roads":[]}"#
        let list = "[" + step(at: "0", maneuver: #""depart""#) + "," + step(at: "8000", maneuver: #""turn_left""#) + "]"
        let result = try await answer(body(guidance: guidance(source: #""osrm""#, steps: list), fallback: true, source: "osrm", congestion: zones))
        XCTAssertTrue(result.geometry.isFallback)
        XCTAssertNil(result.congestion, "A fallback route's traffic was not considered")
        let guidance = try XCTUnwrap(result.guidance, "Directions are not traffic")
        XCTAssertEqual(guidance.origin, .service)
        XCTAssertEqual(guidance.steps.map(\.maneuver), [.depart, .turnLeft])
        XCTAssertEqual(guidance.steps[1].atMiles, 5, accuracy: 1e-9)
    }

    /// An older server that does not say whether its route is a fallback leaves the traffic
    /// unsaid, but the directions are read all the same.
    func testGuidanceIsReadWithoutTheFallbackMemberOrAnyCongestion() async throws {
        let result = try await answer(body(guidance: guidance(steps: "[" + step() + "]"), fallback: nil))
        XCTAssertNil(result.congestion)
        XCTAssertEqual(result.guidance?.steps.count, 1)
        XCTAssertEqual(result.guidance?.steps.first?.atMiles ?? -1, 1, accuracy: 1e-9)
    }

    // MARK: No guidance

    func testMissingAndNullGuidanceIsNone() async throws {
        let missing = try await answer(body(guidance: nil))
        XCTAssertNil(missing.guidance)
        assertRouteKept(missing, "missing")
        let null = try await answer(body(guidance: "null"))
        XCTAssertNil(null.guidance)
        assertRouteKept(null, "null")
    }

    func testGuidanceThatIsNoObjectNeverCostsTheRoute() async throws {
        for garbage in [#""soon""#, "[]", "7", "true", "{}", #"[{"source":"tomtom"}]"#] {
            let result = try await answer(body(guidance: garbage))
            XCTAssertNil(result.guidance, garbage)
            assertRouteKept(result, garbage)
        }
    }

    func testAnUnknownSourceIsNone() async throws {
        let list = "[" + step() + "]"
        for source in [#""TomTom""#, #""OSRM""#, #""Fixture""#, #""here""#, #""simulation""#, "null", "5", #""""#, nil] as [String?] {
            let result = try await answer(body(guidance: guidance(source: source, steps: list)))
            XCTAssertNil(result.guidance, source ?? "missing")
            assertRouteKept(result, source ?? "missing")
        }
    }

    func testALengthThatIsNoLengthIsNone() async throws {
        let list = "[" + step() + "]"
        for length in ["0", "-20000", "null", #""20000""#, "1e999", nil] as [String?] {
            let result = try await answer(body(guidance: guidance(length: length, steps: list)))
            XCTAssertNil(result.guidance, length ?? "missing")
            assertRouteKept(result, length ?? "missing")
        }
    }

    func testStepsThatAreNoListAreNone() async throws {
        for steps in [nil, "null", "{}", #""none""#, "3", "true"] as [String?] {
            let result = try await answer(body(guidance: guidance(steps: steps)))
            XCTAssertNil(result.guidance, steps ?? "missing")
            assertRouteKept(result, steps ?? "missing")
        }
    }

    /// A route whose driving distance is nothing cannot be measured, so no offset can become a
    /// route mile.
    func testGeometryThatCannotBeMeasuredHasNoGuidance() async throws {
        let result = try await answer(body(guidance: guidance(steps: "[" + step() + "]"), distanceMiles: "0"))
        XCTAssertNil(result.guidance)
        XCTAssertEqual(result.geometry.points.count, 2, "The route answer itself is as it was")
        XCTAssertEqual(result.geometry.distanceMiles, 0)
    }

    /// An empty list says the router gave directions with no steps; it is kept as such, not
    /// read as no guidance.
    func testAnEmptyListOfStepsIsGuidanceWithNoSteps() async throws {
        let result = try await answer(body(guidance: guidance(steps: "[]")))
        let guidance = try XCTUnwrap(result.guidance)
        XCTAssertEqual(guidance.steps, [])
        XCTAssertEqual(guidance.origin, .service)
    }

    // MARK: A step that cannot be read

    /// One entry that is no step makes the whole guidance none: with it dropped, the driver
    /// would miss that turn without a trace. The route is never lost with it.
    func testAnEntryThatIsNoStepMakesTheWholeGuidanceNone() async throws {
        for entry in ["null", "7", "\"x\"", "[]", "{}", "true"] {
            for list in ["[" + entry + "," + step() + "]", "[" + step() + "," + entry + "]", "[" + entry + "]"] {
                let result = try await answer(body(guidance: guidance(steps: list)))
                XCTAssertNil(result.guidance, list)
                assertRouteKept(result, list)
            }
        }
    }

    func testAStepWithoutAPlaceMakesTheWholeGuidanceNone() async throws {
        for at in [nil, "null", #""1600""#, "1e999", "true"] as [String?] {
            let list = "[" + step(at: "0", maneuver: #""depart""#) + "," + step(at: at) + "]"
            let result = try await answer(body(guidance: guidance(steps: list)))
            XCTAssertNil(result.guidance, at ?? "missing")
            assertRouteKept(result, at ?? "missing")
        }
    }

    /// The app never guesses a turn: a spelling outside the contract, including the app's own
    /// case names or another capitalisation, is no maneuver.
    func testAStepWithoutAKnownManeuverMakesTheWholeGuidanceNone() async throws {
        let wrong = [nil, "null", "3", #""""#, #""slightLeft""#, #""uTurn""#, #""Turn_Left""#, #""TURN_RIGHT""#, #""left""#, #""continue""#, #"" turn_left""#]
        for maneuver in wrong as [String?] {
            let list = "[" + step(at: "0", maneuver: #""depart""#) + "," + step(maneuver: maneuver) + "]"
            let result = try await answer(body(guidance: guidance(steps: list)))
            XCTAssertNil(result.guidance, maneuver ?? "missing")
            assertRouteKept(result, maneuver ?? "missing")
        }
    }

    /// Every contract spelling is read, and together they cover every maneuver the app knows.
    func testEveryContractSpellingIsMapped() async throws {
        XCTAssertEqual(Self.spellings.count, 16)
        XCTAssertEqual(Set(Self.spellings.map(\.1)), Set(RouteManeuver.allCases))
        XCTAssertEqual(RouteManeuver.allCases.count, Self.spellings.count)
        let list = "[" + Self.spellings.enumerated().map { index, pair in
            step(at: String(index * 1000), maneuver: "\"" + pair.0 + "\"")
        }.joined(separator: ",") + "]"
        let mapped = try await steps(list)
        XCTAssertEqual(mapped.map(\.maneuver), Self.spellings.map(\.1))
        for (spelling, maneuver) in Self.spellings {
            XCTAssertEqual(BackendRouteProvider.routeManeuver(for: spelling), maneuver, spelling)
        }
    }

    /// JSON cannot carry a number that is not finite, so those are handed to the mapper
    /// directly.
    func testNumbersThatAreNotFiniteMakeTheWholeGuidanceNone() throws {
        let geometry = TestBackend.route(miles: 12.5)
        let good = WireGuidance.Step(atMeters: 1_600, maneuver: "turn_left", road: "J Street")
        XCTAssertNotNil(BackendRouteProvider.guidance(from: WireGuidance(source: "tomtom", lengthMeters: 20_000, steps: [good]), geometry: geometry))
        for length in [Double.nan, .infinity, -.infinity] {
            let wire = WireGuidance(source: "tomtom", lengthMeters: length, steps: [good])
            XCTAssertNil(BackendRouteProvider.guidance(from: wire, geometry: geometry), "\(length)")
        }
        for at in [Double.nan, .infinity, -.infinity] {
            let wire = WireGuidance(source: "tomtom", lengthMeters: 20_000, steps: [good, WireGuidance.Step(atMeters: at, maneuver: "arrive")])
            XCTAssertNil(BackendRouteProvider.guidance(from: wire, geometry: geometry), "\(at)")
        }
        XCTAssertNil(BackendRouteProvider.guidance(from: nil, geometry: geometry))
    }

    // MARK: Lenient members

    func testAPlaceIsKeptInsideTheRoute() async throws {
        let list = try await steps(
            "[" + step(at: "-50", maneuver: #""depart""#) + "," + step(at: "99999", maneuver: #""arrive""#) + "," + step(at: "20000", maneuver: #""u_turn""#) + "]"
        )
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list[0].maneuver, .depart)
        XCTAssertEqual(list[0].atMiles, 0, "Before the start reads as the start")
        XCTAssertEqual(list[1].atMiles, 12.5, accuracy: 1e-9, "Past the end reads as the end")
        XCTAssertEqual(list[2].atMiles, 12.5, accuracy: 1e-9)
        XCTAssertEqual(list.map(\.maneuver), [.depart, .arrive, .uTurn], "Steps at the same mile keep the order they came in")
    }

    func testStepsComeOutInRouteOrder() async throws {
        let list = try await steps(
            "[" + step(at: "16000", maneuver: #""turn_right""#, road: #""K Street""#) + ","
                + step(at: "0", maneuver: #""depart""#, road: #""Russell Blvd""#) + ","
                + step(at: "4800", maneuver: #""merge""#, road: #""US-50""#) + "]"
        )
        XCTAssertEqual(list.map(\.maneuver), [.depart, .merge, .turnRight])
        XCTAssertEqual(list.map(\.road), ["Russell Blvd", "US-50", "K Street"])
        XCTAssertEqual(list.count, 3)
        for (step, miles) in zip(list, [0.0, 3, 10]) {
            XCTAssertEqual(step.atMiles, miles, accuracy: 1e-9, "\(step.maneuver)")
        }
    }

    func testABlankRoadIsNoRoad() async throws {
        for road in [nil, #""""#, #""   ""#, "null", "12", "{}"] as [String?] {
            let list = try await steps("[" + step(road: road) + "]")
            XCTAssertEqual(list.count, 1, road ?? "missing")
            XCTAssertNil(list.first?.road, road ?? "missing")
            XCTAssertEqual(list.first?.maneuver, .turnLeft, road ?? "missing")
        }
        let list = try await steps("[" + step(road: #""  J Street ""#) + "]")
        XCTAssertEqual(list.first?.road, "J Street")
    }

    /// An answer built in code without guidance has none, so every existing call site reads
    /// as "no directions".
    func testAnAnswerWithoutGuidanceHasNone() {
        let answer = RouteAnswer(geometry: TestBackend.route(), traffic: nil)
        XCTAssertNil(answer.guidance)
    }
}
