import Foundation

/// Response bodies for the stub transport. None of these is a real successful TomTom answer: no API key
/// was used. Each says where its shape and values come from.
enum Fixtures {
    /// Modeled on "Example of a successful response" in the Calculate Route reference,
    /// https://docs.tomtom.com/routing-api/documentation/tomtom-maps/v1/calculate-route (values copied
    /// from that example, which describes a short Berlin route; trimmed to the fields this package reads
    /// plus a few it must ignore).
    static let routeSuccess = """
    {
      "formatVersion": "0.0.12",
      "routes": [
        {
          "summary": {
            "lengthInMeters": 1147,
            "travelTimeInSeconds": 161,
            "trafficDelayInSeconds": 15,
            "trafficLengthInMeters": 147,
            "departureTime": "2015-04-02T15:01:57+02:00",
            "arrivalTime": "2015-04-02T15:04:38+02:00",
            "noTrafficTravelTimeInSeconds": 120,
            "historicTrafficTravelTimeInSeconds": 157,
            "liveTrafficIncidentsTravelTimeInSeconds": 161,
            "batteryConsumptionInkWh": 0.155
          },
          "legs": [
            {
              "summary": {
                "lengthInMeters": 108,
                "travelTimeInSeconds": 11,
                "trafficDelayInSeconds": 0,
                "trafficLengthInMeters": 0,
                "departureTime": "2015-04-02T15:01:57+02:00",
                "arrivalTime": "2015-04-02T15:02:07+02:00"
              },
              "points": [
                { "latitude": 52.50931, "longitude": 13.42937 },
                { "latitude": 52.50904, "longitude": 13.42912 }
              ]
            }
          ],
          "sections": [
            { "startPointIndex": 0, "endPointIndex": 1, "sectionType": "TRAVEL_MODE", "travelMode": "car" }
          ]
        }
      ]
    }
    """

    /// The documented route shape with only the summary fields TomTom always sends (synthetic variation).
    static func route(summary: String, points: String = "") -> String {
        """
        { "formatVersion": "0.0.12", "routes": [ { "summary": { \(summary) }, "legs": [ { "points": [ \(points) ] } ] } ] }
        """
    }

    /// A synthetic polyline of `count` points along a straight line; only the documented point shape is real.
    static func routeWithPoints(_ count: Int) -> String {
        let points = (0..<count)
            .map { index in
                let fraction = Double(index) / Double(max(count - 1, 1))
                return "{ \"latitude\": \(38.4088 + 0.1522 * fraction), \"longitude\": \(-121.3716 - 0.0521 * fraction) }"
            }
            .joined(separator: ", ")
        return route(summary: "\"lengthInMeters\": 21000, \"travelTimeInSeconds\": 1500", points: points)
    }

    /// Observed on 2026-11-03 from api.tomtom.com (HTTP 401) for Calculate Route and Fuzzy Search requests
    /// sent with no key and with key=invalid. Body copied verbatim.
    static let unauthorized = """
    {"detailedError":{"code":"Unauthorized","message":"You are missing valid authentication credentials"}}
    """

    /// The documented error structure ("Example of an error response" and "Structure of an error response",
    /// Calculate Route reference). The messages follow the documented pattern
    /// "Engine error while executing route request: <CODE>: ..."; the MAP_MATCHING_FAILURE one is the documented example.
    static func routingError(code: String, message: String) -> String {
        """
        {"formatVersion":"0.0.12","detailedError":{"code":"\(code)","message":"\(message)"}}
        """
    }

    static let mapMatchingFailure = routingError(
        code: "MAP_MATCHING_FAILURE",
        message: "Engine error while executing route request: MAP_MATCHING_FAILURE: Origin (54.3226, 3.11463)"
    )
    static let noRouteFound = routingError(
        code: "NO_ROUTE_FOUND",
        message: "Engine error while executing route request: NO_ROUTE_FOUND: No valid route could be found."
    )
    static let badInput = routingError(
        code: "BAD_INPUT",
        message: "Engine error while executing route request: BAD_INPUT: Some input parameter combination was not valid."
    )

