import Foundation
import XCTest
@testable import TomTomKit

extension Fixtures {
    /// The Incident Details v5 shape as the design brief records it from TomTom's reference
    /// (docs.tomtom.com/traffic-api/documentation/tomtom-maps/v1/traffic-incidents/incident-details): the property
    /// names, the GeoJSON `[longitude, latitude]` order, and the `LineString` and `Point` geometry types. No real
    /// request was made and every value is synthetic. The elements are, in order: a jam on a LineString, a road
    /// closure on a Point, an incident whose optional fields are null or missing, and eleven the parser must drop
    /// alone (plus two that are not objects).
    static let incidentsSuccess = """
    {
      "incidents": [
        {
          "type": "Feature",
          "geometry": { "type": "LineString", "coordinates": [[-121.40, 38.50], [-121.41, 38.51], [-121.42, 38.52]] },
          "properties": {
            "id": "synthetic-jam-1",
            "iconCategory": 6,
            "magnitudeOfDelay": 2,
            "events": [
              { "description": "", "code": 0, "iconCategory": 0 },
              { "description": "Stationary traffic", "code": 101, "iconCategory": 6 }
            ],
            "from": "Exit 5",
            "to": "Exit 9",
            "length": 3200.0,
            "delay": 240,
            "roadNumbers": ["I-80", "  ", "US-50"],
            "timeValidity": "present",
            "somethingNew": { "nested": true }
          }
        },
        {
          "type": "Feature",
          "geometry": { "type": "Point", "coordinates": [-121.37, 38.41] },
          "properties": {
            "id": "synthetic-closure-1",
            "iconCategory": 8,
            "magnitudeOfDelay": 4,
            "events": [{ "description": "Closed", "code": 401, "iconCategory": 8 }],
            "from": "Elm St",
            "to": null,
            "length": 120,
            "roadNumbers": ["SR-99"]
          }
        },
        {
          "type": "Feature",
          "geometry": { "type": "Point", "coordinates": [-121.30, 38.45, 12.5] },
          "properties": {
            "magnitudeOfDelay": null, "iconCategory": null, "events": null, "from": null, "to": null,
            "length": null, "delay": null, "roadNumbers": null
          }
        },
        { "type": "Feature", "geometry": null, "properties": { "id": "dropped-null-geometry", "magnitudeOfDelay": 3 } },
        { "type": "Feature", "properties": { "id": "dropped-no-geometry", "magnitudeOfDelay": 3 } },
        { "type": "Feature", "geometry": { "type": "LineString", "coordinates": [] }, "properties": { "id": "dropped-empty-line" } },
        { "type": "Feature", "geometry": { "type": "Point", "coordinates": [] }, "properties": { "id": "dropped-empty-point" } },
        { "type": "Feature", "geometry": { "type": "Polygon", "coordinates": [[[-121.3, 38.4], [-121.3, 38.5], [-121.2, 38.5]]] }, "properties": { "id": "dropped-polygon" } },
        { "type": "Feature", "geometry": { "type": "Point", "coordinates": [38.5, -121.4] }, "properties": { "id": "dropped-swapped-order" } },
        { "type": "Feature", "geometry": { "type": "Point", "coordinates": [-121.4, 38.5] }, "properties": { "id": "dropped-magnitude-9", "magnitudeOfDelay": 9 } },
        { "type": "Feature", "geometry": { "type": "Point", "coordinates": [-121.4, 38.5] }, "properties": { "id": "dropped-negative-delay", "magnitudeOfDelay": 1, "delay": -5 } },
        { "type": "Feature", "geometry": { "type": "Point", "coordinates": [-121.4, 38.5] }, "properties": { "id": "dropped-text-length", "length": "long" } },
        { "type": "Feature", "geometry": { "type": "Point", "coordinates": [-121.4, 38.5] }, "properties": { "id": "dropped-fractional-magnitude", "magnitudeOfDelay": 1.5 } },
        "not an incident",
        7
      ]
    }
    """

    /// A one-incident answer with `properties` and a Point at the given coordinates.
    static func incidents(properties: String, coordinates: String = "[-121.4, 38.5]") -> String {
        """
        { "incidents": [ { "type": "Feature", "geometry": { "type": "Point", "coordinates": \(coordinates) }, "properties": { \(properties) } } ] }
        """
    }

