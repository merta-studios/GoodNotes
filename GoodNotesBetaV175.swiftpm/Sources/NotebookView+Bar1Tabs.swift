import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

extension NotebookView {
    // MARK: - V171 (#16): Real Multi-Document Bar 1 Tabs + "+" New Tab Button

    @available(iOS 17.5, *)
    var bar1TabCanvasFeedback: UICanvasFeedbackGenerator {
        if let gen = bar1TabCanvasFeedbackStorage as? UICanvasFeedbackGenerator { return gen }
        let gen = UICanvasFeedbackGenerator(view: bar1TabsScrollView)
        bar1TabCanvasFeedbackStorage = gen
        return gen
    }

    func initializeBar1TabsIfNeeded() {
        guard bar1Tabs.isEmpty else { return }
        let firstID = UUID()
        activeBar1TabID = firstID
        let defaultTpl = pages.first?.template ?? PageTemplateDescriptor.defaultBlankA5
        var items: [Bar1TabItem] = [
            Bar1TabItem(id: firstID, title: "Betadokument", pages: pages,
                        activePageIndex: activePageIndex, undoStack: undoStack,
                        redoStack: redoStack, pan: pan, zoom: zoom)
        ]
        for idx in 1...10 {
            items.append(Bar1TabItem(
                id: UUID(),
                title: "Platzhalter \(idx)",
                pages: [NotebookPage(strokes: [], template: defaultTpl)],
                activePageIndex: 0,
                undoStack: [],
                redoStack: [],
                pan: .zero,
                zoom: 1))
        }
        bar1Tabs = items
    }

    func saveActiveBar1TabState() {
        guard let idx = bar1Tabs.firstIndex(where: { $0.id == activeBar1TabID }) else { return }
        bar1Tabs[idx].pages = pages
        bar1Tabs[idx].activePageIndex = activePageIndex
        bar1Tabs[idx].undoStack = undoStack
        bar1Tabs[idx].redoStack = redoStack
        bar1Tabs[idx].pan = pan
        bar1Tabs[idx].zoom = zoom
    }

    func applyBar1TabState(_ item: Bar1TabItem) {
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
        }
        if !selectedIDs.isEmpty { clearSelection() }
        dismissAllOpenPopovers(animated: false, restorePreparedTool: true)
        cancelActiveScrollAnimationsForDocumentMutation()

        activeBar1TabID = item.id
        pages = item.pages.isEmpty ? [NotebookPage(strokes: [])] : item.pages
        activePageIndex = max(0, min(pages.count - 1, item.activePageIndex))
        pageRevisions = Array(repeating: 1, count: pages.count)
        lastDocumentPageCount = pages.count
        undoStack = item.undoStack
        redoStack = item.redoStack
        documentTemplateVersion &+= 1

