import Foundation

/// Bookkeeping for the place search. Not observed and never stored.
struct PlaceSearchTracking {
    /// Unique per request, so a late answer for earlier text, another field, or another source
    /// is dropped.
    var token: UInt64 = 0
    /// The text and field the current `placeSearch` answers or is being asked for.
    var query: String?
    var role: PlaceRole?
    /// The current request is still in the pause after typing and has not been sent.
    var isWaiting = false
}

/// The Map's From and To fields (live backend only): typed text is sent to the team backend's
/// place search, and a chosen result becomes home (From) or campus (To) through `setPlace`,
/// which stores it and asks every leave-home time and the route again. Only the result's name
/// and coordinate are kept, exactly what the coordinate editor stores.
///
/// Requests wait `placeSearchDebounce` after the last keystroke inside their own task (no
/// timer), and are token-guarded like the route: an answer for text that has since changed is
/// dropped. Nothing is sent in the Demo data mode or without a live backend, and a change of
/// data source or server address cancels the search.
extension WaitItOutModel {
    /// The pause after typing before the backend is asked; the team app waits the same.
    public nonisolated static let placeSearchDebounce: Duration = .milliseconds(350)

    /// True when the Map's From and To fields can search: the team backend is in use and the
    /// host composed a place search.
    public var canSearchPlaces: Bool {
        usesLiveBackend && liveBackend?.placeSearch != nil
    }

    /// The field changed to `text`. Too little text clears the search; otherwise the backend is
    /// asked after `debounce`, ranked near the trip's other end. The places of an earlier
    /// answer stay listed meanwhile. Unchanged text for the same field asks nothing new, except
    /// that `debounce: .zero` (the keyboard's Search key) sends a request still in its pause at once.
    public func searchPlaces(_ text: String, for role: PlaceRole, debounce: Duration = WaitItOutModel.placeSearchDebounce) {
        guard canSearchPlaces, let search = liveBackend?.placeSearch else {
            cancelPlaceSearch()
            return
        }
        guard let query = PlaceSearchQuery.normalized(text) else {
            cancelPlaceSearch()
            return
        }
        if placeSearchTracking.query == query, placeSearchTracking.role == role {
            switch placeSearch {
            case .searching:
                guard debounce == .zero, placeSearchTracking.isWaiting else { return }
            case .results:
                return
            case .idle, .failed:
                break
            }
        }
        startPlaceSearch(query, for: role, using: search, debounce: debounce)
    }

    /// Where a search for `role` ranks near, and its results' distances are measured from: the
    /// trip's other end. A start still being located is no place yet, so a destination search
    /// then ranks near the destination on hand.
    public func placeSearchAnchor(for role: PlaceRole) -> GeoCoordinate {
        if role == .campus, !isStartPending {
            return places.home.coordinate
        }
        return places.campus.coordinate
    }

    /// Try Again after a failed search: asks for the same text at once.
    public func retryPlaceSearch() {
        guard canSearchPlaces, let search = liveBackend?.placeSearch,
              let query = placeSearchTracking.query, let role = placeSearchTracking.role else { return }
        startPlaceSearch(query, for: role, using: search, debounce: .zero)
    }

    /// Stops any search and forgets its results, for example when the search is closed.
    public func cancelPlaceSearch() {
        placeSearchTask?.cancel()
        placeSearchTask = nil
        placeSearchTracking.token &+= 1
        placeSearchTracking.query = nil
        placeSearchTracking.role = nil
        placeSearchTracking.isWaiting = false
        if placeSearch != .idle {
            placeSearch = .idle
        }
    }

    /// Makes a search result the trip's start (home) or destination (campus), stores it, and
    /// recalculates; then ends the search. Returns false and changes nothing for a result that
    /// is not a usable place.
    @discardableResult
    public func choosePlace(_ suggestion: PlaceSuggestion, for role: PlaceRole) -> Bool {
        guard let place = suggestion.place else { return false }
        cancelPlaceSearch()
        if role == .home {
            setSavedStart(place)
        } else {
            setPlace(place, for: role)
        }
        return true
    }

    /// Waits for the running search. Tests use this; the UI never needs to.
    func waitForPlaceSearch() async {
        while let task = placeSearchTask {
            await task.value
            if placeSearchTask == task {
                placeSearchTask = nil
            }
        }
    }

    private func startPlaceSearch(_ query: String, for role: PlaceRole, using search: any PlaceSearching, debounce: Duration) {
        placeSearchTask?.cancel()
        placeSearchTracking.token &+= 1
        let token = placeSearchTracking.token
        // Results for the other field are never offered for this one.
        let earlier = placeSearchTracking.role == role ? placeSearch.places : []
        placeSearchTracking.query = query
        placeSearchTracking.role = role
        placeSearchTracking.isWaiting = debounce > .zero
        placeSearch = .searching(query: query, earlier: earlier)
        let near = placeSearchAnchor(for: role)
        placeSearchTask = Task { [weak self] in
            if debounce > .zero {
                do {
                    try await Task.sleep(for: debounce)
                } catch {
                    return
                }
                self?.placeSearchWasSent(token: token)
            }
            let outcome = await WaitItOutModel.resolvePlaces(query, near: near, using: search)
            guard !Task.isCancelled else { return }
            self?.applyPlaceSearch(outcome, query: query, token: token)
        }
    }

    private func placeSearchWasSent(token: UInt64) {
        guard token == placeSearchTracking.token else { return }
        placeSearchTracking.isWaiting = false
    }

    private func applyPlaceSearch(_ outcome: Result<[PlaceSuggestion], any Error>, query: String, token: UInt64) {
        guard token == placeSearchTracking.token else { return }
        placeSearchTask = nil
        switch outcome {
        case .success(let places):
            placeSearch = .results(query: query, places: places)
        case .failure(let error):
            placeSearch = .failed(
                query: query,
                message: PlaceSearchText.message(for: error),
                isRetryable: Self.placeSearchCanBeRetried(after: error)
            )
        }
    }

    /// Whether Try Again can help: not when the server cannot search or refused the text
    /// (`PlaceSearchFailure`), and not when no server address is set, which only Settings
    /// changes. Every other failure may clear on its own.
    nonisolated static func placeSearchCanBeRetried(after error: any Error) -> Bool {
        if error is PlaceSearchFailure {
            return false
        }
        if let failure = error as? CommuteProviderFailure, failure.kind == .notConfigured {
            return false
        }
        return true
    }

    /// Asks the search off the main actor. A cancelled request is reported as cancelled and
    /// then dropped by the caller.
    private nonisolated static func resolvePlaces(_ query: String, near: GeoCoordinate, using search: any PlaceSearching) async -> Result<[PlaceSuggestion], any Error> {
        do {
            return .success(try await search.places(matching: query, near: near))
        } catch {
            return .failure(error)
        }
    }
}
