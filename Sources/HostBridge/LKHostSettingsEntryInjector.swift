import Foundation
import CoreGraphics

/// Pure-Swift formatting & geometry helpers for the native Settings-page entry card.
public enum LKSettingsEntryFormatting {
    /// Formats a semantic version string such as `"0.2.10-m2"` into a clean display tag (`"v0.2.10"`).
    public static func shortVersionBadge(from semanticVersion: String) -> String {
        let trimmed = semanticVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "v0.0.0" }
        let base = trimmed.split(separator: "-", maxSplits: 1).first.map(String.init) ?? trimmed
        return base.hasPrefix("v") ? base : "v\(base)"
    }

    /// Clamps card horizontal inset to match standard inset-grouped Settings tables on iPhone/iPad.
    public static func sanitizedCardInset(_ detectedInset: CGFloat?) -> CGFloat {
        guard let inset = detectedInset, inset.isFinite, inset >= 8, inset <= 40 else {
            return 16
        }
        return inset
    }
}

#if canImport(UIKit)
import UIKit
import ObjectiveC.runtime
import LuminaCore

private nonisolated(unsafe) var lkSettingsWrapperAssocKey: UInt8 = 0
private nonisolated(unsafe) var lkOriginalHeaderAssocKey: UInt8 = 0

/// Safe, public-UIKit-only reader for the host app's current logged-in profile metadata.
/// Uses dynamic Objective-C selectors verified on Douyin 41.6.0 (`AWEUserService` / `AWEUserModel` / `AWEURLModel`)
/// and fails closed cleanly to fallback display values whenever unavailable.
public struct LKHostUserProfile: Equatable, Sendable {
    public var displayName: String
    public var subtitleID: String
    public var bio: String?
    public var avatarURL: URL?
    public var isFromHost: Bool

    public static func fallback(version: String = LuminaVersion.semanticVersion) -> LKHostUserProfile {
        LKHostUserProfile(
            displayName: "LuminaKit",
            subtitleID: LKSettingsEntryFormatting.shortVersionBadge(from: version),
            bio: "Liquid Glass 视觉增强",
            avatarURL: nil,
            isFromHost: false
        )
    }

