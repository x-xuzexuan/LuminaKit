import Foundation

public enum AppearanceMode: String, Codable, Equatable, CaseIterable, Sendable {
    case system
    case light
    case dark
}

public enum MainPageBrightWallpaperStrategy: String, Codable, Equatable, CaseIterable, Sendable {
    case smartInvert
    case darkVeil
}

public enum HomePortraitLayoutMode: String, Codable, Equatable, CaseIterable, Sendable {
    case fullscreenWithBottomGradient
    case safeViewportCard
}

public enum MotionIntensity: String, Codable, Equatable, CaseIterable, Sendable {
    case standard
    case reduced
}

public enum DockRenderStyle: String, Codable, Equatable, CaseIterable, Sendable {
    /// True native iOS 26/27 `UITabBarController` + `UISearchTab` Liquid Glass droplet lens.
    case nativeUITabBar
    /// Custom `UIGlassEffect` capsule + `LKGlassCircleButton` fallback (global slider controllable).
    case customGlassCapsule
}

public enum NotificationMountMode: String, Codable, Equatable, CaseIterable, Sendable {
    case hostOverlay
    case detachedWindow
}

public struct BackdropScopeSettings: Codable, Equatable, Sendable {
    public var homeEnabled: Bool
    public var messagesEnabled: Bool
    public var profileEnabled: Bool
    public var profileOtherEnabled: Bool
    public var chatRoomEnabled: Bool
    public var blurRadius: Double
    public var darkModeDimming: Double
    public var lightModeDimming: Double

    public static let `default` = BackdropScopeSettings(
        homeEnabled: true,
        messagesEnabled: true,
        profileEnabled: true,
        profileOtherEnabled: true,
        chatRoomEnabled: true,
        blurRadius: 12.0,
        darkModeDimming: 0.28,
        lightModeDimming: 0.08
    )

    public init(
        homeEnabled: Bool = true,
        messagesEnabled: Bool = true,
        profileEnabled: Bool = true,
        profileOtherEnabled: Bool = true,
        chatRoomEnabled: Bool = true,
        blurRadius: Double = 12.0,
        darkModeDimming: Double = 0.28,
        lightModeDimming: Double = 0.08
    ) {
        self.homeEnabled = homeEnabled
        self.messagesEnabled = messagesEnabled
        self.profileEnabled = profileEnabled
        self.profileOtherEnabled = profileOtherEnabled
        self.chatRoomEnabled = chatRoomEnabled
        self.blurRadius = blurRadius
        self.darkModeDimming = darkModeDimming
        self.lightModeDimming = lightModeDimming
    }

    public func clamped() -> BackdropScopeSettings {
        BackdropScopeSettings(
            homeEnabled: homeEnabled,
            messagesEnabled: messagesEnabled,
            profileEnabled: profileEnabled,
            profileOtherEnabled: profileOtherEnabled,
            chatRoomEnabled: chatRoomEnabled,
            blurRadius: min(max(blurRadius, 0.0), 32.0),
            darkModeDimming: min(max(darkModeDimming, 0.0), 0.85),
            lightModeDimming: min(max(lightModeDimming, 0.0), 0.65)
        )
    }

    public func isEnabled(for scope: SceneScope) -> Bool {
        switch scope {
        case .homeFeed: return homeEnabled
        case .messages: return messagesEnabled
        case .chatRoom: return chatRoomEnabled
        case .profileSelf: return profileEnabled
        case .profileOther: return profileOtherEnabled
        case .other: return false
        }
    }

    public var normalizedBlurStrength: Double {
        min(max(blurRadius / 32.0, 0.0), 1.0)
    }

    public func dimming(for style: ResolvedInterfaceStyle) -> Double {
        switch style {
        case .light: return min(max(lightModeDimming, 0.0), 0.65)
        case .dark: return min(max(darkModeDimming, 0.0), 0.85)
        }
    }
}

/// DM notification settings. Strictly silent by design: zero audio fields exist.
public struct DMNotificationSettings: Codable, Equatable, Sendable {
    public static let minAutoDismissSeconds: Double = 2.0
    public static let maxAutoDismissSeconds: Double = 10.0
    public static let defaultAutoDismissSeconds: Double = 5.0

