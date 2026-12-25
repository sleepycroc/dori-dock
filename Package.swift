// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "dori-dock",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DoriDockCore", targets: ["DoriDockCore"]),
        .executable(name: "dori-dock", targets: ["dori-dock-cli"]),
        .executable(name: "DoriDockApp", targets: ["DoriDockApp"]),
    ],
    targets: [
        .target(
            name: "DoriDockCore",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "dori-dock-cli",
            dependencies: ["DoriDockCore"]
        ),
        .executableTarget(
            name: "DoriDockApp",
            dependencies: ["DoriDockCore"]
        ),
        .testTarget(
            name: "DoriDockCoreTests",
            dependencies: ["DoriDockCore"]
        ),
        .testTarget(
            name: "DoriDockAppTests",
            dependencies: ["DoriDockApp", "DoriDockCore"]
        ),
    ]
)