        let tpl = pages[activePageIndex].template
        InkGeometry.setPage(tpl)
        activePaperTemplateView.template = tpl
        let newActiveSize = displaySize(for: tpl)
        if newActiveSize.width > 1 { pageSize = newActiveSize }
        activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)
        zoom = item.zoom
        pan = item.pan
        gesturePan = pan
        syncFingerScrollViewGeometry()

        pencilKitModelRevision &+= 1
        rebuildStrokeIndex()
        inkLayerCount = page.strokes.count
        pencilKitProjection.setCommitted(
            displayedPencilKitStrokes(),
            revision: pencilKitModelRevision,
            force: true,
            allowsHighResolutionRefresh: true)
        pencilKitProjectionRevision = pencilKitModelRevision
        if isMetalEngineActive {
            metalPageScene.setCommittedStrokes(page.strokes, aspect: tpl.aspectRatio)
            renderMetalCanvases(syncWithTransaction: true)
        }
        updatePencilKitSurfaceGeometry()
        updateVisiblePassivePages(forceRefresh: true)
        updateHistoryButtons()
        updateHoverCursor()
        if isZoomViewActive {
            syncZoomOverviewOverlay()
            syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
        }
        refreshPagesSidebar(scrollToActive: true)
    }

    func switchBar1Tab(to tabID: UUID) {
        guard tabID != activeBar1TabID,
              let target = bar1Tabs.first(where: { $0.id == tabID }) else { return }
        let snap = captureCanvasTransitionSnapshot()
        saveActiveBar1TabState()
        applyBar1TabState(target)
        for v in bar1TabViews {
            v.isActive = (v.itemID == activeBar1TabID)
            v.showsCloseButton = bar1Tabs.count > 1
        }
        UIView.animate(withDuration: 0.22, delay: 0,
                       usingSpringWithDamping: 0.88, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            let upperHeight = self.upperGreenBaseHeight + self.resolvedStatusInset()
            let tabH: CGFloat = min(34, max(26, upperHeight - 4))
            self.layoutBar1Tabs(tabHeight: tabH)
            if let activeView = self.bar1TabViews.first(where: { $0.itemID == self.activeBar1TabID }) {
                self.bar1TabsScrollView.scrollRectToVisible(activeView.frame.insetBy(dx: -16, dy: 0), animated: false)
            }
        }
        animatePageCountTransition(snapshot: snap, removing: false)
    }

    func rebuildBar1TabViews() {
        for v in bar1TabViews { v.removeFromSuperview() }
        bar1TabViews.removeAll()
        for d in bar1TabDividers { d.removeFromSuperview() }
        bar1TabDividers.removeAll()
        let showClose = bar1Tabs.count > 1
        for (idx, item) in bar1Tabs.enumerated() {
            let isActive = (item.id == activeBar1TabID)
            let tab = Bar1TabControl(itemID: item.id, title: item.title,
                                     isActive: isActive,
                                     showsCloseButton: showClose)
            tab.onTapBody = isActive ? { [weak self] control, wasPencil in
                guard let self, !self.isAnyToolbarScrolling else { return }
                self.interactionFeedback(control, pencil: wasPencil)
                self.presentBar1TabMenu(for: control.itemID, from: control)
            } : nil
            tab.onTapClose = nil
            tab.onTapArrow = { [weak self] control, arrowBtn, wasPencil in
                guard let self, !self.isAnyToolbarScrolling else { return }
                self.interactionFeedback(arrowBtn, pencil: wasPencil)
                self.presentBar1TabMenu(for: control.itemID, from: arrowBtn)
            }
            bar1TabsScrollView.addSubview(tab)
            bar1TabViews.append(tab)
            if idx + 1 < bar1Tabs.count {
                let divider = UIView()
                divider.backgroundColor = UIColor.white.withAlphaComponent(0.14)
                divider.layer.cornerRadius = 0.5
                divider.isUserInteractionEnabled = false
                bar1TabsScrollView.addSubview(divider)
                bar1TabDividers.append(divider)
            }
        }
        setNeedsLayout()
    }

    func presentBar1TabMenu(for tabID: UUID, from sourceView: UIView) {
        guard let idx = bar1Tabs.firstIndex(where: { $0.id == tabID }) else { return }
        if penPanel is Bar1TabMenuPopoverViewController, penSource === sourceView {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closeArrowheadBar(animated: false)
        let panel = Bar1TabMenuPopoverViewController(tabTitle: bar1Tabs[idx].title)
        panel.onFeedback = { [weak self] v, pencil in
            self?.interactionFeedback(v, pencil: pencil)
        }
        panel.onLiveTitleChange = { [weak self] newTitle in
            guard let self,
                  let targetIdx = self.bar1Tabs.firstIndex(where: { $0.id == tabID }) else { return }
            self.bar1Tabs[targetIdx].title = newTitle
            if self.bar1TabViews.indices.contains(targetIdx) {
                self.bar1TabViews[targetIdx].setTitle(newTitle)
            }
        }
        panel.onEditDocument = { [weak self] in
            self?.presentDocumentEditModal()
        }
        showPenPanel(panel, from: sourceView, forSelection: false, forBar2Anchor: true)
    }

    func presentDocumentEditModal() {
        dismissAllOpenPopovers(animated: false, restorePreparedTool: false)
        hideSqueezeRing()
        documentEditOverlay?.removeFromSuperview()
        let overlay = DocumentEditModalOverlayView()
        overlay.onDismiss = { [weak self] in
            self?.documentEditOverlay = nil
        }
        documentEditOverlay = overlay
        overlay.presentAnimated(in: self)
    }

    func bar1UniformTabWidth(tabHeight: CGFloat) -> CGFloat {
        return round(tabHeight * 6.0)
    }

    func layoutBar1Tabs(tabHeight: CGFloat) {
        guard tabHeight > 4 else { return }
        // V175 / V176: Compensate for the 11pt curved bottom ears (`tabBottomR`) on each tab so
        // adjacent tab bodies sit compactly close together with centered subtle vertical dividers.
        let gap: CGFloat = -16
        let uniformW = bar1UniformTabWidth(tabHeight: tabHeight)
        let activeIdx = bar1Tabs.firstIndex(where: { $0.id == activeBar1TabID })
        var x: CGFloat = 0
        for (idx, _) in bar1Tabs.enumerated() where bar1TabViews.indices.contains(idx) {
            let v = bar1TabViews[idx]
            if bar1DraggingTabIndex == idx {
                v.bounds = CGRect(origin: .zero, size: CGSize(width: uniformW, height: tabHeight))
                v.layoutTabContent()
            } else {
                v.frame = CGRect(x: x, y: 0, width: uniformW, height: tabHeight)
            }
            if bar1TabDividers.indices.contains(idx) {
                let div = bar1TabDividers[idx]
                let divH = min(18, max(12, tabHeight * 0.56))
                let divX = round(x + uniformW + (gap - 1.0) * 0.5)
                div.frame = CGRect(x: divX, y: round((tabHeight - divH) * 0.5), width: 1.0, height: divH)
                let adjacentToActive = (activeIdx == idx || activeIdx == idx + 1)
                let adjacentToDrag = (bar1DraggingTabIndex == idx || bar1DraggingTabIndex == idx + 1)
                div.isHidden = adjacentToActive || adjacentToDrag
            }
            x += uniformW + gap
        }
        if let activeIdx, bar1DraggingTabIndex == nil, bar1TabViews.indices.contains(activeIdx) {
            bar1TabsScrollView.bringSubviewToFront(bar1TabViews[activeIdx])
        }
        let totalW = max(x + 14, bar1TabsScrollView.bounds.width + 1)
        bar1TabsScrollView.contentSize = CGSize(width: totalW, height: tabHeight)
        bar1TabsScrollView.isScrollEnabled = true
    }

    @objc func handleBar1TabReorder(_ gesture: UILongPressGestureRecognizer) {
        let upperHeight = upperGreenBaseHeight + resolvedStatusInset()
        let tabH: CGFloat = min(34, max(26, upperHeight - 4))
        let loc = gesture.location(in: bar1TabsScrollView)

        switch gesture.state {
        case .began:
            guard let hitIdx = bar1TabViews.firstIndex(where: { $0.frame.contains(loc) }) else {
                gesture.isEnabled = false
                gesture.isEnabled = true
                return
            }
            bar1TabsScrollView.panGestureRecognizer.isEnabled = false
            bar1TabsScrollView.panGestureRecognizer.isEnabled = true
            bar1DraggingTabIndex = hitIdx
            bar1TabDragStartOffsetX = bar1TabViews[hitIdx].center.x - loc.x
            let dragged = bar1TabViews[hitIdx]
            bar1TabsScrollView.bringSubviewToFront(dragged)
            if #available(iOS 17.5, *) {
                bar1TabCanvasFeedback.alignmentOccurred(at: loc)
            } else {
                legacyFeedback.selectionChanged()
            }
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                dragged.transform = CGAffineTransform(scaleX: 1.05, y: 1.05)
                dragged.alpha = 0.94
            }

        case .changed:
            guard let dragIdx = bar1DraggingTabIndex, bar1TabViews.indices.contains(dragIdx) else { return }
            let dragged = bar1TabViews[dragIdx]
            let halfW = dragged.bounds.width * 0.5
            let maxCenterX = max(halfW, bar1TabsScrollView.contentSize.width - halfW)
            let clampedCenterX = min(maxCenterX, max(0, loc.x + bar1TabDragStartOffsetX))
            dragged.center = CGPoint(x: clampedCenterX, y: tabH * 0.5)

            // Auto-scroll softly when dragging near left/right clip bounds
            let visX = loc.x - bar1TabsScrollView.contentOffset.x
            let edgeZone: CGFloat = 34
            if visX < edgeZone && bar1TabsScrollView.contentOffset.x > 0 {
                let nextX = max(0, bar1TabsScrollView.contentOffset.x - 8)
                bar1TabsScrollView.contentOffset.x = nextX
            } else if visX > bar1TabsScrollView.bounds.width - edgeZone {
                let maxOff = max(0, bar1TabsScrollView.contentSize.width - bar1TabsScrollView.bounds.width)
                let nextX = min(maxOff, bar1TabsScrollView.contentOffset.x + 8)
                bar1TabsScrollView.contentOffset.x = nextX
            }

            let gap: CGFloat = -16
            let slotStep = max(1, bar1UniformTabWidth(tabHeight: tabH) + gap)
            var targetIdx = dragIdx
            for idx in bar1Tabs.indices where idx != dragIdx {
                let slotMidX = CGFloat(idx) * slotStep + dragged.bounds.width * 0.5
                if idx < dragIdx && clampedCenterX < slotMidX {
                    targetIdx = min(targetIdx, idx)
                } else if idx > dragIdx && clampedCenterX > slotMidX {
                    targetIdx = max(targetIdx, idx)
                }
            }
            if targetIdx != dragIdx {
                let item = bar1Tabs.remove(at: dragIdx)
                bar1Tabs.insert(item, at: targetIdx)
                let view = bar1TabViews.remove(at: dragIdx)
                bar1TabViews.insert(view, at: targetIdx)
                bar1DraggingTabIndex = targetIdx
                if #available(iOS 17.5, *) {
                    bar1TabCanvasFeedback.alignmentOccurred(at: CGPoint(x: clampedCenterX, y: tabH * 0.5))
                } else {
                    legacyFeedback.selectionChanged()
                }
                UIView.animate(withDuration: 0.18, delay: 0,
                               usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.layoutBar1Tabs(tabHeight: tabH)
                }
            }

        case .ended, .cancelled, .failed:
            guard let dragIdx = bar1DraggingTabIndex, bar1TabViews.indices.contains(dragIdx) else {
                bar1DraggingTabIndex = nil
                return
            }
            let dragged = bar1TabViews[dragIdx]
            bar1DraggingTabIndex = nil
            UIView.animate(withDuration: 0.22, delay: 0,
                           usingSpringWithDamping: 0.85, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                dragged.transform = .identity
                dragged.alpha = 1
                self.layoutBar1Tabs(tabHeight: tabH)
            }

        default:
            break
        }
    }
}

