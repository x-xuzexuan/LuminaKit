// swift-tools-version: 6.0
import PackageDescription

let enableRecallVault = false

let luminaSettingsDependencies: [Target.Dependency] = enableRecallVault
    ? ["LuminaCore", "LKGlassKit", "CustomBackdrop", "HostBridge", "LocalRecallVault"]
    : ["LuminaCore", "LKGlassKit", "CustomBackdrop", "HostBridge"]

let luminaKitDependencies: [Target.Dependency] = [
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
] + (enableRecallVault ? ["LocalRecallVault"] : [])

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
        dependencies: luminaSettingsDependencies,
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
        name: "LocalRecallVault",
        dependencies: ["LuminaCore"],
        path: "Sources/LocalRecallVault"
    ),
    .target(
        name: "LuminaKit",
        dependencies: luminaKitDependencies,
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
            "LocalRecallVault",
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
        .library(
            name: "LocalRecallVault",
            targets: ["LocalRecallVault"]
        ),
    ],
    targets: packageTargets
)
