// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Alloy",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Alloy", targets: ["AlloyApp"]),
        .executable(name: "alloyctl", targets: ["AlloyCLI"]),
        .library(name: "AlloyCore", targets: ["AlloyCore"]),
    ],
    targets: [
        .target(name: "AlloyCore"),
        .executableTarget(name: "AlloyApp", dependencies: ["AlloyCore"]),
        .executableTarget(name: "AlloyCLI", dependencies: ["AlloyCore"]),
        // PEFixtures: tiny Windows programs the tests read (tools/pe-fixtures builds them).
        .testTarget(name: "AlloyCoreTests", dependencies: ["AlloyCore"], exclude: ["PEFixtures"]),
    ],
    swiftLanguageModes: [.v5]
)