/// Interactive Bar 1 tab view: uniform width, background-free when inactive, downward
/// chevron button (black on hover & click, no background hubbel), and non-destructive X/body.
final class Bar1TabControl: UIControl {
    let itemID: UUID
    var isActive: Bool {
        didSet {
            guard isActive != oldValue else { return }
            updateAppearance()
            setNeedsLayout()
        }
    }
    var showsCloseButton: Bool {
        didSet {
            closeButton.isHidden = !showsCloseButton
            setNeedsLayout()
        }
    }
    var onTapBody: ((Bar1TabControl, Bool) -> Void)?
    var onTapClose: ((Bar1TabControl, UIView, Bool) -> Void)?
    var onTapArrow: ((Bar1TabControl, UIView, Bool) -> Void)?

    private let shapeLayer = CAShapeLayer()
    private let bodyHighlightLayer = CAShapeLayer()
    private let titleLabel = UILabel()
    private let arrowButton = UIButton(type: .custom)
    private let closeButton = AccessoryButton(type: .custom)
    private var lastTouchWasPencil = false
    private var isBodyHovered = false
    private var isBodyPressed = false
    private var isArrowHovered = false
    private var isArrowPressed = false
    private var arrowTouchWasPencil = false

    init(itemID: UUID, title: String, isActive: Bool, showsCloseButton: Bool) {
        self.itemID = itemID
        self.isActive = isActive
        self.showsCloseButton = showsCloseButton
        super.init(frame: .zero)
        layer.addSublayer(shapeLayer)
        layer.addSublayer(bodyHighlightLayer)

        titleLabel.text = title
        titleLabel.font = AppTheme.futuraDemi(13.5)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false
        addSubview(titleLabel)

        let downCfg = UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        let downTemplate = UIImage(systemName: "chevron.down", withConfiguration: downCfg)?
            .withRenderingMode(.alwaysTemplate)
        arrowButton.setImage(downTemplate, for: .normal)
        arrowButton.backgroundColor = .clear
        arrowButton.layer.cornerRadius = 8
        arrowButton.layer.cornerCurve = .continuous
        arrowButton.tintColor = .white
        arrowButton.imageView?.contentMode = .scaleAspectFit
        arrowButton.accessibilityLabel = "Dokumentoptionen"
        arrowButton.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleArrowHover(_:))))
        arrowButton.addTarget(self, action: #selector(arrowTouchDown(_:forEvent:)), for: .touchDown)
        arrowButton.addTarget(self, action: #selector(arrowTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        arrowButton.addTarget(self, action: #selector(arrowTapped), for: .touchUpInside)
        addSubview(arrowButton)

        let xImg = UIImage(systemName: "xmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold))?
            .withTintColor(UIColor.white.withAlphaComponent(0.92), renderingMode: .alwaysOriginal)
        closeButton.setImage(xImg, for: .normal)
        closeButton.restingColor = .clear
        closeButton.hoverSurfaceColor = UIColor.black.withAlphaComponent(0.14)
        closeButton.pressedSurfaceColor = UIColor.black.withAlphaComponent(0.24)
        closeButton.layer.cornerRadius = 9
        closeButton.isHidden = !showsCloseButton
        closeButton.accessibilityLabel = "Tab schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        addSubview(closeButton)

        addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleBodyHover(_:))))
        addTarget(self, action: #selector(bodyTouchDown), for: .touchDown)
        addTarget(self, action: #selector(bodyTouchUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        addTarget(self, action: #selector(bodyActivated), for: .touchUpInside)
        updateAppearance()
    }
    required init?(coder: NSCoder) { fatalError("Use init(itemID:title:isActive:showsCloseButton:)") }

    func setTitle(_ title: String) {
        titleLabel.text = title
        setNeedsLayout()
    }

    private func updateAppearance() {
        if isActive {
            shapeLayer.fillColor = UIColor(red: 0.36, green: 0.57, blue: 0.43, alpha: 1).cgColor
        } else {
            shapeLayer.fillColor = UIColor.clear.cgColor
            shapeLayer.path = nil
        }
        titleLabel.textColor = isActive ? .white : UIColor.white.withAlphaComponent(0.90)
        refreshBodyHighlight()
        refreshArrowTint()
    }

    private func refreshBodyHighlight() {
        if isBodyPressed {
            bodyHighlightLayer.fillColor = UIColor.black.withAlphaComponent(0.18).cgColor
        } else if isBodyHovered {
            bodyHighlightLayer.fillColor = UIColor.black.withAlphaComponent(0.10).cgColor
        } else {
            bodyHighlightLayer.fillColor = UIColor.clear.cgColor
        }
    }

    private func refreshArrowTint() {
        if isArrowPressed {
            arrowButton.backgroundColor = UIColor.black.withAlphaComponent(0.24)
            arrowButton.tintColor = .white
        } else if isArrowHovered {
            arrowButton.backgroundColor = UIColor.black.withAlphaComponent(0.14)
            arrowButton.tintColor = .white
        } else {
            arrowButton.backgroundColor = .clear
            arrowButton.tintColor = isActive ? .white : UIColor.white.withAlphaComponent(0.88)
        }
    }

    @objc private func handleBodyHover(_ gesture: UIHoverGestureRecognizer) {
        let pt = gesture.location(in: self)
        let onChild = arrowButton.frame.contains(pt) || (!closeButton.isHidden && closeButton.frame.contains(pt))
        let hovered = !onChild && (gesture.state == .began || gesture.state == .changed)
        guard hovered != isBodyHovered else { return }
        isBodyHovered = hovered
        refreshBodyHighlight()
    }

    @objc private func bodyTouchDown() {
        isBodyPressed = true
        refreshBodyHighlight()
    }

    @objc private func bodyTouchUp() {
        isBodyPressed = false
        refreshBodyHighlight()
    }

    @objc private func handleArrowHover(_ gesture: UIHoverGestureRecognizer) {
        let hovered = (gesture.state == .began || gesture.state == .changed)
        guard hovered != isArrowHovered else { return }
        isArrowHovered = hovered
        refreshArrowTint()
    }

    @objc private func arrowTouchDown(_ sender: UIButton, forEvent event: UIEvent?) {
        arrowTouchWasPencil = event?.allTouches?.contains(where: { $0.type == .pencil }) ?? false
        isArrowPressed = true
        refreshArrowTint()
    }

    @objc private func arrowTouchUp() {
        isArrowPressed = false
        refreshArrowTint()
    }

    @objc private func arrowTapped() {
        onTapArrow?(self, arrowButton, arrowTouchWasPencil)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        lastTouchWasPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutTabContent()
    }

    func layoutTabContent() {
        let w = bounds.width
        let h = bounds.height
        guard w > 1, h > 1 else { return }
        shapeLayer.frame = bounds
        bodyHighlightLayer.frame = bounds
        let bottomR = min(11, h * 0.36)
        let tabPath = AppTheme.documentTabPath(width: w, height: h,
                                               topRadius: 11, bottomRadius: bottomR).cgPath
        bodyHighlightLayer.path = tabPath
        if isActive {
            shapeLayer.path = tabPath
        } else {
            shapeLayer.path = nil
        }
        let bodyLeft = bottomR + 8
        let bodyRight = w - bottomR - 8
        let closeSide: CGFloat = showsCloseButton ? 18 : 0
        closeButton.frame = CGRect(x: bodyRight - closeSide,
                                   y: (h - closeSide) * 0.5,
                                   width: closeSide, height: closeSide)
        let arrowBtnW: CGFloat = 20
        let arrowGap: CGFloat = 4
        let maxLabelW = max(24, closeButton.frame.minX - (showsCloseButton ? 6 : 0) - arrowBtnW - arrowGap - bodyLeft)
        let measuredLabelW = ceil(titleLabel.sizeThatFits(CGSize(width: maxLabelW, height: h)).width)
        let labelW = min(maxLabelW, measuredLabelW)
        titleLabel.frame = CGRect(x: bodyLeft, y: 0, width: labelW, height: h)
        arrowButton.frame = CGRect(x: titleLabel.frame.maxX + arrowGap,
                                   y: (h - 20) * 0.5,
                                   width: arrowBtnW, height: 20)
    }

    @objc private func bodyActivated() {
        onTapBody?(self, lastTouchWasPencil)
    }

    @objc private func closeTapped() {
        onTapClose?(self, closeButton, closeButton.wasPressedByPencil)
    }
}

