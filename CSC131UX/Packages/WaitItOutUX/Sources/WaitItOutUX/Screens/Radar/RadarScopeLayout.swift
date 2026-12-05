import CoreGraphics

/// Where the radar scope draws, for a rectangle of a given size. Pure, so the mapping and the
/// label placement are tested and `RadarScopeCanvas` only draws what this returns.
///
/// `RadarScene` works in a unit frame: the vehicle at the origin, `y` growing ahead, and the
/// radar's reach at radius 1. Here the vehicle sits near the bottom centre and the unit circle
/// becomes half an ellipse opening upward, so the fan uses the rectangle's width and its
/// height. Along-route distance stays what the picture shows: a point `d` miles ahead lies on
/// the ellipse of the arc at `d` miles, wherever the route bends.
///
/// Under the vehicle's line is a band for the lower half of the arrow and its ring, and for the
/// arcs' labels, each centred under its arc's right end.
struct RadarScopeLayout: Equatable, Sendable {
    /// Space kept at each side, so the outermost arc's label fits under its end.
    static let sideMargin: CGFloat = 24
    /// Space kept above the outermost arc, for a marker at the range limit.
    static let topMargin: CGFloat = 12
    /// The least height of the band under the vehicle's line: the ring under the arrow.
    static let minimumBand: CGFloat = 28
    /// The gap between the vehicle's line and an arc label under it.
    static let arcLabelGap: CGFloat = 5
    /// The radius of the faint ring under the arrow.
    static let ringRadius: CGFloat = 22
    /// The arrow is kept clear of arc labels within this distance of the vehicle.
    static let arrowClearance: CGFloat = 20
    /// How far a marker's label starts from the marker's centre.
    static let markerLabelOffset: CGFloat = 15
    /// The least space between two labels.
    static let labelSpacing: CGFloat = 3
    /// The fan is never stretched further than this, one radius over the other.
    static let maximumStretch: CGFloat = 1.7
    /// The smallest radius the fan is drawn with, however small the rectangle.
    static let minimumRadius: CGFloat = 1

    /// The rectangle's size.
    let size: CGSize
    /// Where the vehicle is drawn: the unit frame's origin.
    let vehicle: CGPoint
    /// The radar's reach to either side of the vehicle, in points.
    let radiusX: CGFloat
    /// The radar's reach straight ahead of the vehicle, in points.
    let radiusY: CGFloat

    /// The layout for a rectangle. `arcLabelHeight` is the height of one arc label at the
    /// current text size, so the band under the vehicle's line is tall enough for it.
    init(size: CGSize, arcLabelHeight: CGFloat = 14) {
        let width = size.width.isFinite ? max(0, size.width) : 0
        let height = size.height.isFinite ? max(0, size.height) : 0
        let label = arcLabelHeight.isFinite ? max(0, arcLabelHeight) : 0
        let band = max(Self.minimumBand, Self.arcLabelGap + label + 2)
        var reachX = max(Self.minimumRadius, width / 2 - Self.sideMargin)
        var reachY = max(Self.minimumRadius, height - Self.topMargin - band)
        reachX = min(reachX, reachY * Self.maximumStretch)
        reachY = min(reachY, reachX * Self.maximumStretch)
        self.size = CGSize(width: width, height: height)
        // A fan shorter than the room it has sits at the bottom of it, above the band.
        vehicle = CGPoint(x: width / 2, y: max(reachY + Self.topMargin, height - band))
        radiusX = reachX
        radiusY = reachY
    }

    /// Where a point of the unit frame is drawn. The unit frame's `y` grows up the screen.
    func point(x: Double, y: Double) -> CGPoint {
        CGPoint(x: vehicle.x + CGFloat(x) * radiusX, y: vehicle.y - CGFloat(y) * radiusY)
    }

    /// Where a scene point is drawn.
    func point(_ point: RadarScene.Point) -> CGPoint {
        self.point(x: point.x, y: point.y)
    }

    /// The right end of the arc with a unit radius: on the vehicle's line.
    func arcEnd(radius: Double) -> CGPoint {
        point(x: radius, y: 0)
    }

    /// The points of the arc with a unit radius, from its left end over the top to its right
    /// end: half an ellipse.
    func arcPoints(radius: Double, steps: Int = 72) -> [CGPoint] {
        let count = max(2, steps)
        return (0...count).map { index in
            let angle = Double.pi * (1 - Double(index) / Double(count))
            return point(x: radius * cos(angle), y: radius * sin(angle))
        }
    }

