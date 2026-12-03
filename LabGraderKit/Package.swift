// swift-tools-version: 6.2
import PackageDescription

// The app's data model and logic, kept separate from the user interface so it
// can be tested with `swift test` without opening the app.
let package = Package(
    name: "LabGraderKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "LabGraderKit", targets: ["LabGraderKit"])
    ],
    targets: [
        .target(name: "LabGraderKit"),
        .testTarget(name: "LabGraderKitTests", dependencies: ["LabGraderKit"],
                    resources: [.copy("Fixtures")]),
    ]
)
