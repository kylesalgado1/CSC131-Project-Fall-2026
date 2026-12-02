import Foundation
import TomTomKit

/// The sentences the Trip screen's info sheets use to explain the traffic levels, the reach of a city row,
/// and what a refresh costs. Pure, and built from the same constants the rules use, so a sentence can never
/// say a number the code does not.
public enum TrafficInfoText {
    /// TomTom's documented free allowances at the time of writing, per month.
    public static let incidentRequestsPerMonth = 2_500
    public static let reverseGeocodeRequestsPerMonth = 20_000

    /// What the colors mean; gray is "no data", never a level.
    public static let colorKey = "Green is no or light traffic, yellow moderate, red heavy. Gray means no traffic data."

    /// How the whole radius gets its level.
    public static let areaRule = "The level for the whole radius is that of its worst reported incident: none, minor, or unknown is green (no or light traffic), moderate is yellow, major is red, and a closure or open-ended delay is yellow with a closure note. This is this app's own rule, not a TomTom rating. No incident counts or delay sums feed it, and \"No reported incidents\" never means free flowing, because TomTom lists incidents, not speeds."

    /// How a city row gets its level, and how far it looks.
    public static var cityRule: String {
        "Each row takes the level of its worst reported incident within \(cityReachMiles) mi of it, by the same rule: this app's own rule, not a TomTom rating. Only incidents inside the radius around home were asked for, so a row can never show an incident the headline does not count."
    }

    /// Where a row's distance is measured to.
    public static let referencePointNote = "Distances run to a reference point TomTom gives, not an exact city center."

    /// "5": how far around a city's reference point an incident counts for its row.
    public static var cityReachMiles: Int {
        Int(CityTrafficSummarizer.cityRadiusMeters / TrafficQuery.metersPerMile)
    }

    /// How the route's level is decided, from the thresholds the rule uses.
    public static var routeRule: String {
        let light = Int(RouteTraffic.lightDelay / 60)
        let lightPercent = Int((RouteTraffic.lightFraction * 100).rounded())
        let moderatePercent = Int((RouteTraffic.moderateFraction * 100).rounded())
        let moderateMinutes = Int(RouteTraffic.moderateDelayLimit / 60)
        return "Green when the drive is under \(light) minutes or under \(lightPercent) % slower than with no traffic, yellow when it is under \(moderatePercent) % and under \(moderateMinutes) minutes slower, red otherwise, and gray when TomTom sent no drive time without traffic to compare with. This is this app's own rule on TomTom's drive times, not a TomTom rating."
    }

    /// What a route with no comparison time says instead of a delay.
    public static let routeNoComparison = "TomTom sent no drive time without traffic for this trip, so there is nothing to compare it with."

    /// "Current conditions around Home, not a forecast for the trip."
    public static func notAForecast(homeName: String) -> String {
        "Current conditions around \(homeName), not a forecast for the trip."
    }

    /// What OUT OF DATE means on a trip tile, from the lifetimes the freshness rule uses.
    public static var tripOutOfDate: String {
        let soon = Int(EstimateFreshness.soonLifetime / 60)
        let hours = Int(EstimateFreshness.soonWindow / 3_600)
        return "OUT OF DATE means this answer is older than \(soon) minutes (an hour when the trip leaves in more than \(hours) hours) or the last update failed. The earlier value is kept and may have changed."
    }

    /// What LIVE and OUT OF DATE mean on the traffic around home.
    public static var areaFreshness: String {
        let minutes = Int(AreaTrafficFreshness.lifetime / 60)
        return "LIVE means these are the incidents TomTom reported at the time shown, up to \(minutes) minutes old: conditions right now, never a forecast. After that, or when the last update failed, the answer is marked OUT OF DATE; the earlier answer is kept and may have changed."
    }

    /// What the traffic tile's badge says about the answer in hand: OUT OF DATE or LIVE.
    public static func areaState(isOutOfDate: Bool) -> String {
        let minutes = Int(AreaTrafficFreshness.lifetime / 60)
        if isOutOfDate {
            return "This answer is OUT OF DATE: it is \(minutes) minutes old or more, or the last update failed. The earlier answer is kept and may have changed."
        }
        return "This answer is LIVE: it is under \(minutes) minutes old."
    }

    /// Where the traffic around home and the city names are kept.
    public static let memoryOnly = "Traffic answers and city names are kept in memory only: never saved to the device, and asked for again after the app is reopened."

    /// What a refresh of the traffic around home costs: one request while the circle's square fits TomTom's
    /// area limit, more above that. Nothing is invented: when no radius needs more than one request the
    /// sentence says only that, and near a pole it says the area cannot be asked about.
    public static func refreshCost(near home: GeoCoordinate) -> String {
        let quota = "TomTom's free allowance is about \(grouped(incidentRequestsPerMonth)) of these requests a month, so the traffic is asked for only while this screen is showing."
        let most = TrafficRadius.maximum.incidentRequestCount(near: home)
        guard most > 0 else { return "The area around this home is too near a pole to ask TomTom about." }
        guard most > 1, let single = TrafficRadius.largestSingleRequest(near: home) else {
            return "A refresh asks TomTom once. \(quota)"
        }
        return "A refresh asks TomTom once up to \(single.title) and \(most) times above \(single.title), because one request may cover only so large an area and the circle is split into boxes. \(quota)"
    }

    /// What finding the nearby city names costs.
    public static var cityLookupCost: String {
        "Finding the three nearby cities takes \(CityProbeRing.lookupRequestCount) TomTom requests (home and \(CompassSector.allCases.count) points around it), once for each home and radius while the app runs. A new radius looks again, which is why a radius is applied only when you let go of the slider. TomTom's free allowance is about \(grouped(reverseGeocodeRequestsPerMonth)) a month."
    }

    static func grouped(_ number: Int) -> String {
        let text = String(number)
        guard text.count > 3 else { return text }
        let head = text.prefix(text.count - 3)
        return "\(head),\(text.suffix(3))"
    }
}

extension CityProbeRing {
    /// Reverse Geocode requests one discovery makes: home's own municipality and one per ring point.
    public static var lookupRequestCount: Int { CompassSector.allCases.count + 1 }
}
