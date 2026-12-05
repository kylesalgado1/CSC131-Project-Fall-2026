import Foundation

/// The traffic radar's one clock (the documented exception to "do not add timers"). The app's
/// root view (`WaitItOutRootView`) owns the task that runs it, above the tabs, keyed on `Key`,
/// so it starts again when the kind of session or the app's activity changes, keeps running
/// while another tab is shown during a trip, and ends when the trip ends or the app is no
/// longer active. It calls `radarTick(at:)` about ten times a second for the
/// simulated drive and once a second for a real one. No other loop ticks the radar, and never
/// a `Timer`.
enum RadarClock {
    /// The seconds between two ticks of the simulated drive.
    static let simulationTickSeconds: Double = 0.1
    /// The seconds between two ticks of a real drive.
    static let liveTickSeconds: Double = 1

    /// What drives the clock task.
    struct Key: Equatable {
        let mode: RadarPresentation.Mode?
        let isActive: Bool
    }

    /// The seconds between two ticks for a kind of session.
    static func tickSeconds(for mode: RadarPresentation.Mode) -> Double {
        mode == .simulation ? simulationTickSeconds : liveTickSeconds
    }

    /// Ticks at once, then at the session's rate, until the task is cancelled. Without a
    /// session, or while the app is not active, it returns at once. The model lets at most one
    /// second pass per tick in the simulated drive, so a loop that was held up slows the drive
    /// rather than throwing it forward.
    @MainActor
    static func run(model: WaitItOutModel, key: Key) async {
        guard let mode = key.mode, key.isActive else { return }
        let seconds = tickSeconds(for: mode)
        while !Task.isCancelled {
            model.radarTick(at: model.currentDate())
            do {
                try await Task.sleep(for: .seconds(seconds))
            } catch {
                return
            }
        }
    }
}
