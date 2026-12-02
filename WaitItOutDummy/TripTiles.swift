import SwiftUI
import WaitItOutCore

// MARK: Colors for traffic levels

extension TrafficLevel {
    /// Green, yellow, or red. Never the only signal: every use also shows the level's symbol and word.
    /// Yellow is a darker amber in light mode, so its symbol is visible on the pale tile.
    var tint: Color {
        switch self {
        case .light: return Color(uiColor: .systemGreen)
        case .moderate:
            return Color(uiColor: UIColor { traits in
                traits.userInterfaceStyle == .dark ? .systemYellow : UIColor(red: 0.72, green: 0.48, blue: 0.0, alpha: 1)
            })
        case .heavy: return Color(uiColor: .systemRed)
        }
    }
}

extension Color {
    /// Unknown or no traffic data.
    static let noTraffic = Color.gray
}

// MARK: Tile chrome

/// A status badge in a tile's header: LIVE, FORECAST, FALLBACK, or OUT OF DATE.
struct TileBadge: Identifiable {
    let text: String
    let tint: Color
    let spoken: String

    var id: String { text }

    /// The estimate's own label, then OUT OF DATE when it is: out of date never replaces the label, because a
    /// forecast that is also old is both. No estimate, no badge.
    static func estimate(_ status: DepartureStatus?) -> [TileBadge] {
        guard let status else { return [] }
        let basis = status.departure.basis
        var badges = [TileBadge(text: basis.badge, tint: basis.badgeTint, spoken: basis.label)]
        if status.isOutOfDate { badges.append(.outOfDate) }
        return badges
    }

    /// The traffic around home: LIVE, or OUT OF DATE, never both.
    static func area(_ status: AreaTrafficStatus?) -> [TileBadge] {
        guard let status else { return [] }
        return [status.isOutOfDate ? .outOfDate : TileBadge(text: "LIVE", tint: .green, spoken: "Current conditions")]
    }

    private static let outOfDate = TileBadge(text: "OUT OF DATE", tint: .secondary, spoken: "Out of date")
}

/// What a tile's info button says and does.
struct TileInfo {
    /// "Best time to leave": the button reads "About Best time to leave".
    let name: String
    let action: () -> Void
}

/// The round "i" that opens an info sheet. At least 44 points square, labeled for VoiceOver.
struct InfoButton: View {
    let name: String
    var isFilled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "info.circle")
                .font(.title3)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
                .background {
                    if isFilled { Circle().fill(.regularMaterial) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About \(name)")
        .accessibilityHint("Shows what this means, where it comes from, and when it was updated")
    }
}

/// One tile of the Trip screen: a title with its info button, optional SAMPLE and status badges and a spinner,
/// and a body. A traffic level tints the tile and outlines it; the level's symbol and word are always in the
/// body. The tile carries only its main values; everything else lives in the info sheet the button opens.
/// `spokenLabel` makes the title, badges, and body one VoiceOver element; the info button stays its own.
struct TripTile<Content: View>: View {
    let title: String
    var tint: Color?
    var showsSampleBadge = false
    var badges: [TileBadge] = []
    var isUpdating = false
    var spokenLabel: String?
    var info: TileInfo?
    @ViewBuilder let content: Content

    /// The button sits in the corner padding, so the title only keeps clear of what reaches past it.
    private static var buttonClearance: CGFloat { 30 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            content
        }
        .modifier(SpokenGroup(label: spokenLabel))
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.regularMaterial)
                if let tint {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(tint.opacity(0.14))
                }
            }
        }
        .overlay {
            if let tint {
                RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(tint.opacity(0.6), lineWidth: 1.5)
            }
        }
        .overlay(alignment: .topTrailing) {
            if let info {
                InfoButton(name: info.name, action: info.action)
            }
        }
    }

    /// The title on the first row, with room for the info button; the badges wrap onto the next row.
    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, info == nil ? 0 : Self.buttonClearance)
                .accessibilityAddTraits(.isHeader)
            if showsSampleBadge || !badges.isEmpty || isUpdating {
                FlowLayout(spacing: 6, lineSpacing: 4) {
                    if showsSampleBadge {
                        SampleBadge()
                    }
                    ForEach(badges) { badge in
                        Badge(text: badge.text, tint: badge.tint, spoken: badge.spoken)
                    }
                    if isUpdating {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Updating")
                    }
                }
            }
        }
    }
}

/// Makes a tile one VoiceOver element with a given label, or leaves it as it is.
private struct SpokenGroup: ViewModifier {
    let label: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let label {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
        } else {
            content
        }
    }
}

/// A tile with nothing to show: a dash and why.
struct DimmedValue: View {
    let reason: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("—")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(.secondary)
            Text(reason)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A large time that shrinks before it would ever be cut off.
struct BigTime: View {
    let text: String
    var isOutOfDate = false

