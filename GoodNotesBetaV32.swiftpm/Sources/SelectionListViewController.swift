import UIKit

// A vertical list above or below the selection toolbar, not UIKit's
// horizontally expanding edit menu that can cover the toolbar itself.
final class SelectionListViewController: UIViewController {
    let entries: [(SelectionAction, String, String)]
    var canPaste = false
    var onChoice: ((SelectionAction) -> Void)?

    init(entries: [(SelectionAction, String, String)]) {
        self.entries = entries
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .popover
        preferredContentSize = CGSize(width: 232, height: CGFloat(entries.count) * 43 + 16)
    }
    required init?(coder: NSCoder) { fatalError("Use init(entries:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppTheme.surface
        view.layer.cornerRadius = 20
        let scroll = UIScrollView(frame: view.bounds.insetBy(dx: 8, dy: 8))
        scroll.alwaysBounceVertical = true
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(scroll)
        for (index, item) in entries.enumerated() {
            let button = AccessoryButton(frame: CGRect(x: 4, y: CGFloat(index) * 43,
                width: 208, height: 41))
            var style = UIButton.Configuration.plain()
            style.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 8)
            style.imagePadding = 8
            style.baseForegroundColor = item.0 == .delete ? .systemRed : AppTheme.ink
            button.configuration = style
            button.tag = index
            button.contentHorizontalAlignment = .left
            button.setTitle(item.1, for: .normal)
            let image = item.0 == .recolor ? UIImage(named: "B01Recolor") :
                SelectionGlyph.image(for: item.0)
            let icon = image.map { source in
                UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { _ in
                    source.draw(in: CGRect(x: 0, y: 0, width: 24, height: 24))
                }.withRenderingMode(.alwaysOriginal)
            }
            button.setImage(icon ?? UIImage(systemName: item.2), for: .normal)
            button.setTitleColor(item.0 == .delete ? .systemRed : AppTheme.ink, for: .normal)
            button.tintColor = item.0 == .delete ? .systemRed : AppTheme.ink
            button.titleLabel?.font = AppTheme.futuraDemi(14)
            button.isEnabled = item.0 != .paste || canPaste
            button.alpha = button.isEnabled ? 1 : 0.45
            button.accessibilityLabel = item.1
            button.addTarget(self, action: #selector(choose(_:)), for: .touchUpInside)
            scroll.addSubview(button)
        }
        scroll.contentSize = CGSize(width: 216, height: CGFloat(entries.count) * 43)
    }

    @objc private func choose(_ button: AccessoryButton) {
        guard entries.indices.contains(button.tag) else { return }
        let action = entries[button.tag].0
        if button.wasPressedByPencil, #available(iOS 17.5, *) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else { UISelectionFeedbackGenerator().selectionChanged() }
        dismiss(animated: true) { [weak self] in self?.onChoice?(action) }
    }
}