    public var enabled: Bool
    /// M1 initial tuning default: 5.0s, user-configurable within 2.0...10.0s.
    public var autoDismissSeconds: Double
    /// When false, banner hides body text and shows "收到一条新私信".
    public var showMessagePreview: Bool
    public var motionIntensity: MotionIntensity
    public var mountMode: NotificationMountMode
    public var suppressDuringLiveAndCamera: Bool
    public var suppressDuringLandscapeVideo: Bool
    public var allowNonFocusBannerWhileNormalTyping: Bool
    /// Haptics disabled by default per spec; optional future toggle.
    public var hapticsEnabled: Bool

    public static let `default` = DMNotificationSettings()

    public init(
        enabled: Bool = true,
        autoDismissSeconds: Double = DMNotificationSettings.defaultAutoDismissSeconds,
        showMessagePreview: Bool = true,
        motionIntensity: MotionIntensity = .standard,
        mountMode: NotificationMountMode = .hostOverlay,
        suppressDuringLiveAndCamera: Bool = true,
        suppressDuringLandscapeVideo: Bool = true,
        allowNonFocusBannerWhileNormalTyping: Bool = true,
        hapticsEnabled: Bool = false
    ) {
        self.enabled = enabled
        self.autoDismissSeconds = autoDismissSeconds
        self.showMessagePreview = showMessagePreview
        self.motionIntensity = motionIntensity
        self.mountMode = mountMode
        self.suppressDuringLiveAndCamera = suppressDuringLiveAndCamera
        self.suppressDuringLandscapeVideo = suppressDuringLandscapeVideo
        self.allowNonFocusBannerWhileNormalTyping = allowNonFocusBannerWhileNormalTyping
        self.hapticsEnabled = hapticsEnabled
    }

    public func clamped() -> DMNotificationSettings {
        DMNotificationSettings(
            enabled: enabled,
            autoDismissSeconds: min(
                max(autoDismissSeconds, Self.minAutoDismissSeconds),
                Self.maxAutoDismissSeconds
            ),
            showMessagePreview: showMessagePreview,
            motionIntensity: motionIntensity,
            mountMode: mountMode,
            suppressDuringLiveAndCamera: suppressDuringLiveAndCamera,
            suppressDuringLandscapeVideo: suppressDuringLandscapeVideo,
            allowNonFocusBannerWhileNormalTyping: allowNonFocusBannerWhileNormalTyping,
            hapticsEnabled: hapticsEnabled
        )
    }
}

/// Global Liquid Glass translucency / tint density setting applied across every module
/// (floating DM banner, chat window & bubbles, dock, Home feed, Messages, Self Profile, Others' Profile, Settings).
public struct GlobalGlassMaterialSettings: Codable, Equatable, Sendable {
    /// Normalized transparency in `0.0...1.0`:
    /// - `1.0` (100%): Maximum optical transparency (`.clear`, 0% tint) for vivid refraction.
    /// - `0.0` (0%): Maximum tinted opacity (`.regular` + contrast tint) for maximum legibility.
    public var transparency: Double

    public static let `default` = GlobalGlassMaterialSettings(transparency: 0.90)

    public init(transparency: Double = 0.90) {
        self.transparency = transparency
    }

    public var tintDensity: Double {
        min(max(1.0 - transparency, 0.0), 1.0)
    }

    public var transparencyPercent: Int {
        Int((min(max(transparency, 0.0), 1.0) * 100.0).rounded())
    }

    public var tintDensityPercent: Int {
        100 - transparencyPercent
    }

    public var tierDescription: String {
        switch transparencyPercent {
        case 80...100: return "极清透明"
        case 56..<80: return "柔润通透"
        case 30..<56: return "均衡折射"
        default: return "高对比色调"
        }
    }