    var body: some View {
        Text(text)
            .font(.largeTitle.weight(.bold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(isOutOfDate ? Color.secondary : Color.primary)
    }
}

/// A traffic level as its symbol and word, or the gray "No traffic data".
struct TrafficLevelLabel: View {
    let level: TrafficLevel?
    var text: String?
    var font: Font = .headline

    var body: some View {
        Label {
            Text(text ?? level?.title ?? TrafficLevel.noDataText)
                .font(font)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: level?.symbol ?? TrafficLevel.noDataSymbol)
                .foregroundStyle(level?.tint ?? Color.noTraffic)
        }
    }
}

/// Three segments filled up to the level, so position carries the level as well as color; the level's word
/// is always beside its symbol above it.
struct TrafficMeter: View {
    let level: TrafficLevel?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(TrafficLevel.allCases, id: \.self) { segment in
                Capsule()
                    .fill(fill(for: segment))
                    .frame(height: 10)
            }
        }
        .accessibilityHidden(true)
    }

    private func fill(for segment: TrafficLevel) -> Color {
        guard let level, segment <= level else { return Color.noTraffic.opacity(0.25) }
        return level.tint
    }
}

// MARK: The next trip as the tiles show it

/// The next trip and what TomTom says about it: the leave-home trip, or leaving now once the ideal
/// arrival has passed.
struct TripPlan {
    enum Mode {
        /// The leave-home time for the ideal arrival.
        case leaveHome
        /// The ideal arrival has passed; leaving now is compared with the start.
        case leaveNow
    }

    /// What every estimate tile shows.
    enum Content {
        case loading
        case estimate(DepartureStatus)
        /// A dimmed "—" tile; the reason is short and any issue is shown once above the tiles.
        case unavailable(String)
        case notNeeded(DepartureSkipReason)
    }

    let trip: Occurrence
    let destination: Place
    let mode: Mode
    let state: DepartureState

    @MainActor
    init?(model: WaitItOutModel) {
        guard let trip = model.nextTrip else { return nil }
        self.trip = trip
        destination = model.destination(for: trip)
        switch model.outboundStatus(for: trip) {
        case .plan(let state):
            mode = .leaveHome
            self.state = state
        case .arrivalPassed(let leaveNow):
            mode = .leaveNow
            state = leaveNow
        case .inProgress, .ended:
            // The next trip has not started, so neither happens; there is nothing to plan.
            return nil
        }
    }

    var content: Content {
        switch state {
        case .loading: return .loading
        case .estimate(let status): return .estimate(status)
        case .unavailable(let issue): return .unavailable(issue == .missingKey ? "Needs a TomTom key" : "Not available right now")
        case .notNeeded(let reason): return .notNeeded(reason)
        }
    }

    /// The TomTom API key is missing. Said once for the whole screen, never per tile.
    var needsSetup: Bool {
        if case .unavailable(.missingKey) = state { return true }
        return false
    }

    /// Why the estimate is missing or was not updated, when it is not the key (which is said once).
    var issue: CommuteIssue? {
        switch state {
        case .unavailable(let issue): return issue == .missingKey ? nil : issue
        case .estimate(let status): return status.issue == .missingKey ? nil : status.issue
        case .loading, .notNeeded: return nil
        }
    }

    /// True when the issue comes with an earlier estimate that is still shown.
    var issueKeepsEstimate: Bool {
        if case .estimate = state { return true }
        return false
    }
}

// MARK: NEXT TRIP

/// The next trip: title, when it starts and where, Details and Calendar. The reminder preview and "+N more
/// this week" are in the screen's info sheet.
@MainActor
struct NextTripTile: View {
    let model: WaitItOutModel
    let trip: Occurrence
    let destination: Place
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        TripTile(title: "NEXT TRIP", showsSampleBadge: trip.isSample) {
            Text(trip.title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(Fmt.relativeDay(trip.start, now: model.currentTime)) · starts \(Fmt.time(trip.start)) · \(destination.name)")
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) { buttons }
            } else {
                HStack(spacing: 10) { buttons }
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        Button("Details") { model.showDetails(trip) }
            .buttonStyle(.bordered)
            .controlSize(.large)
        Button("Calendar") {
            model.select(model.displayDate(of: trip))
            model.selectedTab = .calendar
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }
}

// MARK: BEST TIME TO LEAVE

/// The leave-home time (ideal arrival minus the validated drive), with a countdown, or "Leave now"
/// once the ideal arrival has passed. Where it came from and how old it is are in the info sheet.
@MainActor
struct BestTimeTile: View {
    let plan: TripPlan
    let now: Date
    let onInfo: () -> Void

