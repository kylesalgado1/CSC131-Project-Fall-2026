// swift-tools-version: 6.0
import PackageDescription

// Everything the app shows that can be tested without a screen: the schedule model, recurrence,
// calendar navigation, departures, persistence, and the TomTom REST clients. The SwiftUI views
// stay in the app target.
let package = Package(
    name: "WaitItOutCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "WaitItOutCore", targets: ["WaitItOutCore", "TomTomKit"]),
    ],
    targets: [
        .target(name: "TomTomKit"),
        .target(name: "WaitItOutCore", dependencies: ["TomTomKit"]),
        .testTarget(name: "TomTomKitTests", dependencies: ["TomTomKit"]),
        .testTarget(name: "WaitItOutCoreTests", dependencies: ["WaitItOutCore", "TomTomKit"]),
    ]
)