/// V173: Empty modal window opened by "Dokument bearbeiten" in the Bar 1 tab menu,
/// matching `MoreTemplatesOverlayView`'s exact chrome, shadow, and close button.
final class DocumentEditModalOverlayView: UIView {
    var onDismiss: (() -> Void)?

    private let backdropView = UIView()
    private let panel = UIView()
    private let headerBar = UIView()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let titleLabel = UILabel()
    private let headerDivider = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        backdropView.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        backdropView.isUserInteractionEnabled = true
        addSubview(backdropView)

        panel.backgroundColor = AppTheme.surface
        panel.layer.cornerRadius = 26
        panel.layer.borderWidth = 0.8
        panel.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        panel.layer.shadowColor = UIColor.black.cgColor
        panel.layer.shadowOpacity = 0.28
        panel.layer.shadowRadius = 30
        panel.layer.shadowOffset = CGSize(width: 0, height: 14)
        panel.clipsToBounds = true
        addSubview(panel)

        headerBar.backgroundColor = AppTheme.surface
        panel.addSubview(headerBar)

        closeButton.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        headerBar.addSubview(closeButton)

        titleLabel.text = "Dokument bearbeiten"
        titleLabel.font = AppTheme.futuraDemi(17)
        titleLabel.textColor = AppTheme.ink
        titleLabel.textAlignment = .center
        headerBar.addSubview(titleLabel)

