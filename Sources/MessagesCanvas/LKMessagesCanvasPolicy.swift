import Foundation
import CoreGraphics
import LuminaCore
import LKGlassKit

/// Four semantic blocks requested for M7.5 Messages Liquid Glass cards:
/// 置顶 (pinned), 好友 (friends), 群聊 (groups), 其他 (other).
public enum LKMessagesGroupCategory: Int, CaseIterable, Equatable, Sendable {
    case pinned = 0
    case friends = 1
    case groups = 2
    case other = 3

    public var displayTitle: String {
        switch self {
        case .pinned: return "置顶"
        case .friends: return "好友"
        case .groups: return "群聊"
        case .other: return "其他"
        }
    }
}

/// Pure-Swift, zero-private-API classifier assigning each conversation row to one of 4 blocks
/// (`置顶` / `好友` / `群聊` / `其他`) using only visible public UI text/accessibility signals.
public enum LKMessagesGroupClassifier {
    private static let pinnedTokens: [String] = ["置顶", "已置顶", "pinned"]

    private static let groupTokens: [String] = [
        "[群主发言]", "[群公告]", "[群消息]", "群聊小助手", "群聊", "群主", "群公告",
        "群助手", "有人@我", "@所有人", "入群", "粉丝群", "人群", "营地",
    ]

    private static let otherTokens: [String] = [
        "互动消息", "消息助手", "系统消息", "系统通知", "服务通知", "抖音小助手",
        "陌生人", "陌生消息", "未关注人", "新朋友", "赞了", "点赞", "评论了",
        "关注了", "粉丝", "官方通知", "官方消息", "订单", "钱包", "提醒",
    ]

    public static func classify(
        texts: [String],
        sectionHeaderText: String? = nil,
        sectionIndex: Int = 0
    ) -> LKMessagesGroupCategory {
        let headerLower = (sectionHeaderText ?? "").lowercased()
        let combined = texts.joined(separator: " ").lowercased()

        if pinnedTokens.contains(where: { headerLower.contains($0) || combined.contains($0) }) {
            return .pinned
        }
        if headerLower.contains("群") {
            return .groups
        }
        if headerLower.contains("其他") || headerLower.contains("通知") || headerLower.contains("系统") {
            return .other
        }
        if headerLower.contains("好友") || headerLower.contains("朋友") {
            return .friends
        }
        if groupTokens.contains(where: { combined.contains($0) }) {
            return .groups
        }
        // Heuristic: group titles often list 2+ comma-separated member names (e.g. "xz, 屿风眠, gif")
        // or contain a numbered group suffix ("3群", "2群", etc.).
        if let firstTitle = texts.first {
            let commaCount = firstTitle.filter { $0 == "," || $0 == "，" }.count
            if commaCount >= 2 { return .groups }
            if firstTitle.range(of: #"\d+\s*群"#, options: .regularExpression) != nil {
                return .groups
            }
        }
        if otherTokens.contains(where: { combined.contains($0) }) {
            return .other
        }
        return .friends
    }
}

/// Geometry input for one visible message row in the scroll view's coordinate space.
public struct LKMessagesRowFrame: Equatable, Sendable {
    public let minY: CGFloat
    public let maxY: CGFloat
    public let category: LKMessagesGroupCategory

    public init(minY: CGFloat, maxY: CGFloat, category: LKMessagesGroupCategory) {
        self.minY = minY
        self.maxY = maxY
        self.category = category
    }
}

/// Resolved contiguous big Liquid Glass slab covering 1+ rows.
public struct LKMessagesGroupSpan: Equatable, Sendable {
    public let category: LKMessagesGroupCategory
    public let minY: CGFloat
    public let maxY: CGFloat
    /// Y positions (in scroll-view coordinates) for subtle internal hairline dividers between rows.
    public let separatorYs: [CGFloat]

    public init(category: LKMessagesGroupCategory, minY: CGFloat, maxY: CGFloat, separatorYs: [CGFloat]) {
        self.category = category
        self.minY = minY
        self.maxY = maxY
        self.separatorYs = separatorYs
    }
}

