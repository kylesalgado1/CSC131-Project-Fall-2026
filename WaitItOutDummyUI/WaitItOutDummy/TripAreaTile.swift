import SwiftUI
import TomTomKit
import WaitItOutCore

// MARK: TRAFFIC WITHIN THE CHOSEN RADIUS

/// Conditions around home right now, from TomTom's incident list: the radius slider, the headline level
/// with what it is based on, and three rows (the nearest named cities, or directions from home where no
/// city was found). Never a forecast for the trip. The worst incidents, the legend, the rules, and how old
/// the answer is are in the info sheet. The wording, levels, and spoken text come from the package; this
/// view only lays them out.
@MainActor
struct AreaTrafficTile: View {
    let model: WaitItOutModel
    /// The next trip's destination, for the "your route" mark; nil without a trip.
    let destination: Place?
    let onInfo: () -> Void

    var body: some View {
        let state = model.areaTrafficState
        let radius = model.trafficRadius
        let status = state.status
        TripTile(
            title: "TRAFFIC WITHIN \(radius.title.uppercased()) OF HOME",
            tint: status?.summary.level.tint,
            badges: TileBadge.area(status),
            isUpdating: status?.isUpdating ?? false,
            info: TileInfo(name: "Traffic radius", action: onInfo)
        ) {
            RadiusSlider(
                applied: radius,
                tint: status?.summary.level.tint,
                onCommit: { model.setTrafficRadius($0) }
            )
            switch state {
            case .needsKey:
                DimmedValue(reason: "Needs a TomTom key")
                CityRowsPlaceholder(style: .noData)
            case .loading:
                LoadingRow(text: "Checking traffic around home…")
                CityRowsPlaceholder(style: .finding)
            case .unavailable(let issue):
                TrafficIssueView(issue: issue, onRetry: refresh, onOpenSettings: openSettings, buttonSize: .large)
                CityRowsPlaceholder(style: .noData)
            case .ready(let status):
                ready(status)
            }
        }
    }

    private func refresh() {
        // Forced: a plain call does nothing for a rejected request or inside the retry minute, and
        // it is the only call that asks for city names again after they failed.
        model.refreshAreaTraffic(force: true)
    }

    private func openSettings() {
        model.selectedTab = .settings
    }

    // MARK: Ready

    @ViewBuilder
    private func ready(_ status: AreaTrafficStatus) -> some View {
        headline(status)
        cities(status)
        if let issue = status.issue {
            TrafficIssueView(issue: issue, hasAnswer: true, onRetry: refresh, onOpenSettings: openSettings, buttonSize: .large)
        }
    }

    private func headline(_ status: AreaTrafficStatus) -> some View {
        let summary = status.summary
        return VStack(alignment: .leading, spacing: 6) {
            TrafficLevelLabel(level: summary.level, text: summary.level.areaTitle, font: .title2.weight(.bold))
            Text(summary.basisText)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            if summary.hasClosure {
                Label("Closure reported", systemImage: "nosign")
                    .font(.body.weight(.semibold))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(headlineSpoken(status))
    }

    private func headlineSpoken(_ status: AreaTrafficStatus) -> String {
        var text = status.summary.spoken
        if status.isOutOfDate { text += " Out of date." }
        text += " \(Fmt.updated(status.fetchedAt, now: model.currentTime))."
        if status.isUpdating { text += " Updating." }
        return text
    }

    // MARK: The three rows

    /// The rows for the current home and radius: skeletons while the names are being found, then the
    /// three rows with a note when some or all of the names are missing.
    @ViewBuilder
    private func cities(_ status: AreaTrafficStatus) -> some View {
        let cities = model.nearbyCityTraffic(destination: destination?.coordinate)
        if let cities, cities.discovery != .discovering {
            CityRowsList(rows: cities.rows, isOutOfDate: status.isOutOfDate)
            if let note = cities.note {
                cityNote(note, discovery: cities.discovery)
            }
        } else {
            LoadingRow(text: "Finding nearby cities…")
            CityRowsPlaceholder(style: .finding)
        }
    }

    /// Why a row has no city name, and the one thing that helps when something can be done.
    @ViewBuilder
    private func cityNote(_ note: String, discovery: CityDiscoveryStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(note, systemImage: "info.circle")
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if case .unavailable(let issue) = discovery {
                switch issue.recovery {
                case .retry:
                    Button("Try Again", action: refresh)
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                case .openSettings:
                    Button("Open Settings", action: openSettings)
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                case .checkPlaces:
                    EmptyView()
                }
            }
        }
    }
}

// MARK: Radius slider

/// The traffic radius, 5 to 50 miles in steps of 5. While the thumb is dragged only the label follows it; the radius is applied, and TomTom asked, once, when the drag ends. VoiceOver
/// adjusts it in 5 mile steps; an adjustment has no drag to end, so the radius is applied once the
/// adjustments have stopped for `settleDelay`, and swiping through several radii asks for only the last.
/// The track is at least 44 points tall.
@MainActor
struct RadiusSlider: View {
    /// How long VoiceOver adjustments must stop before the radius under the thumb is applied.
    static let settleDelay: Duration = .seconds(1)

    /// The radius the tile is showing data for.
    let applied: TrafficRadius
    let tint: Color?
    let onCommit: (TrafficRadius) -> Void

    @State private var position: Double
    @State private var isDragging = false
    /// The wait before a VoiceOver adjustment is applied; each new adjustment replaces it.
    @State private var settling: Task<Void, Never>?

    init(applied: TrafficRadius, tint: Color?, onCommit: @escaping (TrafficRadius) -> Void) {
        self.applied = applied
        self.tint = tint
        self.onCommit = onCommit
        _position = State(initialValue: applied.sliderValue)
    }