    public func clamped() -> GlobalGlassMaterialSettings {
        let clampedVal = min(max(transparency, 0.0), 1.0)
        // Quantize to 1% precision so displayed integer value and optical curve stay strictly identical.
        let quantized = (clampedVal * 100.0).rounded() / 100.0
        return GlobalGlassMaterialSettings(transparency: quantized)
    }
}

/// M3 Messages page (`MessagesCanvas`) appearance & layout settings.
/// Strictly zero-audio and fully reversible at runtime without restart.
public struct MessagesCanvasSettings: Codable, Equatable, Sendable {
    public static let minCornerRadius: Double = 12.0
    public static let maxCornerRadius: Double = 28.0
    public static let defaultCornerRadius: Double = 22.0

    public static let minHorizontalInset: Double = 0.0
    public static let maxHorizontalInset: Double = 20.0
    public static let defaultHorizontalInset: Double = 12.0

    /// Render adjacent conversation rows as grouped floating Liquid Glass cards.
    public var groupedCardsEnabled: Bool
    /// Outer corner radius (pt) for grouped cards (clamped to `12...28`).
    public var cornerRadius: Double
    /// Horizontal card inset (pt) from screen edges (clamped to `0...20`).
    public var horizontalInset: Double
    /// Subtle specular hairline outline around each card group.
    public var showHairlineBorder: Bool
    /// Make opaque top navigation/header containers transparent over the custom wallpaper.
    public var transparentizeHeader: Bool
    /// Suppress harsh native table separators in favor of soft hairline card dividers.
    public var clearSeparators: Bool

    public static let `default` = MessagesCanvasSettings()

    public init(
        groupedCardsEnabled: Bool = true,
        cornerRadius: Double = MessagesCanvasSettings.defaultCornerRadius,
        horizontalInset: Double = MessagesCanvasSettings.defaultHorizontalInset,
        showHairlineBorder: Bool = true,
        transparentizeHeader: Bool = true,
        clearSeparators: Bool = true
    ) {
        self.groupedCardsEnabled = groupedCardsEnabled
        self.cornerRadius = cornerRadius
        self.horizontalInset = horizontalInset
        self.showHairlineBorder = showHairlineBorder
        self.transparentizeHeader = transparentizeHeader
        self.clearSeparators = clearSeparators
    }

    public func clamped() -> MessagesCanvasSettings {
        MessagesCanvasSettings(
            groupedCardsEnabled: groupedCardsEnabled,
            cornerRadius: min(max(cornerRadius, Self.minCornerRadius), Self.maxCornerRadius),
            horizontalInset: min(max(horizontalInset, Self.minHorizontalInset), Self.maxHorizontalInset),
            showHairlineBorder: showHairlineBorder,
            transparentizeHeader: transparentizeHeader,
            clearSeparators: clearSeparators
        )
    }
}

/// M5 Profile page (`ProfileCanvas`) appearance settings with strict self/other isolation.
/// Strictly zero-audio and fully reversible at runtime without restart.
public struct ProfileCanvasSettings: Codable, Equatable, Sendable {
    public static let minCornerRadius: Double = 12.0
    public static let maxCornerRadius: Double = 32.0
    public static let defaultCornerRadius: Double = 24.0

    public static let minHorizontalInset: Double = 0.0
    public static let maxHorizontalInset: Double = 20.0
    public static let defaultHorizontalInset: Double = 12.0

    /// Allow gentle adaptive translucent glass & wallpaper reveal on Others' Profile (`.profileOther`).
    /// Never wraps cards or touches author action buttons (`关注`/`私信`) or media grids.
    public var otherProfileGlassEnabled: Bool
    /// Render a subtle Liquid Glass card behind the Self Profile info block (`.profileSelf` only).
    public var glassHeaderCardEnabled: Bool
    /// Make opaque top navigation chrome transparent over the custom wallpaper.
    public var transparentizeHeader: Bool
    /// Make the horizontal `作品 / 喜欢` tab strip transparent over the custom wallpaper (`.profileSelf` only).
    public var transparentizeTabStrip: Bool
    /// Outer corner radius (pt) for Self Profile glass header card (clamped to `12...32`).
    public var headerCornerRadius: Double
    /// Horizontal inset (pt) for Self Profile glass header card (clamped to `0...20`).
    public var headerHorizontalInset: Double
    /// Subtle specular hairline outline around the Self Profile glass header card.
    public var showHairlineBorder: Bool

