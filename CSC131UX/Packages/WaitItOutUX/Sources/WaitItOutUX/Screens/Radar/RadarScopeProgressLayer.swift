import SwiftUI

/// The scope at a progress that can be animated. `drawnProgressMiles` is the animated value:
/// between two updates of the vehicle's position the scene is built for every progress
/// between them, so the route and the markers move evenly instead of in steps. The scene is
/// always built by `RadarScene.make` from the presentation's own route and traffic, so what
/// moves is exactly what the words describe.
struct RadarScopeProgressLayer: View, Animatable {
    /// What the radar shows.
    let presentation: RadarPresentation
    /// The range the scope is drawn at, in miles.
    let drawnRangeMiles: Double
    /// The vehicle's progress the scope is drawn at, in route miles.
    var drawnProgressMiles: Double

    var animatableData: Double {
        get { drawnProgressMiles }
        set { drawnProgressMiles = newValue }
    }

    var body: some View {
        RadarScopeCanvas(scene: RadarScene.make(
            route: presentation.route,
            progressMiles: drawnProgressMiles,
            rangeMiles: drawnRangeMiles,
            arcRangeMiles: presentation.rangeMiles,
            traffic: presentation.traffic
        ))
    }
}
