import UIKit

enum SelectionAction: CaseIterable, Equatable {
    case duplicate, delete, resize, menu, cut, front, back, copy, paste
}

final class SelectionActionBar: UIView {
    var onAction: ((SelectionAction) -> Void)?
    private(set) var buttons: [(SelectionAction, AccessoryButton)] = []
    var resizing = false { didSet { setNeedsLayout() } }
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = AppTheme.surface
        layer.borderWidth = 1
        layer.borderColor = AppTheme.border.cgColor
        layer.cornerRadius = 20
        for (action, symbol) in [(SelectionAction.duplicate, "square.on.square"),
                                 (.resize, "arrow.up.left.and.arrow.down.right"),
                                 (.delete, "trash"), (.menu, "ellipsis")] {
            let button = AccessoryButton(frame: .zero)
            button.setImage(UIImage(systemName: symbol), for: .normal)
            button.tintColor = action == .delete ? .systemRed : AppTheme.ink
            button.accessibilityLabel = String(describing: action)
            button.addTarget(self, action: #selector(pressed(_:)), for: .touchUpInside)
            buttons.append((action, button))
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let shown = buttons.filter { !resizing || $0.0 != .resize }
        let gap: CGFloat = 5
        let w: CGFloat = 38
        for (index, pair) in shown.enumerated() {
            pair.1.isHidden = false
            pair.1.frame = CGRect(x: 8 + CGFloat(index) * (w + gap), y: 2,
                                  width: w, height: bounds.height - 4)
        }
        if resizing { buttons.first { $0.0 == .resize }?.1.isHidden = true }
    }
    @objc private func pressed(_ sender: AccessoryButton) {
        guard let action = buttons.first(where: { $0.1 === sender })?.0 else { return }
        onAction?(action)
    }
}

// The popover is a real system Liquid Glass effect on iPadOS 26 and a simple
// adaptive material on older devices; actions remain UIKit buttons.
final class SelectionMenu: UIView {
    var onAction: ((SelectionAction) -> Void)?
    private(set) var buttons: [(SelectionAction, AccessoryButton)] = []
    var resizing = false { didSet { setNeedsLayout() } }
    var canPaste = false { didSet { setNeedsLayout() } }
    private let background = UIVisualEffectView()
    private let separator = UIView()
    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 20
        layer.masksToBounds = true
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { background.effect = UIGlassEffect(style: .regular) }
        else { background.effect = UIBlurEffect(style: .systemMaterial) }
        #else
        background.effect = UIBlurEffect(style: .systemMaterial)
        #endif
        addSubview(background)
        separator.backgroundColor = AppTheme.border
        addSubview(separator)
        for (action, symbol, label) in [
            (SelectionAction.cut, "scissors", "Ausschneiden"),
            (.front, "square.3.layers.3d.top.filled", "Vorne"),
            (.back, "square.3.layers.3d.bottom.filled", "Hinten"),
            (.copy, "doc.on.doc", "Kopieren"),
            (.duplicate, "square.on.square", "Duplizieren"),
            (.paste, "doc.on.clipboard", "Einsetzen"),
            (.resize, "arrow.up.left.and.arrow.down.right", "Größe anpassen"),
            (.delete, "trash", "Löschen")
        ] {
            let button = AccessoryButton(frame: .zero)
            button.setImage(UIImage(systemName: symbol), for: .normal)
            button.setTitle(label, for: .normal)
            button.titleLabel?.font = AppTheme.futuraDemi(12)
            button.tintColor = action == .delete ? .systemRed : AppTheme.ink
            button.setTitleColor(action == .delete ? .systemRed : AppTheme.ink, for: .normal)
            button.accessibilityLabel = label
            button.addTarget(self, action: #selector(pressed(_:)), for: .touchUpInside)
            buttons.append((action, button))
            addSubview(button)
        }
    }
    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }
    override func layoutSubviews() {
        super.layoutSubviews()
        background.frame = bounds
        for (index, item) in buttons.enumerated() {
            if index < 3 {
                item.1.frame = CGRect(x: 8 + CGFloat(index) * (bounds.width - 16) / 3,
                                      y: 8, width: (bounds.width - 16) / 3 - 4, height: 68)
                item.1.imageView?.contentMode = .scaleAspectFit
                item.1.imageEdgeInsets = UIEdgeInsets(top: 4, left: 0, bottom: 29, right: 0)
                item.1.titleEdgeInsets = UIEdgeInsets(top: 38, left: -23, bottom: 0, right: 0)
            } else {
                item.1.frame = CGRect(x: 12, y: 86 + CGFloat(index - 3) * 40,
                                      width: bounds.width - 24, height: 38)
                item.1.contentHorizontalAlignment = .left
                item.1.imageEdgeInsets = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 0)
                item.1.titleEdgeInsets = UIEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
            }
            item.1.isHidden = resizing && item.0 == .resize
            item.1.isEnabled = item.0 != .paste || canPaste
            item.1.alpha = item.1.isEnabled ? 1 : 0.45
        }
        separator.frame = CGRect(x: 12, y: 80, width: bounds.width - 24, height: 1)
    }
    @objc private func pressed(_ sender: AccessoryButton) {
        guard let action = buttons.first(where: { $0.1 === sender })?.0 else { return }
        onAction?(action)
    }
}
