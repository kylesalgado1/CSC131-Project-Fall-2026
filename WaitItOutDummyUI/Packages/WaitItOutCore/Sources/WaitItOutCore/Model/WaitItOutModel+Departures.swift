import Foundation
import TomTomKit

extension WaitItOutModel {
    // MARK: Trips

    /// The trip TomTom is asked about: from home to the occurrence's destination, arriving at its
    /// ideal arrival. Campus activities use the campus currently set in Settings.
    public func tripKey(for occurrence: Occurrence) -> TripKey {
        TripKey(
            origin: preferences.home.coordinate,
            destination: destination(for: occurrence).coordinate,
            arriveAt: occurrence.idealArrival
        )
    }

    /// Saved occurrences that start within the next 7 days and have not started, soonest first.
    public var upcomingTrips: [Occurrence] {
        let now = currentTime
        let horizon = now.addingTimeInterval(ScheduleDefaults.departureHorizon)
        return occurrences(in: now..<horizon).filter { $0.start > now && $0.start <= horizon }
    }

    public var nextTrip: Occurrence? { upcomingTrips.first }

    // MARK: States

    public func departureState(for occurrence: Occurrence) -> DepartureState {
        state(for: tripKey(for: occurrence))
    }

    func state(for trip: TripKey) -> DepartureState {
        if trip.isSamePlace {
            return .notNeeded(.sameAsHome)
        }
        let now = currentTime
        let entry = departureEntries[trip]
        let isPast = trip.hasPassed(now: now)
        if let departure = entry?.lastGood {
            let issue = entry?.issue ?? (apiKey == nil && !isPast ? .missingKey : nil)
            let outOfDate = !isPast && (issue != nil || EstimateFreshness.isOutOfDate(departure, now: now))
            return .estimate(DepartureStatus(departure: departure, isOutOfDate: outOfDate, isUpdating: entry?.token != nil, issue: issue))
        }
        if isPast {
            return .notNeeded(trip.arriveAt == nil ? .departurePassed : .arrivalPassed)
        }
        if entry?.token != nil {
            return .loading
        }
        if apiKey == nil {
            return .unavailable(.missingKey)
        }
        if let issue = entry?.issue {
            return .unavailable(issue)
        }
        if let until = rateLimitedUntil, until > now {
            // Not asked during TomTom's cooldown: say so rather than look like it is loading.
            return .unavailable(.rateLimited)
        }
        return .loading
    }

    // MARK: Requests

    /// Asks TomTom about every trip that needs an answer: the next 7 days of saved trips (and
    /// leaving now for the next one when its ideal arrival has passed), the leave-time times of
    /// the occurrence in the details sheet and of its series' next occurrence, and the editor's
    /// draft. Cheap when nothing is due. With details open, leaving now and the next half hour
    /// are asked again after 5 minutes, the rest when their estimates are out of date.
    public func refreshDepartures() {
        let upcoming = upcomingTrips
        var trips = upcoming.map(tripKey(for:))
        if let next = upcoming.first, activityPhase(of: next) == .arrivalPassed {
            trips.append(leaveNowTrip(for: next))
        }
        var watched: Set<TripKey> = []
        if let shown = detail?.occurrenceID, let occurrence = occurrence(for: shown) {
            let shownTrips = detailTrips(for: occurrence)
            watched = Set(shownTrips.filter { EstimateFreshness.isWatched($0, now: currentTime) })
            trips += shownTrips
        }
        if let draftTrip {
            trips.append(draftTrip)
        }
        var seen: Set<TripKey> = []
        for trip in trips where seen.insert(trip).inserted {
            requestIfNeeded(trip, maxAge: watched.contains(trip) ? EstimateFreshness.openedRefreshAge : nil)
        }
    }

    /// Try Again for the trip there the details or the Trip tab show (the leave-home time, or leaving
    /// now once the ideal arrival has passed): asks now, whatever went wrong before.
    public func retryDeparture(for occurrence: Occurrence) {
        requestIfNeeded(outboundTrip(for: occurrence) ?? tripKey(for: occurrence), force: true)
    }

    public func retryDraftDeparture() {
        if let draftTrip {
            requestIfNeeded(draftTrip, force: true)
        }
    }

