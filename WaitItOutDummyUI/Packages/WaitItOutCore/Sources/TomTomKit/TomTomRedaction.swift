import Foundation

/// Hides API keys in text such as URLs before it is logged or shown.
public enum TomTomRedaction: Sendable {
    /// Replaces the value of every `key=` query parameter (any letter case) with `REDACTED`.
    /// A preceding name character means another parameter, so `monkey=1` is left alone.
    public static func redact(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var output = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            if startsKeyParameter(scalars, at: index) {
                output.append(contentsOf: scalars[index..<(index + 4)])
                output.append(contentsOf: "REDACTED".unicodeScalars)
                index += 4
                while index < scalars.count, isValueScalar(scalars[index]) { index += 1 }
            } else {
                output.append(scalars[index])
                index += 1
            }
        }
        return String(output)
    }

    private static func startsKeyParameter(_ scalars: [Unicode.Scalar], at index: Int) -> Bool {
        guard index + 4 <= scalars.count else { return false }
        if index > 0, isNameScalar(scalars[index - 1]) { return false }
        return lowercased(scalars[index]) == "k"
            && lowercased(scalars[index + 1]) == "e"
            && lowercased(scalars[index + 2]) == "y"
            && scalars[index + 3] == "="
    }

    private static func lowercased(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        ("A"..."Z").contains(scalar) ? Unicode.Scalar(scalar.value + 32) ?? scalar : scalar
    }

    private static func isNameScalar(_ scalar: Unicode.Scalar) -> Bool {
        URLText.isUnreserved(scalar) && scalar != "." && scalar != "~"
    }

    private static func isValueScalar(_ scalar: Unicode.Scalar) -> Bool {
        URLText.isUnreserved(scalar) || scalar == "%" || scalar == "+"
    }
}