    public static let `default` = ProfileCanvasSettings()

    public init(
        otherProfileGlassEnabled: Bool = true,
        glassHeaderCardEnabled: Bool = true,
        transparentizeHeader: Bool = true,
        transparentizeTabStrip: Bool = true,
        headerCornerRadius: Double = ProfileCanvasSettings.defaultCornerRadius,
        headerHorizontalInset: Double = ProfileCanvasSettings.defaultHorizontalInset,
        showHairlineBorder: Bool = true
    ) {
        self.otherProfileGlassEnabled = otherProfileGlassEnabled
        self.glassHeaderCardEnabled = glassHeaderCardEnabled
        self.transparentizeHeader = transparentizeHeader
        self.transparentizeTabStrip = transparentizeTabStrip
        self.headerCornerRadius = headerCornerRadius
        self.headerHorizontalInset = headerHorizontalInset
        self.showHairlineBorder = showHairlineBorder
    }

    public func clamped() -> ProfileCanvasSettings {
        ProfileCanvasSettings(
            otherProfileGlassEnabled: otherProfileGlassEnabled,
            glassHeaderCardEnabled: glassHeaderCardEnabled,
            transparentizeHeader: transparentizeHeader,
            transparentizeTabStrip: transparentizeTabStrip,
            headerCornerRadius: min(max(headerCornerRadius, Self.minCornerRadius), Self.maxCornerRadius),
            headerHorizontalInset: min(max(headerHorizontalInset, Self.minHorizontalInset), Self.maxHorizontalInset),
            showHairlineBorder: showHairlineBorder
        )
    }
}

/// Right-side action rail visual style for M6 `XTimelineSkin`.
public enum XActionRailStyle: String, Codable, Equatable, CaseIterable, Sendable {
    case native
    case minimalGlassRail
    case compactDarkScrim
}

/// M6 Home Feed X-style playback skin (`XTimelineSkin`) settings.
/// Strictly zero-audio and fully reversible at runtime without restart.
public struct XTimelineSkinSettings: Codable, Equatable, Sendable {
    public static let minBottomScrimHeight: Double = 120.0
    public static let maxBottomScrimHeight: Double = 280.0
    public static let defaultBottomScrimHeight: Double = 196.0

    public static let minScrimOpacity: Double = 0.0
    public static let maxBottomScrimOpacity: Double = 0.65
    public static let defaultBottomScrimOpacity: Double = 0.36
    public static let maxTopScrimOpacity: Double = 0.50
    public static let defaultTopScrimOpacity: Double = 0.22

    public var bottomScrimEnabled: Bool
    public var bottomScrimHeight: Double
    public var bottomScrimOpacity: Double
    public var topScrimEnabled: Bool
    public var topScrimOpacity: Double
    public var actionRailStyle: XActionRailStyle
    public var clearOpaqueBottomSlabs: Bool
    public var showHairlineRailBorder: Bool

    public static let `default` = XTimelineSkinSettings()

    public init(
        bottomScrimEnabled: Bool = true,
        bottomScrimHeight: Double = XTimelineSkinSettings.defaultBottomScrimHeight,
        bottomScrimOpacity: Double = XTimelineSkinSettings.defaultBottomScrimOpacity,
        topScrimEnabled: Bool = true,
        topScrimOpacity: Double = XTimelineSkinSettings.defaultTopScrimOpacity,
        actionRailStyle: XActionRailStyle = .minimalGlassRail,
        clearOpaqueBottomSlabs: Bool = true,
        showHairlineRailBorder: Bool = true
    ) {
        self.bottomScrimEnabled = bottomScrimEnabled
        self.bottomScrimHeight = bottomScrimHeight
        self.bottomScrimOpacity = bottomScrimOpacity
        self.topScrimEnabled = topScrimEnabled
        self.topScrimOpacity = topScrimOpacity
        self.actionRailStyle = actionRailStyle
        self.clearOpaqueBottomSlabs = clearOpaqueBottomSlabs
        self.showHairlineRailBorder = showHairlineRailBorder
    }

