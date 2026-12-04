import XCTest

extension XCUIApplication {
    /// The app's floating tab bar, found by `AccessibilityID.tabBar` ("tabBar"). It holds exactly
    /// three buttons, labeled Map, Calendar, and Settings, and the selected one reports
    /// `isSelected`, as the system tab bar did. XCTest lists it as an element of type Other
    /// rather than a tab bar: it takes that type only from UIKit's own tab bar class.
    var floatingTabBar: XCUIElement {
        otherElements["tabBar"]
    }
}