        headerDivider.backgroundColor = AppTheme.border
        headerBar.addSubview(headerDivider)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdropView.frame = bounds
        let panelW = min(bounds.width - 36, 760)
        let panelH = min(bounds.height - 40, 740)
        panel.frame = CGRect(
            x: round((bounds.width - panelW) * 0.5),
            y: round((bounds.height - panelH) * 0.5),
            width: panelW, height: panelH)

        let headerH: CGFloat = 58
        headerBar.frame = CGRect(x: 0, y: 0, width: panelW, height: headerH)
        let btnSide: CGFloat = 38
        closeButton.frame = CGRect(x: 14, y: (headerH - btnSide) * 0.5, width: btnSide, height: btnSide)
        titleLabel.frame = CGRect(x: 64, y: 0, width: max(120, panelW - 128), height: headerH)
        headerDivider.frame = CGRect(x: 0, y: headerH - 0.6, width: panelW, height: 0.6)
    }

    func presentAnimated(in host: UIView) {
        frame = host.bounds
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.addSubview(self)
        layoutIfNeeded()
        backdropView.alpha = 0
        panel.alpha = 0
        panel.transform = .identity
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 1
            self.panel.alpha = 1
        }
    }

    @objc private func closeTapped() {
        UIView.animate(withDuration: 0.18, delay: 0,
                       options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
            self.backdropView.alpha = 0
            self.panel.alpha = 0
        } completion: { [weak self] _ in
            guard let self else { return }
            self.removeFromSuperview()
            self.onDismiss?()
        }
    }
}

