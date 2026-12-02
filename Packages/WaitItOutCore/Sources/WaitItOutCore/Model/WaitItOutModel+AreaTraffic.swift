import Foundation
import TomTomKit

/// Where traffic around home is asked and stored: one entry per (home, radius), so an answer for an
/// older home or radius can only ever land on that older entry.
public struct AreaTrafficKey: Hashable, Sendable {
    public let home: GeoCoordinate
    public let radius: TrafficRadius

    public init(home: GeoCoordinate, radius: TrafficRadius) {
        self.home = home
        self.radius = radius
    }
}

/// How long a traffic answer counts as current. The free quota is 2,500 Incident Details requests a
/// month, so it is asked again only when it is older than this and the Trip tab asks.
public enum AreaTrafficFreshness {
    public static let lifetime: TimeInterval = 10 * 60
    /// A failed request that can be retried is tried again only after this long.
    public static let retryInterval: TimeInterval = 60

    public static func isOutOfDate(fetchedAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(fetchedAt) >= lifetime
    }
}

/// A traffic answer as views show it.
public struct AreaTrafficStatus: Hashable, Sendable {
    public let summary: AreaTrafficSummary
    /// When TomTom answered: "Updated 10:05 PM" is `Fmt.updated(fetchedAt, now:)`.
    public let fetchedAt: Date
    /// Older than its lifetime, or kept after an update failed. Always marked so on screen.
    public let isOutOfDate: Bool
    /// A newer answer has been asked for.
    public let isUpdating: Bool
    /// Why the latest update failed, when it did.
    public let issue: TrafficIssue?

    public init(summary: AreaTrafficSummary, fetchedAt: Date, isOutOfDate: Bool, isUpdating: Bool, issue: TrafficIssue?) {
        self.summary = summary
        self.fetchedAt = fetchedAt
        self.isOutOfDate = isOutOfDate
        self.isUpdating = isUpdating
        self.issue = issue
    }
}

/// The traffic tile's state for the current home and radius.
public enum AreaTrafficState: Hashable, Sendable {
    /// Asking TomTom, or not asked yet, with no earlier answer to show.
    case loading
    /// An answer: current, or out of date and marked so.
    case ready(AreaTrafficStatus)
    /// No answer, and why.
    case unavailable(TrafficIssue)
    /// There is no TomTom API key, so nothing can be asked.
    case needsKey

    public var status: AreaTrafficStatus? {
        if case .ready(let status) = self { return status }
        return nil
    }
}

struct AreaTrafficSnapshot: Sendable {
    let summary: AreaTrafficSummary
    let fetchedAt: Date
}

struct AreaTrafficEntry: Sendable {
    var lastGood: AreaTrafficSnapshot?
    var issue: TrafficIssue?
    /// The request in flight. An answer carrying any other token is ignored.
    var token: UUID?
    /// The task making it, so dropping the traffic answers (the key was removed) stops the remaining boxes.
    var task: Task<Void, Never>?
    var attemptedAt: Date?
}

/// Asks Incident Details about every box of a plan, one at a time.
enum AreaTrafficRunner {
    /// Sequential, so the shared gate spaces the boxes. All or nothing: the first failure ends it, sends no
    /// further box, and is the answer, so a partly covered area is never reported as the whole. Otherwise the
    /// boxes' incidents merged by id (`TrafficIncident.merged`).
    static func incidents(
        in plan: TrafficAreaPlan,
        apiKey: TomTomAPIKey?,
        fetcher: any AreaTrafficFetching
    ) async -> Result<[TrafficIncident], TomTomFailure> {
        var answers: [[TrafficIncident]] = []
        for query in plan.queries {
            if Task.isCancelled { return .failure(.cancelled) }
            switch await fetcher.incidents(in: query, key: apiKey) {
            case .success(let incidents): answers.append(incidents)
            case .failure(let failure): return .failure(failure)
            }
        }
        return .success(TrafficIncident.merged(answers))
    }
}

extension WaitItOutModel {
    // MARK: State

    public var trafficRadius: TrafficRadius { preferences.trafficRadius }

    /// What the traffic tile is about: home and the chosen radius. Views refresh when it changes.
    public var areaTrafficKey: AreaTrafficKey {
        AreaTrafficKey(home: preferences.home.coordinate, radius: preferences.trafficRadius)
    }

    /// The answer for the current home and radius. An answer for any other home or radius is never shown.
    public var areaTrafficState: AreaTrafficState {
        let now = currentTime
        let entry = areaTrafficEntries[areaTrafficKey]
        if let good = entry?.lastGood {
            let issue = entry?.issue
            return .ready(AreaTrafficStatus(
                summary: good.summary,
                fetchedAt: good.fetchedAt,
                isOutOfDate: issue != nil || AreaTrafficFreshness.isOutOfDate(fetchedAt: good.fetchedAt, now: now),
                isUpdating: entry?.token != nil,
                issue: issue
            ))
        }
        if apiKey == nil { return .needsKey }
        if entry?.token != nil { return .loading }
        if let issue = entry?.issue { return .unavailable(issue) }
        if let until = rateLimitedUntil, until > now {
            // Not asked during TomTom's cooldown: say so rather than look like it is loading.
            return .unavailable(.rateLimited)
        }
        return .loading
    }

    // MARK: Requests

    /// "Above 25 mi this uses 4 TomTom requests per refresh." when `radius` needs more than one request
    /// around the current home (one while the circle's square fits TomTom's area limit, a grid of boxes
    /// beyond, see `TrafficAreaPlan`); nil otherwise. Pure, so the slider can show it while dragging.
    public func trafficCostNote(for radius: TrafficRadius) -> String? {
        radius.costNote(near: preferences.home.coordinate)
    }

