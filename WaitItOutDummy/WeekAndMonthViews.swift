import SwiftUI
import WaitItOutCore

// MARK: Week

/// Sunday to Saturday in seven columns over a shared hour gutter. Tapping a day's header opens
/// it in the Day view; tapping a block opens its details.
@MainActor
struct WeekCalendarView: View {
    let model: WaitItOutModel

    private let gutter: CGFloat = 46
    private let hourHeight: CGFloat = 48

    var body: some View {
        let week = model.navigator.week(containing: model.selectedDate)
        let layouts = week.map { DayTimelineLayout(day: model.navigator.range(of: $0), hourHeight: hourHeight, minimumBlockHeight: 22) }
        let gutterLayout = DayTimelineLayout.sharedGutter(for: layouts)
            ?? DayTimelineLayout(day: model.navigator.range(of: model.selectedDate), hourHeight: hourHeight)
        let blocks = model.blocksByDay(week)
        VStack(spacing: 0) {
            weekHeader(week: week)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    ZStack(alignment: .topLeading) {
                        VStack(spacing: 0) {
                            ForEach(gutterLayout.hourMarks, id: \.index) { mark in
                                HourRow(label: Fmt.hour(mark.instant), gutter: gutter)
                                    .frame(height: hourHeight, alignment: .top)
                                    .id(mark.index)
                            }
                        }
                        HStack(spacing: 0) {
                            ForEach(Array(zip(week, layouts)), id: \.0) { day, layout in
                                WeekDayColumn(
                                    model: model,
                                    day: day,
                                    layout: layout,
                                    occurrences: blocks[day] ?? [],
                                    labelsOwnHours: layout.rowsDiffer(from: gutterLayout)
                                )
                            }
                        }
                        .padding(.leading, gutter)
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 30)
                }
                .onAppear { scroll(proxy, blocks: blocks, layout: gutterLayout) }
                .onChange(of: week) { scroll(proxy, blocks: blocks, layout: gutterLayout) }
            }
        }
    }

    private func weekHeader(week: [LocalDate]) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: gutter, height: 1)
            ForEach(week, id: \.self) { day in
                let isToday = day == model.today
                let isSelected = day == model.selectedDate
                Button {
                    model.select(day)
                    withAnimation(.snappy) { model.setCalendarMode(.day) }
                } label: {
                    VStack(spacing: 2) {
                        Text(Fmt.weekdayLetters[day.weekday(in: model.navigator.calendar) - 1])
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(Fmt.dayNumber(day))
                            .font(.subheadline.weight(isToday || isSelected ? .bold : .regular))
                            .foregroundStyle(isSelected ? Color.white : (isToday ? Color.accentColor : Color.primary))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(isSelected ? Color.accentColor : Color.clear))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Fmt.day(day))
                .accessibilityValue(isToday ? "Today" : "")
                .accessibilityHint("Opens this day")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, blocks: [LocalDate: [Occurrence]], layout: DayTimelineLayout) {
        let calendar = model.navigator.calendar
        let earliest = blocks.values.flatMap { $0 }.map { LocalTime($0.start, in: calendar).hour }.min()
        let target = max(0, min((earliest ?? 8) - 1, layout.hourCount - 1))
        DispatchQueue.main.async {
            proxy.scrollTo(target, anchor: .top)
        }
    }
}

@MainActor
private struct WeekDayColumn: View {
    let model: WaitItOutModel
    let day: LocalDate
    let layout: DayTimelineLayout
    let occurrences: [Occurrence]
    let labelsOwnHours: Bool

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let placed = OverlapLayout.columns(for: occurrences)
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(day == model.today ? Color.accentColor.opacity(0.06) : Color.clear)
                Rectangle()
                    .fill(Color(.separator))
                    .frame(width: 0.5)
                if labelsOwnHours {
                    ForEach(layout.hourMarks, id: \.index) { mark in
                        Text(Fmt.hour(mark.instant))
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                            .offset(x: 2, y: mark.offset + 1)
                    }
                }
                ForEach(placed) { item in
                    if let frame = layout.frame(for: item.occurrence.activityInterval) {
                        let columnWidth = (width - 2) / CGFloat(item.columnCount)
                        Button {
                            model.showDetails(item.occurrence)
                        } label: {
                            CompactBlock(occurrence: item.occurrence, height: frame.height)
                        }
                        .buttonStyle(.plain)
                        .frame(width: max(columnWidth - 1, 6), height: frame.height)
                        .offset(x: 1.5 + CGFloat(item.column) * columnWidth, y: frame.minY)
                    }
                }
                if layout.day.contains(model.currentTime) {
                    Rectangle()
                        .fill(Color.red)
                        .frame(height: 1.5)
                        .offset(y: layout.offset(for: model.currentTime))
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(height: layout.height)
        .frame(maxWidth: .infinity)
    }
}

