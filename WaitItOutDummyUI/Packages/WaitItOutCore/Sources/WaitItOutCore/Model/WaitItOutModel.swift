import Foundation
import Observation
import TomTomKit

public enum AppTab: Hashable, Sendable {
    case map, calendar, settings
}

/// The editor sheet. `initial` is what the editor opened with, so closing can protect changes.
public struct EditorSession: Identifiable, Sendable {
    public enum Origin: Hashable, Sendable {
        /// Opened from the Calendar or the Trip tab: the sheet sits on the Calendar.
        case calendar
        /// Opened from an occurrence's details: the sheet sits on the details sheet.
        case details
    }

    public let id = UUID()
    public let origin: Origin
    public let initial: ActivityDraft
    public var draft: ActivityDraft
    public var isSaving = false
    public var failureMessage: String?
    /// Set by the first Save, so errors appear once the person has tried to save.
    public var showsErrors = false

    public var hasChanges: Bool { draft.hasChanges(comparedTo: initial) }
}

/// The details sheet. `occurrenceID` can change while it stays open, such as when a single
/// occurrence is changed into its own activity.
public struct DetailPresentation: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public var occurrenceID: OccurrenceID
}

/// Which part of a weekly series an edit or delete applies to.
public enum SeriesScope: Hashable, Sendable {
    case thisOccurrence
    case wholeSeries
}

public struct APIKeyStatus: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        /// Entered in Settings and kept in the Keychain.
        case settings
        /// Passed to the app at launch as `TOMTOM_API_KEY`, for development builds.
        case launchEnvironment
    }

    public let source: Source
    /// The last four characters, so the person can tell keys apart. The rest is never shown.
    public let suffix: String
}

/// One reminder the preview would schedule.
public struct ReminderPreview: Identifiable, Hashable, Sendable {
    public let occurrence: Occurrence
    public let leaveHome: Date

    public var id: OccurrenceID { occurrence.id }
}

struct DepartureEntry: Sendable {
    var lastGood: Departure?
    var issue: CommuteIssue?
    /// The request in flight. An answer carrying any other token is ignored.
    var token: UUID?
    var attemptedAt: Date?
}

/// The app's single source of truth: saved activities and preferences, the Calendar's
/// selection, the one pending draft, and every TomTom estimate. Views read it and call its
/// methods; they never write storage or talk to TomTom themselves.
@MainActor
@Observable
public final class WaitItOutModel {
    public struct Dependencies: Sendable {
        public var now: @Sendable () -> Date
        public var store: any ScheduleStoring
        public var routes: any RouteEstimating
        public var places: any PlaceSearching
        /// Traffic around home for the Trip tab. The default asks nothing and answers "unavailable".
        public var areaTraffic: any AreaTrafficFetching
        /// Names the cities around home for the Trip tab's rows. The default asks nothing and answers
        /// "unavailable", so the rows show directions.
        public var cityFinder: any NearbyCityFinding
        public var keyStore: any APIKeyStoring
        /// `TOMTOM_API_KEY` from the launch environment, used when Settings has no key.
        public var launchEnvironmentKey: String?
        /// Pause after the last edit before the editor asks TomTom for its preview.
        public var draftEstimateDelay: Duration

        public init(
            now: @escaping @Sendable () -> Date = { Date() },
            store: any ScheduleStoring,
            routes: any RouteEstimating,
            places: any PlaceSearching,
            keyStore: any APIKeyStoring,
            launchEnvironmentKey: String? = nil,
            draftEstimateDelay: Duration = .milliseconds(600),
            areaTraffic: any AreaTrafficFetching = UnconfiguredAreaTraffic(),
            cityFinder: any NearbyCityFinding = UnconfiguredCityFinding()
        ) {
            self.now = now
            self.store = store
            self.routes = routes
            self.places = places
            self.keyStore = keyStore
            self.launchEnvironmentKey = launchEnvironmentKey
            self.draftEstimateDelay = draftEstimateDelay
            self.areaTraffic = areaTraffic
            self.cityFinder = cityFinder
        }
    }

    @ObservationIgnored let dependencies: Dependencies
    public let navigator: CalendarNavigator

