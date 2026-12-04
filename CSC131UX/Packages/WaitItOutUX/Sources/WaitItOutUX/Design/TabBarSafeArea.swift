import SwiftUI
import UIKit

/// Reserves the floating tab bar's space at the bottom of every tab, the way the system tab bar
/// reserved its own: as an additional bottom safe area inset on the tab bar controller that
/// SwiftUI's `TabView` hosts its tabs in. It also hands that controller to a `TabBarLink`, so a
/// tap on the tab that is already selected can scroll it to the top, as the system bar did.
///
/// SwiftUI's `safeAreaInset` and `safeAreaPadding` cannot do this. Applied to a tab's content or
/// to the `TabView` itself, neither reaches the screens, whose content (each in its own
/// `NavigationStack`) kept running under the bar. UIKit passes this inset down to every tab's
/// navigation stack, so scroll views, the Map's panels and the Calendar's draft bar end above
/// the bar while the map keeps drawing underneath it.
///
/// Placed in a tab's background, it finds the enclosing tab bar controller and sets the inset
/// there. It changes nothing else, and nothing when no tab bar controller encloses it.
struct TabBarSafeArea: UIViewControllerRepresentable {
    let bottom: CGFloat
    let link: TabBarLink

    func makeUIViewController(context: Context) -> ReservationController {
        ReservationController()
    }

    func updateUIViewController(_ controller: ReservationController, context: Context) {
        controller.link = link
        controller.bottom = bottom
    }

    final class ReservationController: UIViewController {
        weak var link: TabBarLink?

        var bottom: CGFloat = 0 {
            didSet { apply() }
        }

        override func loadView() {
            let view = UIView()
            view.isUserInteractionEnabled = false
            view.isAccessibilityElement = false
            view.accessibilityElementsHidden = true
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        private func apply() {
            guard let tabBarController = enclosingTabBarController() else { return }
            link?.tabBarController = tabBarController
            if tabBarController.additionalSafeAreaInsets.bottom != bottom {
                tabBarController.additionalSafeAreaInsets.bottom = bottom
            }
        }

        private func enclosingTabBarController() -> UITabBarController? {
            var current: UIViewController? = parent
            while let controller = current {
                if let tabBarController = controller as? UITabBarController {
                    return tabBarController
                }
                current = controller.parent
            }
            return nil
        }
    }
}

/// The root view's handle on the tab bar controller behind its `TabView`, set by
/// `TabBarSafeArea`. The system tab bar scrolled a tab back to the top when its selected item
/// was tapped again; the floating bar asks for the same through `scrollSelectedTabToTop`.
@MainActor
final class TabBarLink {
    weak var tabBarController: UITabBarController?

    /// Scrolls the selected tab's main scroll view to its top: the one its view controllers
    /// report as their top content scroll view (the navigation bar's), else the first vertical
    /// scroll view in the tab. Does nothing when there is none or it is already at the top.
    func scrollSelectedTabToTop(animated: Bool) {
        guard let selected = tabBarController?.selectedViewController,
              let scrollView = Self.contentScrollView(in: selected) else { return }
        let top = CGPoint(x: scrollView.contentOffset.x, y: -scrollView.adjustedContentInset.top)
        guard scrollView.contentOffset.y > top.y else { return }
        scrollView.setContentOffset(top, animated: animated)
    }

    private static func contentScrollView(in root: UIViewController) -> UIScrollView? {
        var controllers: [UIViewController] = [root]
        while !controllers.isEmpty {
            let controller = controllers.removeFirst()
            if let scrollView = controller.contentScrollView(for: .top), scrollView.window != nil {
                return scrollView
            }
            controllers.append(contentsOf: controller.children)
        }
        return firstVerticalScrollView(in: root.view)
    }

    private static func firstVerticalScrollView(in root: UIView) -> UIScrollView? {
        var views: [UIView] = [root]
        while !views.isEmpty {
            let view = views.removeFirst()
            if let scrollView = view as? UIScrollView, !view.isHidden, scrollView.scrollsToTop,
               scrollView.contentSize.height > scrollView.bounds.height {
                return scrollView
            }
            views.append(contentsOf: view.subviews)
        }
        return nil
    }
}
