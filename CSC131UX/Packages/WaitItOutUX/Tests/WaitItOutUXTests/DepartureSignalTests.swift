import SwiftUI
import XCTest
@testable import WaitItOutUX

/// The Map's departure signal and the lighting styles (shared lighting spec, sections 1 and 3).
/// The signal only presents the existing forecast: a current backend recommendation, or the
/// demo's local leave-home time. Everything else is neutral, and a planned departure that has
/// passed stays "prepare" until the backend itself says to leave now.
///
/// Fixture clock: Mon 2026-10-26, departures at 07:30 PDT, ideal arrival 08:15.
final class DepartureSignalTests: XCTestCase {
    private let departure = TestFixtures.date(2026, 10, 26, 7, 30)
    private let arrival = TestFixtures.date(2026, 10, 26, 8, 15)
    private let asked = TestFixtures.date(2026, 10, 26, 6, 0)

    private func backend(_ advice: DepartureAdvice, lateBy: TimeInterval? = nil, source: RecommendationSource = TestBackend.liveSource) throws -> DepartureCalculation {
        let recommendation = TestBackend.recommendation(
            advice: advice,
            departure: departure,
            arrival: arrival.addingTimeInterval(lateBy ?? -10 * 60),
            lateBy: lateBy,
            generatedAt: asked,
            source: source
        )
        return try DepartureCalculation.make(idealArrival: arrival, recommendation: recommendation).get()
    }

