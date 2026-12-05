import SwiftUI
import XCTest
@testable import WaitItOutUX

/// The radar's navy background, so the art is read as it is shown.
private let radarNavy = Color(.sRGB, red: 0x0B / 255.0, green: 0x12 / 255.0, blue: 0x20 / 255.0, opacity: 1)

/// The traffic light on the radar's background, as rendered in a test.
private struct RadarLightHarness: View {
    static let padding: CGFloat = 16
    let lamp: RadarLamp?

    var body: some View {
        RadarTrafficLight(lamp: lamp)
            .padding(Self.padding)
            .background(radarNavy)
    }
}

/// Renders the radar's horizontal traffic light with `ImageRenderer` and reads the lenses
/// (Traffic Radar contract, sections 4.3 and 6): exactly one lens is bright and saturated for
/// each lamp, the other two stay dim in their own colour, the lit lamp's glow does not reach
/// its neighbours, and unknown traffic lights no lens at all. Static frames only: the 0.35
/// second fade is not timed here.
///
/// A lens is read on a small disc below its centre, because the fixed gloss whitens its upper
/// half. Every negative assertion has a positive control beside it.
@MainActor
final class RadarTrafficLightPixelTests: XCTestCase {
    /// A lens centre in the harness, in points from its top-left corner.
    private func center(of lamp: RadarLamp) throws -> CGPoint {
        let item = try XCTUnwrap(RadarTrafficLight.lamps.first { $0.lamp == lamp })
        return CGPoint(x: item.center.x + RadarLightHarness.padding, y: item.center.y + RadarLightHarness.padding)
    }

    /// The average colour of a lens's face, clear of the gloss.
    private func face(of lamp: RadarLamp, in pixels: RenderedPixels) throws -> RenderedColor {
        let middle = try center(of: lamp)
        return RenderedPixels.mean(pixels.pixels(around: CGPoint(x: middle.x, y: middle.y + 8), to: 7))
    }