/// Merges contiguous rows sharing a category into unified big glass slabs, and enforces a strict
/// maximum of `maxBlocks` (default 4: 置顶 / 好友 / 群聊 / 其他) by absorbing the smallest middle runs.
public enum LKMessagesGroupSpanPlanner {
    public static func plan(
        rows: [LKMessagesRowFrame],
        maxBlocks: Int = 4,
        blockGap: CGFloat = 10
    ) -> [LKMessagesGroupSpan] {
        let valid = rows
            .filter { $0.minY.isFinite && $0.maxY.isFinite && $0.maxY > $0.minY + 8 }
            .sorted { $0.minY < $1.minY }
        guard !valid.isEmpty else { return [] }

        struct Run {
            var category: LKMessagesGroupCategory
            var rows: [LKMessagesRowFrame]
        }

        var runs: [Run] = []
        for row in valid {
            if var last = runs.last, last.category == row.category {
                last.rows.append(row)
                runs[runs.count - 1] = last
            } else {
                runs.append(Run(category: row.category, rows: [row]))
            }
        }

        let cap = max(1, maxBlocks)
        while runs.count > cap {
            // Merge the run with the fewest rows into its smaller neighbor to keep 4 big clean blocks.
            var smallestIndex = 0
            for idx in 1..<runs.count where runs[idx].rows.count < runs[smallestIndex].rows.count {
                smallestIndex = idx
            }
            if smallestIndex == 0 {
                runs[1].rows = runs[0].rows + runs[1].rows
                runs.remove(at: 0)
            } else if smallestIndex == runs.count - 1 {
                runs[smallestIndex - 1].rows.append(contentsOf: runs[smallestIndex].rows)
                runs.remove(at: smallestIndex)
            } else {
                let leftCount = runs[smallestIndex - 1].rows.count
                let rightCount = runs[smallestIndex + 1].rows.count
                if leftCount <= rightCount {
                    runs[smallestIndex - 1].rows.append(contentsOf: runs[smallestIndex].rows)
                    runs.remove(at: smallestIndex)
                } else {
                    runs[smallestIndex + 1].rows = runs[smallestIndex].rows + runs[smallestIndex + 1].rows
                    runs.remove(at: smallestIndex)
                }
            }
        }

        let halfGap = max(0, blockGap * 0.5)
        return runs.enumerated().map { index, run in
            let rawMinY = run.rows.first!.minY
            let rawMaxY = run.rows.last!.maxY
            let topPad: CGFloat = (index > 0) ? halfGap : 0
            let botPad: CGFloat = (index < runs.count - 1) ? halfGap : 0
            let clampedMinY = rawMinY + topPad
            let clampedMaxY = max(clampedMinY + 24, rawMaxY - botPad)

            var seps: [CGFloat] = []
            if run.rows.count > 1 {
                for i in 0..<(run.rows.count - 1) {
                    let y = run.rows[i].maxY
                    if y > clampedMinY + 12 && y < clampedMaxY - 12 {
                        seps.append(y)
                    }
                }
            }
            return LKMessagesGroupSpan(
                category: run.category,
                minY: clampedMinY,
                maxY: clampedMaxY,
                separatorYs: seps
            )
        }
    }
}

/// Position of a row inside its `UITableView` / `UICollectionView` section so grouped
/// Liquid Glass cards round only their outer caps with crisp inner seams.
public enum LKMessagesCardCornerPosition: Equatable, Sendable {
    case single
    case top
    case middle
    case bottom

    public static func resolve(row: Int, rowCountInSection: Int) -> LKMessagesCardCornerPosition {
        guard rowCountInSection > 1 else { return .single }
        if row <= 0 { return .top }
        if row >= rowCountInSection - 1 { return .bottom }
        return .middle
    }
}

/// Operating mode for M3/M7.8 `MessagesCanvas`.
/// - `.inactive`: No wallpaper (or master off / outside `.messages`) -> 100% native white/dark host.
/// - `.backdropRevealOnly`: Wallpaper ON, glass cards toggle OFF -> clears opaque row white backgrounds
///   so wallpaper remains visible without mounting 4 big glass slabs (Option B).
/// - `.fullGroupedCards`: Wallpaper ON + glass cards toggle ON -> full 4-block Liquid Glass layout.
public enum LKMessagesCanvasMode: String, Equatable, Sendable {
    case inactive
    case backdropRevealOnly
    case fullGroupedCards
}

