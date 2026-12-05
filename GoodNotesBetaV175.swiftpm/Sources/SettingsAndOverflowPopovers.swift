import UIKit
import GoodNotesEngine

// MARK: - 8c. V177 Bar 2 Overflow Popover ("Werkzeuge" / "Zubehör")

final class Bar2OverflowPopoverViewController: UIViewController, BubbleHostedPanel {
    enum Mode {
        case normalTools(items: [Bar2NormalTool], active: Bar2NormalTool?, onSelect: (Bar2NormalTool, Bool) -> Void)
        case accessories(items: [Bar2AccessoryTool], activeSet: Set<Bar2AccessoryTool>, onSelect: (Bar2AccessoryTool, Bool) -> Void)
    }

    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onFeedback: ((UIView, Bool) -> Void)?

    private var mode: Mode
    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let scrollView = BubbleScrollView()
    private var rows: [(button: AccessoryButton, icon: UIImageView, label: UILabel, check: UIImageView, divider: UIView?)] = []

    init(mode: Mode) {
        self.mode = mode
        super.init(nibName: nil, bundle: nil)
        preferredContentSize = desiredSize()
    }

    required init?(coder: NSCoder) { fatalError("Use init(mode:)") }

    func update(mode: Mode) {
        self.mode = mode
        rebuildRows()
        preferredContentSize = desiredSize()
        if isViewLoaded && view.window != nil {
            view.setNeedsLayout()
            onBubbleSizeChange?()
        }
    }

    private var rowCount: Int {
        switch mode {
        case .normalTools(let items, _, _): return items.count
        case .accessories(let items, _, _): return items.count
        }
    }

    private func desiredSize() -> CGSize {
        let count = max(1, rowCount)
        let contentH = CGFloat(count) * 50 + 8
        return CGSize(width: 248, height: min(370, 68 + contentH + 8))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppTheme.surface

        switch mode {
        case .normalTools: titleLabel.text = "Werkzeuge"
        case .accessories: titleLabel.text = "Zubehör"
        }
        titleLabel.font = AppTheme.futuraDemi(20)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        view.addSubview(titleLabel)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        scrollView.showsVerticalScrollIndicator = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.backgroundColor = .clear
        view.addSubview(scrollView)

        rebuildRows()
    }

    private func rebuildRows() {
        for r in rows {
            r.button.removeFromSuperview()
            r.divider?.removeFromSuperview()
        }
        rows.removeAll()

        let checkCfg = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        let items: [(title: String, assetName: String, isSelected: Bool, tag: Int)] = {
            switch mode {
            case .normalTools(let list, let active, _):
                titleLabel.text = "Werkzeuge"
                return list.enumerated().map { ($0.element.title, $0.element.assetName, $0.element == active, $0.offset) }
            case .accessories(let list, let activeSet, _):
                titleLabel.text = "Zubehör"
                return list.enumerated().map { ($0.element.title, $0.element.assetName, activeSet.contains($0.element), $0.offset) }
            }
        }()

        for (i, entry) in items.enumerated() {
            let row = AccessoryButton(frame: .zero)
            row.tag = entry.tag
            row.restingColor = entry.isSelected ? AppTheme.penSelection.withAlphaComponent(0.14) : AppTheme.modeRest
            row.hoverSurfaceColor = AppTheme.hover
            row.pressedSurfaceColor = AppTheme.pressed
            row.layer.cornerRadius = 16
            if #available(iOS 13.0, *) {
                var mask: CACornerMask = []
                if i == 0 { mask.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
                if i == items.count - 1 { mask.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
                row.layer.maskedCorners = mask
            }
            row.addTarget(self, action: #selector(rowTapped(_:)), for: .touchUpInside)

            let icon = UIImageView(image: BlattwerkArtwork.image(entry.assetName, selected: false, traits: traitCollection)?
                .withRenderingMode(.alwaysOriginal))
            icon.contentMode = .scaleAspectFit
            icon.isUserInteractionEnabled = false
            row.addSubview(icon)

            let lbl = UILabel()
            lbl.text = entry.title
            lbl.font = AppTheme.futuraMedium(15.5)
            lbl.textColor = entry.isSelected ? AppTheme.selected : AppTheme.ink
            lbl.isUserInteractionEnabled = false
            row.addSubview(lbl)

            let check = UIImageView(image: UIImage(systemName: "checkmark.circle.fill", withConfiguration: checkCfg))
            check.tintColor = AppTheme.penSelection
            check.contentMode = .scaleAspectFit
            check.isUserInteractionEnabled = false
            check.isHidden = !entry.isSelected
            row.addSubview(check)

            scrollView.addSubview(row)

            var divider: UIView?
            if i > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                scrollView.addSubview(d)
                divider = d
            }
            rows.append((row, icon, lbl, check, divider))
        }
        view.setNeedsLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        guard w > 1, h > 1 else { return }
        titleLabel.frame = CGRect(x: 56, y: 15, width: max(1, w - 112), height: 38)
        closeButton.frame = CGRect(x: w - 64, y: 10, width: 50, height: 50)
        scrollView.frame = CGRect(x: 12, y: 66, width: max(1, w - 24), height: max(1, h - 76))

        let rowH: CGFloat = 50
        let gw = max(1, scrollView.bounds.width - 4)
        for (i, r) in rows.enumerated() {
            let y = CGFloat(i) * rowH + 4
            r.button.frame = CGRect(x: 2, y: y, width: gw, height: rowH)
            r.icon.frame = CGRect(x: 14, y: (rowH - 24) * 0.5, width: 24, height: 24)
            r.label.frame = CGRect(x: 48, y: 0, width: max(1, gw - 84), height: rowH)
            r.check.frame = CGRect(x: max(1, gw - 34), y: (rowH - 22) * 0.5, width: 22, height: 22)
            r.divider?.frame = CGRect(x: 2, y: y, width: gw, height: 1)
        }
        scrollView.contentSize = CGSize(width: scrollView.bounds.width,
                                        height: CGFloat(rows.count) * rowH + 8)
    }

    @objc private func rowTapped(_ sender: AccessoryButton) {
        onFeedback?(sender, sender.wasPressedByPencil)
        let idx = sender.tag
        let wasPencil = sender.wasPressedByPencil
        switch mode {
        case .normalTools(let items, _, let onSelect):
            guard items.indices.contains(idx) else { return }
            let picked = items[idx]
            PopoverChrome.dismiss(self)
            onSelect(picked, wasPencil)
        case .accessories(let items, _, let onSelect):
            guard items.indices.contains(idx) else { return }
            let picked = items[idx]
            PopoverChrome.dismiss(self)
            onSelect(picked, wasPencil)
        }
    }

    @objc private func closeTapped() {
        onFeedback?(closeButton, closeButton.wasPressedByPencil)
        PopoverChrome.dismiss(self)
    }
}

// MARK: - 9. V109 (#11) / V176 / V177 App-Wide "Einstellungen" Modal Window

private final class ToolbarCustomizeRowView: UIView {
    enum ActionKind {
        case none
        case remove(enabled: Bool)
        case add
    }

