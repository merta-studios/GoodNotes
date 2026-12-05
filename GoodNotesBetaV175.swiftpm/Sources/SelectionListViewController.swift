import UIKit
import GoodNotesEngine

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
        /// V103 (#15): Optional submenu items shown beside this row on hover or tap
        /// (e.g. "Umwandeln" -> "In Text umwandeln" & "In Mathe umwandeln").
        let submenu: [Entry]?

        init(action: SelectionAction, title: String, icon: String,
             enabled: Bool = true, destructive: Bool = false,
             submenu: [Entry]? = nil) {
            self.action = action
            self.title = title
            self.icon = icon
            self.enabled = enabled
            self.destructive = destructive
            self.submenu = submenu
        }
    }

    let entries: [Entry]
    var onChoice: ((SelectionAction) -> Void)?
    var onActivation: ((UIView, Bool) -> Void)?
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    /// V103 (#15): Notifies host (`NotebookView`) when the floating side-submenu flyout
    /// appears/disappears so hit-testing & outside-touch dismissal recognize it cleanly.
    var onSubmenuOverlayChanged: ((UIView?) -> Void)?
    /// V105 (#7): When true (e.g. presented in a bottom slide-in sheet), tapping a submenu row
    /// slides horizontally right-to-left onto a dedicated subpage with a Liquid Glass back button!
    var prefersSlideInSubmenu = false

    private let mainPageView = UIView()
    private let scroll = BubbleScrollView()
    private var rowButtons: [AccessoryButton] = []
    private let subPageView = UIView()
    private let subPageBackButton = GlassBackButton(frame: .zero)
    private let subPageTitleLabel = UILabel()
    private let subPageDivider = UIView()
    private let subPageScroll = BubbleScrollView()
    private var subPageButtons: [AccessoryButton] = []
    private var activeSubPageIndex: Int?
    private var activeFlyoutIndex: Int?
    private var flyoutView: UIView?
    private weak var flyoutHostView: UIView?
    private var flyoutCloseWork: DispatchWorkItem?
    private var isHoveringFlyout = false

    init(entries: [Entry]) {
        self.entries = entries
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = CGSize(width: 244, height: CGFloat(entries.count) * 43 + 16)
    }
    required init?(coder: NSCoder) { fatalError("Use init(entries:)") }

    deinit {
        flyoutCloseWork?.cancel()
        flyoutView?.removeFromSuperview()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        dismissFlyout(animated: false)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.clipsToBounds = true

        mainPageView.backgroundColor = .clear
        view.addSubview(mainPageView)

        scroll.alwaysBounceVertical = false
        scroll.isScrollEnabled = false
        scroll.showsVerticalScrollIndicator = true
        scroll.contentInsetAdjustmentBehavior = .never
        mainPageView.addSubview(scroll)

        subPageView.backgroundColor = .clear
        subPageView.isHidden = true
        view.addSubview(subPageView)

        subPageBackButton.addTarget(self, action: #selector(popSubPageTapped), for: .touchUpInside)
        subPageView.addSubview(subPageBackButton)

        subPageTitleLabel.font = AppTheme.futuraDemi(16)
        subPageTitleLabel.textColor = AppTheme.ink
        subPageTitleLabel.textAlignment = .center
        subPageView.addSubview(subPageTitleLabel)

        subPageDivider.backgroundColor = AppTheme.border
        subPageView.addSubview(subPageDivider)

        subPageScroll.alwaysBounceVertical = false
        subPageScroll.showsVerticalScrollIndicator = true
        subPageScroll.contentInsetAdjustmentBehavior = .never
        subPageView.addSubview(subPageScroll)

        for (index, item) in entries.enumerated() {
            let button = makeRowButton(for: item, tag: index, isSubItem: false)
            if item.submenu != nil && item.enabled {
                let chevron = UIImageView(image: UIImage(
                    systemName: "chevron.right",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)))
                chevron.tintColor = AppTheme.muted
                chevron.tag = 909
                chevron.isUserInteractionEnabled = false
                button.addSubview(chevron)

                let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleSubmenuRowHover(_:)))
                button.addGestureRecognizer(hover)
            } else {
                let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleNormalRowHover(_:)))
                button.addGestureRecognizer(hover)
            }
            button.addTarget(self, action: #selector(choose(_:)), for: .touchUpInside)
            rowButtons.append(button)
            scroll.addSubview(button)
        }
    }

    private func makeRowButton(for item: Entry, tag: Int, isSubItem: Bool) -> AccessoryButton {
        let button = AccessoryButton(frame: .zero)
        var style = UIButton.Configuration.plain()
        style.contentInsets = NSDirectionalEdgeInsets(
            top: 0,
            leading: isSubItem ? 22 : 14,
            bottom: 0,
            trailing: item.submenu != nil ? 28 : 12)
        style.imagePadding = 10
        let foreground: UIColor = !item.enabled ? AppTheme.muted :
            ((item.destructive || item.action == .delete) ? .systemRed : AppTheme.ink)
        style.baseForegroundColor = foreground
        button.configuration = style
        button.tag = tag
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
            UIImage(systemName: item.icon,
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        button.setImage(icon ?? fallback, for: .normal)
        button.setTitleColor(foreground, for: .normal)
        button.tintColor = item.enabled ? AppTheme.penSelection : foreground
        if item.destructive || item.action == .delete { button.tintColor = foreground }
        button.titleLabel?.font = AppTheme.futuraDemi(14)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.82
        button.isEnabled = item.enabled
        button.alpha = item.enabled ? 1 : 0.38
        button.accessibilityLabel = item.title
        return button
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let b = view.bounds
        let showingSub = activeSubPageIndex != nil
        if mainPageView.bounds.size != b.size {
            mainPageView.bounds = CGRect(origin: .zero, size: b.size)
        }
        mainPageView.center = CGPoint(x: showingSub ? -b.width * 0.5 : b.width * 0.5, y: b.midY)
        if subPageView.bounds.size != b.size {
            subPageView.bounds = CGRect(origin: .zero, size: b.size)
        }
        subPageView.center = CGPoint(x: showingSub ? b.width * 0.5 : b.width * 1.5, y: b.midY)

        scroll.frame = b.insetBy(dx: 8, dy: 8)
        let rowWidth = max(120, scroll.bounds.width - 8)
        var y: CGFloat = 0
        for button in rowButtons {
            button.frame = CGRect(x: 4, y: y, width: rowWidth, height: 41)
            if let chev = button.viewWithTag(909) {
                chev.frame = CGRect(x: rowWidth - 20, y: (41 - 14) * 0.5, width: 10, height: 14)
                chev.transform = .identity
            }
            y += 43
        }
        let totalHeight = y
        scroll.contentSize = CGSize(width: scroll.bounds.width, height: totalHeight)
        let needsScroll = totalHeight > scroll.bounds.height + 1
        scroll.isScrollEnabled = needsScroll
        scroll.alwaysBounceVertical = needsScroll
        if !needsScroll && scroll.contentOffset.y != 0 {
            scroll.contentOffset = .zero
        }

        // Subpage layout (header with Liquid Glass back button + centered title + rows)
        subPageBackButton.frame = CGRect(x: 10, y: 8, width: 38, height: 38)
        subPageTitleLabel.frame = CGRect(x: 54, y: 12, width: max(60, b.width - 108), height: 30)
        subPageDivider.frame = CGRect(x: 12, y: 52, width: max(40, b.width - 24), height: 1)
        subPageScroll.frame = CGRect(x: 8, y: 58, width: max(80, b.width - 16), height: max(40, b.height - 66))
        let subRowW = max(100, subPageScroll.bounds.width - 8)
        var sy: CGFloat = 0
        for btn in subPageButtons {
            btn.frame = CGRect(x: 4, y: sy, width: subRowW, height: 43)
            sy += 45
        }
        subPageScroll.contentSize = CGSize(width: subPageScroll.bounds.width, height: sy)
        subPageScroll.isScrollEnabled = sy > subPageScroll.bounds.height + 1
    }

    @objc private func handleSubmenuRowHover(_ hover: UIHoverGestureRecognizer) {
        guard !prefersSlideInSubmenu, activeSubPageIndex == nil,
              let button = hover.view as? AccessoryButton else { return }
        switch hover.state {
        case .began, .changed:
            flyoutCloseWork?.cancel()
            flyoutCloseWork = nil
            presentSubmenu(forRowIndex: button.tag, from: button, allowSlideSubpage: false)
        case .ended, .cancelled:
            scheduleFlyoutCloseIfUnhovered()
        default:
            break
        }
    }

    @objc private func handleNormalRowHover(_ hover: UIHoverGestureRecognizer) {
        guard hover.state == .began else { return }
        if activeFlyoutIndex != nil && !isHoveringFlyout {
            dismissFlyout(animated: true)
        }
    }

    @objc private func handleFlyoutHover(_ hover: UIHoverGestureRecognizer) {
        switch hover.state {
        case .began, .changed:
            isHoveringFlyout = true
            flyoutCloseWork?.cancel()
            flyoutCloseWork = nil
        case .ended, .cancelled:
            isHoveringFlyout = false
            scheduleFlyoutCloseIfUnhovered()
        default:
            break
        }
    }

    private func scheduleFlyoutCloseIfUnhovered() {
        flyoutCloseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isHoveringFlyout else { return }
            self.dismissFlyout(animated: true)
        }
        flyoutCloseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    private func presentSubmenu(forRowIndex index: Int, from button: AccessoryButton,
                                allowSlideSubpage: Bool) {
        guard entries.indices.contains(index),
              let subItems = entries[index].submenu, !subItems.isEmpty else { return }
        // V105 (#7): Inside a bottom slide-in sheet, ALWAYS push a smooth right-to-left
        // slide-in subpage with Liquid Glass back button instead of an inline dropdown!
        if prefersSlideInSubmenu {
            guard allowSlideSubpage else { return }
            pushSlideInSubpage(forRowIndex: index)
            return
        }
        // Find top-level host view (NotebookView or window) to display the side-by-side flyout.
        let host: UIView? = view.superview?.superview?.superview ?? view.window
        let flyoutW: CGFloat = 228
        let flyoutH: CGFloat = CGFloat(subItems.count) * 43 + 14

        if let host {
            let rowRect = button.convert(button.bounds, to: host)
            let bubbleRect = (view.superview?.superview ?? view).convert(
                (view.superview?.superview ?? view).bounds, to: host)
            let fitsRight = bubbleRect.maxX + 8 + flyoutW <= host.bounds.maxX - 10
            let fitsLeft = bubbleRect.minX - 8 - flyoutW >= 10
            if fitsRight || fitsLeft {
                if activeFlyoutIndex == index, flyoutView != nil { return }
                dismissFlyout(animated: false)
                activeFlyoutIndex = index
                flyoutHostView = host

                let fx = fitsRight ? (bubbleRect.maxX + 8) : (bubbleRect.minX - 8 - flyoutW)
                let fy = max(12, min(host.bounds.maxY - host.safeAreaInsets.bottom - flyoutH - 12,
                                     rowRect.minY - 7))
                let container = UIView(frame: CGRect(x: fx, y: fy, width: flyoutW, height: flyoutH))
                container.backgroundColor = AppTheme.surface
                container.layer.cornerRadius = 16
                container.layer.borderWidth = 0.8
                container.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
                container.layer.shadowColor = UIColor.black.cgColor
                container.layer.shadowOpacity = 0.18
                container.layer.shadowRadius = 14
                container.layer.shadowOffset = CGSize(width: 0, height: 6)

                let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleFlyoutHover(_:)))
                container.addGestureRecognizer(hover)

                for (subIdx, subEntry) in subItems.enumerated() {
                    let subBtn = makeRowButton(for: subEntry, tag: subIdx, isSubItem: false)
                    subBtn.frame = CGRect(x: 6, y: 7 + CGFloat(subIdx) * 43,
                                          width: flyoutW - 12, height: 41)
                    let action = subEntry.action
                    subBtn.addAction(UIAction { [weak self, weak subBtn] _ in
                        guard let self, let subBtn else { return }
                        self.onActivation?(subBtn, subBtn.wasPressedByPencil)
                        self.dismissFlyout(animated: false)
                        self.onChoice?(action)
                    }, for: .touchUpInside)
                    container.addSubview(subBtn)
                }

                container.alpha = 0
                container.transform = CGAffineTransform(translationX: fitsRight ? -8 : 8, y: 0)
                    .scaledBy(x: 0.94, y: 0.94)
                host.addSubview(container)
                flyoutView = container
                onSubmenuOverlayChanged?(container)

                UIView.animate(withDuration: 0.18, delay: 0,
                               usingSpringWithDamping: 0.86, initialSpringVelocity: 0.15,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    container.alpha = 1
                    container.transform = .identity
                }
                return
            }
        }

        // Narrow window fallback: also use the clean right-to-left slide-in subpage!
        guard allowSlideSubpage else { return }
        pushSlideInSubpage(forRowIndex: index)
    }

    private func pushSlideInSubpage(forRowIndex index: Int) {
        guard entries.indices.contains(index),
              let subItems = entries[index].submenu, !subItems.isEmpty else { return }
        dismissFlyout(animated: false)
        subPageTitleLabel.text = entries[index].title
        subPageButtons.forEach { $0.removeFromSuperview() }
        subPageButtons.removeAll()
        for (subIdx, subEntry) in subItems.enumerated() {
            let subBtn = makeRowButton(for: subEntry, tag: subIdx, isSubItem: false)
            let action = subEntry.action
            subBtn.addAction(UIAction { [weak self, weak subBtn] _ in
                guard let self, let subBtn else { return }
                self.onActivation?(subBtn, subBtn.wasPressedByPencil)
                self.onChoice?(action)
            }, for: .touchUpInside)
            subPageButtons.append(subBtn)
            subPageScroll.addSubview(subBtn)
        }
        let b = view.bounds
        subPageView.isHidden = false
        subPageView.bounds = CGRect(origin: .zero, size: b.size)
        subPageView.center = CGPoint(x: b.width * 1.5, y: b.midY)
        subPageView.setNeedsLayout()
        subPageView.layoutIfNeeded()
        activeSubPageIndex = index
        // Position buttons before animating
        let subRowW = max(100, (b.width - 16) - 8)
        subPageBackButton.frame = CGRect(x: 10, y: 8, width: 38, height: 38)
        subPageTitleLabel.frame = CGRect(x: 54, y: 12, width: max(60, b.width - 108), height: 30)
        subPageDivider.frame = CGRect(x: 12, y: 52, width: max(40, b.width - 24), height: 1)
        subPageScroll.frame = CGRect(x: 8, y: 58, width: max(80, b.width - 16), height: max(40, b.height - 66))
        for (i, btn) in subPageButtons.enumerated() {
            btn.frame = CGRect(x: 4, y: CGFloat(i) * 45, width: subRowW, height: 43)
        }
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.90, initialSpringVelocity: 0.16,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.mainPageView.center = CGPoint(x: -b.width * 0.5, y: b.midY)
            self.subPageView.center = CGPoint(x: b.width * 0.5, y: b.midY)
        }
    }

    @objc private func popSubPageTapped() {
        subPageBackButton.feedback(in: view)
        guard activeSubPageIndex != nil else { return }
        activeSubPageIndex = nil
        let b = view.bounds
        UIView.animate(withDuration: 0.26, delay: 0,
                       usingSpringWithDamping: 0.90, initialSpringVelocity: 0.14,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.mainPageView.center = CGPoint(x: b.width * 0.5, y: b.midY)
            self.subPageView.center = CGPoint(x: b.width * 1.5, y: b.midY)
        } completion: { _ in
            if self.activeSubPageIndex == nil {
                self.subPageView.isHidden = true
            }
        }
    }

    func dismissFlyout(animated: Bool) {
        flyoutCloseWork?.cancel()
        flyoutCloseWork = nil
        isHoveringFlyout = false
        activeFlyoutIndex = nil
        guard let fv = flyoutView else { return }
        flyoutView = nil
        onSubmenuOverlayChanged?(nil)
        if animated {
            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                fv.alpha = 0
                fv.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            } completion: { _ in
                fv.removeFromSuperview()
            }
        } else {
            fv.removeFromSuperview()
        }
    }

    @objc private func choose(_ button: AccessoryButton) {
        guard entries.indices.contains(button.tag), entries[button.tag].enabled else { return }
        let entry = entries[button.tag]
        onActivation?(button, button.wasPressedByPencil)
        if entry.submenu != nil {
            if !prefersSlideInSubmenu && activeFlyoutIndex == button.tag {
                dismissFlyout(animated: true)
            } else {
                presentSubmenu(forRowIndex: button.tag, from: button, allowSlideSubpage: true)
            }
            return
        }
        dismissFlyout(animated: false)
        onChoice?(entry.action)
    }
}
