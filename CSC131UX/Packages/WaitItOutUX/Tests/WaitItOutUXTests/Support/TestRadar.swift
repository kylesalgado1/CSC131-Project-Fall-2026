import Foundation
import XCTest
@testable import WaitItOutUX

// Doubles and fixtures for the Traffic Radar's model tests: a scripted location source, a
// speaker that records instead of speaking, a route provider that waits to be answered, and a
// model wired to all of them. No device location, no speech and no network are used.

/// Location source that reports what the test tells it to. `start` answers at once with the
/// authorization, as a real source does after asking the driver.
@MainActor
final class ScriptedVehicleLocator: VehicleLocating {
    private(set) var authorization: VehicleLocationAuthorization
    /// What the driver answers when `start` asks. `nil` leaves the question open.
    var answerWhenAsked: VehicleLocationAuthorization?
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private(set) var isRunning = false
    /// How often `start` had to ask the driver.
    private(set) var askCount = 0
    /// Every handler `start` was given, oldest first.
    private var handlers: [@MainActor (VehicleLocationEvent) -> Void] = []

    init(authorization: VehicleLocationAuthorization = .authorized, answerWhenAsked: VehicleLocationAuthorization? = nil) {
        self.authorization = authorization
        self.answerWhenAsked = answerWhenAsked
    }

    func start(onEvent: @escaping @MainActor (VehicleLocationEvent) -> Void) {
        startCount += 1
        isRunning = true
        handlers.append(onEvent)
        if authorization == .notDetermined {
            askCount += 1
            if let answerWhenAsked {
                authorization = answerWhenAsked
            }
        }
        onEvent(.authorization(authorization))
    }

    func stop() {
        stopCount += 1
        isRunning = false
    }

    /// The driver changed the setting while the radar is open.
    func setAuthorization(_ authorization: VehicleLocationAuthorization) {
        self.authorization = authorization
        if isRunning {
            handlers.last?(.authorization(authorization))
        }
    }

    /// Reports a fix to the running session. Nothing is reported after `stop`.
    func send(_ fix: VehicleFix) {
        guard isRunning else { return }
        handlers.last?(.fix(fix))
    }

    /// Reports to a handler of an earlier `start`, whether or not the locator was stopped
    /// since: a report that was already on its way when the session ended.
    func sendLate(_ event: VehicleLocationEvent, toHandler index: Int) {
        guard handlers.indices.contains(index) else { return }
        handlers[index](event)
    }
}

/// Speaker that records every sentence instead of speaking it.
@MainActor
final class RecordingRadarSpeaker: RadarSpeaking {
    private(set) var spoken: [String] = []
    private(set) var stopCount = 0

    func speak(_ sentence: String) {
        spoken.append(sentence)
    }

    func stop() {
        stopCount += 1
    }
}

/// Display waker that records every switch instead of touching the system's idle timer.
@MainActor
final class RecordingRadarDisplayWaker: RadarDisplayWaking {
    /// Every value `setKeptAwake` was called with, oldest first.
    private(set) var calls: [Bool] = []

    /// Whether the display is kept awake now: the last call wins. False before any call.
    var isKeptAwake: Bool {
        calls.last ?? false
    }

    func setKeptAwake(_ isKeptAwake: Bool) {
        calls.append(isKeptAwake)
    }
}

/// Route provider that holds every request until the test answers it, with a whole route
/// answer or a failure, and ignores cancellation.
actor GatedRouteAnswerProvider: RouteProviding {
    private(set) var requests: [RoutePair] = []
    private var waiting: [Int: CheckedContinuation<RouteAnswer, Error>] = [:]

    func requestCount() -> Int {
        requests.count
    }

    @discardableResult
    func answer(_ index: Int, with answer: RouteAnswer) -> Bool {
        guard let continuation = waiting.removeValue(forKey: index) else { return false }
        continuation.resume(returning: answer)
        return true
    }

    @discardableResult
    func fail(_ index: Int, with error: Error) -> Bool {
        guard let continuation = waiting.removeValue(forKey: index) else { return false }
        continuation.resume(throwing: error)
        return true
    }

    func route(from origin: GeoCoordinate, to destination: GeoCoordinate) async throws -> RouteGeometry {
        try await routeAnswer(from: origin, to: destination).geometry
    }

    func routeAnswer(from origin: GeoCoordinate, to destination: GeoCoordinate) async throws -> RouteAnswer {
        let index = requests.count
        requests.append(RoutePair(origin: origin, destination: destination))
        return try await withCheckedThrowingContinuation { continuation in
            waiting[index] = continuation
        }
    }
}

/// Routes, congestion and fixes for the radar's model tests. The test route runs due north
/// from `RadarTestFixtures.origin` and is as long on the ground as its driving distance says,
/// so a fix `n` miles north of the origin is at route mile `n`.
enum RadarModelFixtures {
    /// The test route's length in miles.
    static let routeMiles: Double = 10