    public func clamped() -> XTimelineSkinSettings {
        XTimelineSkinSettings(
            bottomScrimEnabled: bottomScrimEnabled,
            bottomScrimHeight: min(max(bottomScrimHeight, Self.minBottomScrimHeight), Self.maxBottomScrimHeight),
            bottomScrimOpacity: min(max(bottomScrimOpacity, Self.minScrimOpacity), Self.maxBottomScrimOpacity),
            topScrimEnabled: topScrimEnabled,
            topScrimOpacity: min(max(topScrimOpacity, Self.minScrimOpacity), Self.maxTopScrimOpacity),
            actionRailStyle: actionRailStyle,
            clearOpaqueBottomSlabs: clearOpaqueBottomSlabs,
            showHairlineRailBorder: showHairlineRailBorder
        )
    }
}

/// M7 local anti-recall vault retention settings.
/// Strictly OFF by default (`LuminaConfig.recallVaultEnabled == false`) and compile-time removable.
public struct RecallVaultSettings: Codable, Equatable, Sendable {
    public static let minRetentionDays: Int = 1
    public static let maxRetentionDays: Int = 90
    public static let defaultRetentionDays: Int = 7

    public static let minMaxEntries: Int = 50
    public static let maxMaxEntries: Int = 2_000
    public static let defaultMaxEntries: Int = 500

    public var retentionDays: Int
    public var maxEntries: Int

    public static let `default` = RecallVaultSettings()

    public init(
        retentionDays: Int = RecallVaultSettings.defaultRetentionDays,
        maxEntries: Int = RecallVaultSettings.defaultMaxEntries
    ) {
        self.retentionDays = retentionDays
        self.maxEntries = maxEntries
    }

    public func clamped() -> RecallVaultSettings {
        RecallVaultSettings(
            retentionDays: min(max(retentionDays, Self.minRetentionDays), Self.maxRetentionDays),
            maxEntries: min(max(maxEntries, Self.minMaxEntries), Self.maxMaxEntries)
        )
    }
}

