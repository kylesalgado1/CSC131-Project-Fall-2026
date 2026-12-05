import SwiftUI

/// The radar scope: the forward-facing fan that shows the route ahead of the vehicle with its
/// congested stretches (Traffic Radar contract, sections 4.5 and 5).
///
/// Motion, all of it calm: a change of range eases over `rangeSeconds`, with the arcs, the
/// route and the markers rescaling together because the range itself is the animated value
/// (`RadarScopeRangeLayer`); between two updates the route and the markers move linearly
/// (`RadarScopeProgressLayer`). With Reduce Motion every change is applied at once.
///
/// A picture that replaces the one before it is shown at once as well, with no movement and
/// no easing (`RadarPresentation.replacesPicture(of:)`): the first route to draw, another
/// route, or a jump of the vehicle's progress, as when the radar is opened in the middle of
/// the route. Moving there would draw miles the vehicle was never at, zones it has already
/// passed included.
///
/// For VoiceOver the scope is one element that lists what is ahead in words, or says that
/// traffic is unknown.
struct RadarScope: View {
    /// What the radar shows.
    let presentation: RadarPresentation
    /// The time between two updates of the presentation, in seconds: how long the route and
    /// the markers take to move from one to the next.
    let updateSeconds: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What this scope drew last, which decides whether the next picture is moved to.
    @State private var memory = RadarScopeMemory()

    /// How long a change of range takes, in seconds.
    static let rangeSeconds: Double = 0.6

    var body: some View {
        let replaces = memory.showsAtOnce(presentation)
        RadarScopeRangeLayer(
            presentation: presentation,
            drawnRangeMiles: presentation.rangeMiles,
            movement: Self.movement(replacesPicture: replaces, reduceMotion: reduceMotion, updateSeconds: updateSeconds)
        )
        .animation(Self.rangeChange(replacesPicture: replaces, reduceMotion: reduceMotion), value: presentation.rangeMiles)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RadarScreenText.scopeLabel(for: presentation))
        .accessibilityIdentifier(AccessibilityID.radarScope)
    }

    /// How the route and the markers move to a new progress, or `nil` to show it at once: for
    /// a picture that replaces the one before, with Reduce Motion, and without a time to move in.
    static func movement(replacesPicture: Bool, reduceMotion: Bool, updateSeconds: Double) -> Animation? {
        guard !replacesPicture, !reduceMotion, updateSeconds > 0 else { return nil }
        return .linear(duration: updateSeconds)
    }

    /// How the scope moves to a new range, or `nil` to show it at once: for a picture that
    /// replaces the one before, and with Reduce Motion.
    static func rangeChange(replacesPicture: Bool, reduceMotion: Bool) -> Animation? {
        guard !replacesPicture, !reduceMotion else { return nil }
        return .easeInOut(duration: rangeSeconds)
    }
}

/// Remembers the presentation a scope drew last, so the scope can tell a picture it moves to
/// from one it must show at once. A reference type on purpose: the scope asks while it builds
/// its body, and noting the answer must not ask the scope to build again.
///
/// Asking again for the presentation it was last asked about gives the same answer, however
/// often a body is built for it. Only a different presentation is judged, against the one
/// before it.
final class RadarScopeMemory {
    /// The presentation last asked about.
    private var shown: RadarPresentation?
    /// Whether `shown` replaced the picture before it.
    private var replaced = true

    /// True when `presentation` must be shown at once instead of moved to from the picture
    /// before it (`RadarPresentation.replacesPicture(of:)`): there was none, the kind of
    /// session or the route is another one, or the progress jumped.
    func showsAtOnce(_ presentation: RadarPresentation) -> Bool {
        if shown != presentation {
            replaced = presentation.replacesPicture(of: shown)
            shown = presentation
        }
        return replaced
    }
}
