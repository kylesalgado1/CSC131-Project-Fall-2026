import SwiftUI
import XCTest
@testable import WaitItOutUX

/// The departure indicator on an opaque white card, as rendered in a test. One renderer is
/// given prepare and then leave as its content, so the same view hierarchy is updated.
private struct SignalHarness: View {
    let signal: DepartureSignal

    var body: some View {
        DepartureSignalIndicator(signal: signal)
            .padding(12)
            .background(Color.white)
            .environment(\.colorScheme, .light)
    }
}

/// Renders the lit indicators with `ImageRenderer` and reads every pixel. Static frames only:
/// they show that every lit part reads the one tint (no yellow anywhere in a green state, also
/// right after the same view showed prepare), not the timing of the swap on a device. Yellow is
/// told by hue, not brightness, so a faint glow or shadow blended into the white card still
/// counts. The prepare render is the positive control: the detector must find its yellow in
/// the faint glow outside the ring, not only in the saturated ring and hands.
@MainActor
final class LitIndicatorPixelTests: XCTestCase {
    /// Space around the indicator in every render, in points.
    private static let padding: CGFloat = 12
    private static let scale: CGFloat = 2

    private struct RGB {
        let red: Double
        let green: Double
        let blue: Double
        /// Distance from the image centre, in pixels.
        let radius: Double

        var chroma: Double {
            max(red, green, blue) - min(red, green, blue)
        }

        /// The hue in degrees, 0 up to but excluding 360, or `nil` for a gray.
        var hue: Double? {
            let top = max(red, green, blue)
            let delta = chroma
            guard delta > 0 else { return nil }
            var degrees: Double
            if top == red {
                degrees = 60 * ((green - blue) / delta)
            } else if top == green {
                degrees = 60 * ((blue - red) / delta + 2)
            } else {
                degrees = 60 * ((red - green) / delta + 4)
            }
            if degrees < 0 { degrees += 360 }
            return degrees
        }

        /// Any yellow, however faint: a visible colour (chroma above 0.05) with a yellow hue.
        /// #EAB308 is about 45 degrees and keeps that hue when blended with white;
        /// #22C55E is about 142 degrees and #EF4444 is 0.
        var isYellow: Bool {
            guard chroma > 0.05, let hue else { return false }
            return hue >= 35 && hue <= 70
        }

        /// A faint yellow, as in the glow and the ring's shadow over the white card.
        var isFaintYellow: Bool {
            isYellow && chroma < 0.3
        }

        var isGreen: Bool {
            guard chroma > 0.05, let hue else { return false }
            return hue >= 120 && hue <= 165
        }

        /// Any clearly coloured pixel; neutral gray has none.
        var isSaturated: Bool {
            max(red, green, blue) - min(red, green, blue) > 0.3
        }
    }

    /// The image redrawn into an sRGB RGBA8 bitmap of known layout over opaque white.
    private func pixels(of image: CGImage?) throws -> [RGB] {
        let image = try XCTUnwrap(image, "The renderer produced no image")
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        XCTAssertTrue(drawn)
        let centerX = Double(width) / 2
        let centerY = Double(height) / 2
        return stride(from: 0, to: bytes.count, by: 4).map { index in
            let pixel = index / 4
            let x = Double(pixel % width) + 0.5
            let y = Double(pixel / width) + 0.5
            return RGB(
                red: Double(bytes[index]) / 255,
                green: Double(bytes[index + 1]) / 255,
                blue: Double(bytes[index + 2]) / 255,
                radius: ((x - centerX) * (x - centerX) + (y - centerY) * (y - centerY)).squareRoot()
            )
        }
    }

    /// Pixels outside the departure ring, where only the outer glow and the ring's shadow
    /// draw. The ring is a circle filling the indicator, which sits inside `padding`.
    private func outsideRing(_ pixels: [RGB], imageWidth: Int) -> [RGB] {
        let ringRadius = Double(imageWidth) / 2 - Double(Self.padding * Self.scale)
        return pixels.filter { $0.radius > ringRadius + 2 }
    }

    private func render<Content: View>(_ view: Content) throws -> [RGB] {
        try renderWithWidth(view).pixels
    }

    private func renderWithWidth<Content: View>(_ view: Content) throws -> (pixels: [RGB], width: Int) {
        let renderer = ImageRenderer(content: view.padding(Self.padding).background(Color.white).environment(\.colorScheme, .light))
        renderer.scale = Self.scale
        let image = renderer.cgImage
        return (try pixels(of: image), image?.width ?? 0)
    }

    func testTheDetectorFindsThePrepareYellow() throws {
        let (prepare, width) = try renderWithWidth(DepartureSignalIndicator(signal: .prepare))
        XCTAssertGreaterThan(prepare.filter(\.isYellow).count, 20, "Positive control: the yellow ring and hands are seen")
        let glow = outsideRing(prepare, imageWidth: width)
        XCTAssertGreaterThan(glow.count, 0, "The region outside the ring exists")
        XCTAssertGreaterThan(glow.filter(\.isFaintYellow).count, 0, "Positive control: the faint glow and shadow outside the ring are seen as yellow")
        let moderate = try render(TrafficLightIndicator(level: .moderate))
        XCTAssertGreaterThan(moderate.filter(\.isYellow).count, 10, "Positive control: the lit middle lamp")
    }

    func testTheLeaveIndicatorHasNoYellowPixel() throws {
        let leave = try render(DepartureSignalIndicator(signal: .leave))
        XCTAssertEqual(leave.filter(\.isYellow).count, 0)
        XCTAssertGreaterThan(leave.filter(\.isGreen).count, 20, "The green itself is drawn")
        let light = try render(TrafficLightIndicator(level: .light))
        XCTAssertEqual(light.filter(\.isYellow).count, 0)
        XCTAssertGreaterThan(light.filter(\.isGreen).count, 10)
    }

    func testPrepareThenLeaveInTheSameViewLeavesNoYellow() throws {
        let renderer = ImageRenderer(content: SignalHarness(signal: .prepare))
        renderer.scale = Self.scale
        let first = renderer.cgImage
        let before = try pixels(of: first)
        XCTAssertGreaterThan(before.filter(\.isYellow).count, 20, "Prepare first")
        XCTAssertGreaterThan(outsideRing(before, imageWidth: first?.width ?? 0).filter(\.isFaintYellow).count, 0, "Including its faint glow")

        renderer.content = SignalHarness(signal: .leave)
        let after = try pixels(of: renderer.cgImage)
        XCTAssertGreaterThan(after.filter(\.isGreen).count, 20, "The renderer drew the new state")
        XCTAssertEqual(after.filter(\.isYellow).count, 0, "No yellow pixel remains after prepare becomes leave")
    }

    func testNeutralIndicatorsAreGray() throws {
        for signal in [DepartureSignal.neutral(.checking), .neutral(.outOfDate), .neutral(.unavailable)] {
            let neutral = try render(DepartureSignalIndicator(signal: signal))
            XCTAssertEqual(neutral.filter(\.isSaturated).count, 0, "\(signal)")
        }
        let traffic = try render(TrafficLightIndicator(level: nil))
        XCTAssertEqual(traffic.filter(\.isSaturated).count, 0, "All three lamps unlit")
    }
}
