import Foundation

/// Pure text helpers for building TomTom URLs.
enum URLText {
    static func isUnreserved(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "A"..."Z", "a"..."z", "0"..."9", "-", ".", "_", "~": return true
        default: return false
        }
    }

    /// Percent-encodes the UTF-8 bytes of everything except RFC 3986 unreserved characters and `keeping`.
    /// Used for the search text path segment and for query values, so `+` always becomes `%2B`.
    static func encode(_ text: String, keeping extras: Set<Unicode.Scalar> = []) -> String {
        let hexDigits = Array("0123456789ABCDEF".unicodeScalars)
        var output = String.UnicodeScalarView()
        for byte in text.utf8 {
            let scalar = Unicode.Scalar(byte)
            if byte < 0x80, isUnreserved(scalar) || extras.contains(scalar) {
                output.append(scalar)
            } else {
                output.append("%")
                output.append(hexDigits[Int(byte >> 4)])
                output.append(hexDigits[Int(byte & 0x0F)])
            }
        }
        return String(output)
    }

    /// Plain decimal degrees with at most six places (about 0.1 m) and no exponent or locale separators.
    static func decimal(_ value: Double) -> String {
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    /// TomTom's `location` type: `latitude,longitude`.
    static func location(_ coordinate: GeoCoordinate) -> String {
        "\(decimal(coordinate.latitude)),\(decimal(coordinate.longitude))"
    }

    /// RFC 3339 with an explicit numeric offset, as in TomTom's documented `dateTime` examples
    /// (for example 2026-11-04T16:30:00+00:00). Returns nil for a non-finite date.
    static func dateTime(_ date: Date) -> String? {
        guard date.timeIntervalSinceReferenceDate.isFinite else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"
        return formatter.string(from: date)
    }

    /// Parses TomTom response `dateTime` values, which carry an offset such as +02:00.
    static func parseDateTime(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}
