import Foundation
import TomTomKit

/// The longest the person is willing to wait for a shorter drive home: after the activity ends,
/// or after now once it has ended. Only offered values exist, and the setting is remembered for
/// every activity.
public struct WaitLimit: Hashable, Sendable {
    public static let choices = [0, 15, 30, 45, 60, 90, 120, 180]
    /// Up to an hour, as far as the comparison reaches past the end by default.
    public static let standard = WaitLimit(checked: 60)

    public let minutes: Int

    /// Nil unless `minutes` is an offered choice.
    public init?(minutes: Int) {
        guard Self.choices.contains(minutes) else { return nil }
        self.init(checked: minutes)
    }

    private init(checked minutes: Int) {
        self.minutes = minutes
    }

    public var interval: TimeInterval { TimeInterval(minutes * 60) }
}

extension WaitLimit: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let minutes = try container.decode(Int.self)
        guard let limit = WaitLimit(minutes: minutes) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an offered wait limit")
        }
        self = limit
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(minutes)
    }
}

/// What the Leave time card suggests, worked out from the compared departures. It is the best
/// estimate among the times compared, never a promise, and leaving at another time is always
/// the person's choice.
public struct LeaveTimeAdvice: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Leave right away: now once the activity has ended, otherwise when it ends. Waiting
        /// would not save enough driving to be worth it.
        case leaveRightAway
        /// Waiting is expected to shorten the drive enough to be worth the wait.
        case wait
        /// Leaving before the end is expected to shorten the drive enough; only once allowed.
        case leaveEarly
        /// Leaving right away has no estimate yet, so this is the shortest drive among the
        /// times that have one, without a comparison.
        case shortestAvailable
    }

    public let kind: Kind
    /// The departure the advice points to.
    public let recommended: ReturnOption
    /// Leaving right away, which waiting and leaving early are compared with. Nil when that
    /// time has no estimate.
    public let baseline: ReturnOption?
    /// The recommended departure and its neighbors with about the same drive, earliest first.
    /// Starts at the recommended time, except when leaving early, where it ends there.
    public let window: [ReturnOption]
    /// When leaving right away is advised: the later time within the wait limit that would
    /// save the most driving, so the card can show why waiting is not suggested.
    public let bestAlternative: ReturnOption?
    /// How many times had an estimate and fit the person's limits.
    public let comparedCount: Int
    /// How many times still ahead had an estimate at all, early or past the wait limit included:
    /// the evaluated options the advice is the best estimate among.
    public let evaluatedCount: Int
    /// Some estimate behind the advice is out of date (kept after a failed or due update).
    public let usesOutOfDateEstimates: Bool
    /// The oldest TomTom answer behind the advice.
    public let updatedAt: Date

    public init(
        kind: Kind,
        recommended: ReturnOption,
        baseline: ReturnOption?,
        window: [ReturnOption],
        bestAlternative: ReturnOption?,
        comparedCount: Int,
        evaluatedCount: Int? = nil,
        usesOutOfDateEstimates: Bool,
        updatedAt: Date
    ) {
        self.kind = kind
        self.recommended = recommended
        self.baseline = baseline
        self.window = window
        self.bestAlternative = bestAlternative
        self.comparedCount = comparedCount
        self.evaluatedCount = evaluatedCount ?? comparedCount
        self.usesOutOfDateEstimates = usesOutOfDateEstimates
        self.updatedAt = updatedAt
    }

    /// First and last departure of the window. A window of one time starts and ends there.
    public func windowRange(now: Date) -> ClosedRange<Date> {
        let first = window.first?.leaveAt(now: now) ?? recommended.leaveAt(now: now)
        let last = window.last?.leaveAt(now: now) ?? first
        return min(first, last)...max(first, last)
    }

    /// How much later than leaving right away the recommended time leaves; negative when it
    /// leaves early. Nil without a baseline.
    public func shift(now: Date) -> TimeInterval? {
        baseline.map { recommended.leaveAt(now: now).timeIntervalSince($0.leaveAt(now: now)) }
    }

    /// Driving saved against leaving right away, in the minutes the card shows.
    public var drivingMinutesSaved: Int? {
        guard let baseTravel = baseline?.travelTime, let travel = recommended.travelTime else { return nil }
        return Fmt.driveMinutes(baseTravel) - Fmt.driveMinutes(travel)
    }

    /// Minutes between getting home after leaving right away and after the recommended time, as
    /// the arrivals read on screen; positive when the recommended time gets home later.
    public func arrivalMinutesLater(now: Date) -> Int? {
        guard let baseArrival = baseline?.arrivalHome(now: now), let arrival = recommended.arrivalHome(now: now) else { return nil }
        return Fmt.minutesBetweenShownArrivals(baseArrival, arrival)
    }
}

