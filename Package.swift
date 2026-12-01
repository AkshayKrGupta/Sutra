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
        .library(name: "SutraPersistence", targets: ["SutraPersistence"]),
        .library(name: "SutraFileSystem", targets: ["SutraFileSystem"]),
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
        .target(
            name: "SutraPersistence",
            dependencies: ["SutraCore"],
            path: "Packages/SutraPersistence",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .target(
            name: "SutraFileSystem",
            dependencies: ["SutraCore", "SutraPersistence"],
            path: "Packages/SutraFileSystem"
        ),
        .executableTarget(
            name: "sutra",
            dependencies: [
                "SutraCore",
                "SutraConfiguration",
                "SutraIPC",
                "SutraPersistence",
                "SutraFileSystem",
            ],
            path: "Sources/sutra"
        ),
        .executableTarget(
            name: "SutraBackground",
            dependencies: [
                "SutraCore",
                "SutraConfiguration",
                "SutraIPC",
                "SutraPersistence",
                "SutraFileSystem",
            ],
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
            name: "SutraPersistenceTests",
            dependencies: ["SutraPersistence", "SutraCore"],
            path: "Tests/SutraPersistenceTests"
        ),
        .testTarget(
            name: "SutraFileSystemTests",
            dependencies: ["SutraFileSystem", "SutraPersistence", "SutraCore"],
            path: "Tests/SutraFileSystemTests"
        ),
        .testTarget(
            name: "SutraCLITests",
            dependencies: [
                "sutra",
                "SutraCore",
                "SutraConfiguration",
                "SutraIPC",
                "SutraPersistence",
                "SutraFileSystem",
            ],
            path: "Tests/SutraCLITests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
