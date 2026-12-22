import Foundation

/// Identifiers for every menu destination shown in the LuminaKit Settings home screen.
public enum LKSettingsDestination: String, Equatable, Sendable, CaseIterable {
    case modulesAndDock
    case liquidGlass
    case backdropAndAppearance
    case dmNotifications
    case insStyleZone
    case xStylePlayer
    case messagesCanvas
    case profileAndFriends
    case diagnosticsAndReset
}

/// Pure-Swift menu item descriptor shared between UIKit rendering and unit tests.
public struct LKSettingsMenuItem: Equatable, Sendable {
    public var id: LKSettingsDestination
    public var sectionTitle: String
    public var title: String
    public var symbolName: String
    public var badgeText: String?
    public var isAvailable: Bool
    public var searchKeywords: [String]

    public init(
        id: LKSettingsDestination,
        sectionTitle: String,
        title: String,
        symbolName: String,
        badgeText: String? = nil,
        isAvailable: Bool = true,
        searchKeywords: [String] = []
    ) {
        self.id = id
        self.sectionTitle = sectionTitle
        self.title = title
        self.symbolName = symbolName
        self.badgeText = badgeText
        self.isAvailable = isAvailable
        self.searchKeywords = searchKeywords
    }
}

public struct LKSettingsMenuSection: Equatable, Sendable {
    public var title: String
    public var items: [LKSettingsMenuItem]
}

/// Catalog and live search filter for LuminaKit's redesigned Settings entry screen.
public enum LKSettingsMenuCatalog {
    public static let allItems: [LKSettingsMenuItem] = [
        LKSettingsMenuItem(
            id: .liquidGlass,
            sectionTitle: "视觉与美化",
            title: "Liquid Glass",
            symbolName: "circle.on.circle",
            isAvailable: true,
            searchKeywords: ["液态玻璃", "透明", "透明度", "折射", "预览", "glass", "opacity"]
        ),
        LKSettingsMenuItem(
            id: .modulesAndDock,
            sectionTitle: "视觉与美化",
            title: "悬浮底栏与总控",
            symbolName: "dock.rectangle",
            isAvailable: true,
            searchKeywords: ["底栏", "总开关", "回滚", "标签", "滚动隐藏", "浮窗", "快捷入口", "功能", "tab", "dock"]
        ),
        LKSettingsMenuItem(
            id: .backdropAndAppearance,
            sectionTitle: "视觉与美化",
            title: "自定义壁纸与外观",
            symbolName: "photo.on.rectangle.angled",
            isAvailable: true,
            searchKeywords: ["壁纸", "背景", "相册", "模糊", "暗化", "浅色", "深色", "智能反色", "外观", "wallpaper", "dark", "light"]
        ),
        LKSettingsMenuItem(
            id: .dmNotifications,
            sectionTitle: "视觉与美化",
            title: "私信悬浮弹窗",
            symbolName: "bubble.left.and.text.bubble.right",
            isAvailable: true,
            searchKeywords: ["私信", "弹窗", "通知", "静音", "自动收起", "摘要", "动效", "dm", "banner"]
        ),
        LKSettingsMenuItem(
            id: .insStyleZone,
            sectionTitle: "视觉与美化",
            title: "Ins 样式专区",
            symbolName: "sparkles",
            badgeText: "暂未开放",
            isAvailable: false,
            searchKeywords: ["ins", "instagram", "样式"]
        ),
        LKSettingsMenuItem(
            id: .xStylePlayer,
            sectionTitle: "视觉与美化",
            title: "X 样式播放界面",
            symbolName: "play.rectangle",
            badgeText: "暂未开放",
            isAvailable: false,
            searchKeywords: ["x", "twitter", "播放", "首页", "m6"]
        ),
        LKSettingsMenuItem(
            id: .messagesCanvas,
            sectionTitle: "视觉与美化",
            title: "消息页分组卡片",
            symbolName: "tray.full",
            badgeText: "暂未开放",
            isAvailable: false,
            searchKeywords: ["消息", "卡片", "分组", "m3"]
        ),
        LKSettingsMenuItem(
            id: .profileAndFriends,
            sectionTitle: "视觉与美化",
            title: "主页与朋友精简",
            symbolName: "person.crop.circle",
            badgeText: "暂未开放",
            isAvailable: false,
            searchKeywords: ["主页", "朋友", "精简", "profile", "m5"]
        ),
        LKSettingsMenuItem(
            id: .diagnosticsAndReset,
            sectionTitle: "诊断与维护",
            title: "宿主诊断与恢复默认",
            symbolName: "stethoscope",
            isAvailable: true,
            searchKeywords: ["诊断", "报告", "复制", "重置", "恢复默认", "版本", "sdk", "debug", "reset"]
        ),
    ]

    /// Groups items into ordered sections filtered case-insensitively by query string.
    public static func filteredSections(
        query: String,
        items: [LKSettingsMenuItem] = allItems
    ) -> [LKSettingsMenuSection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered: [LKSettingsMenuItem]
        if trimmed.isEmpty {
            filtered = items
        } else {
            filtered = items.filter { item in
                item.title.lowercased().contains(trimmed)
                    || item.sectionTitle.lowercased().contains(trimmed)
                    || (item.badgeText?.lowercased().contains(trimmed) ?? false)
                    || item.searchKeywords.contains { $0.lowercased().contains(trimmed) }
            }
        }

        var order: [String] = []
        var buckets: [String: [LKSettingsMenuItem]] = [:]
        for item in filtered {
            if buckets[item.sectionTitle] == nil {
                order.append(item.sectionTitle)
                buckets[item.sectionTitle] = []
            }
            buckets[item.sectionTitle]?.append(item)
        }
        return order.map { LKSettingsMenuSection(title: $0, items: buckets[$0] ?? []) }
    }
}