/// A block narrow enough for a seventh of a phone screen.
private struct CompactBlock: View {
    let occurrence: Occurrence
    let height: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(occurrence.title)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(height >= 40 ? 3 : 1)
                .minimumScaleFactor(0.8)
            if height >= 52 {
                Text(Fmt.time(occurrence.start))
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(occurrence.tint.opacity(0.22)))
        .overlay(alignment: .leading) {
            Rectangle().fill(occurrence.tint).frame(width: 2)
        }
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(occurrence.title), \(Fmt.shortDay(occurrence.start)), \(Fmt.time(occurrence.start)) to \(Fmt.time(occurrence.end))")
        .accessibilityHint("Shows details")
    }
}

// MARK: Month

/// A month grid with a dot for each activity (up to three, then a count). Selecting a date
/// lists its activities underneath.
@MainActor
struct MonthCalendarView: View {
    let model: WaitItOutModel

    var body: some View {
        let weeks = model.navigator.monthWeeks(containing: model.selectedDate)
        let blocks = model.blocksByDay(weeks.flatMap { $0 })
        ScrollView {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { index in
                        Text(Fmt.weekdayLetters[index])
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.vertical, 6)
                ForEach(weeks, id: \.self) { week in
                    HStack(spacing: 0) {
                        ForEach(week, id: \.self) { day in
                            Button {
                                withAnimation(.snappy) { model.select(day) }
                            } label: {
                                MonthDayCell(
                                    day: day,
                                    occurrences: blocks[day] ?? [],
                                    isInMonth: model.navigator.isSameMonth(day, model.selectedDate),
                                    isSelected: day == model.selectedDate,
                                    isToday: day == model.today
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Divider()
                    .padding(.top, 6)
                DayAgenda(model: model, day: model.selectedDate, occurrences: blocks[model.selectedDate] ?? model.blocks(on: model.selectedDate))
            }
            .padding(.horizontal, 8)
        }
    }
}

private struct MonthDayCell: View {
    let day: LocalDate
    let occurrences: [Occurrence]
    let isInMonth: Bool
    let isSelected: Bool
    let isToday: Bool

    var body: some View {
        VStack(spacing: 3) {
            Text(Fmt.dayNumber(day))
                .font(.callout.weight(isToday || isSelected ? .bold : .regular))
                .foregroundStyle(numberColor)
                .frame(width: 32, height: 32)
                .background(Circle().fill(isSelected ? Color.accentColor : Color.clear))
                .overlay(Circle().strokeBorder(isToday && !isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5))
            HStack(spacing: 3) {
                ForEach(occurrences.prefix(3)) { occurrence in
                    Circle()
                        .fill(occurrence.tint)
                        .frame(width: 5, height: 5)
                }
                if occurrences.count > 3 {
                    Text("+\(occurrences.count - 3)")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 8)
        }
        .frame(maxWidth: .infinity, minHeight: 50)
        .opacity(isInMonth ? 1 : 0.4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Fmt.day(day))
        .accessibilityValue("\(isToday ? "Today, " : "")\(occurrences.count) \(occurrences.count == 1 ? "activity" : "activities")")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var numberColor: Color {
        if isSelected { return .white }
        if isToday { return .accentColor }
        return .primary
    }
}

/// The selected date's activities, as a list under the month grid.
@MainActor
struct DayAgenda: View {
    let model: WaitItOutModel
    let day: LocalDate
    let occurrences: [Occurrence]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(Fmt.day(day))
                    .font(.headline)
                if day == model.today {
                    Text("Today")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                Spacer()
                Button {
                    model.beginNewActivity(on: day)
                } label: {
                    Image(systemName: "plus.circle")
                        .font(.title3)
                }
                .accessibilityLabel("Add an activity on \(Fmt.day(day))")
            }
            .padding(.top, 10)
            if occurrences.isEmpty {
                Text(model.activities.isEmpty ? "No activities yet. Tap + to add one, or load the sample schedule in Settings." : "Nothing scheduled.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(occurrences) { occurrence in
                    Button {
                        model.showDetails(occurrence)
                    } label: {
                        AgendaRow(occurrence: occurrence, leaveBy: model.departureState(for: occurrence).departure?.leaveAt)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.bottom, 24)
    }
}

struct AgendaRow: View {
    let occurrence: Occurrence
    let leaveBy: Date?

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(occurrence.tint)
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(occurrence.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if occurrence.isRepeating {
                        Image(systemName: "repeat")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if occurrence.isSample {
                        SampleBadge()
                    }
                }
                Text("\(Fmt.time(occurrence.start)) – \(Fmt.time(occurrence.end)) · arrive \(Fmt.time(occurrence.idealArrival))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let leaveBy {
                    Label("Leave home by \(Fmt.time(leaveBy))", systemImage: "car")
                        .font(.caption)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows details")
    }
}