    /// `count` Point incidents with distinct ids; every `severeEvery`-th one is major, the rest minor.
    static func manyIncidents(_ count: Int, severeEvery: Int) -> String {
        let items = (0..<count).map { index -> String in
            let magnitude = index % severeEvery == severeEvery - 1 ? 3 : 1
            return """
            { "type": "Feature", "geometry": { "type": "Point", "coordinates": [-121.4, 38.5] }, \
            "properties": { "id": "n\(index)", "magnitudeOfDelay": \(magnitude) } }
            """
        }
        return "{ \"incidents\": [\(items.joined(separator: ","))] }"
    }

    /// One LineString incident with `count` points along a straight line.
    static func incidentWithPoints(_ count: Int) -> String {
        let points = (0..<count).map { "[\(-121.4 + 0.1 * Double($0) / Double(max(count - 1, 1))), 38.5]" }.joined(separator: ",")
        return """
        { "incidents": [ { "type": "Feature", "geometry": { "type": "LineString", "coordinates": [\(points)] }, "properties": { "id": "long", "magnitudeOfDelay": 1 } } ] }
        """
    }

    /// The documented error structure with TomTom's `detailedError` (synthetic message).
    static let trafficForbidden = """
    {"detailedError":{"code":"Forbidden","message":"Key not valid for this request"}}
    """
}

extension XCTestCase {
    func sampleTrafficQuery(radiusMiles: Double = 15) throws -> TrafficQuery {
        try XCTUnwrap(TrafficQuery(center: try XCTUnwrap(Sample.home), radiusMiles: radiusMiles))
    }
}

final class TrafficBoundingBoxTests: XCTestCase {
    func testScalesLongitudeByTheCosineOfLatitude() throws {
        // 10 km: one degree of latitude is 111.195 km on the 6,371 km sphere.
        let degrees = 10_000 / 6_371_000.0 * 180 / .pi
        let equator = try XCTUnwrap(TrafficBoundingBox.around(try XCTUnwrap(GeoCoordinate(latitude: 0, longitude: 10)), radiusMeters: 10_000))
        XCTAssertEqual(equator.maxLatitude - equator.minLatitude, 2 * degrees, accuracy: 1e-12)
        XCTAssertEqual(equator.maxLongitude - equator.minLongitude, 2 * degrees, accuracy: 1e-12)

        let sixty = try XCTUnwrap(TrafficBoundingBox.around(try XCTUnwrap(GeoCoordinate(latitude: 60, longitude: 10)), radiusMeters: 10_000))
        XCTAssertEqual(sixty.maxLatitude - sixty.minLatitude, 2 * degrees, accuracy: 1e-12)
        XCTAssertEqual(sixty.maxLongitude - sixty.minLongitude, 4 * degrees, accuracy: 1e-9, "At 60 degrees a degree of longitude is half as long")
        XCTAssertEqual((sixty.minLongitude + sixty.maxLongitude) / 2, 10, accuracy: 1e-12)
        XCTAssertEqual((sixty.minLatitude + sixty.maxLatitude) / 2, 60, accuracy: 1e-12)
    }

    func testSacramentoBoxMatchesTheEastWestSouthNorthOrderAndSize() throws {
        let box = try XCTUnwrap(TrafficBoundingBox.around(try XCTUnwrap(Sample.home), radiusMeters: 15 * TrafficQuery.metersPerMile))
        let latitudeDelta = 15 * TrafficQuery.metersPerMile / 6_371_000.0 * 180 / .pi
        XCTAssertEqual(box.minLatitude, 38.4088 - latitudeDelta, accuracy: 1e-12)
        XCTAssertEqual(box.maxLatitude, 38.4088 + latitudeDelta, accuracy: 1e-12)
        XCTAssertEqual(box.maxLongitude + 121.3716, (latitudeDelta / cos(38.4088 * .pi / 180)), accuracy: 1e-9)
        XCTAssertLessThan(box.minLongitude, box.maxLongitude)
        XCTAssertEqual(box.areaSquareKilometers, 2_300, accuracy: 120, "A 15 mile square is about 2,300 square kilometers")
        let parts = box.parameterValue.split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(parts.count, 4)
        XCTAssertEqual(parts[0], box.minLongitude, accuracy: 1e-6)
        XCTAssertEqual(parts[1], box.minLatitude, accuracy: 1e-6)
        XCTAssertEqual(parts[2], box.maxLongitude, accuracy: 1e-6)
        XCTAssertEqual(parts[3], box.maxLatitude, accuracy: 1e-6)
    }

    func testAreaOfTheAppsRadiiStaysFarUnderTheDocumentedCapAtAnyAllowedLatitude() throws {
        for latitude in [0.0, 38.4, 60, 80, 85] {
            let center = try XCTUnwrap(GeoCoordinate(latitude: latitude, longitude: 0))
            let box = try XCTUnwrap(TrafficBoundingBox.around(center, radiusMeters: 15 * TrafficQuery.metersPerMile), "\(latitude)")
            XCTAssertLessThan(box.areaSquareKilometers, 2_500, "\(latitude)")
        }
    }

