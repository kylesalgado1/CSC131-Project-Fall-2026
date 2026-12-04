import Foundation

/// Keeps the device's display from dimming and locking, as far as the Traffic Radar needs it
/// (contract section 5): a drive must never need a touch to keep the radar on screen.
/// Implemented by the host over the system's idle timer; the package never names it.
///
/// The model decides when: on while a radar session is open and the app is in the foreground,
/// off when the radar closes, when the data source changes, and when the app leaves the
/// foreground. An implementation only switches; it keeps no count, so the last call wins.
@MainActor
public protocol RadarDisplayWaking: AnyObject, Sendable {
    /// Keeps the display awake when `isKeptAwake` is true, and lets the system dim and lock
    /// it by its own timer again when false. Calling it twice with the same value is harmless.
    func setKeptAwake(_ isKeptAwake: Bool)
}
