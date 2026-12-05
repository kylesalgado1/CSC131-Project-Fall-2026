import XCTest
@testable import WaitItOutUX

/// Traffic Radar contract, section 4.3: the three lamps, left to right red, yellow, green, in
/// the existing lighting colours.
final class RadarLampTests: XCTestCase {
    func testTheLampsRunRedYellowGreenFromTheLeft() {
        XCTAssertEqual(RadarLamp.allCases, [.red, .yellow, .green])
        XCTAssertEqual(RadarLamp.allCases.count, RadarLightLayout.lensCenters.count, "One lens well per lamp")
    }

    func testTheLampColoursAreTheLightingColours() {
        XCTAssertEqual(RadarLamp.red.tint, .red)
        XCTAssertEqual(RadarLamp.yellow.tint, .yellow)
        XCTAssertEqual(RadarLamp.green.tint, .green)
        XCTAssertEqual(RadarLamp.red.tint.hex, 0xEF4444)
        XCTAssertEqual(RadarLamp.yellow.tint.hex, 0xEAB308)
        XCTAssertEqual(RadarLamp.green.tint.hex, 0x22C55E)
    }

    func testEveryLampHasItsNameInWords() {
        XCTAssertEqual(RadarLamp.allCases.map(\.name), ["red", "yellow", "green"])
    }

    func testTheSeverityChoosesTheLamp() {
        XCTAssertEqual(RadarLamp.lamp(for: .heavy), .red)
        XCTAssertEqual(RadarLamp.lamp(for: .moderate), .yellow)
        for severity in CongestionSeverity.allCases {
            XCTAssertNotEqual(RadarLamp.lamp(for: severity), .green, "A zone never lights green")
            XCTAssertEqual(RadarLamp.lamp(for: severity).tint, severity.tint, "The lamp and the route stretch share a colour")
        }
    }
}
