import SwiftUI
import WaitItOutCore

/// The home screen: tiles for the next trip (best time to leave, ETA, route traffic) and for the traffic
/// within the chosen radius (5 to 50 miles) of home. Everything else lives in Calendar and Settings. The
/// route map stays in the activity's details.
@MainActor
struct TripTab: View {
    let model: WaitItOutModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The info sheet showing, if any: one for the whole screen or one for a tile.
    @State private var infoTopic: TripInfoTopic?

    var body: some View {
        let plan = TripPlan(model: model)
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    header(plan)
                    if model.isLoaded {
                        notices(plan)
                        tripTiles(plan)
                        AreaTrafficTile(model: model, destination: plan?.destination, onInfo: { infoTopic = .radius })
                        // The one line of fine print kept on the screen: TomTom's credit for the times and traffic
                        // above. Everything else about them is in the info sheets.
                        TomTomCredit(text: "Routes, travel times and traffic ©TomTom")
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 4)
                    } else {
                        ProgressView("Loading")
                            .frame(maxWidth: .infinity)
                            .padding(.top, 40)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .uiCheckBanner()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $infoTopic) { topic in
                TripInfoSheet(model: model, topic: topic)
            }
            // TomTom's traffic answer has a small free monthly quota, so it is asked only while this tab
            // is on screen: on appearing, on choosing the tab again, and when home or the radius changes.
            // The minute tick never asks. A plain call does nothing while the answer is current.
            .onAppear { model.refreshAreaTraffic() }
            .onChange(of: model.selectedTab) { _, tab in
                if tab == .map { model.refreshAreaTraffic() }
            }
            .onChange(of: model.areaTrafficKey) {
                if model.selectedTab == .map { model.refreshAreaTraffic() }
            }
        }
    }

    // MARK: Header

    /// True when TomTom can be asked about anything: there is a key to ask with.
    private var canRefresh: Bool {
        model.isLoaded && model.areaTrafficState != .needsKey
    }

    private func header(_ plan: TripPlan?) -> some View {
        HStack(spacing: 8) {
            Text("Today · \(Fmt.shortDay(model.currentTime))")
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
            Spacer(minLength: 0)
            InfoButton(name: "this screen", isFilled: true) { infoTopic = .screen }
            Button {
                refresh(plan)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!canRefresh)
            .accessibilityLabel("Refresh trip and traffic")
            .accessibilityHint(canRefresh ? "Asks TomTom again" : "Needs a TomTom key")
        }
    }

    /// Asks again for everything the screen shows, whatever its age: the next trip and the area.
    private func refresh(_ plan: TripPlan?) {
        model.tick()
        if let plan {
            model.retryDeparture(for: plan.trip)
        }
        model.refreshAreaTraffic(force: true)
    }

    // MARK: Notices

    /// One setup message for a missing key, and at most one trip issue, above the tiles. A missing key
    /// is never repeated per tile.
    @ViewBuilder
    private func notices(_ plan: TripPlan?) -> some View {
        if model.areaTrafficState == .needsKey || plan?.needsSetup == true {
            TripNotice {
                CommuteIssueView(issue: .missingKey, onRetry: {}, onOpenSettings: { model.selectedTab = .settings }, buttonSize: .large)
            }
        }
        if let plan, let issue = plan.issue {
            TripNotice {
                CommuteIssueView(
                    issue: issue,
                    hasEstimate: plan.issueKeepsEstimate,
                    onRetry: { model.retryDeparture(for: plan.trip) },
                    onOpenSettings: { model.selectedTab = .settings },
                    buttonSize: .large
                )
            }
        }
    }

    // MARK: Trip tiles

    @ViewBuilder
    private func tripTiles(_ plan: TripPlan?) -> some View {
        if model.activities.isEmpty {
            emptySchedule
        } else if let plan {
            let now = model.currentTime
            NextTripTile(model: model, trip: plan.trip, destination: plan.destination)
            if usesOneColumn {
                bestTime(plan, now: now)
                eta(plan, now: now)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    bestTime(plan, now: now)
                    eta(plan, now: now)
                }
            }
            RouteTrafficTile(plan: plan, now: now, onInfo: { infoTopic = .routeTraffic })
        } else {
            nothingSoon
        }
    }

    private func bestTime(_ plan: TripPlan, now: Date) -> some View {
        BestTimeTile(plan: plan, now: now, onInfo: { infoTopic = .bestTime })
    }

    private func eta(_ plan: TripPlan, now: Date) -> some View {
        ETATile(plan: plan, now: now, onInfo: { infoTopic = .eta })
    }

    /// Larger text needs the full width for a time and for a tile title beside its info button.
    private var usesOneColumn: Bool {
        dynamicTypeSize >= .xLarge
    }

    private var emptySchedule: some View {
        TripTile(title: "NEXT TRIP") {
            Text("Plan your first trip")
                .font(.headline)
            Text("Add a class or plan with its ideal arrival time, and TomTom works out when you need to leave home.")
                .font(.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            actionButtons {
                Button {
                    model.beginNewActivity(on: model.today)
                } label: {
                    Label("Add Activity", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                Button("Load Sample") {
                    Task { await model.loadSamples() }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
    }

    private var nothingSoon: some View {
        TripTile(title: "NEXT TRIP") {
            Text("No trips in the next 7 days")
                .font(.headline)
            actionButtons {
                Button("Open Calendar") { model.selectedTab = .calendar }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                Button {
                    model.beginNewActivity(on: model.today)
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
    }

    /// Side by side, or stacked at accessibility text sizes.
    @ViewBuilder
    private func actionButtons<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) { buttons() }
        } else {
            HStack(spacing: 10) { buttons() }
        }
    }
}

/// A card for a message that belongs to the whole screen, such as TomTom not being set up.
struct TripNotice<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .card()
    }
}
