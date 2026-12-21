// swift-tools-version: 6.0
import PackageDescription

let enableRecallVault = false

var packageTargets: [Target] = [
    .target(
        name: "LuminaEntryObjC",
        path: "Sources/LuminaEntryObjC",
        publicHeadersPath: "include"
    ),
    .target(
        name: "LuminaCore",
        path: "Sources/LuminaCore"
    ),
    .target(
        name: "LuminaKit",
        dependencies: [
            "LuminaEntryObjC",
            "LuminaCore",
        ],
        path: "Sources/LuminaKit",
        swiftSettings: enableRecallVault ? [.define("ENABLE_RECALL_VAULT")] : []
    ),
    .testTarget(
        name: "LuminaCoreTests",
        dependencies: ["LuminaCore"],
        path: "Tests/LuminaCoreTests"
    ),
]

let package = Package(
    name: "LuminaKit",
    platforms: [
        .iOS("26.0"),
        .macOS(.v15),
    ],
    products: [
        .library(
            name: "LuminaKit",
            type: .dynamic,
            targets: ["LuminaKit"]
        ),
        .library(
            name: "LuminaCore",
            targets: ["LuminaCore"]
        ),
    ],
    targets: packageTargets
)
