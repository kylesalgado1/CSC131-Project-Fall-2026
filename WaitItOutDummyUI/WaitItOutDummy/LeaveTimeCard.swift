import SwiftUI
import WaitItOutCore

// MARK: Leave time

/// The details' "Leave time" section, as its rows: the route evaluated, the recommended window,
/// the drive, and leaving now against waiting; beneath them, expandable, every compared time and
/// the person's preferences. After the activity ends, recording the drive home.
@MainActor
struct LeaveTimeRows: View {
    let model: WaitItOutModel
    let occurrence: Occurrence
    var onOpenSettings: (() -> Void)?
    @State private var showsComparison = false
    @State private var showsPreferences = false

    private struct LabeledOption: Identifiable {
        let option: ReturnOption
        let label: String
        var id: ReturnTiming { option.id }
    }

    var body: some View {
        let plan = model.returnPlan(for: occurrence)
        let now = model.currentTime
        let labels = plan.labelsByTiming(now: now)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 4) {
                RouteLine(from: plan.from.name, to: plan.to.name, meters: plan.lengthInMeters)
                Spacer(minLength: 0)
                InfoNote("About the leave time", notes(plan, labels: labels, now: now))
            }
            summary(plan, labels: labels, now: now)
        }
        .padding(.vertical, 4)
        if plan.skipReason == nil {
            if showsList(plan) {
                DisclosureGroup(isExpanded: $showsComparison) {
                    ForEach(labeled(plan, now: now)) { item in
                        let isRecommended = item.option.id == plan.recommended?.id
                        ReturnOptionRow(
                            option: item.option,
                            label: item.label,
                            now: now,
                            isRecommended: isRecommended,
                            isAtEnd: item.option.timing.instant == plan.activityEnd,
                            isBeforeStart: item.option.leaveAt(now: now) < plan.activityStart,
                            exceedsWaitLimit: plan.exceedsWaitLimit(item.option, now: now),
                            baselineTravel: plan.advice?.baseline?.travelTime,
                            showsIssue: plan.sharedIssue == nil
                        )
                        .listRowBackground(isRecommended ? Color.accentColor.opacity(0.12) : nil)
                    }
                    DriveHistoryLine(summary: model.driveHistory(forDetailsOf: occurrence), timeText: "around \(Fmt.time(plan.activityEnd))")
                        .padding(.vertical, 2)
                } label: {
                    Text("Compare \(plan.options.count) departure \(plan.options.count == 1 ? "time" : "times")")
                        .font(.subheadline.weight(.medium))
                }
            }
            DisclosureGroup(isExpanded: $showsPreferences) {
                LeavePreferencesControls(model: model, occurrence: occurrence, plan: plan)
            } label: {
                Text("Your preferences")
                    .font(.subheadline.weight(.medium))
            }
            if plan.phase == .ended {
                RecordDriveRow(model: model, occurrence: occurrence)
            }
        }
    }

    /// Everything the card used to say in gray small text, behind its "i": what is compared, how
    /// firm the recommendation is, where the estimate came from, and the person's preferences.
    private func notes(_ plan: ReturnPlan, labels: [ReturnTiming: String], now: Date) -> [String] {
        var items = [statusLine(plan, now: now)]
        if case .advice(let advice) = plan.cardState {
            if let flexible = LeaveTimeText.flexibility(advice, labels: labels, now: now) {
                items.append(flexible)
            }
            items.append(LeaveTimeText.qualifier(advice))
            items.append(AdviceSource.summary(advice, now: now))
        }
        if plan.skipReason == nil {
            items.append("Your preferences: \(preferencesSummary(plan)).")
        }
        items.append("A changing traffic forecast for the drive home, compared around the end; when you leave is up to you. It updates while this screen is open and when you come back to the app. Wait It Out does not check traffic in the background, so look again before you go.")
        return items
    }

    private func labeled(_ plan: ReturnPlan, now: Date) -> [LabeledOption] {
        zip(plan.options, plan.leaveLabels(now: now)).map(LabeledOption.init)
    }

    /// The list is left out while TomTom is not set up: every row would only say so again.
    private func showsList(_ plan: ReturnPlan) -> Bool {
        !plan.options.isEmpty && !(plan.sharedIssue == .missingKey && plan.advice == nil)
    }

    @ViewBuilder
    private func summary(_ plan: ReturnPlan, labels: [ReturnTiming: String], now: Date) -> some View {
        switch plan.cardState {
        case .atHome:
            Label("This activity is at home, so there is no drive to plan.", systemImage: "house")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .advice(let advice):
            LeaveAdviceView(advice: advice, plan: plan, labels: labels, now: now, onRetry: retry, onOpenSettings: onOpenSettings)
        case .needsSetup:
            SetupNotice(onOpenSettings: onOpenSettings)
        case .loading:
            LoadingRow(text: "Asking TomTom about \(plan.options.count) departure \(plan.options.count == 1 ? "time" : "times")…")
        case .unavailable(let sharedIssue):
            VStack(alignment: .leading, spacing: 8) {
                if let issue = sharedIssue {
                    CommuteIssueView(issue: issue, onRetry: retry, onOpenSettings: onOpenSettings)
                } else {
                    Text(noAdviceText(plan, now: now))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if plan.canRetry {
                        Button("Try Again", action: retry)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                if let history = model.driveHistory(forDetailsOf: occurrence) {
                    HistoryFallback(summary: history, timeText: "around \(Fmt.time(plan.activityEnd))")
                }
            }
        }
    }

    private func noAdviceText(_ plan: ReturnPlan, now: Date) -> String {
        let estimated = plan.options.filter { $0.travelTime != nil }
        if !estimated.isEmpty && estimated.allSatisfy({ $0.requiresLeavingEarly }) && !plan.allowsLeavingEarly {
            return "Only times before the end have an estimate so far. Turn on Allow leaving early in Your preferences to have one suggested."
        }
        if !estimated.isEmpty && estimated.allSatisfy({ plan.exceedsWaitLimit($0, now: now) || $0.requiresLeavingEarly }) {
            return "The times with an estimate are all later than your \(Fmt.shortDuration(plan.waitLimit.interval)) wait limit. Change it in Your preferences to compare them."
        }
        if plan.options.contains(where: { $0.state == .loading }) {
            return "Waiting for TomTom's estimates for the times compared."
        }
        return "No time compared has an estimate."
    }

    private func statusLine(_ plan: ReturnPlan, now: Date) -> String {
        let end = Fmt.dayAndTime(plan.activityEnd, now: now)
        switch plan.phase {
        case .upcoming, .arrivalPassed:
            return "Ends \(end) · comparing \(Fmt.compactTimeRange(plan.schedule.compared))"
        case .inProgress:
            return "In progress until \(Fmt.time(plan.activityEnd)) · comparing \(Fmt.compactTimeRange(plan.schedule.compared))"
        case .ended:
            // Leaving now against waiting, never a dead end: the window moves forward on its own.
            return "Ended \(end) · comparing now through \(Fmt.optionTimes([plan.schedule.compared.upperBound], reference: now)[0])"
        }
    }

    private func preferencesSummary(_ plan: ReturnPlan) -> String {
        let before = plan.window.minutesBefore == 0 ? "from the end" : "\(Fmt.shortDuration(plan.window.before)) before"
        let wait = plan.waitLimit.minutes == 0 ? "no waiting" : "wait up to \(Fmt.shortDuration(plan.waitLimit.interval))"
        var parts = ["\(before) to \(Fmt.shortDuration(plan.window.after)) after", wait]
        if plan.allowsLeavingEarly {
            parts.append("leaving early allowed")
        }
        return parts.joined(separator: " · ")
    }

    private func retry() {
        model.retryReturnTrips(for: occurrence)
    }
}

/// The route the card evaluates: from the activity's place to home, with its length.
struct RouteLine: View {
    let from: String
    let to: String
    let meters: Int?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "car.fill")
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("\(from) → \(to)")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if let meters {
                Text(Fmt.distance(meters: meters))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Route from \(from) to \(to)\(meters.map { ", \(Fmt.distance(meters: $0))" } ?? "")")
    }
}

