import SwiftUI
import XCTest

/// One colour read from a rendered view, each channel from 0 to 1.
struct RenderedColor: Equatable {
    let red: Double
    let green: Double
    let blue: Double

    /// The strongest channel: how bright the colour is.
    var brightness: Double {
        max(red, green, blue)
    }

    /// The spread between the strongest and the weakest channel: how coloured it is. A gray
    /// has none.
    var chroma: Double {
        max(red, green, blue) - min(red, green, blue)
    }

    /// The hue in degrees, 0 up to but excluding 360, or `nil` for a gray.
    var hue: Double? {
        let top = brightness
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

    /// True when the hue lies between two angles, for a colour with at least `minimumChroma`.
    func hasHue(from low: Double, to high: Double, minimumChroma: Double = 0.3) -> Bool {
        guard chroma >= minimumChroma, let hue else { return false }
        return hue >= low && hue <= high
    }

    /// A clearly red pixel: #EF4444 has a hue of 0 degrees.
    var isRed: Bool {
        hasHue(from: 0, to: 15) || hasHue(from: 345, to: 360)
    }

    /// A clearly yellow pixel: #EAB308 has a hue of about 45 degrees.
    var isYellow: Bool {
        hasHue(from: 35, to: 70)
    }

    /// A clearly green pixel: #22C55E has a hue of about 142 degrees.
    var isGreen: Bool {
        hasHue(from: 120, to: 165)
    }

    /// The largest difference in any one channel.
    func distance(to other: RenderedColor) -> Double {
        max(abs(red - other.red), abs(green - other.green), abs(blue - other.blue))
    }
}

/// A view rendered with `ImageRenderer` into an sRGB bitmap, read back in points. Static
/// frames only: what is drawn in a state, not how a change is timed on a device.
@MainActor
struct RenderedPixels {
    /// Pixels per point.
    let scale: Double
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    /// Renders `view` at its own size. The view should bring an opaque background; anything
    /// left transparent is read over black.
    init<Content: View>(_ view: Content, scale: CGFloat = 2) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        try self.init(image: renderer.cgImage, scale: scale)
    }

    /// Reads an image a renderer produced at `scale` pixels per point, so one renderer can be
    /// given a second state and read again.
    init(image: CGImage?, scale: CGFloat) throws {
        let image = try XCTUnwrap(image, "The renderer produced no image")
        let pixelWidth = image.width
        let pixelHeight = image.height
        var buffer = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let drawn: Bool = buffer.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress,
                width: pixelWidth,
                height: pixelHeight,
                bitsPerComponent: 8,
                bytesPerRow: pixelWidth * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }
            context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            context.draw(image, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
            return true
        }
        XCTAssertTrue(drawn, "The rendered view was drawn into a bitmap")
        self.scale = Double(scale)
        width = pixelWidth
        height = pixelHeight
        bytes = buffer
    }

    /// The pixel in column `x`, row `y`, counted from the top-left corner.
    func color(x: Int, y: Int) -> RenderedColor {
        let index = (min(max(y, 0), height - 1) * width + min(max(x, 0), width - 1)) * 4
        return RenderedColor(red: Double(bytes[index]) / 255, green: Double(bytes[index + 1]) / 255, blue: Double(bytes[index + 2]) / 255)
    }

    /// Every pixel, row by row.
    var all: [RenderedColor] {
        (0..<height).flatMap { y in (0..<width).map { x in color(x: x, y: y) } }
    }

    /// The pixels whose centres lie from `inner` up to `outer` points from `center`, which is
    /// in points from the top-left corner. An `inner` of 0 gives a disc.
    func pixels(around center: CGPoint, from inner: Double = 0, to outer: Double) -> [RenderedColor] {
        let centerX = Double(center.x) * scale
        let centerY = Double(center.y) * scale
        let reach = outer * scale
        var found: [RenderedColor] = []
        let firstRow = max(0, Int(centerY - reach))
        let lastRow = min(height - 1, Int(centerY + reach) + 1)
        let firstColumn = max(0, Int(centerX - reach))
        let lastColumn = min(width - 1, Int(centerX + reach) + 1)
        guard firstRow <= lastRow, firstColumn <= lastColumn else { return [] }
        for y in firstRow...lastRow {
            for x in firstColumn...lastColumn {
                let distance = ((Double(x) + 0.5 - centerX) * (Double(x) + 0.5 - centerX) + (Double(y) + 0.5 - centerY) * (Double(y) + 0.5 - centerY)).squareRoot()
                if distance >= inner * scale, distance <= reach {
                    found.append(color(x: x, y: y))
                }
            }
        }
        return found
    }

    /// The average colour of some pixels, or black for none.
    static func mean(_ colors: [RenderedColor]) -> RenderedColor {
        guard !colors.isEmpty else { return RenderedColor(red: 0, green: 0, blue: 0) }
        let count = Double(colors.count)
        return RenderedColor(
            red: colors.map(\.red).reduce(0, +) / count,
            green: colors.map(\.green).reduce(0, +) / count,
            blue: colors.map(\.blue).reduce(0, +) / count
        )
    }
}
