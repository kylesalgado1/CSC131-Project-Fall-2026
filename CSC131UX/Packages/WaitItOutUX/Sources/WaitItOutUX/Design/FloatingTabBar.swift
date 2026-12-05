import SwiftUI

/// Geometry of the floating tab bar. Pure values, so the proportions are tested and the Blender
/// build script (`scripts/blender/build_navigation_assets.py`) reads the same numbers from this
/// file when it models the proportion study and the icons.
///
/// The bar is a rounded rectangle about three quarters of the screen wide, with a smaller
/// rounded rectangle marking the selected tab. The selection indicator is inset from the bar
/// by the same distance on every side it touches, and its corners are concentric with the
/// bar's (inner radius = outer radius - inset).
public struct FloatingTabBarLayout: Equatable, Sendable {
    /// Share of the container width the bar takes before the limits below apply.
    public static let widthFraction: CGFloat = 0.75
    /// Upper limit, so an iPad or a phone in landscape keeps a compact bar.
    public static let maximumWidth: CGFloat = 400
    /// Lower limit: three tabs of (264 - 2 x 5) / 3, about 84.7 points each, close to twice
    /// the minimum touch target. Containers under 296 points narrow the bar further to keep the
    /// side margins (79.3-point tabs at 280).
    public static let minimumWidth: CGFloat = 264
    /// Never closer than this to the container's side edges.
    public static let sideMargin: CGFloat = 16
    public static let height: CGFloat = 58
    public static let cornerRadius: CGFloat = 20
    /// Gap between the bar's edge and the selection indicator.
    public static let indicatorInset: CGFloat = 5
    /// Icon canvas, in points. The exported icons fill this square, padding included.
    public static let iconSize: CGFloat = 26
    public static let iconLabelSpacing: CGFloat = 1
    public static let labelFontSize: CGFloat = 11
    /// How far the bar's bottom edge sits inside the bottom safe area on devices with a home
    /// indicator. 12 points leaves the bar 22 points above the screen edge on a 34-point safe
    /// area, where the system tab bar sat, clear of the home indicator.
    public static let safeAreaOverlap: CGFloat = 12
    /// Least distance between the bar and the screen's bottom edge on devices with a home
    /// indicator, which keeps the bar clear of it where the safe area is short (20 points on
    /// iPad, 21 on iPhone in landscape).
    public static let homeIndicatorClearance: CGFloat = 20
    /// Distance between the bar and the screen's bottom edge on devices without a bottom safe
    /// area (a home button).
    public static let bottomGapWithoutSafeArea: CGFloat = 12
    /// Space kept between the top of the bar and the screens' own content. None, as with the
    /// system tab bar: content ends at the bar's top edge and keeps its own margins.
    public static let contentGap: CGFloat = 0
    /// Apple's minimum touch target.
    public static let minimumTouchTarget: CGFloat = 44

    public let containerWidth: CGFloat
    public let tabCount: Int

    public init(containerWidth: CGFloat, tabCount: Int = PrototypeTab.displayOrder.count) {
        self.containerWidth = max(0, containerWidth)
        self.tabCount = max(1, tabCount)
    }

    /// 75% of the container, kept between the minimum and maximum widths and inside the side
    /// margins (the margins win on a container too narrow for the minimum).
    public var width: CGFloat {
        let preferred = min(max(containerWidth * Self.widthFraction, Self.minimumWidth), Self.maximumWidth)
        return max(0, min(preferred, containerWidth - 2 * Self.sideMargin))
    }

    /// Each tab's equal share of the space inside the indicator inset.
    public var segmentWidth: CGFloat {
        max(0, (width - 2 * Self.indicatorInset) / CGFloat(tabCount))
    }

    public var indicatorSize: CGSize {
        CGSize(width: segmentWidth, height: Self.height - 2 * Self.indicatorInset)
    }

    public var indicatorCornerRadius: CGFloat {
        Self.cornerRadius - Self.indicatorInset
    }

    /// Leading offset of the indicator inside the bar for the tab at `index`.
    public func indicatorOffset(at index: Int) -> CGFloat {
        Self.indicatorInset + CGFloat(min(max(index, 0), tabCount - 1)) * segmentWidth
    }

    /// Each tab's touch area: its whole segment, the full height of the bar.
    public var touchTarget: CGSize {
        CGSize(width: segmentWidth, height: Self.height)
    }

    /// Distance from the screen's bottom edge to the bar's bottom edge.
    public static func distanceFromBottomEdge(safeAreaBottom: CGFloat) -> CGFloat {
        guard safeAreaBottom > 0 else { return bottomGapWithoutSafeArea }
        return max(safeAreaBottom - safeAreaOverlap, homeIndicatorClearance)
    }

    /// Height the screens keep clear above their bottom safe area so their content ends
    /// `contentGap` above the bar, as it ended above the system tab bar.
    public static func reservedHeight(safeAreaBottom: CGFloat) -> CGFloat {
        max(0, distanceFromBottomEdge(safeAreaBottom: safeAreaBottom) + height + contentGap - safeAreaBottom)
    }
}

