import SwiftUI

/// The scope at a range that can be animated. `drawnRangeMiles` is the animated value: while
/// the range changes from one preset to another this view is drawn at every range between
/// them, so the arcs, the route and the markers rescale together instead of jumping.
struct RadarScopeRangeLayer: View, Animatable {
    /// What the radar shows.
    let presentation: RadarPresentation
    /// The range the scope is drawn at, in miles.
    var drawnRangeMiles: Double
    /// How the vehicle's progress moves between two updates, or `nil` to apply it at once.
    let movement: Animation?

    var animatableData: Double {
        get { drawnRangeMiles }
        set { drawnRangeMiles = newValue }
    }

    var body: some View {
        RadarScopeProgressLayer(
            presentation: presentation,
            drawnRangeMiles: drawnRangeMiles,
            drawnProgressMiles: presentation.progressMiles
        )
        .animation(movement, value: presentation.progressMiles)
    }
}
