import Foundation
import Synchronization
import TomTomKit
import XCTest
@testable import WaitItOutCore

enum Fixtures {
    static let zone = ScheduleDefaults.campusTimeZone
    static let calendar = Calendar.gregorian(in: zone)

    static func date(_ year: Int, _ month: Int, _ day: Int) -> LocalDate {
        LocalDate(year: year, month: month, day: day)
    }

    static func time(_ hour: Int, _ minute: Int) -> LocalTime {
        LocalTime(hour: hour, minute: minute)
    }

    /// An instant from wall-clock parts in `zone`.
    static func instant(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, in zone: TimeZone = Fixtures.zone) -> Date {
        let calendar = Calendar.gregorian(in: zone)
        return LocalTimeResolver.instant(of: LocalTime(hour: hour, minute: minute), on: LocalDate(year: year, month: month, day: day), in: calendar)
            ?? Date(timeIntervalSinceReferenceDate: 0)
    }

    static func coordinate(_ latitude: Double, _ longitude: Double) -> GeoCoordinate {
        .clamped(latitude: latitude, longitude: longitude)
    }

    static let elsewhere = Place(name: "Library", address: "2000 State University Dr", coordinate: coordinate(38.5585, -121.4250), tomTomID: "tt-library")

    /// Monday, November 2, 2026, 7:00 AM Pacific.
    static let monday7AM = instant(2026, 11, 2, 7, 0)

    /// A TomTom answer. `timeOfDay` adds the comparison times TomTom sends for
    /// `computeTravelTimeFor=all`, including the time-of-day (historic) traffic time that makes a
    /// later trip a forecast; without it a later trip is only a typical estimate.
    static func estimate(minutes: Double, delay: Double = 0, meters: Int = 11_500, timeOfDay: Bool = false) -> RouteEstimate {
        RouteEstimate(
            travelTime: minutes * 60,
            trafficDelay: delay * 60,
            lengthInMeters: meters,
            departureTime: nil,
            arrivalTime: nil,
            noTrafficTravelTime: timeOfDay ? minutes * 50 : nil,
            historicTrafficTravelTime: timeOfDay ? minutes * 60 : nil,
            liveTrafficIncidentsTravelTime: timeOfDay ? minutes * 60 : nil,
            path: [coordinate(38.4088, -121.3716), coordinate(38.5, -121.4), coordinate(38.5610, -121.4237)]
        )
    }

    static func oneTime(
        _ title: String = "Seminar",
        on date: LocalDate,
        start: LocalTime,
        end: LocalTime,
        arrival: LocalTime,
        arrivalDayOffset: Int = 0,
        zone: String = Fixtures.zone.identifier,
        destination: Destination = .campus
    ) -> Activity {
        Activity(
            title: title,
            date: date,
            startTime: start,
            endTime: end,
            arrivalTime: arrival,
            arrivalDayOffset: arrivalDayOffset,
            timeZoneIdentifier: zone,
            destination: destination
        )
    }

    static func weekly(
        _ title: String = "Class",
        firstDate: LocalDate,
        days: Set<Int>,
        start: LocalTime,
        end: LocalTime,
        arrival: LocalTime,
        zone: String = Fixtures.zone.identifier
    ) -> Activity {
        Activity(
            title: title,
            date: firstDate,
            startTime: start,
            endTime: end,
            arrivalTime: arrival,
            timeZoneIdentifier: zone,
            repeatWeekdays: days
        )
    }
}

/// A clock tests move by hand.
final class TestClock: Sendable {
    private let current: Mutex<Date>

    init(_ start: Date) {
        current = Mutex(start)
    }

    var now: Date { current.withLock { $0 } }

    func advance(by seconds: TimeInterval) {
        current.withLock { $0 = $0.addingTimeInterval(seconds) }
    }

    func set(_ date: Date) {
        current.withLock { $0 = date }
    }
}

/// Holds every route request until the test answers it, in any order.
final class ControlledRoutes: RouteEstimating {
    struct Request: Sendable {
        let query: RouteQuery
        let key: TomTomAPIKey?
        let continuation: CheckedContinuation<Result<RouteEstimate, TomTomFailure>, Never>
    }

    private let pending = Mutex<[Request]>([])
    private let received = Mutex<[RouteQuery]>([])

    func estimate(_ query: RouteQuery, key: TomTomAPIKey?, now: Date) async -> Result<RouteEstimate, TomTomFailure> {
        await withCheckedContinuation { continuation in
            pending.withLock { $0.append(Request(query: query, key: key, continuation: continuation)) }
            received.withLock { $0.append(query) }
        }
    }

    var pendingQueries: [RouteQuery] { pending.withLock { $0.map(\.query) } }
    var pendingCount: Int { pending.withLock { $0.count } }
    var totalRequests: Int { received.withLock { $0.count } }
    /// Every query ever sent, answered or not, in order.
    var receivedQueries: [RouteQuery] { received.withLock { $0 } }

