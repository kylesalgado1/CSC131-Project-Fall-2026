import XCTest
@testable import WaitItOutUX

/// The optional `congestion` member of POST /route (Traffic Radar contract, section 2) and its
/// mapping into the engine's `RouteCongestion` in route miles. Missing, null or malformed
/// congestion is "not reported" and never costs the route answer. A zone that cannot be read
/// makes the whole congestion not reported, because a zone dropped on its own would leave its
/// stretch drawn as clear; the other members of a zone, and the roads, are read leniently.
///
/// The bodies here are written by hand from the contract and from the backend's fixture code
/// (`backend/scripts/fixture.ts`). They were not captured from a running server.
final class RadarWireTests: XCTestCase {
    private let clock = ManualWallClock(TestFixtures.date(2026, 10, 26, 7, 0))
    private let home = CommutePlaces.sample.home.coordinate
    private let campus = CommutePlaces.sample.campus.coordinate
    private let checked = TestFixtures.date(2026, 10, 26, 7, 20)

    /// A route of two points whose driving distance is 12.5 miles. The server measured its
    /// points as 20,000 metres, so 1,600 metres of offset are one route mile.
    private func body(congestion: String?, distanceMiles: String = "12.5", fallback: Bool? = false, source: String = "tomtom") -> String {
        let points = #"[{"lat":38.4,"lng":-121.3},{"lat":38.5,"lng":-121.4}]"#
        let member = congestion.map { #","congestion":"# + $0 } ?? ""
        let fallbackMember = fallback.map { #","fallback":"# + String($0) } ?? ""
        return #"{"points":"# + points + #","distanceMiles":"# + distanceMiles + #","source":""# + source + "\"" + fallbackMember + member + "}"
    }

    private func zone(
        id: String? = #""tt-1""#,
        start: String = "8000",
        end: String = "12000",
        severity: String = #""moderate""#,
        delay: String = "360",
        road: String = #""US-50 East""#,
        direction: String = #""east""#,
        kind: String = #""jam""#
    ) -> String {
        let idMember = id.map { #""id":"# + $0 + "," } ?? ""
        return "{" + idMember + #""startMeters":"# + start + #","endMeters":"# + end + #","severity":"# + severity
            + #","delaySeconds":"# + delay + #","roadName":"# + road + #","direction":"# + direction + #","kind":"# + kind + "}"
    }

    private func congestion(
        checkedAt: String? = nil,
        source: String = #""tomtom""#,
        length: String = "20000",
        zones: String? = "[]",
        roads: String? = "[]"
    ) -> String {
        var text = #"{"checkedAt":"# + (checkedAt ?? "\"" + TestBackend.iso(checked) + "\"") + #","source":"# + source + #","lengthMeters":"# + length
        if let zones {
            text += #","zones":"# + zones
        }
        if let roads {
            text += #","roads":"# + roads
        }
        return text + "}"
    }

    private func answer(_ body: String) async throws -> RouteAnswer {
        let provider = BackendRouteProvider(client: TestBackend.client(transport: ScriptedHTTPTransport(.http(status: 200, body: body)), clock: clock))
        return try await provider.routeAnswer(from: home, to: campus)
    }

    private func zones(_ list: String) async throws -> [CongestionZone] {
        let result = try await answer(body(congestion: congestion(zones: list)))
        return try XCTUnwrap(result.congestion, "The congestion is usable").zones
    }

    // MARK: Whole bodies

    /// One whole answer as the backend writes it with TomTom traffic: the route, the traffic
    /// reading the Map uses, and the congestion with two zones and the roads' names.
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
          "traffic": {"level": "heavy", "liveMinutes": 41.5, "freeFlowMinutes": 22, "checkedAt": "2026-10-26T14:20:00.000Z", "source": "tomtom"},
          "congestion": {
            "checkedAt": "2026-10-26T14:20:00.000Z",
            "source": "tomtom",
            "lengthMeters": 29934.2,
            "zones": [
              {"id": "TTI-4411", "startMeters": 6100.5, "endMeters": 9480.25, "severity": "moderate", "delaySeconds": 372, "roadName": "I-80 East", "direction": "east", "kind": "jam"},
              {"id": "road_work-21010-24300", "startMeters": 21010, "endMeters": 24300, "severity": "heavy", "delaySeconds": null, "roadName": "US-50 East", "direction": "east", "kind": "road_work"}
            ],
            "roads": [
              {"startMeters": 0, "endMeters": 14967.1, "name": "I-80 East"},
              {"startMeters": 14967.1, "endMeters": 29934.2, "name": "US-50 East"}
            ]
          }
        }
        """
        let result = try await answer(body)
        XCTAssertEqual(result.geometry.points.count, 4)
        XCTAssertEqual(result.geometry.distanceMiles, 18.6)
        XCTAssertEqual(result.traffic?.level, .heavy, "The Map's reading is still read")

        let congestion = try XCTUnwrap(result.congestion)
        XCTAssertEqual(congestion.origin, .tomTom)
        XCTAssertEqual(congestion.checkedAt, checked)
        XCTAssertEqual(congestion.zones.count, 2)
        let milesPerMeter = 18.6 / 29_934.2

        let first = congestion.zones[0]
        XCTAssertEqual(first.id, "TTI-4411")
        XCTAssertEqual(first.startMiles, 6_100.5 * milesPerMeter, accuracy: 1e-9)
        XCTAssertEqual(first.endMiles, 9_480.25 * milesPerMeter, accuracy: 1e-9)
        XCTAssertEqual(first.severity, .moderate)
        XCTAssertEqual(first.delayMinutes, 6.2)
        XCTAssertEqual(first.roadName, "I-80 East")
        XCTAssertEqual(first.direction, .east)
        XCTAssertEqual(first.kind, .jam)

        let second = congestion.zones[1]
        XCTAssertEqual(second.id, "road_work-21010-24300")
        XCTAssertEqual(second.startMiles, 21_010 * milesPerMeter, accuracy: 1e-9)
        XCTAssertEqual(second.endMiles, 24_300 * milesPerMeter, accuracy: 1e-9)
        XCTAssertEqual(second.severity, .heavy)
        XCTAssertNil(second.delayMinutes, "A null delay is no delay")
        XCTAssertEqual(second.kind, .roadWork)

        XCTAssertEqual(congestion.roads.count, 2)
        XCTAssertEqual(congestion.roads[0].name, "I-80 East")
        XCTAssertEqual(congestion.roads[0].startMiles, 0)
        XCTAssertEqual(congestion.roads[0].endMiles, 9.3, accuracy: 1e-9)
        XCTAssertEqual(congestion.roads[1].name, "US-50 East")
        XCTAssertEqual(congestion.roads[1].endMiles, 18.6, accuracy: 1e-9)
        XCTAssertEqual(congestion.roadName(atMile: 12), "US-50 East")
    }

    /// The fixture server's shape: source "fixture", ids named after kind and offsets, no road
    /// names, and a zone without a delay or a name. Fixture data is never called live.
    func testTheFixtureShapeIsMappedAndKeepsItsFixtureOrigin() async throws {
        let body = """
        {"points":[{"lat":38.5449,"lng":-121.7405},{"lat":38.5527,"lng":-121.5819},{"lat":38.5605,"lng":-121.4234}],"distanceMiles":17.2,"source":"fixture","fallback":false,"traffic":{"level":"moderate","liveMinutes":33,"freeFlowMinutes":25,"checkedAt":"2026-10-26T14:20:00.000Z","source":"fixture"},"congestion":{"checkedAt":"2026-10-26T14:20:00.000Z","source":"fixture","lengthMeters":27650,"zones":[{"id":"jam-5530-8295","startMeters":5530,"endMeters":8295,"severity":"moderate","delaySeconds":360,"roadName":"US-50 East","direction":"east","kind":"jam"},{"id":"jam-19355-22120","startMeters":19355,"endMeters":22120,"severity":"heavy","delaySeconds":null,"roadName":null,"direction":"east","kind":"jam"}],"roads":[]}}
        """
        let result = try await answer(body)
        XCTAssertTrue(result.geometry.isFixture)
        let congestion = try XCTUnwrap(result.congestion)
        XCTAssertEqual(congestion.origin, .fixture)
        XCTAssertEqual(congestion.checkedAt, checked)
        XCTAssertEqual(congestion.roads, [])
        XCTAssertEqual(congestion.zones.map(\.id), ["jam-5530-8295", "jam-19355-22120"])
        XCTAssertEqual(congestion.zones[0].startMiles, 0.2 * 17.2, accuracy: 1e-9)
        XCTAssertEqual(congestion.zones[0].endMiles, 0.3 * 17.2, accuracy: 1e-9)
        XCTAssertEqual(congestion.zones[0].delayMinutes, 6)
        XCTAssertEqual(congestion.zones[1].startMiles, 0.7 * 17.2, accuracy: 1e-9)
        XCTAssertEqual(congestion.zones[1].endMiles, 0.8 * 17.2, accuracy: 1e-9)
        XCTAssertNil(congestion.zones[1].delayMinutes)
        XCTAssertNil(congestion.zones[1].roadName)
        XCTAssertEqual(
            RadarPresentation.Source(congestion).note { _ in "7:20 AM" },
            RadarText.fixtureSourceNote(checkedTime: "7:20 AM"),
            "The note names the fixture, never live traffic"
        )
    }

    // MARK: Not reported

    func testMissingAndNullCongestionAreNotReported() async throws {
        let missing = try await answer(body(congestion: nil))
        XCTAssertNil(missing.congestion)
        XCTAssertEqual(missing.geometry.distanceMiles, 12.5)
        let null = try await answer(body(congestion: "null"))
        XCTAssertNil(null.congestion)
        XCTAssertEqual(null.geometry.distanceMiles, 12.5)
    }

    func testCongestionThatIsNoObjectNeverCostsTheRoute() async throws {
        for garbage in [#""soon""#, "[]", "7", "true", "{}"] {
            let result = try await answer(body(congestion: garbage))
            XCTAssertNil(result.congestion, garbage)
            XCTAssertEqual(result.geometry.points.count, 2, garbage)
            XCTAssertEqual(result.geometry.distanceMiles, 12.5, garbage)
        }
    }

    func testAnEmptyListOfZonesIsConfirmedClearNotUnknown() async throws {
        let result = try await answer(body(congestion: congestion(zones: "[]")))
        let reported = try XCTUnwrap(result.congestion, "Asked and nothing found is an answer")
        XCTAssertEqual(reported.zones, [])
        XCTAssertEqual(reported.checkedAt, checked)
        XCTAssertEqual(RadarTraffic.resolve(reasons: [], congestion: reported), .known(reported))
    }

    func testAFallbackRouteNeverCarriesCongestion() async throws {
        let result = try await answer(body(congestion: congestion(zones: "[" + zone() + "]"), fallback: true, source: "osrm"))
        XCTAssertTrue(result.geometry.isFallback)
        XCTAssertNil(result.congestion, "A fallback route's traffic was not considered")
    }

    /// An answer that does not say whether its route is a fallback route, as an older server
    /// writes it, leaves the traffic unsaid. The route itself is read as before.
    func testAnAnswerThatDoesNotSayWhetherItIsAFallbackIsNotReported() async throws {
        let result = try await answer(body(congestion: congestion(zones: "[" + zone() + "]"), fallback: nil))
        XCTAssertNil(result.congestion, "Without the fallback member the traffic is not reported")
        XCTAssertFalse(result.geometry.isFallback, "The Map reads the route as it did")
        XCTAssertEqual(result.geometry.distanceMiles, 12.5)
        XCTAssertEqual(result.geometry.points.count, 2)

        let said = try await answer(body(congestion: congestion(zones: "[" + zone() + "]"), fallback: false))
        XCTAssertEqual(said.congestion?.zones.map(\.id), ["tt-1"], "The same answer with the member is read")
    }

    func testAnUnreadableCheckTimeOrSourceIsNotReported() async throws {
        let zones = "[" + zone() + "]"
        for checkedAt in [#""yesterday""#, "null", "1793040000", #""""#] {
            let result = try await answer(body(congestion: congestion(checkedAt: checkedAt, zones: zones)))
            XCTAssertNil(result.congestion, checkedAt)
            XCTAssertEqual(result.geometry.distanceMiles, 12.5)
        }
        for source in [#""here""#, #""TomTom""#, #""Fixture""#, "null", "5", #""""#] {
            let result = try await answer(body(congestion: congestion(source: source, zones: zones)))
            XCTAssertNil(result.congestion, source)
        }
    }

