import SwiftUI
import WaitItOutCore

// MARK: Next occurrence

/// The series' next occurrence and its own forecast, in a section of its own: TomTom's
/// prediction for that date and time, and the person's recorded drives on similar days.
@MainActor
struct NextOccurrenceForecastView: View {
    let model: WaitItOutModel
    let current: Occurrence
    let forecast: NextOccurrenceForecast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let next = forecast.occurrence
        let plan = forecast.plan
        let now = model.currentTime
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 4) {
                Label(dateLine(next, now: now), systemImage: "calendar")
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                InfoNote("About the next occurrence", notes(forecast, now: now))
            }
            switch forecast.cardState {
            case .atHome:
                Text("It is at home, so there is no drive.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            case .advice(let advice):
                adviceView(advice, plan: plan, now: now)
            case .loading:
                LoadingRow(text: "Asking TomTom for that day's forecast…")
            case .awaitingSetup:
                // The setup message is in the Leave time card; it is not repeated here.
                Text("No traffic forecast yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            case .unavailable(let issue):
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label("Forecast unavailable: \(issue.title.lowercasedFirst)", systemImage: issue.symbol)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if issue.recovery == .retry {
                        Button("Try Again") { model.retryNextOccurrenceForecast(after: current) }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }
            case .noForecast:
                Text("No forecast for that day yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if plan.skipReason == nil {
                DriveHistoryLine(summary: forecast.history, timeText: "around \(Fmt.time(next.end))")
            }
            Button {
                model.showInDetails(next)
            } label: {
                Label("Show \(Fmt.shortDay(next.start))", systemImage: "arrow.right.circle")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func adviceView(_ advice: LeaveTimeAdvice, plan: ReturnPlan, now: Date) -> some View {
        let labels = plan.labelsByTiming(now: now)
        let parts = LeaveTimeText.headlineParts(advice, labels: labels, now: now)
        let headline = VStack(alignment: .leading, spacing: 1) {
            Text(parts.caption.replacingOccurrences(of: "Estimated best", with: "Estimated").uppercased())
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(parts.value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        if dynamicTypeSize.isAccessibilitySize {
            headline
            if let departure = advice.recommended.state.departure {
                EstimateTags(basis: departure.basis, isOutOfDate: advice.usesOutOfDateEstimates)
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                headline
                Spacer(minLength: 0)
                if let departure = advice.recommended.state.departure {
                    EstimateTags(basis: departure.basis, isOutOfDate: advice.usesOutOfDateEstimates)
                }
            }
        }
        if let line = LeaveTimeText.driveLine(advice.recommended, now: now) {
            Text(line)
                .font(.footnote)
                .monospacedDigit()
        }
    }

    /// What this section used to say in gray small text, behind its "i": what waiting would
    /// change, where the forecast came from, and how it is refined.
    private func notes(_ forecast: NextOccurrenceForecast, now: Date) -> [String] {
        var items: [String] = []
        if case .advice(let advice) = forecast.cardState {
            items.append(LeaveTimeText.tradeoff(advice, now: now, activityEnded: false))
            items.append(AdviceSource.summary(advice, now: now))
        }
        items.append("A forecast for that date from TomTom's usual traffic for that weekday and time, never today's live traffic. It is refined whenever the app is open: hourly, every 10 minutes in the last 2 hours, and with live traffic within the hour before.")
        return items
    }

    /// Always the real date; "Tomorrow" is added only when it is tomorrow.
    private func dateLine(_ next: Occurrence, now: Date) -> String {
        let day = Fmt.shortDay(next.start)
        let relative = Fmt.relativeDay(next.start, now: now)
        let prefix = relative == day ? "" : "\(relative), "
        return "\(prefix)\(day) · ends \(Fmt.time(next.end))"
    }
}
