import CoreGraphics
import Foundation

/// Turns a press-and-drag on a day's time grid into an activity interval: both ends snap to
/// 15 minutes of elapsed time from the day's start, the interval is at least 15 minutes long,
/// and it stays inside the day. Views pass offsets; they never snap or clamp themselves.
public enum GridSnap {
    public static let step: TimeInterval = 15 * 60
    /// Drags shorter than this many points are ignored, so a press is not a creation.
    public static let minimumDragDistance: CGFloat = 10

    public static func interval(layout: DayTimelineLayout, fromOffset: CGFloat, toOffset: CGFloat) -> Range<Date>? {
        guard abs(toOffset - fromOffset) >= minimumDragDistance else { return nil }
        let day = layout.day
        var start = snap(layout.date(atOffset: min(fromOffset, toOffset)), in: day)
        var end = snap(layout.date(atOffset: max(fromOffset, toOffset)), in: day)
        if end.timeIntervalSince(start) < step {
            end = start.addingTimeInterval(step)
        }
        if end > day.upperBound {
            end = day.upperBound
            start = min(start, end.addingTimeInterval(-step))
        }
        return start < end ? start..<end : nil
    }

    public static func snap(_ date: Date, in day: Range<Date>) -> Date {
        let elapsed = date.timeIntervalSince(day.lowerBound)
        let snapped = (elapsed / step).rounded() * step
        return min(day.upperBound, max(day.lowerBound, day.lowerBound.addingTimeInterval(snapped)))
    }
}
