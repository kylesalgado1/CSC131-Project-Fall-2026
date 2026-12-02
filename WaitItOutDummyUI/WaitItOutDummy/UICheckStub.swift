#if DEBUG
import Foundation
import TomTomKit
import WaitItOutCore

/// Debug builds only: canned answers in TomTom's documented response format, so the screens
/// for each TomTom outcome can be checked without an API key. Turned on only by launching with
/// `WAIT_IT_OUT_TOMTOM_STUB` set to `routes`, `typical`, `offline`, `no-route`, `rate-limited`,
/// or `bad-key`; every screen then shows a banner saying the answers are not real. The answers
/// go through the real TomTom clients, so parsing and error handling are the production code.
/// `routes` includes the time-of-day comparison times TomTom sends for
/// `computeTravelTimeFor=all`, so later trips show as forecasts; `typical` leaves them out, so
/// they show as fallback (typical) estimates. Drives are longer around 8 AM and 5 PM on weekdays,
/// so the leave-time comparison has something to weigh. The Trip tab's traffic answer (Incident
/// Details, any URL under `/traffic/`) is a fixed set of made-up incidents at fixed bearings and
/// distances from the sample home (2 to 45 miles out), in the documented response shape. A request
/// gets only the incidents that touch its bounding box, as the real service does, so one box (up to
/// 25 miles) gets those inside it, the four boxes of a larger radius each get their part, and an
/// incident that crosses a seam comes back in both boxes (the app must count it once). A larger radius
/// therefore includes more incidents and the colors change as the slider moves; the radius tile shows
/// a road closure from 10 miles up. Around weekday rush hours some incidents get worse. The city names
/// (Reverse Geocode, any URL containing `/reverseGeocode/`) are made-up answers for the nine points the
/// app asks about around the sample home: the home point gets the home municipality, a point 2 to 40
/// miles out on one of the eight compass bearings (whatever the radius) gets a Sacramento-area town for
/// that direction, and the southwest one gets none. Only the sample home is supported: a different home
/// gets no names, so the tile's directions-only state shows, and only incidents that happen to lie in
/// its box.
struct UICheckStubTransport: HTTPTransport {
    static let environmentKey = "WAIT_IT_OUT_TOMTOM_STUB"
    /// A stand-in so the model sends requests; it never leaves the device.
    static let stubKey = "UICHECKSTUB0000000000000000000000"

    enum Outcome: String {
        case routes, typical, offline
        case noRoute = "no-route"
        case rateLimited = "rate-limited"
        case badKey = "bad-key"
    }

    let outcome: Outcome