    var onAction: ((Bool) -> Void)?
    var onDragBegan: ((UIPanGestureRecognizer) -> Void)?
    var onDragChanged: ((UIPanGestureRecognizer) -> Void)?
    var onDragEnded: ((UIPanGestureRecognizer) -> Void)?

    private let backgroundPill = UIView()
    private let actionButton = UIButton(type: .system)
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let dragHandle = UIImageView()
    private let dragTouchArea = UIView()
    private var showsDragHandle = false
    private var actionKind: ActionKind = .none
    private var wasPressedByPencil = false

    init(title: String,
         assetName: String?,
         action: ActionKind,
         showsDragHandle: Bool,
         interactiveRow: Bool,
         cornerMask: CACornerMask) {
        self.actionKind = action
        self.showsDragHandle = showsDragHandle
        super.init(frame: .zero)
        isUserInteractionEnabled = interactiveRow

        backgroundPill.backgroundColor = AppTheme.modeRest
        backgroundPill.layer.cornerRadius = 16
        backgroundPill.layer.cornerCurve = .continuous
        backgroundPill.layer.maskedCorners = cornerMask
        addSubview(backgroundPill)

        switch action {
        case .none:
            actionButton.isHidden = true
        case .remove(let enabled):
            let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
            actionButton.setImage(UIImage(systemName: "minus.circle.fill", withConfiguration: cfg), for: .normal)
            actionButton.tintColor = .systemRed
            actionButton.isEnabled = enabled
            actionButton.alpha = enabled ? 1.0 : 0.28
        case .add:
            let cfg = UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
            actionButton.setImage(UIImage(systemName: "plus.circle.fill", withConfiguration: cfg), for: .normal)
            actionButton.tintColor = AppTheme.penSelection
            actionButton.isEnabled = true
        }
        actionButton.addTarget(self, action: #selector(actionTapped), for: .touchUpInside)
        backgroundPill.addSubview(actionButton)

        if let assetName {
            iconView.image = BlattwerkArtwork.image(assetName, selected: false, traits: traitCollection)?
                .withRenderingMode(.alwaysOriginal)
            iconView.contentMode = .scaleAspectFit
            iconView.isUserInteractionEnabled = false
            backgroundPill.addSubview(iconView)
        } else {
            iconView.isHidden = true
        }

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(15)
        titleLabel.textColor = interactiveRow ? AppTheme.ink : AppTheme.muted
        titleLabel.isUserInteractionEnabled = false
        backgroundPill.addSubview(titleLabel)

        let gripCfg = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        dragHandle.image = UIImage(systemName: "line.3.horizontal", withConfiguration: gripCfg)
        dragHandle.tintColor = AppTheme.muted
        dragHandle.contentMode = .scaleAspectFit
        dragHandle.isHidden = !showsDragHandle
        dragHandle.isUserInteractionEnabled = false
        backgroundPill.addSubview(dragHandle)

        dragTouchArea.backgroundColor = .clear
        dragTouchArea.isHidden = !showsDragHandle
        backgroundPill.addSubview(dragTouchArea)

        if showsDragHandle {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.maximumNumberOfTouches = 1
            dragTouchArea.addGestureRecognizer(pan)
        } else if case .add = action {
            let tap = UITapGestureRecognizer(target: self, action: #selector(rowAddTapped))
            backgroundPill.addGestureRecognizer(tap)
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.backgroundPill.backgroundColor = AppTheme.modeRest
            if let assetName {
                self.iconView.image = BlattwerkArtwork.image(assetName, selected: false, traits: self.traitCollection)?
                    .withRenderingMode(.alwaysOriginal)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(...)") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        backgroundPill.frame = bounds
        var leftX: CGFloat = 16
        if !actionButton.isHidden {
            actionButton.frame = CGRect(x: 8, y: (h - 36) * 0.5, width: 36, height: 36)
            leftX = actionButton.frame.maxX + 6
        }
        if !iconView.isHidden {
            iconView.frame = CGRect(x: leftX, y: (h - 24) * 0.5, width: 24, height: 24)
            leftX = iconView.frame.maxX + 12
        }
        var rightEdge = w - 16
        if showsDragHandle {
            dragTouchArea.frame = CGRect(x: w - 48, y: 0, width: 48, height: h)
            dragHandle.frame = CGRect(x: w - 34, y: (h - 18) * 0.5, width: 18, height: 18)
            rightEdge = dragTouchArea.frame.minX - 6
        }
        titleLabel.frame = CGRect(x: leftX, y: 0, width: max(20, rightEdge - leftX), height: h)
    }

    func setDragging(_ dragging: Bool) {
        UIView.animate(withDuration: 0.14, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = dragging ? CGAffineTransform(scaleX: 1.02, y: 1.02) : .identity
            self.backgroundPill.backgroundColor = dragging ? AppTheme.surface : AppTheme.modeRest
            self.layer.shadowOpacity = dragging ? 0.18 : 0
            self.layer.shadowRadius = dragging ? 10 : 0
            self.layer.shadowOffset = CGSize(width: 0, height: 4)
            self.layer.shadowColor = UIColor.black.cgColor
        }
    }

    @objc private func actionTapped() {
        onAction?(wasPressedByPencil)
    }

    @objc private func rowAddTapped() {
        onAction?(wasPressedByPencil)
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began: onDragBegan?(gesture)
        case .changed: onDragChanged?(gesture)
        case .ended, .cancelled, .failed: onDragEnded?(gesture)
        default: break
        }
    }
}

final class SettingsModalOverlayView: UIView {
    var onDismiss: (() -> Void)?
    var onInteraction: ((UIView, Bool) -> Void)?

    private enum Route: Equatable {
        case root
        case documentEditing
        case toolbar
        case lasso
        case stylus

        var title: String {
            switch self {
            case .root: return "Einstellungen"
            case .documentEditing: return "Dokumentbearbeitung"
            case .toolbar: return "Werkzeugleiste"
            case .lasso: return "Lasso"
            case .stylus: return "Eingabestift"
            }
        }
    }

    private let backdropView = UIView()
    private let panel = UIView()
    private let panelClip = UIView()
    private let headerBar = UIView()
    private let backButton = GlassBackButton(frame: .zero)
    private let closeButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let headerDivider = UIView()
    private let pageViewport = UIView()

    // Route Stack
    private var routeStack: [Route] = [.root]
    private var currentPageView: UIView?
    private var transitionEpoch: UInt64 = 0

    // Root Page Views
    private let rootScroll = BubbleScrollView()
    private let rootDocEditButton = RoundedActionButton(frame: .zero)
    private let rootDivider = UIView()
    private let rootStylusButton = RoundedActionButton(frame: .zero)

    // Dokumentbearbeitung Page Views
    private let docEditScroll = BubbleScrollView()
    private let toolbarRowButton = RoundedActionButton(frame: .zero)
    private let toolsSectionLabel = UILabel()
    private let lassoRowButton = RoundedActionButton(frame: .zero)

    // Werkzeugleiste Customization Page Views
    private let toolbarScroll = BubbleScrollView()
    private let toolbarHeaderLabel = UILabel()
    private let toolbarMandatoryLabel = UILabel()
    private var toolbarMandatoryRow: ToolbarCustomizeRowView?
    private let toolbarToolsLabel = UILabel()
    private var toolbarToolRows: [(tool: Bar2NormalTool, view: ToolbarCustomizeRowView, divider: UIView?)] = []
    private let toolbarAccessoriesLabel = UILabel()
    private var toolbarAccessoryRows: [(accessory: Bar2AccessoryTool, view: ToolbarCustomizeRowView, divider: UIView?)] = []
    private let toolbarEmptyAccessoriesLabel = UILabel()
    private let toolbarRestoreLabel = UILabel()
    private let toolbarAllAddedLabel = UILabel()
    private var toolbarRestoreRows: [(view: ToolbarCustomizeRowView, divider: UIView?)] = []
    private let toolbarResetButton = RoundedActionButton(frame: .zero)

    // Drag state for Werkzeugleiste reordering
    private enum DragCategory {
        case normalTools
        case accessories
    }
    private var dragCategory: DragCategory?
    private var dragStartIndex: Int = 0
    private var dragCurrentIndex: Int = 0
    private var dragInitialCenterY: CGFloat = 0
    private var dragRowFrames: [CGRect] = []

    // Lasso Page Views
    private let lassoScroll = BubbleScrollView()
    private let lassoCardContainer = UIView()
    private let lassoRotationRowHighlight = UIView()
    private let lassoRotationTitle = UILabel()
    private let lassoRotationSwitch = PencilSwitch(frame: .zero)
    private let lassoFooterLabel = UILabel()

    // Eingabestift Page Views
    private let stylusScroll = BubbleScrollView()
    private let stylusStatusButton = RoundedActionButton(frame: .zero)
    private let stylusFooterLabel = UILabel()
    private let stylusDisconnectButton = RoundedActionButton(frame: .zero)

    private var storeObserver: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdropView.isUserInteractionEnabled = true
        addSubview(backdropView)

        panel.backgroundColor = .clear
        panel.layer.cornerRadius = 24
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.24
        panel.layer.shadowRadius = 28
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = false
        addSubview(panel)

        panelClip.backgroundColor = AppTheme.surface
        panelClip.layer.cornerRadius = 24
        panelClip.layer.cornerCurve = .continuous
        panelClip.layer.borderWidth = 0.8
        panelClip.layer.borderColor = AppTheme.border.cgColor
        panelClip.clipsToBounds = true
        panel.addSubview(panelClip)

        pageViewport.backgroundColor = .clear
        pageViewport.clipsToBounds = true
        panelClip.addSubview(pageViewport)

        headerBar.backgroundColor = AppTheme.surface
        panelClip.addSubview(headerBar)

        backButton.isHidden = true
        backButton.alpha = 0
        backButton.addTarget(self, action: #selector(backButtonTapped), for: .touchUpInside)
        headerBar.addSubview(backButton)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Einstellungen schließen"
        closeButton.addTarget(self, action: #selector(closeButtonTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        titleLabel.text = Route.root.title
        titleLabel.font = AppTheme.futuraDemi(19)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.78
        headerBar.addSubview(titleLabel)

        headerDivider.backgroundColor = AppTheme.border
        panelClip.addSubview(headerDivider)

        buildPages()
        rebuildToolbarCustomizationRows()
        syncFromStore()

        storeObserver = NotificationCenter.default.addObserver(
            forName: AppSettingsStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuildToolbarCustomizationRows()
            self?.syncFromStore()
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            self.panelClip.backgroundColor = AppTheme.surface
            self.panelClip.layer.borderColor = AppTheme.border.cgColor
            self.headerBar.backgroundColor = AppTheme.surface
            self.headerDivider.backgroundColor = AppTheme.border
            self.rootDivider.backgroundColor = AppTheme.border
            self.lassoCardContainer.backgroundColor = AppTheme.modeRest
            self.lassoRotationRowHighlight.backgroundColor = AppTheme.hover
        }
    }

    deinit {
        if let storeObserver {
            NotificationCenter.default.removeObserver(storeObserver)
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    private func configureGroupedButton(_ button: RoundedActionButton,
                                        title: String,
                                        showsArrow: Bool,
                                        maskedCorners: CACornerMask?) {
        button.setLabel(title)
        button.setLeadingIcon(nil)
        button.showsArrow = showsArrow
        button.arrowTintColor = AppTheme.muted
        button.usesFullPillCorners = false
        button.customCornerRadius = 16
        if let maskedCorners {
            button.layer.maskedCorners = maskedCorners
        } else {
            button.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                          .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
    }

    private func buildPages() {
        for scroll in [rootScroll, docEditScroll, toolbarScroll, lassoScroll, stylusScroll] {
            scroll.showsVerticalScrollIndicator = true
            scroll.showsHorizontalScrollIndicator = false
            scroll.alwaysBounceVertical = true
            scroll.backgroundColor = .clear
        }

        // 1. Root page (NO icons on rows)
        configureGroupedButton(rootDocEditButton,
                               title: "Dokumentbearbeitung",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMinYCorner, .layerMaxXMinYCorner])
        rootDocEditButton.addTarget(self, action: #selector(openDocumentEditing), for: .touchUpInside)
        rootScroll.addSubview(rootDocEditButton)

        rootDivider.backgroundColor = AppTheme.border
        rootScroll.addSubview(rootDivider)

        configureGroupedButton(rootStylusButton,
                               title: "Eingabestift",
                               showsArrow: true,
                               maskedCorners: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner])
        rootStylusButton.addTarget(self, action: #selector(openStylusPage), for: .touchUpInside)
        rootScroll.addSubview(rootStylusButton)

        // 2. Dokumentbearbeitung page (NO icons on rows)
        configureGroupedButton(toolbarRowButton,
                               title: "Werkzeugleiste",
                               showsArrow: true,
                               maskedCorners: nil)
        toolbarRowButton.addTarget(self, action: #selector(openToolbarSettings), for: .touchUpInside)
        docEditScroll.addSubview(toolbarRowButton)

        toolsSectionLabel.text = "WERKZEUGE"
        toolsSectionLabel.font = AppTheme.futuraDemi(11.5)
        toolsSectionLabel.textColor = AppTheme.muted
        docEditScroll.addSubview(toolsSectionLabel)

        configureGroupedButton(lassoRowButton,
                               title: "Lasso",
                               showsArrow: true,
                               maskedCorners: nil)
        lassoRowButton.addTarget(self, action: #selector(openLassoSettings), for: .touchUpInside)
        docEditScroll.addSubview(lassoRowButton)

        // 3. Werkzeugleiste customization page
        toolbarHeaderLabel.text = "Werkzeuge der Werkzeugleiste personalisieren:"
        toolbarHeaderLabel.font = AppTheme.futuraDemi(14.5)
        toolbarHeaderLabel.textColor = AppTheme.ink
        toolbarHeaderLabel.numberOfLines = 0
        toolbarScroll.addSubview(toolbarHeaderLabel)

        for (lbl, text) in [
            (toolbarMandatoryLabel, "PFLICHT"),
            (toolbarToolsLabel, "WERKZEUGE"),
            (toolbarAccessoriesLabel, "ZUBEHÖR"),
            (toolbarRestoreLabel, "WIEDER HINZUFÜGEN")
        ] {
            lbl.text = text
            lbl.font = AppTheme.futuraDemi(11.5)
            lbl.textColor = AppTheme.muted
            toolbarScroll.addSubview(lbl)
        }

        toolbarEmptyAccessoriesLabel.text = "Keine ausgewählt"
        toolbarEmptyAccessoriesLabel.font = AppTheme.futuraMedium(13.5)
        toolbarEmptyAccessoriesLabel.textColor = AppTheme.muted
        toolbarEmptyAccessoriesLabel.textAlignment = .center
        toolbarEmptyAccessoriesLabel.backgroundColor = AppTheme.modeRest
        toolbarEmptyAccessoriesLabel.layer.cornerRadius = 16
        toolbarEmptyAccessoriesLabel.layer.cornerCurve = .continuous
        toolbarEmptyAccessoriesLabel.clipsToBounds = true
        toolbarScroll.addSubview(toolbarEmptyAccessoriesLabel)

        toolbarAllAddedLabel.text = "Du hast bereits alles hinzugefügt!"
        toolbarAllAddedLabel.font = AppTheme.futuraMedium(13.5)
        toolbarAllAddedLabel.textColor = AppTheme.muted
        toolbarAllAddedLabel.textAlignment = .center
        toolbarAllAddedLabel.backgroundColor = AppTheme.modeRest
        toolbarAllAddedLabel.layer.cornerRadius = 16
        toolbarAllAddedLabel.layer.cornerCurve = .continuous
        toolbarAllAddedLabel.clipsToBounds = true
        toolbarScroll.addSubview(toolbarAllAddedLabel)

        configureGroupedButton(toolbarResetButton,
                               title: "Anordnung zurücksetzen",
                               showsArrow: false,
                               maskedCorners: nil)
        toolbarResetButton.setLabel("Anordnung zurücksetzen", destructive: true)
        toolbarResetButton.addTarget(self, action: #selector(resetToolbarTapped), for: .touchUpInside)
        toolbarScroll.addSubview(toolbarResetButton)

        // 4. Lasso settings page
        lassoCardContainer.backgroundColor = AppTheme.modeRest
        lassoCardContainer.layer.cornerRadius = 16
        lassoCardContainer.layer.cornerCurve = .continuous
        lassoScroll.addSubview(lassoCardContainer)

        lassoRotationRowHighlight.backgroundColor = AppTheme.hover
        lassoRotationRowHighlight.layer.cornerRadius = 12
        lassoRotationRowHighlight.alpha = 0
        lassoRotationRowHighlight.isUserInteractionEnabled = false
        lassoCardContainer.addSubview(lassoRotationRowHighlight)

        lassoRotationTitle.text = "Drehung des Apple Pencils gleichzeitig zum Drehen beim Verschieben nutzen"
        lassoRotationTitle.font = AppTheme.futuraDemi(14.5)
        lassoRotationTitle.textColor = AppTheme.ink
        lassoRotationTitle.numberOfLines = 0
        lassoCardContainer.addSubview(lassoRotationTitle)

        lassoRotationSwitch.onTintColor = .systemGreen
        lassoRotationSwitch.accessibilityLabel = "Drehung des Apple Pencils gleichzeitig zum Drehen beim Verschieben nutzen"
        lassoRotationSwitch.addTarget(self, action: #selector(lassoRotationSwitchChanged(_:)), for: .valueChanged)
        lassoCardContainer.addSubview(lassoRotationSwitch)

        let lassoRowHover = UIHoverGestureRecognizer(target: self, action: #selector(lassoCardHoverChanged(_:)))
        lassoCardContainer.addGestureRecognizer(lassoRowHover)

        lassoFooterLabel.text = "Diese Funktion ist nur für Nutzer mit einem Apple Pencil Pro verfügbar!"
        lassoFooterLabel.font = AppTheme.futuraMedium(12.5)
        lassoFooterLabel.textColor = AppTheme.muted
        lassoFooterLabel.numberOfLines = 0
        lassoScroll.addSubview(lassoFooterLabel)

        // 5. Eingabestift page
        configureGroupedButton(stylusStatusButton,
                               title: "Apple Pencil",
                               showsArrow: false,
                               maskedCorners: nil)
        stylusStatusButton.isUserInteractionEnabled = false
        stylusScroll.addSubview(stylusStatusButton)

        stylusFooterLabel.text = "Wenn du einen Apple Pencil besitzt, nutze ihn einfach in der App. Er wird dann automatisch erkannt."
        stylusFooterLabel.font = AppTheme.futuraMedium(13)
        stylusFooterLabel.textColor = AppTheme.muted
        stylusFooterLabel.numberOfLines = 0
        stylusScroll.addSubview(stylusFooterLabel)

        configureGroupedButton(stylusDisconnectButton,
                               title: "Apple Pencil trennen",
                               showsArrow: false,
                               maskedCorners: nil)
        stylusDisconnectButton.setLabel("Apple Pencil trennen", destructive: true)
        stylusDisconnectButton.addTarget(self, action: #selector(disconnectApplePencilTapped(_:)), for: .touchUpInside)
        stylusScroll.addSubview(stylusDisconnectButton)

        pageViewport.addSubview(rootScroll)
        currentPageView = rootScroll
    }

    private func cornerMaskForRow(index: Int, count: Int) -> CACornerMask {
        var mask: CACornerMask = []
        if index == 0 { mask.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
        if index == count - 1 { mask.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
        return mask
    }

    private func rebuildToolbarCustomizationRows() {
        toolbarMandatoryRow?.removeFromSuperview()
        toolbarMandatoryRow = nil
        for item in toolbarToolRows {
            item.view.removeFromSuperview()
            item.divider?.removeFromSuperview()
        }
        toolbarToolRows.removeAll()
        for item in toolbarAccessoryRows {
            item.view.removeFromSuperview()
            item.divider?.removeFromSuperview()
        }
        toolbarAccessoryRows.removeAll()
        for item in toolbarRestoreRows {
            item.view.removeFromSuperview()
            item.divider?.removeFromSuperview()
        }
        toolbarRestoreRows.removeAll()

        let store = AppSettingsStore.shared

        // Pflicht: Lasso (non-interactive decorative)
        let mandatory = ToolbarCustomizeRowView(
            title: "Lasso",
            assetName: "BWLassoBlack",
            action: .none,
            showsDragHandle: false,
            interactiveRow: false,
            cornerMask: [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        )
        toolbarScroll.addSubview(mandatory)
        toolbarMandatoryRow = mandatory

        // Werkzeuge (min 1 must stay)
        let normalTools = store.visibleNormalTools
        let canRemoveNormal = normalTools.count > 1
        for (idx, tool) in normalTools.enumerated() {
            let row = ToolbarCustomizeRowView(
                title: tool.title,
                assetName: tool.assetName,
                action: .remove(enabled: canRemoveNormal),
                showsDragHandle: normalTools.count > 1,
                interactiveRow: true,
                cornerMask: cornerMaskForRow(index: idx, count: normalTools.count)
            )
            row.onAction = { [weak self] wasPencil in
                guard let self else { return }
                self.onInteraction?(row, wasPencil)
                AppSettingsStore.shared.removeNormalTool(tool)
            }
            row.onDragBegan = { [weak self] g in self?.beginToolbarDrag(category: .normalTools, index: idx, gesture: g) }
            row.onDragChanged = { [weak self] g in self?.updateToolbarDrag(gesture: g) }
            row.onDragEnded = { [weak self] _ in self?.endToolbarDrag() }
            toolbarScroll.addSubview(row)

            var divider: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                toolbarScroll.addSubview(d)
                divider = d
            }
            toolbarToolRows.append((tool, row, divider))
        }

        // Zubehör (all 4 may be removed)
        let accessories = store.visibleAccessoryTools
        toolbarEmptyAccessoriesLabel.isHidden = !accessories.isEmpty
        for (idx, acc) in accessories.enumerated() {
            let row = ToolbarCustomizeRowView(
                title: acc.title,
                assetName: acc.assetName,
                action: .remove(enabled: true),
                showsDragHandle: accessories.count > 1,
                interactiveRow: true,
                cornerMask: cornerMaskForRow(index: idx, count: accessories.count)
            )
            row.onAction = { [weak self] wasPencil in
                guard let self else { return }
                self.onInteraction?(row, wasPencil)
                AppSettingsStore.shared.removeAccessoryTool(acc)
            }
            row.onDragBegan = { [weak self] g in self?.beginToolbarDrag(category: .accessories, index: idx, gesture: g) }
            row.onDragChanged = { [weak self] g in self?.updateToolbarDrag(gesture: g) }
            row.onDragEnded = { [weak self] _ in self?.endToolbarDrag() }
            toolbarScroll.addSubview(row)

            var divider: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                toolbarScroll.addSubview(d)
                divider = d
            }
            toolbarAccessoryRows.append((acc, row, divider))
        }

        // Wieder hinzufügen
        enum RestoreItem {
            case normal(Bar2NormalTool)
            case accessory(Bar2AccessoryTool)
        }
        let restoreItems: [RestoreItem] =
            store.removedNormalTools.map { .normal($0) } +
            store.removedAccessoryTools.map { .accessory($0) }
        toolbarAllAddedLabel.isHidden = !restoreItems.isEmpty
        for (idx, item) in restoreItems.enumerated() {
            let title: String
            let asset: String
            switch item {
            case .normal(let t): title = t.title; asset = t.assetName
            case .accessory(let a): title = a.title; asset = a.assetName
            }
            let row = ToolbarCustomizeRowView(
                title: title,
                assetName: asset,
                action: .add,
                showsDragHandle: false,
                interactiveRow: true,
                cornerMask: cornerMaskForRow(index: idx, count: restoreItems.count)
            )
            row.onAction = { [weak self] wasPencil in
                guard let self else { return }
                self.onInteraction?(row, wasPencil)
                switch item {
                case .normal(let t): AppSettingsStore.shared.addNormalTool(t)
                case .accessory(let a): AppSettingsStore.shared.addAccessoryTool(a)
                }
            }
            toolbarScroll.addSubview(row)

            var divider: UIView?
            if idx > 0 {
                let d = UIView()
                d.backgroundColor = AppTheme.border
                d.isUserInteractionEnabled = false
                toolbarScroll.addSubview(d)
                divider = d
            }
            toolbarRestoreRows.append((row, divider))
        }

        let isDefault = store.isToolbarDefault
        toolbarResetButton.isEnabled = !isDefault
        toolbarResetButton.alpha = isDefault ? 0.42 : 1.0
        setNeedsLayout()
    }

    private func beginToolbarDrag(category: DragCategory, index: Int, gesture: UIPanGestureRecognizer) {
        dragCategory = category
        dragStartIndex = index
        dragCurrentIndex = index
        toolbarScroll.isScrollEnabled = false
        let rows: [ToolbarCustomizeRowView] = (category == .normalTools)
            ? toolbarToolRows.map(\.view)
            : toolbarAccessoryRows.map(\.view)
        guard rows.indices.contains(index) else { return }
        dragRowFrames = rows.map(\.frame)
        let activeRow = rows[index]
        dragInitialCenterY = activeRow.center.y
        toolbarScroll.bringSubviewToFront(activeRow)
        activeRow.setDragging(true)
        gesture.setTranslation(.zero, in: toolbarScroll)
    }

    private func updateToolbarDrag(gesture: UIPanGestureRecognizer) {
        guard let category = dragCategory else { return }
        let rows: [ToolbarCustomizeRowView] = (category == .normalTools)
            ? toolbarToolRows.map(\.view)
            : toolbarAccessoryRows.map(\.view)
        guard rows.indices.contains(dragStartIndex), !dragRowFrames.isEmpty else { return }
        let activeRow = rows[dragStartIndex]
        let minY = dragRowFrames.first!.midY
        let maxY = dragRowFrames.last!.midY
        let dy = gesture.translation(in: toolbarScroll).y
        let clampedCenterY = min(maxY, max(minY, dragInitialCenterY + dy))
        activeRow.center.y = clampedCenterY

        var targetIndex = dragCurrentIndex
        for (i, frame) in dragRowFrames.enumerated() {
            if abs(clampedCenterY - frame.midY) < frame.height * 0.48 {
                targetIndex = i
                break
            }
        }
        if targetIndex != dragCurrentIndex {
            dragCurrentIndex = targetIndex
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                var slotIdx = 0
                for i in rows.indices where i != self.dragStartIndex {
                    if slotIdx == targetIndex { slotIdx += 1 }
                    rows[i].frame = self.dragRowFrames[slotIdx]
                    slotIdx += 1
                }
            }
        }
    }

    private func endToolbarDrag() {
        guard let category = dragCategory else { return }
        let rows: [ToolbarCustomizeRowView] = (category == .normalTools)
            ? toolbarToolRows.map(\.view)
            : toolbarAccessoryRows.map(\.view)
        if rows.indices.contains(dragStartIndex) {
            rows[dragStartIndex].setDragging(false)
        }
        let from = dragStartIndex
        let to = dragCurrentIndex
        dragCategory = nil
        dragRowFrames.removeAll()
        toolbarScroll.isScrollEnabled = true
        if from != to {
            switch category {
            case .normalTools:
                AppSettingsStore.shared.moveNormalTool(from: from, to: to)
            case .accessories:
                AppSettingsStore.shared.moveAccessoryTool(from: from, to: to)
            }
        } else {
            UIView.animate(withDuration: 0.16) {
                self.setNeedsLayout()
                self.layoutIfNeeded()
            }
        }
    }

    private func view(for route: Route) -> UIView {
        switch route {
        case .root: return rootScroll
        case .documentEditing: return docEditScroll
        case .toolbar: return toolbarScroll
        case .lasso: return lassoScroll
        case .stylus: return stylusScroll
        }
    }

    private func syncFromStore() {
        let store = AppSettingsStore.shared
        lassoRotationSwitch.isOn = store.lassoPencilProRotationEnabled
        let connected = store.isApplePencilConnected
        let statusText = connected ? "Verbunden" : "Noch nicht erkannt"
        let statusColor: UIColor = connected ? AppTheme.penSelection : AppTheme.muted
        rootStylusButton.setDetailValue(statusText, color: statusColor)
        stylusStatusButton.setDetailValue(statusText, color: statusColor)
        stylusFooterLabel.isHidden = connected
        stylusDisconnectButton.isHidden = !connected
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds

        let side = min(min(bounds.width - 56, bounds.height - 72), 620)
        let clampedSide = max(280, round(side))
        panel.frame = CGRect(
            x: round((bounds.width - clampedSide) * 0.5),
            y: round((bounds.height - clampedSide) * 0.5),
            width: clampedSide,
            height: clampedSide)
        panelClip.frame = panel.bounds
        panel.layer.shadowPath = UIBezierPath(roundedRect: panel.bounds, cornerRadius: 24).cgPath

        let headerH: CGFloat = 58
        headerBar.frame = CGRect(x: 0, y: 0, width: clampedSide, height: headerH)
        let btnSide: CGFloat = 38
        let atRoot = routeStack.count <= 1
        backButton.isHidden = atRoot
        backButton.alpha = atRoot ? 0 : 1
        backButton.frame = CGRect(x: 14, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        closeButton.frame = CGRect(x: clampedSide - 14 - btnSide, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 64, y: 0, width: max(100, clampedSide - 128), height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.6, width: clampedSide, height: 0.6)

        pageViewport.frame = CGRect(x: 0, y: headerH, width: clampedSide, height: max(1, clampedSide - headerH))
        layoutAllPages(in: pageViewport.bounds)
    }

    private func layoutAllPages(in bounds: CGRect) {
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }
        let pad: CGFloat = 20
        let listW = max(120, w - pad * 2)
        let rowH: CGFloat = 50

        for scroll in [rootScroll, docEditScroll, toolbarScroll, lassoScroll, stylusScroll] {
            if scroll.transform == .identity {
                scroll.frame = bounds
            }
        }

        // Root
        rootDocEditButton.setRestingFrame(CGRect(x: pad, y: 20, width: listW, height: rowH))
        rootDivider.frame = CGRect(x: pad + 18, y: 20 + rowH - 0.5, width: max(20, listW - 36), height: 0.6)
        rootStylusButton.setRestingFrame(CGRect(x: pad, y: 20 + rowH, width: listW, height: rowH))
        rootScroll.contentSize = CGSize(width: w, height: max(h + 1, 20 + rowH * 2 + 24))

        // Dokumentbearbeitung
        toolbarRowButton.setRestingFrame(CGRect(x: pad, y: 20, width: listW, height: rowH))
        toolsSectionLabel.frame = CGRect(x: pad + 12, y: 20 + rowH + 22, width: max(40, listW - 24), height: 18)
        let lassoY = toolsSectionLabel.frame.maxY + 8
        lassoRowButton.setRestingFrame(CGRect(x: pad, y: lassoY, width: listW, height: rowH))
        docEditScroll.contentSize = CGSize(width: w, height: max(h + 1, lassoY + rowH + 24))

        // Werkzeugleiste
        var ty: CGFloat = 18
        let hdrH = ceil(toolbarHeaderLabel.sizeThatFits(CGSize(width: listW - 8, height: 100)).height)
        toolbarHeaderLabel.frame = CGRect(x: pad + 4, y: ty, width: listW - 8, height: hdrH)
        ty = toolbarHeaderLabel.frame.maxY + 18

        toolbarMandatoryLabel.frame = CGRect(x: pad + 12, y: ty, width: listW - 24, height: 16)
        ty += 22
        if let mandatory = toolbarMandatoryRow {
            mandatory.frame = CGRect(x: pad, y: ty, width: listW, height: rowH)
            ty += rowH
        }
        ty += 20

        toolbarToolsLabel.frame = CGRect(x: pad + 12, y: ty, width: listW - 24, height: 16)
        ty += 22
        for item in toolbarToolRows {
            if dragCategory != .normalTools {
                item.view.frame = CGRect(x: pad, y: ty, width: listW, height: rowH)
            }
            item.divider?.frame = CGRect(x: pad + 18, y: ty - 0.5, width: max(20, listW - 36), height: 0.6)
            ty += rowH
        }
        ty += 20

        toolbarAccessoriesLabel.frame = CGRect(x: pad + 12, y: ty, width: listW - 24, height: 16)
        ty += 22
        if toolbarAccessoryRows.isEmpty {
            toolbarEmptyAccessoriesLabel.frame = CGRect(x: pad, y: ty, width: listW, height: rowH)
            ty += rowH
        } else {
            for item in toolbarAccessoryRows {
                if dragCategory != .accessories {
                    item.view.frame = CGRect(x: pad, y: ty, width: listW, height: rowH)
                }
                item.divider?.frame = CGRect(x: pad + 18, y: ty - 0.5, width: max(20, listW - 36), height: 0.6)
                ty += rowH
            }
        }
        ty += 20

        toolbarRestoreLabel.frame = CGRect(x: pad + 12, y: ty, width: listW - 24, height: 16)
        ty += 22
        if toolbarRestoreRows.isEmpty {
            toolbarAllAddedLabel.frame = CGRect(x: pad, y: ty, width: listW, height: rowH)
            ty += rowH
        } else {
            for item in toolbarRestoreRows {
                item.view.frame = CGRect(x: pad, y: ty, width: listW, height: rowH)
                item.divider?.frame = CGRect(x: pad + 18, y: ty - 0.5, width: max(20, listW - 36), height: 0.6)
                ty += rowH
            }
        }
        ty += 22

        toolbarResetButton.setRestingFrame(CGRect(x: pad, y: ty, width: listW, height: rowH))
        ty = toolbarResetButton.frame.maxY + 24
        toolbarScroll.contentSize = CGSize(width: w, height: max(h + 1, ty))

        // Lasso
        let switchW: CGFloat = 58
        let switchH: CGFloat = 34
        let textMaxW = max(80, listW - 18 - switchW - 14 - 16)
        let textH = ceil(lassoRotationTitle.sizeThatFits(CGSize(width: textMaxW, height: 220)).height)
        let cardH = max(62, textH + 28)
        lassoCardContainer.frame = CGRect(x: pad, y: 20, width: listW, height: cardH)
        lassoRotationRowHighlight.frame = lassoCardContainer.bounds.insetBy(dx: 4, dy: 4)
        lassoRotationTitle.frame = CGRect(x: 18, y: round((cardH - textH) * 0.5), width: textMaxW, height: textH)
        lassoRotationSwitch.frame = CGRect(x: listW - 16 - switchW,
                                           y: round((cardH - switchH) * 0.5),
                                           width: switchW, height: switchH)
        let footerH = ceil(lassoFooterLabel.sizeThatFits(CGSize(width: max(80, listW - 24), height: 200)).height)
        lassoFooterLabel.frame = CGRect(x: pad + 12, y: lassoCardContainer.frame.maxY + 10,
                                        width: max(80, listW - 24), height: footerH)
        lassoScroll.contentSize = CGSize(width: w, height: max(h + 1, lassoFooterLabel.frame.maxY + 24))

        // Eingabestift
        stylusStatusButton.setRestingFrame(CGRect(x: pad, y: 20, width: listW, height: rowH))
        let stylusFooterH = ceil(stylusFooterLabel.sizeThatFits(CGSize(width: max(80, listW - 24), height: 200)).height)
        stylusFooterLabel.frame = CGRect(x: pad + 14, y: stylusStatusButton.frame.maxY + 12,
                                         width: max(80, listW - 24), height: stylusFooterH)
        stylusDisconnectButton.setRestingFrame(CGRect(x: pad, y: stylusStatusButton.frame.maxY + 18,
                                                      width: listW, height: rowH))
        stylusScroll.contentSize = CGSize(width: w, height: max(h + 1, max(stylusFooterLabel.frame.maxY, stylusDisconnectButton.frame.maxY) + 24))
    }

    private func navigate(to route: Route, forward: Bool) {
        guard let outgoing = currentPageView else { return }
        let incoming = view(for: route)
        guard outgoing !== incoming else { return }

        transitionEpoch &+= 1
        let epoch = transitionEpoch

        if forward {
            routeStack.append(route)
        }
        let atRoot = routeStack.count <= 1
        let w = max(1, pageViewport.bounds.width)
        let dir: CGFloat = forward ? 1 : -1

        incoming.transform = .identity
        incoming.frame = pageViewport.bounds
        incoming.alpha = 1
        if incoming.superview !== pageViewport {
            pageViewport.addSubview(incoming)
        }
        layoutAllPages(in: pageViewport.bounds)
        incoming.transform = CGAffineTransform(translationX: dir * w, y: 0)

        if !atRoot {
            backButton.isHidden = false
        }

        UIView.transition(with: titleLabel, duration: 0.24, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.titleLabel.text = route.title
        }

        UIView.animate(withDuration: 0.34, delay: 0,
                       usingSpringWithDamping: 0.92, initialSpringVelocity: 0.12,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            outgoing.transform = CGAffineTransform(translationX: -dir * w, y: 0)
            outgoing.alpha = 1
            incoming.transform = .identity
            self.backButton.alpha = atRoot ? 0 : 1
        } completion: { _ in
            guard self.transitionEpoch == epoch else { return }
            outgoing.transform = .identity
            outgoing.alpha = 1
            outgoing.removeFromSuperview()
            self.backButton.isHidden = atRoot
        }
        currentPageView = incoming
    }

    func presentAnimated() {
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = .identity
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
        }
    }

    func dismissAnimated(completion: @escaping () -> Void) {
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseIn]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
        } completion: { _ in
            self.removeFromSuperview()
            completion()
        }
    }

    private func hostViewController() -> UIViewController? {
        var responder: UIResponder? = self
        while let r = responder {
            if let vc = r as? UIViewController { return vc }
            responder = r.next
        }
        return window?.rootViewController
    }

    @objc private func openDocumentEditing() {
        onInteraction?(rootDocEditButton, rootDocEditButton.wasPressedByPencil)
        navigate(to: .documentEditing, forward: true)
    }

    @objc private func openStylusPage() {
        onInteraction?(rootStylusButton, rootStylusButton.wasPressedByPencil)
        navigate(to: .stylus, forward: true)
    }

    @objc private func openToolbarSettings() {
        onInteraction?(toolbarRowButton, toolbarRowButton.wasPressedByPencil)
        navigate(to: .toolbar, forward: true)
    }

    @objc private func openLassoSettings() {
        onInteraction?(lassoRowButton, lassoRowButton.wasPressedByPencil)
        navigate(to: .lasso, forward: true)
    }

    @objc private func resetToolbarTapped() {
        onInteraction?(toolbarResetButton, toolbarResetButton.wasPressedByPencil)
        guard !AppSettingsStore.shared.isToolbarDefault, let vc = hostViewController() else { return }
        let alert = UIAlertController(
            title: "Anordnung zurücksetzen?",
            message: "Möchtest du alle Werkzeuge und ihre Reihenfolge auf den Standard zurücksetzen?",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Zurücksetzen", style: .destructive) { _ in
            AppSettingsStore.shared.resetToolbarToDefault()
        })
        vc.present(alert, animated: true)
    }

    @objc private func lassoRotationSwitchChanged(_ sender: PencilSwitch) {
        onInteraction?(sender, sender.wasPressedByPencil)
        AppSettingsStore.shared.lassoPencilProRotationEnabled = sender.isOn
    }

    @objc private func lassoCardHoverChanged(_ gesture: UIHoverGestureRecognizer) {
        let hovered = gesture.state == .began || gesture.state == .changed
        UIView.animate(withDuration: 0.12, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.lassoRotationRowHighlight.alpha = hovered ? 1 : 0
        }
    }

    @objc private func disconnectApplePencilTapped(_ sender: RoundedActionButton) {
        onInteraction?(sender, sender.wasPressedByPencil)
        if sender.wasPressedByPencil {
            if let vc = hostViewController() {
                let alert = UIAlertController(
                    title: "Apple Pencil kann nicht getrennt werden!",
                    message: "Klicke die Option mit deinem Finger an, nicht mit dem Apple Pencil!",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "Okay!", style: .default))
                vc.present(alert, animated: true)
            }
            return
        }
        AppSettingsStore.shared.disconnectApplePencil()
    }

    @objc private func backButtonTapped() {
        onInteraction?(backButton, backButton.wasPressedByPencil)
        guard routeStack.count > 1 else { return }
        routeStack.removeLast()
        if let target = routeStack.last {
            navigate(to: target, forward: false)
        }
    }

    @objc private func closeButtonTapped() {
        onInteraction?(closeButton, closeButton.wasPressedByPencil)
        onDismiss?()
    }
}

