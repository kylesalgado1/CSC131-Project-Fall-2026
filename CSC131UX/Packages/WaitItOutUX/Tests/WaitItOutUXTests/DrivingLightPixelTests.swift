import SwiftUI
import XCTest
@testable import WaitItOutUX

/// The radar's navy background, so the art is read as it is shown.
private let drivingNavy = Color(.sRGB, red: 0x0B / 255.0, green: 0x12 / 255.0, blue: 0x20 / 255.0, opacity: 1)

/// The driving map's compact vertical light on the radar's background, as rendered in a test.
private struct DrivingLightHarness: View {
    static let padding: CGFloat = 16
    let lamp: RadarLamp?

    var body: some View {
        DrivingTrafficLight(lamp: lamp)
            .padding(Self.padding)
            .background(drivingNavy)
    }
}

/// Renders the driving map's compact vertical traffic light with `ImageRenderer` and reads the
/// lenses (Traffic Radar contract, sections 4.8 and 6), the way `RadarTrafficLightPixelTests`
/// reads the horizontal light: red on top, yellow in the middle and green at the bottom,
/// exactly one lens bright and saturated for each lamp, the other two dim in their own colour,
/// the lit lamp's glow ending before the next lens, and no lens lit for unknown traffic.
/// Static frames only: the 0.35 second fade is not timed here.
///
/// The lens is drawn at 28 points here, 28 / 44 of the horizontal light's, so the face is read
/// on a smaller disc, again below the centre to stay clear of the gloss. Every negative
/// assertion has a positive control beside it.
@MainActor
final class DrivingTrafficLightPixelTests: XCTestCase {
    /// The drawn lens's radius, in points.
    private let lensRadius = RadarLightLayout.compactLensSize / 2

    /// A lens centre in the harness, in points from its top-left corner.
    private func center(of lamp: RadarLamp) throws -> CGPoint {
        let item = try XCTUnwrap(DrivingTrafficLight.lamps.first { $0.lamp == lamp })
        return CGPoint(x: item.center.x + DrivingLightHarness.padding, y: item.center.y + DrivingLightHarness.padding)
    }

    /// The average colour of a lens's face, clear of the gloss.
    private func face(of lamp: RadarLamp, in pixels: RenderedPixels) throws -> RenderedColor {
        let middle = try center(of: lamp)
        return RenderedPixels.mean(pixels.pixels(around: CGPoint(x: middle.x, y: middle.y + 5), to: 4))
    }

    private nonisolated func isLit(_ color: RenderedColor) -> Bool {
        color.brightness > 0.6 && color.chroma > 0.4
    }

    private nonisolated func isDim(_ color: RenderedColor) -> Bool {
        color.brightness < 0.35
    }

    private func hasItsOwnHue(_ color: RenderedColor, _ lamp: RadarLamp) -> Bool {
        switch lamp {
        case .red: return color.hasHue(from: 0, to: 15, minimumChroma: 0.05) || color.hasHue(from: 345, to: 360, minimumChroma: 0.05)
        case .yellow: return color.hasHue(from: 35, to: 70, minimumChroma: 0.05)
        case .green: return color.hasHue(from: 120, to: 165, minimumChroma: 0.05)
        }
    }

    func testTheLampsAreRedYellowGreenFromTheTop() {
        XCTAssertEqual(DrivingTrafficLight.lamps.map(\.lamp), [.red, .yellow, .green])
        XCTAssertEqual(DrivingTrafficLight.lamps.map(\.center.x), [20, 20, 20])
        XCTAssertEqual(DrivingTrafficLight.lamps.map(\.center.y), [22, 56, 90])
        XCTAssertEqual(RadarLightLayout.compactHousingWidth, 40)
        XCTAssertEqual(RadarLightLayout.compactHousingHeight, 112)
        XCTAssertEqual(RadarLightLayout.compactLensSize, 28)
        XCTAssertEqual(RadarLightLayout.compactLensSpacing, 34)
    }

