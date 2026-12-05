import CoreGraphics
import XCTest
@testable import WaitItOutUX

/// `RadarScopeLayout`: how the radar's unit frame (vehicle at the origin, ahead is up, the
/// range at radius 1) lands in a rectangle, and where the arc and marker labels go so that
/// none covers another. Pure geometry; no view is rendered here.
final class RadarScopeLayoutTests: XCTestCase {
    /// A phone in portrait, the scope's usual room.
    private let phone = CGSize(width: 390, height: 320)

    /// A label's size at about the smallest text style: 6 points a character, 13 high.
    private func labelSize(_ text: String) -> CGSize {
        CGSize(width: CGFloat(text.count) * 6, height: 13)
    }

    private func arcLabels(forRange range: Double) -> [String] {
        RadarRange.arcs(forRange: range).map { RadarText.arcLabel(miles: $0) }
    }

    private func arcRadii(forRange range: Double) -> [Double] {
        RadarRange.arcs(forRange: range).map { $0 / range }
    }

    // MARK: The unit frame

    func testTheVehicleSitsNearTheBottomCentre() {
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        XCTAssertEqual(layout.vehicle.x, 195)
        XCTAssertEqual(layout.vehicle.y, 320 - RadarScopeLayout.minimumBand, "A band under the vehicle holds the arrow's lower half and the arc labels")
        XCTAssertEqual(layout.point(.origin), layout.vehicle)
    }

    func testTheFanUsesTheWidthAndTheHeight() {
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        XCTAssertEqual(layout.radiusX, 195 - RadarScopeLayout.sideMargin)
        XCTAssertEqual(layout.radiusY, 320 - RadarScopeLayout.topMargin - RadarScopeLayout.minimumBand)
        XCTAssertNotEqual(layout.radiusX, layout.radiusY, "An ellipse, not a circle")
    }

    func testAheadIsUpAndRightIsRight() {
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        let ahead = layout.point(x: 0, y: 1)
        XCTAssertEqual(ahead.x, layout.vehicle.x)
        XCTAssertEqual(ahead.y, RadarScopeLayout.topMargin, accuracy: 0.001, "The range limit straight ahead is at the top margin")
        let right = layout.point(x: 1, y: 0)
        XCTAssertEqual(right.x, 390 - RadarScopeLayout.sideMargin, accuracy: 0.001)
        XCTAssertEqual(right.y, layout.vehicle.y)
        XCTAssertEqual(layout.point(x: -1, y: 0).x, RadarScopeLayout.sideMargin, accuracy: 0.001)
        XCTAssertEqual(layout.arcEnd(radius: 0.5).x, layout.vehicle.x + layout.radiusX / 2, accuracy: 0.001)
        let half = layout.point(RadarScene.Point(x: 0.25, y: 0.5))
        XCTAssertEqual(half.x, layout.vehicle.x + layout.radiusX * 0.25, accuracy: 0.001)
        XCTAssertEqual(half.y, layout.vehicle.y - layout.radiusY * 0.5, accuracy: 0.001)
    }

    func testEveryPointWithinRangeIsInsideTheRectangle() {
        for size in [phone, CGSize(width: 320, height: 250), CGSize(width: 900, height: 300), CGSize(width: 300, height: 900)] {
            let layout = RadarScopeLayout(size: size, arcLabelHeight: 13)
            for step in 0...36 {
                let angle = Double.pi * Double(step) / 36
                let point = layout.point(x: cos(angle), y: sin(angle))
                XCTAssertTrue(CGRect(origin: .zero, size: size).insetBy(dx: -0.001, dy: -0.001).contains(point), "\(size) \(point)")
            }
        }
    }

    func testAnArcIsHalfAnEllipseFromItsLeftEndOverTheTopToItsRightEnd() throws {
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        let points = layout.arcPoints(radius: 0.6, steps: 60)
        XCTAssertEqual(points.count, 61)
        let first = try XCTUnwrap(points.first)
        let last = try XCTUnwrap(points.last)
        XCTAssertEqual(first.x, layout.vehicle.x - 0.6 * layout.radiusX, accuracy: 0.001)
        XCTAssertEqual(first.y, layout.vehicle.y, accuracy: 0.001)
        XCTAssertEqual(last.x, layout.arcEnd(radius: 0.6).x, accuracy: 0.001)
        XCTAssertEqual(last.y, layout.vehicle.y, accuracy: 0.001)
        XCTAssertEqual(points[30].x, layout.vehicle.x, accuracy: 0.001)
        XCTAssertEqual(points[30].y, layout.vehicle.y - 0.6 * layout.radiusY, accuracy: 0.001)
        for point in points {
            let x = (point.x - layout.vehicle.x) / layout.radiusX
            let y = (layout.vehicle.y - point.y) / layout.radiusY
            XCTAssertEqual(Double(x * x + y * y), 0.36, accuracy: 0.0001, "On the ellipse of radius 0.6")
            XCTAssertGreaterThanOrEqual(y, -0.0001, "Never below the vehicle's line")
        }
    }