final class NotebookTextView: UITextView {
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        false
    }

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        builder.remove(menu: .standardEdit)
        builder.remove(menu: .lookup)
        builder.remove(menu: .share)
        builder.remove(menu: .replace)
        builder.remove(menu: .format)
        builder.remove(menu: .textStyle)
        builder.remove(menu: .spelling)
        builder.remove(menu: .substitutions)
        builder.remove(menu: .transformations)
        builder.remove(menu: .speech)
    }
}

final class TextEditorHostView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: -8).contains(point)
    }
}

#if canImport(ImagePlayground)
@MainActor
@available(iOS 18.2, *)
final class ImagePlaygroundBridge: NSObject, ImagePlaygroundViewController.Delegate {
    private let onCreate: (URL) -> Void
    private let onCancel: () -> Void

    init(onCreate: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
        self.onCreate = onCreate
        self.onCancel = onCancel
    }

    func imagePlaygroundViewController(_ imagePlaygroundViewController: ImagePlaygroundViewController,
                                       didCreateImageAt imageURL: URL) {
        imagePlaygroundViewController.dismiss(animated: true) { [onCreate] in
            onCreate(imageURL)
        }
    }

    func imagePlaygroundViewControllerDidCancel(_ imagePlaygroundViewController: ImagePlaygroundViewController) {
        imagePlaygroundViewController.dismiss(animated: true) { [onCancel] in
            onCancel()
        }
    }
}
#endif

/// Screen-space live ink rendered by NotebookView's original Core Graphics
/// renderer. It is never converted to PencilKit until Pencil lift.
