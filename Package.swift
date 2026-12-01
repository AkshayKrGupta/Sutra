// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Sutra",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "SutraCore", targets: ["SutraCore"]),
        .library(name: "SutraConfiguration", targets: ["SutraConfiguration"]),
        .library(name: "SutraIPC", targets: ["SutraIPC"]),
        .executable(name: "sutra", targets: ["sutra"]),
        .executable(name: "SutraBackground", targets: ["SutraBackground"]),
    ],
    targets: [
        .target(
            name: "SutraCore",
            path: "Packages/SutraCore"
        ),
        .target(
            name: "SutraConfiguration",
            dependencies: ["SutraCore"],
            path: "Packages/SutraConfiguration"
        ),
        .target(
            name: "SutraIPC",
            dependencies: ["SutraCore"],
            path: "Packages/SutraIPC"
        ),
        .executableTarget(
            name: "sutra",
            dependencies: ["SutraCore", "SutraConfiguration", "SutraIPC"],
            path: "Sources/sutra"
        ),
        .executableTarget(
            name: "SutraBackground",
            dependencies: ["SutraCore", "SutraConfiguration", "SutraIPC"],
            path: "Sources/SutraBackground"
        ),
        .testTarget(
            name: "SutraCoreTests",
            dependencies: ["SutraCore"],
            path: "Tests/SutraCoreTests"
        ),
        .testTarget(
            name: "SutraConfigurationTests",
            dependencies: ["SutraConfiguration", "SutraCore"],
            path: "Tests/SutraConfigurationTests"
        ),
        .testTarget(
            name: "SutraIPCTests",
            dependencies: ["SutraIPC", "SutraCore"],
            path: "Tests/SutraIPCTests"
        ),
        .testTarget(
            name: "SutraCLITests",
            dependencies: ["sutra", "SutraCore", "SutraConfiguration", "SutraIPC"],
            path: "Tests/SutraCLITests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