    /// The radius under the thumb: the applied one except while dragging.
    private var shown: TrafficRadius { TrafficRadius(sliderValue: position) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Radius: \(shown.title)")
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            Slider(value: $position, in: TrafficRadius.sliderRange, step: TrafficRadius.sliderStep) { editing in
                isDragging = editing
                settling?.cancel()
                if !editing { commit() }
            }
            .tint(tint ?? .accentColor)
            .frame(minHeight: 44)
            .accessibilityLabel("Traffic radius")
            .accessibilityValue(shown.spokenTitle)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(by: TrafficRadius.sliderStep)
                case .decrement: move(by: -TrafficRadius.sliderStep)
                @unknown default: break
                }
            }
        }
        .onChange(of: applied) { _, radius in
            if !isDragging { position = radius.sliderValue }
        }
        .onDisappear { settling?.cancel() }
    }

    /// Applies the radius under the thumb, when it is not the one already applied.
    private func commit() {
        let radius = shown
        position = radius.sliderValue
        if radius != applied { onCommit(radius) }
    }

    /// One VoiceOver step: the thumb and the spoken value move now, the radius is applied after the
    /// adjustments stop, so a run of swipes sends one set of requests rather than one per step.
    private func move(by delta: Double) {
        position = TrafficRadius(sliderValue: position + delta).sliderValue
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled else { return }
            commit()
        }
    }
}

// MARK: City rows

/// The three rows, one column, full width. Each is colored by its level, with the level's symbol and word.
struct CityRowsList: View {
    let rows: [CityRow]
    let isOutOfDate: Bool

    var body: some View {
        VStack(spacing: 8) {
            ForEach(rows) { row in
                CityRowView(row: row, isOutOfDate: isOutOfDate)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Traffic near nearby cities")
    }
}

/// One city (or, where no city was found, one direction from home): name, distance, level, and the closure
/// and your-route marks. The worst nearby incident is in the info sheet and the spoken label. The row grows
/// with the text size.
struct CityRowView: View {
    let row: CityRow
    let isOutOfDate: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var minimumHeight = 76.0

    var body: some View {
        let tint = row.level.tint
        VStack(alignment: .leading, spacing: 6) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    names
                    LevelChip(level: row.level)
                }
            } else {
                HStack(alignment: .top, spacing: 8) {
                    names
                    Spacer(minLength: 0)
                    LevelChip(level: row.level)
                }
            }
            marks
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
        .background(tint.opacity(0.2), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(row.isOnYourRoute ? 1 : 0.45), lineWidth: row.isOnYourRoute ? 3 : 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isOutOfDate ? row.spoken + " Out of date." : row.spoken)
    }

    /// A city is the larger line; a direction row, which has no name, is plainer.
    private var names: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.label)
                .font(row.kind == .city ? .title3.weight(.bold) : .headline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text(row.detail)
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var marks: some View {
        if row.isOnYourRoute || row.hasClosure {
            FlowLayout(spacing: 6, lineSpacing: 4) {
                if row.isOnYourRoute {
                    MarkLabel(text: "Your route", symbol: "car.fill")
                }
                if row.hasClosure {
                    MarkLabel(text: "Closure reported", symbol: "nosign")
                }
            }
        }
    }
}

/// The level's symbol and word on a filled capsule, so color is never the only signal.
struct LevelChip: View {
    let level: TrafficLevel

    var body: some View {
        Label {
            Text(level.short)
                .font(.body.weight(.bold))
                .foregroundStyle(.primary)
        } icon: {
            Image(systemName: level.symbol)
                .foregroundStyle(level.tint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(level.tint.opacity(0.3), in: Capsule())
        .fixedSize()
    }
}

/// A small mark on a row: "Your route" or "Closure reported".
struct MarkLabel: View {
    let text: String
    let symbol: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.secondary.opacity(0.18), in: Capsule())
    }
}

/// Three rows with nothing in them yet: gray bars while the city names are being found, or dashes when
/// there is no traffic answer. One spoken line for the three.
struct CityRowsPlaceholder: View {
    enum Style {
        case finding
        case noData
    }

    let style: Style
    @ScaledMetric(relativeTo: .body) private var minimumHeight = 76.0

    var body: some View {
        VStack(spacing: 8) {
            ForEach(0..<NearbyCitySelector.maximumRows, id: \.self) { _ in
                row
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(style == .finding ? "Finding nearby cities" : "Nearby cities: no traffic data")
    }

    @ViewBuilder
    private var row: some View {
        Group {
            switch style {
            case .finding:
                VStack(alignment: .leading, spacing: 8) {
                    Capsule().fill(Color.secondary.opacity(0.25)).frame(width: 150, height: 16)
                    Capsule().fill(Color.secondary.opacity(0.18)).frame(width: 100, height: 12)
                }
            case .noData:
                VStack(alignment: .leading, spacing: 2) {
                    Text("—")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.secondary)
                    Label(TrafficLevel.noDataText, systemImage: TrafficLevel.noDataSymbol)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
        .background(Color.noTraffic.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.noTraffic.opacity(0.35), lineWidth: 1)
        }
    }
}

/// Lays its children out left to right and starts a new line when the next one would not fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let placed = arrange(width: proposal.width, subviews: subviews)
        return placed.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let placed = arrange(width: bounds.width, subviews: subviews)
        for (index, frame) in placed.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    private func arrange(width: CGFloat?, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let limit = width ?? .infinity
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(ProposedViewSize(width: limit.isFinite ? limit : nil, height: nil))
            if limit.isFinite { size.width = min(size.width, limit) }
            if x > 0, x + size.width > limit {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return (CGSize(width: widest, height: y + lineHeight), frames)
    }
}