    static func outcome(environment: [String: String]) -> Outcome? {
        environment[environmentKey].flatMap(Outcome.init(rawValue:))
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        try await Task.sleep(for: .milliseconds(450))
        switch outcome {
        case .offline:
            throw URLError(.notConnectedToInternet)
        case .rateLimited:
            return respond(url, status: 429, body: #"{"detailedError":{"code":"TooManyRequests","message":"Too many requests"}}"#)
        case .badKey:
            return respond(url, status: 401, body: #"{"detailedError":{"code":"Unauthorized","message":"You are missing valid authentication credentials"}}"#)
        case .noRoute where url.path.contains("/routing/"):
            return respond(url, status: 400, body: #"{"formatVersion":"0.0.12","detailedError":{"code":"NO_ROUTE_FOUND","message":"Engine error while executing route request: NO_ROUTE_FOUND"}}"#)
        case .routes, .typical, .noRoute:
            if url.path.contains("/routing/") {
                return respond(url, status: 200, body: routeBody(url, timeOfDay: outcome != .typical))
            }
            if url.path.contains("/traffic/") {
                return respond(url, status: 200, body: trafficBody(url))
            }
            if url.path.contains("/reverseGeocode/") {
                return respond(url, status: 200, body: reverseGeocodeBody(url))
            }
            return respond(url, status: 200, body: searchBody(url))
        }
    }

    private func respond(_ url: URL, status: Int, body: String) -> (Data, URLResponse) {
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])
        return (Data(body.utf8), response ?? URLResponse())
    }

    /// A route shaped like a road trip: east first, then north, with a gentle bend. It arrives by
    /// `arriveAt`, leaves at `departAt`, or, with neither, leaves now, as TomTom does.
    private func routeBody(_ url: URL, timeOfDay: Bool) -> String {
        let parts = url.path.split(separator: "/")
        let locations = parts.count >= 4 ? String(parts[3]) : ""
        let numbers = locations.split(whereSeparator: { $0 == ":" || $0 == "," }).compactMap { Double($0) }
        guard numbers.count == 4 else { return "{}" }
        let (lat1, lon1, lat2, lon2) = (numbers[0], numbers[1], numbers[2], numbers[3])
        var points: [(Double, Double)] = []
        for step in 0...24 {
            let t = Double(step) / 24
            let bend = sin(t * .pi) * 0.006
            if t < 0.5 {
                points.append((lat1 + (lat2 - lat1) * t * 0.4 + bend, lon1 + (lon2 - lon1) * t * 2))
            } else {
                points.append((lat1 + (lat2 - lat1) * (0.2 + (t - 0.5) * 1.6) + bend, lon2))
            }
        }
        let meters = haversine(lat1, lon1, lat2, lon2) * 1.35
        let freeFlow = (meters / 1_000 / 42 * 3_600).rounded() + 180
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let arriveAt = query.first { $0.name == "arriveAt" }?.value.flatMap { formatter.date(from: $0) }
        let departAt = query.first { $0.name == "departAt" }?.value.flatMap { formatter.date(from: $0) }
        let roughLeave = departAt ?? arriveAt?.addingTimeInterval(-freeFlow) ?? Date()
        let travel = (freeFlow * rushFactor(roughLeave)).rounded()
        let departure = departAt ?? arriveAt?.addingTimeInterval(-travel) ?? Date()
        let arrival = arriveAt ?? departure.addingTimeInterval(travel)
        let soon = departure.timeIntervalSinceNow < 3_600
        let delay = soon ? max(0, travel - freeFlow) : 0
        let comparisons = timeOfDay
            ? #","noTrafficTravelTimeInSeconds":\#(Int(freeFlow)),"historicTrafficTravelTimeInSeconds":\#(Int(travel)),"liveTrafficIncidentsTravelTimeInSeconds":\#(Int(travel))"#
            : ""
        let pointText = points.map { String(format: #"{"latitude":%.6f,"longitude":%.6f}"#, $0.0, $0.1) }.joined(separator: ",")
        return """
        {"formatVersion":"0.0.12","routes":[{"summary":{"lengthInMeters":\(Int(meters)),"travelTimeInSeconds":\(Int(travel)),\
        "trafficDelayInSeconds":\(Int(delay)),"departureTime":"\(formatter.string(from: departure))",\
        "arrivalTime":"\(formatter.string(from: arrival))"\(comparisons)},"legs":[{"points":[\(pointText)]}]}]}
        """
    }

    /// Up to 35% longer around 8 AM and 60% around 5:15 PM on weekdays (Pacific), easing by
    /// 6:15 PM so the Leave time card can show waiting paying off; less on weekends.
    private func rushFactor(_ date: Date) -> Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let parts = calendar.dateComponents([.hour, .minute, .weekday], from: date)
        let hour = Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60
        let weekend = parts.weekday == 1 || parts.weekday == 7
        let morning = bump(hour, center: 8, width: 1.1) * 0.35
        let evening = bump(hour, center: 17.25, width: 0.9) * 0.6
        return 1 + (weekend ? 0.3 : 1) * (morning + evening)
    }

    private func bump(_ value: Double, center: Double, width: Double) -> Double {
        max(0, 1 - pow((value - center) / width, 2))
    }

    // MARK: Traffic incidents (Trip tab)

    /// One made-up incident: where it is from the center of the box, and how bad it is at rush hour
    /// and otherwise (TomTom's `magnitudeOfDelay`: 1 minor, 2 moderate, 3 major, 4 closure).
    private struct StubIncident {
        let name: String
        /// Compass bearing from the center, at the middle of a sector, so no incident sits on an edge.
        let bearing: Double
        let miles: Double
        let rushMagnitude: Int
        let calmMagnitude: Int
        let category: Int
        let description: String
        let road: String
        let from: String
        let to: String
        /// Seconds of delay at rush hour and otherwise; closures carry none.
        let rushDelay: Int
        let calmDelay: Int
        /// A single point, not a line.
        var isPoint = false
    }

    /// What to expect, by radius (calm hours; rush hours differ only where noted). Rows are listed nearest
    /// first, with G green, Y yellow, R red, and each takes the worst incident within 5 miles of its
    /// reference point (counted only inside the radius). From 10 miles up the three rows are always the
    /// nearest three towns: Lodi to the south, Sacramento to the north (the sample campus direction, marked
    /// "your route" when it is the next trip's destination), and Rancho Murieta to the east, each 0.6 of
    /// the radius plus a little out from home. Rows are in the order south, north, east below.
    /// - 5 mi: 4 incidents counted (the lane closure at home, the road works southwest, the accident 3
    ///   miles south-southeast, the moderate one 4 miles east). The towns would lie beyond 5 miles, so the
    ///   rows are the probe points 3 miles out: Davis (northwest) G, Galt (southeast) R, Rancho Cordova
    ///   (northeast) Y.
    /// - 10 mi: 9 counted. South R, north Y, east R.
    /// - 15 mi: 10 counted (the original look). South G, north Y, east R; the headline is red.
    /// - 25 mi: 12 counted, still one request. South R, north Y, east G.
    /// - 50 mi: all 17 counted, four requests. South G, north Y, east R.
    /// Radii in between mix them. The closure to the southeast (counted from 10 miles up) and the major
    /// incident to the northeast keep their level at all hours; the incident to the west turns red, and the
    /// lane closure at home moderate, only around rush hours. The "seam" incident runs across the east-west
    /// line through the sample home, where the boxes of a radius above 25 miles meet, so it comes back from
    /// two of them.
    private static let incidents: [StubIncident] = [
        StubIncident(name: "north", bearing: 0, miles: 7.5, rushMagnitude: 2, calmMagnitude: 2, category: 6,
                     description: "Stub data: slow traffic", road: "Stub Hwy 5", from: "Stub Exit 3", to: "Stub Exit 5", rushDelay: 480, calmDelay: 480),
        StubIncident(name: "northeast", bearing: 45, miles: 6.5, rushMagnitude: 3, calmMagnitude: 3, category: 1,
                     description: "Stub data: accident", road: "Stub Hwy 80", from: "Stub Exit 8", to: "Stub Exit 11", rushDelay: 720, calmDelay: 480),
        StubIncident(name: "east", bearing: 90, miles: 8, rushMagnitude: 3, calmMagnitude: 3, category: 6,
                     description: "Stub data: stationary traffic", road: "Stub Hwy 50", from: "Stub Exit 20", to: "Stub Exit 24", rushDelay: 840, calmDelay: 720),
        StubIncident(name: "southeast", bearing: 135, miles: 8, rushMagnitude: 4, calmMagnitude: 4, category: 8,
                     description: "Stub data: road closed", road: "Stub Hwy 99", from: "Stub Exit 12", to: "Stub Exit 13", rushDelay: 0, calmDelay: 0),
        StubIncident(name: "southwest", bearing: 225, miles: 3, rushMagnitude: 1, calmMagnitude: 1, category: 9,
                     description: "Stub data: road works", road: "Stub Rd 1", from: "Stub Ave", to: "Stub Blvd", rushDelay: 60, calmDelay: 60),
        StubIncident(name: "west", bearing: 270, miles: 9, rushMagnitude: 3, calmMagnitude: 1, category: 6,
                     description: "Stub data: queuing traffic", road: "Stub Hwy 12", from: "Stub Exit 2", to: "Stub Exit 4", rushDelay: 660, calmDelay: 60),
        StubIncident(name: "northwest-far", bearing: 315, miles: 12.5, rushMagnitude: 2, calmMagnitude: 2, category: 7,
                     description: "Stub data: lane closed", road: "Stub Hwy 160", from: "Stub Exit 30", to: "Stub Exit 32", rushDelay: 420, calmDelay: 420),
        StubIncident(name: "home", bearing: 200, miles: 0.3, rushMagnitude: 2, calmMagnitude: 1, category: 7,
                     description: "Stub data: lane closed near home", road: "Stub St", from: "Stub Corner", to: "Stub Corner", rushDelay: 240, calmDelay: 60, isPoint: true),
        StubIncident(name: "seam-east", bearing: 87, miles: 4, rushMagnitude: 2, calmMagnitude: 2, category: 6,
                     description: "Stub data: slow traffic across a box seam", road: "Stub Pkwy", from: "Stub Exit 1", to: "Stub Exit 2", rushDelay: 300, calmDelay: 300),
        StubIncident(name: "south-near", bearing: 160, miles: 3, rushMagnitude: 3, calmMagnitude: 3, category: 1,
                     description: "Stub data: accident near home", road: "Stub Ln", from: "Stub Cross", to: "Stub Bend", rushDelay: 600, calmDelay: 600),
        StubIncident(name: "south-far", bearing: 182, miles: 19, rushMagnitude: 3, calmMagnitude: 3, category: 1,
                     description: "Stub data: accident", road: "Stub Hwy 99 South", from: "Stub Exit 40", to: "Stub Exit 42", rushDelay: 900, calmDelay: 900),
        StubIncident(name: "north-mid", bearing: 358, miles: 17, rushMagnitude: 2, calmMagnitude: 2, category: 6,
                     description: "Stub data: slow traffic", road: "Stub Hwy 5 North", from: "Stub Exit 50", to: "Stub Exit 52", rushDelay: 540, calmDelay: 540),
        StubIncident(name: "east-far", bearing: 92, miles: 30, rushMagnitude: 3, calmMagnitude: 3, category: 6,
                     description: "Stub data: stationary traffic", road: "Stub Hwy 50 East", from: "Stub Exit 60", to: "Stub Exit 63", rushDelay: 1_080, calmDelay: 1_080),
        StubIncident(name: "northeast-far", bearing: 44, miles: 36, rushMagnitude: 3, calmMagnitude: 3, category: 1,
                     description: "Stub data: accident", road: "Stub Hwy 80 East", from: "Stub Exit 70", to: "Stub Exit 72", rushDelay: 780, calmDelay: 780),
        StubIncident(name: "north-far", bearing: 3, miles: 33, rushMagnitude: 2, calmMagnitude: 2, category: 7,
                     description: "Stub data: lane closed", road: "Stub Hwy 5 Far North", from: "Stub Exit 80", to: "Stub Exit 82", rushDelay: 420, calmDelay: 420),
        StubIncident(name: "west-far", bearing: 271, miles: 41, rushMagnitude: 1, calmMagnitude: 1, category: 9,
                     description: "Stub data: road works", road: "Stub Hwy 12 West", from: "Stub Exit 90", to: "Stub Exit 91", rushDelay: 120, calmDelay: 120),
        StubIncident(name: "southeast-far", bearing: 135, miles: 45, rushMagnitude: 1, calmMagnitude: 1, category: 9,
                     description: "Stub data: road works", road: "Stub Hwy 99 Far South", from: "Stub Exit 95", to: "Stub Exit 96", rushDelay: 120, calmDelay: 120)
    ]

    /// An incident list in Incident Details v5's response shape: the incidents of `incidents` that touch the
    /// request's `bbox` (`minLon,minLat,maxLon,maxLat`), placed around the sample home. An incident that
    /// crosses the box's edge is returned whole, as the real service does. Without a readable box, none.
    private func trafficBody(_ url: URL) -> String {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let box = query.first { $0.name == "bbox" }?.value?.split(separator: ",").compactMap { Double($0) } ?? []
        guard box.count == 4 else { return #"{"incidents":[]}"# }
        let home = Place.sampleHome.coordinate
        // Weekday rush hours only: the weekend peak of the drive factor stays under 1.2.
        let rush = rushFactor(Date()) > 1.2
        let features = Self.incidents.compactMap { incident -> String? in
            let points = incidentPoints(incident, home: (home.latitude, home.longitude))
            let touches = points.contains { point in
                point.lon >= box[0] && point.lon <= box[2] && point.lat >= box[1] && point.lat <= box[3]
            }
            return touches ? feature(incident, points: points, rush: rush) : nil
        }
        return #"{"incidents":["# + features.joined(separator: ",") + "]}"
    }

    /// Where the incident's geometry points are: the first is at the incident's bearing and distance from
    /// home (so it is the nearest to home), a line's next two a little farther and clockwise.
    private func incidentPoints(_ incident: StubIncident, home: (Double, Double)) -> [(lat: Double, lon: Double)] {
        let steps = incident.isPoint ? [0.0] : [0.0, 0.4, 0.8]
        return steps.enumerated().map { index, extra in
            let position = point(from: home, bearing: incident.bearing + Double(index) * 3, miles: incident.miles + extra)
            return (lat: position.0, lon: position.1)
        }
    }

    private func feature(_ incident: StubIncident, points: [(lat: Double, lon: Double)], rush: Bool) -> String {
        let magnitude = rush ? incident.rushMagnitude : incident.calmMagnitude
        let delay = rush ? incident.rushDelay : incident.calmDelay
        let geometry: String
        if let only = points.first, incident.isPoint {
            geometry = String(format: #"{"type":"Point","coordinates":[%.6f,%.6f]}"#, only.lon, only.lat)
        } else {
            let coordinates = points.map { String(format: "[%.6f,%.6f]", $0.lon, $0.lat) }.joined(separator: ",")
            geometry = #"{"type":"LineString","coordinates":["# + coordinates + "]}"
        }
        let length = incident.isPoint ? 0 : 1_300
        return """
        {"type":"Feature","geometry":\(geometry),"properties":{"id":"uicheck-stub-\(incident.name)","iconCategory":\(incident.category),\
        "magnitudeOfDelay":\(magnitude),"events":[{"description":"\(incident.description)","code":0,"iconCategory":\(incident.category)}],\
        "from":"\(incident.from)","to":"\(incident.to)","length":\(length),"delay":\(delay),\
        "roadNumbers":["\(incident.road)"],"timeValidity":"present"}}
        """
    }

    // MARK: City names (Trip tab)

    /// A made-up town for one compass direction from the sample home. The position sits `extraMiles`
    /// beyond the ring point that was asked about, along the direction's own bearing, so the three
    /// nearest towns are always South, North, and East, whatever the radius (the ring is 60 percent of
    /// it, from 3 miles at 5 miles to 30 miles at 50).
    private struct StubTown {
        let name: String
        let bearing: Double
        let extraMiles: Double
    }

    /// One per compass direction, north first and clockwise. The southwest point finds nothing, so the
    /// "no name at one point" case is always on screen.
    private static let towns: [StubTown?] = [
        StubTown(name: "Sacramento", bearing: 0, extraMiles: 1.0),
        StubTown(name: "Rancho Cordova", bearing: 45, extraMiles: 2.5),
        StubTown(name: "Rancho Murieta", bearing: 90, extraMiles: 1.5),
        StubTown(name: "Galt", bearing: 135, extraMiles: 2.5),
        StubTown(name: "Lodi", bearing: 180, extraMiles: 0.5),
        nil,
        StubTown(name: "West Sacramento", bearing: 270, extraMiles: 2.5),
        StubTown(name: "Davis", bearing: 315, extraMiles: 3.0)
    ]

    /// The nearest and farthest a probe may be from the sample home to get a town: 3 miles (a 5 mile
    /// radius) up to 30 miles (50 miles), with room on both sides.
    private static let probeMiles = 2.0...40.0

    /// Reverse Geocode's answer shape (`summary`, `addresses`, `position` as a "lat,lon" string) for the
    /// point in the path. Only the sample home's own questions are answered: a point within half a mile of
    /// the sample home is its own municipality, and a point 2 to 40 miles out on one of the eight compass
    /// bearings gets the town for that direction, whatever the radius. Any other point, which is what a
    /// different home's questions look like, has no result.
    private func reverseGeocodeBody(_ url: URL) -> String {
        let segment = url.path.split(separator: "/").last.map(String.init) ?? ""
        let text = segment.replacingOccurrences(of: ".json", with: "").removingPercentEncoding ?? segment
        let numbers = text.split(separator: ",").compactMap { Double($0) }
        let none = #"{"summary":{"queryTime":3,"numResults":0},"addresses":[]}"#
        guard numbers.count == 2 else { return none }
        let home = Place.sampleHome.coordinate
        let miles = haversine(home.latitude, home.longitude, numbers[0], numbers[1]) / 1_609.344
        if miles < 0.5 {
            return municipality(name: "Elk Grove", at: (home.latitude, home.longitude))
        }
        let bearing = bearingDegrees(from: (home.latitude, home.longitude), to: (numbers[0], numbers[1]))
        let index = Int(((bearing + 22.5).truncatingRemainder(dividingBy: 360)) / 45)
        let apart = abs(bearing - Double(index) * 45)
        let offCompass = min(apart, 360 - apart)
        guard Self.probeMiles.contains(miles), offCompass <= 1.5 else { return none }
        guard Self.towns.indices.contains(index), let town = Self.towns[index] else { return none }
        let position = point(from: (home.latitude, home.longitude), bearing: town.bearing, miles: miles + town.extraMiles)
        return municipality(name: town.name, at: position)
    }

    private func municipality(name: String, at position: (Double, Double)) -> String {
        let (lat, lon) = position
        return """
        {"summary":{"queryTime":3,"numResults":1},"addresses":[{"address":{"municipality":"\(name)","countrySubdivision":"CA",\
        "countryCode":"US","countrySubdivisionName":"California","freeformAddress":"\(name), CA, stub data",\
        "boundingBox":{"northEast":"\(String(format: "%.5f,%.5f", lat + 0.03, lon + 0.04))","southWest":"\(String(format: "%.5f,%.5f", lat - 0.03, lon - 0.04))"}},\
        "position":"\(String(format: "%.5f,%.5f", lat, lon))","entityType":"Municipality"}]}
        """
    }

    private func bearingDegrees(from: (Double, Double), to: (Double, Double)) -> Double {
        let lat1 = from.0 * .pi / 180
        let lat2 = to.0 * .pi / 180
        let dLon = (to.1 - from.1) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let degrees = atan2(y, x) * 180 / .pi
        return degrees < 0 ? degrees + 360 : degrees
    }

    /// The point `miles` from `origin` along `bearing` degrees clockwise from north (flat-earth step, which
    /// is plenty for made-up answers a few miles long).
    private func point(from origin: (Double, Double), bearing: Double, miles: Double) -> (Double, Double) {
        let meters = miles * 1_609.344
        let radians = bearing * .pi / 180
        let lat = origin.0 + meters * cos(radians) / 111_320
        let lon = origin.1 + meters * sin(radians) / (111_320 * cos(origin.0 * .pi / 180))
        return (lat, lon)
    }

    private func searchBody(_ url: URL) -> String {
        let segment = url.path.split(separator: "/").last.map(String.init) ?? ""
        let text = segment.replacingOccurrences(of: ".json", with: "").removingPercentEncoding ?? segment
        let names = ["\(text.capitalized) Library", "\(text.capitalized) Student Center", "\(text.capitalized) Hall"]
        let offsets = [(0.0021, -0.0012), (-0.0034, 0.0027), (0.0049, 0.0041)]
        let results = zip(names, offsets).enumerated().map { index, item in
            String(format: #"{"type":"POI","id":"uicheck-%d","poi":{"name":"%@"},"address":{"freeformAddress":"Stub result %d, not a real place"},"position":{"lat":%.5f,"lon":%.5f}}"#,
                   index, item.0, index + 1, 38.5610 + item.1.0, -121.4237 + item.1.1)
        }
        return #"{"summary":{"query":"stub"},"results":["# + results.joined(separator: ",") + "]}"
    }

    private func haversine(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let radius = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * radius * asin(min(1, sqrt(h)))
    }
}
#endif