    public var selectedTab: AppTab = .map
    public private(set) var isLoaded = false
    public internal(set) var activities: [Activity] = []
    public internal(set) var preferences = Preferences()
    /// Drives home the person recorded, oldest first. Their own observations.
    public internal(set) var recordedDrives: [RecordedDrive] = []
    public internal(set) var activitiesProblem: StorageProblem?
    public internal(set) var preferencesProblem: StorageProblem?
    public internal(set) var recordedDrivesProblem: StorageProblem?
    public internal(set) var storageNotes: [String] = []
    public internal(set) var settingsSaveFailed = false

    /// The model's clock reading, refreshed by `tick()` once a minute.
    public internal(set) var currentTime: Date
    public internal(set) var selectedDate: LocalDate
    public var detail: DetailPresentation?
    public var editor: EditorSession?

    public internal(set) var keyStatus: APIKeyStatus?
    @ObservationIgnored var apiKey: TomTomAPIKey?

    var departureEntries: [TripKey: DepartureEntry] = [:]
    /// Traffic around home by (home, radius). In memory only; see `WaitItOutModel+AreaTraffic`.
    var areaTrafficEntries: [AreaTrafficKey: AreaTrafficEntry] = [:]
    /// City names around home by (home, radius). In memory only; see `WaitItOutModel+CityDiscovery`.
    var cityDiscoveryEntries: [AreaTrafficKey: CityDiscoveryEntry] = [:]
    /// The editor's trip, when its draft has one to ask about.
    public internal(set) var draftTrip: TripKey?
    @ObservationIgnored var draftDebounce: Task<Void, Never>?
    @ObservationIgnored var preferencesWrite: Task<Void, Never>?
    @ObservationIgnored var rateLimitedUntil: Date?
    /// Occurrences whose trip home may be recommended before the end, because the person
    /// allowed it. In memory only, so leaving early is always chosen again on the day; nothing
    /// that changes the recommendation (new traffic, the clock, the window moving) resets it.
    var leavingEarlyAllowed: Set<OccurrenceID> = []
    @ObservationIgnored var driveWrite: Task<Void, Never>?

    public var reminderRetries = 0

    public init(dependencies: Dependencies) {
        self.dependencies = dependencies
        navigator = CalendarNavigator(timeZone: Fmt.displayZone)
        let now = dependencies.now()
        currentTime = now
        selectedDate = navigator.today(now: now)
        reloadAPIKey()
    }

    /// Reads the saved files, then plans leave-home times. Reading never writes.
    public func load() async {
        let snapshot = await dependencies.store.load(now: dependencies.now())
        activities = snapshot.activities
        preferences = snapshot.preferences
        recordedDrives = snapshot.recordedDrives
        activitiesProblem = snapshot.activitiesProblem
        preferencesProblem = snapshot.preferencesProblem
        recordedDrivesProblem = snapshot.recordedDrivesProblem
        storageNotes = snapshot.notes
        isLoaded = true
        refreshDepartures()
        refreshAreaTrafficIfShown()
    }

    /// The minute tick: read the clock, then refresh what is due.
    public func tick() {
        currentTime = dependencies.now()
        refreshDepartures()
    }

    /// Back in the foreground: the clock may have moved a lot and nothing was asked while the
    /// app was away (iOS suspends it), so read the clock, refresh what is due, and treat open
    /// details as just opened.
    public func appDidBecomeActive() {
        tick()
        refreshAreaTrafficIfShown()
        if let shown = detail?.occurrenceID, let occurrence = occurrence(for: shown) {
            refreshTrips(forDetailsOf: occurrence)
        }
    }

    // MARK: Calendar

    public var calendarMode: CalendarMode { preferences.calendarMode }

    public var today: LocalDate { navigator.today(now: currentTime) }

    public func select(_ date: LocalDate) {
        selectedDate = date
    }

    /// Switches Day, Week, and Month. The selected date stays, and the choice is remembered.
    public func setCalendarMode(_ mode: CalendarMode) {
        guard mode != preferences.calendarMode else { return }
        preferences.calendarMode = mode
        persistPreferences()
    }

    public func showPrevious() {
        selectedDate = navigator.moved(selectedDate, by: -1, in: calendarMode)
    }

    public func showNext() {
        selectedDate = navigator.moved(selectedDate, by: 1, in: calendarMode)
    }