    func testRefusesAreasNearTheDocumentedCap() throws {
        let equator = try XCTUnwrap(GeoCoordinate(latitude: 0, longitude: 0))
        XCTAssertNotNil(TrafficBoundingBox.around(equator, radiusMeters: 47_000), "8,800 km2 is under the limit")
        XCTAssertNil(TrafficBoundingBox.around(equator, radiusMeters: 48_000), "9,200 km2 is within 10 % of the documented maximum")
        XCTAssertNil(TrafficBoundingBox.around(equator, radiusMeters: 50_000), "10,000 km2 is the documented maximum")
        XCTAssertLessThan(TrafficBoundingBox.maximumAreaSquareKilometers, TrafficBoundingBox.documentedMaximumAreaSquareKilometers)
        XCTAssertNil(TrafficQuery(center: equator, radiusMeters: 48_000))
    }

    func testRefusesUnusableRadii() throws {
        let center = try XCTUnwrap(Sample.home)
        for radius in [0, -1, .nan, .infinity, -.infinity] as [Double] {
            XCTAssertNil(TrafficBoundingBox.around(center, radiusMeters: radius), "\(radius)")
            XCTAssertNil(TrafficQuery(center: center, radiusMeters: radius), "\(radius)")
        }
        XCTAssertNil(TrafficQuery(center: center, radiusMiles: 0))
        XCTAssertNil(TrafficQuery(center: center, radiusMiles: .nan))
    }

    func testClampsAtTheAntimeridianAndRefusesNearThePoles() throws {
        let east = try XCTUnwrap(GeoCoordinate(latitude: 10, longitude: 179.95))
        let box = try XCTUnwrap(TrafficBoundingBox.around(east, radiusMeters: 24_000))
        XCTAssertEqual(box.maxLongitude, 180)
        XCTAssertGreaterThan(box.minLongitude, 179)
        let west = try XCTUnwrap(GeoCoordinate(latitude: 10, longitude: -179.95))
        XCTAssertEqual(try XCTUnwrap(TrafficBoundingBox.around(west, radiusMeters: 24_000)).minLongitude, -180)

        XCTAssertNotNil(TrafficBoundingBox.around(try XCTUnwrap(GeoCoordinate(latitude: 85, longitude: 0)), radiusMeters: 24_000))
        XCTAssertNil(TrafficBoundingBox.around(try XCTUnwrap(GeoCoordinate(latitude: 88, longitude: 0)), radiusMeters: 24_000))
        XCTAssertNil(TrafficBoundingBox.around(try XCTUnwrap(GeoCoordinate(latitude: -90, longitude: 0)), radiusMeters: 24_000))
        let south = try XCTUnwrap(TrafficBoundingBox.around(try XCTUnwrap(GeoCoordinate(latitude: -85, longitude: 0)), radiusMeters: 24_000))
        XCTAssertLessThan(south.minLatitude, south.maxLatitude)
    }

    func testMilesAreConvertedExactly() throws {
        let query = try sampleTrafficQuery(radiusMiles: 10)
        XCTAssertEqual(query.radiusMeters, 16_093.44, accuracy: 1e-9)
        XCTAssertEqual(TrafficQuery(center: try XCTUnwrap(Sample.home), radiusMeters: 16_093.44), query)
    }
}

