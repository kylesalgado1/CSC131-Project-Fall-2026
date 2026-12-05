import SwiftUI
import UIKit

/// The floating tab bar's accessibility, in UIKit: one container with the tab bar trait that
/// holds one element per tab, as the system tab bar did. VoiceOver reads each as "Map, tab,
/// 1 of 3", and UI tests find the bar by `AccessibilityID.tabBar` with exactly three buttons.
/// SwiftUI's `.isTabBar` trait was tried first: every part of each tab (its text, its icon, the
/// selection indicator) became a button of its own. Neither way makes XCTest list the bar as a
/// tab bar; it reserves that type for UIKit's own tab bar class.
///
/// It sits behind the bar's SwiftUI buttons, which take the touches. Its elements cover the
/// same segments as those buttons, so a tap on an element's frame lands on its button, and
/// VoiceOver's activate selects the tab directly.
struct TabBarAccessibility: UIViewRepresentable {
    let titles: [String]
    let selectedIndex: Int
    let layout: FloatingTabBarLayout
    let select: @MainActor (Int) -> Void

    func makeUIView(context: Context) -> TabBarAccessibilityView {
        TabBarAccessibilityView()
    }

    func updateUIView(_ view: TabBarAccessibilityView, context: Context) {
        let frames = Self.elementFrames(count: titles.count, layout: layout)
        view.update(titles: titles, selectedIndex: selectedIndex, frames: frames, select: select)
    }

    /// Each tab's frame in the bar: its segment, with the first and last tabs reaching the bar's
    /// leading and trailing edges across the indicator inset. Together they cover the whole bar,
    /// so an accessibility hit test anywhere on it (VoiceOver touch exploration, XCTest) finds a
    /// tab and never the content scrolled behind the bar. Without this, the 5-point strips at
    /// the bar's ends belonged to nothing, and a hit test there reached the row underneath while
    /// a tap there was taken by the bar.
    static func elementFrames(count: Int, layout: FloatingTabBarLayout) -> [CGRect] {
        (0..<max(0, count)).map { index in
            var frame = CGRect(
                x: layout.indicatorOffset(at: index),
                y: 0,
                width: layout.touchTarget.width,
                height: layout.touchTarget.height
            )
            if index == 0 {
                frame.size.width += frame.minX
                frame.origin.x = 0
            }
            if index == count - 1 {
                frame.size.width = layout.width - frame.minX
            }
            return frame
        }
    }
}

final class TabBarAccessibilityView: UIView {
    private var tabElements: [TabElement] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    private func configure() {
        backgroundColor = .clear
        isAccessibilityElement = false
        accessibilityTraits = .tabBar
        accessibilityIdentifier = AccessibilityID.tabBar
    }

    func update(titles: [String], selectedIndex: Int, frames: [CGRect], select: @escaping @MainActor (Int) -> Void) {
        if tabElements.count != titles.count {
            tabElements = titles.indices.map { _ in TabElement(accessibilityContainer: self) }
        }
        for (index, element) in tabElements.enumerated() {
            element.accessibilityLabel = titles[index]
            element.accessibilityTraits = index == selectedIndex ? [.button, .selected] : .button
            element.accessibilityFrameInContainerSpace = index < frames.count ? frames[index] : .zero
            element.activate = { select(index) }
        }
    }

    override var accessibilityElements: [Any]? {
        get { tabElements }
        set { _ = newValue }
    }

    /// One tab. Activating it (VoiceOver double tap) selects the tab.
    final class TabElement: UIAccessibilityElement {
        var activate: @MainActor () -> Void = {}

        override func accessibilityActivate() -> Bool {
            activate()
            return true
        }
    }
}
