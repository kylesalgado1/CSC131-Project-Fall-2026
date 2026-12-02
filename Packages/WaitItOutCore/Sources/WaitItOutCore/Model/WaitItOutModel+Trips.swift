import Foundation
import TomTomKit

/// The trips around an occurrence: from home to the activity (the Trip tab's next trip), and from
/// the activity back home, which the details' Leave time card compares around the end.
extension WaitItOutModel {
    // MARK: Phase

    public func activityPhase(of occurrence: Occurrence) -> ActivityPhase {
        ActivityPhase(occurrence: occurrence, now: currentTime)
    }

    // MARK: Trip there

    /// Leaving home right now for the activity, for when its ideal arrival has passed.
    func leaveNowTrip(for occurrence: Occurrence) -> TripKey {
        TripKey(origin: preferences.home.coordinate, destination: destination(for: occurrence).coordinate, timing: .departNow)
    }

    /// Before the ideal arrival, the leave-home time; between it and the start, what leaving now
    /// would mean; after the start, no trip from home.
    public func outboundStatus(for occurrence: Occurrence) -> OutboundStatus {
        switch activityPhase(of: occurrence) {
        case .upcoming: return .plan(departureState(for: occurrence))
        case .arrivalPassed: return .arrivalPassed(leaveNow: state(for: leaveNowTrip(for: occurrence)))
        case .inProgress: return .inProgress
        case .ended: return .ended
        }
    }

    /// The trip the outbound status shows, when it shows one.
    func outboundTrip(for occurrence: Occurrence) -> TripKey? {
        switch activityPhase(of: occurrence) {
        case .upcoming: return tripKey(for: occurrence)
        case .arrivalPassed: return leaveNowTrip(for: occurrence)
        case .inProgress, .ended: return nil
        }
    }

    /// The route the details sheet's map draws: the trip there that is shown (the leave-home trip,
    /// or leaving now once the ideal arrival has passed), else the last route known for it.
    public func outboundPath(for occurrence: Occurrence) -> [GeoCoordinate] {
        let shown: DepartureState?
        switch outboundStatus(for: occurrence) {
        case .plan(let state): shown = state
        case .arrivalPassed(let leaveNow): shown = leaveNow
        case .inProgress, .ended: shown = nil
        }
        return shown?.departure?.path ?? departureState(for: occurrence).departure?.path ?? []
    }

    /// The next occurrence of the series this one belongs to, by its real date: the series'
    /// weekdays and skipped dates decide, and an occurrence changed on its own counts.
    public func nextScheduledOccurrence(after occurrence: Occurrence) -> Occurrence? {
        OccurrenceExpander.nextInSeries(of: occurrence, in: activities, after: max(currentTime, occurrence.start))
    }

    // MARK: Trip back

    /// From the activity's place (campus activities use the campus set now) to home.
    public func returnTrip(for occurrence: Occurrence, timing: ReturnTiming) -> TripKey {
        let from = destination(for: occurrence).coordinate
        switch timing {
        case .now: return TripKey(origin: from, destination: preferences.home.coordinate, timing: .departNow)
        case .at(let date): return TripKey(origin: from, destination: preferences.home.coordinate, timing: .departAt(date))
        }
    }

    /// The leave-time comparison for `occurrence` at the model's clock: the departures compared
    /// around its end (moving forward once that window has passed), what TomTom says about each,
    /// and the advice drawn from them with the person's window, wait limit, and leaving-early
    /// choice. Recomputed on every read, so the clock, new answers, and settings all show at once.
    public func returnPlan(for occurrence: Occurrence) -> ReturnPlan {
        let now = currentTime
        let allowsEarly = leavingEarlyAllowed.contains(occurrence.id)
        // You can only leave once you are there: from the ideal arrival.
        let schedule = ReturnPlanner.schedule(
            activityStart: occurrence.idealArrival,
            activityEnd: occurrence.end,
            window: preferences.returnWindow,
            now: now,
            offersLeavingNowEarly: allowsEarly
        )
        return makeReturnPlan(for: occurrence, schedule: schedule, allowsLeavingEarly: allowsEarly)
    }

    func makeReturnPlan(for occurrence: Occurrence, schedule: ReturnSchedule, allowsLeavingEarly: Bool) -> ReturnPlan {
        let now = currentTime
        let isAtHome = returnTrip(for: occurrence, timing: .now).isSamePlace
        let options: [ReturnOption] = isAtHome ? [] : schedule.timings.map { timing in
            let trip = returnTrip(for: occurrence, timing: timing)
            return ReturnOption(timing: timing, trip: trip, state: state(for: trip), requiresLeavingEarly: (timing.instant ?? now) < occurrence.end)
        }
        let advice = LeaveTimeAdvisor.advise(
            options,
            activityEnd: occurrence.end,
            now: now,
            allowsLeavingEarly: allowsLeavingEarly,
            waitLimit: preferences.waitLimit
        )
        return ReturnPlan(
            from: destination(for: occurrence),
            to: preferences.home,
            activityStart: occurrence.start,
            activityEnd: occurrence.end,
            phase: activityPhase(of: occurrence),
            window: preferences.returnWindow,
            waitLimit: preferences.waitLimit,
            schedule: schedule,
            options: options,
            advice: advice,
            allowsLeavingEarly: allowsLeavingEarly,
            skipReason: isAtHome ? .sameAsHome : nil
        )
    }