    /// A demo estimate: 45 minutes of simulated travel, so leave home at 07:30.
    private func demo(simulated: Bool = true) throws -> DepartureCalculation {
        let estimate = CommuteEstimate(travelTime: 45 * 60, sourceLabel: "Test provider", estimatedAt: asked, isSimulated: simulated)
        return try DepartureCalculation.make(idealArrival: arrival, estimate: estimate).get()
    }

    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        TestFixtures.date(2026, 10, 26, hour, minute, second)
    }

    // MARK: Backend recommendation

    func testWaitAndLeaveLaterAreWaitUntilTheTenMinuteLead() throws {
        XCTAssertEqual(DepartureSignal.prepareLead, 10 * 60)
        for advice in [DepartureAdvice.wait, .leaveLater] {
            let state = DepartureState.success(try backend(advice))
            XCTAssertEqual(DepartureSignal.make(state: state, now: at(6, 0)), .wait, "\(advice)")
            XCTAssertEqual(DepartureSignal.make(state: state, now: at(7, 19, 59)), .wait, "\(advice): just over 10 minutes before")
            XCTAssertEqual(DepartureSignal.make(state: state, now: at(7, 20)), .prepare, "\(advice): exactly 10 minutes before")
            XCTAssertEqual(DepartureSignal.make(state: state, now: at(7, 29, 59)), .prepare, "\(advice)")
        }
    }

    func testAPlannedTimeThatPassedHoldsPrepareAndNeverTurnsGreenLocally() throws {
        for advice in [DepartureAdvice.wait, .leaveLater] {
            let state = DepartureState.success(try backend(advice))
            XCTAssertEqual(DepartureSignal.make(state: state, now: at(7, 30)), .prepare, "\(advice): at the planned time")
            XCTAssertEqual(DepartureSignal.make(state: state, now: at(7, 31)), .prepare, "\(advice): held after the planned time")
            XCTAssertEqual(DepartureSignal.make(state: state, now: at(9, 0)), .prepare, "\(advice): only the backend's leave now turns it green")
            XCTAssertNotEqual(LightingStyle.departure(DepartureSignal.make(state: state, now: at(7, 45))).tintKind, .green)
        }
    }

    func testLeaveNowIsLeaveIncludingWhenLate() throws {
        let onTime = DepartureState.success(try backend(.leaveNow))
        XCTAssertEqual(DepartureSignal.make(state: onTime, now: at(6, 0)), .leave)
        XCTAssertEqual(DepartureSignal.make(state: onTime, now: at(7, 30)), .leave)
        let late = DepartureState.success(try backend(.leaveNow, lateBy: 20 * 60))
        XCTAssertEqual(DepartureSignal.make(state: late, now: at(7, 30)), .leave, "The backend still says leave now")
        XCTAssertEqual(DepartureSignal.make(state: late, now: at(9, 0)), .leave)
    }

    func testAFixtureRecommendationFollowsTheBackendNotTheDemoRule() throws {
        let fixture = RecommendationSource(baseline: .fixture, usedFallback: false, hasLiveTraffic: false)
        let calculation = try backend(.leaveLater, source: fixture)
        XCTAssertTrue(calculation.isSimulated, "A fixture recommendation counts as simulated")
        XCTAssertEqual(DepartureSignal.make(state: .success(calculation), now: at(7, 31)), .prepare, "Held, not the demo's green")
    }

    // MARK: Demo data

    func testDemoTimingFromTheLocalLeaveHomeTime() throws {
        let state = DepartureState.success(try demo())
        XCTAssertNil(state.calculation?.recommendation)
        XCTAssertEqual(DepartureSignal.make(state: state, now: at(7, 19, 59)), .wait)
        XCTAssertEqual(DepartureSignal.make(state: state, now: at(7, 20)), .prepare)
        XCTAssertEqual(DepartureSignal.make(state: state, now: at(7, 29, 59)), .prepare)
        XCTAssertEqual(DepartureSignal.make(state: state, now: at(7, 30)), .leave, "At the leave-home time")
        XCTAssertEqual(DepartureSignal.make(state: state, now: at(8, 15)), .leave, "Departure passed, arrival not yet")
        XCTAssertEqual(DepartureSignal.make(state: state, now: at(8, 15, 1)), .neutral(.unavailable), "Arrival passed")
    }

    func testAnEstimateThatIsNeitherBackendNorDemoIsNeutral() throws {
        let state = DepartureState.success(try demo(simulated: false))
        XCTAssertEqual(DepartureSignal.make(state: state, now: at(7, 25)), .neutral(.unavailable))
    }

    // MARK: Neutral

    func testEveryOtherStateIsNeutral() throws {
        let calculation = try backend(.leaveNow)
        let now = at(7, 25)
        XCTAssertEqual(DepartureSignal.make(state: .loading, now: now), .neutral(.checking))
        XCTAssertEqual(DepartureSignal.make(state: .refreshing(calculation), now: now), .neutral(.checking))
        XCTAssertEqual(DepartureSignal.make(state: .stale(calculation, .provider(.offline)), now: now), .neutral(.outOfDate))
        XCTAssertEqual(DepartureSignal.make(state: .stale(calculation, .staleServerData), now: now), .neutral(.outOfDate))
        XCTAssertEqual(DepartureSignal.make(state: .error(.providerFailed), now: now), .neutral(.unavailable))
        XCTAssertEqual(DepartureSignal.make(state: .error(.provider(.timedOut)), now: now), .neutral(.unavailable))
        XCTAssertEqual(DepartureSignal.make(state: .unavailable(.noDestination), now: now), .neutral(.unavailable))
        XCTAssertEqual(DepartureSignal.make(state: .unavailable(.noEstimate(message: "No route.")), now: now), .neutral(.unavailable))
        XCTAssertEqual(DepartureSignal.make(state: .unavailable(.activityEnded), now: now), .neutral(.unavailable))
        XCTAssertEqual(DepartureSignal.make(state: .unavailable(.beyondHorizon), now: now), .neutral(.unavailable))
        XCTAssertEqual(DepartureSignal.make(state: .unavailable(.unsavedChanges), now: now), .neutral(.unavailable))
        XCTAssertEqual(DepartureSignal.make(state: .unavailable(.notYetPlannable(message: "Later.", askAgainAt: at(9, 0))), now: now), .neutral(.unavailable), "no_rush is neutral")
    }

    // MARK: Words

    func testWords() {
        XCTAssertEqual(DepartureSignal.wait.text, "Wait it out")
        XCTAssertEqual(DepartureSignal.prepare.text, "Get ready to leave")
        XCTAssertEqual(DepartureSignal.leave.text, "Time to leave")
        XCTAssertEqual(DepartureSignal.neutral(.unavailable).text, "No departure signal")
        XCTAssertEqual(DepartureSignal.neutral(.checking).text, "No departure signal, Checking…")
        XCTAssertEqual(DepartureSignal.neutral(.outOfDate).text, "No departure signal, Out of date")
        XCTAssertEqual(DepartureSignal.prepare.accessibilityLabel(isSimulated: false), "Departure signal: Get ready to leave")
        XCTAssertEqual(DepartureSignal.leave.accessibilityLabel(isSimulated: true), "Departure signal: Time to leave. Simulated test data, not live traffic")
        XCTAssertEqual(DepartureSignal.neutral(.checking).accessibilityLabel(isSimulated: true), "Departure signal: No departure signal, Checking…")
    }

    // MARK: Lighting styles

    func testDepartureStylesMatchTheTable() {
        let wait = LightingStyle.departure(.wait)
        XCTAssertEqual(wait.tintKind, .red)
        XCTAssertEqual(wait.tintKind.hex, 0xEF4444)
        XCTAssertEqual(wait.motion, .breathe)
        XCTAssertEqual(wait.period, 4.0)
        XCTAssertEqual(wait.minGlowOpacity, 0.40)
        XCTAssertEqual(wait.maxGlowOpacity, 0.90)

        let prepare = LightingStyle.departure(.prepare)
        XCTAssertEqual(prepare.tintKind, .yellow)
        XCTAssertEqual(prepare.tintKind.hex, 0xEAB308)
        XCTAssertEqual(prepare.motion, .pulse)
        XCTAssertEqual(prepare.period, 2.6)
        XCTAssertEqual(prepare.minGlowOpacity, 0.45)
        XCTAssertEqual(prepare.maxGlowOpacity, 1.00)

        let leave = LightingStyle.departure(.leave)
        XCTAssertEqual(leave.tintKind, .green)
        XCTAssertEqual(leave.tintKind.hex, 0x22C55E)
        XCTAssertEqual(leave.motion, .breathe)
        XCTAssertEqual(leave.period, 3.0)
        XCTAssertEqual(leave.minGlowOpacity, 0.50)
        XCTAssertEqual(leave.maxGlowOpacity, 1.00)

        for reason in [DepartureSignal.NeutralReason.checking, .outOfDate, .unavailable] {
            XCTAssertEqual(LightingStyle.departure(.neutral(reason)), .neutral)
        }
    }

    func testTrafficStylesMatchTheTable() {
        let light = LightingStyle.traffic(.light)
        XCTAssertEqual(light.tintKind.hex, 0x22C55E)
        XCTAssertEqual(light.motion, .steady)
        XCTAssertNil(light.period)
        XCTAssertEqual(light.minGlowOpacity, 0.85)
        XCTAssertEqual(light.maxGlowOpacity, 0.85)
        XCTAssertFalse(light.animates)

        let moderate = LightingStyle.traffic(.moderate)
        XCTAssertEqual(moderate.tintKind.hex, 0xEAB308)
        XCTAssertEqual(moderate.motion, .breathe)
        XCTAssertEqual(moderate.period, 3.0)
        XCTAssertEqual(moderate.minGlowOpacity, 0.45)
        XCTAssertEqual(moderate.maxGlowOpacity, 0.95)

        let heavy = LightingStyle.traffic(.heavy)
        XCTAssertEqual(heavy.tintKind.hex, 0xEF4444)
        XCTAssertEqual(heavy.motion, .pulse)
        XCTAssertEqual(heavy.period, 4.0)
        XCTAssertEqual(heavy.minGlowOpacity, 0.40)
        XCTAssertEqual(heavy.maxGlowOpacity, 1.00)

        XCTAssertEqual(LightingStyle.traffic(nil), .neutral)
    }

    func testNeutralIsGrayAndStill() {
        let neutral = LightingStyle.neutral
        XCTAssertEqual(neutral.tintKind, .neutral)
        XCTAssertNil(neutral.tintKind.hex)
        XCTAssertEqual(neutral.tint, Color.secondary)
        XCTAssertEqual(neutral.motion, .none)
        XCTAssertNil(neutral.period)
        XCTAssertFalse(neutral.animates)
        XCTAssertFalse(neutral.loops(reduceMotion: false))
        XCTAssertEqual(neutral.minGlowOpacity, neutral.maxGlowOpacity)
    }

    func testEveryLoopIsCalm() {
        let styles = [DepartureSignal.wait, .prepare, .leave].map(LightingStyle.departure) + TrafficLevel.allCases.map(LightingStyle.traffic)
        for style in styles where style.animates {
            XCTAssertGreaterThanOrEqual(style.period ?? 0, 2.4, style.identity)
            XCTAssertLessThan(style.minGlowOpacity, style.maxGlowOpacity, style.identity)
        }
        XCTAssertEqual(Set(styles.map(\.identity)).count, styles.count, "Every state has its own identity")
    }

    func testPrepareToLeaveSwapsToExactlyTheGreen() {
        let prepare = LightingStyle.departure(.prepare)
        let leave = LightingStyle.departure(.leave)
        XCTAssertNotEqual(prepare.identity, leave.identity, "A new identity replaces the animated subtree")
        XCTAssertEqual(leave.tint, LightingTint.green.color)
        XCTAssertEqual(leave.tint, Color(.sRGB, red: 0x22 / 255.0, green: 0xC5 / 255.0, blue: 0x5E / 255.0, opacity: 1))
        XCTAssertNotEqual(leave.tint, prepare.tint)
        XCTAssertNotEqual(leave.tint, LightingTint.yellow.color)
    }

    func testReducedMotionMeansNoLoopAndSteadyAtTheTop() {
        for signal in [DepartureSignal.wait, .prepare, .leave] {
            let style = LightingStyle.departure(signal)
            XCTAssertTrue(style.loops(reduceMotion: false))
            XCTAssertFalse(style.loops(reduceMotion: true))
            XCTAssertEqual(style.glowOpacity(isBright: false, reduceMotion: true), style.maxGlowOpacity)
            XCTAssertEqual(style.glowOpacity(isBright: true, reduceMotion: true), style.maxGlowOpacity)
            XCTAssertEqual(style.glowOpacity(isBright: false, reduceMotion: false), style.minGlowOpacity)
            XCTAssertEqual(style.glowOpacity(isBright: true, reduceMotion: false), style.maxGlowOpacity)
        }
        XCTAssertEqual(LightingStyle.traffic(.light).glowOpacity(isBright: false, reduceMotion: false), 0.85, "Steady")
    }
}
