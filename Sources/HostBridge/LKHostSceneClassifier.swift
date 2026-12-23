import Foundation
import LuminaCore

/// Canonical 4 root tabs surfaced in the floating Liquid Glass Dock.
public enum LKHostTabKind: Int, CaseIterable, Codable, Equatable, Sendable {
    case home = 0
    case friends = 1
    case messages = 2
    case profile = 3

    public var displayTitle: String {
        switch self {
        case .home: return "首页"
        case .friends: return "朋友"
        case .messages: return "消息"
        case .profile: return "我"
        }
    }

    public var inactiveSymbolName: String {
        switch self {
        case .home: return "house"
        case .friends: return "person.2"
        case .messages: return "ellipsis.message"
        case .profile: return "person"
        }
    }

    public var activeSymbolName: String {
        switch self {
        case .home: return "house.fill"
        case .friends: return "person.2.fill"
        case .messages: return "ellipsis.message.fill"
        case .profile: return "person.fill"
        }
    }
}

/// Public UIKit observable signals used to classify the active host screen into our 6-Scope router.
/// Strictly clean-room: relies only on standard UIKit properties and generic semantic tokens.
public struct LKHostViewSignal: Equatable, Sendable {
    public var className: String
    public var ancestorClassNames: [String]
    public var navigationTitle: String?
    public var tabBarTitle: String?
    public var selectedRootTab: LKHostTabKind?
    public var navigationStackDepth: Int
    public var isPresentedModal: Bool
    public var isSystemModal: Bool
    public var hasChatTextInput: Bool
    public var visibleButtonLabels: [String]

    public init(
        className: String,
        ancestorClassNames: [String] = [],
        navigationTitle: String? = nil,
        tabBarTitle: String? = nil,
        selectedRootTab: LKHostTabKind? = nil,
        navigationStackDepth: Int = 1,
        isPresentedModal: Bool = false,
        isSystemModal: Bool = false,
        hasChatTextInput: Bool = false,
        visibleButtonLabels: [String] = []
    ) {
        self.className = className
        self.ancestorClassNames = ancestorClassNames
        self.navigationTitle = navigationTitle
        self.tabBarTitle = tabBarTitle
        self.selectedRootTab = selectedRootTab
        self.navigationStackDepth = max(1, navigationStackDepth)
        self.isPresentedModal = isPresentedModal
        self.isSystemModal = isSystemModal
        self.hasChatTextInput = hasChatTextInput
        self.visibleButtonLabels = visibleButtonLabels
    }
}

/// Sanitized, zero-PII diagnostic snapshot surfaced in LuminaSettingsUI for safe troubleshooting.
public struct LKHostDiagnosticSnapshot: Equatable, Sendable {
    public var activeScope: SceneScope
    public var topViewControllerClass: String
    public var tabBarAdapterSummary: String
    public var tabBindingDetails: String
    public var detectedTabLabels: [String]
    public var selectedTab: LKHostTabKind?
    public var friendsUnreadCount: Int
    public var messagesUnreadCount: Int
    public var isHostHookInstalled: Bool
    public var hostSDKInfo: String
    public var lastActionDiagnostic: String
    public var feedPresentationSummary: String
    public var messagesCanvasSummary: String
    public var profileCanvasSummary: String
    public var xTimelineSkinSummary: String
    public var chatRoomCanvasSummary: String
    public var dmBridgeSummary: String
    public var recallVaultSummary: String