    /// The area the arrow needs, which no arc label may enter.
    var arrowArea: CGRect {
        CGRect(
            x: vehicle.x - Self.arrowClearance,
            y: vehicle.y - Self.arrowClearance,
            width: Self.arrowClearance * 2,
            height: Self.arrowClearance * 2
        )
    }

    /// Where each arc's label is drawn, in the order of `radii`, or `nil` for a label that is
    /// left out because it would run into another label or into the arrow. Each label is
    /// centred under its arc's right end and kept inside the rectangle. A label that would
    /// touch the arrow that way, as the innermost arc's does on a narrow screen, moves right
    /// until it is clear of the arrow, as long as it still reaches under its arc's end. The
    /// outermost arc is placed first, so the label that names the range is always shown; an
    /// inner arc gives way.
    func arcLabelFrames(radii: [Double], sizes: [CGSize]) -> [CGRect?] {
        var frames = [CGRect?](repeating: nil, count: radii.count)
        var taken: [CGRect] = [arrowArea]
        let order = radii.indices.sorted { radii[$0] > radii[$1] }
        let top = vehicle.y + Self.arcLabelGap
        for index in order where sizes.indices.contains(index) {
            let labelSize = sizes[index]
            let end = arcEnd(radius: radii[index])
            let centred = min(max(end.x - labelSize.width / 2, 0), max(0, size.width - labelSize.width))
            // Just right of the arrow, with the spacing `isFree` asks for and a hair more.
            let besideArrow = arrowArea.maxX + Self.labelSpacing + 0.5
            var lefts = [centred]
            // Just left of the label placed before this one, the next arc out, when the two
            // would touch by a hair, as "12 mi" and "15 mi" do on a narrow screen.
            if let outer = taken.dropFirst().last {
                let besideOuter = outer.minX - Self.labelSpacing - 0.5 - labelSize.width
                if besideOuter < centred, besideOuter + labelSize.width >= end.x {
                    lefts.append(besideOuter)
                }
            }
            if besideArrow > centred, besideArrow <= end.x {
                lefts.append(besideArrow)
            }
            let candidates = lefts.map { CGRect(x: $0, y: top, width: labelSize.width, height: labelSize.height) }
            if let frame = candidates.first(where: { Self.isFree($0, among: taken) }) {
                frames[index] = frame
                taken.append(frame)
            }
        }
        return frames
    }

    /// Where each marker's label is drawn, in the order of `markers` (nearest first), or `nil`
    /// for a label that has no free place. A label sits beside its diamond: to the right when
    /// that is free, otherwise to the left. A place is free when the label is inside the
    /// rectangle and clear of `avoiding` (the arc labels), of every other marker's diamond and
    /// of the labels already placed, so the nearest marker keeps its label.
    func markerLabelFrames(markers: [CGPoint], sizes: [CGSize], diamondSize: CGFloat, avoiding: [CGRect]) -> [CGRect?] {
        var frames = [CGRect?](repeating: nil, count: markers.count)
        let diamonds = markers.map { center in
            CGRect(x: center.x - diamondSize / 2, y: center.y - diamondSize / 2, width: diamondSize, height: diamondSize)
        }
        var taken = avoiding
        let bounds = CGRect(origin: .zero, size: size)
        for index in markers.indices where sizes.indices.contains(index) {
            let center = markers[index]
            let labelSize = sizes[index]
            let top = center.y - labelSize.height / 2
            let candidates = [
                CGRect(x: center.x + Self.markerLabelOffset, y: top, width: labelSize.width, height: labelSize.height),
                CGRect(x: center.x - Self.markerLabelOffset - labelSize.width, y: top, width: labelSize.width, height: labelSize.height)
            ]
            let others = diamonds.enumerated().filter { $0.offset != index }.map(\.element)
            if let frame = candidates.first(where: { bounds.contains($0) && Self.isFree($0, among: taken + others) }) {
                frames[index] = frame
                taken.append(frame)
            }
        }
        return frames
    }

    /// True when `frame`, with `labelSpacing` around it, touches none of `taken`.
    static func isFree(_ frame: CGRect, among taken: [CGRect]) -> Bool {
        let padded = frame.insetBy(dx: -labelSpacing, dy: -labelSpacing)
        return !taken.contains { $0.intersects(padded) }
    }
}