    /// The average colour of the housing just outside a lens, where only the glow draws.
    private func surround(of lamp: RadarLamp, in pixels: RenderedPixels) throws -> RenderedColor {
        RenderedPixels.mean(pixels.pixels(around: try center(of: lamp), from: 25, to: 29))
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

    func testEveryRadarImageShipsInThePackage() {
        for name in ["RadarLightHousing", "RadarLightHousingCompact", "RadarLens", "RadarLensGloss", "RadarLensGlow", "RadarArrow", "RadarDiamond"] {
            XCTAssertNotNil(UIImage(named: name, in: .module, with: nil), name)
        }
    }

    func testTheLampsAreRedYellowGreenFromTheLeadingEdge() {
        XCTAssertEqual(RadarTrafficLight.lamps.map(\.lamp), [.red, .yellow, .green])
        XCTAssertEqual(RadarTrafficLight.lamps.map(\.center.x), [48, 120, 192])
        XCTAssertEqual(RadarTrafficLight.lamps.map(\.center.y), [36, 36, 36])
    }

    func testExactlyOneLensIsBrightAndSaturatedForEachLamp() throws {
        for lit in RadarLamp.allCases {
            let pixels = try RenderedPixels(RadarLightHarness(lamp: lit))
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

    func testUnknownTrafficLightsNoLensAndEveryLensStaysVisible() throws {
        let pixels = try RenderedPixels(RadarLightHarness(lamp: nil))
        let housing = RenderedPixels.mean(pixels.pixels(around: CGPoint(x: 84 + RadarLightHarness.padding, y: 36 + RadarLightHarness.padding), to: 3))
        for lamp in RadarLamp.allCases {
            let color = try face(of: lamp, in: pixels)
            XCTAssertTrue(isDim(color), "No lamp lit: the \(lamp.name) lens is dim, \(color)")
            XCTAssertFalse(isLit(color))
            XCTAssertTrue(hasItsOwnHue(color, lamp), "An unlit lens shows its own dimmed colour, \(color)")
            XCTAssertGreaterThan(color.brightness, housing.brightness + 0.05, "An unlit lens stands out from the housing")
        }
        XCTAssertEqual(pixels.all.filter(isLit).count, 0, "No bright saturated pixel anywhere in the light")
        // Positive control: the same count finds a lit lens.
        let green = try RenderedPixels(RadarLightHarness(lamp: .green))
        XCTAssertGreaterThan(green.all.filter(isLit).count, 200)
    }

    func testTheGlowSurroundsOnlyTheLitLens() throws {
        let unlit = try RenderedPixels(RadarLightHarness(lamp: nil))
        for lit in RadarLamp.allCases {
            let pixels = try RenderedPixels(RadarLightHarness(lamp: lit))
            // Positive control: the glow is drawn around the lit lens, in its colour.
            let glow = try surround(of: lit, in: pixels)
            let bare = try surround(of: lit, in: unlit)
            XCTAssertGreaterThan(glow.chroma, bare.chroma + 0.04, "\(lit.name): a glow surrounds the lit lens")
            XCTAssertTrue(hasItsOwnHue(glow, lit), "\(lit.name): the glow has the lamp's colour, \(glow)")
            for lamp in RadarLamp.allCases where lamp != lit {
                // The whole neighbouring lens, and the housing around it, are exactly as
                // they are with no lamp lit: the glow ends before it.
                let middle = try center(of: lamp)
                let lens = RenderedPixels.mean(pixels.pixels(around: middle, to: 21))
                let lensUnlit = RenderedPixels.mean(unlit.pixels(around: middle, to: 21))
                XCTAssertLessThan(lens.distance(to: lensUnlit), 0.004, "\(lit.name) lit: no glow on the \(lamp.name) lens")
                XCTAssertLessThan(pixels.color(x: Int(middle.x * 2), y: Int(middle.y * 2)).distance(to: unlit.color(x: Int(middle.x * 2), y: Int(middle.y * 2))), 0.004, "\(lit.name) lit: the \(lamp.name) lens centre is untouched")
                let around = try surround(of: lamp, in: pixels)
                let aroundUnlit = try surround(of: lamp, in: unlit)
                XCTAssertLessThan(around.distance(to: aroundUnlit), 0.004, "\(lit.name) lit: no glow around the \(lamp.name) lens")
            }
        }
    }

    func testChangingTheLampInOneRendererLeavesOnlyTheNewLampLit() throws {
        let renderer = ImageRenderer(content: RadarLightHarness(lamp: .yellow))
        renderer.scale = 2
        let before = try RenderedPixels(image: renderer.cgImage, scale: 2)
        XCTAssertTrue(isLit(try face(of: .yellow, in: before)), "Yellow first")

        renderer.content = RadarLightHarness(lamp: .green)
        let after = try RenderedPixels(image: renderer.cgImage, scale: 2)
        XCTAssertTrue(isLit(try face(of: .green, in: after)), "The renderer drew the new state")
        XCTAssertTrue(isDim(try face(of: .yellow, in: after)), "The yellow lens is unlit again")
        XCTAssertTrue(isDim(try face(of: .red, in: after)))

        renderer.content = RadarLightHarness(lamp: nil)
        let unknown = try RenderedPixels(image: renderer.cgImage, scale: 2)
        XCTAssertEqual(unknown.all.filter(isLit).count, 0, "Unknown after green: no lens stays lit")
    }

    func testTheLightScalesAsOneUnit() throws {
        let scale: CGFloat = 1.25
        let pixels = try RenderedPixels(RadarTrafficLight(lamp: .red, scale: scale).background(radarNavy))
        XCTAssertEqual(pixels.width, Int(RadarLightLayout.housingWidth * scale * 2))
        XCTAssertEqual(pixels.height, Int(RadarLightLayout.housingHeight * scale * 2))
        // The lit lens is where the scaled housing's first well is.
        let first = RenderedPixels.mean(pixels.pixels(around: CGPoint(x: 48 * scale, y: (36 + 8) * scale), to: 7))
        XCTAssertTrue(isLit(first), "\(first)")
        let other = RenderedPixels.mean(pixels.pixels(around: CGPoint(x: 120 * scale, y: (36 + 8) * scale), to: 7))
        XCTAssertTrue(isDim(other), "\(other)")
    }
}

/// The scope as the screen draws it, at a fixed size on the radar's background: `RadarScope`
/// itself, so the picture goes through the range and progress layers the screen uses and the
/// scene those build, not through a scene a test made.
private struct RadarScopeHarness: View {
    static let size = CGSize(width: 360, height: 320)
    let presentation: RadarPresentation

    var body: some View {
        RadarScope(presentation: presentation, updateSeconds: 0)
            .frame(width: Self.size.width, height: Self.size.height)
            .background(radarNavy)
    }
}

/// The bare canvas with a scene a test hands it, for comparing with what the scope draws.
private struct RadarCanvasHarness: View {
    let scene: RadarScene

    var body: some View {
        RadarScopeCanvas(scene: scene)
            .frame(width: RadarScopeHarness.size.width, height: RadarScopeHarness.size.height)
            .background(radarNavy)
    }
}

/// Renders the radar scope the way the screen draws it and reads its colours (Traffic Radar
/// contract, section 4.5): the route is green, yellow and red by stretch while traffic is
/// known, and with unknown traffic it is gray, with no green and nothing saturated anywhere,
/// so unknown can never look clear.
///
/// The scenes are moments of the simulated drive. A congestion marker is a diamond in the
/// zone's own colour, which alone would satisfy a count of yellow or red pixels, so the
/// colour of a stretch of the route is read at moments with no marker in view: the vehicle
/// inside a zone, at a range the next zone lies beyond.
@MainActor
final class RadarScopePixelTests: XCTestCase {
    private func render(_ presentation: RadarPresentation) throws -> RenderedPixels {
        try RenderedPixels(RadarScopeHarness(presentation: presentation))
    }

    private func render(_ state: RadarPreviewState, range: Double = 25) throws -> RenderedPixels {
        try render(.preview(state, range: .fixed(range)))
    }

    /// The simulated drive, paused at a route mile with a fixed range.
    private func drive(atMiles miles: Double, range: Double) -> RadarPresentation {
        var simulation = RadarSimulation()
        simulation.setRangePreference(.fixed(range))
        simulation.scrub(toMiles: miles)
        return .simulation(simulation, autoRange: nil, voiceAlertsEnabled: false, canSpeakAlerts: false)
    }

    private nonisolated func isUnknownGray(_ color: RenderedColor) -> Bool {
        color.distance(to: RenderedColor(red: 0x8E / 255.0, green: 0x98 / 255.0, blue: 0xA8 / 255.0)) < 0.03
    }

    func testKnownTrafficDrawsTheRouteAndItsMarkersInThreeColours() throws {
        let colors = try render(.yellow).all
        XCTAssertGreaterThan(colors.filter(\.isGreen).count, 200, "Clear stretches are green")
        XCTAssertGreaterThan(colors.filter(\.isYellow).count, 100, "The moderate zone and its diamond are yellow")
        XCTAssertGreaterThan(colors.filter(\.isRed).count, 100, "The heavy zone and its diamond are red")
    }

    func testAModerateZoneUnderTheVehicleIsAYellowStretchOfTheRoute() throws {
        // Mile 9 is inside the moderate zone, miles 8.4 to 10.6. At 5 miles the heavy zone,
        // from mile 18.2, is out of range, so no diamond is in view: every yellow pixel is
        // the route.
        let presentation = drive(atMiles: 9, range: 5)
        XCTAssertEqual(presentation.lamp, .yellow)
        XCTAssertTrue(presentation.scene.markers.isEmpty, "No marker is in view")
        XCTAssertEqual(presentation.scene.runs.map(\.tone), [.moderate, .clear])
        let colors = try render(presentation).all
        XCTAssertGreaterThan(colors.filter(\.isYellow).count, 400, "The route under the vehicle is yellow")
        XCTAssertGreaterThan(colors.filter(\.isGreen).count, 400, "The route beyond the zone is green")
        XCTAssertEqual(colors.filter(\.isRed).count, 0, "Nothing in view is heavy")
    }

    func testAHeavyZoneUnderTheVehicleIsARedStretchOfTheRoute() throws {
        // Mile 19 is inside the heavy zone, miles 18.2 to 21, with nothing beyond it.
        let presentation = RadarPresentation.preview(.red, range: .fixed(5))
        XCTAssertEqual(presentation.lamp, .red)
        XCTAssertTrue(presentation.scene.markers.isEmpty, "No marker is in view")
        XCTAssertEqual(presentation.scene.runs.map(\.tone), [.heavy, .clear])
        let colors = try render(presentation).all
        XCTAssertGreaterThan(colors.filter(\.isRed).count, 400, "The route under the vehicle is red")
        XCTAssertGreaterThan(colors.filter(\.isGreen).count, 400, "The route beyond the zone is green")
        XCTAssertEqual(colors.filter(\.isYellow).count, 0, "Nothing in view is moderate")
    }

    func testAClearRouteIsGreenOnly() throws {
        let colors = try render(.green).all
        XCTAssertGreaterThan(colors.filter(\.isGreen).count, 200)
        XCTAssertEqual(colors.filter(\.isYellow).count, 0)
        XCTAssertEqual(colors.filter(\.isRed).count, 0)
    }

    func testUnknownTrafficDrawsAGrayRouteAndNoGreen() throws {
        let presentation = RadarPresentation.preview(.unknown, range: .fixed(25))
        XCTAssertNil(presentation.lamp, "The fixture is the unknown state")
        XCTAssertNotNil(presentation.route, "A route is there to draw")
        let colors = try render(presentation).all
        XCTAssertGreaterThan(colors.filter(isUnknownGray).count, 200, "Positive control: the gray route is drawn")
        XCTAssertEqual(colors.filter(\.isGreen).count, 0, "Unknown traffic is never green")
        XCTAssertEqual(colors.filter(\.isYellow).count, 0)
        XCTAssertEqual(colors.filter(\.isRed).count, 0)
        XCTAssertEqual(colors.filter { $0.chroma > 0.3 }.count, 0, "Nothing saturated anywhere in the scope")
    }

    func testTheScopeDrawsThePresentationsOwnSceneAndNoOther() throws {
        // The scope builds its scene itself, from the presentation's route, progress, range
        // and traffic. Pixel for pixel it is the scene the presentation describes, which is
        // the one the words and the scene tests are about.
        var moments = RadarPreviewState.allCases.flatMap { state in
            [25, 5].map { RadarPresentation.preview(state, range: .fixed($0)) }
        }
        moments.append(drive(atMiles: 9, range: 5))
        moments.append(drive(atMiles: 3, range: 10))
        for presentation in moments {
            let scope = try render(presentation)
            let canvas = try RenderedPixels(RadarCanvasHarness(scene: presentation.scene))
            XCTAssertEqual(scope.width, canvas.width)
            XCTAssertEqual(scope.height, canvas.height)
            let differing = zip(scope.all, canvas.all).filter { $0.distance(to: $1) > 0.02 }.count
            XCTAssertEqual(differing, 0, "Mile \(presentation.progressMiles), range \(presentation.rangeMiles), lamp \(String(describing: presentation.lamp))")
        }
        // Positive control: two different moments do differ, so the comparison can fail.
        let one = try render(.yellow)
        let other = try render(.red)
        XCTAssertGreaterThan(zip(one.all, other.all).filter { $0.distance(to: $1) > 0.02 }.count, 500)
    }

    func testTheArrowIsAtTheVehicleNearTheBottomCentre() throws {
        let pixels = try render(.unknown)
        let layout = RadarScopeLayout(size: RadarScopeHarness.size, arcLabelHeight: 13)
        XCTAssertEqual(layout.vehicle.x, RadarScopeHarness.size.width / 2)
        let arrow = pixels.pixels(around: layout.vehicle, to: 14).filter { $0.brightness > 0.85 && $0.chroma < 0.1 }
        XCTAssertGreaterThan(arrow.count, 150, "The white arrow is drawn at the vehicle")
        // Positive control for "white": the same count far from the vehicle finds none.
        let elsewhere = pixels.pixels(around: CGPoint(x: 60, y: 60), to: 14).filter { $0.brightness > 0.85 && $0.chroma < 0.1 }
        XCTAssertEqual(elsewhere.count, 0)
    }
}

/// The four lines of words on the radar's background, as rendered in a test.
private struct RadarReadingHarness: View {
    let reading: RadarReading

    var body: some View {
        RadarReadingBlock(reading: reading, spokenDescription: reading.accessibilityLabel)
            .frame(width: 360)
            .padding(16)
            .background(radarNavy)
    }
}

/// Renders the four lines of words and reads their colours: the distance line takes the lit
/// lamp's colour, and with unknown traffic no lamp colour is anywhere in the words, least of
/// all green.
@MainActor
final class RadarReadingPixelTests: XCTestCase {
    private func colors(_ reading: RadarReading) throws -> [RenderedColor] {
        try RenderedPixels(RadarReadingHarness(reading: reading)).all
    }

    func testTheDistanceLineTakesTheLitLampsColour() throws {
        let yellow = try colors(RadarPresentation.preview(.yellow).reading)
        XCTAssertGreaterThan(yellow.filter(\.isYellow).count, 100)
        XCTAssertEqual(yellow.filter(\.isGreen).count, 0)
        XCTAssertEqual(yellow.filter(\.isRed).count, 0)

        let red = try colors(RadarPresentation.preview(.red).reading)
        XCTAssertGreaterThan(red.filter(\.isRed).count, 100)
        XCTAssertEqual(red.filter(\.isGreen).count, 0)
        XCTAssertEqual(red.filter(\.isYellow).count, 0)

        let green = try colors(RadarPresentation.preview(.green).reading)
        XCTAssertGreaterThan(green.filter(\.isGreen).count, 100)
        XCTAssertEqual(green.filter(\.isYellow).count, 0)
        XCTAssertEqual(green.filter(\.isRed).count, 0)
    }

    func testUnknownTrafficHasNoLampColourInItsWords() throws {
        let unknown = RadarPresentation.preview(.unknown).reading
        XCTAssertNil(unknown.lamp)
        for reading in [unknown, RadarScreenText.closedReading(reason: nil)] {
            let pixels = try colors(reading)
            XCTAssertGreaterThan(pixels.filter { $0.brightness > 0.7 }.count, 500, "Positive control: the words are drawn")
            XCTAssertEqual(pixels.filter(\.isGreen).count, 0, "Unknown traffic is never green")
            XCTAssertEqual(pixels.filter(\.isYellow).count, 0)
            XCTAssertEqual(pixels.filter(\.isRed).count, 0)
            XCTAssertEqual(pixels.filter { $0.chroma > 0.3 }.count, 0, "Nothing saturated anywhere in the words")
        }
    }
}