    public init(
        activeScope: SceneScope = .other,
        topViewControllerClass: String = "Unknown",
        tabBarAdapterSummary: String = "未检测到宿主底栏（安全透传）",
        tabBindingDetails: String = "无",
        detectedTabLabels: [String] = [],
        selectedTab: LKHostTabKind? = nil,
        friendsUnreadCount: Int = 0,
        messagesUnreadCount: Int = 0,
        isHostHookInstalled: Bool = false,
        hostSDKInfo: String = "未探测",
        lastActionDiagnostic: String = "无",
        feedPresentationSummary: String = "",
        messagesCanvasSummary: String = "",
        profileCanvasSummary: String = "",
        xTimelineSkinSummary: String = "",
        chatRoomCanvasSummary: String = "",
        dmBridgeSummary: String = "",
        recallVaultSummary: String = ""
    ) {
        self.activeScope = activeScope
        self.topViewControllerClass = topViewControllerClass
        self.tabBarAdapterSummary = tabBarAdapterSummary
        self.tabBindingDetails = tabBindingDetails
        self.detectedTabLabels = detectedTabLabels
        self.selectedTab = selectedTab
        self.friendsUnreadCount = max(0, friendsUnreadCount)
        self.messagesUnreadCount = max(0, messagesUnreadCount)
        self.isHostHookInstalled = isHostHookInstalled
        self.hostSDKInfo = hostSDKInfo
        self.lastActionDiagnostic = lastActionDiagnostic
        self.feedPresentationSummary = feedPresentationSummary
        self.messagesCanvasSummary = messagesCanvasSummary
        self.profileCanvasSummary = profileCanvasSummary
        self.xTimelineSkinSummary = xTimelineSkinSummary
        self.chatRoomCanvasSummary = chatRoomCanvasSummary
        self.dmBridgeSummary = dmBridgeSummary
        self.recallVaultSummary = recallVaultSummary
    }

    public func formattedReport() -> String {
        let tabsDesc = detectedTabLabels.isEmpty ? "无" : detectedTabLabels.joined(separator: " / ")
        let activeTabDesc = selectedTab?.displayTitle ?? "未定位"
        let feedLine = feedPresentationSummary.isEmpty ? "" : "\n全屏背景清理: \(feedPresentationSummary)"
        let messagesLine = messagesCanvasSummary.isEmpty ? "" : "\n消息页画布: \(messagesCanvasSummary)"
        let profileLine = profileCanvasSummary.isEmpty ? "" : "\n主页画布: \(profileCanvasSummary)"
        let xSkinLine = xTimelineSkinSummary.isEmpty ? "" : "\n首页 X 皮肤: \(xTimelineSkinSummary)"
        let chatLine = chatRoomCanvasSummary.isEmpty ? "" : "\n聊天页画布: \(chatRoomCanvasSummary)"
        let dmLine = dmBridgeSummary.isEmpty ? "" : "\n悬浮私信桥接: \(dmBridgeSummary)"
        let recallLine = recallVaultSummary.isEmpty ? "" : "\n本地防撤回: \(recallVaultSummary)"
        return """
        LuminaKit \(LuminaVersion.semanticVersion) [\(LuminaVersion.milestoneTag)]
        生命周期桥接: \(isHostHookInstalled ? "已启用" : "未启用（沙箱/关闭）")
        宿主 SDK 信息: \(hostSDKInfo)
        当前 6-Scope: \(activeScope.rawValue)
        顶层页面类: \(topViewControllerClass)
        底栏适配: \(tabBarAdapterSummary)
        识别标签: \(tabsDesc)（当前: \(activeTabDesc)）
        绑定细节: \(tabBindingDetails)\(feedLine)\(messagesLine)\(profileLine)\(xSkinLine)\(chatLine)\(dmLine)\(recallLine)
        最近操作: \(lastActionDiagnostic)
        动态未读数: 朋友=\(friendsUnreadCount), 消息=\(messagesUnreadCount)
        零音频约束: \(LuminaVersion.zeroAudioEnforced ? "已强制验证" : "异常")
        """
    }
}

