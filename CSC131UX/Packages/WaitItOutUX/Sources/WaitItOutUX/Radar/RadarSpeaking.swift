import Foundation

/// The device's speech output, as far as the Traffic Radar needs it. Implemented by the host
/// over the system's speech synthesizer; the package never names it.
///
/// The model decides what is said and when: one sentence from `RadarAnnouncer` at a time, and
/// only while the driver has voice alerts on (they are off by default). An implementation only
/// speaks and stops; it does not queue, repeat or reword anything.
@MainActor
public protocol RadarSpeaking: AnyObject, Sendable {
    /// Speaks one sentence aloud.
    func speak(_ sentence: String)

    /// Stops speaking at once and drops anything not yet spoken.
    func stop()
}