    /// Verbatim from the Routing API FAQ ("What does 'Engine error while executing route request: STOPPED' mean?"),
    /// https://docs.tomtom.com/routing-api/documentation/tomtom-maps/v1/product-information/faq
    static let computeTimeLimitExceeded = """
    {
      "formatVersion": "0.0.12",
      "detailedError": {
        "message": "Engine error while executing route request: STOPPED: The request exceeded the internal compute time limit and was canceled. For more information, go to: https://developer.tomtom.com/routing-api/documentation/product-information/faq",
        "code": "COMPUTE_TIME_LIMIT_EXCEEDED"
      }
    }
    """

    /// Modeled on "Response body structure" and "Results array elements format" in the Fuzzy Search reference,
    /// https://docs.tomtom.com/search-api/documentation/search-service/fuzzy-search
    /// The first result is the documented example element (trimmed). The others are synthetic variations of
    /// that shape: an address-only result near the sample campus, a result with an out-of-range position,
    /// one without a position, one repeating an id, and one whose position is not numeric.
    static let searchSuccess = """
    {
      "summary": {
        "query": "pizza",
        "queryType": "NON_NEAR",
        "queryTime": 99,
        "numResults": 6,
        "offset": 0,
        "totalResults": 4427,
        "fuzzyLevel": 1,
        "geoBias": { "lat": 36.98844, "lon": -121.97483 },
        "queryIntent": []
      },
      "results": [
        {
          "type": "POI",
          "id": "g6JpZK84NDAwNjEwMDE4NjUxNDKhY6NVU0GhdqdVbmlmaWVk",
          "score": 5,
          "dist": 0,
          "info": "search:ta:840061001865142-US",
          "poi": {
            "name": "Upper Crust Pizza & Pasta",
            "phone": "+(1)-(831)-4762333",
            "categories": ["pizza", "restaurant"]
          },
          "address": {
            "streetNumber": "2501",
            "streetName": "Soquel Dr",
            "countryCode": "US",
            "freeformAddress": "2501 Soquel Dr, Santa Cruz, CA 95065"
          },
          "position": { "lat": 36.98844, "lon": -121.97483 },
          "viewport": {
            "topLeftPoint": { "lat": 36.98934, "lon": -121.97596 },
            "btmRightPoint": { "lat": 36.98754, "lon": -121.9737 }
          }
        },
        {
          "type": "Geography",
          "id": "synthetic-geography-1",
          "address": { "freeformAddress": "Sacramento, CA" },
          "position": { "lat": 38.561, "lon": -121.4237 }
        },
        {
          "type": "POI",
          "id": "synthetic-bad-position",
          "poi": { "name": "Out of range" },
          "position": { "lat": 123.0, "lon": -121.4237 }
        },
        {
          "type": "POI",
          "id": "synthetic-no-position",
          "poi": { "name": "No position" }
        },
        {
          "type": "POI",
          "id": "g6JpZK84NDAwNjEwMDE4NjUxNDKhY6NVU0GhdqdVbmlmaWVk",
          "poi": { "name": "Repeated id" },
          "position": { "lat": 36.98844, "lon": -121.97483 }
        },
        {
          "type": "POI",
          "id": "synthetic-text-position",
          "poi": { "name": "Text position" },
          "position": { "lat": "38.5", "lon": "-121.4" }
        }
      ]
    }
    """

    /// Verbatim from "Error response example - JSON" in the Fuzzy Search reference (HTTP 400).
    static let searchBadRequest = """
    {
      "errorText": "Error parsing 'language': Language tag 'en-ES' not supported",
      "detailedError": {
        "code": "BadRequest",
        "message": "Error parsing 'language': Language tag 'en-ES' not supported",
        "target": "language"
      },
      "httpStatusCode": "400"
    }
    """
}
