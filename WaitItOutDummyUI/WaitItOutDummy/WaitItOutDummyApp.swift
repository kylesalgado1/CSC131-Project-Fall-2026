import SwiftUI
import TomTomKit
import WaitItOutCore

// The WAIT IT OUT UX prototype. Activities, settings, and drives the person records are saved
// on the device; leave times, routes, destination search, and the traffic around home come only
// from TomTom and need an API key (Settings).
@main
struct WaitItOutDummyApp: App {
    @State private var model = AppDependencies.makeModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .environment(\.timeZone, Fmt.displayZone)
        }
    }
}

/// Composes the real services. Views receive only the model.
enum AppDependencies {
    @MainActor
    static func makeModel() -> WaitItOutModel {
        let environment = ProcessInfo.processInfo.environment
        let folder = FileScheduleStore.applicationSupportFolder(environment: environment)
            ?? FileManager.default.temporaryDirectory.appendingPathComponent(FileScheduleStore.defaultFolderName, isDirectory: true)
        // An ephemeral session keeps request URLs, which carry the key, out of the disk cache.
        var transport: any HTTPTransport = URLSessionTransport(session: URLSession(configuration: .ephemeral))
        var keyStore: any APIKeyStoring = KeychainAPIKeyStore()
        var launchKey = environment["TOMTOM_API_KEY"]
        #if DEBUG
        if let outcome = UICheckStubTransport.outcome(environment: environment) {
            transport = UICheckStubTransport(outcome: outcome)
            keyStore = InMemoryAPIKeyStore(key: UICheckStubTransport.stubKey)
            launchKey = nil
        }
        #endif
        // One gate for all four clients, so routing, search, traffic, and city names together stay under
        // TomTom's 5 requests per second and back off together after a rate-limit answer.
        let gate = TomTomRequestGate()
        return WaitItOutModel(dependencies: .init(
            store: FileScheduleStore(folder: folder),
            routes: TomTomRoutingClient(transport: transport, gate: gate),
            places: TomTomSearchClient(transport: transport, gate: gate),
            keyStore: keyStore,
            launchEnvironmentKey: launchKey,
            areaTraffic: TomTomTrafficClient(transport: transport, gate: gate),
            cityFinder: TomTomReverseGeocodeClient(transport: transport, gate: gate)
        ))
    }

    /// The UI check outcome in Debug builds launched with stubbed TomTom answers; nil otherwise.
    static var uiCheckOutcome: String? {
        #if DEBUG
        return UICheckStubTransport.outcome(environment: ProcessInfo.processInfo.environment)?.rawValue
        #else
        return nil
        #endif
    }
}

@MainActor
struct RootView: View {
    @Bindable var model: WaitItOutModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $model.selectedTab) {
            MapTab(model: model)
                .tabItem { Label("Map", systemImage: "map") }
                .tag(AppTab.map)
            CalendarTab(model: model)
                .tabItem { Label("Calendar", systemImage: "calendar") }
                .tag(AppTab.calendar)
            SettingsTab(model: model)
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .preferredColorScheme(model.preferences.appearance.colorScheme)
        .sheet(item: $model.detail) { _ in
            OccurrenceDetailSheet(model: model)
        }
        .sheet(item: editorBinding) { _ in
            ActivityEditorSheet(model: model)
        }
        .task {
            await model.load()
            await runClock()
        }
        .onChange(of: scenePhase) { _, phase in
            // Coming back recalculates at once; nothing is checked while the app is away.
            if phase == .active && model.isLoaded {
                model.appDidBecomeActive()
            }
        }
    }

    /// The editor opened from the Calendar or the Trip tab. One opened from details sits on the
    /// details sheet instead.
    private var editorBinding: Binding<EditorSession?> {
        Binding(
            get: { model.editor?.origin == .calendar ? model.editor : nil },
            set: { newValue in
                if newValue == nil && model.editor?.origin == .calendar {
                    model.cancelDraft()
                }
            }
        )
    }

    /// The app's one minute tick: refreshes the clock and asks TomTom about estimates that are
    /// due. Cancelled with the view, so nothing runs in the background.
    private func runClock() async {
        while !Task.isCancelled {
            let second = Calendar.current.component(.second, from: Date())
            do {
                try await Task.sleep(for: .seconds(max(1, 60 - second)))
            } catch {
                return
            }
            model.tick()
        }
    }
}

extension View {
    /// In a Debug build launched with stubbed TomTom answers, a strip under the navigation bar
    /// says so on every tab.
    func uiCheckBanner() -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            if let outcome = AppDependencies.uiCheckOutcome {
                Text("UI CHECK: stubbed TomTom answers (\(outcome)), not real")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 3)
                    .background(Color.purple)
            }
        }
    }
}

extension AppearancePreference {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}
