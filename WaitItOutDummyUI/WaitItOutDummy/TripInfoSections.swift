import SwiftUI
import WaitItOutCore

// The sections of the Trip screen's info sheets, one view per tile. Each says what the tile shows, how it is
// worked out, where it comes from, and how old it is, with the live values only when there are any. The
// whole-screen sheet is these views one after the other.

// MARK: Whole screen

/// The screen's own notes, then every tile's sections, grouped by tile.
@MainActor
struct ScreenInfo: View {
    let model: WaitItOutModel
    let plan: TripPlan?
    let now: Date

    var body: some View {
        InfoSection(title: "This screen") {
            InfoText("The Trip screen shows when to leave for your next trip, when you arrive, how the traffic on your route looks, and how the traffic around home looks. Each tile shows only its main values; its info button explains the rest.")
            InfoText("The refresh button asks TomTom again for the next trip and for the traffic around home.")
        }
        InfoSection(title: "When TomTom is asked") {
            InfoText("The next trip's estimates are asked for again as they get old. The traffic around home is asked for only while this screen is showing: when it appears or is chosen again, when the app comes back to it, when home or the radius changes, and with the refresh button. Nothing is asked in the background.")
            InfoText("Without a TomTom key the tiles show a dash. Add a key in Settings.")
        }
        InfoGroupTitle(title: "Next trip")
        NextTripInfo(model: model, plan: plan)
        InfoGroupTitle(title: "Best time to leave")
        BestTimeInfo(plan: plan, now: now)
        InfoGroupTitle(title: "ETA")
        ETAInfo(plan: plan, now: now)
        InfoGroupTitle(title: "Route traffic")
        RouteTrafficInfo(plan: plan, now: now)
        InfoGroupTitle(title: "Traffic within \(model.trafficRadius.title) of home")
        AreaInfo(model: model, destination: plan?.destination)
    }
}

// MARK: Next trip

@MainActor
struct NextTripInfo: View {
    let model: WaitItOutModel
    let plan: TripPlan?

    var body: some View {
        InfoSection(title: "What this shows") {
            InfoText("The next activity that has not started, with when it starts and where. Details opens the activity; Calendar shows its day.")
            if let plan {
                InfoText("\(plan.trip.title): \(Fmt.relativeDay(plan.trip.start, now: model.currentTime)), starts \(Fmt.time(plan.trip.start)), \(plan.destination.name).")
            } else {
                InfoText(noTripText, isSecondary: true)
            }
            let more = model.upcomingTrips.count - 1
            if more > 0 {
                InfoText("+\(more) more this week")
            }
        }
        if model.preferences.leaveHomeRemindersEnabled, let reminder = model.reminderPreviews.first {
            InfoSection(title: "Reminder preview") {
                InfoText("Reminder preview: \(Fmt.time(reminder.leaveHome)). Preview only - no system notification will be sent.")
            }
        }
    }

    private var noTripText: String {
        model.activities.isEmpty
            ? "There is no activity yet. Add one with its ideal arrival time, or load the sample."
            : "No trips in the next 7 days."
    }
}

// MARK: Best time to leave

@MainActor
struct BestTimeInfo: View {
    let plan: TripPlan?
    let now: Date

    var body: some View {
        InfoSection(title: "What this shows") {
            InfoText("The time to leave home to arrive by your ideal arrival time, with a countdown to it. Once the ideal arrival has passed it says Leave now. It is a suggestion: when to leave is your choice.")
        }
        InfoSection(title: "Right now") {
            current
        }
        InfoSection(title: "How it is worked out") {
            InfoText("The leave-home time is the ideal arrival minus TomTom's drive time for this trip. Nothing else is subtracted: no parking, study time, or buffer. It is calculated when needed and never saved on the activity.")
        }
        EstimateSourceInfo(plan: plan, now: now)
    }

    @ViewBuilder
    private var current: some View {
        if let plan {
            switch plan.content {
            case .estimate(let status):
                estimate(status, plan: plan)
            default:
                TripStateText(plan: plan)
            }
        } else {
            InfoText("There is no upcoming trip to plan.", isSecondary: true)
        }
    }

