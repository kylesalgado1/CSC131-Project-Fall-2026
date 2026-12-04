import CoreGraphics

/// Geometry of the radar's horizontal traffic light, in points at its natural size. The one
/// place these numbers live: `scripts/blender/build_radar_assets.py` reads the constants below
/// by name to size the exported art, and `RadarTrafficLight` places the lenses with them, so
/// the housing's wells and the lenses drawn into them cannot drift apart. Rename or remove a
/// constant only together with that script.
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

    /// The lens centres from the leading edge, in lamp order: red, yellow, green.
    public static var lensCenters: [CGPoint] {
        (0..<3).map { index in
            CGPoint(x: firstLensCenterX + CGFloat(index) * lensSpacing, y: lensCenterY)
        }
    }
}
