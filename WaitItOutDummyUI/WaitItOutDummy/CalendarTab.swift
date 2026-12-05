import SwiftUI
import WaitItOutCore

/// Calendar tab: a compact Day / Week / Month switch, previous and next, and Today. The
/// selected date is the model's, so it survives switching views and tabs; the chosen view is
/// remembered across launches.
@MainActor
struct CalendarTab: View {
    let model: WaitItOutModel

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                CalendarHeader(model: model)
                Divider()
                    .uiCheckBanner()
                switch model.calendarMode {
                case .day:
                    DayCalendarView(model: model)
                case .week:
                    WeekCalendarView(model: model)
                case .month:
                    MonthCalendarView(model: model)
                }
            }
            .overlay(alignment: .top) {
                if model.isLoaded && model.activities.isEmpty && model.calendarMode != .month {
                    EmptyScheduleCard(model: model)
                        .padding(.top, 120)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Today") {
                        withAnimation(.snappy) { model.showToday() }
                    }
                    .disabled(model.isShowingToday && model.selectedDate == model.today)
                }
                ToolbarItem(placement: .principal) {
                    Picker("Calendar view", selection: modeBinding) {
                        ForEach(CalendarMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.beginNewActivity()
                    } label: {
                        Label("Add Activity", systemImage: "plus")
                    }
                }
            }
        }
    }

    private var modeBinding: Binding<CalendarMode> {
        Binding(
            get: { model.calendarMode },
            set: { mode in withAnimation(.snappy) { model.setCalendarMode(mode) } }
        )
    }
}

/// Previous, the title of what is shown, and next.
@MainActor
struct CalendarHeader: View {
    let model: WaitItOutModel

    var body: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(.snappy) { model.showPrevious() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Previous \(model.calendarMode.unitName)")

            Text(model.calendarTitle)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)

            Button {
                withAnimation(.snappy) { model.showNext() }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Next \(model.calendarMode.unitName)")
        }
        .padding(.horizontal, 6)
    }
}

/// Shown over an empty calendar. The grid stays usable underneath.
@MainActor
struct EmptyScheduleCard: View {
    let model: WaitItOutModel

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "calendar.badge.plus")
                .font(.title)
                .foregroundStyle(Color.accentColor)
            Text("No activities yet")
                .font(.headline)
            Text("Add your classes and plans with their ideal arrival time, and TomTom works out when to leave.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Button("Add Activity") { model.beginNewActivity() }
                    .buttonStyle(.borderedProminent)
                Button("Load Sample") {
                    Task { await model.loadSamples() }
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(18)
        .frame(maxWidth: 360)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        .padding(.horizontal, 24)
    }
}

// MARK: Day

/// The selected day's hourly timeline under a strip of its week.
@MainActor
struct DayCalendarView: View {
    let model: WaitItOutModel

    var body: some View {
        VStack(spacing: 0) {
            DayStrip(model: model)
            Divider()
            DayTimeline(model: model)
        }
    }
}

@MainActor
struct DayStrip: View {
    let model: WaitItOutModel

