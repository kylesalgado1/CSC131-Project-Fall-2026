import SwiftUI
import WaitItOutCore

struct Badge: View {
    let text: String
    let tint: Color
    let spoken: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(tint)
            .background(tint.opacity(0.15), in: Capsule())
            .fixedSize()
            .accessibilityLabel(spoken)
    }
}

struct SampleBadge: View {
    var body: some View {
        Badge(text: "SAMPLE", tint: .orange, spoken: "Sample data")
    }
}

/// An error under a field.
struct IssueText: View {
    let message: String
    var isWarning = false

    init(_ message: String, isWarning: Bool = false) {
        self.message = message
        self.isWarning = isWarning
    }

    var body: some View {
        Label(message, systemImage: isWarning ? "exclamationmark.triangle" : "exclamationmark.circle")
            .font(.footnote)
            .foregroundStyle(isWarning ? Color.orange : Color.red)
    }
}

struct IssueList: View {
    let issues: [ActivityIssue]

    var body: some View {
        ForEach(issues, id: \.message) { issue in
            IssueText(issue.message, isWarning: issue.severity == .warning)
        }
    }
}

/// TomTom's credit line, shown wherever its routes, times, or search results appear.
struct TomTomCredit: View {
    var text = "Routes and travel times ©TomTom"

    var body: some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}

extension View {
    /// The rounded material card used on the Trip tab.
    func card() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// The calculated leave-home time for one trip, with where it came from and how current it
/// is. Read-only: the only controls are the recovery actions.
@MainActor
struct DepartureSummary: View {
    enum Style {
        /// Details and the editor: leave home, travel, and arrival, and the formula.
        case full
        /// The Map's card and the next occurrence: the time, one detail line, and the source.
        case compact
    }