    func testALengthThatIsNoLengthIsNotReported() async throws {
        let zones = "[" + zone() + "]"
        for length in ["0", "-20000", "null", #""20000""#, "1e999"] {
            let result = try await answer(body(congestion: congestion(length: length, zones: zones)))
            XCTAssertNil(result.congestion, length)
            XCTAssertEqual(result.geometry.points.count, 2, length)
        }
    }

    func testADrivingDistanceOfNothingIsNotReported() async throws {
        let result = try await answer(body(congestion: congestion(zones: "[" + zone() + "]"), distanceMiles: "0"))
        XCTAssertNil(result.congestion, "Without a driving distance no offset can become a route mile")
        XCTAssertEqual(result.geometry.points.count, 2, "The route answer itself is as it was")
    }

    func testZonesThatAreNoListAreNotReported() async throws {
        for zones in [nil, "null", "{}", #""none""#, "3"] as [String?] {
            let result = try await answer(body(congestion: congestion(zones: zones)))
            XCTAssertNil(result.congestion, zones ?? "missing")
            XCTAssertEqual(result.geometry.distanceMiles, 12.5)
        }
    }

    func testMissingRoadsAreNoRoadNames() async throws {
        let zones = "[" + zone() + "]"
        for roads in [nil, "null", "{}", #""none""#] as [String?] {
            let result = try await answer(body(congestion: congestion(zones: zones, roads: roads)))
            let reported = try XCTUnwrap(result.congestion, roads ?? "missing")
            XCTAssertEqual(reported.roads, [])
            XCTAssertEqual(reported.zones.count, 1)
        }
    }

