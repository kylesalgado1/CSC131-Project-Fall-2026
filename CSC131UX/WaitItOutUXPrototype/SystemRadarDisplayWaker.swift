import UIKit
import WaitItOutUX

/// The host's `RadarDisplayWaking` adapter: keeps the display from dimming and locking while
/// the Traffic Radar is open, through the application's idle timer, which the package never
/// names. A drive must never need a touch to keep the radar on screen.
///
/// It only switches. The model decides when: on while a radar session is open and the app is
/// active, off when the radar closes, when the data source changes, and when the app stops
/// being active. It involves no data, so both compositions use it, the simulated drive of the
/// Demo data mode included. This is the only file that may set the idle timer, and besides
/// the push adapter the only one that may name the application singleton
/// (`scripts/check_project_structure.py`).
@MainActor
final class SystemRadarDisplayWaker: RadarDisplayWaking {
    func setKeptAwake(_ isKeptAwake: Bool) {
        UIApplication.shared.isIdleTimerDisabled = isKeptAwake
    }
}
