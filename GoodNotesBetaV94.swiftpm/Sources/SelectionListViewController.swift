import UIKit

// A scrollable vertical list of ALL possible Lasso Bar actions hosted inside
// the shared selection bubble so it shares mutual exclusion and screen-edge
// above/below placement with Color and Stroke Settings. Unavailable actions
// remain visible in the list, grayed out and disabled.
final class SelectionListViewController: UIViewController, BubbleHostedPanel {
    struct Entry {
        let action: SelectionAction
        let title: String
        let icon: String
        let enabled: Bool
        let destructive: Bool

        init(action: SelectionAction, title: String, icon: String,
             enabled: Bool = true, destructive: Bool = false) {
            self.action = action
            self.title = title
            self.icon = icon
            self.enabled = enabled
            self.destructive = destructive
        }
    }

    let entries: [Entry]
    var onChoice: ((SelectionAction) -> Void)?
    var onActivation: ((UIView, Bool) -> Void)?
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?

    private let scroll = BubbleScrollView()
    private var rowButtons: [AccessoryButton] = []

    init(entries: [Entry]) {
        self.entries = entries
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 244, height: CGFloat(entries.count) * 43 + 16)
    }
    required init?(coder: NSCoder) { fatalError("Use init(entries:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        scroll.alwaysBounceVertical = false
        scroll.isScrollEnabled = false
        scroll.showsVerticalScrollIndicator = true
        scroll.contentInsetAdjustmentBehavior = .never
        view.addSubview(scroll)
        for (index, item) in entries.enumerated() {
            let button = AccessoryButton(frame: .zero)
            var style = UIButton.Configuration.plain()
            style.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 10)
            style.imagePadding = 10
            let foreground: UIColor = !item.enabled ? AppTheme.muted :
                ((item.destructive || item.action == .delete) ? .systemRed : AppTheme.ink)
            style.baseForegroundColor = foreground
            button.configuration = style
            button.tag = index
            button.contentHorizontalAlignment = .left
            button.setTitle(item.title, for: .normal)
            let image: UIImage?
            if item.action == .recolor {
                image = UIImage(named: "B01Recolor", in: .module, compatibleWith: nil)
            } else if item.action == .textBoxStyle {
                image = UIImage(named: "B05TextBoxStyleGreen", in: .module, compatibleWith: nil)
            } else {
                image = SelectionGlyph.image(for: item.action)
            }
            let icon = image.map { source in
                UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { _ in
                    source.draw(in: CGRect(x: 0, y: 0, width: 24, height: 24))
                }.withRenderingMode(item.enabled ? .alwaysOriginal : .alwaysTemplate)
            }
            let fallback = UIImage(named: item.icon, in: .module, compatibleWith: nil) ??
                UIImage(systemName: item.icon)
            button.setImage(icon ?? fallback, for: .normal)
            button.setTitleColor(foreground, for: .normal)
            button.tintColor = foreground
            button.titleLabel?.font = AppTheme.futuraDemi(14)
            button.isEnabled = item.enabled
            button.alpha = item.enabled ? 1 : 0.38
            button.accessibilityLabel = item.title
            button.addTarget(self, action: #selector(choose(_:)), for: .touchUpInside)
            rowButtons.append(button)
            scroll.addSubview(button)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scroll.frame = view.bounds.insetBy(dx: 8, dy: 8)
        let rowWidth = max(120, scroll.bounds.width - 8)
        for (index, button) in rowButtons.enumerated() {
            button.frame = CGRect(x: 4, y: CGFloat(index) * 43, width: rowWidth, height: 41)
        }
        let totalHeight = CGFloat(entries.count) * 43
        scroll.contentSize = CGSize(width: scroll.bounds.width, height: totalHeight)
        let needsScroll = totalHeight > scroll.bounds.height + 1
        scroll.isScrollEnabled = needsScroll
        scroll.alwaysBounceVertical = needsScroll
        if !needsScroll && scroll.contentOffset.y != 0 {
            scroll.contentOffset = .zero
        }
    }

    @objc private func choose(_ button: AccessoryButton) {
        guard entries.indices.contains(button.tag), entries[button.tag].enabled else { return }
        let action = entries[button.tag].action
        onActivation?(button, button.wasPressedByPencil)
        onChoice?(action)
    }
}
