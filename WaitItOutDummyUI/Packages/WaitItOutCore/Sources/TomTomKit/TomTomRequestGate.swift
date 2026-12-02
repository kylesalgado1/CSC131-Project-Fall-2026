import Foundation

/// Spaces requests (default 250 ms, under TomTom's default 5 QPS) and, after a 429, fails fast with
/// `.rateLimited` until a cooldown (default 60 s) ends. Clients built without a gate are not throttled.
public actor TomTomRequestGate {
    /// Monotonic seconds; only differences matter.
    public typealias Clock = @Sendable () -> TimeInterval
    public typealias Sleeper = @Sendable (TimeInterval) async throws -> Void

    enum Admission: Sendable {
        case granted, rateLimited, cancelled
    }

    private static let origin = ContinuousClock.now

    private let spacing: TimeInterval
    private let cooldown: TimeInterval
    private let now: Clock
    private let sleep: Sleeper
    private var nextSlot = -TimeInterval.infinity
    private var cooldownEnds: TimeInterval?

    public init(
        spacing: TimeInterval = 0.25,
        cooldown: TimeInterval = 60,
        now: @escaping Clock = TomTomRequestGate.monotonicNow,
        sleep: @escaping Sleeper = TomTomRequestGate.taskSleep
    ) {
        self.spacing = spacing.isFinite && spacing > 0 ? spacing : 0
        self.cooldown = cooldown.isFinite && cooldown > 0 ? cooldown : 0
        self.now = now
        self.sleep = sleep
    }

    /// Seconds on `ContinuousClock`, which keeps counting while the device sleeps.
    public static func monotonicNow() -> TimeInterval {
        let elapsed = origin.duration(to: .now).components
        return TimeInterval(elapsed.seconds) + TimeInterval(elapsed.attoseconds) * 1e-18
    }

    public static func taskSleep(_ seconds: TimeInterval) async throws {
        guard seconds > 0 else { return }
        try await Task.sleep(for: .seconds(seconds))
    }

    /// Reserves the next slot before suspending, so concurrent callers never share one.
    func admit() async -> Admission {
        let start = now()
        if isCoolingDown(at: start) { return .rateLimited }
        let slot = max(start, nextSlot)
        nextSlot = slot + spacing
        let wait = slot - start
        if wait > 0 {
            do { try await sleep(wait) } catch { return .cancelled }
        }
        if Task.isCancelled { return .cancelled }
        if isCoolingDown(at: now()) { return .rateLimited }
        return .granted
    }

    func noteRateLimited() {
        cooldownEnds = now() + cooldown
    }

    private func isCoolingDown(at time: TimeInterval) -> Bool {
        guard let ends = cooldownEnds else { return false }
        if time < ends { return true }
        cooldownEnds = nil
        return false
    }
}
