import Foundation
import TomTomKit

/// Whether the city names behind the Trip tile's rows are known.
public enum CityDiscoveryStatus: Hashable, Sendable {
    /// Asking TomTom, or not asked yet. The rows are empty until it finishes.
    case discovering
    /// Finished. It may have found fewer than three cities, or none; the rows and the note say so.
    case ready
    /// No names, and why. The rows are directions from home and the traffic headline is unaffected.
    case unavailable(CityDiscoveryIssue)
}

/// The Trip tile's city section, ready to draw: up to three rows and what is known about their names.
public struct NearbyCityTraffic: Hashable, Sendable {
    /// "N more directions had no named city", spelled out for the count of compass rows.
    public static func missingNote(count: Int) -> String {
        "\(count) more \(count == 1 ? "direction" : "directions") had no named city."
    }

    public static let noCitiesNote = "No named city was found nearby. Showing directions instead."

    /// Empty while discovering; otherwise exactly three rows: named cities nearest first, then directions.
    public let rows: [CityRow]
    public let discovery: CityDiscoveryStatus
    /// A short line under the rows when some or all names are missing; nil when all three are named, and
    /// while discovering.
    public let note: String?
}

struct CityDiscoveryEntry: Sendable {
    /// What discovery learned. Once set it is kept for the app run: a success, even one that found no
    /// city, is never asked again for this home and radius.
    var result: CityDiscoveryResult?
    var issue: CityDiscoveryIssue?
    /// The discovery in flight. An answer carrying any other token is ignored.
    var token: UUID?
    /// The task running it, so dropping the discovery (the key was removed) stops the remaining requests.
    var task: Task<Void, Never>?
}

/// Asks Reverse Geocode about home and the ring around it, one request at a time.
enum CityDiscoveryRunner {
    /// Nine requests: home first, then the eight ring points north first, clockwise. The first failure ends
    /// it, so a rejected key or a rate limit never sends the rest.
    static func discover(
        _ key: AreaTrafficKey,
        apiKey: TomTomAPIKey?,
        finder: any NearbyCityFinding
    ) async -> Result<CityDiscoveryResult, TomTomFailure> {
        let searchRadius = CityProbeRing.searchRadiusMeters
        let homeAnswer = await finder.municipality(at: key.home, radiusMeters: searchRadius, key: apiKey)
        let homeMunicipality: Municipality?
        switch homeAnswer {
        case .success(let municipality): homeMunicipality = municipality
        case .failure(let failure): return .failure(failure)
        }
        var hits: [CityProbeHit] = []
        for probe in CityProbeRing.probes(around: key.home, radius: key.radius) {
            if Task.isCancelled { return .failure(.cancelled) }
            switch await finder.municipality(at: probe.point, radiusMeters: searchRadius, key: apiKey) {
            case .success(let municipality): hits.append(CityProbeHit(probe: probe, municipality: municipality))
            case .failure(let failure): return .failure(failure)
            }
        }
        return .success(CityDiscoveryResult(homeMunicipality: homeMunicipality, hits: hits))
    }
}

extension WaitItOutModel {
    // MARK: State

    /// The city rows for the current home and radius, built from the traffic answer the tile already shows
    /// (so rows, headline, and incident count always agree) and from the city names, when known. Nil while
    /// there is no traffic answer to build rows from: the tile shows its own loading or issue state then.
    /// `destination` is the next trip's destination, for the "your route" mark.
    ///
    /// While names are being found the rows are empty. If finding them failed, or found fewer than three
    /// cities, the remaining rows are compass directions from home, never invented names, and `note` says so.
    public func nearbyCityTraffic(destination: GeoCoordinate? = nil) -> NearbyCityTraffic? {
        guard let status = areaTrafficState.status else { return nil }
        let key = areaTrafficKey
        let entry = cityDiscoveryEntries[key]
        let discovery = cityDiscoveryStatus(entry)
        let result: CityDiscoveryResult?
        switch discovery {
        case .discovering:
            return NearbyCityTraffic(rows: [], discovery: .discovering, note: nil)
        case .ready: result = entry?.result
        case .unavailable: result = nil
        }
        let selection = NearbyCitySelector.select(result, home: key.home, radius: key.radius)
        let rows = CityRowBuilder.rows(for: selection, in: status.summary, destination: destination)
        return NearbyCityTraffic(rows: rows, discovery: discovery, note: note(for: discovery, selection: selection))
    }

