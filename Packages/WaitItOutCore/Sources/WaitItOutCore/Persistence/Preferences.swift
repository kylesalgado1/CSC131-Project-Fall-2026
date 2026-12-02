import Foundation

public enum AppearancePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

public enum PlaceRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case home, campus

    public var id: String { rawValue }
    public var title: String { self == .home ? "Home" : "Campus" }
}

/// Test-commute settings found in a file from before TomTom. They are kept only so Settings
/// can say they were retired; they are never turned into an estimate or labeled TomTom.
public struct RetiredTestCommute: Hashable, Codable, Sendable {
    public let minutes: Int?
    public let scenario: String?

    public init(minutes: Int?, scenario: String?) {
        self.minutes = minutes
        self.scenario = scenario
    }

    public var summary: String {
        var parts: [String] = []
        if let minutes { parts.append("\(minutes)-minute test commute") }
        if let scenario { parts.append("\(scenario.capitalized) scenario") }
        return parts.isEmpty ? "the test commute settings" : parts.joined(separator: ", ")
    }
}

/// Everything Settings and the Calendar remember. The API key is not here: it lives in the Keychain.
public struct Preferences: Hashable, Sendable {
    public var appearance: AppearancePreference = .system
    public var home: Place = .sampleHome
    public var campus: Place = .sampleCampus
    public var calendarMode: CalendarMode = .day
    public var leaveHomeRemindersEnabled = false
    public var simulatesReminderFailure = false
    public var retiredTestCommute: RetiredTestCommute?
    /// How far around an activity's end the trip home is compared.
    public var returnWindow: ReturnWindow = .standard
    /// The longest wait for a shorter drive home that the Leave time card may suggest.
    public var waitLimit: WaitLimit = .standard
    /// How far around home the Trip tab's traffic tile looks.
    public var trafficRadius: TrafficRadius = .default

    public init() {}

    public func place(_ role: PlaceRole) -> Place {
        role == .home ? home : campus
    }

    public func isSample(_ role: PlaceRole) -> Bool {
        role == .home ? home == .sampleHome : campus == .sampleCampus
    }
}

extension Preferences: Codable {
    private enum CodingKeys: String, CodingKey {
        case appearance, home, campus, calendarMode, leaveHomeRemindersEnabled, simulatesReminderFailure, retiredTestCommute
        case returnWindow, waitLimit, trafficRadius
    }

    /// Tolerant per field: a missing or unusable value falls back to its default, so one bad
    /// value never costs the other settings.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        if let value = try? container.decodeIfPresent(AppearancePreference.self, forKey: .appearance) { appearance = value }
        if let value = try? container.decodeIfPresent(Place.self, forKey: .home) { home = value }
        if let value = try? container.decodeIfPresent(Place.self, forKey: .campus) { campus = value }
        if let value = try? container.decodeIfPresent(CalendarMode.self, forKey: .calendarMode) { calendarMode = value }
        if let value = try? container.decodeIfPresent(Bool.self, forKey: .leaveHomeRemindersEnabled) { leaveHomeRemindersEnabled = value }
        if let value = try? container.decodeIfPresent(Bool.self, forKey: .simulatesReminderFailure) { simulatesReminderFailure = value }
        retiredTestCommute = try? container.decodeIfPresent(RetiredTestCommute.self, forKey: .retiredTestCommute)
        if let value = try? container.decodeIfPresent(ReturnWindow.self, forKey: .returnWindow) { returnWindow = value }
        if let value = try? container.decodeIfPresent(WaitLimit.self, forKey: .waitLimit) { waitLimit = value }
        if let value = try? container.decodeIfPresent(TrafficRadius.self, forKey: .trafficRadius) { trafficRadius = value }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(home, forKey: .home)
        try container.encode(campus, forKey: .campus)
        try container.encode(calendarMode, forKey: .calendarMode)
        try container.encode(leaveHomeRemindersEnabled, forKey: .leaveHomeRemindersEnabled)
        try container.encode(simulatesReminderFailure, forKey: .simulatesReminderFailure)
        try container.encodeIfPresent(retiredTestCommute, forKey: .retiredTestCommute)
        try container.encode(returnWindow, forKey: .returnWindow)
        try container.encode(waitLimit, forKey: .waitLimit)
        try container.encode(trafficRadius, forKey: .trafficRadius)
    }
}
