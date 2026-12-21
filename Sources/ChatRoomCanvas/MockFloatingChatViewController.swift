#if canImport(UIKit)
import UIKit
import LuminaCore
import LKGlassKit
import FloatingDMNotification

public enum MockChatRowItem: Equatable, Sendable {
    case timestamp(String)
    case quotePill(String)
    case message(id: String, direction: LKMessageDirection, text: String, showAvatar: Bool, avatarSeed: String)
}

/// Sandbox floating Liquid Glass chat window used in M1 to validate:
/// - Shared-element morph target & interactive pull-down dismiss
/// - All 6 Image-4 layout fixes (safe top nav + non-empty peer title, <=72% bubble width, merged consecutive avatars,
///   secondary glass quote/time pills, properly ordered real UITextView floating glass input bar + keyboard avoidance)
/// - Unified Light (BOTH sides #111315 black ink on milky glass) vs Dark (BOTH sides #F5F7FA white ink on smoked glass).
/// Strictly clean-room local mock data and zero audio.
@MainActor
public final class MockFloatingChatViewController: UIViewController, UITableViewDataSource, UITableViewDelegate, UITextViewDelegate {
    public var onRequestClose: (() -> Void)?

    public let chromeSurface: LKGlassSurface
    public let headerDragView = UIView()
    public let headerAvatarView = LKProceduralAvatarView(showSourceSubBadge: false)
    public let headerTitleLabel = UILabel()
    public let closeButton: LKGlassCircleButton
    public let moreButton: LKGlassCircleButton

    private let grabberView = UIView()
    private let titlePillSurface: LKGlassSurface
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let inputBarContainer = UIView()
    private let plusButton: LKGlassCircleButton
    private let inputFieldGlass: LKGlassSurface
    private let inputTextView = UITextView()
    private let inputPlaceholderLabel = UILabel()
    private let sendButton: LKGlassCircleButton
    private var inputBarBottomConstraint: NSLayoutConstraint?

    private var rows: [MockChatRowItem] = []
    private var appearance: ResolvedInterfaceStyle
    private var backdropLuminance: Double
    private var tier: LKGlassInteractionTier
    private var peerName: String
    private var avatarSeed: String