    private func note(for discovery: CityDiscoveryStatus, selection: CitySelection) -> String? {
        switch discovery {
        case .discovering: return nil
        case .unavailable(let issue): return issue.note
        case .ready:
            if selection.cities.isEmpty { return NearbyCityTraffic.noCitiesNote }
            return selection.missingCityCount > 0 ? NearbyCityTraffic.missingNote(count: selection.missingCityCount) : nil
        }
    }

    private func cityDiscoveryStatus(_ entry: CityDiscoveryEntry?) -> CityDiscoveryStatus {
        if entry?.result != nil { return .ready }
        if entry?.token != nil { return .discovering }
        if let issue = entry?.issue { return .unavailable(issue) }
        if apiKey == nil { return .unavailable(.missingKey) }
        if let until = rateLimitedUntil, until > currentTime {
            // Not asked during TomTom's cooldown: say so rather than look like it is loading.
            return .unavailable(.rateLimited)
        }
        return .discovering
    }

    // MARK: Requests

    /// Finds the cities around home when that has not been done for this home and radius: nine requests,
    /// one after another through the shared gate, once per (home, radius) per app run. A finished
    /// discovery, even one that found no city, is never repeated. After a failure it is repeated only for
    /// `force` (the refresh button) or after a key change, not by plain refreshes, so a failing connection
    /// cannot spend the monthly quota. Nothing is asked during a rate-limit cooldown, a discovery already
    /// in flight, or without a key. Called by `refreshAreaTraffic`; never by `tick()`.
    func refreshCityDiscovery(force: Bool) {
        guard isLoaded, apiKey != nil else { return }
        let now = currentTime
        let key = areaTrafficKey
        var entry = cityDiscoveryEntries[key] ?? CityDiscoveryEntry()
        guard entry.token == nil, entry.result == nil else { return }
        if entry.issue != nil, !force { return }
        if let until = rateLimitedUntil, until > now { return }
        let token = UUID()
        entry.token = token
        cityDiscoveryEntries[key] = entry
        let finder = dependencies.cityFinder
        let tomTomKey = apiKey
        cityDiscoveryEntries[key]?.task = Task { [weak self] in
            let result = await CityDiscoveryRunner.discover(key, apiKey: tomTomKey, finder: finder)
            self?.finishCityDiscovery(key, token: token, result: result)
        }
    }

    /// Drops every discovery, stopping the ones still asking.
    func forgetCityDiscovery() {
        for entry in cityDiscoveryEntries.values {
            entry.task?.cancel()
        }
        cityDiscoveryEntries = [:]
    }

    /// Applies an answer only while its token is the entry's current one, so a slow discovery for an
    /// older home or radius, or one begun before the key was removed, never lands.
    func finishCityDiscovery(_ key: AreaTrafficKey, token: UUID, result: Result<CityDiscoveryResult, TomTomFailure>) {
        guard var entry = cityDiscoveryEntries[key], entry.token == token else { return }
        entry.token = nil
        entry.task = nil
        switch result {
        case .success(let discovered):
            entry.result = discovered
            entry.issue = nil
        case .failure(let failure):
            if failure == .rateLimited {
                rateLimitedUntil = dependencies.now().addingTimeInterval(60)
            }
            if let issue = CityDiscoveryIssue(failure) {
                entry.issue = issue
            }
        }
        cityDiscoveryEntries[key] = entry
    }

    /// A new, changed, or removed key can fix what a missing or rejected key broke, so those failures are
    /// forgotten (and the next plain refresh asks again).
    func clearKeyIssuesOfCityDiscovery() {
        for (key, entry) in cityDiscoveryEntries {
            switch entry.issue {
            case .missingKey?, .invalidKey?, .rateLimited?:
                cityDiscoveryEntries[key]?.issue = nil
            default:
                break
            }
        }
    }
}