    var body: some View {
        let week = model.navigator.week(containing: model.selectedDate)
        let blocks = model.blocksByDay(week)
        HStack(spacing: 4) {
            ForEach(week, id: \.self) { day in
                Button {
                    withAnimation(.snappy) { model.select(day) }
                } label: {
                    DayCell(
                        day: day,
                        isSelected: day == model.selectedDate,
                        isToday: day == model.today,
                        count: blocks[day]?.count ?? 0
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

struct DayCell: View {
    let day: LocalDate
    let isSelected: Bool
    let isToday: Bool
    let count: Int

    var body: some View {
        VStack(spacing: 3) {
            Text(Fmt.weekdayShortNames[weekdayIndex].uppercased())
                .font(.caption2.weight(.medium))
                .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.secondary)
            Text(Fmt.dayNumber(day))
                .font(.body.weight(isToday || isSelected ? .bold : .regular))
                .foregroundStyle(isSelected ? Color.white : (isToday ? Color.accentColor : Color.primary))
            Circle()
                .fill(count > 0 ? (isSelected ? Color.white : Color.accentColor) : Color.clear)
                .frame(width: 5, height: 5)
        }
        .frame(maxWidth: .infinity, minHeight: 52)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? Color.accentColor : (isToday ? Color.accentColor.opacity(0.12) : Color.clear))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Fmt.day(day))
        .accessibilityValue("\(isToday ? "Today, " : "")\(count) \(count == 1 ? "activity" : "activities")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var weekdayIndex: Int {
        day.weekday(in: .gregorian(in: Fmt.displayZone)) - 1
    }
}

struct CreationDrag: Equatable {
    var startY: CGFloat
    var currentY: CGFloat
}

/// One day's timeline: blocks sized by duration, ideal-arrival markers, the current time, and
/// press-hold-drag creation. Positions come from `DayTimelineLayout` and `OverlapLayout`.
@MainActor
struct DayTimeline: View {
    let model: WaitItOutModel
    @State private var creation: CreationDrag?

    private let gutter: CGFloat = 54
    private let hourHeight: CGFloat = 60

    var body: some View {
        let date = model.selectedDate
        let range = model.navigator.range(of: date)
        let layout = DayTimelineLayout(day: range, hourHeight: hourHeight)
        let occurrences = model.occurrences(in: range)
        ScrollViewReader { proxy in
            ScrollView {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(layout.hourMarks, id: \.index) { mark in
                            HourRow(label: Fmt.hour(mark.instant), gutter: gutter)
                                .frame(height: hourHeight, alignment: .top)
                                .id(mark.index)
                        }
                    }
                    canvas(layout: layout, occurrences: occurrences, range: range)
                        .padding(.leading, gutter)
                        .padding(.trailing, 10)
                        .frame(height: layout.height)
                }
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
            .scrollDisabled(creation != nil)
            .overlay(alignment: .top) {
                if model.isLoaded && !model.activities.isEmpty && occurrences.isEmpty {
                    Text("Nothing on \(Fmt.day(date))")
                        .font(.subheadline)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 12)
                        .allowsHitTesting(false)
                }
            }
            .onAppear { scroll(proxy, layout: layout, occurrences: occurrences, range: range) }
            .onChange(of: date) { scroll(proxy, layout: layout, occurrences: occurrences, range: range) }
        }
    }

    private func canvas(layout: DayTimelineLayout, occurrences: [Occurrence], range: Range<Date>) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let blocks = occurrences.filter { $0.activityInterval.overlaps(range) }
            let placed = OverlapLayout.columns(for: blocks)
            let columns = Dictionary(placed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let arrivals = occurrences.filter { range.contains($0.idealArrival) && $0.idealArrival < $0.start }
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(HoldAndDragGesture(
                        coordinateSpace: .named("dayCanvas"),
                        onChange: { start, current in
                            creation = CreationDrag(startY: start.y, currentY: current.y)
                        },
                        onEnd: { start, current in
                            creation = nil
                            if let interval = GridSnap.interval(layout: layout, fromOffset: start.y, toOffset: current.y) {
                                model.beginNewActivity(spanning: interval)
                            }
                        },
                        onCancel: { creation = nil }
                    ))
                ForEach(arrivals) { occurrence in
                    let x = markerX(for: occurrence, columns: columns, width: width) + 14
                    let top = layout.offset(for: occurrence.idealArrival)
                    let bottom = layout.offset(for: min(max(occurrence.start, range.lowerBound), range.upperBound))
                    Path { path in
                        path.move(to: CGPoint(x: x, y: top))
                        path.addLine(to: CGPoint(x: x, y: bottom))
                    }
                    .stroke(occurrence.tint.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .allowsHitTesting(false)
                }
                ForEach(placed) { item in
                    if let frame = layout.frame(for: item.occurrence.activityInterval) {
                        let columnWidth = width / CGFloat(item.columnCount)
                        Button {
                            model.showDetails(item.occurrence)
                        } label: {
                            BlockView(
                                occurrence: item.occurrence,
                                height: frame.height,
                                clippedTop: frame.isClippedAtStart,
                                clippedBottom: frame.isClippedAtEnd,
                                leaveBy: model.departureState(for: item.occurrence).departure?.leaveAt
                            )
                        }
                        .buttonStyle(.plain)
                        .frame(width: max(columnWidth - 3, 12), height: frame.height)
                        .offset(x: CGFloat(item.column) * columnWidth, y: frame.minY)
                    }
                }
                ForEach(arrivals) { occurrence in
                    ArrivalMarker(occurrence: occurrence)
                        .offset(x: markerX(for: occurrence, columns: columns, width: width), y: layout.offset(for: occurrence.idealArrival) - 10)
                        .allowsHitTesting(false)
                }
                if let creation {
                    let top = min(creation.startY, creation.currentY)
                    let height = max(abs(creation.currentY - creation.startY), 15)
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.22))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                        )
                        .frame(width: width, height: height)
                        .offset(y: top)
                        .allowsHitTesting(false)
                }
                if range.contains(model.currentTime) {
                    CurrentTimeLine(time: model.currentTime)
                        .offset(y: layout.offset(for: model.currentTime) - 4)
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(.named("dayCanvas"))
        }
    }