    public init(
        peerName: String,
        avatarSeed: String,
        latestIncomingPreview: String,
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        tier: LKGlassInteractionTier
    ) {
        self.peerName = FloatingChatDismissCalculator.resolvedPeerTitle(
            remark: nil,
            nickname: peerName,
            groupName: nil
        )
        self.avatarSeed = avatarSeed
        self.appearance = appearance
        self.backdropLuminance = backdropLuminance
        self.tier = tier
        self.chromeSurface = LKGlassSurface(
            shape: .rounded(CGFloat(LKDesignTokens.floatingChatCornerRadius)),
            style: .regular,
            tier: tier,
            isInteractive: false
        )
        self.titlePillSurface = LKGlassSurface(shape: .capsule, style: .clear, tier: tier, isInteractive: false)
        self.closeButton = LKGlassCircleButton(
            symbolName: "chevron.down",
            pointSize: 15,
            weight: .bold,
            prominence: .regular,
            tier: tier,
            accessibilityLabel: "关闭悬浮聊天窗"
        )
        self.moreButton = LKGlassCircleButton(
            symbolName: "ellipsis",
            pointSize: 15,
            weight: .semibold,
            prominence: .regular,
            tier: tier,
            accessibilityLabel: "更多选项"
        )
        self.plusButton = LKGlassCircleButton(
            symbolName: "plus",
            pointSize: 16,
            weight: .semibold,
            prominence: .regular,
            tier: tier,
            accessibilityLabel: "更多输入功能"
        )
        self.inputFieldGlass = LKGlassSurface(shape: .capsule, style: .regular, tier: tier, isInteractive: false)
        self.sendButton = LKGlassCircleButton(
            symbolName: "arrow.up",
            pointSize: 15,
            weight: .bold,
            prominence: .prominent,
            tier: tier,
            accessibilityLabel: "发送"
        )
        super.init(nibName: nil, bundle: nil)

        self.rows = [
            .timestamp("今天 12:18"),
            .message(id: "m1", direction: .incoming, text: "刚把液态玻璃浅色和深色气泡的参数调完。", showAvatar: false, avatarSeed: avatarSeed),
            .message(id: "m2", direction: .incoming, text: "浅色模式下双方都是黑字配乳白玻璃，极亮背景也能一眼看清。", showAvatar: true, avatarSeed: avatarSeed),
            .message(id: "m3", direction: .outgoing, text: "太好了！之前右侧白字叠在偏白玻璃上的问题已经彻底解决了。", showAvatar: false, avatarSeed: "self-local"),
            .message(id: "m4", direction: .outgoing, text: "而且连续发送的两条消息会自动合并头像，不会重复占位。", showAvatar: true, avatarSeed: "self-local"),
            .quotePill("回复：关于浅色/深色对比度与引用胶囊层级验证"),
            .message(id: "m5", direction: .incoming, text: latestIncomingPreview, showAvatar: true, avatarSeed: avatarSeed),
        ]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        setupHierarchy()
        applyEnvironment(appearance: appearance, backdropLuminance: backdropLuminance, tier: tier)
        registerKeyboardObservers()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleGlobalGlassChanged),
            name: LKGlobalGlassThemeController.didChangeNotification,
            object: nil
        )
    }

    @objc private func handleGlobalGlassChanged() {
        // Visible bubble & pill cells observe `LKGlobalGlassThemeController` directly -> zero tableView.reloadData()!
        applyGlassChromeMaterials()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scrollToBottom(animated: false)
    }

    private func setupHierarchy() {
        chromeSurface.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(chromeSurface)
        NSLayoutConstraint.activate([
            chromeSurface.topAnchor.constraint(equalTo: view.topAnchor),
            chromeSurface.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            chromeSurface.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            chromeSurface.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let content = chromeSurface.contentView
        content.clipsToBounds = true

        // Top drag header zone
        headerDragView.translatesAutoresizingMaskIntoConstraints = false
        headerDragView.backgroundColor = .clear
        content.addSubview(headerDragView)

        grabberView.translatesAutoresizingMaskIntoConstraints = false
        grabberView.layer.cornerRadius = 2.5
        headerDragView.addSubview(grabberView)

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.onTap = { [weak self] in
            self?.view.endEditing(true)
            self?.onRequestClose?()
        }
        headerDragView.addSubview(closeButton)

        moreButton.translatesAutoresizingMaskIntoConstraints = false
        headerDragView.addSubview(moreButton)

        titlePillSurface.translatesAutoresizingMaskIntoConstraints = false
        headerDragView.addSubview(titlePillSurface)

        headerAvatarView.translatesAutoresizingMaskIntoConstraints = false
        headerAvatarView.apply(seed: avatarSeed, displayName: peerName)
        titlePillSurface.contentView.addSubview(headerAvatarView)

        headerTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        headerTitleLabel.text = peerName
        headerTitleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        headerTitleLabel.lineBreakMode = .byTruncatingTail
        titlePillSurface.contentView.addSubview(headerTitleLabel)

        // Message list strictly below top nav bar
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.keyboardDismissMode = .interactive
        tableView.allowsSelection = false
        tableView.clipsToBounds = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.contentInset = UIEdgeInsets(top: 10, left: 0, bottom: 14, right: 0)
        tableView.register(MockChatMessageCell.self, forCellReuseIdentifier: MockChatMessageCell.reuseID)
        tableView.register(MockChatPillCell.self, forCellReuseIdentifier: MockChatPillCell.reuseID)
        content.addSubview(tableView)

        // Floating glass bottom input bar (clean native order: + | real UITextView | Send)
        inputBarContainer.translatesAutoresizingMaskIntoConstraints = false
        inputBarContainer.backgroundColor = .clear
        content.addSubview(inputBarContainer)

        plusButton.translatesAutoresizingMaskIntoConstraints = false
        inputBarContainer.addSubview(plusButton)

        inputFieldGlass.translatesAutoresizingMaskIntoConstraints = false
        inputBarContainer.addSubview(inputFieldGlass)

        inputTextView.translatesAutoresizingMaskIntoConstraints = false
        inputTextView.backgroundColor = .clear
        inputTextView.font = .systemFont(ofSize: 15, weight: .regular)
        inputTextView.textContainerInset = UIEdgeInsets(top: 9, left: 10, bottom: 9, right: 10)
        inputTextView.isScrollEnabled = false
        inputTextView.returnKeyType = .send
        inputTextView.delegate = self
        inputFieldGlass.contentView.addSubview(inputTextView)

        inputPlaceholderLabel.translatesAutoresizingMaskIntoConstraints = false
        inputPlaceholderLabel.text = "输入测试消息..."
        inputPlaceholderLabel.font = .systemFont(ofSize: 15, weight: .regular)
        inputPlaceholderLabel.isUserInteractionEnabled = false
        inputFieldGlass.contentView.addSubview(inputPlaceholderLabel)

        sendButton.translatesAutoresizingMaskIntoConstraints = false
        sendButton.onTap = { [weak self] in
            self?.sendCurrentText()
        }
        inputBarContainer.addSubview(sendButton)

        let bottomConstraint = inputBarContainer.bottomAnchor.constraint(
            equalTo: content.bottomAnchor,
            constant: -12
        )
        self.inputBarBottomConstraint = bottomConstraint

        NSLayoutConstraint.activate([
            headerDragView.topAnchor.constraint(equalTo: content.topAnchor),
            headerDragView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            headerDragView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            headerDragView.heightAnchor.constraint(equalToConstant: 66),

            grabberView.topAnchor.constraint(equalTo: headerDragView.topAnchor, constant: 8),
            grabberView.centerXAnchor.constraint(equalTo: headerDragView.centerXAnchor),
            grabberView.widthAnchor.constraint(equalToConstant: 38),
            grabberView.heightAnchor.constraint(equalToConstant: 5),

            closeButton.leadingAnchor.constraint(equalTo: headerDragView.leadingAnchor, constant: 14),
            closeButton.topAnchor.constraint(equalTo: grabberView.bottomAnchor, constant: 8),
            closeButton.widthAnchor.constraint(equalToConstant: 38),
            closeButton.heightAnchor.constraint(equalToConstant: 38),

            moreButton.trailingAnchor.constraint(equalTo: headerDragView.trailingAnchor, constant: -14),
            moreButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: 38),
            moreButton.heightAnchor.constraint(equalToConstant: 38),

            titlePillSurface.centerXAnchor.constraint(equalTo: headerDragView.centerXAnchor),
            titlePillSurface.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            titlePillSurface.heightAnchor.constraint(equalToConstant: 38),
            titlePillSurface.leadingAnchor.constraint(greaterThanOrEqualTo: closeButton.trailingAnchor, constant: 10),
            titlePillSurface.trailingAnchor.constraint(lessThanOrEqualTo: moreButton.leadingAnchor, constant: -10),

            headerAvatarView.leadingAnchor.constraint(equalTo: titlePillSurface.contentView.leadingAnchor, constant: 7),
            headerAvatarView.centerYAnchor.constraint(equalTo: titlePillSurface.contentView.centerYAnchor),
            headerAvatarView.widthAnchor.constraint(equalToConstant: 24),
            headerAvatarView.heightAnchor.constraint(equalToConstant: 24),

            headerTitleLabel.leadingAnchor.constraint(equalTo: headerAvatarView.trailingAnchor, constant: 8),
            headerTitleLabel.trailingAnchor.constraint(equalTo: titlePillSurface.contentView.trailingAnchor, constant: -14),
            headerTitleLabel.centerYAnchor.constraint(equalTo: titlePillSurface.contentView.centerYAnchor),

            tableView.topAnchor.constraint(equalTo: headerDragView.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: inputBarContainer.topAnchor, constant: -6),

            inputBarContainer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            inputBarContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            bottomConstraint,

            plusButton.leadingAnchor.constraint(equalTo: inputBarContainer.leadingAnchor),
            plusButton.bottomAnchor.constraint(equalTo: inputBarContainer.bottomAnchor),
            plusButton.widthAnchor.constraint(equalToConstant: 38),
            plusButton.heightAnchor.constraint(equalToConstant: 38),

            sendButton.trailingAnchor.constraint(equalTo: inputBarContainer.trailingAnchor),
            sendButton.bottomAnchor.constraint(equalTo: inputBarContainer.bottomAnchor),
            sendButton.widthAnchor.constraint(equalToConstant: 38),
            sendButton.heightAnchor.constraint(equalToConstant: 38),

            inputFieldGlass.leadingAnchor.constraint(equalTo: plusButton.trailingAnchor, constant: 8),
            inputFieldGlass.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -8),
            inputFieldGlass.topAnchor.constraint(equalTo: inputBarContainer.topAnchor),
            inputFieldGlass.bottomAnchor.constraint(equalTo: inputBarContainer.bottomAnchor),
            inputFieldGlass.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),

            inputTextView.topAnchor.constraint(equalTo: inputFieldGlass.contentView.topAnchor),
            inputTextView.leadingAnchor.constraint(equalTo: inputFieldGlass.contentView.leadingAnchor, constant: 4),
            inputTextView.trailingAnchor.constraint(equalTo: inputFieldGlass.contentView.trailingAnchor, constant: -4),
            inputTextView.bottomAnchor.constraint(equalTo: inputFieldGlass.contentView.bottomAnchor),

            inputPlaceholderLabel.leadingAnchor.constraint(equalTo: inputTextView.leadingAnchor, constant: 15),
            inputPlaceholderLabel.centerYAnchor.constraint(equalTo: inputFieldGlass.contentView.centerYAnchor),
        ])
    }

    public func applyEnvironment(
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        tier: LKGlassInteractionTier
    ) {
        self.appearance = appearance
        self.backdropLuminance = backdropLuminance
        self.tier = tier
        applyGlassChromeMaterials()
        tableView.reloadData()
    }

    private func applyGlassChromeMaterials() {
        let isLight = (appearance == .light)
        overrideUserInterfaceStyle = isLight ? .light : .dark

        let primaryInk = isLight
            ? UIColor(red: 0.067, green: 0.075, blue: 0.082, alpha: 1.0)
            : UIColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 1.0)
        let secondaryInk = isLight
            ? UIColor(white: 0.25, alpha: 0.65)
            : UIColor(white: 0.85, alpha: 0.65)

        grabberView.backgroundColor = isLight
            ? UIColor.black.withAlphaComponent(0.24)
            : UIColor.white.withAlphaComponent(0.34)
        headerTitleLabel.textColor = primaryInk
        inputTextView.textColor = primaryInk
        inputPlaceholderLabel.textColor = secondaryInk

        let globalCtrl = LKGlobalGlassThemeController.shared
        let reduceTrans = UIAccessibility.isReduceTransparencyEnabled
        let optics = globalCtrl.resolvedOptics(isDark: !isLight, reduceTransparency: reduceTrans)
        let styleVariant: LKGlassStyleVariant = optics.useClearGlassStyle ? .clear : .regular

        let chromeAlpha = LKGlobalGlassMaterialCurve.modulateChatOpacity(
            baseAlpha: isLight ? 0.14 : 0.24,
            globalTransparency: globalCtrl.transparency,
            minimumFloor: isLight ? 0.04 : 0.10,
            maximumCeiling: 0.72,
            reduceTransparency: reduceTrans
        )
        chromeSurface.configure(
            shape: .rounded(CGFloat(LKDesignTokens.floatingChatCornerRadius)),
            style: styleVariant,
            tier: tier,
            tintColor: chromeAlpha > 0.05
                ? (isLight ? UIColor(white: 0.99, alpha: chromeAlpha) : UIColor(white: 0.07, alpha: chromeAlpha))
                : nil,
            updateTint: true,
            borderColor: nil,
            updateBorder: true,
            shadowOpacity: 0.24
        )

        let pillAlpha = LKGlobalGlassMaterialCurve.modulateChatOpacity(
            baseAlpha: isLight ? 0.44 : 0.40,
            globalTransparency: globalCtrl.transparency,
            minimumFloor: 0.16,
            maximumCeiling: 0.84,
            reduceTransparency: reduceTrans
        )
        titlePillSurface.configure(
            shape: .capsule,
            style: styleVariant,
            tier: tier,
            tintColor: isLight
                ? UIColor(white: 1.0, alpha: pillAlpha)
                : UIColor(white: 0.12, alpha: pillAlpha),
            updateTint: true
        )

        let inputAlpha = LKGlobalGlassMaterialCurve.modulateChatOpacity(
            baseAlpha: isLight ? 0.56 : 0.52,
            globalTransparency: globalCtrl.transparency,
            minimumFloor: 0.26,
            maximumCeiling: 0.88,
            reduceTransparency: reduceTrans
        )
        inputFieldGlass.configure(
            shape: .capsule,
            style: styleVariant,
            tier: tier,
            tintColor: isLight
                ? UIColor(white: 1.0, alpha: inputAlpha)
                : UIColor(white: 0.14, alpha: inputAlpha),
            updateTint: true,
            borderColor: isLight
                ? UIColor.black.withAlphaComponent(0.10)
                : UIColor.white.withAlphaComponent(0.20),
            updateBorder: true
        )

        for button in [closeButton, moreButton, plusButton, sendButton] {
            button.updateTier(tier)
            button.updateAppearance(foregroundTint: primaryInk, updateTint: true)
        }
    }

    private func sendCurrentText() {
        let trimmed = inputTextView.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Merge consecutive outgoing avatar cleanly.
        if let lastIndex = rows.indices.last,
           case .message(let id, let dir, let txt, _, let seed) = rows[lastIndex],
           dir == .outgoing {
            rows[lastIndex] = .message(id: id, direction: dir, text: txt, showAvatar: false, avatarSeed: seed)
        }
        rows.append(.message(
            id: UUID().uuidString,
            direction: .outgoing,
            text: trimmed,
            showAvatar: true,
            avatarSeed: "self-local"
        ))
        inputTextView.text = ""
        inputPlaceholderLabel.isHidden = false
        tableView.reloadData()
        scrollToBottom(animated: true)
    }

    private func scrollToBottom(animated: Bool) {
        guard !rows.isEmpty else { return }
        let indexPath = IndexPath(row: rows.count - 1, section: 0)
        tableView.scrollToRow(at: indexPath, at: .bottom, animated: animated)
    }

    // MARK: - Keyboard Avoidance

    private func registerKeyboardObservers() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
    }

    @objc private func handleKeyboardFrame(_ note: Notification) {
        guard let userInfo = note.userInfo,
              let endFrame = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let duration = userInfo[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval,
              let window = view.window else {
            return
        }
        let converted = view.convert(endFrame, from: window)
        let overlap = max(0, view.bounds.maxY - converted.minY)
        inputBarBottomConstraint?.constant = -(overlap + 12)
        UIView.animate(withDuration: max(0.15, duration)) {
            self.view.layoutIfNeeded()
        } completion: { [weak self] _ in
            if overlap > 0 {
                self?.scrollToBottom(animated: true)
            }
        }
    }

    // MARK: - UITextViewDelegate

    public func textViewDidChange(_ textView: UITextView) {
        inputPlaceholderLabel.isHidden = !textView.text.isEmpty
    }

    public func textView(
        _ textView: UITextView,
        shouldChangeTextIn range: NSRange,
        replacementText text: String
    ) -> Bool {
        if text == "\n" {
            sendCurrentText()
            return false
        }
        return true
    }

    // MARK: - UITableViewDataSource

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let item = rows[indexPath.row]
        switch item {
        case .timestamp(let text):
            let cell = tableView.dequeueReusableCell(withIdentifier: MockChatPillCell.reuseID, for: indexPath) as! MockChatPillCell
            cell.configure(text: text, symbolName: nil, appearance: appearance, backdropLuminance: backdropLuminance, tier: tier)
            return cell

        case .quotePill(let text):
            let cell = tableView.dequeueReusableCell(withIdentifier: MockChatPillCell.reuseID, for: indexPath) as! MockChatPillCell
            cell.configure(text: text, symbolName: "arrowshape.turn.up.left.fill", appearance: appearance, backdropLuminance: backdropLuminance, tier: tier)
            return cell

        case .message(_, let direction, let text, let showAvatar, let seed):
            let cell = tableView.dequeueReusableCell(withIdentifier: MockChatMessageCell.reuseID, for: indexPath) as! MockChatMessageCell
            cell.configure(
                text: text,
                direction: direction,
                showAvatar: showAvatar,
                avatarSeed: seed,
                appearance: appearance,
                backdropLuminance: backdropLuminance,
                tier: tier
            )
            return cell
        }
    }
}