    /// Answers the oldest pending request for `arriveAt` (or the oldest of all).
    @discardableResult
    func answer(arriveAt: Date? = nil, with result: Result<RouteEstimate, TomTomFailure>) -> Bool {
        answer(where: { arriveAt == nil || $0.arriveAt == arriveAt }, with: result)
    }

    /// Answers the oldest pending request that `matches`.
    @discardableResult
    func answer(where matches: (RouteQuery) -> Bool, with result: Result<RouteEstimate, TomTomFailure>) -> Bool {
        let request: Request? = pending.withLock { list in
            guard let index = list.firstIndex(where: { matches($0.query) }) else { return nil }
            return list.remove(at: index)
        }
        request?.continuation.resume(returning: result)
        return request != nil
    }

    func answerAll(with result: Result<RouteEstimate, TomTomFailure>) {
        let all = pending.withLock { list -> [Request] in
            defer { list.removeAll() }
            return list
        }
        for request in all {
            request.continuation.resume(returning: result)
        }
    }
}

/// Answers every request at once with a fixed result.
final class FixedRoutes: RouteEstimating {
    private let result: Mutex<Result<RouteEstimate, TomTomFailure>>
    private let count = Mutex(0)

    init(_ result: Result<RouteEstimate, TomTomFailure>) {
        self.result = Mutex(result)
    }

    func set(_ newResult: Result<RouteEstimate, TomTomFailure>) {
        result.withLock { $0 = newResult }
    }

    var requestCount: Int { count.withLock { $0 } }

    func estimate(_ query: RouteQuery, key: TomTomAPIKey?, now: Date) async -> Result<RouteEstimate, TomTomFailure> {
        count.withLock { $0 += 1 }
        guard key != nil else { return .failure(.missingAPIKey) }
        return result.withLock { $0 }
    }
}

/// Answers every request at once from a script that sees the query, such as a drive whose
/// length depends on when it leaves. Records every query.
final class ScriptedRoutes: RouteEstimating {
    private let script: Mutex<@Sendable (RouteQuery) -> Result<RouteEstimate, TomTomFailure>>
    private let received = Mutex<[RouteQuery]>([])

    init(_ script: @escaping @Sendable (RouteQuery) -> Result<RouteEstimate, TomTomFailure>) {
        self.script = Mutex(script)
    }

    func set(_ newScript: @escaping @Sendable (RouteQuery) -> Result<RouteEstimate, TomTomFailure>) {
        script.withLock { $0 = newScript }
    }

    var receivedQueries: [RouteQuery] { received.withLock { $0 } }

    func estimate(_ query: RouteQuery, key: TomTomAPIKey?, now: Date) async -> Result<RouteEstimate, TomTomFailure> {
        received.withLock { $0.append(query) }
        guard key != nil else { return .failure(.missingAPIKey) }
        let answer = script.withLock { $0 }
        return answer(query)
    }
}

final class StubPlaces: PlaceSearching {
    func suggestions(for text: String, near: GeoCoordinate?, limit: Int, key: TomTomAPIKey?) async -> Result<[PlaceSuggestion], TomTomFailure> {
        guard key != nil else { return .failure(.missingAPIKey) }
        return .success([])
    }
}

/// A plausible-looking key that is not a real one.
let testAPIKey = "TESTKEY0000000000000000000000abcd"

@MainActor
func makeModel(
    clock: TestClock,
    store: InMemoryScheduleStore = InMemoryScheduleStore(),
    routes: any RouteEstimating = FixedRoutes(.success(Fixtures.estimate(minutes: 25))),
    key: String? = testAPIKey,
    activities: [Activity] = [],
    areaTraffic: any AreaTrafficFetching = UnconfiguredAreaTraffic(),
    cityFinder: any NearbyCityFinding = UnconfiguredCityFinding()
) async -> WaitItOutModel {
    if !activities.isEmpty {
        try? await store.saveActivities(activities)
    }
    let model = WaitItOutModel(dependencies: .init(
        now: { clock.now },
        store: store,
        routes: routes,
        places: StubPlaces(),
        keyStore: InMemoryAPIKeyStore(key: key),
        draftEstimateDelay: .zero,
        areaTraffic: areaTraffic,
        cityFinder: cityFinder
    ))
    await model.load()
    return model
}

/// Polls the main actor until `condition` holds or two seconds pass.
@MainActor
func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + .seconds(2)
    while !condition() {
        if ContinuousClock.now > deadline { return false }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

/// Lets queued main-actor work run.
@MainActor
func settle() async {
    for _ in 0..<20 {
        await Task.yield()
    }
    try? await Task.sleep(for: .milliseconds(20))
}

/// Fails the test when `condition` does not hold within two seconds.
@MainActor
func expectEventually(_ message: String = "", file: StaticString = #filePath, line: UInt = #line, _ condition: @MainActor () -> Bool) async {
    let held = await eventually(condition)
    XCTAssertTrue(held, message, file: file, line: line)
}

extension TrafficRadius {
    /// The 10 mile radius the earlier tests use as "the other one".
    static let ten = TrafficRadius(miles: 10) ?? .minimum
}
