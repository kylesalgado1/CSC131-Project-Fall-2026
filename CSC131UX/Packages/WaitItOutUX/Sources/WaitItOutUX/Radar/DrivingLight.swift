import Foundation

/// The small vertical traffic light on the driving map and the two lines beside it (Traffic
/// Radar contract, section 4.8): the road, then a short status such as "Moderate · 8.4 mi
/// ahead". Pure: built from the radar's reading, so the lamp is always the one the contract's
/// rules light, and the words count down with the same progress.
public struct DrivingLight: Equatable, Sendable {
    /// The lit lamp, or `nil` when traffic is unknown and every lamp is dim.
    public let lamp: RadarLamp?
    /// The first line: the zone's road, the road the vehicle is on, or "Current route".
    public let title: String
    /// The second line: "Moderate · 8.4 mi ahead", "Heavy · 1.2 mi remaining",
    /// "Clear · next 5 mi" or "Traffic unavailable".
    public let status: String
    /// Why traffic is unknown, in the contract's words, or `nil` while it is known. Shown
    /// under the status in smaller type, so a refused location or a weak signal is never
    /// hidden behind "Traffic unavailable".
    public let reason: String?

    /// The status of unknown traffic.
    public static let unavailableStatus = "Traffic unavailable"
    /// The word for confirmed clear traffic.
    public static let clearWord = "Clear"

    /// A light as given. Views take theirs from `make`.
    public init(lamp: RadarLamp?, title: String, status: String, reason: String?) {
        self.lamp = lamp
        self.title = title
        self.status = status
        self.reason = reason
    }

    /// The whole light in one sentence for assistive technology: the lamp in words, then the
    /// two lines and the reason.
    public var accessibilityLabel: String {
        let words = [title, status, reason].compactMap { $0 }.joined(separator: ". ")
        return "\(RadarText.lampSentence(lamp)) \(words)."
    }

    /// The severity in one word: "Moderate" or "Heavy".
    public static func severityWord(_ severity: CongestionSeverity) -> String {
        switch severity {
        case .moderate: return "Moderate"
        case .heavy: return "Heavy"
        }
    }

    /// "Moderate · 8.4 mi ahead".
    public static func aheadStatus(severity: CongestionSeverity, miles: Double) -> String {
        "\(severityWord(severity)) · \(RadarText.shortDistance(miles: miles)) ahead"
    }

    /// "Moderate · 1.2 mi remaining".
    public static func remainingStatus(severity: CongestionSeverity, miles: Double) -> String {
        "\(severityWord(severity)) · \(RadarText.shortDistance(miles: miles)) remaining"
    }

    /// "Clear · next 5 mi".
    public static func clearStatus(miles: Double) -> String {
        "\(clearWord) · next \(RadarText.shortDistance(miles: miles))"
    }

    /// The light for a reading. `roadName` is the road the vehicle is on when known (from the
    /// congestion's roads or the directions), which names a clear or unknown reading; a zone
    /// names itself.
    public static func make(reading: RadarReading, roadName: String?) -> DrivingLight {
        switch reading.phase {
        case .upcoming(let zone, let milesAhead):
            return DrivingLight(
                lamp: reading.lamp,
                title: RadarText.title(roadName: zone.roadName),
                status: aheadStatus(severity: zone.severity, miles: milesAhead),
                reason: nil
            )
        case .current(let zone, let milesToEnd):
            return DrivingLight(
                lamp: reading.lamp,
                title: RadarText.title(roadName: zone.roadName),
                status: remainingStatus(severity: zone.severity, miles: milesToEnd),
                reason: nil
            )
        case .clear(let miles):
            return DrivingLight(
                lamp: reading.lamp,
                title: RadarText.title(roadName: roadName),
                status: clearStatus(miles: miles),
                reason: nil
            )
        case .unknown(let reason):
            return DrivingLight(
                lamp: nil,
                title: RadarText.title(roadName: roadName),
                status: unavailableStatus,
                reason: reason.detail
            )
        }
    }
}