    func testTheLightIsDrawnAtTheCompactHousingsSize() throws {
        let pixels = try RenderedPixels(DrivingTrafficLight(lamp: .green).background(drivingNavy))
        XCTAssertEqual(pixels.width, Int(RadarLightLayout.compactHousingWidth * 2))
        XCTAssertEqual(pixels.height, Int(RadarLightLayout.compactHousingHeight * 2))
    }

    func testExactlyOneLensIsBrightAndSaturatedForEachLamp() throws {
        for lit in RadarLamp.allCases {
            let pixels = try RenderedPixels(DrivingLightHarness(lamp: lit))
            for lamp in RadarLamp.allCases {
                let color = try face(of: lamp, in: pixels)
                if lamp == lit {
                    XCTAssertTrue(isLit(color), "\(lit.name) lit: its own lens is bright and saturated, \(color)")
                } else {
                    XCTAssertTrue(isDim(color), "\(lit.name) lit: the \(lamp.name) lens is dim, \(color)")
                    XCTAssertFalse(isLit(color))
                }
                XCTAssertTrue(hasItsOwnHue(color, lamp), "\(lit.name) lit: the \(lamp.name) lens keeps its own colour, \(color)")
            }
        }
    }

    func testTheLitLensIsTheOneAtItsOwnCentre() throws {
        // Every bright saturated pixel lies within the lit lens or its glow: none is drawn
        // nearer another lens centre.
        for lit in RadarLamp.allCases {
            let pixels = try RenderedPixels(DrivingLightHarness(lamp: lit))
            let own = pixels.pixels(around: try center(of: lit), to: Double(RadarLightLayout.compactLensSpacing / 2)).filter(isLit).count
            XCTAssertGreaterThan(own, 100, "\(lit.name): the lit lens is drawn at its own centre")
            XCTAssertEqual(pixels.all.filter(isLit).count, own, "\(lit.name): nothing bright and saturated outside that lens")
        }
    }

    func testUnknownTrafficLightsNoLensAndEveryLensStaysVisible() throws {
        let pixels = try RenderedPixels(DrivingLightHarness(lamp: nil))
        // The housing between the red and yellow lenses.
        let between = (RadarLightLayout.compactFirstLensCenterY * 2 + RadarLightLayout.compactLensSpacing) / 2
        let housing = RenderedPixels.mean(pixels.pixels(around: CGPoint(x: RadarLightLayout.compactLensCenterX + DrivingLightHarness.padding, y: between + DrivingLightHarness.padding), to: 1.5))
        for lamp in RadarLamp.allCases {
            let color = try face(of: lamp, in: pixels)
            XCTAssertTrue(isDim(color), "No lamp lit: the \(lamp.name) lens is dim, \(color)")
            XCTAssertFalse(isLit(color))
            XCTAssertTrue(hasItsOwnHue(color, lamp), "An unlit lens shows its own dimmed colour, \(color)")
            XCTAssertGreaterThan(color.brightness, housing.brightness + 0.05, "An unlit lens stands out from the housing, \(color) against \(housing)")
        }
        XCTAssertEqual(pixels.all.filter(isLit).count, 0, "No bright saturated pixel anywhere in the light")
        // Positive control: the same count finds a lit lens.
        let green = try RenderedPixels(DrivingLightHarness(lamp: .green))
        XCTAssertGreaterThan(green.all.filter(isLit).count, 100)
    }