@MainActor
private final class MockChatPillCell: UITableViewCell {
    static let reuseID = "MockChatPillCell"
    private let pill = LKSecondaryGlassPill()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear
        pill.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(pill)
        NSLayoutConstraint.activate([
            pill.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            pill.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            pill.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            pill.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 24),
            pill.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -24),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(
        text: String,
        symbolName: String?,
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        tier: LKGlassInteractionTier
    ) {
        pill.configure(
            text: text,
            symbolName: symbolName,
            appearance: appearance,
            backdropLuminance: backdropLuminance,
            tier: tier
        )
    }
}

@MainActor
private final class MockChatMessageCell: UITableViewCell {
    static let reuseID = "MockChatMessageCell"
    private let bubble = LKChatBubbleGlassView()
    private let leftAvatar = LKProceduralAvatarView(showSourceSubBadge: false)
    private let rightAvatar = LKProceduralAvatarView(showSourceSubBadge: false)

    private var incomingLeading: NSLayoutConstraint!
    private var incomingTrailing: NSLayoutConstraint!
    private var outgoingLeading: NSLayoutConstraint!
    private var outgoingTrailing: NSLayoutConstraint!

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        leftAvatar.translatesAutoresizingMaskIntoConstraints = false
        rightAvatar.translatesAutoresizingMaskIntoConstraints = false
        bubble.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(leftAvatar)
        contentView.addSubview(rightAvatar)
        contentView.addSubview(bubble)

