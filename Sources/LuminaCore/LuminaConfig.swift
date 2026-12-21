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

public struct LuminaConfig: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var glassDockEnabled: Bool
    public var messagesCanvasEnabled: Bool
    public var chatRoomCanvasEnabled: Bool
    public var profileCanvasEnabled: Bool
    public var xHomeFeedEnabled: Bool
    /// M7 anti-recall vault is OFF by default and compile-time removable.
    public var recallVaultEnabled: Bool
    public var appearanceMode: AppearanceMode
    public var mainPageBrightWallpaperStrategy: MainPageBrightWallpaperStrategy
    public var homePortraitLayoutMode: HomePortraitLayoutMode
    public var backdrop: BackdropScopeSettings
    public var dmNotification: DMNotificationSettings

    public static let `default` = LuminaConfig()

    public init(
        schemaVersion: Int = 1,
        glassDockEnabled: Bool = true,
        messagesCanvasEnabled: Bool = true,
        chatRoomCanvasEnabled: Bool = true,
        profileCanvasEnabled: Bool = true,
        xHomeFeedEnabled: Bool = true,
        recallVaultEnabled: Bool = false,
        appearanceMode: AppearanceMode = .system,
        mainPageBrightWallpaperStrategy: MainPageBrightWallpaperStrategy = .smartInvert,
        homePortraitLayoutMode: HomePortraitLayoutMode = .fullscreenWithBottomGradient,
        backdrop: BackdropScopeSettings = .default,
        dmNotification: DMNotificationSettings = .default
    ) {
        self.schemaVersion = schemaVersion
        self.glassDockEnabled = glassDockEnabled
        self.messagesCanvasEnabled = messagesCanvasEnabled
        self.chatRoomCanvasEnabled = chatRoomCanvasEnabled
        self.profileCanvasEnabled = profileCanvasEnabled
        self.xHomeFeedEnabled = xHomeFeedEnabled
        self.recallVaultEnabled = recallVaultEnabled
        self.appearanceMode = appearanceMode
        self.mainPageBrightWallpaperStrategy = mainPageBrightWallpaperStrategy
        self.homePortraitLayoutMode = homePortraitLayoutMode
        self.backdrop = backdrop
        self.dmNotification = dmNotification
    }

    public func clamped() -> LuminaConfig {
        var copy = self
        copy.backdrop = backdrop.clamped()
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