    /// A moderate zone from mile 4 to mile 6 with a 6 minute delay.
    static let zoneA = CongestionZone(id: "a", startMiles: 4, endMiles: 6, severity: .moderate, delayMinutes: 6, roadName: "US-50 East", direction: .north, kind: .jam)
    /// A heavy zone from mile 8 to mile 9 with a 12 minute delay.
    static let zoneB = CongestionZone(id: "b", startMiles: 8, endMiles: 9, severity: .heavy, delayMinutes: 12, roadName: "I-80 East", direction: .north, kind: .jam)

    /// The straight route due north, with a point every mile.
    static func northGeometry(miles: Double = routeMiles, isFallback: Bool = false) -> RouteGeometry {
        let steps = max(1, Int(miles.rounded()))
        return RouteGeometry(
            points: (0...steps).map { RadarTestFixtures.north(miles * Double($0) / Double(steps)) },
            distanceMiles: miles,
            sourceLabel: isFallback ? "OSRM" : "TomTom",
            isFallback: isFallback,
            isFixture: false
        )
    }

    /// Another route from the same start: due east, with a point every mile.
    static func eastGeometry(miles: Double = 8) -> RouteGeometry {
        let steps = max(1, Int(miles.rounded()))
        return RouteGeometry(
            points: (0...steps).map { RadarTestFixtures.east(miles * Double($0) / Double(steps)) },
            distanceMiles: miles,
            sourceLabel: "TomTom",
            isFallback: false,
            isFixture: false
        )
    }

    /// Congestion the live service reported.
    static func congestion(_ zones: [CongestionZone] = [zoneA, zoneB], checkedAt: Date, origin: RouteCongestion.Origin = .tomTom) -> RouteCongestion {
        RouteCongestion(zones: zones, roads: [], checkedAt: checkedAt, origin: origin)
    }

    /// A route answer on the north route.
    static func answer(_ congestion: RouteCongestion?, geometry: RouteGeometry = northGeometry()) -> RouteAnswer {
        RouteAnswer(geometry: geometry, traffic: nil, congestion: congestion)
    }

    /// A fix at a route mile of the north route, `eastMiles` to its side.
    static func fix(mile: Double, eastMiles: Double = 0, accuracy: Double = 10, mph: Double? = 30, at time: Date) -> VehicleFix {
        VehicleFix(
            coordinate: RadarTestFixtures.east(eastMiles, of: RadarTestFixtures.north(mile)),
            horizontalAccuracyMeters: accuracy,
            speedMetersPerSecond: mph.map { $0 / VehicleTracker.mphPerMeterPerSecond },
            timestamp: time
        )
    }

    /// A fix at a mile of the east route.
    static func eastFix(mile: Double, mph: Double? = 30, at time: Date) -> VehicleFix {
        VehicleFix(
            coordinate: RadarTestFixtures.east(mile),
            horizontalAccuracyMeters: 10,
            speedMetersPerSecond: mph.map { $0 / VehicleTracker.mphPerMeterPerSecond },
            timestamp: time
        )
    }

    /// A model on the team backend with a route provider and, unless left out, a location
    /// source and a speaker, both handed over inside the `LiveBackend` as the host does.
    @MainActor
    static func makeLiveModel(
        clock: any WallClock,
        routes: (any RouteProviding)?,
        locator: (any VehicleLocating)?,
        speaker: (any RadarSpeaking)? = nil,
        waker: (any RadarDisplayWaking)? = nil,
        store: any PreferencesStoring = InMemoryPreferencesStore()
    ) -> WaitItOutModel {
        WaitItOutModel(
            clock: clock,
            preferencesStore: store,
            activityRepository: ScriptedActivityRepository(initial: []),
            weekCalculator: WeekCalculator(timeZone: TestFixtures.pacific, locale: TestFixtures.enUS),
            sampleCampus: .demoCampus,
            prototypeInfo: PrototypeInfo(appName: "Test", version: "1", build: "1"),
            liveBackend: LiveBackend(
                commuteEstimator: ScriptedCommuteEstimator { _ in .unavailable(message: "No trips in this test.") },
                routeProvider: routes,
                configuration: BackendConfiguration(defaultBaseURL: TestBackend.baseURL),
                vehicleLocator: locator,
                radarSpeaker: speaker,
                radarDisplayWaker: waker
            )
        )
    }

    /// A standalone model, which runs the simulated drive. The location source and the
    /// speaker are handed straight to the model, since there is no `LiveBackend`.
    @MainActor
    static func makeDemoModel(
        clock: any WallClock,
        locator: (any VehicleLocating)? = nil,
        speaker: (any RadarSpeaking)? = nil,
        waker: (any RadarDisplayWaking)? = nil,
        store: any PreferencesStoring = InMemoryPreferencesStore()
    ) -> WaitItOutModel {
        WaitItOutModel(
            clock: clock,
            preferencesStore: store,
            activityRepository: InMemoryActivityRepository(),
            weekCalculator: WeekCalculator(timeZone: TestFixtures.pacific, locale: TestFixtures.enUS),
            sampleCampus: .demoCampus,
            prototypeInfo: PrototypeInfo(appName: "Test", version: "1", build: "1"),
            vehicleLocator: locator,
            radarSpeaker: speaker,
            radarDisplayWaker: waker
        )
    }
}
