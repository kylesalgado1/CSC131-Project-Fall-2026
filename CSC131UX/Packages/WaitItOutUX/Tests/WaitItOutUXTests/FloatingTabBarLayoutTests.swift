import UIKit
import XCTest
@testable import WaitItOutUX

/// The floating tab bar's geometry: about three quarters of the width within its limits, three
/// equal tabs, a selection indicator inset evenly with concentric corners, touch targets of at
/// least 44 points, placement above the home indicator, and the space the screens keep clear.
/// The icons are template images of one size. `scripts/blender/build_navigation_assets.py`
/// reads the same constants when it models the icons and the bar.
final class FloatingTabBarLayoutTests: XCTestCase {
    // MARK: Width

    func testBarTakesThreeQuartersOfAPhoneWidth() {
        XCTAssertEqual(FloatingTabBarLayout(containerWidth: 390).width, 292.5, accuracy: 1e-9, "iPhone 17e")
        XCTAssertEqual(FloatingTabBarLayout(containerWidth: 393).width, 294.75, accuracy: 1e-9, "iPhone 17")
        XCTAssertEqual(FloatingTabBarLayout(containerWidth: 375).width, 281.25, accuracy: 1e-9, "iPhone SE")
    }

    func testBarStaysCompactOnWideScreens() {
        XCTAssertEqual(FloatingTabBarLayout(containerWidth: 820).width, FloatingTabBarLayout.maximumWidth, "iPad portrait")
        XCTAssertEqual(FloatingTabBarLayout(containerWidth: 844).width, FloatingTabBarLayout.maximumWidth, "iPhone landscape")
        XCTAssertEqual(FloatingTabBarLayout(containerWidth: 1366).width, FloatingTabBarLayout.maximumWidth, "Large iPad landscape")
    }

    func testNarrowContainersKeepTheMinimumThenTheMargins() {
        XCTAssertEqual(FloatingTabBarLayout(containerWidth: 320).width, FloatingTabBarLayout.minimumWidth, "75% of 320 is under the minimum")
        XCTAssertEqual(FloatingTabBarLayout(containerWidth: 280).width, 248, accuracy: 1e-9, "Never closer than 16 points to either side")
        XCTAssertEqual(FloatingTabBarLayout(containerWidth: 0).width, 0)
    }

    // MARK: Tabs and selection indicator

    func testTabsShareTheInnerWidthEqually() {
        let layout = FloatingTabBarLayout(containerWidth: 390)
        XCTAssertEqual(layout.tabCount, 3)
        XCTAssertEqual(layout.segmentWidth * 3 + 2 * FloatingTabBarLayout.indicatorInset, layout.width, accuracy: 1e-9)
        XCTAssertEqual(layout.segmentWidth, 94.1666, accuracy: 1e-3)
    }

    func testIndicatorIsInsetEvenlyWithConcentricCorners() {
        let layout = FloatingTabBarLayout(containerWidth: 390)
        let inset = FloatingTabBarLayout.indicatorInset
        XCTAssertEqual(layout.indicatorSize.height, FloatingTabBarLayout.height - 2 * inset, "Same gap above and below")
        XCTAssertEqual(layout.indicatorSize.width, layout.segmentWidth)
        XCTAssertEqual(layout.indicatorCornerRadius, FloatingTabBarLayout.cornerRadius - inset, "Inner radius = outer radius - inset")
        XCTAssertEqual(layout.indicatorOffset(at: 0), inset, "Same gap at the leading edge")
        XCTAssertEqual(layout.indicatorOffset(at: 2) + layout.indicatorSize.width, layout.width - inset, accuracy: 1e-9, "Same gap at the trailing edge")
        XCTAssertEqual(layout.indicatorOffset(at: 1) - layout.indicatorOffset(at: 0), layout.segmentWidth, accuracy: 1e-9)
    }

    func testIndicatorOffsetStaysInsideTheBar() {
        let layout = FloatingTabBarLayout(containerWidth: 390)
        XCTAssertEqual(layout.indicatorOffset(at: -1), layout.indicatorOffset(at: 0))
        XCTAssertEqual(layout.indicatorOffset(at: 7), layout.indicatorOffset(at: 2))
    }

    func testCornersAreModeratelyRoundedNotACapsule() {
        XCTAssertLessThan(FloatingTabBarLayout.cornerRadius, FloatingTabBarLayout.height / 2)
        XCTAssertGreaterThan(FloatingTabBarLayout.cornerRadius, FloatingTabBarLayout.height / 4)
    }

