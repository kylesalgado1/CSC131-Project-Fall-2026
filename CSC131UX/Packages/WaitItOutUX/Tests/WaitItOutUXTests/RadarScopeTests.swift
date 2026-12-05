import SwiftUI
import XCTest
@testable import WaitItOutUX

/// The radar screen's colours as plain numbers, and the scope's rule for when a picture is
/// moved to and when it is shown at once. No rendering: `RadarPixelTests` reads what is drawn.
@MainActor
final class RadarScopeTests: XCTestCase {
    // MARK: Colours

    /// A colour's sRGB channels, each from 0 to 1.
    private func channels(_ color: Color) -> RenderedColor {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        XCTAssertTrue(UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(alpha, 1, accuracy: 0.001)
        return RenderedColor(red: Double(red), green: Double(green), blue: Double(blue))
    }

    private func channels(hex: UInt32) -> RenderedColor {
        RenderedColor(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    private func assertColor(_ color: Color, isHex hex: UInt32, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertLessThan(channels(color).distance(to: channels(hex: hex)), 0.005, message, file: file, line: line)
    }

    func testAStretchOfTheRouteHasTheColourOfItsTraffic() {
        assertColor(RadarPalette.color(for: RadarScene.Tone.clear), isHex: 0x22C55E, "Clear is green")
        assertColor(RadarPalette.color(for: RadarScene.Tone.moderate), isHex: 0xEAB308, "Moderate is yellow")
        assertColor(RadarPalette.color(for: RadarScene.Tone.heavy), isHex: 0xEF4444, "Heavy is red")
        assertColor(RadarPalette.color(for: RadarScene.Tone.unknown), isHex: 0x8E98A8, "Unknown is gray")
        let unknown = channels(RadarPalette.color(for: RadarScene.Tone.unknown))
        XCTAssertLessThan(unknown.chroma, 0.15, "The gray of unknown traffic is no colour of its own")
        XCTAssertFalse(unknown.isGreen)
    }

    func testAMarkerHasTheColourOfItsSeverity() {
        assertColor(RadarPalette.color(for: CongestionSeverity.moderate), isHex: 0xEAB308, "Moderate is yellow")
        assertColor(RadarPalette.color(for: CongestionSeverity.heavy), isHex: 0xEF4444, "Heavy is red")
    }

    func testTheDistanceLineHasTheLitLampsColourAndIsGrayWithNoLamp() {
        assertColor(RadarPalette.distanceColor(for: .red), isHex: 0xEF4444, "Red lamp")
        assertColor(RadarPalette.distanceColor(for: .yellow), isHex: 0xEAB308, "Yellow lamp")
        assertColor(RadarPalette.distanceColor(for: .green), isHex: 0x22C55E, "Green lamp")
        assertColor(RadarPalette.distanceColor(for: nil), isHex: 0xD5DAE2, "No lamp: the neutral light gray")
        let none = channels(RadarPalette.distanceColor(for: nil))
        XCTAssertLessThan(none.chroma, 0.1, "With no lamp lit the line has no lamp's colour")
        for lamp in RadarLamp.allCases {
            XCTAssertGreaterThan(none.distance(to: channels(RadarPalette.distanceColor(for: lamp))), 0.2, "Not the \(lamp.name) lamp's colour")
        }
    }

    // MARK: Moving to a picture, or showing it at once

    /// A real drive placed at a route mile, or not placed, on the simulated main route.
    private func live(atMiles miles: Double?, route: RadarRoute? = RadarSimulation.mainRoute) -> RadarPresentation {
        .live(
            route: route,
            progressMiles: miles,
            speedMph: miles == nil ? nil : 60,
            reasons: [],
            congestion: RouteCongestion(zones: RadarSimulation.mainZones, checkedAt: Date(timeIntervalSince1970: 0), origin: .tomTom),
            rangePreference: .fixed(25),
            autoRange: nil,
            voiceAlertsEnabled: false,
            canSpeakAlerts: false
        )
    }

    func testOpeningInTheMiddleOfTheRouteShowsThePictureAtOnce() {
        let memory = RadarScopeMemory()
        // Before the first fix nothing is drawn; the first picture of all has nothing to move from.
        let waiting = live(atMiles: nil)
        XCTAssertNil(waiting.route)
        XCTAssertTrue(memory.showsAtOnce(waiting))
        // The first fix places the vehicle at mile 12: the route appears there. Moving to it
        // from mile 0 would draw the zone at mile 8.4, which is already behind the vehicle.
        let placed = live(atMiles: 12)
        XCTAssertNotNil(placed.route)
        XCTAssertTrue(memory.showsAtOnce(placed), "The route appears where the vehicle is; it is not driven to from mile 0")
        XCTAssertTrue(memory.showsAtOnce(placed), "Building the same picture again gives the same answer")
        XCTAssertTrue(memory.showsAtOnce(placed))
    }

    func testDrivingMovesThePictureAndAJumpReplacesIt() {
        let memory = RadarScopeMemory()
        XCTAssertTrue(memory.showsAtOnce(live(atMiles: 12)))
        // One second at 60 miles per hour.
        let next = live(atMiles: 12.017)
        XCTAssertFalse(memory.showsAtOnce(next), "An ordinary step is moved to")
        XCTAssertFalse(memory.showsAtOnce(next), "Building the same picture again gives the same answer")
        XCTAssertFalse(memory.showsAtOnce(live(atMiles: 12.2)), "A quarter of a mile or less is still driving")
        XCTAssertTrue(memory.showsAtOnce(live(atMiles: 12.5)), "0.3 miles in one update is a jump")
        XCTAssertFalse(memory.showsAtOnce(live(atMiles: 12.52)), "After the jump the picture moves again")
        XCTAssertTrue(memory.showsAtOnce(live(atMiles: 3)), "So is a jump back")
    }

    func testAnotherRouteOrAnotherKindOfSessionReplacesThePicture() {
        let memory = RadarScopeMemory()
        XCTAssertTrue(memory.showsAtOnce(live(atMiles: 2)))
        XCTAssertFalse(memory.showsAtOnce(live(atMiles: 2.01)))
        XCTAssertTrue(memory.showsAtOnce(live(atMiles: 2.02, route: RadarSimulation.recalculatedRoute)), "A new path is shown at once")
        XCTAssertFalse(memory.showsAtOnce(live(atMiles: 2.03, route: RadarSimulation.recalculatedRoute)))
        // After a silence the vehicle is not placed and nothing is drawn; that, and the route
        // coming back, are both shown at once.
        XCTAssertTrue(memory.showsAtOnce(live(atMiles: nil, route: RadarSimulation.recalculatedRoute)))
        XCTAssertTrue(memory.showsAtOnce(live(atMiles: 2.04, route: RadarSimulation.recalculatedRoute)))
        XCTAssertTrue(memory.showsAtOnce(RadarPresentation.preview(.yellow)), "The simulated drive is another picture")
    }

    func testAPictureThatReplacesTheOneBeforeIsNeitherMovedNorEased() {
        XCTAssertNil(RadarScope.movement(replacesPicture: true, reduceMotion: false, updateSeconds: 1))
        XCTAssertNil(RadarScope.rangeChange(replacesPicture: true, reduceMotion: false))
        XCTAssertEqual(RadarScope.movement(replacesPicture: false, reduceMotion: false, updateSeconds: 1), .linear(duration: 1))
        XCTAssertEqual(RadarScope.movement(replacesPicture: false, reduceMotion: false, updateSeconds: 0.1), .linear(duration: 0.1))
        XCTAssertEqual(RadarScope.rangeChange(replacesPicture: false, reduceMotion: false), .easeInOut(duration: 0.6))
        // Reduce Motion, and no time to move in: at once as before.
        XCTAssertNil(RadarScope.movement(replacesPicture: false, reduceMotion: true, updateSeconds: 1))
        XCTAssertNil(RadarScope.rangeChange(replacesPicture: false, reduceMotion: true))
        XCTAssertNil(RadarScope.movement(replacesPicture: false, reduceMotion: false, updateSeconds: 0))
    }
}