/// Chooses between leaving right away and waiting (or leaving early, once allowed), from the
/// compared departures. Everything is elapsed time, so daylight-saving changes cannot skew it.
public enum LeaveTimeAdvisor {
    /// Waiting (or leaving early) is suggested only when it saves at least this much driving...
    public static let minimumSaving: TimeInterval = 5 * 60
    /// ...and at least a minute of driving for every this many minutes of waiting, so a long
    /// wait for a small saving is never suggested.
    public static let minutesShiftedPerMinuteSaved = 5.0

    /// The driving a departure this far from leaving right away has to save to be suggested.
    public static func requiredSaving(forShift shift: TimeInterval) -> TimeInterval {
        max(minimumSaving, abs(shift) / minutesShiftedPerMinuteSaved)
    }

    /// Estimates are whole seconds; half a second absorbs floating-point noise at the boundary.
    static let tolerance: TimeInterval = 0.5

    /// True for a time that leaves later after the end (or after now, once ended) than the
    /// person is willing to wait.
    public static func exceedsWaitLimit(_ option: ReturnOption, activityEnd: Date, now: Date, waitLimit: WaitLimit) -> Bool {
        option.leaveAt(now: now).timeIntervalSince(max(now, activityEnd)) > waitLimit.interval
    }

    public static func advise(_ options: [ReturnOption], activityEnd: Date, now: Date, allowsLeavingEarly: Bool, waitLimit: WaitLimit) -> LeaveTimeAdvice? {
        let ordered = options.sorted { $0.leaveAt(now: now) < $1.leaveAt(now: now) }
        let candidates = ReturnRecommender.eligible(ordered, allowsLeavingEarly: allowsLeavingEarly, now: now)
            .filter { !exceedsWaitLimit($0, activityEnd: activityEnd, now: now, waitLimit: waitLimit) }
        guard !candidates.isEmpty else { return nil }
        let candidateIDs = Set(candidates.map(\.id))
        // Leaving right away: the first time still ahead that does not leave early, whether or
        // not it has an estimate yet. Without one there is nothing to measure waiting against.
        let rightAway = ordered.first { option in
            !option.requiresLeavingEarly && !(option.timing.instant.map { $0 < now } ?? false)
        }
        // While leaving right away is still being asked about for the first time, wait for it
        // rather than suggest something that its answer may overturn a moment later.
        if rightAway?.state == .loading { return nil }
        let baseline = rightAway.flatMap { candidateIDs.contains($0.id) ? $0 : nil }

        let kind: LeaveTimeAdvice.Kind
        let recommended: ReturnOption
        var bestAlternative: ReturnOption?
        if let baseline, let baseTravel = baseline.travelTime {
            let baseLeave = baseline.leaveAt(now: now)
            let alternatives = candidates.filter { $0.id != baseline.id }
            let worthwhile = alternatives.filter { option in
                guard let travel = option.travelTime else { return false }
                return baseTravel - travel + tolerance >= requiredSaving(forShift: option.leaveAt(now: now).timeIntervalSince(baseLeave))
            }
            if let shortest = worthwhile.compactMap(\.travelTime).min() {
                // Of the drives about as short as the shortest, the one closest to leaving right
                // away: the least waiting, or the least of the activity missed.
                let pick = worthwhile
                    .filter { ($0.travelTime ?? .infinity) <= shortest + ReturnRecommender.similarTravelTime }
                    .min { abs($0.leaveAt(now: now).timeIntervalSince(baseLeave)) < abs($1.leaveAt(now: now).timeIntervalSince(baseLeave)) }
                recommended = pick ?? baseline
                kind = recommended.leaveAt(now: now) < baseLeave ? .leaveEarly : .wait
            } else {
                recommended = baseline
                kind = .leaveRightAway
                bestAlternative = alternatives
                    .filter { !$0.requiresLeavingEarly && $0.leaveAt(now: now) > baseLeave }
                    .max { lhs, rhs in
                        let left = lhs.travelTime ?? .infinity
                        let right = rhs.travelTime ?? .infinity
                        // Larger saving first; among equal savings the earlier time.
                        return left != right ? left > right : lhs.leaveAt(now: now) > rhs.leaveAt(now: now)
                    }
            }
        } else {
            guard let shortest = candidates.compactMap(\.travelTime).min() else { return nil }
            let pick = candidates
                .filter { ($0.travelTime ?? .infinity) <= shortest + ReturnRecommender.similarTravelTime }
                .min { $0.leaveAt(now: now) < $1.leaveAt(now: now) }
            guard let pick else { return nil }
            recommended = pick
            kind = .shortestAvailable
        }

        let window = neighbors(of: recommended, in: ordered, candidates: candidateIDs, backward: kind == .leaveEarly)
        let used = window + [baseline, bestAlternative].compactMap { $0 }
        let statuses = used.compactMap { option -> DepartureStatus? in
            if case .estimate(let status) = option.state { return status }
            return nil
        }
        return LeaveTimeAdvice(
            kind: kind,
            recommended: recommended,
            baseline: baseline,
            window: window,
            bestAlternative: bestAlternative,
            comparedCount: candidates.count,
            evaluatedCount: ordered.filter { option in
                option.travelTime != nil && !(option.timing.instant.map { $0 < now } ?? false)
            }.count,
            usesOutOfDateEstimates: statuses.contains(where: \.isOutOfDate),
            updatedAt: statuses.map(\.departure.fetchedAt).min() ?? now
        )
    }

