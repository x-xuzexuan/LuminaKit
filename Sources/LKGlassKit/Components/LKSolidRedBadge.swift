#if canImport(UIKit)
import UIKit

/// Solid red (#FF3B30) unread counter badge. Intentionally opaque solid red (NEVER glass).
@MainActor
public final class LKSolidRedBadge: UIView {
    private let countLabel: UILabel

    public init() {
        self.countLabel = UILabel()
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = LKDesignTokens.solidRedBadgeUIColor
        clipsToBounds = true

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = .systemFont(ofSize: 11, weight: .bold)
        countLabel.textColor = .white
        countLabel.textAlignment = .center
        addSubview(countLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 18),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
            countLabel.topAnchor.constraint(equalTo: topAnchor),
            countLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
            countLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            countLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height * 0.5
    }

    public func setCount(_ count: Int) {
        isHidden = (count <= 0)
        if count > 99 {
            countLabel.text = "99+"
        } else if count > 0 {
            countLabel.text = "\(count)"
        } else {
            countLabel.text = nil
        }
    }
}
#endif