/// Pure-Swift dock visibility policy preventing dual-bar disappearance on root screens
/// while keeping the dock hidden on pushed details, modals, and excluded sensitive screens.
public enum LKDockVisibilityPolicy {
    public static func shouldShowDock(
        shouldSuppressHostBar: Bool,
        scope: SceneScope,
        selectedTab: LKHostTabKind?,
        isPushedOrModal: Bool,
        isExcludedScreen: Bool,
        mountMode: LKDockMountMode = .windowFallback,
        hostBarDesiredVisible: Bool = true
    ) -> Bool {
        guard shouldSuppressHostBar, !isExcludedScreen else {
            return false
        }
        if mountMode == .sameLayerAsHostBar {
            // Same-layer dock lives beneath pushed/modal views naturally, so it mirrors the
            // host bar's own visibility intent and stays visible in place for swipe-back reveals!
            guard hostBarDesiredVisible else {
                return false
            }
            if scope == .chatRoom || scope == .profileOther {
                return !isPushedOrModal
            }
            return true
        }
        guard !isPushedOrModal else {
            return false
        }
        switch scope {
        case .homeFeed, .messages, .profileSelf:
            return true
        case .chatRoom, .profileOther:
            return false
        case .other:
            // On a non-modal, non-pushed, non-excluded root screen where the host bar IS bound
            // and suppressed (e.g. Friends tab, cold-launch transient, or host custom tab),
            // keep the floating dock visible instead of leaving zero bottom bars on screen.
            _ = selectedTab
            return true
        }
    }
}

/// Fail-closed 6-Scope classifier for host UIKit view controllers.
/// Sensitive/unknown/modal scenes ALWAYS resolve to `.other` (pure passthrough).
public enum LKHostSceneClassifier {
    private static let excludedClassTokens: [String] = [
        "uialertcontroller",
        "phpicker",
        "sfsafari",
        "skstore",
        "luminasettings",
        "lksettingsdetail",
        "motiondemo",
        "login",
        "signin",
        "oauth",
        "authenticate",
        "authorization",
        "authview",
        "authcontroller",
        "realnameauth",
        "verify",
        "captcha",
        "faceid",
        "faceverify",
        "payment",
        "payview",
        "checkout",
        "cashier",
        "orderconfirm",
        "iap",
        "livebroadcast",
        "liveroom",
        "liveanchor",
        "camera",
        "videorecord",
        "recordview",
        "recordcontroller",
        "shoot",
        "capture",
        "publish",
        "studio",
        "composer",
        "qrcode",
        "scanner",
        "scanview",
        "webview",
        "awesearch",
        "awecomment",
        "awecommentpanel",
        "commentlist",
        "commentcontainer",
        "commentsheet",
        "commentpanel",
        "commentview",
        "awesharepanel",
        "sharepanel",
        "aweliveaudience",
        "aweliveroom",
        "aweimagebrowser",
        "awephotobrowser",
        "awepuremode",
        "awevideoedit",
        "awevideorecord",
        "awemini",
        "awefloatwindow",
    ]

    private static let chatClassTokens: [String] = [
        "chatroom",
        "chatview",
        "conversationdetail",
        "imchat",
        "immessage",
        "privatechat",
        "messagedetail",
        "sessionview",
        "directmessage",
        "aweimchat",
        "aweimconversation",
        "aweimmessage",
    ]

    private static let otherProfileClassTokens: [String] = [
        "otherprofile",
        "userprofile",
        "userhome",
        "guestprofile",
        "profiledetail",
        "authorprofile",
        "aweuserprofile",
    ]

    private static let selfProfileClassTokens: [String] = [
        "selfprofile",
        "myprofile",
        "mineprofile",
        "personalprofile",
        "awemyprofile",
        "aweselfprofile",
        "aweuserhomeviewcontroller",
    ]

    private static let messagesInboxClassTokens: [String] = [
        "messagelist",
        "conversationlist",
        "sessionlist",
        "imlist",
        "noticecenter",
        "inbox",
        "aweimsessionlist",
        "aweimmessagelist",
        "aweimchatlist",
        "aweiminbox",
    ]

    private static let homeFeedClassTokens: [String] = [
        "homefeed",
        "recommendfeed",
        "feedcontainer",
        "mainfeed",
        "awefeedtableviewcontroller",
        "awenormalmodetabbarcontroller",
        "awenewfeed",
    ]

    /// Returns `true` when the given view controller class name represents a sensitive,
    /// camera, live-room, search, payment, or system screen where the floating dock must stay hidden.
    public static func isExcludedClass(_ className: String) -> Bool {
        let lowered = className.lowercased()
        return excludedClassTokens.contains { lowered.contains($0) }
    }