public struct LuminaConfig: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    /// Global master switch for immediate, zero-restart rollback inside the host app.
    public var masterEnabled: Bool
    public var glassDockEnabled: Bool
    public var dockRenderStyle: DockRenderStyle
    public var dockShowLabels: Bool
    public var dockAutoHideOnScroll: Bool
    /// Optional floating `功能` pill overlay; defaults to `false` now that the native Douyin Settings entry is installed.
    public var showFloatingSettingsPill: Bool
    public var backdropMasterEnabled: Bool
    public var messagesCanvasEnabled: Bool
    public var chatRoomCanvasEnabled: Bool
    public var profileCanvasEnabled: Bool
    public var xHomeFeedEnabled: Bool
    /// M7 anti-recall vault is OFF by default and compile-time removable.
    public var recallVaultEnabled: Bool
    public var appearanceMode: AppearanceMode
    public var mainPageBrightWallpaperStrategy: MainPageBrightWallpaperStrategy
    public var homePortraitLayoutMode: HomePortraitLayoutMode
    public var glassMaterial: GlobalGlassMaterialSettings
    public var backdrop: BackdropScopeSettings
    public var messagesCanvas: MessagesCanvasSettings
    public var profileCanvas: ProfileCanvasSettings
    public var xTimelineSkin: XTimelineSkinSettings
    public var recallVault: RecallVaultSettings
    public var dmNotification: DMNotificationSettings

    public static let `default` = LuminaConfig()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case masterEnabled
        case glassDockEnabled
        case dockRenderStyle
        case dockShowLabels
        case dockAutoHideOnScroll
        case showFloatingSettingsPill
        case backdropMasterEnabled
        case messagesCanvasEnabled
        case chatRoomCanvasEnabled
        case profileCanvasEnabled
        case xHomeFeedEnabled
        case recallVaultEnabled
        case appearanceMode
        case mainPageBrightWallpaperStrategy
        case homePortraitLayoutMode
        case glassMaterial
        case backdrop
        case messagesCanvas
        case profileCanvas
        case xTimelineSkin
        case recallVault
        case dmNotification
    }

    public init(
        schemaVersion: Int = 2,
        masterEnabled: Bool = true,
        glassDockEnabled: Bool = true,
        dockRenderStyle: DockRenderStyle = .nativeUITabBar,
        dockShowLabels: Bool = true,
        dockAutoHideOnScroll: Bool = true,
        showFloatingSettingsPill: Bool = false,
        backdropMasterEnabled: Bool = true,
        messagesCanvasEnabled: Bool = true,
        chatRoomCanvasEnabled: Bool = true,
        profileCanvasEnabled: Bool = true,
        xHomeFeedEnabled: Bool = true,
        recallVaultEnabled: Bool = false,
        appearanceMode: AppearanceMode = .system,
        mainPageBrightWallpaperStrategy: MainPageBrightWallpaperStrategy = .smartInvert,
        homePortraitLayoutMode: HomePortraitLayoutMode = .fullscreenWithBottomGradient,
        glassMaterial: GlobalGlassMaterialSettings = .default,
        backdrop: BackdropScopeSettings = .default,
        messagesCanvas: MessagesCanvasSettings = .default,
        profileCanvas: ProfileCanvasSettings = .default,
        xTimelineSkin: XTimelineSkinSettings = .default,
        recallVault: RecallVaultSettings = .default,
        dmNotification: DMNotificationSettings = .default
    ) {
        self.schemaVersion = schemaVersion
        self.masterEnabled = masterEnabled
        self.glassDockEnabled = glassDockEnabled
        self.dockRenderStyle = dockRenderStyle
        self.dockShowLabels = dockShowLabels
        self.dockAutoHideOnScroll = dockAutoHideOnScroll
        self.showFloatingSettingsPill = showFloatingSettingsPill
        self.backdropMasterEnabled = backdropMasterEnabled
        self.messagesCanvasEnabled = messagesCanvasEnabled
        self.chatRoomCanvasEnabled = chatRoomCanvasEnabled
        self.profileCanvasEnabled = profileCanvasEnabled
        self.xHomeFeedEnabled = xHomeFeedEnabled
        self.recallVaultEnabled = recallVaultEnabled
        self.appearanceMode = appearanceMode
        self.mainPageBrightWallpaperStrategy = mainPageBrightWallpaperStrategy
        self.homePortraitLayoutMode = homePortraitLayoutMode
        self.glassMaterial = glassMaterial
        self.backdrop = backdrop
        self.messagesCanvas = messagesCanvas
        self.profileCanvas = profileCanvas
        self.xTimelineSkin = xTimelineSkin
        self.recallVault = recallVault
        self.dmNotification = dmNotification
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 2
        self.masterEnabled = try c.decodeIfPresent(Bool.self, forKey: .masterEnabled) ?? true
        self.glassDockEnabled = try c.decodeIfPresent(Bool.self, forKey: .glassDockEnabled) ?? true
        self.dockRenderStyle = try c.decodeIfPresent(DockRenderStyle.self, forKey: .dockRenderStyle) ?? .nativeUITabBar
        self.dockShowLabels = try c.decodeIfPresent(Bool.self, forKey: .dockShowLabels) ?? true
        self.dockAutoHideOnScroll = try c.decodeIfPresent(Bool.self, forKey: .dockAutoHideOnScroll) ?? true
        self.showFloatingSettingsPill = try c.decodeIfPresent(Bool.self, forKey: .showFloatingSettingsPill) ?? false
        self.backdropMasterEnabled = try c.decodeIfPresent(Bool.self, forKey: .backdropMasterEnabled) ?? true
        self.messagesCanvasEnabled = try c.decodeIfPresent(Bool.self, forKey: .messagesCanvasEnabled) ?? true
        self.chatRoomCanvasEnabled = try c.decodeIfPresent(Bool.self, forKey: .chatRoomCanvasEnabled) ?? true
        self.profileCanvasEnabled = try c.decodeIfPresent(Bool.self, forKey: .profileCanvasEnabled) ?? true
        self.xHomeFeedEnabled = try c.decodeIfPresent(Bool.self, forKey: .xHomeFeedEnabled) ?? true
        self.recallVaultEnabled = try c.decodeIfPresent(Bool.self, forKey: .recallVaultEnabled) ?? false
        self.appearanceMode = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? .system
        self.mainPageBrightWallpaperStrategy = try c.decodeIfPresent(MainPageBrightWallpaperStrategy.self, forKey: .mainPageBrightWallpaperStrategy) ?? .smartInvert
        self.homePortraitLayoutMode = try c.decodeIfPresent(HomePortraitLayoutMode.self, forKey: .homePortraitLayoutMode) ?? .fullscreenWithBottomGradient
        self.glassMaterial = try c.decodeIfPresent(GlobalGlassMaterialSettings.self, forKey: .glassMaterial) ?? .default
        self.backdrop = try c.decodeIfPresent(BackdropScopeSettings.self, forKey: .backdrop) ?? .default
        self.messagesCanvas = try c.decodeIfPresent(MessagesCanvasSettings.self, forKey: .messagesCanvas) ?? .default
        self.profileCanvas = try c.decodeIfPresent(ProfileCanvasSettings.self, forKey: .profileCanvas) ?? .default
        self.xTimelineSkin = try c.decodeIfPresent(XTimelineSkinSettings.self, forKey: .xTimelineSkin) ?? .default
        self.recallVault = try c.decodeIfPresent(RecallVaultSettings.self, forKey: .recallVault) ?? .default
        self.dmNotification = try c.decodeIfPresent(DMNotificationSettings.self, forKey: .dmNotification) ?? .default
    }

    public func clamped() -> LuminaConfig {
        var copy = self
        copy.glassMaterial = glassMaterial.clamped()
        copy.backdrop = backdrop.clamped()
        copy.messagesCanvas = messagesCanvas.clamped()
        copy.profileCanvas = profileCanvas.clamped()
        copy.xTimelineSkin = xTimelineSkin.clamped()
        copy.recallVault = recallVault.clamped()
        copy.dmNotification = dmNotification.clamped()
        return copy
    }

    public mutating func resetToDefaults() {
        self = .default
    }
}