    /// The recommended departure and the contiguous times next to it (later ones, or earlier
    /// ones when leaving early) whose drives are within two minutes of it. A time without an
    /// estimate, outside the limits, or on the other side of the end breaks the run, so the
    /// window never claims a time nobody has an estimate for.
    static func neighbors(of recommended: ReturnOption, in ordered: [ReturnOption], candidates: Set<ReturnTiming>, backward: Bool) -> [ReturnOption] {
        guard let start = ordered.firstIndex(where: { $0.id == recommended.id }), let travel = recommended.travelTime else { return [recommended] }
        var run = [recommended]
        var index = start
        while true {
            index += backward ? -1 : 1
            guard ordered.indices.contains(index) else { break }
            let next = ordered[index]
            guard candidates.contains(next.id),
                  next.requiresLeavingEarly == recommended.requiresLeavingEarly,
                  let nextTravel = next.travelTime,
                  nextTravel <= travel + ReturnRecommender.similarTravelTime else { break }
            run.append(next)
        }
        return backward ? run.reversed() : run
    }
}

/// The words the Leave time card uses, worked out here so they can be tested.
public enum LeaveTimeText {
    /// The two parts of the headline: a caption and the time or window, such as
    /// ("Estimated best window", "9:50–10:10 AM") or ("Recommended", "Leave now").
    public static func headlineParts(_ advice: LeaveTimeAdvice, labels: [ReturnTiming: String], now: Date) -> (caption: String, value: String) {
        let first = advice.window.first ?? advice.recommended
        let last = advice.window.last ?? advice.recommended
        if advice.recommended.timing == .now, advice.kind == .leaveRightAway || first.id == last.id {
            return ("Recommended", "Leave now")
        }
        if first.id != last.id {
            return ("Estimated best window", Fmt.windowRange(label(first, labels, now), label(last, labels, now)))
        }
        let time = label(advice.recommended, labels, now)
        if advice.kind == .leaveRightAway {
            return ("Estimated best time", "\(time), when it ends")
        }
        return ("Estimated best time", advice.recommended.timing == .now ? "Leave now" : "About \(time)")
    }