    func testEveryTabKeepsAnAccessibleTouchTarget() {
        for width in stride(from: CGFloat(280), through: 1366, by: 1) {
            let target = FloatingTabBarLayout(containerWidth: width).touchTarget
            XCTAssertGreaterThanOrEqual(target.width, FloatingTabBarLayout.minimumTouchTarget, "width \(width)")
            XCTAssertGreaterThanOrEqual(target.height, FloatingTabBarLayout.minimumTouchTarget, "width \(width)")
        }
    }

    func testAccessibilityFramesCoverTheWholeBarWithoutGaps() {
        // A hit test anywhere on the bar must find a tab, not the content scrolled behind it.
        for width in [CGFloat(280), 320, 375, 390, 393, 820, 1366] {
            let layout = FloatingTabBarLayout(containerWidth: width)
            let frames = TabBarAccessibility.elementFrames(count: layout.tabCount, layout: layout)
            XCTAssertEqual(frames.count, 3)
            XCTAssertEqual(frames.first?.minX ?? -1, 0, "width \(width)")
            XCTAssertEqual(frames.last?.maxX ?? -1, layout.width, accuracy: 1e-9, "width \(width)")
            for (left, right) in zip(frames, frames.dropFirst()) {
                XCTAssertEqual(left.maxX, right.minX, accuracy: 1e-9, "No gap or overlap between tabs at width \(width)")
            }
            for frame in frames {
                XCTAssertEqual(frame.minY, 0)
                XCTAssertEqual(frame.height, FloatingTabBarLayout.height)
                XCTAssertGreaterThanOrEqual(frame.width, FloatingTabBarLayout.minimumTouchTarget)
            }
        }
    }

    func testIconAndLabelFitInsideTheIndicator() {
        let stack = FloatingTabBarLayout.iconSize + FloatingTabBarLayout.iconLabelSpacing + FloatingTabBarLayout.labelFontSize * 1.3
        XCTAssertLessThanOrEqual(stack, FloatingTabBarLayout(containerWidth: 390).indicatorSize.height)
    }

    // MARK: Vertical placement

    func testBarSitsWhereTheSystemTabBarSatAboveTheHomeIndicator() {
        XCTAssertEqual(FloatingTabBarLayout.distanceFromBottomEdge(safeAreaBottom: 34), 22, "Face ID iPhone")
        XCTAssertEqual(FloatingTabBarLayout.distanceFromBottomEdge(safeAreaBottom: 20), 20, "iPad: clear of its home indicator")
        XCTAssertEqual(FloatingTabBarLayout.distanceFromBottomEdge(safeAreaBottom: 21), 20, "iPhone in landscape")
        XCTAssertEqual(FloatingTabBarLayout.distanceFromBottomEdge(safeAreaBottom: 0), 12, "Home button")
    }

    func testScreensKeepTheBarsSpaceClearAboveTheSafeArea() {
        // Content ends at the bar's top edge: 844 - 34 - 46 = 764 on iPhone 17e.
        XCTAssertEqual(FloatingTabBarLayout.reservedHeight(safeAreaBottom: 34), 46)
        XCTAssertEqual(FloatingTabBarLayout.reservedHeight(safeAreaBottom: 20), 58)
        XCTAssertEqual(FloatingTabBarLayout.reservedHeight(safeAreaBottom: 0), 70)
        for safeArea in [CGFloat(0), 20, 34] {
            let barTop = FloatingTabBarLayout.distanceFromBottomEdge(safeAreaBottom: safeArea) + FloatingTabBarLayout.height
            XCTAssertEqual(safeArea + FloatingTabBarLayout.reservedHeight(safeAreaBottom: safeArea), barTop + FloatingTabBarLayout.contentGap)
        }
    }

    // MARK: Icons

    func testEachTabHasItsOwnTemplateIcon() throws {
        let names = PrototypeTab.displayOrder.map(\.iconAssetName)
        XCTAssertEqual(names, ["TabMap", "TabCalendar", "TabSettings"])
        for name in names {
            let image = try XCTUnwrap(UIImage(named: name, in: .module, with: nil), name)
            XCTAssertEqual(image.size, CGSize(width: FloatingTabBarLayout.iconSize, height: FloatingTabBarLayout.iconSize), "\(name) fills the icon canvas")
            XCTAssertEqual(image.renderingMode, .alwaysTemplate, "\(name) is tinted like a symbol in light and dark")
        }
    }
}