    func testTheFanIsNeverStretchedTooFar() {
        let tall = RadarScopeLayout(size: CGSize(width: 300, height: 900), arcLabelHeight: 13)
        XCTAssertEqual(tall.radiusY, tall.radiusX * RadarScopeLayout.maximumStretch, accuracy: 0.001)
        XCTAssertEqual(tall.vehicle.y, 900 - RadarScopeLayout.minimumBand, "A fan shorter than its room sits at the bottom")
        let wide = RadarScopeLayout(size: CGSize(width: 1200, height: 300), arcLabelHeight: 13)
        XCTAssertEqual(wide.radiusX, wide.radiusY * RadarScopeLayout.maximumStretch, accuracy: 0.001)
        XCTAssertEqual(wide.vehicle.x, 600)
    }

    func testALargerLabelGetsATallerBand() {
        let small = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        let large = RadarScopeLayout(size: phone, arcLabelHeight: 40)
        XCTAssertLessThan(large.vehicle.y, small.vehicle.y)
        XCTAssertEqual(large.vehicle.y, 320 - (RadarScopeLayout.arcLabelGap + 40 + 2))
        XCTAssertLessThan(large.radiusY, small.radiusY)
    }

    func testDegenerateSizesStillGiveAUsableLayout() {
        for size in [CGSize.zero, CGSize(width: 10, height: 10), CGSize(width: CGFloat.nan, height: 200), CGSize(width: 200, height: -CGFloat.infinity)] {
            let layout = RadarScopeLayout(size: size, arcLabelHeight: .nan)
            XCTAssertGreaterThanOrEqual(layout.radiusX, RadarScopeLayout.minimumRadius)
            XCTAssertGreaterThanOrEqual(layout.radiusY, RadarScopeLayout.minimumRadius)
            XCTAssertTrue(layout.vehicle.x.isFinite && layout.vehicle.y.isFinite)
            XCTAssertTrue(layout.point(x: 1, y: 1).x.isFinite)
        }
    }

    // MARK: Arc labels