    /// Asks TomTom for the incidents around home, only when the Trip tab asks: on appearing, on
    /// returning to the foreground, after a radius or home change, and for the refresh button. Never from
    /// the minute tick, because the free quota is small. Without `force` nothing is asked while the
    /// answer for this home and radius is under `AreaTrafficFreshness.lifetime` old, while a request is in
    /// flight, or after a failure that waits for the person (a key problem); a failure that can pass
    /// (offline, timeout, server) is retried after a minute. Neither asks during a rate-limit cooldown: a
    /// refresh then says so instead. Does nothing before `load()`, or without a key.
    ///
    /// A radius above one request's area asks for several boxes one after another and shows the merged
    /// answer; if any box fails the whole refresh fails and the last good answer stays, marked out of date.
    ///
    /// It also finds the nearby city names once per home and radius (see `refreshCityDiscovery`), which is
    /// nine Search requests that a plain refresh never repeats. `force` repeats them only after a failure.
    public func refreshAreaTraffic(force: Bool = false) {
        guard isLoaded, apiKey != nil else { return }
        currentTime = dependencies.now()
        let now = currentTime
        let key = areaTrafficKey
        // City names depend only on home and radius, so they are found (or not) whatever the incident
        // answer's age; the check does nothing once they are known.
        refreshCityDiscovery(force: force)
        var entry = areaTrafficEntries[key] ?? AreaTrafficEntry()
        guard entry.token == nil else { return }
        guard force || isAreaTrafficDue(entry, now: now) else { return }
        if let until = rateLimitedUntil, until > now {
            entry.issue = .rateLimited
            entry.attemptedAt = now
            areaTrafficEntries[key] = entry
            return
        }
        guard let plan = TrafficAreaPlan(center: key.home, radiusMeters: key.radius.meters) else {
            entry.issue = .rejected
            entry.attemptedAt = now
            areaTrafficEntries[key] = entry
            return
        }
        let token = UUID()
        entry.token = token
        entry.attemptedAt = now
        areaTrafficEntries[key] = entry
        let fetcher = dependencies.areaTraffic
        let tomTomKey = apiKey
        areaTrafficEntries[key]?.task = Task { [weak self] in
            let result = await AreaTrafficRunner.incidents(in: plan, apiKey: tomTomKey, fetcher: fetcher)
            self?.finishAreaTraffic(key, token: token, result: result)
        }
    }

    /// Remembers the radius, then asks for the new one when it has no current answer (a radius already
    /// answered within the lifetime is shown as it is). New radii cost requests (see
    /// `TrafficRadius.incidentRequestCount(near:)`, and nine more for the city names), so the slider calls this only when
    /// the drag ends, never on each step.
    public func setTrafficRadius(_ radius: TrafficRadius) {
        guard radius != preferences.trafficRadius else { return }
        preferences.trafficRadius = radius
        persistPreferences()
        refreshAreaTraffic()
    }

    /// Drops every traffic answer, and with it the right of requests in flight to land. Traffic is never
    /// stored on disk, so this is all "forgetting" it takes. Removing the TomTom key does it.
    public func forgetAreaTraffic() {
        for entry in areaTrafficEntries.values {
            entry.task?.cancel()
        }
        areaTrafficEntries = [:]
        forgetCityDiscovery()
    }

    /// Launch and foreground ask only when the Trip tab is the one on screen.
    func refreshAreaTrafficIfShown() {
        if selectedTab == .map { refreshAreaTraffic() }
    }

    private func isAreaTrafficDue(_ entry: AreaTrafficEntry, now: Date) -> Bool {
        if let issue = entry.issue {
            guard issue.retriesOnRefresh, let attempted = entry.attemptedAt else { return false }
            return now.timeIntervalSince(attempted) >= AreaTrafficFreshness.retryInterval
        }
        if let good = entry.lastGood {
            return AreaTrafficFreshness.isOutOfDate(fetchedAt: good.fetchedAt, now: now)
        }
        return true
    }

    /// Applies an answer only while its token is the entry's current one, so a slow answer to an earlier
    /// request, or one for an older home or radius, never replaces a newer one. The last good answer is
    /// kept when an update fails.
    func finishAreaTraffic(_ key: AreaTrafficKey, token: UUID, result: Result<[TrafficIncident], TomTomFailure>) {
        guard var entry = areaTrafficEntries[key], entry.token == token else { return }
        entry.token = nil
        entry.task = nil
        let fetchedAt = dependencies.now()
        switch result {
        case .success(let incidents):
            entry.lastGood = AreaTrafficSnapshot(
                summary: AreaTrafficSummarizer.summarize(incidents, home: key.home, radius: key.radius),
                fetchedAt: fetchedAt
            )
            entry.issue = nil
        case .failure(let failure):
            if failure == .rateLimited {
                rateLimitedUntil = fetchedAt.addingTimeInterval(60)
            }
            if let issue = TrafficIssue(failure) {
                entry.issue = issue
            }
        }
        areaTrafficEntries[key] = entry
    }

    /// A new, changed, or removed key can fix what a missing or rejected key broke, so those failures are
    /// forgotten. Nothing is asked here: the Trip tab asks when it is shown.
    func clearKeyIssuesOfAreaTraffic() {
        clearKeyIssuesOfCityDiscovery()
        for (key, entry) in areaTrafficEntries {
            switch entry.issue {
            case .missingKey?, .invalidKey?, .notEnabled?, .rateLimited?:
                areaTrafficEntries[key]?.issue = nil
            default:
                break
            }
        }
    }
}