/// The one setup message: shown in the Leave time card only, never repeated in other cards.
struct SetupNotice: View {
    var onOpenSettings: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("TomTom is not set up", systemImage: "key")
                .font(.subheadline.weight(.semibold))
            Text("Add a TomTom API key in Settings to compare leave times with traffic.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let onOpenSettings {
                Button("Open Settings", action: onOpenSettings)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }
}

/// The recommendation: the window (or Leave now) and its drive, leaving now against waiting,
/// what waiting would change, where the estimate came from, and how current it is.
@MainActor
struct LeaveAdviceView: View {
    let advice: LeaveTimeAdvice
    let plan: ReturnPlan
    let labels: [ReturnTiming: String]
    let now: Date
    let onRetry: () -> Void
    var onOpenSettings: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let parts = LeaveTimeText.headlineParts(advice, labels: labels, now: now)
        VStack(alignment: .leading, spacing: 8) {
            if dynamicTypeSize.isAccessibilitySize {
                headline(parts)
                tags
            } else {
                HStack(alignment: .top, spacing: 8) {
                    headline(parts)
                    Spacer(minLength: 0)
                    tags
                }
            }
            if let drive = LeaveTimeText.driveLine(advice.recommended, now: now) {
                Text(drive)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
            }
            if advice.recommended.requiresLeavingEarly {
                Label(earlyText, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LeaveNowOrWait(advice: advice, labels: labels, now: now)
            Text(LeaveTimeText.tradeoff(advice, now: now, activityEnded: plan.phase == .ended))
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            freshness
        }
    }

    private func headline(_ parts: (caption: String, value: String)) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(parts.caption.uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(.tint)
                .fixedSize(horizontal: false, vertical: true)
            Text(parts.value)
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(advice.usesOutOfDateEstimates ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(LeaveTimeText.headline(advice, labels: labels, now: now) + (advice.usesOutOfDateEstimates ? ", out of date" : ""))
    }

    @ViewBuilder
    private var tags: some View {
        HStack(spacing: 6) {
            if isUpdating {
                ProgressView()
                    .controlSize(.mini)
                    .accessibilityLabel("Updating")
            }
            if let departure = advice.recommended.state.departure {
                EstimateTags(basis: departure.basis, isOutOfDate: isOutOfDate(advice.recommended))
            }
        }
    }

    /// A failure says why and what to do; old estimates kept without a failure are labeled
    /// fallback data with Try Again; a partial failure offers Try Again too.
    @ViewBuilder
    private var freshness: some View {
        if let issue = plan.sharedIssue {
            CommuteIssueView(issue: issue, hasEstimate: true, onRetry: onRetry, onOpenSettings: onOpenSettings)
                .padding(.top, 2)
        } else if advice.usesOutOfDateEstimates && !isUpdating {
            VStack(alignment: .leading, spacing: 6) {
                Label("Fallback: these are the last estimates, from \(Fmt.time(advice.updatedAt)), and may be out of date.", systemImage: "clock.arrow.circlepath")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again", action: onRetry)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        } else if plan.canRetry {
            VStack(alignment: .leading, spacing: 6) {
                Text("Some times could not be updated.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Try Again", action: onRetry)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    private var earlyText: String {
        if advice.recommended.leaveAt(now: now) < plan.activityStart {
            return "Requires leaving early: before it starts at \(Fmt.time(plan.activityStart))"
        }
        return "Requires leaving early, before it ends at \(Fmt.time(plan.activityEnd))"
    }

    private var isUpdating: Bool {
        plan.options.contains { option in
            if case .estimate(let status) = option.state { return status.isUpdating }
            return false
        }
    }

    private func isOutOfDate(_ option: ReturnOption) -> Bool {
        if case .estimate(let status) = option.state { return status.isOutOfDate }
        return false
    }
}

/// Which traffic the recommendation reflects, for which day, and when TomTom last answered, as
/// the text the "i" on the Leave time card shows.
enum AdviceSource {
    static func summary(_ advice: LeaveTimeAdvice, now: Date) -> String {
        var lines: [String] = []
        if let departure = advice.recommended.state.departure {
            lines.append(title(departure, now: now))
        }
        lines.append("©TomTom · \(Fmt.updated(advice.updatedAt, now: now))")
        return lines.joined(separator: "\n")
    }

    /// A forecast or fallback names the day it is for, so tomorrow's is never read as today's.
    static func title(_ departure: Departure, now: Date) -> String {
        departure.basis == .current ? departure.basis.label : "\(departure.basis.label) · \(Fmt.relativeDay(departure.leaveAt, now: now))"
    }
}

/// Leaving right away next to the alternative that matters: the time waiting (or leaving
/// early) would pick, or, when leaving right away is advised, the best wait within the limit.
struct LeaveNowOrWait: View {
    let advice: LeaveTimeAdvice
    let labels: [ReturnTiming: String]
    let now: Date
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private struct Row: Identifiable {
        let option: ReturnOption
        let title: String
        let detail: String?
        let isRecommended: Bool
        var id: ReturnTiming { option.id }
    }

    var body: some View {
        let rows = self.rows
        if rows.count > 1 {
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Divider()
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: row.isRecommended ? "star.fill" : "circle")
                            .font(.caption2)
                            .foregroundStyle(row.isRecommended ? Color.accentColor : Color.secondary.opacity(0.5))
                            .accessibilityHidden(true)
                        if dynamicTypeSize.isAccessibilitySize {
                            // Large text: one column, so no time or drive is ever cut off.
                            VStack(alignment: .leading, spacing: 2) {
                                labels(row)
                                figures(row, alignment: .leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            labels(row)
                            Spacer(minLength: 8)
                            figures(row, alignment: .trailing)
                                .fixedSize()
                        }
                    }
                    .padding(.vertical, 7)
                    .padding(.horizontal, 10)
                    .background(row.isRecommended ? Color.accentColor.opacity(0.10) : Color.clear)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(row.isRecommended ? .isSelected : [])
                }
            }
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    @ViewBuilder
    private func labels(_ row: Row) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(row.title)
                .font(.subheadline.weight(row.isRecommended ? .semibold : .regular))
                .fixedSize(horizontal: false, vertical: true)
            if let detail = row.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    @ViewBuilder
    private func figures(_ row: Row, alignment: HorizontalAlignment) -> some View {
        if let travel = row.option.travelTime, let arrival = row.option.arrivalHome(now: now) {
            VStack(alignment: alignment, spacing: 1) {
                Text(Fmt.drive(travel))
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                Text("home \(Fmt.timeRoundedUp(arrival))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }

    private var rows: [Row] {
        let options: [ReturnOption]
        switch advice.kind {
        case .wait: options = [advice.baseline, advice.recommended].compactMap { $0 }
        case .leaveEarly: options = [advice.recommended, advice.baseline].compactMap { $0 }
        case .leaveRightAway: options = [advice.recommended, advice.bestAlternative].compactMap { $0 }
        case .shortestAvailable: options = [advice.recommended]
        }
        return options.map { option in
            Row(option: option, title: title(option), detail: detail(option), isRecommended: option.id == advice.recommended.id)
        }
    }

    private func title(_ option: ReturnOption) -> String {
        guard let baseline = advice.baseline else { return labels[option.id] ?? "Leave" }
        if option.id == baseline.id {
            return option.timing == .now ? "Leave now" : "Leave when it ends"
        }
        let shift = option.leaveAt(now: now).timeIntervalSince(baseline.leaveAt(now: now))
        return shift >= 0 ? "Wait \(Fmt.shortDuration(shift))" : "Leave \(Fmt.shortDuration(-shift)) early"
    }

    private func detail(_ option: ReturnOption) -> String? {
        if option.timing == .now { return Fmt.time(now) }
        return labels[option.id]
    }
}

/// One compared time: when to leave, the drive and how it compares with leaving right away, and
/// when it gets home.
struct ReturnOptionRow: View {
    let option: ReturnOption
    let label: String
    let now: Date
    let isRecommended: Bool
    let isAtEnd: Bool
    /// Leaving then would skip the activity, not just leave it early.
    let isBeforeStart: Bool
    let exceedsWaitLimit: Bool
    let baselineTravel: TimeInterval?
    /// False while the card shows one issue for every time, so rows do not repeat it.
    let showsIssue: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The time on the first line; on the second, which traffic its drive reflects and anything
    /// to know about it, the same in every row.
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if isRecommended {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.tint)
                            .accessibilityLabel("Recommended")
                    }
                    Text(label)
                        .font(.subheadline.weight(isRecommended ? .semibold : .regular))
                        .monospacedDigit()
                }
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) { details }
                } else {
                    HStack(spacing: 6) { details }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var details: some View {
        if case .estimate(let status) = option.state {
            EstimateTags(basis: status.departure.basis, isOutOfDate: status.isOutOfDate)
        }
        if let tag {
            Text(tag.text)
                .font(.caption)
                .foregroundStyle(tag.color)
        }
    }

    private var tag: (text: String, color: Color)? {
        if isBeforeStart { return ("Requires leaving early, before it starts", .orange) }
        if option.requiresLeavingEarly { return ("Requires leaving early", .orange) }
        if exceedsWaitLimit { return ("Past your wait limit", .secondary) }
        if case .unavailable(let issue) = option.state, showsIssue { return (issue.title, .secondary) }
        if case .estimate(let status) = option.state, let issue = status.issue, showsIssue { return ("Not updated: \(issue.title.lowercasedFirst)", .secondary) }
        if isAtEnd { return ("When it ends", .secondary) }
        return nil
    }

    @ViewBuilder
    private var trailing: some View {
        switch option.state {
        case .loading:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Asking TomTom")
        case .estimate(let status):
            VStack(alignment: .trailing, spacing: 2) {
                Text(Fmt.drive(status.departure.travelTime))
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                if let arrival = option.arrivalHome(now: now) {
                    Text("home \(Fmt.timeRoundedUp(arrival))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if let difference {
                    Text(difference)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        case .unavailable:
            Text("No estimate")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .notNeeded:
            EmptyView()
        }
    }

    /// "8 min shorter" or "3 min longer" than leaving right away, in the minutes shown.
    private var difference: String? {
        guard let baselineTravel, let travel = option.travelTime else { return nil }
        let minutes = Fmt.driveMinutes(baselineTravel) - Fmt.driveMinutes(travel)
        if minutes > 0 { return "\(minutes) min shorter" }
        if minutes < 0 { return "\(-minutes) min longer" }
        return nil
    }
}

/// The comparison window, the wait limit, and leaving early. Changing them recalculates the
/// advice at once; the window also asks TomTom about any new times.
@MainActor
struct LeavePreferencesControls: View {
    let model: WaitItOutModel
    let occurrence: Occurrence
    let plan: ReturnPlan

    var body: some View {
        Picker("Compare from", selection: beforeBinding) {
            ForEach(ReturnWindow.beforeChoices, id: \.self) { minutes in
                Text(minutes == 0 ? "When it ends" : "\(Fmt.shortDuration(TimeInterval(minutes * 60))) before").tag(minutes)
            }
        }
        Picker("Compare until", selection: afterBinding) {
            ForEach(ReturnWindow.afterChoices, id: \.self) { minutes in
                Text("\(Fmt.shortDuration(TimeInterval(minutes * 60))) after").tag(minutes)
            }
        }
        Picker("Longest wait", selection: waitBinding) {
            ForEach(WaitLimit.choices, id: \.self) { minutes in
                Text(minutes == 0 ? "Don't wait" : Fmt.shortDuration(TimeInterval(minutes * 60))).tag(minutes)
            }
        }
        HStack(spacing: 4) {
            Toggle("Allow leaving early", isOn: earlyBinding)
            InfoNote("About these preferences", [
                "Allow leaving early: times before \(Fmt.time(plan.activityEnd)), and leaving now while it is on, can be suggested. Only for this occurrence.",
                "Waiting is suggested only when it may save at least 5 minutes of driving, and at least a minute for every 5 minutes you wait. Your choices stay as traffic changes; the window and wait limit apply to every activity."
            ])
        }
    }

    private var beforeBinding: Binding<Int> {
        Binding(
            get: { model.preferences.returnWindow.minutesBefore },
            set: { minutes in
                if let window = ReturnWindow(minutesBefore: minutes, minutesAfter: model.preferences.returnWindow.minutesAfter) {
                    model.setReturnWindow(window)
                }
            }
        )
    }

    private var afterBinding: Binding<Int> {
        Binding(
            get: { model.preferences.returnWindow.minutesAfter },
            set: { minutes in
                if let window = ReturnWindow(minutesBefore: model.preferences.returnWindow.minutesBefore, minutesAfter: minutes) {
                    model.setReturnWindow(window)
                }
            }
        )
    }

    private var waitBinding: Binding<Int> {
        Binding(
            get: { model.preferences.waitLimit.minutes },
            set: { minutes in
                if let limit = WaitLimit(minutes: minutes) {
                    model.setWaitLimit(limit)
                }
            }
        )
    }

    private var earlyBinding: Binding<Bool> {
        Binding(
            get: { model.allowsLeavingEarly(occurrence) },
            set: { model.setAllowsLeavingEarly($0, for: occurrence) }
        )
    }
}