    /// Returns `true` when the given view/controller class name represents an overlay panel
    /// (such as Douyin's animated half-sheet Comment panel) that sits over a root tab without replacing it.
    public static func isExcludedOverlayClass(_ className: String) -> Bool {
        let lowered = className.lowercased()
        let overlayTokens = [
            "awecomment",
            "commentpanel",
            "commentcontainer",
            "commentlist",
            "commentsheet",
            "commentinput",
            "awesharepanel",
            "sharepanel",
            "aweliveroom",
            "aweliveaudience",
            "awesearch",
            "aweimagebrowser",
            "awephotobrowser",
        ]
        return overlayTokens.contains { lowered.contains($0) }
    }

    /// Maps a visible UIKit tab label to one of the 4 canonical dock tabs.
    public static func matchTabKind(from rawText: String?) -> LKHostTabKind? {
        guard let rawText else { return nil }
        let normalized = rawText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty else { return nil }

        if normalized == "首页" || normalized == "推荐" || normalized == "home" {
            return .home
        }
        if normalized == "朋友" || normalized == "好友" || normalized == "friends" {
            return .friends
        }
        if normalized == "消息" || normalized == "私信" || normalized == "messages" || normalized == "inbox" {
            return .messages
        }
        if normalized == "我" || normalized == "我的" || normalized == "me" || normalized == "profile" {
            return .profile
        }
        return nil
    }

    /// Classifies an observable UIKit view signal into one of the 6 isolated `SceneScope` values.
    public static func classify(_ signal: LKHostViewSignal) -> SceneScope {
        if signal.isSystemModal {
            return .other
        }

        let loweredClass = signal.className.lowercased()
        let loweredAncestors = signal.ancestorClassNames.map { $0.lowercased() }
        let allClasses = [loweredClass] + loweredAncestors

        // 1. Fail-closed safety exclusion FIRST: sensitive/camera/live/payment/system screens always passthrough.
        for cls in allClasses {
            for token in excludedClassTokens where cls.contains(token) {
                return .other
            }
        }

        let isDetailOrModal = (signal.navigationStackDepth > 1) || signal.isPresentedModal

        // 2. Pushed detail or modal screens: distinguish Chat Room and Others' Profile strictly from root tabs.
        if isDetailOrModal {
            let isChatClass = chatClassTokens.contains { loweredClass.contains($0) }
            let isInboxClass = messagesInboxClassTokens.contains { loweredClass.contains($0) }
            if (isChatClass || signal.hasChatTextInput) && !isInboxClass {
                return .chatRoom
            }

            let isOtherProfileClass = otherProfileClassTokens.contains { loweredClass.contains($0) }
            let normalizedButtons = Set(signal.visibleButtonLabels.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            let hasOtherProfileActionPair = normalizedButtons.contains("私信") &&
                (normalizedButtons.contains("关注") || normalizedButtons.contains("已关注") || normalizedButtons.contains("互相关注"))
            if isOtherProfileClass || hasOtherProfileActionPair {
                return .profileOther
            }

            return .other
        }

        // 3. Root tab screens: trust confirmed selected root tab first.
        if let rootTab = signal.selectedRootTab {
            switch rootTab {
            case .home: return .homeFeed
            case .messages: return .messages
            case .profile: return .profileSelf
            case .friends: return .other
            }
        }

        // 4. Fallback root heuristics from tabBarTitle / navigationTitle / generic class names.
        if let tabMatch = matchTabKind(from: signal.tabBarTitle) ?? matchTabKind(from: signal.navigationTitle) {
            switch tabMatch {
            case .home: return .homeFeed
            case .messages: return .messages
            case .profile: return .profileSelf
            case .friends: return .other
            }
        }

        if messagesInboxClassTokens.contains(where: { loweredClass.contains($0) }) {
            return .messages
        }
        if selfProfileClassTokens.contains(where: { loweredClass.contains($0) }) {
            return .profileSelf
        }
        if homeFeedClassTokens.contains(where: { loweredClass.contains($0) }) {
            return .homeFeed
        }

        return .other
    }
}