    /// "Estimated best window: 9:50–10:10 AM", "Leave now", or "Estimated best time: About 10:05 AM".
    public static func headline(_ advice: LeaveTimeAdvice, labels: [ReturnTiming: String], now: Date) -> String {
        let parts = headlineParts(advice, labels: labels, now: now)
        return parts.caption == "Recommended" ? parts.value : "\(parts.caption): \(parts.value)"
    }

    /// One drive and the arrival home: "22 min drive · home about 10:27 AM".
    public static func driveLine(_ option: ReturnOption, now: Date) -> String? {
        guard let travel = option.travelTime, let arrival = option.arrivalHome(now: now) else { return nil }
        return "\(Fmt.drive(travel)) drive · home about \(Fmt.timeRoundedUp(arrival))"
    }

    /// What waiting, leaving right away, or leaving early is expected to change, in minutes.
    public static func tradeoff(_ advice: LeaveTimeAdvice, now: Date, activityEnded: Bool) -> String {
        let rightAway = activityEnded ? "now" : "when it ends"
        switch advice.kind {
        case .wait:
            let waited = Int(((advice.shift(now: now) ?? 0) / 60).rounded())
            let saved = advice.drivingMinutesSaved ?? 0
            let after = activityEnded ? "" : " after it ends"
            return sentences(
                "Waiting about \(Fmt.duration(minutes: waited))\(after) may save \(Fmt.duration(minutes: saved)) of driving.",
                arrivalSentence(advice.arrivalMinutesLater(now: now))
            )
        case .leaveEarly:
            let early = Int((-(advice.shift(now: now) ?? 0) / 60).rounded())
            let saved = advice.drivingMinutesSaved ?? 0
            return sentences(
                "Leaving about \(Fmt.duration(minutes: early)) early may save \(Fmt.duration(minutes: saved)) of driving.",
                arrivalSentence(advice.arrivalMinutesLater(now: now))
            )
        case .leaveRightAway:
            guard let alternative = advice.bestAlternative,
                  let baseTravel = advice.baseline?.travelTime,
                  let travel = alternative.travelTime,
                  let baseLeave = advice.baseline?.leaveAt(now: now) else {
                return "No later time has an estimate to compare yet."
            }
            let saved = Fmt.driveMinutes(baseTravel) - Fmt.driveMinutes(travel)
            guard saved > 0 else {
                return "Waiting would not shorten the drive among the times compared, so leaving \(rightAway) is the best estimate."
            }
            let waited = Int((alternative.leaveAt(now: now).timeIntervalSince(baseLeave) / 60).rounded())
            return "Waiting about \(Fmt.duration(minutes: waited)) would save only \(Fmt.duration(minutes: saved)) of driving, so leaving \(rightAway) is the best estimate."
        case .shortestAvailable:
            return "Leaving \(rightAway) has no estimate yet, so this is the shortest drive among the times that have one."
        }
    }

    private static func sentences(_ parts: String?...) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// "You'd get home about 7 minutes later."
    static func arrivalSentence(_ minutesLater: Int?) -> String? {
        guard let minutes = minutesLater else { return nil }
        if minutes > 0 { return "You'd get home about \(Fmt.duration(minutes: minutes)) later." }
        if minutes < 0 { return "You'd get home about \(Fmt.duration(minutes: -minutes)) sooner." }
        return "You'd get home at about the same time."
    }