    /// What must hold for any range and width: the outermost arc is labeled, and every label
    /// shown is inside the rectangle, under the vehicle's line, reaches under its own arc's
    /// end, and is clear of the arrow and of every other label.
    private func assertArcLabelsAreSound(range: Double, size: CGSize, file: StaticString = #filePath, line: UInt = #line) throws -> [CGRect?] {
        let layout = RadarScopeLayout(size: size, arcLabelHeight: 13)
        let radii = arcRadii(forRange: range)
        let frames = layout.arcLabelFrames(radii: radii, sizes: arcLabels(forRange: range).map(labelSize))
        XCTAssertEqual(frames.count, radii.count, file: file, line: line)
        XCTAssertNotNil(try XCTUnwrap(frames.last, file: file, line: line), "The label that names the range is always shown", file: file, line: line)
        let bounds = CGRect(origin: .zero, size: size)
        let shown = frames.compactMap { $0 }
        for (index, frame) in frames.enumerated() {
            guard let frame else { continue }
            XCTAssertTrue(bounds.contains(frame), "range \(range) label \(index) is inside the rectangle: \(frame)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.minY, layout.vehicle.y, "Under the vehicle's line", file: file, line: line)
            let end = layout.arcEnd(radius: radii[index]).x
            XCTAssertTrue(frame.minX <= end + 0.001 || frame.maxX >= size.width - 0.001, "range \(range) label \(index) reaches under its arc's end", file: file, line: line)
            XCTAssertFalse(frame.intersects(layout.arrowArea), "Clear of the arrow", file: file, line: line)
        }
        for first in shown.indices {
            for second in shown.indices where second > first {
                XCTAssertFalse(shown[first].insetBy(dx: -RadarScopeLayout.labelSpacing / 2, dy: 0).intersects(shown[second]), "range \(range): labels \(shown[first]) and \(shown[second]) keep apart", file: file, line: line)
            }
        }
        return frames
    }

    func testArcLabelsNeverOverlapOnAnyPresetAtTheNarrowestWidth() throws {
        for range in RadarRange.presets {
            let frames = try assertArcLabelsAreSound(range: range, size: CGSize(width: 320, height: 250))
            XCTAssertGreaterThanOrEqual(frames.compactMap { $0 }.count, 2, "range \(range): more than the outermost label is shown")
        }
    }

    func testEveryArcIsLabeledOnAPhoneFromThreeMilesUp() throws {
        for range in RadarRange.presets where range >= 3 {
            let frames = try assertArcLabelsAreSound(range: range, size: phone)
            XCTAssertEqual(frames.compactMap { $0 }.count, RadarRange.arcs(forRange: range).count, "range \(range)")
        }
    }

    func testTheOneMileRangeKeepsItsQuarterMileLabelsApart() throws {
        XCTAssertEqual(arcLabels(forRange: 1), ["0.25 mi", "0.5 mi", "0.75 mi", "1 mi"])
        let frames = try assertArcLabelsAreSound(range: 1, size: phone)
        XCTAssertGreaterThanOrEqual(frames.compactMap { $0 }.count, 3)
        XCTAssertNotNil(frames[3], "1 mi")
        XCTAssertNotNil(frames[2], "0.75 mi")
        XCTAssertNotNil(frames[1], "0.5 mi")
    }

    func testAnArcLabelIsCentredUnderItsArcsEndWhenThereIsRoom() throws {
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        let frames = layout.arcLabelFrames(radii: [0.5, 1], sizes: [CGSize(width: 30, height: 13), CGSize(width: 30, height: 13)])
        let half = try XCTUnwrap(frames[0])
        let full = try XCTUnwrap(frames[1])
        XCTAssertEqual(half.midX, layout.arcEnd(radius: 0.5).x, accuracy: 0.001)
        XCTAssertEqual(full.midX, layout.arcEnd(radius: 1).x, accuracy: 0.001)
        XCTAssertEqual(half.minY, layout.vehicle.y + RadarScopeLayout.arcLabelGap, accuracy: 0.001)
    }

    func testAnInnerArcLabelMovesClearOfTheArrowOrIsLeftOut() throws {
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        // Centred, this label would start inside the arrow's area.
        let radius = 30 / Double(layout.radiusX)
        let moved = try XCTUnwrap(layout.arcLabelFrames(radii: [radius, 1], sizes: [CGSize(width: 28, height: 13), CGSize(width: 30, height: 13)])[0])
        XCTAssertGreaterThan(moved.minX, layout.arrowArea.maxX + RadarScopeLayout.labelSpacing)
        XCTAssertLessThanOrEqual(moved.minX, layout.arcEnd(radius: radius).x)
        // An arc whose end is inside the arrow's area has nowhere to put a label.
        let tiny = 10 / Double(layout.radiusX)
        XCTAssertNil(layout.arcLabelFrames(radii: [tiny, 1], sizes: [CGSize(width: 28, height: 13), CGSize(width: 30, height: 13)])[0])
    }

    func testAnArcLabelThatWouldTouchTheNextOneOutMovesLeftAndStillReachesItsArc() throws {
        // As "12 mi" and "15 mi" do on a phone at the 15 mile range: two labels a little
        // wider than the gap between their arcs' ends.
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        let wide = CGSize(width: 34, height: 13)
        let frames = layout.arcLabelFrames(radii: [0.8, 1], sizes: [wide, wide])
        let inner = try XCTUnwrap(frames[0], "The inner label is moved, not left out")
        let outer = try XCTUnwrap(frames[1])
        let end = layout.arcEnd(radius: 0.8).x
        XCTAssertLessThan(inner.midX, end, "Moved left of centre")
        XCTAssertGreaterThanOrEqual(inner.maxX, end, "Still under its arc's end")
        XCTAssertGreaterThan(outer.minX - inner.maxX, RadarScopeLayout.labelSpacing)
        // Too wide to stay under its own arc's end once clear of the outer label: left out.
        let huge = CGSize(width: 90, height: 13)
        XCTAssertNil(layout.arcLabelFrames(radii: [0.8, 1], sizes: [huge, huge])[0])
    }

    func testAnOversizedOutermostLabelStaysInsideTheRectangle() throws {
        let layout = RadarScopeLayout(size: CGSize(width: 320, height: 250), arcLabelHeight: 30)
        let frame = try XCTUnwrap(layout.arcLabelFrames(radii: [1], sizes: [CGSize(width: 90, height: 30)])[0])
        XCTAssertEqual(frame.maxX, 320, accuracy: 0.001)
        XCTAssertLessThanOrEqual(frame.maxY, 250)
    }

    // MARK: Marker labels

    private let diamond = RadarLightLayout.diamondSize
    private let markerLabel = CGSize(width: 44, height: 16)

    func testAMarkersLabelSitsToItsRight() throws {
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        let marker = CGPoint(x: 180, y: 120)
        let frame = try XCTUnwrap(layout.markerLabelFrames(markers: [marker], sizes: [markerLabel], diamondSize: diamond, avoiding: [])[0])
        XCTAssertEqual(frame.minX, marker.x + RadarScopeLayout.markerLabelOffset)
        XCTAssertEqual(frame.midY, marker.y)
        XCTAssertFalse(frame.intersects(CGRect(x: marker.x - diamond / 2, y: marker.y - diamond / 2, width: diamond, height: diamond)), "Beside the diamond, not on it")
    }

    func testAMarkerNearTheRightEdgeIsLabeledOnItsLeft() throws {
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        let marker = CGPoint(x: 370, y: 120)
        let frame = try XCTUnwrap(layout.markerLabelFrames(markers: [marker], sizes: [markerLabel], diamondSize: diamond, avoiding: [])[0])
        XCTAssertEqual(frame.maxX, marker.x - RadarScopeLayout.markerLabelOffset)
        XCTAssertTrue(CGRect(origin: .zero, size: phone).contains(frame))
    }

    func testTwoMarkersCloseTogetherAreLabeledOnOppositeSides() throws {
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        let near = CGPoint(x: 190, y: 150)
        let far = CGPoint(x: 192, y: 142)
        let frames = layout.markerLabelFrames(markers: [near, far], sizes: [markerLabel, markerLabel], diamondSize: diamond, avoiding: [])
        let first = try XCTUnwrap(frames[0])
        let second = try XCTUnwrap(frames[1])
        XCTAssertGreaterThan(first.minX, near.x, "The nearest marker keeps the right side")
        XCTAssertLessThan(second.maxX, far.x, "The next one goes to the left")
        XCTAssertFalse(first.intersects(second))
    }

    func testAThirdMarkerInTheSameSpotKeepsItsDiamondButHasNoLabel() {
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        let markers = [CGPoint(x: 190, y: 150), CGPoint(x: 191, y: 147), CGPoint(x: 192, y: 144)]
        let frames = layout.markerLabelFrames(markers: markers, sizes: [markerLabel, markerLabel, markerLabel], diamondSize: diamond, avoiding: [])
        XCTAssertNotNil(frames[0])
        XCTAssertNotNil(frames[1])
        XCTAssertNil(frames[2], "No free place: the label is left out rather than drawn over another")
    }

    func testAMarkerLabelAvoidsArcLabelsAndOtherDiamonds() throws {
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        let marker = CGPoint(x: 180, y: 120)
        let arcLabel = CGRect(x: 200, y: 115, width: 30, height: 13)
        let avoided = try XCTUnwrap(layout.markerLabelFrames(markers: [marker], sizes: [markerLabel], diamondSize: diamond, avoiding: [arcLabel])[0])
        XCTAssertLessThan(avoided.maxX, marker.x, "The right side is taken by an arc label")
        XCTAssertFalse(avoided.intersects(arcLabel))

        // Another marker's diamond sits where the first one's label would go.
        let other = CGPoint(x: 215, y: 120)
        let frames = layout.markerLabelFrames(markers: [marker, other], sizes: [markerLabel, markerLabel], diamondSize: diamond, avoiding: [])
        let first = try XCTUnwrap(frames[0])
        XCTAssertLessThan(first.maxX, marker.x)
        XCTAssertFalse(first.intersects(CGRect(x: other.x - diamond / 2, y: other.y - diamond / 2, width: diamond, height: diamond)))
    }

    func testTheSimulatedDrivesMarkersAreAllLabeledAtTwentyFiveMiles() throws {
        let scene = RadarPresentation.preview(.yellow, range: .fixed(25)).scene
        XCTAssertEqual(scene.markers.map(\.label), ["8.4 mi", "18.2 mi"])
        let layout = RadarScopeLayout(size: phone, arcLabelHeight: 13)
        let arcFrames = layout.arcLabelFrames(radii: scene.arcs.map(\.radius), sizes: scene.arcs.map { labelSize($0.label) }).compactMap { $0 }
        let centers = scene.markers.map { layout.point($0.position) }
        let frames = layout.markerLabelFrames(markers: centers, sizes: scene.markers.map { _ in markerLabel }, diamondSize: diamond, avoiding: arcFrames)
        XCTAssertEqual(frames.compactMap { $0 }.count, 2)
        for (center, marker) in zip(centers, scene.markers) {
            XCTAssertEqual(Double((center.x - layout.vehicle.x) / layout.radiusX), marker.position.x, accuracy: 0.0001)
            XCTAssertEqual(Double((layout.vehicle.y - center.y) / layout.radiusY), marker.position.y, accuracy: 0.0001)
        }
    }
}