    /// The route the details draw: the trip home the Leave time card evaluates.
    public func returnPath(for occurrence: Occurrence) -> [GeoCoordinate] {
        returnPlan(for: occurrence).path
    }

    public func allowsLeavingEarly(_ occurrence: Occurrence) -> Bool {
        leavingEarlyAllowed.contains(occurrence.id)
    }

    /// Lets the recommendation pick a time before this occurrence ends, and offers leaving now
    /// during it. Only for this occurrence, and only in memory, so leaving early is always an
    /// explicit choice on the day.
    public func setAllowsLeavingEarly(_ allowed: Bool, for occurrence: Occurrence) {
        if allowed {
            leavingEarlyAllowed.insert(occurrence.id)
        } else {
            leavingEarlyAllowed.remove(occurrence.id)
        }
        if detail?.occurrenceID == occurrence.id {
            refreshTrips(forDetailsOf: occurrence)
        }
    }

    /// The window is remembered for every activity; the new times are asked about at once.
    public func setReturnWindow(_ window: ReturnWindow) {
        guard window != preferences.returnWindow else { return }
        preferences.returnWindow = window
        persistPreferences()
        refreshDepartures()
    }

    /// The longest wait the card may suggest, remembered for every activity. Nothing new is
    /// asked: the advice is worked out again from the estimates already there.
    public func setWaitLimit(_ limit: WaitLimit) {
        guard limit != preferences.waitLimit else { return }
        preferences.waitLimit = limit
        persistPreferences()
    }

    // MARK: Next occurrence

    /// The series' next scheduled occurrence with its own forecast: the times after its end on
    /// its own date (TomTom's prediction for that date, never today's live traffic), and the
    /// person's recorded drives on similar days. Nil for a one-time activity.
    public func nextOccurrenceForecast(after occurrence: Occurrence) -> NextOccurrenceForecast? {
        guard let next = nextScheduledOccurrence(after: occurrence) else { return nil }
        let schedule = ReturnPlanner.forecastSchedule(activityEnd: next.end, window: preferences.returnWindow, now: currentTime)
        let plan = makeReturnPlan(for: next, schedule: schedule, allowsLeavingEarly: false)
        let history = DriveHistory.summary(
            of: recordedDrives,
            from: plan.from.coordinate,
            to: plan.to.coordinate,
            occurrence: next,
            departures: schedule.planned,
            now: currentTime
        )
        return NextOccurrenceForecast(occurrence: next, plan: plan, history: history)
    }

    /// The person's recorded drives like this occurrence's trip home, for the comparison list
    /// and as labeled fallback data when TomTom has nothing. Drives after this very occurrence
    /// are left out: history is about other days.
    public func driveHistory(forDetailsOf occurrence: Occurrence) -> DriveHistorySummary? {
        let plan = returnPlan(for: occurrence)
        guard plan.skipReason == nil else { return nil }
        return DriveHistory.summary(
            of: recordedDrives,
            from: plan.from.coordinate,
            to: plan.to.coordinate,
            occurrence: occurrence,
            departures: plan.schedule.planned,
            now: currentTime
        )
    }

    /// Try Again for the next occurrence's forecast.
    public func retryNextOccurrenceForecast(after occurrence: Occurrence) {
        guard let forecast = nextOccurrenceForecast(after: occurrence) else { return }
        retry(forecast.plan.options)
    }

    /// Try Again for the trip home: asks again about every time whose answer failed or is out
    /// of date.
    public func retryReturnTrips(for occurrence: Occurrence) {
        retry(returnPlan(for: occurrence).options)
    }

    func retry(_ options: [ReturnOption]) {
        for option in options {
            switch option.state {
            case .unavailable:
                requestIfNeeded(option.trip, force: true)
            case .estimate(let status) where status.issue != nil || status.isOutOfDate:
                requestIfNeeded(option.trip, force: true)
            case .estimate, .loading, .notNeeded:
                break
            }
        }
    }

    // MARK: Details

    /// Switches the open details to another occurrence, such as the next one of a series. The
    /// sheet stays on screen.
    public func showInDetails(_ occurrence: Occurrence) {
        guard detail != nil else { return showDetails(occurrence) }
        currentTime = dependencies.now()
        detail?.occurrenceID = occurrence.id
        refreshTrips(forDetailsOf: occurrence)
    }

    /// Asks about everything the details of `occurrence` show that is missing, due, or more than
    /// five minutes old: every compared time home, then the next occurrence's forecast times.
    public func refreshTrips(forDetailsOf occurrence: Occurrence) {
        for trip in detailTrips(for: occurrence) {
            requestIfNeeded(trip, maxAge: EstimateFreshness.openedRefreshAge)
        }
    }

    /// The trips the details show, current comparison first so it is answered first.
    func detailTrips(for occurrence: Occurrence) -> [TripKey] {
        var trips = returnPlan(for: occurrence).options.map(\.trip)
        if let forecast = nextOccurrenceForecast(after: occurrence) {
            trips += forecast.plan.options.map(\.trip)
        }
        return trips
    }
}