    var body: some View {
        let status = estimateStatus
        TripTile(
            title: "BEST TIME TO LEAVE",
            badges: TileBadge.estimate(status),
            isUpdating: status?.isUpdating ?? false,
            spokenLabel: spokenLabel,
            info: TileInfo(name: "Best time to leave", action: onInfo)
        ) {
            switch plan.content {
            case .loading:
                LoadingRow(text: "Asking TomTom…")
            case .unavailable(let reason):
                DimmedValue(reason: reason)
            case .notNeeded(let reason):
                Label(reason.message, systemImage: "info.circle")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .estimate(let status):
                estimate(status)
            }
        }
    }

    private var estimateStatus: DepartureStatus? {
        if case .estimate(let status) = plan.content { return status }
        return nil
    }

    @ViewBuilder
    private func estimate(_ status: DepartureStatus) -> some View {
        let departure = status.departure
        switch plan.mode {
        case .leaveHome:
            let day = Fmt.relativeDay(departure.leaveAt, now: now)
            if day != "Today" {
                Text(day)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            BigTime(text: Fmt.time(departure.leaveAt), isOutOfDate: status.isOutOfDate)
            if let countdown = TripTileText.countdown(to: departure.leaveAt, now: now) {
                Text(countdown.text)
                    .font(.body.weight(.semibold))
            }
        case .leaveNow:
            Text("Leave now")
                .font(.title.weight(.bold))
                .foregroundStyle(status.isOutOfDate ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if plan.mode == .leaveHome, departure.leaveAt <= now, departure.arrival > now {
            Label("Leaving now may miss the \(Fmt.time(departure.arrival)) arrival target", systemImage: "exclamationmark.triangle.fill")
                .font(.body)
                .symbolRenderingMode(.multicolor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var spokenLabel: String {
        var parts = ["Best time to leave"]
        switch plan.content {
        case .loading:
            parts.append("asking TomTom")
        case .unavailable(let reason):
            parts.append("not available. \(reason)")
        case .notNeeded(let reason):
            parts.append(reason.message)
        case .estimate(let status):
            let departure = status.departure
            switch plan.mode {
            case .leaveHome:
                var time = Fmt.time(departure.leaveAt)
                let day = Fmt.relativeDay(departure.leaveAt, now: now)
                if day != "Today" { time += " \(day)" }
                parts.append(time)
                if let countdown = TripTileText.countdown(to: departure.leaveAt, now: now) {
                    parts.append(countdown.spoken)
                }
                if departure.leaveAt <= now, departure.arrival > now {
                    parts.append("leaving now may miss the \(Fmt.time(departure.arrival)) arrival target")
                }
            case .leaveNow:
                parts.append("leave now. The \(Fmt.time(plan.trip.idealArrival)) ideal arrival has passed; it starts at \(Fmt.time(plan.trip.start))")
            }
            parts.append(departure.basis.label.lowercased())
            if status.isOutOfDate { parts.append("out of date") }
            parts.append(Fmt.updated(departure.fetchedAt, now: now).lowercased())
            if status.isUpdating { parts.append("updating") }
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: ETA

/// When the trip arrives: the ideal arrival for a leave-home plan, or about when leaving now arrives.
@MainActor
struct ETATile: View {
    let plan: TripPlan
    let now: Date
    let onInfo: () -> Void

    var body: some View {
        let status = estimateStatus
        TripTile(
            title: "ETA",
            badges: TileBadge.estimate(status),
            isUpdating: status?.isUpdating ?? false,
            spokenLabel: spokenLabel,
            info: TileInfo(name: "ETA", action: onInfo)
        ) {
            switch plan.content {
            case .loading:
                LoadingRow(text: "Asking TomTom…")
            case .unavailable(let reason):
                DimmedValue(reason: reason)
            case .notNeeded:
                DimmedValue(reason: "No trip to plan")
            case .estimate(let status):
                estimate(status)
            }
        }
    }

    private var estimateStatus: DepartureStatus? {
        if case .estimate(let status) = plan.content { return status }
        return nil
    }

    @ViewBuilder
    private func estimate(_ status: DepartureStatus) -> some View {
        let departure = status.departure
        switch plan.mode {
        case .leaveHome:
            Text("Arrive")
                .font(.body)
                .foregroundStyle(.secondary)
            BigTime(text: Fmt.time(departure.arrival), isOutOfDate: status.isOutOfDate)
            Text(driveLine(departure))
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            if TripTileText.showsLeavingNow(leaveAt: departure.leaveAt, now: now) {
                Text("Leaving now: about \(Fmt.timeRoundedUp(TripTileText.leavingNowArrival(now: now, travelTime: departure.travelTime)))")
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .leaveNow:
            let arrival = leaveNowArrival(departure)
            Text("Arrive about")
                .font(.body)
                .foregroundStyle(.secondary)
            BigTime(text: Fmt.timeRoundedUp(arrival), isOutOfDate: status.isOutOfDate)
            Text(driveLine(departure))
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            let margin = TripTileText.margin(arrival: arrival, start: plan.trip.start)
            Label(margin.text, systemImage: margin.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle")
                .font(.body)
                .symbolRenderingMode(margin.isWarning ? .multicolor : .monochrome)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Leaving now arrives one drive after the clock, not after TomTom answered.
    private func leaveNowArrival(_ departure: Departure) -> Date {
        TripTileText.leavingNowArrival(now: now, travelTime: departure.travelTime)
    }

    private func driveLine(_ departure: Departure) -> String {
        "\(Fmt.drive(departure.travelTime)) drive · \(Fmt.distance(meters: departure.lengthInMeters))"
    }

    private var spokenLabel: String {
        var parts = ["ETA"]
        switch plan.content {
        case .loading:
            parts.append("asking TomTom")
        case .unavailable(let reason):
            parts.append("not available. \(reason)")
        case .notNeeded:
            parts.append("no trip to plan")
        case .estimate(let status):
            let departure = status.departure
            switch plan.mode {
            case .leaveHome:
                parts.append("arrive \(Fmt.time(departure.arrival))")
                parts.append("\(TripTileText.spokenDrive(departure.travelTime)) drive, \(TripTileText.spokenDistance(meters: departure.lengthInMeters))")
                if TripTileText.showsLeavingNow(leaveAt: departure.leaveAt, now: now) {
                    parts.append("leaving now: about \(Fmt.timeRoundedUp(TripTileText.leavingNowArrival(now: now, travelTime: departure.travelTime)))")
                }
            case .leaveNow:
                let arrival = leaveNowArrival(departure)
                parts.append("arrive about \(Fmt.timeRoundedUp(arrival))")
                parts.append("\(TripTileText.spokenDrive(departure.travelTime)) drive, \(TripTileText.spokenDistance(meters: departure.lengthInMeters))")
                parts.append(TripTileText.margin(arrival: arrival, start: plan.trip.start).text.lowercased())
            }
            parts.append(departure.basis.label.lowercased())
            if status.isOutOfDate { parts.append("out of date") }
            parts.append(Fmt.updated(departure.fetchedAt, now: now).lowercased())
            if status.isUpdating { parts.append("updating") }
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: ROUTE TRAFFIC

/// How slow the drive to the destination is compared with no traffic at all: green, yellow, red, or
/// gray when TomTom sent no comparison time. The delay in minutes, the rule, and whether it is live or the
/// usual traffic for a later trip are in the info sheet; the badge says which it is.
@MainActor
struct RouteTrafficTile: View {
    let plan: TripPlan
    let now: Date
    let onInfo: () -> Void

    var body: some View {
        let status = estimateStatus
        TripTile(
            title: "ROUTE TRAFFIC",
            tint: tint,
            badges: TileBadge.estimate(status),
            spokenLabel: spokenLabel,
            info: TileInfo(name: "Route traffic", action: onInfo)
        ) {
            switch plan.content {
            case .loading:
                LoadingRow(text: "Asking TomTom…")
            case .unavailable(let reason):
                DimmedValue(reason: reason)
            case .notNeeded:
                DimmedValue(reason: "No trip to plan")
            case .estimate:
                TrafficLevelLabel(level: level, font: .title3.weight(.bold))
                TrafficMeter(level: level)
            }
        }
    }

    private var estimateStatus: DepartureStatus? {
        if case .estimate(let status) = plan.content { return status }
        return nil
    }

    private var level: TrafficLevel? {
        estimateStatus?.departure.trafficLevel
    }

    private var tint: Color? {
        if case .estimate = plan.content { return level?.tint ?? Color.noTraffic }
        return nil
    }

    private var spokenLabel: String {
        var parts = ["Route traffic"]
        switch plan.content {
        case .loading:
            parts.append("asking TomTom")
        case .unavailable(let reason):
            parts.append("not available. \(reason)")
        case .notNeeded:
            parts.append("no trip to plan")
        case .estimate(let status):
            let departure = status.departure
            parts.append(level?.spoken ?? TrafficLevel.noDataText)
            if let traffic = departure.routeTraffic {
                parts.append(traffic.delayText.lowercased())
            } else {
                parts.append(TrafficInfoText.routeNoComparison.lowercased())
            }
            parts.append(departure.basis.routeTrafficCaption.lowercased())
            parts.append(departure.basis.label.lowercased())
            if status.isOutOfDate { parts.append("out of date") }
        }
        return parts.joined(separator: ", ")
    }
}