/// Pure-Swift gating policy for M3 `MessagesCanvas`.
/// Strictly activates ONLY on root `.messages` when master is enabled AND a custom wallpaper is active.
public enum LKMessagesCanvasPolicy {
    public static func shouldActivate(
        masterEnabled: Bool,
        messagesCanvasEnabled: Bool,
        scope: SceneScope,
        hasWallpaper: Bool = true
    ) -> Bool {
        resolveMode(
            masterEnabled: masterEnabled,
            messagesCanvasEnabled: messagesCanvasEnabled,
            hasWallpaper: hasWallpaper,
            scope: scope
        ) == .fullGroupedCards
    }

    public static func resolveMode(
        masterEnabled: Bool,
        messagesCanvasEnabled: Bool,
        hasWallpaper: Bool,
        scope: SceneScope
    ) -> LKMessagesCanvasMode {
        guard masterEnabled, hasWallpaper, scope == .messages else {
            return .inactive
        }
        return messagesCanvasEnabled ? .fullGroupedCards : .backdropRevealOnly
    }
}

/// Pure-Swift geometric & semantic filters ensuring M3 transparentization NEVER damages
/// circular/squircle avatars, solid red unread badges, buttons, icons, or media thumbnails.
public enum LKMessagesCellFilter {
    public static let minRowWidthRatio: CGFloat = 0.72
    public static let minRowHeight: CGFloat = 40
    public static let maxRowHeight: CGFloat = 220

    public static let minSubcontainerWidthRatio: CGFloat = 0.70
    public static let minSubcontainerHeightRatio: CGFloat = 0.58

    public static let maxTopHeaderHeight: CGFloat = 168
    public static let maxTopHeaderMinY: CGFloat = 96
    public static let maxBottomBarHeight: CGFloat = 136
    public static let minChromeWidthRatio: CGFloat = 0.78

    /// Filters out small horizontal story cells, slim spacer cells, or giant nested wrappers.
    public static func isStyleableRow(
        frameWidth: CGFloat,
        windowWidth: CGFloat,
        frameHeight: CGFloat
    ) -> Bool {
        guard windowWidth > 0, frameWidth.isFinite, frameHeight.isFinite else { return false }
        return frameWidth >= windowWidth * minRowWidthRatio
            && frameHeight >= minRowHeight
            && frameHeight <= maxRowHeight
    }

    /// Returns `true` strictly for wide structural background wrappers inside a message row.
    public static func isClearableRowSubcontainer(
        frameInCell: CGRect,
        cellBounds: CGRect,
        cornerRadius: CGFloat,
        isImageView: Bool,
        isControlOrButton: Bool,
        isLabel: Bool,
        isScrollView: Bool,
        isTextInput: Bool
    ) -> Bool {
        if isImageView || isControlOrButton || isLabel || isScrollView || isTextInput {
            return false
        }
        guard cellBounds.width > 0, cellBounds.height > 0,
              frameInCell.width > 0, frameInCell.height > 0 else {
            return false
        }
        let minDim = min(frameInCell.width, frameInCell.height)
        let maxDim = max(frameInCell.width, frameInCell.height)
        // Never touch unread dots/pills or avatar-sized squircle/circle containers.
        if maxDim <= 36 { return false }
        if minDim <= 72 && cornerRadius >= minDim * 0.36 { return false }
        return frameInCell.width >= cellBounds.width * minSubcontainerWidthRatio
            && frameInCell.height >= cellBounds.height * minSubcontainerHeightRatio
    }

    /// Returns `true` for opaque full-width top navigation/header chrome containers.
    public static func isClearableTopChrome(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool,
        isWindow: Bool
    ) -> Bool {
        guard !isWindow, !hasScrollContent,
              windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.height > 0, frameInWindow.height <= maxTopHeaderHeight,
              frameInWindow.minY >= -2, frameInWindow.minY <= maxTopHeaderMinY,
              frameInWindow.width >= windowBounds.width * minChromeWidthRatio else {
            return false
        }
        return true
    }