    /// `maxAge` also asks again about an estimate older than that, such as when details open.
    func requestIfNeeded(_ trip: TripKey, force: Bool = false, maxAge: TimeInterval? = nil) {
        let now = currentTime
        guard !trip.hasPassed(now: now), apiKey != nil, !trip.isSamePlace else { return }
        let entry = departureEntries[trip] ?? DepartureEntry()
        guard entry.token == nil else { return }
        if !force {
            if let until = rateLimitedUntil, until > now { return }
            if let issue = entry.issue {
                // Offline and server trouble retry on the minute tick; anything else waits for
                // Try Again or for the trip, home, or key to change.
                guard issue.retriesAutomatically, let attempted = entry.attemptedAt, now.timeIntervalSince(attempted) >= 60 else { return }
            } else if let departure = entry.lastGood {
                let isOld = maxAge.map { now.timeIntervalSince(departure.fetchedAt) >= $0 } ?? false
                guard isOld || EstimateFreshness.isOutOfDate(departure, now: now) else { return }
            }
        }
        start(trip)
    }

    private func start(_ trip: TripKey) {
        let token = UUID()
        var entry = departureEntries[trip] ?? DepartureEntry()
        entry.token = token
        entry.attemptedAt = currentTime
        departureEntries[trip] = entry
        let routes = dependencies.routes
        let key = apiKey
        let now = dependencies.now()
        Task { [weak self] in
            let result = await routes.estimate(trip.query, key: key, now: now)
            self?.finish(trip, token: token, result: result)
        }
    }

    /// Applies an answer only while its token is the trip's current one, so a slow answer to an
    /// earlier request never replaces a newer one. The schedule is never touched here.
    func finish(_ trip: TripKey, token: UUID, result: Result<RouteEstimate, TomTomFailure>) {
        guard var entry = departureEntries[trip], entry.token == token else { return }
        entry.token = nil
        let fetchedAt = dependencies.now()
        switch result {
        case .success(let estimate):
            if let departure = DepartureCalculator.departure(for: trip, estimate: estimate, fetchedAt: fetchedAt) {
                entry.lastGood = departure
                entry.issue = nil
            } else {
                entry.issue = .unreadableAnswer
            }
        case .failure(let failure):
            if failure == .rateLimited {
                rateLimitedUntil = fetchedAt.addingTimeInterval(60)
            }
            if let issue = CommuteIssue(failure) {
                entry.issue = issue
            }
        }
        departureEntries[trip] = entry
    }

    // MARK: Editor preview

    /// The occurrence the editor's leave-home preview is for: the draft's own date, or for a
    /// series the next occurrence that has not started.
    public var draftEstimateOccurrence: Occurrence? {
        editor.flatMap { estimateOccurrence(for: $0.draft) }
    }

    public var draftDepartureState: DepartureState? {
        draftTrip.map { state(for: $0) }
    }

    func estimateOccurrence(for draft: ActivityDraft) -> Occurrence? {
        var skipped: Set<LocalDate> = []
        var id = UUID(uuidString: "00000000-0000-4000-8000-00000000D4AF") ?? UUID()
        if case .series(let seriesID) = draft.scope, let stored = activities.first(where: { $0.id == seriesID }) {
            skipped = stored.skippedDates
            id = seriesID
        }
        let activity = draft.activity(id: id, skippedDates: skipped)
        if activity.isRepeating {
            return OccurrenceExpander.nextOccurrence(of: activity, after: currentTime)
        }
        return OccurrenceExpander.occurrence(of: activity, on: draft.date)
    }

    /// Follows the draft: when its trip changes the preview switches to the new trip at once
    /// (an estimate already known shows immediately) and asks TomTom after a short pause. An
    /// answer for the earlier trip still lands only on that trip, never on the new one.
    func syncDraftTrip() {
        guard let session = editor else {
            draftTrip = nil
            return
        }
        let trip = estimateOccurrence(for: session.draft).map(tripKey(for:))
        guard trip != draftTrip else { return }
        draftTrip = trip
        draftDebounce?.cancel()
        draftDebounce = nil
        guard let trip else { return }
        if let entry = departureEntries[trip], entry.lastGood != nil || entry.token != nil {
            requestIfNeeded(trip)
            return
        }
        let delay = dependencies.draftEstimateDelay
        draftDebounce = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
            }
            guard !Task.isCancelled, let self, self.draftTrip == trip else { return }
            self.requestIfNeeded(trip)
        }
    }

    // MARK: Reminders

    /// What the reminder preview would schedule: upcoming trips with a current estimate whose
    /// leave-home time is still ahead, at most 20. Preview only: nothing is delivered.
    public var reminderPreviews: [ReminderPreview] {
        guard preferences.leaveHomeRemindersEnabled else { return [] }
        let now = currentTime
        var previews: [ReminderPreview] = []
        for occurrence in upcomingTrips {
            guard case .estimate(let status) = departureState(for: occurrence),
                  !status.isOutOfDate, status.departure.leaveAt > now else { continue }
            previews.append(ReminderPreview(occurrence: occurrence, leaveHome: status.departure.leaveAt))
            if previews.count == 20 { break }
        }
        return previews
    }
}