    let state: DepartureState
    let now: Date
    var style: Style = .full
    let onRetry: () -> Void
    var onOpenSettings: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch state {
            case .loading:
                LoadingRow(text: "Asking TomTom for the travel time…")
            case .estimate(let status):
                estimate(status)
            case .unavailable(let issue):
                CommuteIssueView(issue: issue, onRetry: onRetry, onOpenSettings: onOpenSettings)
            case .notNeeded(let reason):
                Label(reason.message, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func estimate(_ status: DepartureStatus) -> some View {
        let departure = status.departure
        switch style {
        case .full:
            HStack(alignment: .top, spacing: 8) {
                TripFigures(
                    leaveTitle: "Leave home",
                    leave: Fmt.time(departure.leaveAt),
                    travel: departure.travelTime,
                    arriveTitle: "Arrive",
                    arrive: Fmt.time(departure.arrival),
                    isOutOfDate: status.isOutOfDate
                )
                if status.isUpdating {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Updating")
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    EstimateTags(basis: departure.basis, isOutOfDate: status.isOutOfDate)
                    Text(detailLine(departure))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    EstimateTags(basis: departure.basis, isOutOfDate: status.isOutOfDate)
                    Text(detailLine(departure))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        case .compact:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Leave by \(Fmt.time(departure.leaveAt))")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(status.isOutOfDate ? Color.secondary : Color.primary)
                    .accessibilityLabel("Leave home by \(Fmt.time(departure.leaveAt))\(status.isOutOfDate ? ", out of date" : "")")
                EstimateTags(basis: departure.basis, isOutOfDate: status.isOutOfDate)
                Spacer(minLength: 0)
                if status.isUpdating {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Updating")
                }
            }
        }
        if departure.leaveAt <= now && departure.arrival > now {
            Label("Leaving now may miss the \(Fmt.time(departure.arrival)) arrival target", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.orange)
        }
        if style == .compact {
            Text(detailLine(departure))
                .font(.footnote)
        }
        if style == .full {
            Text("Ideal arrival \(Fmt.time(departure.arrival)) minus \(Fmt.drive(departure.travelTime)) of driving. Nothing else is subtracted.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        EstimateSource(departure: departure, now: now, explains: style == .full)
        if let issue = status.issue {
            CommuteIssueView(issue: issue, hasEstimate: true, onRetry: onRetry, onOpenSettings: onOpenSettings)
                .padding(.top, 2)
        }
    }

    private func detailLine(_ departure: Departure) -> String {
        var parts: [String] = []
        if style == .compact {
            parts.append("\(Fmt.drive(departure.travelTime)) drive")
        }
        parts.append(Fmt.distance(meters: departure.lengthInMeters))
        if departure.trafficDelay >= 60 {
            parts.append("\(Fmt.shortDuration(departure.trafficDelay)) traffic delay")
        }
        if style == .compact {
            parts.append("arrive \(Fmt.time(departure.arrival))")
        }
        return parts.joined(separator: " · ")
    }
}

/// Leave, travel, and arrival side by side, the leave time largest. At accessibility text
/// sizes they become rows, so no time is ever cut off.
struct TripFigures: View {
    let leaveTitle: String
    let leave: String
    let travel: TimeInterval
    let arriveTitle: String
    let arrive: String
    var isOutOfDate = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    row(leaveTitle, leave, font: .title3.weight(.bold))
                    row("Travel", Fmt.drive(travel), font: .headline)
                    row(arriveTitle, arrive, font: .headline)
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    figure(leaveTitle, leave, font: .title3.weight(.bold))
                    figure("Travel", Fmt.drive(travel), font: .headline)
                    figure(arriveTitle, arrive, font: .headline)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(leaveTitle) \(leave), \(Fmt.drive(travel)) of driving, \(arriveTitle.lowercased()) \(arrive)\(isOutOfDate ? ", out of date" : "")")
    }

    private func figure(_ title: String, _ value: String, font: Font) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(font)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(isOutOfDate ? Color.secondary : Color.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, _ value: String, font: Font) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(font)
                .monospacedDigit()
                .foregroundStyle(isOutOfDate ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// LIVE, FORECAST, or TYPICAL, and OUT OF DATE when it is.
struct EstimateTags: View {
    let basis: TrafficBasis
    var isOutOfDate = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Side by side, or stacked at accessibility text sizes.
    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) { badges }
        } else {
            HStack(spacing: 6) { badges }
        }
    }

    @ViewBuilder
    private var badges: some View {
        Badge(text: basis.badge, tint: basis.badgeTint, spoken: basis.label)
        if isOutOfDate {
            Badge(text: "OUT OF DATE", tint: .secondary, spoken: "Out of date")
        }
    }
}

extension TrafficBasis {
    /// The badge color: green for live, indigo for a forecast, gray for a fallback. The word is always shown too.
    var badgeTint: Color {
        switch self {
        case .current: return .green
        case .forecast: return .indigo
        case .typical: return .secondary
        }
    }
}

/// Which traffic an estimate reflects, for which day, and when TomTom answered.
struct EstimateSource: View {
    let departure: Departure
    let now: Date
    var explains = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol)
                .font(.caption.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Text("©TomTom · \(Fmt.updated(departure.fetchedAt, now: now))")
                .font(.caption2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        if explains {
            Text(departure.basis.explanation)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// A forecast or typical estimate names the day it is for, so tomorrow's is never mistaken
    /// for today's.
    private var title: String {
        departure.basis == .current ? departure.basis.label : "\(departure.basis.label) · \(Fmt.relativeDay(departure.leaveAt, now: now))"
    }

    private var symbol: String {
        switch departure.basis {
        case .current: return "dot.radiowaves.left.and.right"
        case .forecast: return "chart.line.uptrend.xyaxis"
        case .typical: return "clock"
        }
    }
}

struct LoadingRow: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// Why TomTom has no estimate and what to do about it.
@MainActor
struct CommuteIssueView: View {
    let issue: CommuteIssue
    var hasEstimate = false
    let onRetry: () -> Void
    var onOpenSettings: (() -> Void)?
    var buttonSize: ControlSize = .small

    var body: some View {
        IssueRows(
            title: issue.title,
            message: issue.message,
            symbol: issue.symbol,
            recovery: issue.recovery,
            isSetupPrompt: issue == .missingKey,
            hasEstimate: hasEstimate,
            onRetry: onRetry,
            onOpenSettings: onOpenSettings,
            buttonSize: buttonSize
        )
    }
}

/// Why the traffic around home could not be checked and what to do about it. Wording and recovery
/// come from `TrafficIssue`; the rows are the same as for a trip.
@MainActor
struct TrafficIssueView: View {
    let issue: TrafficIssue
    var hasAnswer = false
    let onRetry: () -> Void
    var onOpenSettings: (() -> Void)?
    var buttonSize: ControlSize = .small

    var body: some View {
        IssueRows(
            title: issue.title,
            message: issue.message,
            symbol: issue.symbol,
            recovery: issue.recovery,
            isSetupPrompt: issue == .missingKey,
            hasEstimate: hasAnswer,
            onRetry: onRetry,
            onOpenSettings: onOpenSettings,
            buttonSize: buttonSize
        )
    }
}

/// A title with a symbol, the message, and the one recovery button that fits.
@MainActor
struct IssueRows: View {
    let title: String
    let message: String
    let symbol: String
    let recovery: CommuteRecovery
    /// The "not set up" prompt reads as a prompt, not as a warning.
    let isSetupPrompt: Bool
    let hasEstimate: Bool
    let onRetry: () -> Void
    var onOpenSettings: (() -> Void)?
    var buttonSize: ControlSize = .small

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(hasEstimate ? "Not updated: \(title.lowercasedFirst)" : title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSetupPrompt ? Color.primary : Color.orange)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            switch recovery {
            case .retry:
                Button("Try Again", action: onRetry)
                    .buttonStyle(.bordered)
                    .controlSize(buttonSize)
            case .openSettings:
                if let onOpenSettings {
                    Button("Open Settings", action: onOpenSettings)
                        .buttonStyle(.bordered)
                        .controlSize(buttonSize)
                }
            case .checkPlaces:
                EmptyView()
            }
        }
    }
}

extension String {
    var lowercasedFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}

/// The reminder preview. It never claims a notification is sent.
@MainActor
struct ReminderPreviewView: View {
    let model: WaitItOutModel
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.preferences.simulatesReminderFailure {
                Label("The reminder preview could not be updated (simulated failure).", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                if model.reminderRetries > 0 {
                    Text("Tried again \(model.reminderRetries) time\(model.reminderRetries == 1 ? "" : "s"). It keeps failing until the simulation is turned off.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Try Again") { model.retryReminderPreview() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else if let first = model.reminderPreviews.first {
                Label("\(Fmt.shortDay(first.leaveHome)) at \(Fmt.time(first.leaveHome))", systemImage: "bell.badge")
                    .font(.subheadline.weight(.semibold))
                Text("Time to leave for \(first.occurrence.title)")
                    .font(.subheadline)
                if !compact && model.reminderPreviews.count > 1 {
                    Text("\(model.reminderPreviews.count - 1) more in the next 7 days")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(model.upcomingTrips.isEmpty
                     ? "No reminder: nothing in the next 7 days."
                     : "No reminder yet: reminders need a current TomTom leave-home time that is still ahead.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text("Preview only - no system notification will be sent.")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }
}

struct WeekdayPicker: View {
    @Binding var selection: Set<Int>

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { day in
                let isOn = selection.contains(day)
                Button {
                    if isOn {
                        selection.remove(day)
                    } else {
                        selection.insert(day)
                    }
                } label: {
                    Text(Fmt.weekdayLetters[day - 1])
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                        .background(Circle().fill(isOn ? Color.accentColor : Color.secondary.opacity(0.15)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Fmt.weekdayName(day))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
    }
}

extension Occurrence {
    var tint: Color { isSample ? .orange : .accentColor }
}