extension PrototypeTab {
    /// The tab's icon in the package's `Navigation` asset catalog: a template image modeled in
    /// Blender (`design/navigation/`), tinted like a system symbol.
    var iconAssetName: String {
        switch self {
        case .map: return "TabMap"
        case .calendar: return "TabCalendar"
        case .settings: return "TabSettings"
        }
    }
}

/// The floating tab bar drawn over the root `TabView`, whose own bar is hidden. Selection still
/// lives in `WaitItOutModel.selectedTab`; this view only shows and changes it.
///
/// For accessibility the drawn bar is hidden and `TabBarAccessibility` stands in for it: one
/// container with the tab bar trait holding one button per tab, labeled with the tab's title
/// and marked selected, as the system tab bar was.
@MainActor
struct FloatingTabBar: View {
    @Binding var selection: PrototypeTab
    let layout: FloatingTabBarLayout
    /// Called when the tab that is already selected is chosen again, by a tap or by VoiceOver.
    /// The system tab bar scrolled that tab back to its top.
    var onReselect: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tabs: [PrototypeTab] { PrototypeTab.displayOrder }

    private var selectedIndex: Int {
        tabs.firstIndex(of: selection) ?? 0
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FloatingTabBarLayout.cornerRadius, style: .continuous)
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: layout.indicatorCornerRadius, style: .continuous)
                // A system fill, so it adapts to light and dark appearance and to increased
                // contrast. The selection is drawn only by this shape and the tint.
                .fill(Color(uiColor: .secondarySystemFill))
                .frame(width: layout.indicatorSize.width, height: layout.indicatorSize.height)
                .offset(x: layout.indicatorOffset(at: selectedIndex))
                .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84), value: selectedIndex)
            HStack(spacing: 0) {
                ForEach(tabs) { tab in
                    item(tab)
                }
            }
            .padding(.horizontal, FloatingTabBarLayout.indicatorInset)
        }
        .frame(width: layout.width, height: FloatingTabBarLayout.height)
        .background {
            TabBarAccessibility(
                titles: tabs.map(\.title),
                selectedIndex: selectedIndex,
                layout: layout,
                select: { index in choose(tabs[index]) }
            )
        }
        .barBackground(shape)
        .contentShape(shape)
        // Icons and labels keep a fixed size, as the system tab bar's do. Each tab declares a
        // large content viewer item for a long press at accessibility text sizes (not yet seen
        // working; see design/navigation/README.md).
        .dynamicTypeSize(.large)
    }

    /// The color the system tab bar gave tabs that are not selected: the primary label color on
    /// the Liquid Glass bar, system gray before it.
    private static var unselectedStyle: AnyShapeStyle {
        if #available(iOS 26.0, *) {
            return AnyShapeStyle(.primary)
        }
        return AnyShapeStyle(Color(uiColor: .systemGray))
    }

    private func choose(_ tab: PrototypeTab) {
        if tab == selection {
            onReselect()
        } else {
            selection = tab
        }
    }

    private func item(_ tab: PrototypeTab) -> some View {
        let isSelected = tab == selection
        return Button {
            choose(tab)
        } label: {
            VStack(spacing: FloatingTabBarLayout.iconLabelSpacing) {
                Image(tab.iconAssetName, bundle: .module)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: FloatingTabBarLayout.iconSize, height: FloatingTabBarLayout.iconSize)
                Text(tab.title)
                    .font(.system(size: FloatingTabBarLayout.labelFontSize, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : Self.unselectedStyle)
            .frame(width: layout.touchTarget.width, height: layout.touchTarget.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer {
            Image(tab.iconAssetName, bundle: .module)
                .renderingMode(.template)
            Text(tab.title)
        }
        // VoiceOver and UI tests read the UIKit tab bar behind the buttons instead.
        .accessibilityHidden(true)
    }
}

private extension View {
    /// The material the system tab bar used: Liquid Glass where the system has it, the bar
    /// material (the system chrome blur) before that. No shadow or tint of its own.
    ///
    /// `#available` is checked when the app runs, so `glassEffect` also needs an SDK that has
    /// it: Swift 6.2 ships with Xcode 26 and the iOS 26 SDK. Older Xcode versions build the
    /// bar material only.
    @ViewBuilder
    func barBackground(_ shape: some Shape) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.bar, in: shape)
        }
        #else
        background(.bar, in: shape)
        #endif
    }
}

private struct FloatingTabBarPreview: View {
    @State private var selection: PrototypeTab = .map

    var body: some View {
        VStack {
            Spacer()
            FloatingTabBar(selection: $selection, layout: FloatingTabBarLayout(containerWidth: 393))
        }
        .frame(maxWidth: .infinity)
        .background(Color.teal.opacity(0.4))
    }
}

#Preview("Floating tab bar") {
    FloatingTabBarPreview()
}
