import Foundation

/// A TomTom API key. Every textual and reflected form is redacted, so the key cannot reach logs or UI by accident.
public struct TomTomAPIKey: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let rawValue: String

    /// Trims surrounding whitespace; accepts only URL-unreserved ASCII (TomTom keys are alphanumeric).
    public init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy(URLText.isUnreserved) else { return nil }
        rawValue = trimmed
    }

    /// Short values reveal nothing, because four characters would be most of them.
    public var description: String {
        guard rawValue.count >= 12 else { return "TomTom API key (redacted)" }
        return "TomTom API key ending \(rawValue.suffix(4))"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}
