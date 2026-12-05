import Foundation

/// One coloured stretch of the route on the driving map (Traffic Radar contract, section 4.8):
/// green where a traffic service confirmed the road clear within the scan, yellow or red over
/// a zone. Measured in route miles of the answer the route and the zones came in, and drawn on
/// that answer's own points, so a highlight follows the road's curves exactly.
public struct DrivingHighlight: Equatable, Sendable, Identifiable {
    /// What the stretch says about traffic. Never `.unknown`: where traffic is unknown no
    /// highlight is drawn and the route keeps its usual colour.
    public let tone: RadarScene.Tone
    /// Where the stretch begins along the route.
    public let startMiles: Double
    /// Where the stretch ends along the route.
    public let endMiles: Double
    /// The zone the stretch shows, or `nil` for a clear stretch.
    public let zoneID: String?
    /// The stretch's points on the route, start to end: at least two.
    public let coordinates: [GeoCoordinate]

    /// Unique within one set of highlights: the tone and where the stretch begins.
    public var id: String {
        "\(tone)-\(zoneID ?? "clear")-\(startMiles)"
    }

    /// A stretch as given. Views take theirs from `DrivingHighlights.make`.
    public init(tone: RadarScene.Tone, startMiles: Double, endMiles: Double, zoneID: String?, coordinates: [GeoCoordinate]) {
        self.tone = tone
        self.startMiles = startMiles
        self.endMiles = endMiles
        self.zoneID = zoneID
        self.coordinates = coordinates
    }
}

/// Which stretches of the route the driving map colours (contract section 4.8). Pure.
///
/// - Only ahead of the vehicle, in its direction of travel: nothing behind the progress is
///   coloured, and a zone the vehicle is in is coloured from the vehicle on.
/// - Only the route the traffic came with: the caller passes the radar's route, never another
///   answer's line.
/// - Unknown traffic colours nothing, so the route keeps its usual colour and nothing reads as
///   clear.
/// - A zone is shown when the vehicle is in it or when it starts within the scan, the same
///   rule that decides which zone lights a lamp, and then over its whole length even where
///   it runs past the end of the scan, so the driver sees exactly which stretch is congested.
/// - The rest of the scanned stretch, from the vehicle to `rangeMiles` ahead or the end of the
///   route, is confirmed clear and green. Beyond the scan the route keeps its usual colour:
///   a zone that starts out there is not shown, so the road there is never called clear.
public enum DrivingHighlights {
    /// Stretches shorter than this are left out: too short to see, and the edge of a zone.
    public static let minimumMiles: Double = 0.001

    /// The highlights for a vehicle at `progressMiles` looking `rangeMiles` ahead. Clear
    /// stretches come first, then moderate zones, then heavy ones, so where two zones touch the
    /// heavier is drawn on top.
    public static func make(route: RadarRoute, traffic: RadarTraffic, progressMiles: Double, rangeMiles: Double) -> [DrivingHighlight] {
        guard case .known(let congestion) = traffic else { return [] }
        let progress = route.clamped(progressMiles)
        let range = rangeMiles.isFinite ? max(0, rangeMiles) : 0
        let scanEnd = min(progress + range, route.totalMiles)

        let shown = congestion.zones.filter { zone in
            zone.endMiles > progress && (zone.startMiles <= progress || zone.startMiles - progress <= range)
        }
        let zoneStretches: [(zone: CongestionZone, start: Double, end: Double)] = shown.compactMap { zone in
            let start = max(zone.startMiles, progress)
            let end = min(zone.endMiles, route.totalMiles)
            guard end - start >= minimumMiles else { return nil }
            return (zone, start, end)
        }

        var highlights: [DrivingHighlight] = []
        for gap in clearGaps(from: progress, to: scanEnd, around: zoneStretches.map { ($0.start, $0.end) }) {
            if let highlight = stretch(on: route, from: gap.start, to: gap.end, tone: .clear, zoneID: nil) {
                highlights.append(highlight)
            }
        }
        let ordered = zoneStretches.sorted { ($0.zone.severity, $0.start) < ($1.zone.severity, $1.start) }
        for item in ordered {
            if let highlight = stretch(on: route, from: item.start, to: item.end, tone: .tone(for: item.zone.severity), zoneID: item.zone.id) {
                highlights.append(highlight)
            }
        }
        return highlights
    }

    /// The parts of `start` to `end` that no zone covers, in order.
    static func clearGaps(from start: Double, to end: Double, around zones: [(start: Double, end: Double)]) -> [(start: Double, end: Double)] {
        guard end - start >= minimumMiles else { return [] }
        var gaps: [(start: Double, end: Double)] = []
        var cursor = start
        for zone in zones.sorted(by: { $0.start < $1.start }) {
            if zone.end <= cursor { continue }
            if zone.start >= end { break }
            if zone.start - cursor >= minimumMiles {
                gaps.append((cursor, min(zone.start, end)))
            }
            cursor = max(cursor, zone.end)
            if cursor >= end { break }
        }
        if end - cursor >= minimumMiles {
            gaps.append((cursor, end))
        }
        return gaps
    }

    /// The stretches of the route from the vehicle to its end that none of `highlights`
    /// covers, as lines of at least two points: what the map draws in the route's usual colour.
    public static func uncovered(route: RadarRoute, by highlights: [DrivingHighlight], progressMiles: Double) -> [[GeoCoordinate]] {
        let progress = route.clamped(progressMiles)
        return clearGaps(from: progress, to: route.totalMiles, around: highlights.map { ($0.startMiles, $0.endMiles) })
            .map { gap in route.points(fromMile: gap.start, toMile: gap.end).map(\.coordinate) }
            .filter { $0.count >= 2 }
    }

    private static func stretch(on route: RadarRoute, from start: Double, to end: Double, tone: RadarScene.Tone, zoneID: String?) -> DrivingHighlight? {
        let coordinates = route.points(fromMile: start, toMile: end).map(\.coordinate)
        guard coordinates.count >= 2 else { return nil }
        return DrivingHighlight(tone: tone, startMiles: start, endMiles: end, zoneID: zoneID, coordinates: coordinates)
    }
}
