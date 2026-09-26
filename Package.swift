// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Daylight",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "Daylight", targets: ["Daylight"])
    ],
    targets: [
        .target(name: "DaylightCore"),
        .executableTarget(
            name: "Daylight",
            dependencies: ["DaylightCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "DaylightChecks",
            dependencies: ["DaylightCore"],
            path: "Tests/DaylightChecks",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