    /// Returns `true` for opaque bottom safe-area strips physically masking wallpaper behind the dock.
    public static func isClearableBottomChrome(
        frameInWindow: CGRect,
        windowBounds: CGRect,
        hasScrollContent: Bool,
        isWindow: Bool
    ) -> Bool {
        guard !isWindow, !hasScrollContent,
              windowBounds.width > 0, windowBounds.height > 0,
              frameInWindow.height > 0, frameInWindow.height <= maxBottomBarHeight,
              frameInWindow.width >= windowBounds.width * minChromeWidthRatio,
              frameInWindow.maxY >= windowBounds.maxY - 6 else {
            return false
        }
        return true
    }
}

/// Cross-platform resolved colors & metrics for M3 grouped Liquid Glass message cards.
public struct LKMessagesSurfaceStyle: Equatable, Sendable {
    public let fillWhite: Double
    public let fillAlpha: Double
    public let borderWhite: Double
    public let borderAlpha: Double
    public let borderWidth: Double
    public let separatorWhite: Double
    public let separatorAlpha: Double
    public let cornerRadius: Double
    public let horizontalInset: Double
    public let useDarkInkSurface: Bool

    public static func resolve(
        settings: MessagesCanvasSettings,
        globalTransparency: Double,
        isDark: Bool,
        middlePolarity: TextPolarity,
        hasWallpaper: Bool,
        reduceTransparency: Bool = false
    ) -> LKMessagesSurfaceStyle {
        let clamped = settings.clamped()
        let optics = LKGlobalGlassMaterialCurve.resolve(
            transparency: globalTransparency,
            isDark: isDark,
            reduceTransparency: reduceTransparency
        )
        let density = optics.tintDensity
        let prefersDarkCard = isDark || (hasWallpaper && middlePolarity == .lightInkOnDarkGlass)

        let fillWhite: Double = prefersDarkCard ? 0.11 : 0.99
        let fillAlpha: Double
        if reduceTransparency {
            fillAlpha = 0.88
        } else if hasWallpaper {
            // Smooth monotonic glass density over custom photo wallpaper:
            // default 90% transparency (density 0.10) stays airy yet crisp (~0.24 dark / ~0.34 light).
            let base = prefersDarkCard ? 0.20 : 0.30
            let span = prefersDarkCard ? 0.56 : 0.54
            fillAlpha = min(max(base + pow(density, 1.15) * span, 0.18), 0.86)
        } else {
            // Without wallpaper, render subtle elevated grouped cards against the host list background.
            let base = prefersDarkCard ? 0.10 : 0.84
            let span = prefersDarkCard ? 0.44 : 0.14
            fillAlpha = min(max(base + pow(density, 1.10) * span, 0.08), 0.96)
        }

        let borderWhite: Double = prefersDarkCard ? 1.0 : 0.0
        let borderAlpha: Double
        if !clamped.showHairlineBorder {
            borderAlpha = 0.0
        } else if prefersDarkCard {
            borderAlpha = hasWallpaper ? 0.14 : 0.10
        } else {
            borderAlpha = hasWallpaper ? 0.10 : 0.06
        }

        let separatorWhite: Double = prefersDarkCard ? 1.0 : 0.0
        let separatorAlpha: Double = prefersDarkCard ? 0.09 : 0.07

        return LKMessagesSurfaceStyle(
            fillWhite: fillWhite,
            fillAlpha: fillAlpha,
            borderWhite: borderWhite,
            borderAlpha: borderAlpha,
            borderWidth: clamped.showHairlineBorder ? LKDesignTokens.hairlineBorderWidth : 0.0,
            separatorWhite: separatorWhite,
            separatorAlpha: separatorAlpha,
            cornerRadius: clamped.cornerRadius,
            horizontalInset: clamped.horizontalInset,
            useDarkInkSurface: prefersDarkCard
        )
    }
}
