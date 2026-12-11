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
        .library(name: "SutraVision", targets: ["SutraVision"]),
        .library(name: "SutraExtraction", targets: ["SutraExtraction"]),
        .library(name: "SutraProcessing", targets: ["SutraProcessing"]),
        .library(name: "SutraSearch", targets: ["SutraSearch"]),
        .library(name: "SutraSimilarity", targets: ["SutraSimilarity"]),
        .library(name: "SutraFileOperations", targets: ["SutraFileOperations"]),
        .library(name: "SutraIntelligence", targets: ["SutraIntelligence"]),
        .library(name: "SutraAuthentication", targets: ["SutraAuthentication"]),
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
        .target(
            name: "SutraVision",
            dependencies: ["SutraCore"],
            path: "Packages/SutraVision"
        ),
        .target(
            name: "SutraExtraction",
            dependencies: ["SutraCore", "SutraVision"],
            path: "Packages/SutraExtraction",
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .target(
            name: "SutraProcessing",
            dependencies: ["SutraCore", "SutraPersistence", "SutraExtraction", "SutraSearch"],
            path: "Packages/SutraProcessing"
        ),
        .target(
            name: "SutraSearch",
            dependencies: ["SutraCore", "SutraPersistence"],
            path: "Packages/SutraSearch"
        ),
        .target(
            name: "SutraSimilarity",
            dependencies: ["SutraCore", "SutraPersistence", "SutraVision"],
            path: "Packages/SutraSimilarity"
        ),
        .target(
            name: "SutraFileOperations",
            dependencies: ["SutraCore", "SutraPersistence", "SutraFileSystem"],
            path: "Packages/SutraFileOperations"
        ),
        .target(
            name: "SutraIntelligence",
            dependencies: [
                "SutraCore",
                "SutraPersistence",
                "SutraConfiguration",
                "SutraSimilarity",
                "SutraSearch",
            ],
            path: "Packages/SutraIntelligence"
        ),
        .target(
            name: "SutraAuthentication",
            dependencies: ["SutraCore", "SutraConfiguration"],
            path: "Packages/SutraAuthentication"
        ),
        .executableTarget(
            name: "sutra",
            dependencies: [
                "SutraCore",
                "SutraConfiguration",
                "SutraIPC",
                "SutraPersistence",
                "SutraFileSystem",
                "SutraVision",
                "SutraExtraction",
                "SutraProcessing",
                "SutraSearch",
                "SutraSimilarity",
                "SutraFileOperations",
                "SutraIntelligence",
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
                "SutraVision",
                "SutraExtraction",
                "SutraProcessing",
                "SutraSearch",
                "SutraSimilarity",
                "SutraFileOperations",
                "SutraIntelligence",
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
            name: "SutraVisionTests",
            dependencies: ["SutraVision", "SutraCore"],
            path: "Tests/SutraVisionTests"
        ),
        .testTarget(
            name: "SutraExtractionTests",
            dependencies: ["SutraExtraction", "SutraVision", "SutraCore"],
            path: "Tests/SutraExtractionTests",
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .testTarget(
            name: "SutraProcessingTests",
            dependencies: [
                "SutraProcessing",
                "SutraFileSystem",
                "SutraPersistence",
                "SutraExtraction",
                "SutraVision",
                "SutraCore",
            ],
            path: "Tests/SutraProcessingTests"
        ),
        .testTarget(
            name: "SutraSearchTests",
            dependencies: [
                "SutraSearch",
                "SutraPersistence",
                "SutraCore",
            ],
            path: "Tests/SutraSearchTests"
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
                "SutraProcessing",
                "SutraSearch",
            ],
            path: "Tests/SutraCLITests"
        ),
        .testTarget(
            name: "SutraBackgroundTests",
            dependencies: [
                "SutraBackground",
                "SutraCore",
                "SutraConfiguration",
                "SutraIPC",
                "SutraPersistence",
                "SutraFileSystem",
                "SutraProcessing",
                "SutraSearch",
            ],
            path: "Tests/SutraBackgroundTests"
        ),
        .testTarget(
            name: "SutraSimilarityTests",
            dependencies: [
                "SutraSimilarity",
                "SutraCore",
                "SutraPersistence",
                "SutraFileSystem",
                "SutraVision",
            ],
            path: "Tests/SutraSimilarityTests"
        ),
        .testTarget(
            name: "SutraFileOperationsTests",
            dependencies: [
                "SutraFileOperations",
                "SutraCore",
                "SutraPersistence",
                "SutraFileSystem",
            ],
            path: "Tests/SutraFileOperationsTests"
        ),
        .testTarget(
            name: "SutraIntelligenceTests",
            dependencies: [
                "SutraIntelligence",
                "SutraCore",
                "SutraPersistence",
                "SutraFileSystem",
                "SutraConfiguration",
                "SutraProcessing",
                "SutraSearch",
            ],
            path: "Tests/SutraIntelligenceTests"
        ),
        .testTarget(
            name: "SutraAuthenticationTests",
            dependencies: [
                "SutraAuthentication",
                "SutraCore",
            ],
            path: "Tests/SutraAuthenticationTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
