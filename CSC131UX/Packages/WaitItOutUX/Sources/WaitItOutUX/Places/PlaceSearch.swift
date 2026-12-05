import Foundation

/// One place the team backend's place search offered for typed text: a short name to show, the
/// full address beneath it, and where it is. Valid by construction: the name is trimmed and
/// nonempty and the coordinate is finite and in range, so choosing it always yields a usable
/// `CommutePlace`.
public struct PlaceSuggestion: Identifiable, Hashable, Sendable {
    /// The backend's id for the place. Unique within one answer.
    public let id: String
    /// Trimmed, never empty: a business, a campus, or the street address.
    public let name: String
    /// The full address, trimmed, or `nil` when the backend sent none or it only repeats the name.
    public let address: String?
    public let coordinate: GeoCoordinate

    /// `nil` when the name is empty after trimming or the coordinate is unusable.
    public init?(id: String, name: String, address: String?, coordinate: GeoCoordinate) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, coordinate.isValid else { return nil }
        let trimmedAddress = address?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = id
        self.name = String(trimmedName.prefix(PlaceSuggestion.maximumNameLength))
        self.address = (trimmedAddress?.isEmpty ?? true) || trimmedAddress == trimmedName ? nil : trimmedAddress
        self.coordinate = coordinate
    }

    /// The longest name kept for a place; longer names are cut, never refused.
    public static let maximumNameLength = 120

    /// The suggestion as a home or campus. Only the name and the coordinate are kept.
    public var place: CommutePlace? {
        try? CommutePlace(name: name, coordinate: coordinate)
    }
}

/// Searches places by name or address for the Map's From and To fields. The host's
/// implementation asks the team backend (`BackendPlaceSearch`); nothing else looks places up.
public protocol PlaceSearching: Sendable {
    /// Places matching `query`, the closest to `near` first when it is given. An empty list
    /// means nothing matched; failures throw `PlaceSearchFailure` or `CommuteProviderFailure`.
    func places(matching query: String, near: GeoCoordinate?) async throws -> [PlaceSuggestion]
}

/// A place search that asking again will not fix, so Try Again is not offered.
public enum PlaceSearchFailure: Error, Equatable, Sendable {
    /// The server has no place search: it predates it or it is not set up there.
    case notSupported
    /// The server refused the text itself (400 `bad_request`).
    case refused
}

/// What the typed text is worth asking about: trimmed, at least `minimumLength` characters
/// (the team app waits for three, story 3-1) and at most `maximumLength` Unicode scalars, which
/// is what the backend accepts: its schema counts code points, not characters, so a flag or an
/// accent written as two scalars counts twice.
public enum PlaceSearchQuery {
    public static let minimumLength = 3
    public static let maximumLength = 100

    /// The text to send, or `nil` while it is too short to ask about. Longer text is cut to
    /// the backend's limit rather than refused.
    public static func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= minimumLength else { return nil }
        return bounded(trimmed)
    }

    /// `text` trimmed and cut to at most `maximumLength` Unicode scalars, between whole
    /// characters, so a flag or an accented letter is never sent in half.
    public static func bounded(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.unicodeScalars.count > maximumLength else { return trimmed }
        var cut = ""
        var scalars = 0
        for character in trimmed {
            scalars += character.unicodeScalars.count
            guard scalars <= maximumLength else { break }
            cut.append(character)
        }
        return cut.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Where the Map's place search stands. Never stored.
public enum PlaceSearchState: Equatable, Sendable {
    /// Nothing typed yet, or too little to ask about.
    case idle
    /// Asking about `query`. `earlier` are the previous answer's places, kept on screen meanwhile.
    case searching(query: String, earlier: [PlaceSuggestion])
    /// The backend answered for `query`; an empty list means nothing matched.
    case results(query: String, places: [PlaceSuggestion])
    /// The search failed for `query`. `isRetryable` is false when the server has no search.
    case failed(query: String, message: String, isRetryable: Bool)

    /// The places to list now.
    public var places: [PlaceSuggestion] {
        switch self {
        case .idle, .failed:
            return []
        case .searching(_, let earlier):
            return earlier
        case .results(_, let places):
            return places
        }
    }

    public var isSearching: Bool {
        if case .searching = self { return true }
        return false
    }
}

/// The sentences the place search shows, kept apart from the view so they are tested.
public enum PlaceSearchText {
    /// Under the field before enough has been typed.
    public static let prompt = "Type at least \(PlaceSearchQuery.minimumLength) letters of a place name or an address."
    /// Under the search field, above the results: where they come from.
    public static let sourceNote = "Places come from the team backend's place search, which receives the text typed here. Both places' coordinates are sent to the team backend to plan each trip, and a change asks it for every leave-home time again."
    /// The search field's placeholder for a role.
    public static func placeholder(for role: PlaceRole) -> String {
        switch role {
        case .home: return "Search for a starting point"
        case .campus: return "Search for a destination"
        }
    }

    /// The empty answer.
    public static func noMatches(for query: String) -> String {
        "No places match \u{201C}\(query)\u{201D}. Try a fuller name or a street address."
    }

    /// The failure message for a search that threw.
    public static func message(for error: any Error) -> String {
        if let failure = error as? PlaceSearchFailure {
            switch failure {
            case .notSupported:
                return "This server does not offer place search. Enter the coordinates instead."
            case .refused:
                return "The team backend could not search for this text. Try other words."
            }
        }
        guard let failure = error as? CommuteProviderFailure else {
            return "Place search did not work. Try again."
        }
        switch failure.kind {
        case .notConfigured:
            return "No server address is set. Add one in Settings under Data source."
        case .offline:
            return "The team backend could not be reached. Check the connection and try again."
        case .timedOut:
            return "The team backend took too long to answer. Try again."
        case .server(let status) where status == 502 || status == 503:
            return "Place search is not available on the team backend right now. Try again shortly."
        default:
            return "Place search did not work. Try again."
        }
    }
}
