import SwiftUI

/// Public entry point of the feature package. The app host creates a `WaitItOutModel`
/// with its chosen dependencies and shows this view as the scene's root.
@MainActor
public struct WaitItOutRootView: View {
    private let model: WaitItOutModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The tab bar controller behind the `TabView`, for scrolling a reselected tab to its top.
    @State private var tabBarLink = TabBarLink()
    /// The root's width and bottom safe area, outside the keyboard, for the floating tab bar.
    @State private var barSpace = BarSpace(width: 0, safeAreaBottom: 0)

    public init(model: WaitItOutModel) {
        self.model = model
    }

    public var body: some View {
        @Bindable var model = model
        let layout = FloatingTabBarLayout(containerWidth: barSpace.width)
        let safeAreaBottom = barSpace.safeAreaBottom
        ZStack(alignment: .bottom) {
            // The TabView keeps each tab's state and navigation as before; only its own bar is
            // hidden, and the floating bar below shows and changes the same selection.
            TabView(selection: $model.selectedTab) {
                ForEach(PrototypeTab.displayOrder) { tab in
                    screen(for: tab)
                        // Every screen's content ends above the floating bar, as it ended above
                        // the system tab bar; the map still draws underneath.
                        .background {
                            TabBarSafeArea(
                                bottom: FloatingTabBarLayout.reservedHeight(safeAreaBottom: safeAreaBottom),
                                link: tabBarLink
                            )
                        }
                        .toolbar(.hidden, for: .tabBar)
                        .tabItem {
                            Label(tab.title, systemImage: tab.systemImage)
                        }
                        .tag(tab)
                }
            }

            FloatingTabBar(selection: $model.selectedTab, layout: layout) {
                // A tap on the selected tab scrolls it to the top, as the system tab bar did.
                tabBarLink.scrollSelectedTabToTop(animated: !reduceMotion)
            }
                .padding(.bottom, FloatingTabBarLayout.distanceFromBottomEdge(safeAreaBottom: safeAreaBottom))
                // Measured from the screen's bottom edge, and left where it is when the
                // keyboard opens: the keyboard covers it, as it covered the system tab bar.
                .ignoresSafeArea(edges: .bottom)
        }
        .background {
            Color.clear
                .onGeometryChange(for: BarSpace.self) { proxy in
                    BarSpace(width: proxy.size.width, safeAreaBottom: proxy.safeAreaInsets.bottom)
                } action: { space in
                    barSpace = space
                }
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        .preferredColorScheme(model.preferences.appearance.colorScheme)
        .task {
            // Launch and relaunch: stored settings, then the stored schedule; loading the
            // schedule recalculates leave-home times and reconciles reminders. A notification
            // response that arrives during launch joins this load instead of starting another.
            await model.loadStoredState()
        }
        // The traffic radar's one clock, while a trip is under way and the app is active. It is
        // here, above the tabs, so a trip started on the Map keeps running (and its voice
        // alerts, location and kept-awake screen stay in step) while another tab is shown.
        .task(id: RadarClock.Key(mode: model.radarPresentation?.mode, isActive: scenePhase == .active)) {
            await RadarClock.run(model: model, key: RadarClock.Key(mode: model.radarPresentation?.mode, isActive: scenePhase == .active))
        }
        .onChange(of: scenePhase) { _, phase in
            // Foregrounding re-plans leave-home times and checks the reminder adapter again.
            if phase == .active {
                model.appDidBecomeActive()
            }
            // Every change, in both directions; without a trip the model does nothing.
            model.radarAppActivityDidChange(isActive: phase == .active)
        }
    }

    private struct BarSpace: Equatable {
        var width: CGFloat
        var safeAreaBottom: CGFloat
    }

    @ViewBuilder
    private func screen(for tab: PrototypeTab) -> some View {
        switch tab {
        case .map:
            MapScreen(model: model)
        case .calendar:
            CalendarScreen(model: model)
        case .settings:
            SettingsScreen(model: model)
        }
    }
}

#Preview("Root - Map") {
    WaitItOutRootView(model: .preview())
}

#Preview("Root - Calendar, dark") {
    WaitItOutRootView(model: .preview(initialTab: .calendar, preferences: UserPreferences(appearance: .dark)))
}

#Preview("Root - Calendar with sample schedule") {
    WaitItOutRootView(model: .preview(initialTab: .calendar, activities: WaitItOutModel.previewSampleActivities()))
}