    // MARK: A zone that cannot be read

    /// One entry that is no zone makes the whole congestion not reported: with it dropped, the
    /// stretch it stood for would be drawn as clear. The route is never lost with it.
    func testAnEntryThatIsNoZoneMakesTheWholeCongestionNotReported() async throws {
        for entry in ["null", "7", "\"x\"", "[]", "{}", "true"] {
            for list in ["[" + entry + "," + zone() + "]", "[" + zone() + "," + entry + "]", "[" + entry + "]"] {
                let result = try await answer(body(congestion: congestion(zones: list)))
                XCTAssertNil(result.congestion, list)
                XCTAssertEqual(result.geometry.distanceMiles, 12.5, list)
                XCTAssertEqual(result.geometry.points.count, 2, list)
            }
        }
    }

    // MARK: Lenient members

    func testOffsetsAreKeptInsideTheRoute() async throws {
        let list = try await zones("[" + zone(id: #""before""#, start: "-500", end: "1600") + "," + zone(id: #""after""#, start: "16000", end: "99999") + "]")
        XCTAssertEqual(list.map(\.id), ["before", "after"])
        XCTAssertEqual(list[0].startMiles, 0)
        XCTAssertEqual(list[0].endMiles, 1, accuracy: 1e-9)
        XCTAssertEqual(list[1].startMiles, 10, accuracy: 1e-9)
        XCTAssertEqual(list[1].endMiles, 12.5, accuracy: 1e-9)
    }

    /// A zone whose stretch is empty, reversed, wholly outside the route, or not two numbers
    /// cannot be placed, and one zone that cannot be placed makes the whole answer not reported.
    func testAZoneThatCannotBePlacedMakesTheWholeCongestionNotReported() async throws {
        let unplaceable = [
            zone(id: #""empty""#, start: "4000", end: "4000"),
            zone(id: #""reversed""#, start: "9000", end: "8000"),
            zone(id: #""past-the-end""#, start: "20000", end: "26000"),
            zone(id: #""before-the-start""#, start: "-900", end: "-100"),
            zone(id: #""no-start""#, start: "null"),
            zone(id: #""text-end""#, end: #""12000""#),
            zone(id: #""no-number""#, start: "1e999")
        ]
        for bad in unplaceable {
            let result = try await answer(body(congestion: congestion(zones: "[" + zone(id: #""kept""#) + "," + bad + "]")))
            XCTAssertNil(result.congestion, bad)
            XCTAssertEqual(result.geometry.distanceMiles, 12.5, bad)
        }
        let list = try await zones("[" + zone(id: #""kept""#) + "]")
        XCTAssertEqual(list.map(\.id), ["kept"], "The same answer without the bad zone is read")
    }

    /// The app never guesses a severity, and it never drops the zone either.
    func testAZoneWithoutAUsableSeverityMakesTheWholeCongestionNotReported() async throws {
        for severity in [#""light""#, #""Heavy""#, "null", "2", #""""#] {
            let list = "[" + zone(id: #""bad""#, severity: severity) + "," + zone(id: #""kept""#, severity: #""heavy""#) + "]"
            let result = try await answer(body(congestion: congestion(zones: list)))
            XCTAssertNil(result.congestion, severity)
            XCTAssertEqual(result.geometry.points.count, 2, severity)
        }
        let list = try await zones("[" + zone(id: #""kept""#, severity: #""heavy""#) + "]")
        XCTAssertEqual(list.first?.severity, .heavy)
    }

    func testADelayOfZeroOrLessOrNoNumberIsNoDelay() async throws {
        for delay in ["0", "-30", "null", #""360""#, "1e999"] {
            let list = try await zones("[" + zone(delay: delay) + "]")
            XCTAssertEqual(list.count, 1, delay)
            XCTAssertNil(list.first?.delayMinutes, delay)
        }
        let list = try await zones("[" + zone(delay: "90") + "]")
        XCTAssertEqual(list.first?.delayMinutes, 1.5)
    }

    func testABlankRoadNameIsNoName() async throws {
        for road in [#""""#, #""   ""#, "null", "12"] {
            let list = try await zones("[" + zone(road: road) + "]")
            XCTAssertEqual(list.count, 1, road)
            XCTAssertNil(list.first?.roadName, road)
        }
        let list = try await zones("[" + zone(road: #""  J Street ""#) + "]")
        XCTAssertEqual(list.first?.roadName, "J Street")
    }

    func testAnUnknownDirectionIsNoDirectionAndAnUnknownKindIsOther() async throws {
        for (spelling, expected) in [(#""north""#, CompassDirection.north), (#""east""#, .east), (#""south""#, .south), (#""west""#, .west)] {
            let list = try await zones("[" + zone(direction: spelling) + "]")
            XCTAssertEqual(list.first?.direction, expected, spelling)
        }
        for direction in [#""northeast""#, #""East""#, "null", "90"] {
            let list = try await zones("[" + zone(direction: direction) + "]")
            XCTAssertEqual(list.count, 1, direction)
            XCTAssertNil(list.first?.direction, direction)
        }
        for (spelling, expected) in [(#""jam""#, CongestionKind.jam), (#""road_work""#, .roadWork), (#""closure""#, .closure), (#""other""#, .other)] {
            let list = try await zones("[" + zone(kind: spelling) + "]")
            XCTAssertEqual(list.first?.kind, expected, spelling)
        }
        for kind in [#""accident""#, #""Jam""#, "null", "4"] {
            let list = try await zones("[" + zone(kind: kind) + "]")
            XCTAssertEqual(list.first?.kind, .other, kind)
        }
    }

    func testAZoneWithoutAnIdIsNamedAfterItsOffsets() async throws {
        let list = try await zones(
            "[" + [
                zone(id: nil, start: "8000.4", end: "11999.6"),
                zone(id: #""  ""#, start: "-250", end: "1600"),
                zone(id: "null", start: "16000", end: "99999"),
                zone(id: "17", start: "13000", end: "14000")
            ].joined(separator: ",") + "]"
        )
        XCTAssertEqual(
            list.map(\.id),
            ["zone-0-1600", "zone-8000-12000", "zone-13000-14000", "zone-16000-20000"],
            "Named after the offsets kept inside the route, rounded to whole metres"
        )
    }

    func testZonesAndRoadsComeOutInRouteOrder() async throws {
        let zones = "[" + zone(id: #""later""#, start: "12000", end: "16000") + "," + zone(id: #""sooner""#, start: "1600", end: "3200") + "]"
        let roads = #"[{"startMeters":10000,"endMeters":20000,"name":"I-80 East"},{"startMeters":0,"endMeters":10000,"name":"J Street"},{"startMeters":0,"endMeters":10000,"name":" "},{"startMeters":5,"endMeters":1,"name":"Backwards"},null,"x"]"#
        let result = try await answer(body(congestion: congestion(zones: zones, roads: roads)))
        let reported = try XCTUnwrap(result.congestion)
        XCTAssertEqual(reported.zones.map(\.id), ["sooner", "later"])
        XCTAssertEqual(reported.roads.map(\.name), ["J Street", "I-80 East"], "A blank or reversed road is dropped")
        XCTAssertEqual(reported.roads.first?.endMiles ?? -1, 6.25, accuracy: 1e-9)
    }
}