    public func showToday() {
        selectedDate = today
    }

    public var calendarTitle: String {
        navigator.title(for: selectedDate, mode: calendarMode, today: today)
    }

    /// True when the current view already shows today.
    public var isShowingToday: Bool {
        navigator.shows(today, from: selectedDate, in: calendarMode)
    }

    /// Occurrences whose ideal arrival through end overlaps `range`.
    public func occurrences(in range: Range<Date>) -> [Occurrence] {
        OccurrenceExpander.occurrences(of: activities, in: range)
    }

    /// Occurrences whose block (start to end) falls on `date` in the Calendar's zone.
    public func blocks(on date: LocalDate) -> [Occurrence] {
        let range = navigator.range(of: date)
        return occurrences(in: range).filter { $0.activityInterval.overlaps(range) }
    }

    /// Blocks for each day of `dates`, from one expansion.
    public func blocksByDay(_ dates: [LocalDate]) -> [LocalDate: [Occurrence]] {
        guard let first = dates.first, let last = dates.last else { return [:] }
        let all = occurrences(in: navigator.range(of: first).lowerBound..<navigator.range(of: last).upperBound)
        var result: [LocalDate: [Occurrence]] = [:]
        for date in dates {
            let range = navigator.range(of: date)
            result[date] = all.filter { $0.activityInterval.overlaps(range) }
        }
        return result
    }

    public func occurrence(for id: OccurrenceID) -> Occurrence? {
        guard let activity = activities.first(where: { $0.id == id.activityID }) else { return nil }
        return OccurrenceExpander.occurrence(of: activity, on: id.date)
    }

    /// The day an occurrence starts on in the Calendar's zone.
    public func displayDate(of occurrence: Occurrence) -> LocalDate {
        LocalDate(occurrence.start, in: navigator.calendar)
    }

    /// Opens the details and asks TomTom about both of its trips: anything missing or more than
    /// five minutes old. The clock is read first, so the phase and the ages are those of now,
    /// not of the last minute tick.
    public func showDetails(_ occurrence: Occurrence) {
        currentTime = dependencies.now()
        detail = DetailPresentation(occurrenceID: occurrence.id)
        refreshTrips(forDetailsOf: occurrence)
    }

    // MARK: Places and settings

    public func destination(for occurrence: Occurrence) -> Place {
        occurrence.activity.destination.resolved(campus: preferences.campus)
    }

    public func setAppearance(_ appearance: AppearancePreference) {
        guard appearance != preferences.appearance else { return }
        preferences.appearance = appearance
        persistPreferences()
    }

    /// A new home or campus is a different trip for every activity it touches, so their
    /// estimates start over; the old ones stay keyed to the old trip and are never shown again.
    public func setPlace(_ place: Place, for role: PlaceRole) {
        guard place != preferences.place(role) else { return }
        switch role {
        case .home: preferences.home = place
        case .campus: preferences.campus = place
        }
        persistPreferences()
        refreshDepartures()
        if role == .home { refreshAreaTrafficIfShown() }
    }

    public func resetPlaces() {
        guard preferences.home != .sampleHome || preferences.campus != .sampleCampus else { return }
        let homeChanged = preferences.home != .sampleHome
        preferences.home = .sampleHome
        preferences.campus = .sampleCampus
        persistPreferences()
        refreshDepartures()
        if homeChanged { refreshAreaTrafficIfShown() }
    }

    public func setRemindersEnabled(_ enabled: Bool) {
        guard enabled != preferences.leaveHomeRemindersEnabled else { return }
        preferences.leaveHomeRemindersEnabled = enabled
        persistPreferences()
    }

    public func setSimulatesReminderFailure(_ enabled: Bool) {
        guard enabled != preferences.simulatesReminderFailure else { return }
        preferences.simulatesReminderFailure = enabled
        reminderRetries = 0
        persistPreferences()
    }

    public func retryReminderPreview() {
        reminderRetries += 1
    }

    /// The retired test-commute note has been read.
    public func dismissRetiredTestCommute() {
        guard preferences.retiredTestCommute != nil else { return }
        preferences.retiredTestCommute = nil
        persistPreferences()
    }

    public func dismissStorageNotes() {
        storageNotes = []
    }