    @ViewBuilder
    private func estimate(_ status: DepartureStatus, plan: TripPlan) -> some View {
        let departure = status.departure
        switch plan.mode {
        case .leaveHome:
            let day = Fmt.relativeDay(departure.leaveAt, now: now)
            let countdown = TripTileText.countdown(to: departure.leaveAt, now: now)
            InfoText("Leave home at \(Fmt.time(departure.leaveAt))" + (day == "Today" ? "" : ", \(day)") + (countdown.map { " (\($0.text))" } ?? "") + ".")
            if departure.leaveAt <= now, departure.arrival > now {
                Label("Leaving now may miss the \(Fmt.time(departure.arrival)) arrival target", systemImage: "exclamationmark.triangle.fill")
                    .font(.body)
                    .symbolRenderingMode(.multicolor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .leaveNow:
            InfoText("The \(Fmt.time(plan.trip.idealArrival)) ideal arrival has passed; it starts at \(Fmt.time(plan.trip.start)). Leaving now is compared with the start.")
        }
    }
}

// MARK: ETA

@MainActor
struct ETAInfo: View {
    let plan: TripPlan?
    let now: Date

    var body: some View {
        InfoSection(title: "What this shows") {
            InfoText("When the trip arrives, with the drive's length and distance from TomTom. For a leave-home plan it is the ideal arrival, if you leave at the best time. Once the ideal arrival has passed it is about when leaving now would arrive, and how that compares with the start.")
        }
        InfoSection(title: "Right now") {
            current
        }
        InfoSection(title: "How it is worked out") {
            InfoText("Arrival is the leave time plus TomTom's drive time. Leave times are cut to the minute and drives and arrivals round up, so leave plus drive equals arrival on screen, never earlier than TomTom says.")
            InfoText("The \"Leaving now\" line appears when the leave time is within \(Int(EstimateFreshness.soonWindow / 3_600)) hours or has passed. Leaving now arrives one drive after the clock, not after TomTom answered.")
        }
        EstimateSourceInfo(plan: plan, now: now)
    }

    @ViewBuilder
    private var current: some View {
        if let plan {
            switch plan.content {
            case .estimate(let status):
                estimate(status, plan: plan)
            default:
                TripStateText(plan: plan)
            }
        } else {
            InfoText("There is no upcoming trip to plan.", isSecondary: true)
        }
    }

    @ViewBuilder
    private func estimate(_ status: DepartureStatus, plan: TripPlan) -> some View {
        let departure = status.departure
        let drive = "\(Fmt.drive(departure.travelTime)) drive, \(Fmt.distance(meters: departure.lengthInMeters))"
        switch plan.mode {
        case .leaveHome:
            InfoText("Arrive \(Fmt.time(departure.arrival)). \(drive).")
            if TripTileText.showsLeavingNow(leaveAt: departure.leaveAt, now: now) {
                InfoText("Leaving now: about \(Fmt.timeRoundedUp(TripTileText.leavingNowArrival(now: now, travelTime: departure.travelTime))).")
            }
        case .leaveNow:
            let arrival = TripTileText.leavingNowArrival(now: now, travelTime: departure.travelTime)
            InfoText("Arrive about \(Fmt.timeRoundedUp(arrival)). \(drive).")
            InfoText("\(TripTileText.margin(arrival: arrival, start: plan.trip.start).text).")
        }
    }
}

// MARK: Route traffic

@MainActor
struct RouteTrafficInfo: View {
    let plan: TripPlan?
    let now: Date

    var body: some View {
        InfoSection(title: "What this shows") {
            InfoText("How much slower the drive to your next trip's destination is than with no traffic at all. For a later trip it is the usual traffic for that day and time, not live traffic.")
        }
        InfoSection(title: "Right now") {
            current
        }
        InfoSection(title: "Colors and the meter") {
            TrafficLegendRows()
            InfoText("The meter fills one, two, or three segments for light, moderate, or heavy.", isSecondary: true)
        }
        InfoSection(title: "How the level is decided") {
            InfoText(TrafficInfoText.routeRule)
            InfoText("Levels are this app's own rule on TomTom's drive times. \(AreaTrafficSummary.attribution)")
        }
        EstimateSourceInfo(plan: plan, now: now)
    }

    @ViewBuilder
    private var current: some View {
        if let plan {
            switch plan.content {
            case .estimate(let status):
                let departure = status.departure
                TrafficLevelLabel(level: departure.trafficLevel, font: .body.weight(.bold))
                if let traffic = departure.routeTraffic {
                    InfoText(traffic.delayText)
                } else {
                    InfoText(TrafficInfoText.routeNoComparison)
                }
                InfoText(departure.basis.routeTrafficCaption, isSecondary: true)
            default:
                TripStateText(plan: plan)
            }
        } else {
            InfoText("There is no upcoming trip to plan.", isSecondary: true)
        }
    }
}

// MARK: Shared by the three estimate tiles

/// What an estimate tile has instead of a value: asking, not available (and why), or nothing to plan.
@MainActor
struct TripStateText: View {
    let plan: TripPlan

    var body: some View {
        switch plan.content {
        case .loading:
            InfoText("Asking TomTom for this estimate…", isSecondary: true)
        case .unavailable(let reason):
            InfoText("\(reason).", isSecondary: true)
            if let issue = plan.issue {
                InfoText("\(issue.title). \(issue.message)", isSecondary: true)
            }
        case .notNeeded(let reason):
            InfoText(reason.message, isSecondary: true)
        case .estimate:
            EmptyView()
        }
    }
}

/// Where an estimate comes from, how old it is, and what LIVE, FORECAST, FALLBACK, and OUT OF DATE mean.
@MainActor
struct EstimateSourceInfo: View {
    let plan: TripPlan?
    let now: Date

    var body: some View {
        InfoSection(title: "Source and updates") {
            InfoText("Source: TomTom routing and travel times. \(AreaTrafficSummary.attribution)")
            if let status {
                let departure = status.departure
                InfoText("\(Fmt.updated(departure.fetchedAt, now: now)).")
                if departure.basis != .current {
                    InfoText("This estimate is for \(Fmt.relativeDay(departure.leaveAt, now: now)).")
                }
                if status.isUpdating {
                    InfoText("A newer estimate has been asked for.")
                }
                if status.isOutOfDate {
                    InfoText(TrafficInfoText.tripOutOfDate)
                }
                if let issue = status.issue {
                    InfoText("Not updated: \(issue.title). \(issue.message)")
                }
            }
            BasisLegend(current: status?.departure.basis)
            InfoText("Estimates are kept in memory only: never saved, and asked for again after the app is reopened.", isSecondary: true)
        }
    }

    private var status: DepartureStatus? {
        if case .estimate(let status)? = plan?.content { return status }
        return nil
    }
}

// MARK: Traffic within the radius

@MainActor
struct AreaInfo: View {
    let model: WaitItOutModel
    /// The next trip's destination, for the "your route" mark; nil without a trip.
    let destination: Place?

    var body: some View {
        let state = model.areaTrafficState
        let radius = model.trafficRadius
        InfoSection(title: "What this shows") {
            InfoText("How the traffic looks within \(radius.title) of \(model.preferences.home.name), from TomTom's list of reported incidents: a level for the whole radius and for the three nearest cities, or directions from home where no city was found.")
            InfoText(TrafficInfoText.notAForecast(homeName: model.preferences.home.name))
        }
        InfoSection(title: "The radius") {
            InfoText("The slider sets how far from home to look, from \(TrafficRadius.minimum.title) to \(TrafficRadius.maximum.title) in steps of \(TrafficRadius.stepMiles) mi. While you drag, only the \"Radius\" label changes and the tile keeps showing the applied radius, \(radius.title). The new radius is applied, and TomTom asked, when you let go.")
            if let note = model.trafficCostNote(for: radius) {
                InfoText(note)
            }
        }
        InfoSection(title: "Right now") {
            current(state)
        }
        if case .ready(let status) = state {
            cities(status)
        }
        InfoSection(title: "Colors and marks") {
            TrafficLegendRows(showsMarks: true)
        }
        InfoSection(title: "How the levels are decided") {
            InfoText(TrafficInfoText.areaRule)
            InfoText(TrafficInfoText.cityRule)
            InfoText(TrafficInfoText.referencePointNote)
        }
        InfoSection(title: "Source and updates") {
            sourceText(state)
            InfoText("The traffic is asked for only while this screen is showing: when it appears or is chosen again, when home or the radius changes, and with the refresh button.")
            InfoText(TrafficInfoText.refreshCost(near: model.preferences.home.coordinate))
            InfoText(TrafficInfoText.cityLookupCost)
            InfoText(TrafficInfoText.memoryOnly, isSecondary: true)
        }
    }

    // MARK: Right now

    @ViewBuilder
    private func current(_ state: AreaTrafficState) -> some View {
        switch state {
        case .needsKey:
            InfoText("Needs a TomTom key. Add one in Settings.", isSecondary: true)
        case .loading:
            InfoText("Checking traffic around home…", isSecondary: true)
        case .unavailable(let issue):
            InfoText("\(issue.title). \(issue.message)", isSecondary: true)
        case .ready(let status):
            let summary = status.summary
            TrafficLevelLabel(level: summary.level, text: summary.level.areaTitle, font: .body.weight(.bold))
            InfoText(summary.basisText)
            if summary.hasClosure {
                Label("Closure reported", systemImage: "nosign")
                    .font(.body.weight(.semibold))
            }
            if let worst = summary.headline {
                InfoText("Worst: \(worst.title)")
                    .fontWeight(.semibold)
                InfoText(Self.worstDetail(worst), isSecondary: true)
            }
            if let issue = status.issue {
                InfoText("Not updated: \(issue.title). \(issue.message)")
            }
        }
    }

    /// The worst incident's own line: what it is (unless that is its title), and how far from home.
    private static func worstDetail(_ worst: NearbyIncident) -> String {
        var parts: [String] = []
        if worst.detailText != worst.title { parts.append(worst.detailText) }
        parts.append(worst.distanceText)
        return parts.joined(separator: " · ")
    }

    // MARK: Cities

    @ViewBuilder
    private func cities(_ status: AreaTrafficStatus) -> some View {
        let cities = model.nearbyCityTraffic(destination: destination?.coordinate)
        InfoSection(title: "The three nearby places") {
            if let cities, cities.discovery != .discovering {
                ForEach(cities.rows) { row in
                    CityInfoRow(row: row, isOutOfDate: status.isOutOfDate)
                }
                if let note = cities.note {
                    Label(note, systemImage: "info.circle")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let destination, !cities.rows.isEmpty, !cities.rows.contains(where: \.isOnYourRoute) {
                    Label("\(destination.name) is not within \(TrafficInfoText.cityReachMiles) mi of these places, so none is marked as your route.", systemImage: "info.circle")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                InfoText("Finding nearby cities…", isSecondary: true)
            }
        }
    }

    // MARK: Source

    @ViewBuilder
    private func sourceText(_ state: AreaTrafficState) -> some View {
        InfoText("Source: TomTom Traffic incidents, and TomTom Search for the city names. \(AreaTrafficSummary.attribution)")
        if case .ready(let status) = state {
            InfoText("\(Fmt.updated(status.fetchedAt, now: model.currentTime)).")
            InfoText(TrafficInfoText.areaState(isOutOfDate: status.isOutOfDate))
            if status.isUpdating {
                InfoText("A newer answer has been asked for.")
            }
        }
        InfoText(TrafficInfoText.areaFreshness)
    }
}

/// One nearby place in the sheet: name, where it is, its level and marks, and its worst incident.
private struct CityInfoRow: View {
    let row: CityRow
    let isOutOfDate: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.label)
                .font(.body.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
            InfoText(row.detail, isSecondary: true)
            FlowLayout(spacing: 6, lineSpacing: 4) {
                LevelChip(level: row.level)
                if row.isOnYourRoute {
                    MarkLabel(text: "Your route", symbol: "car.fill")
                }
                if row.hasClosure {
                    MarkLabel(text: "Closure reported", symbol: "nosign")
                }
            }
            InfoText(row.headline == nil ? row.incidentText : "Worst: \(row.incidentText)")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isOutOfDate ? row.spoken + " Out of date." : row.spoken)
    }
}