public final class LuminaConfigStore: @unchecked Sendable {
    private let lock = NSLock()
    private let storageURL: URL?
    private var _config: LuminaConfig
    private var observers: [UUID: @Sendable (LuminaConfig) -> Void] = [:]

    public init(storageURL: URL? = nil, initial: LuminaConfig = .default) {
        self.storageURL = storageURL
        if let url = storageURL,
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(LuminaConfig.self, from: data) {
            self._config = decoded.clamped()
        } else {
            self._config = initial.clamped()
        }
    }

    public var config: LuminaConfig {
        lock.lock()
        defer { lock.unlock() }
        return _config
    }

    @discardableResult
    public func update(_ mutate: (inout LuminaConfig) -> Void) -> LuminaConfig {
        let updated: LuminaConfig
        let snapshotObservers: [@Sendable (LuminaConfig) -> Void]
        lock.lock()
        var next = _config
        mutate(&next)
        updated = next.clamped()
        _config = updated
        snapshotObservers = Array(observers.values)
        lock.unlock()

        persist(updated)
        for observer in snapshotObservers {
            observer(updated)
        }
        return updated
    }

    @discardableResult
    public func resetToDefaults() -> LuminaConfig {
        update { $0.resetToDefaults() }
    }

    @discardableResult
    public func addObserver(_ handler: @escaping @Sendable (LuminaConfig) -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        observers[id] = handler
        lock.unlock()
        return id
    }

    public func removeObserver(_ id: UUID) {
        lock.lock()
        observers.removeValue(forKey: id)
        lock.unlock()
    }

    private func persist(_ config: LuminaConfig) {
        guard let url = storageURL else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: url, options: .atomic)
        }
    }
}