    @MainActor
    public static func currentHostProfile() -> LKHostUserProfile {
        guard let user = resolveCurrentHostUser() else {
            return .fallback()
        }

        let nickname = readString(from: user, selectors: ["nickname"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        let idCandidates = ["uniqueID", "customID", "displayID", "shortID", "userID"]
        let resolvedID = idCandidates.compactMap { sel in
            readString(from: user, selectors: [sel])?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.first(where: { !$0.isEmpty })

        let rawBio = readString(from: user, selectors: ["signature", "profileSignature"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bio = (rawBio?.isEmpty == false) ? rawBio : nil

        let avatarURL = resolveAvatarURL(from: user)

        if (nickname?.isEmpty ?? true) && (resolvedID?.isEmpty ?? true) && avatarURL == nil {
            return .fallback()
        }

        return LKHostUserProfile(
            displayName: (nickname?.isEmpty == false) ? nickname! : "LuminaKit",
            subtitleID: resolvedID ?? LKSettingsEntryFormatting.shortVersionBadge(from: LuminaVersion.semanticVersion),
            bio: bio,
            avatarURL: avatarURL,
            isFromHost: true
        )
    }

    private static func resolveCurrentHostUser() -> NSObject? {
        guard let serviceClass = NSClassFromString("AWEUserService") as? NSObject.Type else {
            return nil
        }
        let sharedSel = NSSelectorFromString("sharedService")
        guard serviceClass.responds(to: sharedSel),
              let service = serviceClass.perform(sharedSel)?.takeUnretainedValue() as? NSObject else {
            return nil
        }

        let currentUserSel = NSSelectorFromString("currentLoginUser")
        guard service.responds(to: currentUserSel),
              let user = service.perform(currentUserSel)?.takeUnretainedValue() as? NSObject else {
            return nil
        }
        return user
    }

    private static func readString(from obj: NSObject, selectors: [String]) -> String? {
        for name in selectors {
            let sel = NSSelectorFromString(name)
            guard obj.responds(to: sel),
                  let val = obj.perform(sel)?.takeUnretainedValue() else {
                continue
            }
            if let str = val as? String, !str.isEmpty {
                return str
            }
            if let num = val as? NSNumber {
                return num.stringValue
            }
        }
        return nil
    }

    private static func resolveAvatarURL(from user: NSObject) -> URL? {
        for modelSelectorName in ["avatarMedium", "avatarThumb", "avatar168", "avatarLarger"] {
            let sel = NSSelectorFromString(modelSelectorName)
            guard user.responds(to: sel),
                  let urlModel = user.perform(sel)?.takeUnretainedValue() as? NSObject else {
                continue
            }
            for listSelectorName in ["originURLList", "URLList"] {
                let listSel = NSSelectorFromString(listSelectorName)
                guard urlModel.responds(to: listSel),
                      let rawList = urlModel.perform(listSel)?.takeUnretainedValue() as? [Any] else {
                    continue
                }
                for item in rawList {
                    if let url = item as? URL {
                        return url
                    }
                    if let str = item as? String, let url = URL(string: str), url.scheme?.hasPrefix("http") == true {
                        return url
                    }
                }
            }
        }
        return nil
    }
}

/// Native Settings-page entry card rendered above Douyin's `账号` section in `AWESettingsTableViewController`.
/// Visual design mirrors the inset-grouped card language: subtle `LuminaKit` section header + rounded white
/// card (`[icon] LuminaKit   v0.2.10 >`). Uses zero private Apple APIs and leaves Douyin's table section/row
/// indices completely untouched.
@MainActor
private final class LKSettingsEntryHeaderView: UIView {
    private let sectionLabel = UILabel()
    private let cardControl = UIControl()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let versionLabel = UILabel()
    private let chevronView = UIImageView()
    private let embeddedHostHeader: UIView?

    private var cardLeadingConstraint: NSLayoutConstraint!
    private var cardTrailingConstraint: NSLayoutConstraint!
    private var sectionLeadingConstraint: NSLayoutConstraint!
    private var currentInset: CGFloat = 16
    private var currentCardBackground: UIColor?
    private var currentTableBackground: UIColor?
    private var customHeaderColor: UIColor?

    var onTap: (() -> Void)?

    private static let sectionTopPadding: CGFloat = 12
    private static let headerLabelHeight: CGFloat = 20
    private static let headerToCardGap: CGFloat = 8
    private static let cardHeight: CGFloat = 54
    private static let bottomGap: CGFloat = 6

    init(embeddedHostHeader: UIView?) {
        self.embeddedHostHeader = embeddedHostHeader
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: Self.baseHeight(with: embeddedHostHeader)))
        setupUI()
        applyTheme()
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: LKSettingsEntryHeaderView, _) in
                self.applyTheme()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    static func baseHeight(with embedded: UIView?) -> CGFloat {
        let hostHeight = (embedded?.bounds.height ?? 0)
        return sectionTopPadding + headerLabelHeight + headerToCardGap + cardHeight + bottomGap + hostHeight
    }

    private func setupUI() {
        backgroundColor = .clear

        sectionLabel.translatesAutoresizingMaskIntoConstraints = false
        sectionLabel.text = "LuminaKit"
        sectionLabel.font = .systemFont(ofSize: 13, weight: .regular)
        sectionLabel.textColor = .secondaryLabel
        addSubview(sectionLabel)

        cardControl.translatesAutoresizingMaskIntoConstraints = false
        cardControl.layer.cornerRadius = 14
        cardControl.layer.cornerCurve = .continuous
        cardControl.layer.masksToBounds = true
        cardControl.clipsToBounds = true
        cardControl.accessibilityLabel = "LuminaKit 设置"
        cardControl.accessibilityTraits = .button
        cardControl.addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        cardControl.addTarget(self, action: #selector(handlePressDown), for: [.touchDown, .touchDragEnter])
        cardControl.addTarget(self, action: #selector(handlePressUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        addSubview(cardControl)

        let iconConfig = UIImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = UIImage(systemName: "sparkles.square.filled.on.square", withConfiguration: iconConfig)
            ?? UIImage(systemName: "sparkles", withConfiguration: iconConfig)
        iconView.contentMode = .scaleAspectFit
        iconView.tintColor = .label
        cardControl.addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "LuminaKit"
        titleLabel.font = .systemFont(ofSize: 16, weight: .regular)
        titleLabel.textColor = .label
        cardControl.addSubview(titleLabel)

        versionLabel.translatesAutoresizingMaskIntoConstraints = false
        versionLabel.text = LKSettingsEntryFormatting.shortVersionBadge(from: LuminaVersion.semanticVersion)
        versionLabel.font = .systemFont(ofSize: 14, weight: .regular)
        versionLabel.textColor = .secondaryLabel
        versionLabel.setContentHuggingPriority(.required, for: .horizontal)
        versionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        cardControl.addSubview(versionLabel)

        let chevronConfig = UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.image = UIImage(systemName: "chevron.right", withConfiguration: chevronConfig)
        chevronView.contentMode = .scaleAspectFit
        chevronView.tintColor = .tertiaryLabel
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        cardControl.addSubview(chevronView)

        sectionLeadingConstraint = sectionLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: currentInset + 14)
        cardLeadingConstraint = cardControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: currentInset)
        cardTrailingConstraint = cardControl.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -currentInset)

        NSLayoutConstraint.activate([
            sectionLeadingConstraint,
            sectionLabel.topAnchor.constraint(equalTo: topAnchor, constant: Self.sectionTopPadding),
            sectionLabel.heightAnchor.constraint(equalToConstant: Self.headerLabelHeight),

            cardLeadingConstraint,
            cardTrailingConstraint,
            cardControl.topAnchor.constraint(equalTo: sectionLabel.bottomAnchor, constant: Self.headerToCardGap),
            cardControl.heightAnchor.constraint(equalToConstant: Self.cardHeight),

            iconView.leadingAnchor.constraint(equalTo: cardControl.leadingAnchor, constant: 16),
            iconView.centerYAnchor.constraint(equalTo: cardControl.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            titleLabel.centerYAnchor.constraint(equalTo: cardControl.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: versionLabel.leadingAnchor, constant: -10),

            chevronView.trailingAnchor.constraint(equalTo: cardControl.trailingAnchor, constant: -16),
            chevronView.centerYAnchor.constraint(equalTo: cardControl.centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 10),

            versionLabel.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -6),
            versionLabel.centerYAnchor.constraint(equalTo: cardControl.centerYAnchor),
        ])

        if let embedded = embeddedHostHeader {
            embedded.translatesAutoresizingMaskIntoConstraints = true
            embedded.autoresizingMask = [.flexibleWidth]
            addSubview(embedded)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let embedded = embeddedHostHeader {
            let y = Self.sectionTopPadding + Self.headerLabelHeight + Self.headerToCardGap + Self.cardHeight + Self.bottomGap
            embedded.frame = CGRect(x: 0, y: y, width: bounds.width, height: embedded.bounds.height)
        }
    }

    func updateMetrics(
        horizontalInset: CGFloat,
        cornerRadius: CGFloat?,
        cardBackground: UIColor?,
        headerColor: UIColor?,
        tableBackground: UIColor? = nil
    ) {
        let clampedInset = LKSettingsEntryFormatting.sanitizedCardInset(horizontalInset)
        if abs(clampedInset - currentInset) > 0.5 {
            currentInset = clampedInset
            cardLeadingConstraint.constant = clampedInset
            cardTrailingConstraint.constant = -clampedInset
            sectionLeadingConstraint.constant = clampedInset + 14
        }
        if let cornerRadius, cornerRadius >= 8, cornerRadius <= 24 {
            cardControl.layer.cornerRadius = cornerRadius
        }
        if let cardBackground {
            currentCardBackground = cardBackground
            if !cardControl.isHighlighted {
                cardControl.backgroundColor = cardBackground
            }
        }
        if let tableBackground {
            currentTableBackground = tableBackground
        }
        if let headerColor {
            customHeaderColor = headerColor
        }
        applyTheme()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyTheme()
    }

    private func resolvedLuminance(of color: UIColor?) -> Double? {
        guard let color else { return nil }
        let resolved = color.resolvedColor(with: traitCollection)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        if resolved.getRed(&r, green: &g, blue: &b, alpha: &a), a >= 0.35 {
            return WCAGContrastChecker.relativeLuminance(r: Double(r), g: Double(g), b: Double(b))
        }
        var w: CGFloat = 0
        if resolved.getWhite(&w, alpha: &a), a >= 0.35 {
            return WCAGContrastChecker.relativeLuminance(r: Double(w), g: Double(w), b: Double(w))
        }
        return nil
    }

    private func applyTheme() {
        let bgColor = currentCardBackground ?? defaultCardBackgroundColor()
        if !cardControl.isHighlighted {
            cardControl.backgroundColor = bgColor
        }
        let cardLum = resolvedLuminance(of: bgColor)
            ?? (traitCollection.userInterfaceStyle == .dark ? 0.12 : 0.96)
        let isLightCard = cardLum >= 0.55

        // Compute foreground colors directly from the RESOLVED card surface luminance so Douyin's
        // in-app Light theme inside a Dark trait can NEVER produce invisible white-on-white text.
        let primaryInk = isLightCard ? UIColor(white: 0.08, alpha: 1.0) : UIColor(white: 0.96, alpha: 1.0)
        let secondaryInk = isLightCard ? UIColor(white: 0.42, alpha: 1.0) : UIColor(white: 0.68, alpha: 1.0)
        let chevronInk = isLightCard ? UIColor(white: 0.56, alpha: 1.0) : UIColor(white: 0.52, alpha: 1.0)

        iconView.tintColor = primaryInk
        titleLabel.textColor = primaryInk
        versionLabel.textColor = secondaryInk
        chevronView.tintColor = chevronInk

        let tableLum = resolvedLuminance(of: currentTableBackground) ?? cardLum
        let isLightTable = tableLum >= 0.55
        if let customHeaderColor,
           let headerLum = resolvedLuminance(of: customHeaderColor),
           abs(headerLum - tableLum) >= 0.25 {
            sectionLabel.textColor = customHeaderColor
        } else {
            sectionLabel.textColor = isLightTable
                ? UIColor(white: 0.44, alpha: 1.0)
                : UIColor(white: 0.62, alpha: 1.0)
        }
    }

    private func defaultCardBackgroundColor() -> UIColor {
        traitCollection.userInterfaceStyle == .dark
            ? UIColor.secondarySystemGroupedBackground
            : UIColor.white
    }

    @objc private func handlePressDown() {
        UIView.animate(withDuration: 0.12) {
            self.cardControl.backgroundColor = self.traitCollection.userInterfaceStyle == .dark
                ? UIColor.tertiarySystemGroupedBackground
                : UIColor(white: 0.94, alpha: 1.0)
        }
    }

    @objc private func handlePressUp() {
        UIView.animate(withDuration: 0.18) {
            self.cardControl.backgroundColor = self.defaultCardBackgroundColor()
        }
    }

    @objc private func handleTap() {
        onTap?()
    }
}

/// Injects the native-styled `LuminaKit` entry card at the top of Douyin's `AWESettingsTableViewController`.
/// Verified target class in Douyin 41.6.0: `AWESettingsTableViewController` (inherits `AWESettingBaseViewController`).
@MainActor
public final class LKHostSettingsEntryInjector {
    public static let shared = LKHostSettingsEntryInjector()

    public private(set) var isInstalled: Bool = false
    public var onOpenSettings: ((UIViewController) -> Void)?

    private init() {}

    /// Installs the Settings-page hook once if `AWESettingsTableViewController` exists in the host runtime.
    @discardableResult
    public func installIfAvailable() -> Bool {
        guard !isInstalled, LKHostLifecycleObserver.isSafeToActivateInCurrentProcess else {
            return isInstalled
        }
        guard let targetClass = NSClassFromString("AWESettingsTableViewController") else {
            return false
        }
        isInstalled = true
        installHooks(on: targetClass)
        return true
    }

    /// Directly attempts to attach the entry card whenever a Settings VC becomes visible.
    public func attachIfNeeded(to vc: UIViewController) {
        guard isInstalled,
              let targetClass = NSClassFromString("AWESettingsTableViewController"),
              vc.isKind(of: targetClass),
              let tableView = findSettingsTableView(in: vc) else {
            return
        }

        let wrapper: LKSettingsEntryHeaderView
        if let existing = objc_getAssociatedObject(tableView, &lkSettingsWrapperAssocKey) as? LKSettingsEntryHeaderView {
            wrapper = existing
        } else {
            let currentHeader = tableView.tableHeaderView
            let originalHeader: UIView?
            if let existingOrig = objc_getAssociatedObject(tableView, &lkOriginalHeaderAssocKey) as? UIView {
                originalHeader = existingOrig
            } else {
                originalHeader = (currentHeader is LKSettingsEntryHeaderView) ? nil : currentHeader
                if let originalHeader {
                    objc_setAssociatedObject(tableView, &lkOriginalHeaderAssocKey, originalHeader, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                }
            }
            wrapper = LKSettingsEntryHeaderView(embeddedHostHeader: originalHeader)
            wrapper.onTap = { [weak self, weak vc] in
                guard let self, let vc else { return }
                self.onOpenSettings?(vc)
            }
            objc_setAssociatedObject(tableView, &lkSettingsWrapperAssocKey, wrapper, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }

        let width = max(tableView.bounds.width, vc.view.bounds.width)
        let embedded = objc_getAssociatedObject(tableView, &lkOriginalHeaderAssocKey) as? UIView
        let targetHeight = LKSettingsEntryHeaderView.baseHeight(with: embedded)

        if tableView.tableHeaderView !== wrapper || abs(wrapper.frame.width - width) > 0.5 || abs(wrapper.frame.height - targetHeight) > 0.5 {
            wrapper.frame = CGRect(x: 0, y: 0, width: width, height: targetHeight)
            tableView.tableHeaderView = wrapper
        }

        syncCardStyle(wrapper: wrapper, from: tableView)
    }

    private func syncCardStyle(wrapper: LKSettingsEntryHeaderView, from tableView: UITableView) {
        // Match inset, corner radius, and card surface color to Douyin's own visible `AWESettingsTableViewCell`.
        guard let sampleCell = tableView.visibleCells.first else {
            return
        }
        let tableWidth = tableView.bounds.width
        guard tableWidth > 100 else { return }

        var detectedInset: CGFloat = 16
        var detectedRadius: CGFloat?
        var detectedBg: UIColor?

        let containerSel = NSSelectorFromString("containerView")
        let candidateContainer = (sampleCell.responds(to: containerSel)
            ? sampleCell.perform(containerSel)?.takeUnretainedValue() as? UIView
            : nil) ?? sampleCell.contentView

        let rectInTable = candidateContainer.convert(candidateContainer.bounds, to: tableView)
        if rectInTable.width > tableWidth * 0.6 && rectInTable.minX >= 8 && rectInTable.minX <= 32 {
            detectedInset = rectInTable.minX
        }
        if candidateContainer.layer.cornerRadius >= 8 {
            detectedRadius = candidateContainer.layer.cornerRadius
        }
        if let bg = candidateContainer.backgroundColor, bg != .clear {
            let resolved = bg.resolvedColor(with: tableView.traitCollection)
            if resolved.cgColor.alpha >= 0.9 {
                detectedBg = resolved
            }
        }

        var detectedHeaderColor: UIColor?
        if let header = tableView.headerView(forSection: 0),
           let lbl = findFirstLabel(in: header) {
            detectedHeaderColor = lbl.textColor
        }

        wrapper.updateMetrics(
            horizontalInset: detectedInset,
            cornerRadius: detectedRadius,
            cardBackground: detectedBg,
            headerColor: detectedHeaderColor,
            tableBackground: tableView.backgroundColor
        )
    }

    private func findFirstLabel(in view: UIView, depth: Int = 0) -> UILabel? {
        guard depth < 4 else { return nil }
        if let lbl = view as? UILabel { return lbl }
        for sub in view.subviews {
            if let hit = findFirstLabel(in: sub, depth: depth + 1) { return hit }
        }
        return nil
    }

    private func findSettingsTableView(in vc: UIViewController) -> UITableView? {
        let sel = NSSelectorFromString("tableView")
        if vc.responds(to: sel),
           let tv = vc.perform(sel)?.takeUnretainedValue() as? UITableView {
            return tv
        }
        guard let root = vc.viewIfLoaded else { return nil }
        var best: UITableView?
        var bestArea: CGFloat = 0
        func scan(_ view: UIView, depth: Int) {
            guard depth < 5 else { return }
            if let tv = view as? UITableView {
                let area = tv.bounds.width * tv.bounds.height
                if area >= bestArea {
                    bestArea = area
                    best = tv
                }
            }
            for sub in view.subviews {
                scan(sub, depth: depth + 1)
            }
        }
        scan(root, depth: 0)
        return best
    }

    private func installHooks(on targetClass: AnyClass) {
        let pairs: [(Selector, Selector)] = [
            (#selector(UIViewController.viewWillAppear(_:)), #selector(UIViewController.lk_settingsEntry_viewWillAppear(_:))),
            (#selector(UIViewController.viewDidLayoutSubviews), #selector(UIViewController.lk_settingsEntry_viewDidLayoutSubviews)),
        ]
        for (origSel, swizSel) in pairs {
            guard let origMethod = class_getInstanceMethod(targetClass, origSel),
                  let swizMethod = class_getInstanceMethod(UIViewController.self, swizSel) else {
                continue
            }
            let origIMP = method_getImplementation(origMethod)
            let origEnc = method_getTypeEncoding(origMethod)
            let swizIMP = method_getImplementation(swizMethod)
            let swizEnc = method_getTypeEncoding(swizMethod)

            if class_addMethod(targetClass, origSel, swizIMP, swizEnc) {
                class_replaceMethod(targetClass, swizSel, origIMP, origEnc)
            } else if class_addMethod(targetClass, swizSel, swizIMP, swizEnc),
                      let addedSwiz = class_getInstanceMethod(targetClass, swizSel),
                      let targetOrig = class_getInstanceMethod(targetClass, origSel) {
                method_exchangeImplementations(targetOrig, addedSwiz)
            }
        }
    }
}

private extension UIViewController {
    @objc func lk_settingsEntry_viewWillAppear(_ animated: Bool) {
        lk_settingsEntry_viewWillAppear(animated)
        LKHostSettingsEntryInjector.shared.attachIfNeeded(to: self)
    }

    @objc func lk_settingsEntry_viewDidLayoutSubviews() {
        lk_settingsEntry_viewDidLayoutSubviews()
        LKHostSettingsEntryInjector.shared.attachIfNeeded(to: self)
    }
}
#endif
