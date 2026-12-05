import SwiftUI
import WaitItOutCore

/// What an info button on the Trip screen explains: the whole screen, or one tile.
enum TripInfoTopic: String, Identifiable {
    case screen
    case bestTime
    case eta
    case routeTraffic
    case radius

    var id: String { rawValue }

    var title: String {
        switch self {
        case .screen: return "About this screen"
        case .bestTime: return "Best time to leave"
        case .eta: return "ETA"
        case .routeTraffic: return "Route traffic"
        case .radius: return "Traffic radius"
        }
    }
}

/// The sheet behind every info button of the Trip screen: what a tile shows, how it is worked out, where it
/// comes from, how old it is, and what its colors and labels mean. Everything the tiles no longer print
/// lives here. It reads the model on every render, so it follows a refresh that lands while it is open, and
/// where a tile has nothing yet (no trip, no key, loading) it explains the tile and shows no values.
@MainActor
struct TripInfoSheet: View {
    let model: WaitItOutModel
    let topic: TripInfoTopic
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let plan = TripPlan(model: model)
        let now = model.currentTime
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let outcome = AppDependencies.uiCheckOutcome {
                        simulatedNotice(outcome)
                    }
                    switch topic {
                    case .screen:
                        ScreenInfo(model: model, plan: plan, now: now)
                    case .bestTime:
                        BestTimeInfo(plan: plan, now: now)
                    case .eta:
                        ETAInfo(plan: plan, now: now)
                    case .routeTraffic:
                        RouteTrafficInfo(plan: plan, now: now)
                    case .radius:
                        AreaInfo(model: model, destination: plan?.destination)
                    }
                }
                .padding(16)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(topic.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// In a Debug build launched with stubbed TomTom answers, every number in the sheet is made up.
    private func simulatedNotice(_ outcome: String) -> some View {
        Label("UI check build: the TomTom answers behind this screen are stubbed (\(outcome)). The times, levels, incidents, and city names are made up, not real traffic.", systemImage: "testtube.2")
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.purple)
            .fixedSize(horizontal: false, vertical: true)
            .card()
    }
}

// MARK: Building blocks

/// A titled card of readable text.
struct InfoSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .card()
    }
}

/// A heading above the sections of one tile in the whole-screen sheet.
struct InfoGroupTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.weight(.bold))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A paragraph at body size.
struct InfoText: View {
    let text: String
    var isSecondary = false

    init(_ text: String, isSecondary: Bool = false) {
        self.text = text
        self.isSecondary = isSecondary
    }

    var body: some View {
        Text(text)
            .font(.body)
            .foregroundStyle(isSecondary ? Color.secondary : Color.primary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The colors and what each means, in words as well as symbols: color is never the only signal.
struct TrafficLegendRows: View {
    /// Adds "Your route" and "Closure reported", which only the traffic around home uses.
    var showsMarks = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(TrafficLevel.allCases, id: \.self) { level in
                Label {
                    InfoText("\(level.short) (\(level.colorName)): \(level.areaTitle)")
                } icon: {
                    Image(systemName: level.symbol).foregroundStyle(level.tint)
                }
            }
            Label {
                InfoText("No data (gray): \(TrafficLevel.noDataText)")
            } icon: {
                Image(systemName: TrafficLevel.noDataSymbol).foregroundStyle(Color.noTraffic)
            }
            if showsMarks {
                Label {
                    InfoText("Your route: the place nearest your next trip's destination, when it is within \(TrafficInfoText.cityReachMiles) mi of it")
                } icon: {
                    Image(systemName: "car.fill")
                }
                Label {
                    InfoText("Closure reported: a road closure or open-ended delay near it")
                } icon: {
                    Image(systemName: "nosign")
                }
            }
            InfoText(TrafficInfoText.colorKey, isSecondary: true)
        }
    }
}

private extension TrafficLevel {
    var colorName: String {
        switch self {
        case .light: return "green"
        case .moderate: return "yellow"
        case .heavy: return "red"
        }
    }
}

/// LIVE, FORECAST, and FALLBACK with what each means, the one this estimate has marked.
struct BasisLegend: View {
    let current: TrafficBasis?

    private static let bases: [TrafficBasis] = [.current, .forecast, .typical]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Self.bases, id: \.rawValue) { basis in
                VStack(alignment: .leading, spacing: 4) {
                    FlowLayout(spacing: 8, lineSpacing: 4) {
                        Badge(text: basis.badge, tint: basis.badgeTint, spoken: basis.label)
                        Text(basis.label)
                            .font(.body.weight(.semibold))
                        if basis == current {
                            Label("This estimate", systemImage: "checkmark")
                                .font(.body.weight(.semibold))
                        }
                    }
                    InfoText(basis.explanation, isSecondary: true)
                }
            }
        }
    }
}
