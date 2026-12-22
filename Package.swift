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
        name: "LKGlassKit",
        dependencies: ["LuminaCore"],
        path: "Sources/LKGlassKit"
    ),
    .target(
        name: "HostBridge",
        dependencies: ["LuminaCore", "LKGlassKit"],
        path: "Sources/HostBridge"
    ),
    .target(
        name: "CustomBackdrop",
        dependencies: ["LuminaCore", "LKGlassKit"],
        path: "Sources/CustomBackdrop"
    ),
    .target(
        name: "MessagesCanvas",
        dependencies: ["LuminaCore", "LKGlassKit"],
        path: "Sources/MessagesCanvas"
    ),
    .target(
        name: "ProfileCanvas",
        dependencies: ["LuminaCore", "LKGlassKit"],
        path: "Sources/ProfileCanvas"
    ),
    .target(
        name: "XTimelineSkin",
        dependencies: ["LuminaCore", "LKGlassKit"],
        path: "Sources/XTimelineSkin"
    ),
    .target(
        name: "LiquidGlassDock",
        dependencies: ["LuminaCore", "LKGlassKit", "HostBridge"],
        path: "Sources/LiquidGlassDock"
    ),
    .target(
        name: "LuminaSettingsUI",
        dependencies: ["LuminaCore", "LKGlassKit", "CustomBackdrop", "HostBridge"],
        path: "Sources/LuminaSettingsUI",
        swiftSettings: enableRecallVault ? [.define("ENABLE_RECALL_VAULT")] : []
    ),
    .target(
        name: "FloatingDMNotification",
        dependencies: ["LuminaCore", "LKGlassKit"],
        path: "Sources/FloatingDMNotification"
    ),
    .target(
        name: "ChatRoomCanvas",
        dependencies: ["LuminaCore", "LKGlassKit", "FloatingDMNotification"],
        path: "Sources/ChatRoomCanvas"
    ),
    .target(
        name: "LuminaKit",
        dependencies: [
            "LuminaEntryObjC",
            "LuminaCore",
            "LKGlassKit",
            "HostBridge",
            "CustomBackdrop",
            "MessagesCanvas",
            "ProfileCanvas",
            "XTimelineSkin",
            "LiquidGlassDock",
            "LuminaSettingsUI",
            "FloatingDMNotification",
            "ChatRoomCanvas",
        ],
        path: "Sources/LuminaKit",
        swiftSettings: enableRecallVault ? [.define("ENABLE_RECALL_VAULT")] : []
    ),
    .testTarget(
        name: "LuminaCoreTests",
        dependencies: [
            "LuminaCore",
            "LKGlassKit",
            "HostBridge",
            "CustomBackdrop",
            "MessagesCanvas",
            "ProfileCanvas",
            "XTimelineSkin",
            "LiquidGlassDock",
            "LuminaSettingsUI",
            "FloatingDMNotification",
            "ChatRoomCanvas",
        ],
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
        .library(
            name: "LKGlassKit",
            targets: ["LKGlassKit"]
        ),
        .library(
            name: "HostBridge",
            targets: ["HostBridge"]
        ),
        .library(
            name: "CustomBackdrop",
            targets: ["CustomBackdrop"]
        ),
        .library(
            name: "MessagesCanvas",
            targets: ["MessagesCanvas"]
        ),
        .library(
            name: "ProfileCanvas",
            targets: ["ProfileCanvas"]
        ),
        .library(
            name: "XTimelineSkin",
            targets: ["XTimelineSkin"]
        ),
        .library(
            name: "LiquidGlassDock",
            targets: ["LiquidGlassDock"]
        ),
        .library(
            name: "LuminaSettingsUI",
            targets: ["LuminaSettingsUI"]
        ),
        .library(
            name: "FloatingDMNotification",
            targets: ["FloatingDMNotification"]
        ),
        .library(
            name: "ChatRoomCanvas",
            targets: ["ChatRoomCanvas"]
        ),
    ],
    targets: packageTargets
)