final class TrafficRequestTests: XCTestCase {
    func testBuildsTheDocumentedIncidentDetailsURL() throws {
        let client = TomTomTrafficClient(transport: StubTransport([]))
        let center = try XCTUnwrap(GeoCoordinate(latitude: 0, longitude: 0))
        let query = try XCTUnwrap(TrafficQuery(center: center, radiusMeters: 10_000))
        let request = try XCTUnwrap(client.urlRequest(for: query, key: try sampleKey()))
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://api.tomtom.com/traffic/services/5/incidentDetails?key=\(Sample.keyText)"
                + "&bbox=-0.089932%2C-0.089932%2C0.089932%2C0.089932"
                + "&fields=%7Bincidents%7Btype%2Cgeometry%7Btype%2Ccoordinates%7D%2Cproperties%7Bid%2CiconCategory%2C"
                + "magnitudeOfDelay%2Cevents%7Bdescription%2Ccode%2CiconCategory%7D%2Cfrom%2Cto%2Clength%2Cdelay%2C"
                + "roadNumbers%2CtimeValidity%7D%7D%7D&language=en-US&timeValidityFilter=present"
        )
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.timeoutInterval, 15)
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
    }

    func testQueryValuesDecodeBackToTheDocumentedOnes() throws {
        let client = TomTomTrafficClient(transport: StubTransport([]))
        let query = try sampleTrafficQuery()
        let url = try XCTUnwrap(client.urlRequest(for: query, key: try sampleKey())?.url)
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        XCTAssertEqual(items.map(\.name), ["key", "bbox", "fields", "language", "timeValidityFilter"])
        XCTAssertEqual(value("key"), Sample.keyText)
        XCTAssertEqual(value("language"), "en-US")
        XCTAssertEqual(value("timeValidityFilter"), "present")
        XCTAssertEqual(
            value("fields"),
            "{incidents{type,geometry{type,coordinates},properties{id,iconCategory,magnitudeOfDelay,events{description,code,iconCategory},from,to,length,delay,roadNumbers,timeValidity}}}"
        )
        XCTAssertEqual(value("bbox"), query.boundingBox.parameterValue)
        let box = query.boundingBox
        let parts = try XCTUnwrap(value("bbox")).split(separator: ",").compactMap { Double($0) }
        XCTAssertEqual(parts.count, 4)
        XCTAssertEqual(parts, [box.minLongitude, box.minLatitude, box.maxLongitude, box.maxLatitude].map { ($0 * 1e6).rounded() / 1e6 })
        let text = url.absoluteString
        XCTAssertFalse(text.contains("{"), "Braces are percent-encoded")
        XCTAssertFalse(text.contains("}"))
        XCTAssertEqual(text.components(separatedBy: "key=").count, 2, "The key is sent once, as the key parameter")
    }

    func testCustomBaseURLKeepsItsPathPrefix() throws {
        let base = try XCTUnwrap(URL(string: "https://proxy.example.test/tomtom/"))
        let client = TomTomTrafficClient(transport: StubTransport([]), baseURL: base)
        let url = try XCTUnwrap(client.urlRequest(for: try sampleTrafficQuery(), key: try sampleKey())?.url?.absoluteString)
        XCTAssertTrue(url.hasPrefix("https://proxy.example.test/tomtom/traffic/services/5/incidentDetails?key="))
    }

    func testBaseURLWithoutHostBuildsNoRequestAndSendsNothing() async throws {
        let transport = StubTransport([])
        let client = TomTomTrafficClient(transport: transport, baseURL: try XCTUnwrap(URL(string: "relative/path")))
        XCTAssertNil(client.urlRequest(for: try sampleTrafficQuery(), key: try sampleKey()))
        let result = await client.incidents(in: try sampleTrafficQuery(), key: try sampleKey())
        XCTAssertEqual(result.failure, .invalidRequest(code: nil))
        XCTAssertTrue(transport.requests.isEmpty)
    }
}

final class TrafficResponseTests: XCTestCase {
    private func incidents(_ body: String) async throws -> [TrafficIncident] {
        let client = TomTomTrafficClient(transport: StubTransport(status: 200, body: body))
        return try await client.incidents(in: try sampleTrafficQuery(), key: try sampleKey()).get()
    }

    func testParsesTheDocumentedShapeAndDropsOnlyTheUnusableIncidents() async throws {
        let transport = StubTransport(status: 200, body: Fixtures.incidentsSuccess)
        let client = TomTomTrafficClient(transport: transport)
        let incidents = try await client.incidents(in: try sampleTrafficQuery(), key: try sampleKey()).get()
        XCTAssertEqual(incidents.map(\.id), ["synthetic-jam-1", "synthetic-closure-1", "incident-2"])
        XCTAssertEqual(transport.requests.count, 1)

        let jam = incidents[0]
        XCTAssertEqual(jam.magnitude, .moderate)
        XCTAssertEqual(jam.category, .jam)
        XCTAssertEqual(jam.delay, 240)
        XCTAssertEqual(jam.lengthInMeters, 3200)
        XCTAssertEqual(jam.roads, ["I-80", "US-50"])
        XCTAssertEqual(jam.from, "Exit 5")
        XCTAssertEqual(jam.to, "Exit 9")
        XCTAssertEqual(jam.eventDescription, "Stationary traffic", "The first non-empty description")
        XCTAssertFalse(jam.isClosure)
        // GeoJSON is [longitude, latitude]; the incident stores latitude first.
        XCTAssertEqual(jam.geometry, [
            try XCTUnwrap(GeoCoordinate(latitude: 38.50, longitude: -121.40)),
            try XCTUnwrap(GeoCoordinate(latitude: 38.51, longitude: -121.41)),
            try XCTUnwrap(GeoCoordinate(latitude: 38.52, longitude: -121.42))
        ])

        let closure = incidents[1]
        XCTAssertEqual(closure.magnitude, .undefined)
        XCTAssertTrue(closure.isClosure)
        XCTAssertEqual(closure.category, .roadClosed)
        XCTAssertEqual(closure.delay, 0, "A closure carries no delay")
        XCTAssertEqual(closure.lengthInMeters, 120)
        XCTAssertEqual(closure.from, "Elm St")
        XCTAssertNil(closure.to)
        XCTAssertEqual(closure.geometry, [try XCTUnwrap(GeoCoordinate(latitude: 38.41, longitude: -121.37))])
    }

