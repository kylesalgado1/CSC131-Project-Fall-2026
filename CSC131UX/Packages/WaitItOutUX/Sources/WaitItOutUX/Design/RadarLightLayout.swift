import CoreGraphics

/// Geometry of the radar's two traffic lights, in points at their natural size: the horizontal
/// light on the scan sheet and the compact vertical light on the driving map (the `compact`
/// constants). The one place these numbers live: `scripts/blender/build_radar_assets.py` reads
/// the constants below by name to size the exported art, and `RadarTrafficLight` and
/// `DrivingTrafficLight` place the lenses with them, so the housings' wells and the lenses
/// drawn into them cannot drift apart. Rename or remove a constant only together with that
/// script.
public enum RadarLightLayout {
    /// The housing art's canvas.
    public static let housingWidth: CGFloat = 240
    public static let housingHeight: CGFloat = 72
    /// The lens art's square canvas.
    public static let lensSize: CGFloat = 44
    /// The glow art's square canvas. No larger than `lensSpacing`, so a lit lamp's glow ends
    /// before the next lens begins.
    public static let glowSize: CGFloat = 72
    /// The first lens centre's distance from the housing's leading edge.
    public static let firstLensCenterX: CGFloat = 48
    /// The distance between neighbouring lens centres.
    public static let lensSpacing: CGFloat = 72
    /// Every lens centre's distance from the housing's top edge.
    public static let lensCenterY: CGFloat = 36
    /// The vehicle arrow art's square canvas.
    public static let arrowSize: CGFloat = 36
    /// The congestion diamond art's square canvas.
    public static let diamondSize: CGFloat = 20

    /// The compact vertical light's housing canvas (`RadarLightHousingCompact`), for the right
    /// edge of the driving map in portrait.
    public static let compactHousingWidth: CGFloat = 40
    public static let compactHousingHeight: CGFloat = 112
    /// The size the 44-point lens and gloss art is drawn at in the compact light. Its wells are
    /// the horizontal housing's wells scaled by `compactLensSize / lensSize`.
    public static let compactLensSize: CGFloat = 28
    /// The distance between neighbouring compact lens centres, top to bottom.
    public static let compactLensSpacing: CGFloat = 34
    /// The size the glow art is drawn at in the compact light. The glow image is brightest at
    /// about 0.59 of its half-width and gone by about 0.89, so at 44 points it shows as a halo
    /// just outside the 28-point lens (peak near 13 points from the centre) and has faded by
    /// about 19.6 points, before the next lens's rim at 34 - 14 = 20 points.
    public static let compactGlowSize: CGFloat = 44
    /// The top (red) compact lens centre's distance from the housing's top edge.
    public static let compactFirstLensCenterY: CGFloat = 22
    /// Every compact lens centre's distance from the housing's leading edge.
    public static let compactLensCenterX: CGFloat = 20

    /// The lens centres from the leading edge, in lamp order: red, yellow, green.
    public static var lensCenters: [CGPoint] {
        (0..<3).map { index in
            CGPoint(x: firstLensCenterX + CGFloat(index) * lensSpacing, y: lensCenterY)
        }
    }

    /// The compact light's lens centres from its top-left corner, in lamp order from the top:
    /// red, yellow, green.
    public static var compactLensCenters: [CGPoint] {
        (0..<3).map { index in
            CGPoint(x: compactLensCenterX, y: compactFirstLensCenterY + CGFloat(index) * compactLensSpacing)
        }
    }
}