        incomingLeading = bubble.leadingAnchor.constraint(equalTo: leftAvatar.trailingAnchor, constant: 8)
        incomingTrailing = bubble.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -48)
        outgoingTrailing = bubble.trailingAnchor.constraint(equalTo: rightAvatar.leadingAnchor, constant: -8)
        outgoingLeading = bubble.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 48)

        NSLayoutConstraint.activate([
            leftAvatar.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            leftAvatar.bottomAnchor.constraint(equalTo: bubble.bottomAnchor),
            leftAvatar.widthAnchor.constraint(equalToConstant: 32),
            leftAvatar.heightAnchor.constraint(equalToConstant: 32),

            rightAvatar.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12),
            rightAvatar.bottomAnchor.constraint(equalTo: bubble.bottomAnchor),
            rightAvatar.widthAnchor.constraint(equalToConstant: 32),
            rightAvatar.heightAnchor.constraint(equalToConstant: 32),

            bubble.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            bubble.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            // Strictly enforce <= 72% container width so long lines wrap cleanly without clipping.
            bubble.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: 0.72),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func configure(
        text: String,
        direction: LKMessageDirection,
        showAvatar: Bool,
        avatarSeed: String,
        appearance: ResolvedInterfaceStyle,
        backdropLuminance: Double,
        tier: LKGlassInteractionTier
    ) {
        bubble.configure(
            text: text,
            direction: direction,
            appearance: appearance,
            backdropLuminance: backdropLuminance,
            tier: tier
        )

        switch direction {
        case .incoming:
            outgoingLeading.isActive = false
            outgoingTrailing.isActive = false
            incomingLeading.isActive = true
            incomingTrailing.isActive = true
            leftAvatar.isHidden = !showAvatar
            rightAvatar.isHidden = true
            leftAvatar.apply(seed: avatarSeed, displayName: "Peer")

        case .outgoing:
            incomingLeading.isActive = false
            incomingTrailing.isActive = false
            outgoingLeading.isActive = true
            outgoingTrailing.isActive = true
            rightAvatar.isHidden = !showAvatar
            leftAvatar.isHidden = true
            rightAvatar.apply(seed: avatarSeed, displayName: "Me")
        }
    }
}
#endif
