// swift-tools-version: 6.0
// Only for running the Core tests on GitHub. The apps are built from Budgie.xcodeproj.
import PackageDescription

let package = Package(
    name: "BudgieCore",
    targets: [
        .target(name: "BudgieCore", path: "Core"),
        .testTarget(name: "CoreTests", dependencies: ["BudgieCore"], path: "CoreTests"),
    ]
)
