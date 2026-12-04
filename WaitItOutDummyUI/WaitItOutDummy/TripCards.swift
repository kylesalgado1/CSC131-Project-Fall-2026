import SwiftUI
import WaitItOutCore

// MARK: Trip there (Map)

/// Leaving home now, once the ideal arrival has passed, set against the start.
@MainActor
struct LeaveNowOutbound: View {
    let state: DepartureState
    let start: Date
    let now: Date
    var compact = false
    let onRetry: () -> Void
    var onOpenSettings: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch state {
            case .loading:
                LoadingRow(text: "Asking TomTom about leaving now…")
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
        let travel = status.departure.travelTime
        // Leaving now arrives one drive after the clock, not after TomTom answered.
        let arrival = now.addingTimeInterval(travel)
        if compact {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Leave now")
                    .font(.title2.weight(.bold))
                EstimateTags(basis: status.departure.basis, isOutOfDate: status.isOutOfDate)
            }
            Text("\(Fmt.drive(travel)) drive · arrive about \(Fmt.timeRoundedUp(arrival))")
                .font(.footnote)
        } else {
            TripFigures(leaveTitle: "Leave home", leave: "Now", travel: travel, arriveTitle: "Arrive about", arrive: Fmt.timeRoundedUp(arrival), isOutOfDate: status.isOutOfDate)
            EstimateTags(basis: status.departure.basis, isOutOfDate: status.isOutOfDate)
        }
        margin(arrival)
        EstimateSource(departure: status.departure, now: now)
        if let issue = status.issue {
            CommuteIssueView(issue: issue, hasEstimate: true, onRetry: onRetry, onOpenSettings: onOpenSettings)
        }
    }

    @ViewBuilder
    private func margin(_ arrival: Date) -> some View {
        let minutes = Int((start.timeIntervalSince(arrival) / 60).rounded())
        if minutes > 0 {
            Label("About \(Fmt.duration(minutes: minutes)) before it starts", systemImage: "checkmark.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if minutes == 0 {
            Label("About when it starts", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.orange)
        } else {
            Label("About \(Fmt.duration(minutes: -minutes)) after it starts", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote)
                .foregroundStyle(.orange)
        }
    }
}

/// The trip there in one compact block, for the Map card: the leave-home estimate, or once the
/// ideal arrival has passed, leaving now against the start.
@MainActor
struct CompactOutbound: View {
    let model: WaitItOutModel
    let occurrence: Occurrence
    var onOpenSettings: (() -> Void)?

    var body: some View {
        switch model.outboundStatus(for: occurrence) {
        case .plan(let state):
            DepartureSummary(state: state, now: model.currentTime, style: .compact, onRetry: retry, onOpenSettings: onOpenSettings)
        case .arrivalPassed(let leaveNow):
            VStack(alignment: .leading, spacing: 6) {
                Label("The \(Fmt.time(occurrence.idealArrival)) ideal arrival has passed; it starts at \(Fmt.time(occurrence.start)).", systemImage: "clock.badge.exclamationmark")
                    .font(.footnote.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                LeaveNowOutbound(state: leaveNow, start: occurrence.start, now: model.currentTime, compact: true, onRetry: retry, onOpenSettings: onOpenSettings)
            }
        case .inProgress, .ended:
            // Shown only for trips that have not started.
            EmptyView()
        }
    }

    private func retry() {
        model.retryDeparture(for: occurrence)
    }
}