    /// For leaving right away when later times read about the same: "Any time until 10:20 AM
    /// gives about the same drive."
    public static func flexibility(_ advice: LeaveTimeAdvice, labels: [ReturnTiming: String], now: Date) -> String? {
        guard advice.kind == .leaveRightAway, advice.recommended.timing == .now, let last = advice.window.last, last.id != advice.recommended.id else { return nil }
        return "Any time until \(label(last, labels, now)) gives about the same drive."
    }

    /// Says what the advice is and is not.
    public static func qualifier(_ advice: LeaveTimeAdvice) -> String {
        let times = advice.evaluatedCount == 1 ? "the 1 time" : "\(advice.evaluatedCount) times"
        return "Best estimate among \(times) compared, not a guaranteed best time. It's up to you: leave earlier, leave now, or wait."
    }

    /// The label a departure has in the compared list: "Leave now", "9:50 AM", "Wed 12:15 AM".
    static func label(_ option: ReturnOption, _ labels: [ReturnTiming: String], _ now: Date) -> String {
        if option.timing == .now { return "now" }
        return labels[option.id] ?? Fmt.time(option.leaveAt(now: now))
    }
}

/// The next scheduled occurrence of a series and its own leave-time forecast, kept apart from
/// the current recommendation: TomTom's prediction for that date and time (never today's live
/// traffic carried over), and the person's recorded drives on similar days as a comparison.
public struct NextOccurrenceForecast: Hashable, Sendable {
    public let occurrence: Occurrence
    /// The times after its end, asked about for its own date.
    public let plan: ReturnPlan
    /// Recorded drives like it; nil when there are none, which the card says plainly.
    public let history: DriveHistorySummary?

    public init(occurrence: Occurrence, plan: ReturnPlan, history: DriveHistorySummary?) {
        self.occurrence = occurrence
        self.plan = plan
        self.history = history
    }

    public var advice: LeaveTimeAdvice? { plan.advice }
}

/// What the Leave time card leads with. The card is the one place that explains a missing
/// TomTom key; other cards stay quiet about it.
public enum LeaveTimeCardState: Hashable, Sendable {
    /// The activity is at home: no drive.
    case atHome
    case advice(LeaveTimeAdvice)
    /// TomTom is not set up: one concise setup message with Open Settings.
    case needsSetup
    case loading
    /// No usable estimate: the issue every time ran into, when they share one. Recorded drives
    /// may stand in as labeled fallback data; nothing is made up.
    case unavailable(CommuteIssue?)
}

/// What the next-occurrence card shows for its forecast.
public enum ForecastCardState: Hashable, Sendable {
    case atHome
    case advice(LeaveTimeAdvice)
    case loading
    /// TomTom is not set up. The Leave time card already says so, so this card does not repeat it.
    case awaitingSetup
    case unavailable(CommuteIssue)
    case noForecast
}

extension ReturnPlan {
    public var cardState: LeaveTimeCardState {
        if skipReason == .sameAsHome { return .atHome }
        if let advice { return .advice(advice) }
        if sharedIssue == .missingKey { return .needsSetup }
        if options.contains(where: { $0.state == .loading }) { return .loading }
        return .unavailable(sharedIssue)
    }
}

extension NextOccurrenceForecast {
    public var cardState: ForecastCardState {
        if plan.skipReason == .sameAsHome { return .atHome }
        if let advice = plan.advice { return .advice(advice) }
        if plan.options.contains(where: { $0.state == .loading }) { return .loading }
        if plan.sharedIssue == .missingKey { return .awaitingSetup }
        if let issue = plan.sharedIssue { return .unavailable(issue) }
        return .noForecast
    }
}