    private func markerX(for occurrence: Occurrence, columns: [OccurrenceID: PlacedOccurrence], width: CGFloat) -> CGFloat {
        guard let placed = columns[occurrence.id] else { return 4 }
        return CGFloat(placed.column) * width / CGFloat(placed.columnCount) + 4
    }

    private func scroll(_ proxy: ScrollViewProxy, layout: DayTimelineLayout, occurrences: [Occurrence], range: Range<Date>) {
        let first = occurrences.map { min($0.idealArrival, $0.start) }.filter { range.contains($0) }.min()
        let hour: Int
        if let first {
            hour = layout.hourIndex(containing: first) - 1
        } else if range.contains(model.currentTime) {
            hour = layout.hourIndex(containing: model.currentTime) - 2
        } else {
            hour = 8
        }
        let target = max(0, min(hour, layout.hourCount - 1))
        DispatchQueue.main.async {
            proxy.scrollTo(target, anchor: .top)
        }
    }
}

struct HourRow: View {
    let label: String
    let gutter: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: gutter - 10, alignment: .trailing)
                .offset(y: -7)
            Rectangle()
                .fill(Color(.separator))
                .frame(height: 0.5)
        }
        .accessibilityHidden(true)
    }
}

/// A block on the day timeline.
struct BlockView: View {
    let occurrence: Occurrence
    let height: CGFloat
    let clippedTop: Bool
    let clippedBottom: Bool
    var leaveBy: Date?

    var body: some View {
        let tint = occurrence.tint
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if clippedTop {
                    Image(systemName: "arrow.up")
                        .font(.caption2)
                }
                Text(occurrence.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if occurrence.isRepeating {
                    Image(systemName: "repeat")
                        .font(.caption2)
                }
            }
            if height >= 40 {
                Text("\(Fmt.time(occurrence.start)) – \(Fmt.time(occurrence.end))")
                    .font(.caption2)
                    .lineLimit(1)
            }
            if height >= 64, let leaveBy {
                Label("Leave home \(Fmt.time(leaveBy))", systemImage: "car")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if height >= 88 && occurrence.isSample {
                SampleBadge()
            }
            if clippedBottom {
                Spacer(minLength: 0)
                Image(systemName: "arrow.down")
                    .font(.caption2)
            }
        }
        .foregroundStyle(Color.primary)
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.2)))
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(tint)
                .frame(width: 4)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(occurrence.title)\(occurrence.isSample ? ", sample data" : ""), \(Fmt.time(occurrence.start)) to \(Fmt.time(occurrence.end)), arrive by \(Fmt.time(occurrence.idealArrival))")
        .accessibilityHint("Shows details")
    }
}

struct ArrivalMarker: View {
    let occurrence: Occurrence

    var body: some View {
        Text("Arrive \(Fmt.time(occurrence.idealArrival))")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background {
                Capsule()
                    .fill(Color(.systemBackground))
                    .overlay(Capsule().fill(occurrence.tint.opacity(0.16)))
            }
            .overlay(Capsule().strokeBorder(occurrence.tint, lineWidth: 1))
            .fixedSize()
            .accessibilityLabel("Ideal arrival \(Fmt.time(occurrence.idealArrival)) for \(occurrence.title)")
    }
}

struct CurrentTimeLine: View {
    let time: Date

    var body: some View {
        HStack(spacing: 0) {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)
            Rectangle()
                .fill(Color.red)
                .frame(height: 1.5)
        }
        .offset(x: -4)
        .accessibilityElement()
        .accessibilityLabel("Current time, \(Fmt.time(time))")
    }
}

/// Press, hold for 0.35 seconds, then drag. A UIKit long press rather than a SwiftUI gesture
/// sequence, because the SwiftUI sequence stopped ordinary swipes on empty grid space from
/// scrolling: here the scroll view wins when the finger moves first, and the hold wins otherwise.
struct HoldAndDragGesture: UIGestureRecognizerRepresentable {
    let coordinateSpace: NamedCoordinateSpace
    let onChange: (_ start: CGPoint, _ current: CGPoint) -> Void
    let onEnd: (_ start: CGPoint, _ current: CGPoint) -> Void
    let onCancel: () -> Void

    final class Coordinator {
        var start: CGPoint?
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.35
        recognizer.allowableMovement = 10
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let location = context.converter.location(in: coordinateSpace)
        switch recognizer.state {
        case .began:
            context.coordinator.start = location
            onChange(location, location)
        case .changed:
            if let start = context.coordinator.start {
                onChange(start, location)
            }
        case .ended:
            if let start = context.coordinator.start {
                onEnd(start, location)
            }
            context.coordinator.start = nil
        default:
            context.coordinator.start = nil
            onCancel()
        }
    }
}