    func testNullAndMissingFieldsTakeDefaultsInsteadOfFailingTheAnswer() async throws {
        let bare = try await incidents(Fixtures.incidentsSuccess)[2]
        XCTAssertEqual(bare.magnitude, .unknown)
        XCTAssertEqual(bare.category, .unknown)
        XCTAssertEqual(bare.delay, 0)
        XCTAssertNil(bare.lengthInMeters)
        XCTAssertEqual(bare.roads, [])
        XCTAssertNil(bare.from)
        XCTAssertNil(bare.to)
        XCTAssertNil(bare.eventDescription)
        XCTAssertEqual(bare.geometry, [try XCTUnwrap(GeoCoordinate(latitude: 38.45, longitude: -121.30))], "A third (altitude) number is ignored")

        let noProperties = try await incidents(#"{"incidents":[{"geometry":{"type":"Point","coordinates":[-121.4,38.5]}}]}"#)
        XCTAssertEqual(noProperties.count, 1)
        XCTAssertEqual(noProperties.first?.magnitude, .unknown)
        XCTAssertEqual(noProperties.first?.id, "incident-0")
    }

    func testEmptyIncidentListIsASuccessNotAFailure() async throws {
        let none = try await incidents(#"{"incidents":[]}"#)
        XCTAssertEqual(none, [])
        let extra = try await incidents(#"{"incidents":[],"formatVersion":"5","somethingNew":1}"#)
        XCTAssertEqual(extra, [])
    }

    func testEveryDocumentedMagnitudeAndCategory() async throws {
        let magnitudes: [(Int, TrafficMagnitude)] = [(0, .unknown), (1, .minor), (2, .moderate), (3, .major), (4, .undefined)]
        for (number, expected) in magnitudes {
            let parsed = try await incidents(Fixtures.incidents(properties: "\"id\": \"m\", \"magnitudeOfDelay\": \(number)"))
            XCTAssertEqual(parsed.first?.magnitude, expected, "\(number)")
        }
        let categories: [(Int, TrafficIncidentCategory)] = [
            (0, .unknown), (1, .accident), (2, .fog), (3, .dangerousConditions), (4, .rain), (5, .ice), (6, .jam),
            (7, .laneClosed), (8, .roadClosed), (9, .roadWorks), (10, .wind), (11, .flooding), (14, .brokenDownVehicle),
            (12, .unknown), (99, .unknown)
        ]
        for (number, expected) in categories {
            let parsed = try await incidents(Fixtures.incidents(properties: "\"id\": \"c\", \"iconCategory\": \(number)"))
            XCTAssertEqual(parsed.first?.category, expected, "\(number)")
        }
        let fromEvent = try await incidents(Fixtures.incidents(properties: "\"id\": \"c\", \"events\": [{\"description\": \"Fog patch\", \"iconCategory\": 2}]"))
        XCTAssertEqual(fromEvent.first?.category, .fog, "The event's category stands in when the incident has none")
    }

    func testOutOfRangeNumbersRejectOnlyTheirIncident() async throws {
        let bad = [
            "\"magnitudeOfDelay\": 5", "\"magnitudeOfDelay\": -1", "\"magnitudeOfDelay\": 2.5", "\"magnitudeOfDelay\": \"2\"",
            "\"magnitudeOfDelay\": 1e999",
            "\"delay\": -1", "\"delay\": 86400", "\"delay\": 1e999", "\"delay\": \"soon\"",
            "\"length\": -10", "\"length\": 2000000", "\"length\": [1]"
        ]
        for properties in bad {
            let body = """
            { "incidents": [
              { "geometry": { "type": "Point", "coordinates": [-121.4, 38.5] }, "properties": { "id": "bad", \(properties) } },
              { "geometry": { "type": "Point", "coordinates": [-121.4, 38.5] }, "properties": { "id": "good", "magnitudeOfDelay": 1 } }
            ] }
            """
            let parsed = try await incidents(body)
            XCTAssertEqual(parsed.map(\.id), ["good"], properties)
        }
        let edges = try await incidents(Fixtures.incidents(properties: "\"id\": \"edge\", \"magnitudeOfDelay\": 0, \"delay\": 86399, \"length\": 1000000"))
        XCTAssertEqual(edges.first?.delay, 86_399)
        XCTAssertEqual(edges.first?.lengthInMeters, 1_000_000)
    }

    func testCoordinatesOutOfRangeAreDroppedPointByPoint() async throws {
        let body = """
        { "incidents": [ { "geometry": { "type": "LineString", "coordinates": [[-121.4, 38.5], [-121.4, 95], [200, 38.5], [-121.3], ["x", 1], null, [-121.2, 38.6]] },
                           "properties": { "id": "partial", "magnitudeOfDelay": 3 } } ] }
        """
        let parsed = try await incidents(body)
        XCTAssertEqual(parsed.first?.geometry, [
            try XCTUnwrap(GeoCoordinate(latitude: 38.5, longitude: -121.4)),
            try XCTUnwrap(GeoCoordinate(latitude: 38.6, longitude: -121.2))
        ])
        let none = try await incidents(Fixtures.incidents(properties: "\"id\": \"x\"", coordinates: "[-121.4, 95]"))
        XCTAssertEqual(none, [], "No usable point: no incident")
    }

    func testTextIsTrimmedAndBounded() async throws {
        let long = String(repeating: "x", count: 500)
        let parsed = try await incidents(Fixtures.incidents(properties: """
        "id": "t", "from": "  Exit 5  ", "to": "   ", "roadNumbers": ["A1", "A2", "A3", "A4", "A5", "A6", 7, null],
        "events": [{ "description": "\(long)" }]
        """))
        let incident = try XCTUnwrap(parsed.first)
        XCTAssertEqual(incident.from, "Exit 5")
        XCTAssertNil(incident.to)
        XCTAssertEqual(incident.roads, ["A1", "A2", "A3", "A4", "A5"])
        XCTAssertEqual(incident.eventDescription?.count, TrafficIncident.maximumTextLength)
    }

    func testRepeatedIdKeepsTheFirst() async throws {
        let body = """
        { "incidents": [
          { "geometry": { "type": "Point", "coordinates": [-121.4, 38.5] }, "properties": { "id": "same", "magnitudeOfDelay": 1 } },
          { "geometry": { "type": "Point", "coordinates": [-121.3, 38.5] }, "properties": { "id": "same", "magnitudeOfDelay": 3 } }
        ] }
        """
        let parsed = try await incidents(body)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed.first?.magnitude, .minor)
    }

    func testKeepsAtMostFiveHundredIncidentsAndTheMostSeriousOnes() async throws {
        XCTAssertEqual(TrafficIncident.maximumIncidents, 500)
        let under = try await incidents(Fixtures.manyIncidents(500, severeEvery: 10))
        XCTAssertEqual(under.count, 500)
        // 800 incidents, every 4th major: 200 major ones all fit, and the rest are the first minor ones.
        let over = try await incidents(Fixtures.manyIncidents(800, severeEvery: 4))
        XCTAssertEqual(over.count, 500)
        XCTAssertEqual(over.filter { $0.magnitude == .major }.count, 200)
        XCTAssertEqual(over.map(\.id), over.map(\.id).sorted { Int($0.dropFirst()) ?? 0 < Int($1.dropFirst()) ?? 0 }, "Answer order is kept")
        XCTAssertTrue(over.contains { $0.id == "n3" }, "A major incident from the start is kept")
        XCTAssertTrue(over.contains { $0.id == "n799" }, "So is one from the end, which a plain prefix would drop")
        XCTAssertTrue(over.contains { $0.id == "n0" })
        XCTAssertFalse(over.contains { $0.id == "n798" }, "A late minor one is the first to go")
    }

    func testLongGeometriesAreDownsampledKeepingBothEnds() async throws {
        XCTAssertEqual(TrafficIncident.maximumPointsPerIncident, 200)
        for (count, expected) in [(2, 2), (200, 200), (201, 200), (5_000, 200)] {
            let parsed = try await incidents(Fixtures.incidentWithPoints(count))
            let geometry = try XCTUnwrap(parsed.first?.geometry)
            XCTAssertEqual(geometry.count, expected, "count \(count)")
            XCTAssertEqual(geometry.first?.longitude ?? 0, -121.4, accuracy: 1e-9)
            XCTAssertEqual(geometry.last?.longitude ?? 0, -121.3, accuracy: 1e-9)
            XCTAssertEqual(geometry.map(\.longitude), geometry.map(\.longitude).sorted(), "Order is kept")
        }
    }

    func testUnreadableBodiesAreUnexpectedResponses() async throws {
        let bodies = [
            "garbage, not JSON", "", "[]", "{}", #"{"incidents":null}"#, #"{"incidents":{}}"#, #"{"incidents":"none"}"#,
            #"{"detailedError":{"code":"x"}}"#
        ]
        for body in bodies {
            let client = TomTomTrafficClient(transport: StubTransport(status: 200, body: body))
            let result = await client.incidents(in: try sampleTrafficQuery(), key: try sampleKey())
            XCTAssertEqual(result.failure, .unexpectedResponse, body)
        }
        let nonHTTP = TomTomTrafficClient(transport: StubTransport([.nonHTTP(body: #"{"incidents":[]}"#)]))
        let result = await nonHTTP.incidents(in: try sampleTrafficQuery(), key: try sampleKey())
        XCTAssertEqual(result.failure, .unexpectedResponse)
    }

    func testAnAnswerIsNotEncodableOrPersistedByTheClient() {
        // Traffic results are in memory only (TomTom terms 11.4 and 11.6.1): the type is deliberately not Codable.
        XCTAssertFalse((TrafficIncident.self as Any.Type) is any Encodable.Type)
    }
}

final class TrafficFailureTests: XCTestCase {
    private func outcome(_ replies: [StubTransport.Reply], key: TomTomAPIKey?? = .none) async throws -> (TomTomFailure?, StubTransport) {
        let transport = StubTransport(replies)
        let client = TomTomTrafficClient(transport: transport)
        let usedKey: TomTomAPIKey? = try key ?? sampleKey()
        let result = await client.incidents(in: try sampleTrafficQuery(), key: usedKey)
        if let failure = result.failure {
            assertNoKey(in: String(describing: failure))
            assertNoKey(in: String(reflecting: failure))
        }
        return (result.failure, transport)
    }

    private func failure(status: Int, body: String = "") async throws -> TomTomFailure? {
        try await outcome([.http(status: status, body: body)]).0
    }

    func testMissingKeySendsNothing() async throws {
        let (failure, transport) = try await outcome([], key: .some(nil))
        XCTAssertEqual(failure, .missingAPIKey)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testOn403TheKeyIsValidButTrafficIsNotEnabledForIt() async throws {
        let forbidden = try await failure(status: 403, body: Fixtures.trafficForbidden)
        XCTAssertEqual(forbidden, .notPermitted)
        let bare = try await failure(status: 403)
        XCTAssertEqual(bare, .notPermitted)
    }

    func testOn401TheKeyIsRejected() async throws {
        let unauthorized = try await failure(status: 401, body: Fixtures.unauthorized)
        XCTAssertEqual(unauthorized, .invalidAPIKey)
    }

    func testRoutingAndSearchStillTreat403AsARejectedKey() async throws {
        let routing = TomTomRoutingClient(transport: StubTransport(status: 403, body: Fixtures.trafficForbidden))
        let routed = await routing.estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now)
        XCTAssertEqual(routed.failure, .invalidAPIKey)
        let search = TomTomSearchClient(transport: StubTransport(status: 403, body: ""))
        let searched = await search.suggestions(for: "pizza", near: nil, key: try sampleKey())
        XCTAssertEqual(searched.failure, .invalidAPIKey)
    }

    func testBadRequestTooManyRequestsAndServerErrors() async throws {
        let bad = try await failure(status: 400, body: Fixtures.searchBadRequest)
        XCTAssertEqual(bad, .invalidRequest(code: "BadRequest"))
        let empty = try await failure(status: 400)
        XCTAssertEqual(empty, .invalidRequest(code: nil))
        let limited = try await failure(status: 429)
        XCTAssertEqual(limited, .rateLimited)
        for status in [500, 502, 503, 504] {
            let server = try await failure(status: status)
            XCTAssertEqual(server, .serviceUnavailable(status: status))
        }
        let redirect = try await failure(status: 302)
        XCTAssertEqual(redirect, .unexpectedResponse)
    }

    func testAnEchoedKeyNeverReachesTheFailureCode() async throws {
        let body = Fixtures.routingError(code: "BAD_\(Sample.keyText)", message: "no engine code")
        let echoed = try await failure(status: 400, body: body)
        XCTAssertEqual(echoed, .invalidRequest(code: nil))
    }

    func testTransportErrors() async throws {
        let offline: [URLError.Code] = [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dataNotAllowed, .dnsLookupFailed]
        for code in offline {
            let outcome = try await outcome([.failure(URLError(code))]).0
            XCTAssertEqual(outcome, .offline, "\(code)")
        }
        let timedOut = try await outcome([.failure(URLError(.timedOut))]).0
        XCTAssertEqual(timedOut, .timedOut)
        let cancelled = try await outcome([.failure(URLError(.cancelled))]).0
        XCTAssertEqual(cancelled, .cancelled)
        let tls = try await outcome([.failure(URLError(.secureConnectionFailed))]).0
        XCTAssertEqual(tls, .unexpectedResponse)
    }

    func testCancelledTaskSendsNothing() async throws {
        let transport = StubTransport([.http(status: 200, body: #"{"incidents":[]}"#)])
        let client = TomTomTrafficClient(transport: transport)
        let query = try sampleTrafficQuery()
        let key = try sampleKey()
        let result = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await client.incidents(in: query, key: key)
        }.value
        XCTAssertEqual(result.failure, .cancelled)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testNoFailureTextCarriesTheKeyEvenWhenTheBodyEchoesIt() async throws {
        let echoing = #"{"detailedError":{"code":"Forbidden","message":"key=\#(Sample.keyText) is not valid"}}"#
        let forbidden = try await failure(status: 403, body: echoing)
        XCTAssertEqual(forbidden, .notPermitted)
        XCTAssertEqual(TomTomRedaction.redact("https://api.tomtom.com/traffic/services/5/incidentDetails?key=\(Sample.keyText)&bbox=1"),
                       "https://api.tomtom.com/traffic/services/5/incidentDetails?key=REDACTED&bbox=1")
    }
}

final class TrafficGateTests: XCTestCase {
    func testRateLimitAnswerStopsFurtherTrafficRequestsUntilTheCooldownEnds() async throws {
        let clock = FakeClock()
        let transport = StubTransport([.http(status: 429, body: ""), .http(status: 200, body: #"{"incidents":[]}"#)])
        let client = TomTomTrafficClient(transport: transport, gate: clock.makeGate())
        let query = try sampleTrafficQuery()
        let key = try sampleKey()

        let first = await client.incidents(in: query, key: key)
        XCTAssertEqual(first.failure, .rateLimited)
        let during = await client.incidents(in: query, key: key)
        XCTAssertEqual(during.failure, .rateLimited)
        XCTAssertEqual(transport.requests.count, 1, "The cooldown fails fast without sending")

        clock.advance(by: 61)
        let after = await client.incidents(in: query, key: key)
        XCTAssertEqual(try after.get(), [])
        XCTAssertEqual(transport.requests.count, 2)
    }

    func testTrafficRoutingAndSearchShareOneGate() async throws {
        let clock = FakeClock()
        let gate = clock.makeGate()
        let transport = StubTransport([
            .http(status: 200, body: Fixtures.routeSuccess),
            .http(status: 200, body: #"{"incidents":[]}"#),
            .http(status: 429, body: ""),
            .http(status: 200, body: Fixtures.searchSuccess)
        ])
        let routing = TomTomRoutingClient(transport: transport, gate: gate)
        let traffic = TomTomTrafficClient(transport: transport, gate: gate)
        let search = TomTomSearchClient(transport: transport, gate: gate)
        _ = try await routing.estimate(try sampleQuery(), key: try sampleKey(), now: Sample.now).get()
        _ = try await traffic.incidents(in: try sampleTrafficQuery(), key: try sampleKey()).get()
        XCTAssertEqual(clock.sleeps, [0.25], "The second request waits for its slot")

        let limited = await traffic.incidents(in: try sampleTrafficQuery(), key: try sampleKey())
        XCTAssertEqual(limited.failure, .rateLimited)
        let blocked = await search.suggestions(for: "pizza", near: nil, key: try sampleKey())
        XCTAssertEqual(blocked.failure, .rateLimited, "A traffic 429 pauses routing and search too")
        XCTAssertEqual(transport.requests.count, 3)
    }

    func testCancellationDuringTheGateWaitSendsNothing() async throws {
        let transport = StubTransport([.http(status: 200, body: #"{"incidents":[]}"#)])
        let gate = TomTomRequestGate(spacing: 10, now: { 0 }, sleep: { _ in throw CancellationError() })
        _ = await gate.admit()
        let client = TomTomTrafficClient(transport: transport, gate: gate)
        let result = await client.incidents(in: try sampleTrafficQuery(), key: try sampleKey())
        XCTAssertEqual(result.failure, .cancelled)
        XCTAssertTrue(transport.requests.isEmpty)
    }
}