    func testAGlowShowsJustOutsideTheLitLensInItsColour() throws {
        let unlit = try RenderedPixels(DrivingLightHarness(lamp: nil))
        for lit in RadarLamp.allCases {
            let pixels = try RenderedPixels(DrivingLightHarness(lamp: lit))
            // The ring just outside the 14-point lens rim, where only the glow draws.
            let glow = RenderedPixels.mean(pixels.pixels(around: try center(of: lit), from: 15, to: 18))
            let bare = RenderedPixels.mean(unlit.pixels(around: try center(of: lit), from: 15, to: 18))
            XCTAssertGreaterThan(glow.chroma, bare.chroma + 0.04, "\(lit.name): a glow surrounds the lit lens, \(glow) against \(bare)")
            // The glow is thin and mixed with the navy housing, so its colour is read as what
            // it adds to the unlit ring: red adds mostly red, green mostly green, yellow red and
            // green but no blue.
            let added = (red: glow.red - bare.red, green: glow.green - bare.green, blue: glow.blue - bare.blue)
            switch lit {
            case .red:
                XCTAssertGreaterThan(added.red, max(added.green, added.blue) + 0.03, "red: the glow adds red, \(added)")
            case .yellow:
                XCTAssertGreaterThan(min(added.red, added.green), added.blue + 0.03, "yellow: the glow adds red and green, \(added)")
            case .green:
                XCTAssertGreaterThan(added.green, max(added.red, added.blue) + 0.03, "green: the glow adds green, \(added)")
            }
        }
    }

    func testTheLitLampsGlowNeverReachesAnotherLens() throws {
        let unlit = try RenderedPixels(DrivingLightHarness(lamp: nil))
        for lit in RadarLamp.allCases {
            let pixels = try RenderedPixels(DrivingLightHarness(lamp: lit))
            // Positive control: the lit lens itself differs from the unlit render, so the
            // comparison below can fail.
            let own = try center(of: lit)
            let litLens = RenderedPixels.mean(pixels.pixels(around: own, to: Double(lensRadius)))
            let litLensUnlit = RenderedPixels.mean(unlit.pixels(around: own, to: Double(lensRadius)))
            XCTAssertGreaterThan(litLens.distance(to: litLensUnlit), 0.2, "\(lit.name): the lit lens is drawn differently from the unlit one")
            for lamp in RadarLamp.allCases where lamp != lit {
                // The whole neighbouring lens is exactly as it is with no lamp lit: the glow
                // ends before it.
                let middle = try center(of: lamp)
                let lens = RenderedPixels.mean(pixels.pixels(around: middle, to: Double(lensRadius)))
                let lensUnlit = RenderedPixels.mean(unlit.pixels(around: middle, to: Double(lensRadius)))
                XCTAssertLessThan(lens.distance(to: lensUnlit), 0.004, "\(lit.name) lit: no glow on the \(lamp.name) lens")
                XCTAssertLessThan(pixels.color(x: Int(middle.x * 2), y: Int(middle.y * 2)).distance(to: unlit.color(x: Int(middle.x * 2), y: Int(middle.y * 2))), 0.004, "\(lit.name) lit: the \(lamp.name) lens centre is untouched")
            }
        }
    }

    func testChangingTheLampInOneRendererLeavesOnlyTheNewLampLit() throws {
        let renderer = ImageRenderer(content: DrivingLightHarness(lamp: .red))
        renderer.scale = 2
        let before = try RenderedPixels(image: renderer.cgImage, scale: 2)
        XCTAssertTrue(isLit(try face(of: .red, in: before)), "Red first")

        renderer.content = DrivingLightHarness(lamp: .green)
        let after = try RenderedPixels(image: renderer.cgImage, scale: 2)
        XCTAssertTrue(isLit(try face(of: .green, in: after)), "The renderer drew the new state")
        XCTAssertTrue(isDim(try face(of: .red, in: after)), "The red lens is unlit again")
        XCTAssertTrue(isDim(try face(of: .yellow, in: after)))

        renderer.content = DrivingLightHarness(lamp: nil)
        let unknown = try RenderedPixels(image: renderer.cgImage, scale: 2)
        XCTAssertEqual(unknown.all.filter(isLit).count, 0, "Unknown after green: no lens stays lit")
    }
}
