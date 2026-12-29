// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "Chio",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "Chio", targets: ["Chio"]),
        .library(name: "ChioMaps", targets: ["ChioMaps"]),
        .library(name: "ChioMarkdown", targets: ["ChioMarkdown"]),
        .executable(name: "chio-dashboard", targets: ["ChioDashboard"]),
        .executable(name: "chio-maps", targets: ["MapsExample"]),
        .executable(name: "chio-matrix", targets: ["ChioDotMatrix"]),
        .executable(name: "chio-waveform", targets: ["ChioWaveform"]),
    ],
    dependencies: [
        // Includes the merged startup-input and borrowed-output corrections.
        .package(
            url: "https://github.com/SwiftTUI/swift-tui.git",
            exact: "0.27.0"
        ),
        // Swift Markdown 0.9.0. A revision pin also permits its conditional
        // Windows build flags without modifying the upstream package.
        .package(
            url: "https://github.com/swiftlang/swift-markdown.git",
            revision: "25cb61d3482054b09ae76ca4f281b1bfe7fe5a43"
        ),
        // Tree-sitter 0.26.13: the last release with an upstream SwiftPM manifest.
        .package(
            url: "https://github.com/tree-sitter/tree-sitter.git",
            revision: "d97971e24500218865c05ed1febdee2acf41bae1"
        ),
        // Swift grammar 0.7.4, including generated C sources (no generator needed).
        .package(
            url: "https://github.com/alex-pinkus/tree-sitter-swift.git",
            revision: "82bb3a533e0801fd2bbaa11dc49676e10bf41948"
        ),
    ],
    targets: [
        // BEGIN ChioPerf target
        .executableTarget(
            name: "ChioPerf",
            dependencies: [
                "Chio",
                "ChioMaps",
                "ChioMarkdown",
                .product(name: "SwiftTUI", package: "swift-tui"),
                .product(name: "SwiftTUITestSupport", package: "swift-tui"),
            ],
            path: "Benchmarks/ChioPerf",
            exclude: ["README.md"],
            swiftSettings: [.define("CHIO_PERF_RELEASE", .when(configuration: .release))]
        ),
        // END ChioPerf target
        .testTarget(
            name: "ChioPerfTests",
            dependencies: ["ChioPerf", .product(name: "SwiftTUI", package: "swift-tui")]
        ),
        // Keep the executable entry point out of the testable example module.
        .target(
            name: "DotMatrixExample",
            dependencies: ["Chio", .product(name: "SwiftTUI", package: "swift-tui")],
            path: "Examples/DotMatrix",
            exclude: ["README.md", "Launcher"]
        ),
        .executableTarget(
            name: "ChioDotMatrix",
            dependencies: ["DotMatrixExample"],
            path: "Examples/DotMatrix/Launcher"
        ),
        .testTarget(
            name: "ChioDotMatrixTests",
            dependencies: ["Chio", "DotMatrixExample", .product(name: "SwiftTUIRuntime", package: "swift-tui")]
        ),
        .executableTarget(
            name: "RouteReadability",
            dependencies: ["Chio", "ChioMaps", .product(name: "SwiftTUI", package: "swift-tui")],
            path: "Spikes/MapRouting",
            exclude: ["README.md"],
            resources: [.copy("Fixtures")]
        ),
        .target(
            name: "WaveformExample",
            dependencies: ["Chio", .product(name: "SwiftTUI", package: "swift-tui")],
            path: "Examples/Waveform",
            exclude: ["README.md", "Launcher"]
        ),
        .executableTarget(
            name: "ChioWaveform",
            dependencies: ["WaveformExample"],
            path: "Examples/Waveform/Launcher"
        ),
        .testTarget(
            name: "ChioWaveformTests",
            dependencies: [
                "Chio",
                "WaveformExample",
                .product(name: "SwiftTUITestSupport", package: "swift-tui"),
            ]
        ),
        // Private POSIX bridge; no additional public library product.
        .target(name: "ChioFileSystem"),
        .target(
            name: "Chio",
            dependencies: [.product(name: "SwiftTUIViews", package: "swift-tui")],
            exclude: [
                "README.md",
                "Composition/README.md",
                "DotMatrix/README.md",
                "DurationText/README.md",
                "FilePicker/README.md",
                "Forms/README.md",
                "HistoryChart/README.md",
                "Waveform/README.md",
                "InstrumentReadout/README.md",
                "KeyHint/README.md",
                "KeyHints/README.md",
                "KeyboardHelp/README.md",
                "MeasurementGauge/README.md",
                "Pagination/README.md",
                "SearchableChecklist/README.md",
                "SearchableList/README.md",
                "Sparkline/README.md",
            ]
        ),
        .target(
            name: "ChioMaps",
            dependencies: ["Chio", "ChioFileSystem", .product(name: "SwiftTUIViews", package: "swift-tui")],
            exclude: ["README.md", "Presentation/README.md"]
        ),
        .target(
            name: "ChioMarkdown",
            dependencies: [
                "Chio",
                .product(name: "SwiftTUIViews", package: "swift-tui"),
                .product(name: "Markdown", package: "swift-markdown"),
                .product(name: "TreeSitter", package: "tree-sitter"),
                .product(name: "TreeSitterSwift", package: "tree-sitter-swift"),
            ],
            exclude: ["README.md", "Presentation/README.md"]
        ),
        .executableTarget(
            name: "ChioDashboard",
            dependencies: [
                "Chio",
                "ChioMarkdown",
                .product(name: "SwiftTUI", package: "swift-tui"),
            ],
            path: "Examples/AgentDashboard",
            exclude: ["README.md"]
        ),
        .testTarget(
            name: "ChioTests",
            dependencies: [
                "Chio",
                "ChioMaps",
                "ChioMarkdown",
                .product(name: "SwiftTUITestSupport", package: "swift-tui"),
                .product(name: "SwiftTUIRuntime", package: "swift-tui"),
            ]
        ),
        .testTarget(
            name: "ChioMapTests",
            dependencies: [
                "MapsExample",
                "ChioMaps",
                "Chio",
                .product(name: "SwiftTUIRuntime", package: "swift-tui"),
            ]
        ),
        .executableTarget(
            name: "MapsExample",
            dependencies: [
                "Chio",
                "ChioMaps",
                .product(name: "SwiftTUI", package: "swift-tui"),
            ],
            path: "Examples/Maps",
            exclude: ["README.md"],
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "ChioDashboardTests",
            dependencies: [
                "ChioDashboard",
                .product(name: "SwiftTUIRuntime", package: "swift-tui"),
                .product(name: "SwiftTUITestSupport", package: "swift-tui"),
            ]
        ),
    ]
)
