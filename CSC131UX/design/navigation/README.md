# Floating tab bar: geometry and Blender assets

This folder holds the design sources for the app's bottom navigation: a compact floating bar
with a rounded selection indicator, and three custom tab icons modeled in Blender. Only the
icons' PNG exports ship in the app. The bar, the indicator, the labels and the touch targets
are native SwiftUI.

| File | What it is |
| --- | --- |
| `WaitItOutNavigation.blend` | Editable Blender 5.3 source: one collection per icon (`Icon_Map`, `Icon_Calendar`, `Icon_Settings`) with live Boolean cutters in `Cutters_*`, and `NavigationBar_Proportions`, the bar and indicator at the iPhone 17e width with live instances of the icons |
| `svg/TabMap.svg`, `svg/TabCalendar.svg`, `svg/TabSettings.svg` | Flat vector versions of the same outlines and tones (no bevel shading), 26 x 26 |
| `previews/icons.png` | The icons at 8x on light and dark, then the shipped 1x, 2x and 3x |
| `previews/bar-proportions@3x.png` | Blender render of the bar study (Blender's built-in font stands in for SF Pro) |
| `previews/metrics.txt` | Ink bounds, optical centers and coverage of each icon, and the bar's dimensions, measured from the renders |

The build script is `scripts/blender/build_navigation_assets.py`. The exported icons are in
`Packages/WaitItOutUX/Sources/WaitItOutUX/Resources/Navigation.xcassets/Tab*.imageset`.

## Rebuild

From the `CSC131UX` folder, with Blender 5.3 or newer (no add-ons; about 3 seconds):

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --factory-startup \
  --python scripts/blender/build_navigation_assets.py
```

The script rewrites the `.blend` file, the three imagesets, the SVGs and the previews. It reads
the bar's numbers from `FloatingTabBar.swift` (`FloatingTabBarLayout`), so a change there is
picked up on the next run. It stops with an error if a constant it needs is missing. End users
never need Blender: the app ships only the PNGs.

## Bar geometry

All values are points, from `FloatingTabBarLayout` (tested in `FloatingTabBarLayoutTests`).

| | Value | Why |
| --- | --- | --- |
| Width | 75% of the screen, at least 264, at most 400, at least 16 from each side | 292.5 on iPhone 17e (390). The maximum keeps the bar compact on iPad and in landscape |
| Height | 58 | The system bar on iPhone 17e was 62 |
| Corner radius | 20 | Moderately rounded: more than a quarter of the height, less than a capsule's 29 |
| Indicator inset | 5 on every side it touches | One gap all round: top, bottom, leading edge of the first tab, trailing edge of the last |
| Indicator | segment width x 48, radius 15 | Concentric with the bar: inner radius = outer radius - inset |
| Tabs | three equal segments of (width - 10) / 3 | 94.2 each on iPhone 17e. Each segment is the whole touch target, 94 x 58 |
| Icon | 26 x 26 canvas, 22 x 22 live area | Above an 11 pt semibold label, 1 pt apart |
| Bottom | safe area - 12, at least 20, with a home indicator: 22 on iPhone, 20 on iPad and in iPhone landscape; 12 without one | Where the system bar sat on iPhone, and clear of the home indicator where the safe area is short |
| Screens' content | ends at the bar's top edge | As with the system bar: the bar's space is added to the bottom safe area, and the map keeps drawing under the bar |

Compared with the system bar on iPhone 17e (273 x 62, capsule), the floating bar is 4 points
shorter and sits 3 points lower, so the Map keeps slightly more room. It is 20 points wider
(75% of the screen, as asked) with rounded-rectangle corners instead of capsule ends.

## Icon design

The three icons share one geometric language: rounded rectangles with concentric radii (the
same shapes as the bar and its indicator), a 0.9-point knockout gap wherever a raised part sits
on another, 0.32-point bevels, and the same two tones.

- **Map: folded map with an integrated route.** Three panels in a zigzag fold; the middle
  panel is folded back. A route is knocked out across all three and ends at a raised location
  pin with its own gap and hole.
- **Calendar: layered calendar with an integrated clock.** A back page offset behind a solid
  front page with knocked-out date cells and a header line, two raised binder rings, and a
  raised clock over the lower right corner with knocked-out hands.
- **Settings: three sliders with offset controls.** Each track is solid up to its knob and in
  the secondary tone after it. The knobs are raised rounded rectangles, not the circles of the
  system symbol, at three different offsets.

### How depth survives template tinting

The icons are template images: the app tints them like SF Symbols (the accent color when
selected, the primary color otherwise), so they follow light and dark appearance and increased
contrast. A template image keeps only alpha, so all depth is carried by alpha:

- 100% for primary surfaces and 55% for secondary ones: the folded-back panel, the back page,
  the inactive part of each track.
- Bevels turned away from a fixed top-left light drop to as little as 80%.
- 0% for knockouts: the route, the gaps around raised parts, the date cells, the clock hands.

The folded panel's tone is set so that, after the fold's own shading, it shows exactly the
shared 55%.

### Measured proportions (from `previews/metrics.txt`)

| Icon | Ink width | Ink height | Optical center | Coverage |
| --- | --- | --- | --- | --- |
| TabMap | 22.1 | 19.1 | 0.00, 0.00 | 41% |
| TabCalendar | 21.3 | 19.5 | +0.21, -0.06 | 36% |
| TabSettings | 22.1 | 19.3 | 0.00, 0.00 | 27% |

Every icon's ink is within 0.8 points of the 22-point live area's width, the three ink heights
agree within half a point, and each icon is optically centered within a quarter point. The Settings icon is lighter by nature (open
tracks). Its tracks and knobs were thickened from 22% coverage to 27%.

## Export settings

- **Camera.** Orthographic, looking straight down. `ortho_scale` 26 for the icons, so one
  Blender unit is one point.
- **Renderer.** Workbench with flat lighting. The color is a per-face attribute holding tone x
  shading, on a black world with the Standard view transform, saved as 32-bit linear EXR. Red
  is therefore exactly tone x coverage.
- **Sampling.** Rendered at 24 pixels per point (624 x 624), then box-filtered to 26, 52 and 78
  pixels. The script checks that the tone range is 0-1.
- **PNG.** 8-bit RGBA, black RGB, alpha as above. 26, 52 and 78 pixels square for 1x, 2x and
  3x, with 2 points of transparent padding.
- **Asset catalog.** One imageset per icon with `"template-rendering-intent": "template"`, the
  same layout as the existing `Vehicle.imageset`. Each icon is under 3 KB at 3x.
- **SVG.** Written from the same outlines. Knockouts become masks and tones become
  `fill-opacity`. There are no bevels, because SVG here is the flat vector reference.

## Integration decisions

- **The `TabView` stays.** It keeps each tab's state and `NavigationStack`, bound to
  `model.selectedTab` as before. Only the system bar is hidden (`.toolbar(.hidden, for:
  .tabBar)`), and `FloatingTabBar` is drawn over it in `WaitItOutRootView`.
- **Material and colors.** The bar uses the system tab bar's own material: Liquid Glass
  (`glassEffect(.regular)`) on iOS 26 and later, and the bar material (`Material.bar`, the
  system chrome blur) on iOS 17 and 18. It adds no shadow, gradient or glow. The indicator is a
  system fill (`secondarySystemFill`). The selected tab takes the tint, and the others the
  color the system bar gave them: the primary label color on iOS 26 and later, system gray
  before. The glass call is compiled only with Swift 6.2 (Xcode 26) or newer, because
  `#available` is a run-time check; an older Xcode builds the bar material alone.
- **Motion.** The indicator springs between tabs. With Reduce Motion it moves without
  animation.
- **Text size.** Icons and labels keep a fixed size at every text size, as the system bar's
  do. Each tab declares a large content viewer item (icon and title) for a long press at
  accessibility sizes; it was not seen working (see Limitations).
- **Safe area.** Each screen's content ends above the bar because `TabBarSafeArea` adds the
  bar's space to the tab bar controller's `additionalSafeAreaInsets`. That is how UIKit
  propagates the system bar's own height. SwiftUI's `safeAreaInset` and `safeAreaPadding` were
  tried first, on the tab content and on the `TabView`, but neither reaches the screens'
  navigation stacks. No screen file was changed.
- **Choosing the selected tab again.** It scrolls that tab back to its top, as the system bar
  did: `TabBarSafeArea` also hands the tab bar controller to a `TabBarLink`, which scrolls the
  selected tab's content scroll view (without animation under Reduce Motion). Tapping and
  VoiceOver's activate both do this. Checked against the system bar's behavior on the iPad
  simulator and covered by `LaunchNavigationUITests.testTappingTheSelectedTabScrollsItToTheTop`.
- **Keyboard.** The bar stays put when the keyboard opens, and the keyboard covers it as it
  covered the system bar.
- **Accessibility.** `TabBarAccessibility` stands in for the drawn bar. It is a UIKit container
  with the tab bar trait and the identifier `tabBar`, holding one element per tab labeled Map,
  Calendar or Settings, marked selected, which selects its tab when activated. The first and
  last tabs' frames reach the bar's ends across the 5-point indicator inset, so the three
  frames cover the whole bar and an accessibility hit test anywhere on it finds a tab. XCTest lists it
  as an element of type Other with three buttons, so the UI tests find it through
  `app.floatingTabBar` (`WaitItOutUXPrototypeUITests/TabBarQuery.swift`) instead of
  `app.tabBars`. SwiftUI's own `.isTabBar` trait was tried and dropped: on the buttons it
  turned each tab's icon and text into nested buttons of their own.
- **Hit testing behind the bar.** The first version left the 5-point strips at the bar's ends
  to no tab. An accessibility hit test there reached the row scrolled behind the bar, while a
  real tap there was taken by the bar. XCTest found such a strip as a row's hit point, so a
  scroll helper stopped early and its tap missed (`MapScenarioUITests` lost its Reset tap).
  With the frames covering the whole bar, XCTest only taps such a row where it is really
  visible, beside or below the bar. `TabBarAccessibility.elementFrames` is tested in
  `FloatingTabBarLayoutTests`.
- **React Native.** The team's React Native app at the repository root has no bottom tab bar,
  so no React or WebP assets were added.

## Limitations

- XCTest reports the bar as type Other, not TabBar. Neither SwiftUI's `.isTabBar` trait nor
  UIKit's `.tabBar` trait changed that in testing; only UIKit's own `UITabBar` was listed as a
  tab bar. Faking it would mean overriding private UIKit methods, so the UI tests query the
  identifier instead.
- VoiceOver's "tab, 1 of 3" phrasing comes from the tab bar trait on the container. It was not
  checked with VoiceOver running; the UI tests check the labels, the count, the order and the
  selected state. VoiceOver's touch exploration over the bar was not checked with VoiceOver
  either; XCTest's hit testing, which uses the same accessibility hit test, finds a tab
  anywhere on the bar.
- The large content viewer was not seen in the simulator, because it shows only while a finger
  is down. The bar fixes its own text size and its drawn buttons are hidden from
  accessibility, and either could keep the viewer from showing; it needs a check on a device.
- Over very busy or similarly colored map areas, the selected tab's tint on glass has less
  contrast in dark mode. The system bar used the same glass and tint.
- The bar study's labels use Blender's built-in font, not SF Pro. The app draws the real
  labels.
- Only iOS 27 simulators were available, so the iOS 17 and 18 path (bar material, gray
  unselected tabs) was compiled but not seen running. On those versions the system bar was 49
  points tall and clear over the map until content scrolled under it; the floating bar is 58
  points and always shows its material, because a floating shape needs a visible edge.
- No tab pushes a screen onto its navigation stack today, so "choose the selected tab again"
  only scrolls to the top. If a tab ever pushes, `TabBarLink` would also need to pop to the
  root, as the system bar did.
- On iPad the system bar was iPadOS's tab bar at the top of the screen, with text only. The
  floating bar puts the same bottom bar on iPad as on iPhone.
- The layout is left to right. The app is localized only in English; a right-to-left
  localization would need the indicator offset and the accessibility frames mirrored.
