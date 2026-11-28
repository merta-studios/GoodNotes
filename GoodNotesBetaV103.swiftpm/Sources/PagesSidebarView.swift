import UIKit

/// V96 (#11): Slide-in left sidebar beneath Bar 1 & Bar 2 ("Seiten") with a
/// Liquid Glass close button. The body remains empty for now and prepares the
/// page thumbnails list while narrowing the active workspace cleanly from the left.
final class PagesSidebarView: UIView {
    var onClose: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?
    /// V103 (#13): True when presented inside a bottom slide-in sheet in compact widths.
    var isSheetPresentation = false {
        didSet {
            rightDivider.isHidden = isSheetPresentation
            layer.shadowOpacity = isSheetPresentation ? 0 : 0.08
            setNeedsLayout()
        }
    }

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let rightDivider = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppTheme.surface
        clipsToBounds = false

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.08
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 2, height: 0)

        titleLabel.text = "Seiten"
        titleLabel.font = AppTheme.futuraDemi(22)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .left
        addSubview(titleLabel)

        closeButton.accessibilityLabel = "Seitenleiste schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(closeButton)

        rightDivider.backgroundColor = AppTheme.border
        rightDivider.isUserInteractionEnabled = false
        addSubview(rightDivider)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in
            view.refreshAppearance()
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func refreshAppearance() {
        backgroundColor = AppTheme.surface
        titleLabel.textColor = AppTheme.ink
        rightDivider.backgroundColor = AppTheme.border
        layer.shadowColor = UIColor.black.cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        closeButton.frame = CGRect(x: max(12, w - 62), y: 8, width: 52, height: 52)
        titleLabel.frame = CGRect(x: 20, y: 18, width: max(40, closeButton.frame.minX - 24), height: 32)
        rightDivider.frame = CGRect(x: w - 0.5, y: 0, width: 0.5, height: h)
        layer.shadowPath = UIBezierPath(rect: bounds).cgPath
    }

    @objc private func closeTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        onClose?()
    }

    // Absorb touches inside the sidebar so canvas gestures beneath never fire.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}