    /// Writes are chained so a later change can never be overwritten by an earlier one.
    func persistPreferences() {
        guard preferencesProblem == nil else {
            settingsSaveFailed = true
            return
        }
        let snapshot = preferences
        let store = dependencies.store
        let previous = preferencesWrite
        preferencesWrite = Task { [weak self] in
            await previous?.value
            let saved: Bool
            do {
                try await store.savePreferences(snapshot)
                saved = true
            } catch {
                saved = false
            }
            self?.settingsSaveFailed = !saved
        }
    }

    /// Waits for pending preference writes. Tests use it.
    public func flushPendingWrites() async {
        await preferencesWrite?.value
    }

    // MARK: Saved data

    public var hasSamples: Bool {
        activities.contains { $0.isSample }
    }

    @discardableResult
    public func loadSamples() async -> Bool {
        guard !hasSamples, activitiesProblem == nil else { return false }
        return await commit(activities + SampleActivities.make(today: today))
    }

    /// Removes the sample series and any occurrence of them changed on its own.
    @discardableResult
    public func clearSamples() async -> Bool {
        guard hasSamples, activitiesProblem == nil else { return false }
        let sampleIDs = Set(activities.filter(\.isSample).map(\.id))
        let remaining = activities.filter { activity in
            !activity.isSample && !(activity.detachedFrom.map { sampleIDs.contains($0.seriesID) } ?? false)
        }
        let cleared = await commit(remaining)
        if cleared, let shown = detail, sampleIDs.contains(shown.occurrenceID.activityID) {
            detail = nil
        }
        return cleared
    }

    /// Renames unreadable files next to themselves (Keep a Copy and Start Over), then starts
    /// from an empty schedule or default settings.
    @discardableResult
    public func setAsideUnreadableStorage() async -> Bool {
        do {
            try await dependencies.store.setAsideUnreadableFiles(now: dependencies.now())
        } catch {
            return false
        }
        activitiesProblem = nil
        preferencesProblem = nil
        recordedDrivesProblem = nil
        settingsSaveFailed = false
        return true
    }

    /// Stores `newActivities`, and only after the write succeeds shows them.
    func commit(_ newActivities: [Activity]) async -> Bool {
        do {
            try await dependencies.store.saveActivities(newActivities)
        } catch {
            return false
        }
        activities = newActivities
        refreshDepartures()
        return true
    }

    // MARK: TomTom key

    func reloadAPIKey() {
        if let stored = dependencies.keyStore.readKey(), let key = TomTomAPIKey(stored) {
            apiKey = key
            keyStatus = APIKeyStatus(source: .settings, suffix: String(key.rawValue.suffix(4)))
        } else if let launch = dependencies.launchEnvironmentKey, let key = TomTomAPIKey(launch) {
            apiKey = key
            keyStatus = APIKeyStatus(source: .launchEnvironment, suffix: String(key.rawValue.suffix(4)))
        } else {
            apiKey = nil
            keyStatus = nil
        }
    }

    /// Saves a key typed in Settings to the Keychain. `false` when it is not a plausible key
    /// or the Keychain refused it.
    @discardableResult
    public func saveAPIKey(_ text: String) -> Bool {
        guard let key = TomTomAPIKey(text) else { return false }
        do {
            try dependencies.keyStore.saveKey(key.rawValue)
        } catch {
            return false
        }
        keyDidChange()
        return true
    }

    public func removeAPIKey() {
        try? dependencies.keyStore.deleteKey()
        forgetAreaTraffic()
        keyDidChange()
    }

    private func keyDidChange() {
        reloadAPIKey()
        rateLimitedUntil = nil
        for (trip, entry) in departureEntries where entry.issue == .missingKey || entry.issue == .invalidKey || entry.issue == .rateLimited {
            departureEntries[trip]?.issue = nil
        }
        clearKeyIssuesOfAreaTraffic()
        refreshDepartures()
    }

    public var hasAPIKey: Bool { apiKey != nil }

    // MARK: Search

    /// TomTom suggestions for a typed destination, biased toward the campus.
    public func searchPlaces(_ text: String) async -> Result<[PlaceSuggestion], TomTomFailure> {
        await dependencies.places.suggestions(for: text, near: preferences.campus.coordinate, limit: 8, key: apiKey)
    }
}
