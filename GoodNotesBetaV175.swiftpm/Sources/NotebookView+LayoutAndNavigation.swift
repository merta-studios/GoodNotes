import UIKit
import GoodNotesEngine

// MARK: - NotebookView+LayoutAndChrome.swift

extension NotebookView {
    // MARK: - V93 Bar 2 "Mehr" Popover & "Nur lesen" Read-Only Mode

    func toggleMorePopover() {
        if penPanel is MorePopoverViewController {
            closePenPanel(animated: true)
            return
        }
        dismissAllOpenPopovers(animated: false, restorePreparedTool: false)
        hideSqueezeRing()
        let anchor = bar2Right[2].convert(bar2Right[2].bounds, to: self)
        let bottomLimit = bounds.height - safeAreaInsets.bottom - 12
        let availHeight = max(260, bottomLimit - (anchor.maxY + 9) - 16)
        // V110 (#11) / V111: Reuse cached full-page preview from `pageRenderCache` first so
        // tapping the More button NEVER stalls on heavy pages!
        let activeTpl = page.template
        let thumbW: CGFloat = 180
        let thumbH = max(40, ceil(thumbW * activeTpl.aspectRatio))
        let rev = pageRevisions.indices.contains(activePageIndex) ? pageRevisions[activePageIndex] : 0
        var previewThumb = pageRenderCache.cachedImage(
            pageIndex: activePageIndex, revision: rev, bucketWidth: Int(thumbW), inkOnly: false)
        if previewThumb == nil {
            if let rendered = PassivePageRenderer.render(
                strokes: page.strokes,
                template: activeTpl,
                pixelSize: CGSize(width: thumbW, height: thumbH),
                includeTemplate: true) {
                pageRenderCache.store(rendered, pageIndex: activePageIndex, revision: rev,
                                      bucketWidth: Int(thumbW), inkOnly: false)
                previewThumb = rendered
            }
        }
        var counts: [PageObjectCategory: Int] = [:]
        for s in page.strokes {
            if let cat = PageObjectCategory.category(of: s) {
                counts[cat, default: 0] += 1
            }
        }
        let targetPageIndex = activePageIndex
        let panel = MorePopoverViewController(height: availHeight,
                                              currentPageNumber: targetPageIndex + 1,
                                              totalPages: pages.count,
                                              pagePreviewImage: previewThumb,
                                              pageAspectRatio: activeTpl.aspectRatio,
                                              isBookmarked: page.isBookmarked,
                                              objectCountsByCategory: counts)
        panel.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        panel.onCopyPage = { [weak self] in
            self?.copyPage(at: targetPageIndex)
        }
        panel.onGoToPage = { [weak self] oneBasedPage in
            guard let self else { return }
            self.switchActivePage(to: oneBasedPage - 1, scrollToVisible: true)
            if self.isZoomViewActive {
                self.syncZoomOverviewOverlay()
                self.syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
            }
        }
        panel.onDeleteSelectedObjectCategories = { [weak self] categories in
            self?.deleteObjects(in: categories, onPageAt: targetPageIndex)
        }
        panel.onClearPage = { [weak self] in
            self?.confirmAndClearPage(at: targetPageIndex)
        }
        panel.onDeletePage = { [weak self] in
            self?.confirmAndDeletePage(at: targetPageIndex)
        }
        panel.onChangeTemplate = { [weak self] in
            self?.presentMoreTemplatesOverlay(changeCurrentPage: true)
        }
        panel.onRotatePage = { [weak self] direction in
            self?.rotateActivePage(by: direction)
        }
        panel.onToggleBookmark = { [weak self] in
            guard let self else { return false }
            return self.toggleBookmark(at: targetPageIndex)
        }
        panel.onHideTopBars = { [weak self] in
            self?.setTopBarsHidden(true, animated: true)
        }
        panel.onAddToOutline = { [weak self] in
            self?.promptAddToOutline(forPageAt: targetPageIndex)
        }
        panel.onOpenSettings = { [weak self] in
            self?.presentSettingsModalOverlay()
        }
        showPenPanel(panel, from: bar2Right[2], forSelection: false, forBar2Anchor: true)
    }

    func promptAddToOutline(forPageAt index: Int, from sourceView: UIView? = nil) {
        guard pages.indices.contains(index),
              let host = nearestViewController() ?? window?.rootViewController else { return }
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closeArrowheadBar(animated: false)
        let existing = pages[index].outlineTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let alert = UIAlertController(
            title: "Zur Gliederung hinzufügen",
            message: "Geben Sie einen Titel ein, um diese Seite zur Gliederung hinzuzufügen.",
            preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Titel"
            tf.text = existing.isEmpty ? nil : existing
            tf.autocapitalizationType = .sentences
            tf.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Hinzufügen", style: .default) { [weak self, weak alert] _ in
            guard let self, self.pages.indices.contains(index) else { return }
            let raw = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            self.pages[index].outlineTitle = raw.isEmpty ? "Unbenannt" : raw
            self.pageRevisions[index] &+= 1
            self.refreshPagesSidebar(scrollToActive: false)
        })
        host.present(alert, animated: true)
    }

    func promptRenameOutline(forPageAt index: Int, currentTitle: String, from sourceView: UIView) {
        guard pages.indices.contains(index),
              let host = nearestViewController() ?? window?.rootViewController else { return }
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closeArrowheadBar(animated: false)
        let alert = UIAlertController(
            title: "Gliederungspunkt umbenennen",
            message: nil,
            preferredStyle: .alert)
        alert.addTextField { tf in
            tf.placeholder = "Unbenannt"
            tf.text = currentTitle
            tf.autocapitalizationType = .sentences
            tf.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Speichern", style: .default) { [weak self, weak alert] _ in
            guard let self, self.pages.indices.contains(index) else { return }
            let raw = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if raw.isEmpty {
                self.confirmAndDeleteOutline(at: index)
            } else {
                self.pages[index].outlineTitle = raw
                self.pageRevisions[index] &+= 1
                self.refreshPagesSidebar(scrollToActive: false)
            }
        })
        host.present(alert, animated: true)
    }

    func confirmAndDeleteOutline(at index: Int) {
        guard pages.indices.contains(index),
              let host = nearestViewController() ?? window?.rootViewController else { return }
        let title = pages[index].outlineTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Gliederungspunkt"
        let alert = UIAlertController(
            title: "Gliederungspunkt entfernen?",
            message: "Möchtest du „\(title.isEmpty ? "Unbenannt" : title)“ wirklich aus der Gliederung entfernen?",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "Entfernen", style: .destructive) { [weak self] _ in
            guard let self, self.pages.indices.contains(index) else { return }
            self.pages[index].outlineTitle = nil
            self.pageRevisions[index] &+= 1
            self.refreshPagesSidebar(scrollToActive: false)
        })
        host.present(alert, animated: true)
    }

    func presentSidebarPageMenu(for index: Int, cardView: UIView, chevronView: UIView) {
        guard pages.indices.contains(index) else { return }
        if penPanel is SidebarPageMenuPopoverViewController {
            closePenPanel(animated: true)
            return
        }
        dismissAllOpenPopovers(animated: false, restorePreparedTool: false)
        hideSqueezeRing()
        let canPaste = hasActiveCopiedPage() || AddPagePopoverViewController.canImportFromPasteboard()
        let maxAvailH = max(240, bounds.height - safeAreaInsets.top - safeAreaInsets.bottom - 32)
        let panel = SidebarPageMenuPopoverViewController(
            canPastePage: canPaste,
            canDeletePage: pages.count > 1,
            maxAvailableHeight: maxAvailH)
        panel.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        panel.onPasteAbove = { [weak self] in
            self?.pastePage(relativeTo: index, position: .beforeCurrent)
        }
        panel.onPasteBelow = { [weak self] in
            self?.pastePage(relativeTo: index, position: .afterCurrent)
        }
        panel.onCopyPage = { [weak self] in
            self?.copyPage(at: index)
        }
        panel.onDuplicatePage = { [weak self] in
            self?.duplicatePage(at: index)
        }
        panel.onRotateRight = { [weak self] in
            guard let self, self.pages.indices.contains(index) else { return }
            if index != self.activePageIndex {
                self.switchActivePage(to: index, scrollToVisible: false)
            }
            self.rotateActivePage(by: .clockwise90)
        }
        panel.onAddToOutline = { [weak self, weak cardView] in
            self?.promptAddToOutline(forPageAt: index, from: cardView)
        }
        panel.onExportPage = { [weak self] in
            self?.presentExportModalOverlay()
        }
        panel.onClearPage = { [weak self, weak cardView] in
            self?.confirmAndClearPage(at: index, from: cardView)
        }
        panel.onTrashPage = { [weak self, weak cardView] in
            self?.confirmAndDeletePage(at: index, from: cardView)
        }

        let cardInSelf = cardView.convert(cardView.bounds, to: self)
        let bubbleW = panel.preferredContentSize.width + 16
        let edge: DockEdge?
        if sidebarPresentedAsSheet || usesBottomSheetPopovers {
            edge = nil
        } else if cardInSelf.maxX + 10 + bubbleW <= bounds.width - 12 {
            edge = .left
        } else {
            edge = .right
        }
        showPenPanel(panel, from: chevronView, forSelection: false, forBar2Anchor: false, preferredEdge: edge)
    }

    // MARK: - V177 (#9): Bar 2 Custom Toolbar Overflow & Temporary Hidden-Tool Animations

    func normalToolViewPair(_ tool: Bar2NormalTool) -> (button: ToolButton, hover: UIView) {
        switch tool {
        case .pen: return (penButton, penHoverFrame)
        case .eraser: return (eraserButton, eraserHoverFrame)
        case .text:
            let idx = preparedButtons.firstIndex(where: { $0.0 == .text })!
            return (preparedButtons[idx].1, preparedHoverFrames[idx])
        case .stickers:
            let idx = preparedButtons.firstIndex(where: { $0.0 == .stickers })!
            return (preparedButtons[idx].1, preparedHoverFrames[idx])
        case .images:
            let idx = preparedButtons.firstIndex(where: { $0.0 == .images })!
            return (preparedButtons[idx].1, preparedHoverFrames[idx])
        case .forms:
            let idx = preparedButtons.firstIndex(where: { $0.0 == .forms })!
            return (preparedButtons[idx].1, preparedHoverFrames[idx])
        case .note:
            let idx = preparedButtons.firstIndex(where: { $0.0 == .note })!
            return (preparedButtons[idx].1, preparedHoverFrames[idx])
        case .laser:
            let idx = preparedButtons.firstIndex(where: { $0.0 == .laser })!
            return (preparedButtons[idx].1, preparedHoverFrames[idx])
        }
    }

    func accessoryViewPair(_ acc: Bar2AccessoryTool) -> (button: ToolButton, hover: UIView, tile: UIView?) {
        switch acc {
        case .zoomView:
            let idx = bar2UtilityButtons.firstIndex(where: { $0.0 == .zoomView })!
            return (bar2UtilityButtons[idx].1, bar2UtilityHoverFrames[idx], zoomViewSelectedTile)
        case .ruler:
            let idx = bar2UtilityButtons.firstIndex(where: { $0.0 == .ruler })!
            return (bar2UtilityButtons[idx].1, bar2UtilityHoverFrames[idx], rulerSelectedTile)
        case .table:
            let idx = preparedButtons.firstIndex(where: { $0.0 == .table })!
            return (preparedButtons[idx].1, preparedHoverFrames[idx], nil)
        case .timer:
            let idx = bar2UtilityButtons.firstIndex(where: { $0.0 == .timer })!
            return (bar2UtilityButtons[idx].1, bar2UtilityHoverFrames[idx], timerSelectedTile)
        }
    }

    func currentActiveNormalToolInBar2() -> Bar2NormalTool? {
        if let p = preparedTool {
            switch p {
            case .text: return .text
            case .stickers: return .stickers
            case .images: return .images
            case .forms: return .forms
            case .note: return .note
            case .laser: return .laser
            case .table: return nil
            }
        }
        if tool == .eraser { return .eraser }
        if tool == .lasso { return nil }
        return .pen
    }

    func currentActiveAccessoriesInBar2() -> Set<Bar2AccessoryTool> {
        var set: Set<Bar2AccessoryTool> = []
        if isZoomViewActive { set.insert(.zoomView) }
        if isRulerVisible { set.insert(.ruler) }
        if preparedTool == .table { set.insert(.table) }
        if isTimerBarVisible { set.insert(.timer) }
        return set
    }

    func updateBar2TempToolModels(fromSettingsChange: Bool) -> (appearing: [UIView], disappearing: [UIView]) {
        let store = AppSettingsStore.shared
        if fromSettingsChange,
           let activeNormal = currentActiveNormalToolInBar2(),
           !store.visibleNormalTools.contains(activeNormal) {
            if let fallback = store.visibleNormalTools.first {
                activateNormalBar2Tool(fallback, animatedSelection: false)
            } else {
                select(.lasso, from: nil, pencilGesture: false)
            }
        }
        if fromSettingsChange {
            for acc in store.removedAccessoryTools {
                switch acc {
                case .zoomView where isZoomViewActive: setZoomViewActive(false, animated: true)
                case .ruler where isRulerVisible: setRulerVisible(false, animated: true)
                case .timer where isTimerBarVisible: setTimerBarVisible(false, animated: true)
                case .table where preparedTool == .table:
                    closePreparedPanel(restoreTool: true)
                default: break
                }
            }
        }

        let prevTempNormal = activeTempNormalTool
        let prevTempAcc = Set(activeTempAccessories)

        let desiredTempNormal: Bar2NormalTool? = {
            guard let cur = currentActiveNormalToolInBar2(),
                  !store.visibleNormalTools.contains(cur) else { return nil }
            return cur
        }()
        let activeAccs = currentActiveAccessoriesInBar2()
        let desiredTempAcc = store.removedAccessoryTools.filter { activeAccs.contains($0) }

        activeTempNormalTool = desiredTempNormal
        activeTempAccessories = desiredTempAcc

        normalOverflowButton.isHidden = store.removedNormalTools.isEmpty
        accessoryOverflowButton.isHidden = store.removedAccessoryTools.isEmpty

        var appearing: [UIView] = []
        var disappearing: [UIView] = []

        for t in Bar2NormalTool.allCases {
            let (btn, hover) = normalToolViewPair(t)
            let isVisible = store.visibleNormalTools.contains(t) || desiredTempNormal == t
            let wasTemp = (prevTempNormal == t) && !store.visibleNormalTools.contains(t)
            let nowTemp = (desiredTempNormal == t)
            if nowTemp && !wasTemp {
                btn.layer.removeAllAnimations()
                btn.isHidden = false
                btn.transform = .identity
                btn.alpha = 1
                hover.isHidden = false
                appearing.append(btn)
            } else if wasTemp && !nowTemp {
                btn.layer.removeAllAnimations()
                btn.isHidden = false
                btn.transform = .identity
                btn.alpha = 1
                hover.isHidden = true
                disappearing.append(btn)
            } else {
                btn.layer.removeAllAnimations()
                btn.transform = .identity
                btn.alpha = 1
                btn.isHidden = !isVisible
                hover.isHidden = !isVisible
            }
        }

        for a in Bar2AccessoryTool.allCases {
            let (btn, hover, tile) = accessoryViewPair(a)
            let isVisible = store.visibleAccessoryTools.contains(a) || desiredTempAcc.contains(a)
            let wasTemp = prevTempAcc.contains(a) && !store.visibleAccessoryTools.contains(a)
            let nowTemp = desiredTempAcc.contains(a)
            if nowTemp && !wasTemp {
                btn.layer.removeAllAnimations()
                btn.isHidden = false
                btn.transform = .identity
                btn.alpha = 1
                hover.isHidden = false
                tile?.isHidden = false
                appearing.append(btn)
            } else if wasTemp && !nowTemp {
                btn.layer.removeAllAnimations()
                btn.isHidden = false
                btn.transform = .identity
                btn.alpha = 1
                hover.isHidden = true
                tile?.isHidden = true
                disappearing.append(btn)
            } else {
                btn.layer.removeAllAnimations()
                btn.transform = .identity
                btn.alpha = 1
                btn.isHidden = !isVisible
                hover.isHidden = !isVisible
                tile?.isHidden = !isVisible
            }
        }

        return (appearing, disappearing)
    }

    func animateBar2TempTools(appearing: [UIView], disappearing: [UIView], animated: Bool) {
        guard !appearing.isEmpty || !disappearing.isEmpty else { return }
        tempOverflowAnimEpoch &+= 1
        let epoch = tempOverflowAnimEpoch
        if !animated {
            for v in appearing {
                v.transform = .identity
                v.alpha = 1
                v.isHidden = false
            }
            for v in disappearing {
                v.transform = .identity
                v.alpha = 1
                v.isHidden = true
            }
            return
        }
        for v in appearing {
            v.transform = CGAffineTransform(scaleX: 0.08, y: 0.08)
            v.alpha = 0
            v.isHidden = false
        }
        if !appearing.isEmpty {
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.80, initialSpringVelocity: 0.25,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                for v in appearing {
                    v.transform = .identity
                    v.alpha = 1
                }
            }
        }
        if !disappearing.isEmpty {
            UIView.animate(withDuration: 0.20, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseIn, .allowUserInteraction]) {
                for v in disappearing {
                    v.transform = CGAffineTransform(scaleX: 0.08, y: 0.08)
                    v.alpha = 0
                }
            } completion: { _ in
                guard self.tempOverflowAnimEpoch == epoch else { return }
                let store = AppSettingsStore.shared
                for v in disappearing {
                    let stillVisible: Bool = {
                        if let t = Bar2NormalTool.allCases.first(where: { self.normalToolViewPair($0).button === v }) {
                            return store.visibleNormalTools.contains(t) || self.activeTempNormalTool == t
                        }
                        if let a = Bar2AccessoryTool.allCases.first(where: { self.accessoryViewPair($0).button === v }) {
                            return store.visibleAccessoryTools.contains(a) || self.activeTempAccessories.contains(a)
                        }
                        return false
                    }()
                    v.transform = .identity
                    v.alpha = 1
                    v.isHidden = !stillVisible
                }
            }
        }
    }

    func syncBar2CustomToolbarState(animated: Bool, fromSettingsChange: Bool = false) {
        let rowStart = animated ? captureToolRow() : []
        let delta = updateBar2TempToolModels(fromSettingsChange: fromSettingsChange)
        setNeedsLayout()
        layoutIfNeeded()
        if animated {
            let rowTarget = captureToolRow(presentation: false)
            animateToolRow(from: rowStart, to: rowTarget)
        }
        animateBar2TempTools(appearing: delta.appearing, disappearing: delta.disappearing, animated: animated)
        if let overflowVC = penPanel as? Bar2OverflowPopoverViewController {
            let store = AppSettingsStore.shared
            if penSource === normalOverflowButton {
                let items = store.removedNormalTools
                if items.isEmpty {
                    closePenPanel(animated: true)
                } else {
                    overflowVC.update(mode: .normalTools(
                        items: items,
                        active: currentActiveNormalToolInBar2(),
                        onSelect: { [weak self] picked, wasPencil in
                            self?.activateNormalBar2Tool(picked, animatedSelection: !wasPencil)
                        }))
                }
            } else if penSource === accessoryOverflowButton {
                let items = store.removedAccessoryTools
                if items.isEmpty {
                    closePenPanel(animated: true)
                } else {
                    overflowVC.update(mode: .accessories(
                        items: items,
                        activeSet: currentActiveAccessoriesInBar2(),
                        onSelect: { [weak self] picked, _ in
                            self?.activateAccessoryBar2Tool(picked)
                        }))
                }
            }
        }
    }

    func activateNormalBar2Tool(_ t: Bar2NormalTool, animatedSelection: Bool = true) {
        switch t {
        case .pen:
            let targetPen: DrawingTool = (lastNonEraserTool == .eraser || lastNonEraserTool == .lasso)
                ? .fineliner : lastNonEraserTool
            select(targetPen, from: penButton)
        case .eraser:
            select(.eraser, from: eraserButton)
        case .text:
            selectPrepared(.text, from: normalToolViewPair(.text).button, userInitiated: animatedSelection)
        case .stickers:
            selectPrepared(.stickers, from: normalToolViewPair(.stickers).button, userInitiated: animatedSelection)
        case .images:
            selectPrepared(.images, from: normalToolViewPair(.images).button, userInitiated: animatedSelection)
        case .forms:
            selectPrepared(.forms, from: normalToolViewPair(.forms).button, userInitiated: animatedSelection)
        case .note:
            selectPrepared(.note, from: normalToolViewPair(.note).button, userInitiated: animatedSelection)
        case .laser:
            selectPrepared(.laser, from: normalToolViewPair(.laser).button, userInitiated: animatedSelection)
        }
    }

    func activateAccessoryBar2Tool(_ acc: Bar2AccessoryTool) {
        switch acc {
        case .zoomView:
            toggleZoomView(animated: true)
        case .ruler:
            toggleRuler(animated: true)
        case .timer:
            toggleTimerBar(animated: true)
        case .table:
            selectPrepared(.table, from: accessoryViewPair(.table).button, userInitiated: false)
        }
    }

    @objc func handleNormalOverflowTapped(_ sender: Bar2OverflowChevronButton) {
        guard activePencil == nil, !isAnyToolbarScrolling, !isReadOnlyMode else { return }
        interactionFeedback(sender, pencil: sender.wasPressedByPencil)
        if penPanel is Bar2OverflowPopoverViewController && penSource === sender {
            closePenPanel(animated: true)
            return
        }
        dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
        let hiddenTools = AppSettingsStore.shared.removedNormalTools
        guard !hiddenTools.isEmpty else { return }
        let vc = Bar2OverflowPopoverViewController(mode: .normalTools(
            items: hiddenTools,
            active: currentActiveNormalToolInBar2(),
            onSelect: { [weak self] picked, wasPencil in
                self?.activateNormalBar2Tool(picked, animatedSelection: !wasPencil)
            }))
        vc.onFeedback = { [weak self] view, pencil in
            self?.interactionFeedback(view, pencil: pencil)
        }
        showPenPanel(vc, from: sender, forSelection: false, forBar2Anchor: true)
    }

    @objc func handleAccessoryOverflowTapped(_ sender: Bar2OverflowChevronButton) {
        guard activePencil == nil, !isAnyToolbarScrolling, !isReadOnlyMode else { return }
        interactionFeedback(sender, pencil: sender.wasPressedByPencil)
        if penPanel is Bar2OverflowPopoverViewController && penSource === sender {
            closePenPanel(animated: true)
            return
        }
        dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
        let hiddenAccs = AppSettingsStore.shared.removedAccessoryTools
        guard !hiddenAccs.isEmpty else { return }
        let vc = Bar2OverflowPopoverViewController(mode: .accessories(
            items: hiddenAccs,
            activeSet: currentActiveAccessoriesInBar2(),
            onSelect: { [weak self] picked, _ in
                self?.activateAccessoryBar2Tool(picked)
            }))
        vc.onFeedback = { [weak self] view, pencil in
            self?.interactionFeedback(view, pencil: pencil)
        }
        showPenPanel(vc, from: sender, forSelection: false, forBar2Anchor: true)
    }

    /// V109 (#11): Opens the large centered square `"Einstellungen"` modal window
    /// (blocks all background canvas & toolbar touches until dismissed via `×` or backdrop).
    func presentSettingsModalOverlay() {
        if settingsModalOverlay != nil { return }
        dismissAllOpenPopovers(animated: false, restorePreparedTool: false)
        let overlay = SettingsModalOverlayView(frame: bounds)
        overlay.onDismiss = { [weak self] in
            self?.dismissSettingsModalOverlay()
        }
        overlay.onInteraction = { [weak self] view, pencil in
            self?.interactionFeedback(view, pencil: pencil)
        }
        addSubview(overlay)
        bringSubviewToFront(hoverOverlay)
        settingsModalOverlay = overlay
        overlay.presentAnimated()
        updateFingerScrollViewTouchPolicy()
    }

    func dismissSettingsModalOverlay() {
        guard let overlay = settingsModalOverlay else { return }
        overlay.dismissAnimated { [weak self] in
            guard let self else { return }
            if self.settingsModalOverlay === overlay {
                self.settingsModalOverlay = nil
            }
            self.updateFingerScrollViewTouchPolicy()
        }
    }

    /// V175: Opens the centered square `"Ausgewählte Seiten exportieren"` modal window
    /// with Liquid Glass `×` and `✓` buttons.
    func presentExportModalOverlay() {
        if exportModalOverlay != nil { return }
        dismissAllOpenPopovers(animated: false, restorePreparedTool: false)
        let overlay = ExportPagesModalOverlayView(frame: bounds)
        overlay.onDismiss = { [weak self] in
            self?.dismissExportModalOverlay()
        }
        overlay.onConfirm = { [weak self] in
            self?.dismissExportModalOverlay()
        }
        overlay.onInteraction = { [weak self] view, pencil in
            self?.interactionFeedback(view, pencil: pencil)
        }
        addSubview(overlay)
        bringSubviewToFront(hoverOverlay)
        exportModalOverlay = overlay
        overlay.presentAnimated()
        updateFingerScrollViewTouchPolicy()
    }

    func dismissExportModalOverlay() {
        guard let overlay = exportModalOverlay else { return }
        overlay.dismissAnimated { [weak self] in
            guard let self else { return }
            if self.exportModalOverlay === overlay {
                self.exportModalOverlay = nil
            }
            self.updateFingerScrollViewTouchPolicy()
        }
    }

    /// V108 (#11): Atomically & undoably rotates the active page (template orientation/dimensions,
    /// imported template bitmap, AND every stroke, shape, image, sticky note, text box, and table).
    func rotateActivePage(by direction: PageRotationDirection) {
        guard pages.indices.contains(activePageIndex) else { return }
        cancelActiveScrollAnimationsForDocumentMutation()
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
        }
        if !selectedIDs.isEmpty { clearSelection() }

        let oldTemplate = pages[activePageIndex].template
        let oldStrokes = pages[activePageIndex].strokes
        let oldAspect = max(0.05, oldTemplate.aspectRatio)

        var newTemplate = oldTemplate
        let quarterTurns: Int
        let angleRadians: CGFloat
        switch direction {
        case .clockwise90:
            quarterTurns = 1
            angleRadians = .pi / 2
            newTemplate.orientation = (oldTemplate.orientation == .portrait) ? .landscape : .portrait
            newTemplate.widthMillimeters = oldTemplate.heightMillimeters
            newTemplate.heightMillimeters = oldTemplate.widthMillimeters
        case .counterClockwise90:
            quarterTurns = 3
            angleRadians = -.pi / 2
            newTemplate.orientation = (oldTemplate.orientation == .portrait) ? .landscape : .portrait
            newTemplate.widthMillimeters = oldTemplate.heightMillimeters
            newTemplate.heightMillimeters = oldTemplate.widthMillimeters
        case .rotate180:
            quarterTurns = 2
            angleRadians = .pi
        }

        // Rotate custom imported page background image if present.
        if newTemplate.pattern == .importedImage,
           let srcID = oldTemplate.importedImageID,
           let srcImg = PageTemplateImageCache.shared.image(for: srcID) {
            let rotatedImg = ImageCropOverlayView.rotatedImage(srcImg, quarterTurns: quarterTurns)
            let newImgID = UUID()
            PageTemplateImageCache.shared.store(rotatedImg, for: newImgID, persistToDisk: false)
            newTemplate.importedImageID = newImgID
        }

        let newAspect = max(0.05, newTemplate.aspectRatio)
        let radiusWidthScale: CGFloat = (quarterTurns % 2 == 1) ? (1.0 / oldAspect) : 1.0

        func mapPoint(_ p: CGPoint) -> CGPoint {
            switch direction {
            case .clockwise90: return CGPoint(x: 1.0 - p.y, y: p.x)
            case .counterClockwise90: return CGPoint(x: p.y, y: 1.0 - p.x)
            case .rotate180: return CGPoint(x: 1.0 - p.x, y: 1.0 - p.y)
            }
        }

        // Set InkGeometry.pageAspect/pageWidthMM BEFORE rebuilding shape sample paths so
        // `.setShape(...)` generates curves, ellipses, and rectangles in the new rotated
        // coordinate frame!
        InkGeometry.setPage(newTemplate)

        let rotatedStrokes: [InkStroke] = oldStrokes.map { stroke in
            var copy = stroke
            if let td = stroke.tableData {
                let newCols: [CGFloat]
                let newRows: [CGFloat]
                switch direction {
                case .clockwise90:
                    newCols = td.rowPositions.reversed().map { 1.0 - $0 }
                    newRows = td.columnPositions
                case .counterClockwise90:
                    newCols = td.rowPositions
                    newRows = td.columnPositions.reversed().map { 1.0 - $0 }
                case .rotate180:
                    newCols = td.columnPositions.reversed().map { 1.0 - $0 }
                    newRows = td.rowPositions.reversed().map { 1.0 - $0 }
                }
                copy.tableData = TableData(
                    columnPositions: newCols,
                    rowPositions: newRows,
                    removedDividers: td.rotatedDividers(by: direction))
                return copy
            }

            if var shape = stroke.shape {
                if stroke.isNote {
                    let r = StickyNoteGeometry.rect(stroke)
                    let p0 = mapPoint(CGPoint(x: r.minX, y: r.minY))
                    let p1 = mapPoint(CGPoint(x: r.maxX, y: r.maxY))
                    let newMin = CGPoint(x: min(p0.x, p1.x), y: min(p0.y, p1.y))
                    let newMax = CGPoint(x: max(p0.x, p1.x), y: max(p0.y, p1.y))
                    shape.start = newMin
                    shape.end = newMax
                    shape.corners = []
                    copy.setShape(shape)
                    if var openShape = copy.noteOpenShape {
                        let o0 = mapPoint(openShape.start)
                        let o1 = mapPoint(openShape.end)
                        openShape.start = CGPoint(x: min(o0.x, o1.x), y: min(o0.y, o1.y))
                        openShape.end = CGPoint(x: max(o0.x, o1.x), y: max(o0.y, o1.y))
                        openShape.corners = []
                        copy.noteOpenShape = openShape
                    }
                    return copy
                }

                switch shape.kind {
                case .line:
                    shape.start = mapPoint(shape.start)
                    shape.end = mapPoint(shape.end)
                case .curve:
                    shape.start = mapPoint(shape.start)
                    shape.middle = mapPoint(shape.middle)
                    shape.end = mapPoint(shape.end)
                case .rectangle:
                    let oldCorners = shape.normalizedCorners()
                    let newCorners = oldCorners.map(mapPoint)
                    shape.corners = newCorners
                    let handle = (0..<4).contains(shape.draggedCorner) ? shape.draggedCorner : 2
                    shape.start = newCorners[(handle + 2) % 4]
                    shape.end = newCorners[handle]
                case .circle:
                    let oldRadius = hypot(shape.end.x - shape.start.x,
                                          (shape.end.y - shape.start.y) * oldAspect)
                    let newRadius = max(0.002, oldRadius * radiusWidthScale)
                    shape.start = mapPoint(shape.start)
                    shape.end = CGPoint(x: shape.start.x + newRadius, y: shape.start.y)
                    shape.rotation += angleRadians
                case .ellipse:
                    // Compute old semi-axes in old page-width units before mapping center.
                    let oldRx = max(0.002, abs(shape.end.x - shape.start.x))
                    let oldRy = max(0.002, abs(shape.end.y - shape.start.y) * oldAspect)
                    let newRx = max(0.002, oldRx * radiusWidthScale)
                    let newRy = max(0.002, oldRy * radiusWidthScale)
                    shape.start = mapPoint(shape.start)
                    shape.end = CGPoint(x: shape.start.x + newRx, y: shape.start.y + newRy / newAspect)
                    shape.rotation += angleRadians
                case .polyline, .dynamicCurve, .dynamicElbow:
                    shape.vertices = shape.vertices.map(mapPoint)
                    if let first = shape.vertices.first, let last = shape.vertices.last {
                        shape.start = first
                        shape.end = last
                    }
                }
                copy.setShape(shape)
                return copy
            }

            // Freehand strokes (Pen, Highlighter, Crayon, Tape, Eraser fragments, Sticky Note ink)
            copy.samples = stroke.samples.map { s in
                var ns = s
                let mp = mapPoint(CGPoint(x: s.x, y: s.y))
                ns.x = Double(mp.x)
                ns.y = Double(mp.y)
                ns.azimuth += Double(angleRadians)
                ns.roll += Double(angleRadians)
                return ns
            }
            return copy
        }

        // Push single atomic undoable HistoryEntry (undoing restores BOTH old strokes & old template!)
        undoStack.append(HistoryEntry(pageIndex: activePageIndex,
                                      pageID: pages[activePageIndex].id,
                                      before: oldStrokes,
                                      after: rotatedStrokes,
                                      beforeTemplate: oldTemplate,
                                      afterTemplate: newTemplate))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()

        pages[activePageIndex].template = newTemplate
        pages[activePageIndex].strokes = rotatedStrokes
        pageRevisions[activePageIndex] &+= 1
        documentTemplateVersion &+= 1
        pageRenderCache.invalidate(pageIndex: activePageIndex)
        zoomBakedPageCache.removeValue(forKey: activePageIndex)

        activePaperTemplateView.template = newTemplate
        let newActiveSize = displaySize(for: newTemplate)
        if newActiveSize.width > 1 {
            pageSize = newActiveSize
        }
        activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)
        syncFingerScrollViewGeometry()

        pencilKitModelRevision &+= 1
        rebuildStrokeIndex()
        inkLayerCount = page.strokes.count
        pencilKitProjection.setCommitted(
            displayedPencilKitStrokes(),
            revision: pencilKitModelRevision,
            force: true,
            dirtyRects: nil,
            preserveUnaffectedTiles: false,
            allowsHighResolutionRefresh: true,
            keepExistingTilesUntilBaked: false)
        pencilKitProjectionRevision = pencilKitModelRevision
        if isMetalEngineActive {
            metalPageScene.setCommittedStrokes(page.strokes, aspect: newTemplate.aspectRatio)
            renderMetalCanvases(syncWithTransaction: true)
        }
        updatePencilKitSurfaceGeometry()
        updateVisiblePassivePages(forceRefresh: true)
        updateHistoryButtons()
        if isZoomViewActive {
            syncZoomOverviewOverlay()
            syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
        }
        refreshPagesSidebar()
        // V109 (#9) / V110 (#10): Show crisp `"✓  Gedreht"` toast with white checkmark matching `"✓  Kopiert"`.
        showNotice("✓  Gedreht")
    }

    // MARK: - Multi-Page Sidebar Actions & Export / Share (V174 / V175)

    func copyPages(at indices: [Int]) {
        let valid = indices.filter { pages.indices.contains($0) }.sorted()
        guard !valid.isEmpty else { return }
        copiedPages = valid.map { clonedPageCopy(from: pages[$0]) }
        UIPasteboard.general.setItems([[Self.copiedPagePasteboardType: Data([1])]], options: [:])
        copiedPagePasteboardGen = UIPasteboard.general.changeCount
        showNotice(valid.count == 1 ? "✓  Kopiert" : "✓  \(valid.count) Seiten kopiert")
    }

    func rotatePages(at indices: [Int], by direction: PageRotationDirection) {
        let valid = indices.filter { pages.indices.contains($0) }.sorted()
        guard !valid.isEmpty else { return }
        let originalActive = activePageIndex
        for idx in valid {
            if idx != activePageIndex {
                switchActivePage(to: idx, scrollToVisible: false)
            }
            rotateActivePage(by: direction)
        }
        if pages.indices.contains(originalActive), originalActive != activePageIndex {
            switchActivePage(to: originalActive, scrollToVisible: false)
        }
    }

    func confirmAndDeletePages(indices: [Int], from sourceView: UIView? = nil) {
        let valid = indices.filter { pages.indices.contains($0) }.sorted()
        guard !valid.isEmpty, pages.count - valid.count >= 1,
              let host = nearestViewController() ?? window?.rootViewController else { return }
        if valid.count == 1 {
            confirmAndDeletePage(at: valid[0], from: sourceView)
            pagesSidebar.clearSelectionAndExitMultiSelect(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closeArrowheadBar(animated: false)
        let alert = UIAlertController(
            title: "\(valid.count) Seiten in den Papierkorb?",
            message: "Du kannst diese Aktion jederzeit rückgängig machen.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "In den Papierkorb", style: .destructive) { [weak self] _ in
            guard let self else { return }
            self.deletePages(at: valid)
            self.pagesSidebar.clearSelectionAndExitMultiSelect(animated: true)
        })
        host.present(alert, animated: true)
    }

    func deletePages(at indices: [Int]) {
        let valid = Array(Set(indices.filter { pages.indices.contains($0) })).sorted()
        guard !valid.isEmpty, pages.count - valid.count >= 1 else { return }
        if valid.count == 1 {
            deletePage(at: valid[0])
            return
        }
        cancelActiveScrollAnimationsForDocumentMutation()
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
        }
        if !selectedIDs.isEmpty { clearSelection() }

        let snap = captureCanvasTransitionSnapshot()
        let preDeleteVisible = mostVisiblePageIndex()
        let preDeleteVisibleID = pages.indices.contains(preDeleteVisible) ? pages[preDeleteVisible].id : nil
        let preDeleteAnchorLocalY = (basePageWidth > 0 && canvasRect.width > 0 && pages.indices.contains(preDeleteVisible))
            ? documentLayout.localRect(forPage: preDeleteVisible).minY : 0
        let oldOffset = fingerScrollView.contentOffset
        let preDeleteZoomPageID = (isZoomViewActive && pages.indices.contains(zoomPrimaryPageIndex()))
            ? pages[zoomPrimaryPageIndex()].id : nil
        let deletedRecords: [(index: Int, page: NotebookPage, revision: UInt64)] = valid.map { idx in
            (index: idx, page: pages[idx], revision: pageRevisions[idx])
        }
        for idx in valid.sorted(by: >) {
            pages.remove(at: idx)
            pageRevisions.remove(at: idx)
            for i in undoStack.indices where undoStack[i].pageIndex > idx {
                undoStack[i].pageIndex -= 1
            }
        }
        redoStack.removeAll()
        undoStack.append(HistoryEntry(
            pageIndex: valid[0],
            before: [],
            after: [],
            deletedPages: deletedRecords,
            previousActivePageIndex: preDeleteVisible))
        if undoStack.count > 30 { undoStack.removeFirst() }

        pageRenderCache.invalidateAll()
        zoomBakedPageCache.removeAll()
        pagesSidebar.invalidateAllThumbnails()
        for (_, slot) in passivePageSlots {
            slot.prepareForReuse()
            slot.isHidden = true
            recycledPassiveSlots.append(slot)
        }
        passivePageSlots.removeAll()

        let survivedIdx = preDeleteVisibleID.flatMap { id in pages.firstIndex(where: { $0.id == id }) }
        let removedBeforeActive = valid.filter { $0 < preDeleteVisible }.count
        let nextActive = survivedIdx ?? min(pages.count - 1, max(0, preDeleteVisible - removedBeforeActive))
        activePageIndex = nextActive
        lastDocumentPageCount = pages.count
        documentTemplateVersion &+= 1

        let newTemplate = pages[activePageIndex].template
        InkGeometry.setPage(newTemplate)
        activePaperTemplateView.template = newTemplate
        let newActiveSize = displaySize(for: newTemplate)
        if newActiveSize.width > 1 { pageSize = newActiveSize }
        activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)
        if basePageWidth > 0 && canvasRect.width > 0 {
            let layout = documentLayout
            let docSize = layout.contentSize
            let z = min(max(effectiveMinimumZoom, zoom), effectiveMaximumZoom)
            let desiredOffset: CGPoint
            if let survivedIdx {
                let shiftY = (layout.localRect(forPage: survivedIdx).minY - preDeleteAnchorLocalY) * z
                desiredOffset = CGPoint(x: oldOffset.x, y: oldOffset.y + shiftY)
            } else {
                desiredOffset = oldOffset
            }
            let insets = restingFingerScrollViewInsets(for: z, verticalOffset: desiredOffset.y)
            let clampedOffset = clampedFingerOffset(desiredOffset, for: insets, zoomScale: z)
            pan = CGPoint(
                x: docSize.width * z * 0.5 - (canvasRect.width * 0.5 + clampedOffset.x),
                y: docSize.height * z * 0.5 - (canvasRect.height * 0.5 + clampedOffset.y))
            gesturePan = pan
        } else {
            recomputePanForActivePage()
        }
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
            metalPageScene.pageTemplate = newTemplate
            metalPageScene.setCommittedStrokes(page.strokes, aspect: newTemplate.aspectRatio)
            renderMetalCanvases(syncWithTransaction: true)
        }
        updatePencilKitSurfaceGeometry()
        updateVisiblePassivePages(forceRefresh: true)
        updateHistoryButtons()
        updateHoverCursor()
        if isZoomViewActive {
            if let zId = preDeleteZoomPageID, pages.contains(where: { $0.id == zId }) {
                // Keep zoom rect on its surviving page.
            } else {
                moveZoomRectToPage(at: activePageIndex)
            }
            syncZoomOverviewOverlay()
            syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
        }
        refreshPagesSidebar(scrollToActive: false)
        if survivedIdx == nil {
            animatePageCountTransition(snapshot: snap, removing: true)
        } else {
            snap?.removeFromSuperview()
        }
    }

    func renderExportPageImage(at index: Int, scaleFactor: CGFloat = 2.0) -> UIImage? {
        guard pages.indices.contains(index) else { return nil }
        let p = pages[index]
        let baseSize = displaySize(for: p.template)
        let pixelSize = CGSize(
            width: max(64, round(baseSize.width * scaleFactor)),
            height: max(64, round(baseSize.height * scaleFactor))
        )
        return PassivePageRenderer.render(
            strokes: p.strokes,
            template: p.template,
            pixelSize: pixelSize,
            includeTemplate: true
        )
    }

    /// V105 (#24): Smoothly hides or restores Bar 1, Bar 2, and Bar 3 off-screen.
    /// While hidden, only the small round gray down-arrow button stays visible top-left
    /// (Home button position). Stays hidden across tool / Squeeze Bar switches until
    /// tapped, except in Read-Only mode where tapping the canvas toggles it!
    @objc func revealTopBarsTapped() {
        setTopBarsHidden(false, animated: true)
    }

    func setTopBarsHidden(_ hidden: Bool, animated: Bool) {
        guard isTopBarsHidden != hidden else { return }
        if hidden {
            dismissAllOpenPopovers(animated: animated, restorePreparedTool: false)
        }
        // V107 (#2): Capture exact document screen origin before `canvasRect` expands to y = 0
        // so hiding/showing Top Bars keeps the paper 100% locked in place (0 pt jump!).
        if pageSize.width > 0, canvasRect.width > 0 {
            lastDocumentScreenOriginBeforeLayout =
                fingerScrollView.convert(fingerScrollContent.frame, to: self).origin
            pendingViewportShiftKind = .topBars
        }
        var closedDockedSidebar = false
        if hidden && isSidebarOpen {
            if sidebarPresentedAsWindow || sidebarPresentedAsSheet {
                setSidebarOpen(false, animated: animated)
            } else {
                isSidebarOpen = false
                closedDockedSidebar = true
                updateBar2NavIcons()
                bar2Left[0].suppressHoverHalo = false
                bar2Left[0].accessibilityTraits = .button
                if ownedGlideLink != nil {
                    stopOwnedGlide()
                    metalCompositingNavigation = false
                    if metalCanvasView.transform != .identity { setMetalCanvasTransform(.identity) }
                    if !fingerScrollView.clipsToBounds { fingerScrollView.clipsToBounds = true }
                    layoutMetalCanvasHost()
                    adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
                }
                sidebarAnimToken &+= 1
                // Use `.sidebar` shift kind so syncFingerScrollViewGeometry smoothly glides
                // horizontally from sidebar-offset center to full-screen center while top bars hide.
                pendingViewportShiftKind = .sidebar
            }
        }
        let closingSidebarToken = sidebarAnimToken
        isTopBarsHidden = hidden
        revealTopBarButton.isHidden = false
        bringSubviewToFront(revealTopBarButton)
        bringSubviewToFront(hoverOverlay)

        // V107 (#2): Animate `historyBar` fade + subtle lift smoothly instead of snapping isHidden!
        // Timer bar remains visible and unaffected.
        let showHistoryAfter = !hidden && !isReadOnlyMode && !compactStickyActive
        if !compactStickyActive {
            if showHistoryAfter {
                historyBar.isHidden = false
                if animated && historyBar.alpha < 0.05 {
                    historyBar.transform = CGAffineTransform(translationX: 0, y: -16)
                }
            }
            historyBar.isUserInteractionEnabled = showHistoryAfter
        }

        let apply = {
            self.revealTopBarButton.alpha = hidden ? 1 : 0
            if closedDockedSidebar {
                self.sidebarSelectedTile.alpha = 0
                self.sidebarSelectedTile.transform = .identity
            }
            if !self.compactStickyActive {
                self.historyBar.alpha = showHistoryAfter ? 1 : 0
                self.historyBar.transform = showHistoryAfter
                    ? .identity
                    : CGAffineTransform(translationX: 0, y: -16)
            }
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
        if animated {
            animatingTopBarsHidden = true
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.90, initialSpringVelocity: 0.14,
                           options: [.beginFromCurrentState, .allowUserInteraction],
                           animations: apply) { _ in
                self.animatingTopBarsHidden = false
                if !self.isTopBarsHidden {
                    self.revealTopBarButton.isHidden = true
                }
                if closedDockedSidebar && !self.isSidebarOpen && self.sidebarAnimToken == closingSidebarToken {
                    self.pagesSidebar.isHidden = true
                    if self.ownedGlideLink == nil {
                        self.fingerScrollView.clipsToBounds = true
                        self.layoutMetalCanvasHost()
                        self.adoptFingerScrollViewState(self.fingerScrollView,
                                                        allowsHighResolutionRefresh: true)
                    }
                }
                if !self.compactStickyActive && (self.isTopBarsHidden || self.isReadOnlyMode) {
                    self.historyBar.isHidden = true
                    self.historyBar.transform = .identity
                }
            }
        } else {
            apply()
            if closedDockedSidebar && !isSidebarOpen {
                pagesSidebar.isHidden = true
                fingerScrollView.clipsToBounds = true
            }
            if !hidden { revealTopBarButton.isHidden = true }
            if !compactStickyActive && !showHistoryAfter {
                historyBar.isHidden = true
                historyBar.transform = .identity
            }
        }
        updateHoverCursor()
    }

    func centerBar2ToolViews() -> [UIView] {
        var views: [UIView] = [lassoButton, lassoDivider, penButton, eraserButton,
                               lassoHoverFrame, penHoverFrame, eraserHoverFrame,
                               rightToolsDivider, normalOverflowButton, accessoryOverflowButton]
        views.append(contentsOf: preparedButtons.map { $0.1 })
        views.append(contentsOf: preparedHoverFrames)
        // V103 (#6): In Read-Only mode, ALSO hide the Bar 2 Timer button (and its tile)
        // while leaving any already-running Timer Bar active on screen!
        for (idx, (kind, button)) in bar2UtilityButtons.enumerated() {
            views.append(button)
            if kind == .zoomView { views.append(zoomViewSelectedTile) }
            if kind == .ruler { views.append(rulerSelectedTile) }
            if kind == .timer { views.append(timerSelectedTile) }
            if bar2UtilityHoverFrames.indices.contains(idx) {
                views.append(bar2UtilityHoverFrames[idx])
            }
        }
        return views
    }

    func expandedReadOnlyButtonFrame() -> CGRect {
        let x: CGFloat = 13 + 3 * 43
        return CGRect(x: x, y: 3, width: 110, height: 40)
    }

    func toggleReadOnlyMode() {
        let entering = !isReadOnlyMode
        isReadOnlyMode = entering
        updateBar2NavIcons()

        let readOnlyBtn = bar2Left[3]
        let centerTools = centerBar2ToolViews()
        let selectedCenterButton: UIView = preparedTool.flatMap { kind in
            preparedButtons.first(where: { $0.0 == kind })?.1
        } ?? (tool == .lasso ? lassoButton : tool == .eraser ? eraserButton : penButton)

        if entering {
            // Commit any live editing, clear selections, dismiss popovers & squeeze ring.
            if editingTextStrokeID != nil {
                commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
            }
            if !selectedIDs.isEmpty { clearSelection() }
            if isRulerVisible { setRulerVisible(false, animated: true) }
            if isZoomViewActive { setZoomViewActive(false, animated: true) }
            dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
            closePopover(animated: true)
            closePreparedPanel(restoreTool: false)
            createObjectOverlay?.removeFromSuperview()
            createObjectOverlay = nil
            hideSqueezeRing()
            pasteMenuInteraction.dismissMenu()
            pasteMenuVisible = false
            activePencil = nil
            activeFormsTouch = nil
            activeStickyNoteDrawTouch = nil
            formsPreviewStroke = nil
            lassoTouch = nil
            laserTouch = nil
            transformTouch = nil

            // Allow Apple Pencil to pan/scroll AND tap the paper identically to a finger in Read-Only mode!
            fingerScrollView.allowsPencilScrolling = true
            let bothTouchTypes = [
                NSNumber(value: UITouch.TouchType.direct.rawValue),
                NSNumber(value: UITouch.TouchType.pencil.rawValue)
            ]
            fingerScrollView.panGestureRecognizer.allowedTouchTypes = bothTouchTypes
            fingerTapRecognizer?.allowedTouchTypes = bothTouchTypes
            updateFingerScrollViewTouchPolicy()
            updateHoverCursor()

            for v in centerTools { v.isUserInteractionEnabled = false }
            floatingBar.isUserInteractionEnabled = false
            historyBar.isUserInteractionEnabled = false
            compactStickyBar3.isUserInteractionEnabled = false

            // Clear any active touch-release scale transform on `readOnlyBtn` before
            // mutating its frame so UIKit never shifts/flings it horizontally.
            let compactBtnFrame = CGRect(x: 13 + 3 * 43, y: 4, width: 42, height: 38)
            readOnlyBtn.layer.removeAllAnimations()
            readOnlyBtn.transform = .identity
            readOnlyBtn.frame = compactBtnFrame

            let oldTile = selectedTile.layer.presentation()?.frame ?? selectedTile.frame
            selectedTile.layer.removeAllAnimations()
            selectedTile.transform = .identity
            selectedTileEpoch &+= 1
            let epoch = selectedTileEpoch
            animatingReadOnlyMode = true
            selectedTile.frame = oldTile
            selectedTile.isHidden = false

            let targetPill = expandedReadOnlyButtonFrame()
            readOnlyBtn.suppressHoverHalo = true
            readOnlyBtn.leadingGlyphInset = 7
            readOnlyLabel.frame = CGRect(x: 38, y: 0, width: targetPill.width - 46, height: targetPill.height)

            // V107 (#2): Keep `historyBar` visible during Read-Only fade-out (hide on completion).
            let shouldAnimateHistoryOut = !compactStickyActive && !isTopBarsHidden
            if shouldAnimateHistoryOut {
                historyBar.isHidden = false
            }

            // Calm, direct ease-in-out glide (zero spring overshoot to the left!).
            UIView.animate(withDuration: 0.28, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
                self.selectedTile.frame = targetPill
                readOnlyBtn.frame = targetPill
                readOnlyBtn.layoutIfNeeded()
                self.readOnlyLabel.alpha = 1
                for v in centerTools { v.alpha = 0 }
                self.floatingBar.alpha = 0
                if shouldAnimateHistoryOut {
                    self.historyBar.alpha = 0
                    self.historyBar.transform = CGAffineTransform(translationX: 0, y: -10)
                }
                if self.compactStickyActive { self.compactStickyBar3.alpha = 0 }
                self.setNeedsLayout()
                self.layoutIfNeeded()
            } completion: { _ in
                guard self.selectedTileEpoch == epoch else { return }
                self.animatingReadOnlyMode = false
                if shouldAnimateHistoryOut && (self.isReadOnlyMode || self.isTopBarsHidden) {
                    self.historyBar.isHidden = true
                    self.historyBar.transform = .identity
                }
                self.setNeedsLayout()
            }
        } else {
            // Restore normal finger-only scroll (unless Zoom View Mode is active) & Pencil interaction.
            let allowPencil = isZoomViewActive
            fingerScrollView.allowsPencilScrolling = allowPencil
            let touchTypes = allowPencil
                ? [NSNumber(value: UITouch.TouchType.direct.rawValue),
                   NSNumber(value: UITouch.TouchType.pencil.rawValue)]
                : [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            fingerScrollView.panGestureRecognizer.allowedTouchTypes = touchTypes
            ownedPan?.allowedTouchTypes = touchTypes
            fingerTapRecognizer?.allowedTouchTypes = touchTypes
            updateFingerScrollViewTouchPolicy()

            let pillFrame = expandedReadOnlyButtonFrame()
            readOnlyBtn.layer.removeAllAnimations()
            readOnlyBtn.transform = .identity
            readOnlyBtn.frame = pillFrame

            let oldTile = selectedTile.layer.presentation()?.frame ?? selectedTile.frame
            selectedTile.layer.removeAllAnimations()
            selectedTile.transform = .identity
            selectedTileEpoch &+= 1
            let epoch = selectedTileEpoch
            animatingReadOnlyMode = true
            selectedTile.frame = oldTile

            let compactBtnFrame = CGRect(x: 13 + 3 * 43, y: 4, width: 42, height: 38)
            let targetToolTile = selectedCenterButton.frame.insetBy(dx: 1, dy: 1)
            readOnlyBtn.suppressHoverHalo = false
            readOnlyBtn.leadingGlyphInset = nil

            for v in centerTools {
                if v !== lassoHoverFrame && v !== penHoverFrame && v !== eraserHoverFrame &&
                   !preparedHoverFrames.contains(where: { $0 === v }) &&
                   !bar2UtilityHoverFrames.contains(where: { $0 === v }) {
                    v.isUserInteractionEnabled = true
                }
            }
            floatingBar.isUserInteractionEnabled = true
            let shouldAnimateHistoryIn = !compactStickyActive && !isTopBarsHidden
            if shouldAnimateHistoryIn {
                historyBar.isHidden = false
                historyBar.alpha = 0
                historyBar.transform = CGAffineTransform(translationX: 0, y: -10)
            }
            historyBar.isUserInteractionEnabled = shouldAnimateHistoryIn
            compactStickyBar3.isUserInteractionEnabled = true

            UIView.animate(withDuration: 0.28, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
                self.selectedTile.frame = targetToolTile
                readOnlyBtn.frame = compactBtnFrame
                readOnlyBtn.layoutIfNeeded()
                self.readOnlyLabel.alpha = 0
                for v in centerTools {
                    if v === self.lassoHoverFrame || v === self.penHoverFrame ||
                       v === self.eraserHoverFrame ||
                       self.preparedHoverFrames.contains(where: { $0 === v }) ||
                       self.bar2UtilityHoverFrames.contains(where: { $0 === v }) {
                        v.alpha = 0
                    } else if v === self.timerSelectedTile {
                        v.alpha = self.isTimerBarVisible ? 1 : 0
                    } else if v === self.rulerSelectedTile {
                        v.alpha = self.isRulerVisible ? 1 : 0
                    } else if v === self.zoomViewSelectedTile {
                        v.alpha = self.isZoomViewActive ? 1 : 0
                    } else {
                        v.alpha = 1
                    }
                }
                self.floatingBar.alpha = 1
                if shouldAnimateHistoryIn {
                    self.historyBar.alpha = 1
                    self.historyBar.transform = .identity
                }
                if self.compactStickyActive { self.compactStickyBar3.alpha = 1 }
                self.setNeedsLayout()
                self.layoutIfNeeded()
            } completion: { _ in
                guard self.selectedTileEpoch == epoch else { return }
                self.animatingReadOnlyMode = false
                self.updateHoverCursor()
                self.setNeedsLayout()
            }
        }
    }

    /// V158 (P6): hosts the "Mehr Vorlagen" overlay's classic settings
    func closePenPanel(animated: Bool = true) {
        guard let panel = penPanel else { return }
        if let list = panel as? SelectionListViewController {
            list.dismissFlyout(animated: false)
        }
        activeSelectionSubmenuView = nil
        (panel as? SelectionStrokeSettingsViewController)?.finishChanges()
        penPanel = nil
        penSource = nil
        penBar2Anchor = false
        penAnchorPointInSelf = nil
        penPreferredEdge = nil
        addPageOpenedFromSidebar = false
        updateBar2NavIcons()
        if panel is TableDividerActionPopoverViewController {
            clearActiveTableDimmedDividerIfNeeded()
        }
        if selectionOverlay.tappedDynamicPointIndex != nil {
            selectionOverlay.tappedDynamicPointIndex = nil
            selectionOverlay.setNeedsDisplay()
        }
        if activeTextPopoverControl != nil {
            activeTextPopoverControl = nil
            refreshTextDock()
        }
        if activeSelectionTextAction != nil {
            activeSelectionTextAction = nil
            if selectionBar.allowsTextActions,
               let fmt = (editingTextStrokeID != nil ? activeTextFormatting : selectedStrokes.first?.textData?.formatting) {
                selectionBar.updateTextActionVisuals(formatting: fmt, activeAction: nil)
            }
        }
        penBubble.isUserInteractionEnabled = false // Closing shell cannot steal the next tap.
        panel.onBubbleDismiss = nil
        panel.onBubbleSizeChange = nil
        penBubbleEpoch += 1
        let closingEpoch = penBubbleEpoch
        closingPenView = panel.view
        let finish = {
            panel.willMove(toParent: nil)
            panel.view.removeFromSuperview()
            panel.removeFromParent()
            // A newer show/close cycle owns the shell now; never hide it or
            // its scroll indicators when an older animation completes.
            guard self.penBubbleEpoch == closingEpoch else { return }
            self.closingPenView = nil
            self.penBubble.isHidden = true
            self.penBubble.alpha = 1
            self.penBubble.transform = .identity
            self.penBubble.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            self.penBubble.contentView.contentOffset = .zero
        }
        penBubble.layer.removeAllAnimations()
        if penBubble.isBottomSheet { hideSheetBackdropIfNoSheet(animated: animated) }
        if animated {
            if penBubble.isBottomSheet {
                let slideY = penBubble.frame.height + 24
                UIView.animate(withDuration: 0.24, delay: 0,
                               options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
                    self.penBubble.transform = CGAffineTransform(translationX: 0, y: slideY)
                } completion: { _ in finish() }
            } else {
                UIView.animate(withDuration: 0.17, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.penBubble.alpha = 0
                    self.penBubble.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
                } completion: { _ in finish() }
            }
        } else { finish() }
    }

    func showPenSettings(for family: PenFamily,
                                 section: PenSettingsViewController.Section, from source: UIView) {
        if penPanel != nil {
            let sameOpener = penSource === source
            closePenPanel(animated: sameOpener)
            if sameOpener { return }
        }
        let panel = PenSettingsViewController(family: family, section: section, store: penSettings)
        panel.hasTapes = page.strokes.contains { $0.tool == .tape }
        panel.hasCoveredTapes = page.strokes.contains { $0.tool == .tape && !$0.tapeRevealed }
        panel.hasRevealedTapes = page.strokes.contains { $0.tool == .tape && $0.tapeRevealed }
        panel.onChange = { [weak self] in self?.refreshPenUI() }
        panel.onInteraction = { [weak self] button, pencil in
            guard let self else { return }
            self.interactionFeedback(button, pencil: pencil)
        }
        panel.onChooseKind = { [weak self] button in
            self?.buttonFeedback(button, wasPencil: button.wasPressedByPencil)
        }
        panel.onRemoveTapes = { [weak self, weak panel] in
            guard let self else { return }
            let before = self.page.strokes
            self.page.strokes.removeAll { $0.tool == .tape }
            self.commitSelectionMutation(before)
            PopoverChrome.dismiss(panel)
        }
        panel.onRevealAllTapes = { [weak self] in
            self?.setAllTapesRevealed(true)
        }
        panel.onHideAllTapes = { [weak self] in
            self?.setAllTapesRevealed(false)
        }
        showPenPanel(panel, from: source)
    }

    func setAllTapesRevealed(_ revealed: Bool) {
        let before = page.strokes
        let previousSuppress = suppressPencilKitModelSync
        if pencilKitProjection.superview != nil { suppressPencilKitModelSync = true }
        var changed = false
        for i in page.strokes.indices where page.strokes[i].tool == .tape {
            if page.strokes[i].tapeRevealed != revealed {
                page.strokes[i].tapeRevealed = revealed
                changed = true
            }
        }
        suppressPencilKitModelSync = previousSuppress
        guard changed else { return }
        rebuildStrokeIndex()
        if !syncPencilKitDiff(from: before, to: page.strokes) {
            let dirty = changedRegion(before: before, after: page.strokes)
            if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: before.count) {
                rebuildInkLayers()
            }
        }
    }

    func showPenPalette(for family: PenFamily, adding: Bool,
                                from source: UIView, forSelection: Bool = false) {
        if penPanel != nil {
            let sameOpener = penSource === source
            closePenPanel(animated: sameOpener)
            if sameOpener { return }
        }
        let panel = PenPaletteViewController(family: family, store: penSettings,
                                             addingFromDock: adding)
        panel.onChange = { [weak self] in self?.refreshPenUI() }
        panel.onInteraction = { [weak self] button, pencil in
            self?.interactionFeedback(button, pencil: pencil)
        }
        panel.onRemoveSelectedColor = { [weak self] index, completion in
            self?.penDock.animateRemoval(at: index, completion: completion) ?? completion()
        }
        if forSelection {
            panel.onSelectionColor = { [weak self] hex in
                guard let self else { return }
                // V100 (#10): Recoloring a table (or selection containing a table) must NEVER
                // overwrite any Pen tool's active palette color!
                if !self.selectedStrokes.contains(where: \.isTable) {
                    self.penSettings.edit(family) { options in
                        options.colors[options.activeColor] = hex
                    }
                }
                self.recolorSelection(hex)
                self.closePenPanel(animated: true)
            }
            let closed = selectedStrokes.contains { stroke in
                if stroke.isClosedFragment { return true }
                guard let shape = stroke.shape else { return false }
                return [.circle, .ellipse, .rectangle].contains(shape.kind) ||
                    (shape.kind == .polyline && shape.vertices.count > 2 &&
                     hypot(shape.vertices[0].x - shape.vertices.last!.x,
                           shape.vertices[0].y - shape.vertices.last!.y) < 0.02)
            }
            if closed {
                panel.selectionFill = Int(((selectedStrokes.first?.appearance.fillOpacity ?? 0) * 10).rounded())
                panel.onSelectionFill = { [weak self] step in self?.fillSelection(step) }
            }
        }
        showPenPanel(panel, from: source, forSelection: forSelection)
    }

    func fillSelection(_ step: Int) {
        let before = page.strokes
        for index in page.strokes.indices where selectedIDs.contains(page.strokes[index].id) {
            let stroke = page.strokes[index]
            if !stroke.isClosedFragment {
                guard let shape = stroke.shape,
                      [.circle, .ellipse, .rectangle, .polyline].contains(shape.kind) else { continue }
            }
            page.strokes[index].appearance.fillOpacity = Double(step) / 10
            // V99 (#11): If fill transparency is turned off (0%), automatically re-enable the outline.
            if step == 0 && page.strokes[index].appearance.hideOutline {
                page.strokes[index].appearance.hideOutline = false
            }
        }
        commitSelectionMutation(before)
    }

    func recolorSelection(_ hex: String) {
        guard !selectedIDs.isEmpty else { return }
        let before = page.strokes
        for index in page.strokes.indices where selectedIDs.contains(page.strokes[index].id) {
            if page.strokes[index].isNote { continue }
            page.strokes[index].appearance.color = hex
            if page.strokes[index].isText {
                page.strokes[index].textData?.formatting.colorHex = hex
                // V89: Clear inline color overrides so the entire text box adopts the color cleanly.
                page.strokes[index].textData?.clearInlineOverrides(color: true)
            }
        }
        commitSelectionMutation(before)
    }

    func dockingRegion(at point: CGPoint) -> DockEdge? {
        let top = dockCenter(.top)
        let sideHalfSpan = dockSize.width / 2 + 40
        let horizontalHalfSpan = dockSize.width / 2 + 70
        // All four dock zones have BOTH a proximity and a transverse limit.
        // A taller top zone makes deliberate upward docking easier.
        if point.y <= top.y + 105 && abs(point.x - top.x) <= horizontalHalfSpan { return .top }
        if point.x <= 72 && abs(point.y - bounds.midY) <= sideHalfSpan { return .left }
        if point.x >= bounds.maxX - 72 && abs(point.y - bounds.midY) <= sideHalfSpan { return .right }
        let bottom = dockCenter(.bottom)
        let bottomPad = max(8, safeAreaInsets.bottom - 10)
        if point.y >= bounds.maxY - bottomPad - 64 &&
           abs(point.x - bottom.x) <= horizontalHalfSpan { return .bottom }
        return nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        if CapacitiveTouchClassifier.isPalm(touch, allTouches: nil, activeStylusTouch: activeCapacitiveStylusTouch) {
            return false
        }
        let isCapacitiveStylus = touch.type == .direct &&
            CapacitiveTouchClassifier.isStylusOrPencil(touch, allTouches: nil, activeStylusTouch: activeCapacitiveStylusTouch)
        if gestureRecognizer === fingerTapRecognizer {
            let p = touch.location(in: self)
            if isCapacitiveStylus && !(isReadOnlyMode || isZoomViewActive) { return false }
            guard touch.type == .direct || (touch.type == .pencil && (isReadOnlyMode || isZoomViewActive)),
                  canvasRect.contains(p), !hasActiveModalWindow else { return false }
            if let v = touch.view, v !== self && !v.isDescendant(of: fingerScrollView) { return false }
            if (!barContainer.isHidden && barContainer.frame.contains(p)) ||
               (!floatingBar.isHidden && floatingBar.frame.contains(p)) ||
               (!historyBar.isHidden && historyBar.frame.contains(p)) ||
               (!selectionBar.isHidden && selectionBar.frame.contains(p)) ||
               (!timerBar.isHidden && timerBar.frame.contains(p)) ||
               (penPanel != nil && penBubble.frame.contains(p)) ||
               (openPopover != nil && popover.frame.contains(p)) ||
               (preparedPanelKind != nil && preparedPanel.frame.contains(p)) { return false }
            return true
        }
        if gestureRecognizer.view === fingerScrollView {
            // V107 (#2 & #4): Allow Apple Pencil touches in Read-Only mode (single tap toggles
            // Top Bars + Pencil pans/scrolls) AND in Zoom View Mode's upper overview (Pencil pans)!
            let allowPencil = (isReadOnlyMode || isZoomViewActive)
            if isCapacitiveStylus && !allowPencil { return false }
            let validType = touch.type == .direct || (touch.type == .pencil && allowPencil)
            guard validType, activePencil == nil, scrubOriginal == nil else {
                return false
            }
            let point = touch.location(in: self)
            if isZoomViewActive && zoomViewPanel.frame.contains(point) {
                return false
            }
            if editingTextStrokeID != nil && isPointInsideTextEditor(point) {
                return false
            }
            if (!isTopBarsHidden && barContainer.frame.contains(point)) ||
               (!floatingBar.isHidden && floatingBar.alpha > 0.01 && floatingBar.frame.contains(point)) ||
               (!historyBar.isHidden && historyBar.alpha > 0.01 && historyBar.frame.contains(point)) ||
               (!selectionBar.isHidden && selectionBar.frame.contains(point)) ||
               (!timerBar.isHidden && timerBar.frame.contains(point)) ||
               (isSidebarOpen && !sidebarPresentedAsSheet && pagesSidebar.frame.contains(point)) ||
               (penPanel != nil && penBubble.frame.contains(point)) ||
               (openPopover != nil && popover.frame.contains(point)) ||
               (preparedPanelKind != nil && preparedPanel.frame.contains(point)) {
                return false
            }
            return true
        }
        if let canvasPinch, gestureRecognizer === canvasPinch {
            let point = touch.location(in: self)
            return touch.type == .direct && !isCapacitiveStylus && canvasRect.contains(point) &&
                !floatingBar.frame.contains(point) &&
                !historyBar.frame.contains(point) &&
                !(penPanel != nil && penBubble.frame.contains(point))
        }
        guard gestureRecognizer.view === floatingBar else { return true }
        // V103 (#10): Allow `DockDragRecognizer` to receive touches starting on color swatches
        // AND scrollable side bars; `DockDragRecognizer` itself cleanly disambiguates scroll
        // along the bar axis vs perpendicular undock (and aborts during color long-press reorder).
        return !penDock.isReorderingColors
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        if (gestureRecognizer === ownedPan && other === ownedPinch) ||
           (gestureRecognizer === ownedPinch && other === ownedPan) { return true }
        if let dockHold = dockHoldRecognizer,
           (gestureRecognizer === dockHold || other === dockHold) {
            let partner = (gestureRecognizer === dockHold) ? other : gestureRecognizer
            if partner === penDock.colorsScroll.panGestureRecognizer ||
               partner === floatingBarScroll.panGestureRecognizer {
                return true
            }
        }
        return false
    }


    @objc func dragFloating(_ hold: DockDragRecognizer) {
        let point = hold.fingerLocation(in: self)
        switch hold.state {
        case .began:
            // V103 (#10): Cancel any concurrent Bar 3 color-strip or side-dock scroll once
            // perpendicular undock intent has won cleanly!
            if penDock.colorsScroll.panGestureRecognizer.state == .began ||
               penDock.colorsScroll.panGestureRecognizer.state == .changed {
                penDock.colorsScroll.panGestureRecognizer.isEnabled = false
                penDock.colorsScroll.panGestureRecognizer.isEnabled = true
            }
            if floatingBarScroll.panGestureRecognizer.state == .began ||
               floatingBarScroll.panGestureRecognizer.state == .changed {
                floatingBarScroll.panGestureRecognizer.isEnabled = false
                floatingBarScroll.panGestureRecognizer.isEnabled = true
            }
            dockHoldOrigin = hold.initialLocation(in: self)
            dockHoldCenter = floatingBar.layer.presentation()?.position ?? floatingBar.center
            dockGripOffset = CGPoint(x: dockHoldCenter.x - dockHoldOrigin.x,
                                      y: dockHoldCenter.y - dockHoldOrigin.y)
            lastPreviewDock = floatingDock
            dockPreviewSquare = false
            dockPreviewEdge = floatingDock
            dockFingerPoint = point
            dockFollowLink?.invalidate()
            dockFollowLink = nil
            dockPreviewWaitingForMotion = false
            draggingFloating = false
            floatingBar.layer.shadowOpacity = 0.31 // Armed, not moving yet.
        case .changed:
            let dx = point.x - dockHoldOrigin.x, dy = point.y - dockHoldOrigin.y
            let distance = hypot(dx, dy)
            let threshold: CGFloat = 32
            guard distance > threshold || draggingFloating else { return }
            if !draggingFloating {
                closePenPanel(animated: true)
                closePopover(animated: true)
                closePreparedPanel(restoreTool: false)
                draggingFloating = true
            }
            let region = dockingRegion(at: point)
            if let region { lastPreviewDock = region }
            let square = region == nil
            let previewEdge = region ?? lastPreviewDock
            // Resizing the dock on every moved sample restarts its children'
            // layout animations; only change the geometry at zone crossings.
            if square != dockPreviewSquare || previewEdge != dockPreviewEdge {
                // The square follows the Pencil directly. On its return to a
                // dock preview, rebase at the current input and discard the
                // old grip offset so the bar cannot drift toward a stale spot.
                let wasSquare = dockPreviewSquare
                if wasSquare && !square { dockGripOffset = .zero }
                dockPreviewWaitingForMotion = wasSquare && !square
                dockPreviewHoldPoint = point
                dockFollowLink?.invalidate()
                dockFollowLink = nil
                dockPreviewSquare = square
                dockPreviewEdge = previewEdge
                configureFloating(square: square, edge: previewEdge)
                if wasSquare && !square {
                    // Re-entry is an instantaneous size/orientation swap at
                    // the current Pencil point; only later finger motion may
                    // start the existing proportional glide.
                    setDockCenterImmediately(point)
                }
            }
            dockFingerPoint = point
            if square {
                // The square sits under the tip immediately, without a
                // trailing position animation.
                setDockCenterImmediately(point)
            } else {
                if dockPreviewWaitingForMotion {
                    // Capture the *transition* contact once. No timer moves the
                    // preview to the original grip until a NEW, deliberate drag.
                    setDockCenterImmediately(dockPreviewHoldPoint)
                    guard hypot(point.x - dockPreviewHoldPoint.x,
                                point.y - dockPreviewHoldPoint.y) > 18 else { break }
                    dockPreviewWaitingForMotion = false
                }
                if dockFollowLink == nil {
                    dockFollowTime = CACurrentMediaTime()
                    let link = CADisplayLink(target: self, selector: #selector(followDockFinger(_:)))
                    link.add(to: .main, forMode: .common)
                    dockFollowLink = link
                }
                // No synchronous movement: only the next display frame glides.
            }
        case .ended, .cancelled, .failed:
            floatingBar.layer.shadowOpacity = 0.20
            dockFollowLink?.invalidate()
            dockFollowLink = nil
            dockPreviewWaitingForMotion = false
            guard draggingFloating else { return }
            draggingFloating = false
            floatingDock = hold.state == .ended
                ? (dockingRegion(at: point) ?? lastPreviewDock) : lastPreviewDock
            let destination = dockCenter(floatingDock)
            UserDefaults.standard.set(floatingDock.rawValue, forKey: PreferenceKey.dock)
            floatingBar.layer.removeAllAnimations()
            dockSettleAnimation = true
            configureFloating(square: false, edge: floatingDock)
            UIView.animate(withDuration: 0.32, delay: 0,
                           usingSpringWithDamping: 0.83, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.floatingBar.center = destination
                if self.isTimerBarVisible { self.layoutTimerBar(animated: false) }
            } completion: { _ in
                self.dockSettleAnimation = false
                self.setNeedsLayout()
            }
        default: break
        }
    }

    @objc func followDockFinger(_ link: CADisplayLink) {
        guard draggingFloating, !dockPreviewSquare else { return }
        guard !dockPreviewWaitingForMotion else { return }
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0, now - dockFollowTime))
        dockFollowTime = now
        // One critically damped follower for BOTH the finger and grip offset:
        // the old code eased only the offset and jumped to each new touch sample.
        let step = 1 - exp(-dt / 0.10)
        let goal = CGPoint(x: dockFingerPoint.x + dockGripOffset.x,
                           y: dockFingerPoint.y + dockGripOffset.y)
        UIView.performWithoutAnimation {
            let current = floatingBar.center
            floatingBar.center = CGPoint(x: current.x + (goal.x - current.x) * step,
                                         y: current.y + (goal.y - current.y) * step)
        }
    }

    func layoutTopBarChromeAndTabs() -> CGFloat {
        // V105 (#8): Expanding the window from compact -> regular while ANY bottom sheet is open
        // cleanly dismisses both the bottom sheet AND the dimmed backdrop!
        let nowBottomSheet = usesBottomSheetPopovers
        if lastUsesBottomSheetPopovers && !nowBottomSheet {
            if penPanel != nil && penBubble.isBottomSheet { closePenPanel(animated: true) }
            if openPopover != nil && popover.isBottomSheet { closePopover(animated: true) }
            if preparedPanelKind != nil && preparedPanel.isBottomSheet { closePreparedPanel(restoreTool: true) }
            if arrowheadBarPopover != nil && !arrowheadSheetBubble.isHidden { closeArrowheadBar(animated: true) }
            if isSidebarOpen && sidebarPresentedAsSheet { setSidebarOpen(false, animated: true) }
            hideSheetBackdropIfNoSheet(animated: true)
        }
        lastUsesBottomSheetPopovers = nowBottomSheet
        let radius = barCornerRadius // Softer outward quarter-arcs, still tangent to the flat edge.
        let statusInset = resolvedStatusInset()
        let upperHeight = upperGreenBaseHeight + statusInset
        let toolbarHeight = upperHeight + secondBarHeight
        // V105 (#24): Slide Bar 1 + Bar 2 completely off-screen upward when top bars are hidden.
        let topBarY: CGFloat = isTopBarsHidden ? -(toolbarHeight + radius + 8) : 0
        barContainer.frame = CGRect(x: 0, y: topBarY, width: bounds.width,
                                    height: toolbarHeight + radius)
        barContainer.alpha = isTopBarsHidden ? 0 : 1
        barContainer.isUserInteractionEnabled = !isTopBarsHidden
        upperBar.frame = CGRect(x: 0, y: 0, width: bounds.width,
                                height: upperHeight + radius)
        lowerBar.frame = CGRect(x: 0, y: upperHeight,
                                width: bounds.width, height: secondBarHeight + radius)
        upperShape.frame = upperBar.bounds
        lowerShape.frame = lowerBar.bounds
        upperShape.path = outwardBarPath(width: bounds.width, height: upperHeight,
                                         radius: radius).cgPath
        lowerShape.path = outwardBarPath(width: bounds.width, height: secondBarHeight,
                                         radius: radius).cgPath
        // V97 (#13): Shift Home button cleanly to the right of Apple's top-left iPad window controls
        // whenever running in windowed / Stage Manager / iPadOS 26 window mode.
        let homeX: CGFloat = hasTopLeftWindowControls() ? 84 : 15
        let homeY: CGFloat = max(4, upperHeight - 36)
        homeButton.frame = CGRect(x: homeX, y: homeY, width: 32, height: 32)
        // V105 (#24): Place small round gray reveal button at exact Home top-left spot!
        revealTopBarButton.setRestingFrame(CGRect(x: homeX, y: homeY, width: 32, height: 32))
        let tabH: CGFloat = min(34, max(26, upperHeight - 4))
        let tabX = homeButton.frame.maxX + 6
        let tabsAvailW = max(0, bounds.width - tabX - 10)
        bar1TabsScrollView.frame = CGRect(x: tabX, y: upperHeight - tabH,
                                          width: tabsAvailW, height: tabH)
        bar1TabsScrollView.isHidden = tabsAvailW < 40
        layoutBar1Tabs(tabHeight: tabH)

        return statusInset
    }

    func layoutBar2Chrome() {
        // V103 (#4 & #7) + V177 (#9): Bar 2 layout — switches to the unified scrollable strip EARLIER
        // (before any 42×42 square tool background shrinks or crowds!), honors customized visible tools/accessories
        // + overflow chevrons, and in Read-Only mode collapses hidden center tools cleanly.
        let bar2Store = AppSettingsStore.shared
        let orderedNormalTools = bar2Store.visibleNormalTools + (activeTempNormalTool.map { [$0] } ?? [])
        let orderedAccessories = bar2Store.visibleAccessoryTools + activeTempAccessories
        let showNormalOverflow = !bar2Store.removedNormalTools.isEmpty
        let showAccessoryOverflow = !bar2Store.removedAccessoryTools.isEmpty
        let overflowSide: CGFloat = 34
        if !isReadOnlyMode {
            normalOverflowButton.isHidden = !showNormalOverflow
            accessoryOverflowButton.isHidden = !showAccessoryOverflow
        }
        bar2ScrollView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: secondBarHeight)
        let buttonSize: CGFloat = 42
        let barButtonY: CGFloat = 4 // Real visual breathing room above and below the gray tile.
        let leftNavRightEdge: CGFloat = isReadOnlyMode
            ? expandedReadOnlyButtonFrame().maxX
            : (13 + CGFloat(bar2Left.count) * 43)
        let rightNavWidth: CGFloat = 13 + CGFloat(bar2Right.count) * 43
        let visibleToolCount = 1 + orderedNormalTools.count + orderedAccessories.count
        let overflowNormalW: CGFloat = showNormalOverflow ? (overflowSide + 6) : 0
        let overflowAccW: CGFloat = showAccessoryOverflow ? (overflowSide + 6) : 0
        let gapsW: CGFloat = CGFloat(max(2, visibleToolCount)) * 4 + 14
        var minSquareToolsWidth: CGFloat = CGFloat(visibleToolCount) * 42 + 14
        minSquareToolsWidth += overflowNormalW + overflowAccW + gapsW
        let needsReadOnlyScroll = isReadOnlyMode && (bounds.width < leftNavRightEdge + 12 + rightNavWidth)
        let neededWideWidth: CGFloat = leftNavRightEdge + 14 + minSquareToolsWidth + 14 + rightNavWidth
        let needsCompactBar2 = isReadOnlyMode ? needsReadOnlyScroll : (bounds.width < neededWideWidth)
        let enteringCompactBar2 = needsCompactBar2 && !isBar2CompactScroll
        isBar2CompactScroll = needsCompactBar2

        if isReadOnlyMode {
            layoutBar2ReadOnlyChrome(leftNavRightEdge: leftNavRightEdge,
                                     needsReadOnlyScroll: needsReadOnlyScroll,
                                     buttonSize: buttonSize,
                                     barButtonY: barButtonY)
        } else if needsCompactBar2 {
            layoutBar2CompactChrome(orderedNormalTools: orderedNormalTools,
                                    orderedAccessories: orderedAccessories,
                                    showNormalOverflow: showNormalOverflow,
                                    showAccessoryOverflow: showAccessoryOverflow,
                                    overflowSide: overflowSide,
                                    buttonSize: buttonSize,
                                    barButtonY: barButtonY,
                                    enteringCompactBar2: enteringCompactBar2)
        } else {
            layoutBar2WideChrome(orderedNormalTools: orderedNormalTools,
                                 orderedAccessories: orderedAccessories,
                                 showNormalOverflow: showNormalOverflow,
                                 showAccessoryOverflow: showAccessoryOverflow,
                                 overflowSide: overflowSide,
                                 buttonSize: buttonSize,
                                 barButtonY: barButtonY)
        }
    }

    private func updateBar2RightSelectedTiles() {
        addPageSelectedTile.layer.cornerRadius = 13
        addPageSelectedTile.frame = bar2Right[0].frame.insetBy(dx: 1, dy: 1)
        addPageSelectedTile.alpha = (penPanel is AddPagePopoverViewController && !addPageOpenedFromSidebar) ? 1 : 0
        shareSelectedTile.layer.cornerRadius = 13
        shareSelectedTile.frame = bar2Right[1].frame.insetBy(dx: 1, dy: 1)
        shareSelectedTile.alpha = (penPanel is SharePopoverViewController) ? 1 : 0
        moreSelectedTile.layer.cornerRadius = 13
        moreSelectedTile.frame = bar2Right[2].frame.insetBy(dx: 1, dy: 1)
        moreSelectedTile.alpha = (penPanel is MorePopoverViewController) ? 1 : 0
    }

    private func layoutBar2ReadOnlyChrome(leftNavRightEdge: CGFloat,
                                          needsReadOnlyScroll: Bool,
                                          buttonSize: CGFloat,
                                          barButtonY: CGFloat) {
        let ySquare = (secondBarHeight - buttonSize) * 0.5
        for (index, button) in bar2Left.enumerated() {
            if index == 0 {
                button.frame = CGRect(x: 13, y: ySquare, width: buttonSize, height: buttonSize)
            } else if index == 3 {
                if !animatingReadOnlyMode {
                    let pill = expandedReadOnlyButtonFrame()
                    button.frame = pill
                    readOnlyLabel.frame = CGRect(x: 38, y: 0, width: pill.width - 46, height: pill.height)
                }
            } else {
                button.frame = CGRect(x: 13 + CGFloat(index) * 43, y: barButtonY,
                                      width: buttonSize, height: buttonSize - 4)
            }
        }
        sidebarSelectedTile.layer.cornerRadius = 13
        sidebarSelectedTile.frame = bar2Left[0].frame.insetBy(dx: 1, dy: 1)
        sidebarSelectedTile.alpha = isSidebarOpen ? 1 : 0
        bar2CompactLeftDivider.isHidden = true
        if needsReadOnlyScroll {
            bar2ScrollView.isScrollEnabled = true
            bar2CompactRightDivider.isHidden = false
            var cx = leftNavRightEdge + 8
            bar2CompactRightDivider.frame = CGRect(x: cx, y: 9, width: 1, height: 28)
            cx += 9
            for (index, button) in bar2Right.enumerated() {
                if index == 0 || index == 2 {
                    button.frame = CGRect(x: cx, y: ySquare, width: buttonSize, height: buttonSize)
                } else {
                    button.frame = CGRect(x: cx, y: barButtonY, width: buttonSize, height: buttonSize - 4)
                }
                cx += buttonSize + 2
            }
            updateBar2RightSelectedTiles()
            bar2ScrollView.contentSize = CGSize(width: max(bounds.width, cx + 10), height: secondBarHeight)
        } else {
            bar2ScrollView.isScrollEnabled = false
            bar2ScrollView.contentSize = CGSize(width: bounds.width, height: secondBarHeight)
            if bar2ScrollView.contentOffset.x != 0 { bar2ScrollView.contentOffset = .zero }
            bar2CompactRightDivider.isHidden = true
            for (index, button) in bar2Right.enumerated() {
                let rx = bounds.width - 13 - CGFloat(bar2Right.count - index) * 43
                button.frame = CGRect(x: rx, y: ySquare, width: buttonSize, height: buttonSize)
            }
            updateBar2RightSelectedTiles()
        }
        if !animatingSelectedTile && !animatingReadOnlyMode {
            selectedTile.frame = expandedReadOnlyButtonFrame()
        }
        selectedTile.isHidden = false
    }

    private func layoutBar2CompactChrome(orderedNormalTools: [Bar2NormalTool],
                                         orderedAccessories: [Bar2AccessoryTool],
                                         showNormalOverflow: Bool,
                                         showAccessoryOverflow: Bool,
                                         overflowSide: CGFloat,
                                         buttonSize: CGFloat,
                                         barButtonY: CGFloat,
                                         enteringCompactBar2: Bool) {
        bar2ScrollView.isScrollEnabled = true
        bar2CompactLeftDivider.isHidden = false
        bar2CompactRightDivider.isHidden = false
        guard !animatingToolRow else { return }
        let toolSide: CGFloat = 42
        let gap: CGFloat = 4
        let y = (secondBarHeight - toolSide) * 0.5
        var cx: CGFloat = 13
        for (index, button) in bar2Left.enumerated() {
            if index == 0 {
                button.frame = CGRect(x: cx, y: y, width: buttonSize, height: buttonSize)
                cx += 43
            } else if index == 3 && isReadOnlyMode {
                if !animatingReadOnlyMode {
                    let pill = expandedReadOnlyButtonFrame()
                    button.frame = pill
                    readOnlyLabel.frame = CGRect(x: 38, y: 0, width: pill.width - 46, height: pill.height)
                    cx = pill.maxX + 2
                } else {
                    cx += 43
                }
            } else if !(index == 3 && animatingReadOnlyMode) {
                button.frame = CGRect(x: cx, y: barButtonY, width: buttonSize, height: buttonSize - 4)
                cx += 43
            } else {
                cx += 43
            }
        }
        sidebarSelectedTile.layer.cornerRadius = 13
        sidebarSelectedTile.frame = bar2Left[0].frame.insetBy(dx: 1, dy: 1)
        sidebarSelectedTile.alpha = isSidebarOpen ? 1 : 0

        cx += 5
        bar2CompactLeftDivider.frame = CGRect(x: cx, y: 9, width: 1, height: 28)
        cx += 8

        let activeExtra: CGFloat = 14
        let lassoWidth: CGFloat = tool == .lasso && preparedTool == nil ? (toolSide + activeExtra) : toolSide
        let laserWidth: CGFloat = preparedTool == .laser ? (toolSide + activeExtra) : toolSide
        if !animatingLassoWidth { lassoButton.frame = CGRect(x: cx, y: y, width: lassoWidth, height: toolSide) }
        cx += lassoWidth + 2 * gap
        cx = layoutBar2CenterTools(startingAt: cx, y: y, toolSide: toolSide, gap: gap,
                                   laserWidth: laserWidth,
                                   orderedNormalTools: orderedNormalTools,
                                   orderedAccessories: orderedAccessories,
                                   showNormalOverflow: showNormalOverflow,
                                   showAccessoryOverflow: showAccessoryOverflow,
                                   overflowSide: overflowSide)
        cx += 4
        bar2CompactRightDivider.frame = CGRect(x: cx, y: 9, width: 1, height: 28)
        cx += 8
        for button in bar2Right {
            let ySquare = (secondBarHeight - buttonSize) * 0.5
            button.frame = CGRect(x: cx, y: ySquare, width: buttonSize, height: buttonSize)
            cx += buttonSize + 2
        }
        updateBar2RightSelectedTiles()
        finishBar2ToolFramesAndSelectedTile(lassoWidth: lassoWidth, toolSide: toolSide, gap: gap)
        bar2ScrollView.contentSize = CGSize(width: max(bounds.width, cx + 10), height: secondBarHeight)
        if enteringCompactBar2 {
            scrollBar2ToActiveTool(animated: false)
        }
    }

    private func layoutBar2WideChrome(orderedNormalTools: [Bar2NormalTool],
                                      orderedAccessories: [Bar2AccessoryTool],
                                      showNormalOverflow: Bool,
                                      showAccessoryOverflow: Bool,
                                      overflowSide: CGFloat,
                                      buttonSize: CGFloat,
                                      barButtonY: CGFloat) {
        bar2ScrollView.isScrollEnabled = false
        bar2ScrollView.contentSize = CGSize(width: bounds.width, height: secondBarHeight)
        if bar2ScrollView.contentOffset.x != 0 {
            bar2ScrollView.contentOffset = .zero
        }
        bar2CompactLeftDivider.isHidden = true
        bar2CompactRightDivider.isHidden = true
        for (index, button) in bar2Left.enumerated() {
            if index == 0 {
                let ySquare = (secondBarHeight - buttonSize) * 0.5
                button.frame = CGRect(x: 13, y: ySquare, width: buttonSize, height: buttonSize)
            } else if index == 3 && isReadOnlyMode {
                if !animatingReadOnlyMode {
                    let pill = expandedReadOnlyButtonFrame()
                    button.frame = pill
                    readOnlyLabel.frame = CGRect(x: 38, y: 0, width: pill.width - 46, height: pill.height)
                }
            } else if !(index == 3 && animatingReadOnlyMode) {
                button.frame = CGRect(x: 13 + CGFloat(index) * 43, y: barButtonY,
                                      width: buttonSize, height: buttonSize - 4)
            }
        }
        sidebarSelectedTile.layer.cornerRadius = 13
        sidebarSelectedTile.frame = bar2Left[0].frame.insetBy(dx: 1, dy: 1)
        sidebarSelectedTile.alpha = isSidebarOpen ? 1 : 0
        for (index, button) in bar2Right.enumerated() {
            let rx = bounds.width - 13 - CGFloat(bar2Right.count - index) * 43
            let ySquare = (secondBarHeight - buttonSize) * 0.5
            button.frame = CGRect(x: rx, y: ySquare, width: buttonSize, height: buttonSize)
        }
        updateBar2RightSelectedTiles()
        guard !animatingToolRow else { return }
        let gap: CGFloat = bounds.width < 1060 ? 3 : 5
        let toolSide: CGFloat = 42
        let activeExtra: CGFloat = 14
        let lassoWidth: CGFloat = tool == .lasso && preparedTool == nil ? (toolSide + activeExtra) : toolSide
        let laserWidth: CGFloat = preparedTool == .laser ? (toolSide + activeExtra) : toolSide
        var normalW: CGFloat = 0
        for nTool in orderedNormalTools {
            normalW += (nTool == .laser ? laserWidth : toolSide) + gap
        }
        let normOverflowW: CGFloat = showNormalOverflow ? (overflowSide + gap) : 0
        let hasRightSection = !orderedAccessories.isEmpty || showAccessoryOverflow
        let dividerW: CGFloat = hasRightSection ? gap : 0
        let accW = CGFloat(orderedAccessories.count) * (toolSide + gap)
        let accOverflowW: CGFloat = showAccessoryOverflow ? (overflowSide + gap) : 0
        var total = lassoWidth + 2 * gap + normalW + normOverflowW
        total += dividerW + accW + accOverflowW - gap
        total = max(0, total)
        var x = (bounds.width - total) / 2
        let y = (secondBarHeight - toolSide) / 2
        if !animatingLassoWidth { lassoButton.frame = CGRect(x: x, y: y, width: lassoWidth, height: toolSide) }
        x += lassoWidth + 2 * gap
        _ = layoutBar2CenterTools(startingAt: x, y: y, toolSide: toolSide, gap: gap,
                                  laserWidth: laserWidth,
                                  orderedNormalTools: orderedNormalTools,
                                  orderedAccessories: orderedAccessories,
                                  showNormalOverflow: showNormalOverflow,
                                  showAccessoryOverflow: showAccessoryOverflow,
                                  overflowSide: overflowSide)
        finishBar2ToolFramesAndSelectedTile(lassoWidth: lassoWidth, toolSide: toolSide, gap: gap)
    }

    private func layoutBar2CenterTools(startingAt startX: CGFloat,
                                      y: CGFloat,
                                      toolSide: CGFloat,
                                      gap: CGFloat,
                                      laserWidth: CGFloat,
                                      orderedNormalTools: [Bar2NormalTool],
                                      orderedAccessories: [Bar2AccessoryTool],
                                      showNormalOverflow: Bool,
                                      showAccessoryOverflow: Bool,
                                      overflowSide: CGFloat) -> CGFloat {
        var cx = startX
        for nTool in orderedNormalTools {
            let pair = normalToolViewPair(nTool)
            let width = nTool == .laser ? laserWidth : toolSide
            if nTool == .laser {
                pair.button.iconTrailingSpace = preparedTool == .laser ? 17 : 0
                if !animatingLaserWidth {
                    pair.button.frame = CGRect(x: cx, y: y, width: width, height: toolSide)
                    pair.hover.frame = pair.button.frame.insetBy(dx: 1, dy: 1)
                    laserChevron.frame = CGRect(x: width - 20, y: (toolSide - 12) / 2,
                                                width: 12, height: 12)
                }
            } else {
                pair.button.frame = CGRect(x: cx, y: y, width: width, height: toolSide)
                pair.hover.frame = pair.button.frame.insetBy(dx: 1, dy: 1)
            }
            cx += width + gap
        }
        if showNormalOverflow {
            normalOverflowButton.frame = CGRect(
                x: cx, y: (secondBarHeight - overflowSide) * 0.5,
                width: overflowSide, height: overflowSide)
            cx += overflowSide + gap
        }
        let hasRightSection = !orderedAccessories.isEmpty || showAccessoryOverflow
        rightToolsDivider.isHidden = !hasRightSection
        if hasRightSection {
            rightToolsDivider.frame = CGRect(x: cx - 0.5, y: 9, width: 1, height: 28)
            cx += gap
        }
        for acc in orderedAccessories {
            let pair = accessoryViewPair(acc)
            pair.button.frame = CGRect(x: cx, y: y, width: toolSide, height: toolSide)
            pair.hover.frame = pair.button.frame.insetBy(dx: 1, dy: 1)
            if let tile = pair.tile {
                let tileRect = pair.button.frame.insetBy(dx: 1, dy: 1)
                tile.bounds = CGRect(origin: .zero, size: tileRect.size)
                tile.center = CGPoint(x: tileRect.midX, y: tileRect.midY)
                tile.layer.cornerRadius = min(13, tileRect.height * 0.32)
            }
            cx += toolSide + gap
        }
        if showAccessoryOverflow {
            accessoryOverflowButton.frame = CGRect(
                x: cx, y: (secondBarHeight - overflowSide) * 0.5,
                width: overflowSide, height: overflowSide)
            cx += overflowSide + gap
        }
        return cx
    }

    private func finishBar2ToolFramesAndSelectedTile(lassoWidth: CGFloat, toolSide: CGFloat, gap: CGFloat) {
        if !animatingLassoWidth {
            lassoChevron.frame = CGRect(x: lassoWidth - 18, y: (toolSide - 12) / 2,
                                        width: 12, height: 12)
        }
        lassoDivider.isHidden = false
        lassoDivider.frame = CGRect(x: penButton.frame.minX - gap - 0.5,
                                    y: 9, width: 1, height: 28)
        if !animatingLassoWidth {
            lassoHoverFrame.frame = lassoButton.frame.insetBy(dx: 1, dy: 1)
        }
        penHoverFrame.frame = penButton.frame.insetBy(dx: 1, dy: 1)
        eraserHoverFrame.frame = eraserButton.frame.insetBy(dx: 1, dy: 1)
        let selectedButton = preparedTool.flatMap { kind in
            preparedButtons.first(where: { $0.0 == kind })?.1
        } ?? (tool == .lasso ? lassoButton : tool == .eraser ? eraserButton : penButton)
        if !animatingSelectedTile && !animatingReadOnlyMode {
            selectedTile.frame = isReadOnlyMode
                ? expandedReadOnlyButtonFrame()
                : selectedButton.frame.insetBy(dx: 1, dy: 1)
            syncToolChevrons()
        }
        selectedTile.isHidden = false
    }

    func layoutHistoryFloatingAndPopovers() {
        // V102 (#15), V105 (#24), V106 (#4): Switch Undo/Redo + Bar 3 between floating bars and
        // unified white sticky top bar; when top bars are hidden, hide Undo/Redo too (only Timer
        // bar and the top-left reveal button stay visible)!
        syncCompactStickyBar3(active: isCompactStickyBar3 && !isTopBarsHidden)
        if compactStickyActive {
            layoutCompactStickyBar3()
        } else {
            // Fixed 2:1 sibling of the movable bar; never receives the dock pan.
            if scrubOriginal == nil && !restoringHistoryBar {
                let canonical = canonicalHistoryFrames()
                historyBar.frame = canonical.rail
                undoButton.frame = canonical.undo
                redoButton.frame = canonical.redo
            }
            if !draggingFloating && tool != .lasso {
                configureFloating(square: false, edge: floatingDock)
                if !animatingFloatingVisibility && !dockSettleAnimation {
                    floatingBar.center = (floatingHidden || isTopBarsHidden)
                        ? offscreenCenter(for: floatingDock) : dockCenter(floatingDock)
                }
            }
            historyBar.layer.shadowPath = UIBezierPath(roundedRect: historyBar.bounds,
                cornerRadius: 12).cgPath
            // V107 (#2): Never snap `historyBar.isHidden` / `alpha` while Read-Only or Top-Bars
            // hide/show animations are actively fading/gliding it!
            if !animatingTopBarsHidden && !animatingReadOnlyMode {
                let hideHistory = isTopBarsHidden || isReadOnlyMode
                historyBar.isHidden = hideHistory
                historyBar.alpha = hideHistory ? 0 : 1
                historyBar.transform = .identity
                historyBar.isUserInteractionEnabled = !hideHistory
            }
            if isTopBarsHidden || tool == .lasso || (preparedTool != nil && !preparedTool!.hasEmptyDock) {
                floatingBar.isHidden = true
            }
        }
        if !animatingTimerBar {
            layoutTimerBar(animated: false)
        }
        if openPopover != nil { positionPopover(animated: false) }
        if penPanel != nil { layoutPenPanel(animated: false) }
        if arrowheadBarPopover != nil { positionArrowheadBar() }
        refreshFloatingIcon()
        selectionOverlay.frame = bounds
        screenshotOverlay?.frame = bounds
        imageCropOverlay?.frame = bounds
        createObjectOverlay?.frame = bounds
        handwritingConvertOverlay?.frame = bounds
        moreTemplatesOverlay?.frame = bounds
        settingsModalOverlay?.frame = bounds
        exportModalOverlay?.frame = bounds
        if !sheetBackdropView.isHidden {
            sheetBackdropView.frame = bounds
        }
        let noticeW = max(144, copyNotice.frame.width)
        let noticeH = max(46, copyNotice.frame.height)
        copyNotice.frame = CGRect(x: bounds.midX - noticeW / 2, y: bounds.midY - noticeH / 2,
                                  width: noticeW, height: noticeH)
        layoutTableOverflowBanner()
    }

    func layoutSidebarAndCanvasSync(statusInset: CGFloat) {
        // V106 (#12): Extend paper & scroll view all the way to y = 0 when top bars are hidden
        // so ZERO long gray bar appears at the system status bar!
        let paperTop: CGFloat = isTopBarsHidden ? 0 : (upperGreenBaseHeight + secondBarHeight + statusInset)
        // V103 (#11 & #13) / V109 (#12): Handle dynamic Sidebar mode transitions between
        // centered 4-column Modal Window (`Fenster`), docked left panel, and bottom sheet!
        if isSidebarOpen && sidebarPresentedAsWindow {
            layoutPagesWindowOverlay()
        } else {
            let wantSheetSidebar = isSidebarBottomSheet
            if isSidebarOpen && sidebarPresentedAsSheet != wantSheetSidebar {
                sidebarPresentedAsSheet = wantSheetSidebar
                if wantSheetSidebar {
                    pagesSidebar.isSheetPresentation = true
                    if pagesSidebar.superview !== sidebarSheetBubble.contentView {
                        pagesSidebar.removeFromSuperview()
                        sidebarSheetBubble.contentView.addSubview(pagesSidebar)
                    }
                    sidebarSheetBubble.isHidden = false
                    sidebarSheetBubble.alpha = 1
                    sidebarSheetBubble.transform = .identity
                    sidebarSheetBubble.isUserInteractionEnabled = true
                    layoutSidebarSheetFrame()
                    showSheetBackdrop(below: sidebarSheetBubble, animated: false)
                } else {
                    sidebarSheetBubble.isHidden = true
                    sidebarSheetBubble.transform = .identity
                    pagesSidebar.isSheetPresentation = false
                    if pagesSidebar.superview !== self {
                        pagesSidebar.removeFromSuperview()
                        insertSubview(pagesSidebar, belowSubview: barContainer)
                    }
                    hideSheetBackdropIfNoSheet(animated: false)
                }
            }
            if isSidebarOpen && sidebarPresentedAsSheet {
                layoutSidebarSheetFrame()
            } else {
                let sw = sidebarWidth
                pagesSidebar.isSheetPresentation = false
                // V103 (#11): Sidebar ALWAYS starts flush under Bar 2 (never pushed down by sticky Bar 3!).
                pagesSidebar.frame = CGRect(
                    x: isSidebarOpen ? 0 : -sw,
                    y: paperTop,
                    width: sw,
                    height: max(0, bounds.height - paperTop))
                if isSidebarOpen && pagesSidebar.superview === self {
                    insertSubview(pagesSidebar, belowSubview: barContainer)
                }
            }
        }
        hoverOverlay.frame = bounds
        previewOverlay.frame = bounds
        laserOverlay.frame = bounds
        if preparedPanelKind != nil { layoutPreparedPanel() }
        if !undoTimeline.isHidden && !restoringHistoryBar { layoutUndoTimeline() }
        if !squeezeRing.isHidden && !isSqueezeMoveDragging {
            clampSqueezeRingToWindowBounds(animated: false)
        }
        // Never recompute/recenter the page because the accessory has moved.
        // Only a real viewport/safe-area/sidebar change may alter the paper geometry.
        var didSizeChange = false
        var didChromeOnlyChange = false
        if canvasLayoutSize != bounds.size || canvasLayoutStatusInset != statusInset ||
           canvasLayoutBottomInset != safeAreaInsets.bottom ||
           canvasLayoutSidebarWidth != activeSidebarWidth ||
           canvasLayoutTopBarsHidden != isTopBarsHidden {
            let sizeChanged = canvasLayoutSize != bounds.size ||
                canvasLayoutStatusInset != statusInset ||
                canvasLayoutBottomInset != safeAreaInsets.bottom
            didSizeChange = sizeChanged
            let chromeOnlyChanged = !sizeChanged &&
                (canvasLayoutSidebarWidth != activeSidebarWidth ||
                 canvasLayoutTopBarsHidden != isTopBarsHidden)
            didChromeOnlyChange = chromeOnlyChanged
            if chromeOnlyChanged && lastDocumentScreenOriginBeforeLayout == nil &&
               pageSize.width > 0 && canvasRect.width > 0 {
                lastDocumentScreenOriginBeforeLayout =
                    fingerScrollView.convert(fingerScrollContent.frame, to: self).origin
                pendingViewportShiftKind = (canvasLayoutTopBarsHidden != isTopBarsHidden) ? .topBars : .sidebar
            }
            // Resize only: capture the same page-relative point under the
            // old viewport center. Do not touch page mutations or gestures.
            var resizeAnchor: CGPoint?
            if sizeChanged, canvasLayoutSize != .zero, canvasRect.width > 1,
               canvasRect.height > 1, lastDocumentPageCount == pages.count,
               !ownedNavigationActive, !isAnimatingPageJump, !paperMotion.isAnimating,
               activePaperSheet.frame.width > 1, activePaperSheet.frame.height > 1 {
                let z = max(0.05, fingerScrollView.zoomScale)
                let center = CGPoint(x: (fingerScrollView.contentOffset.x + canvasRect.width * 0.5) / z,
                                     y: (fingerScrollView.contentOffset.y + canvasRect.height * 0.5) / z)
                let page = activePaperSheet.frame
                resizeAnchor = CGPoint(x: (center.x - page.minX) / page.width,
                                       y: (center.y - page.minY) / page.height)
            }
            canvasLayoutSize = bounds.size
            canvasLayoutStatusInset = statusInset
            canvasLayoutBottomInset = safeAreaInsets.bottom
            canvasLayoutSidebarWidth = activeSidebarWidth
            canvasLayoutTopBarsHidden = isTopBarsHidden
            // Bar 3 is an overlay, not a permanent dead strip in the page.
            // V97 (#10): Extend canvasRect cleanly all the way to the bottom edge (no bottom clipping bar).
            // V97 (#9): Keep A5 pageSize anchored to full viewport bounds so opening/closing the sidebar
            // or hiding the top bars expands canvasRect without triggering a sudden zoom jump!
            canvasRect = CGRect(x: workspaceLeft, y: paperTop, width: workspaceWidth,
                                height: max(0, bounds.height - paperTop))
            if sizeChanged || basePageWidth < 1 || pageSize.width < 1 {
                let standardTop = upperGreenBaseHeight + secondBarHeight + statusInset
                let fullAvailableWidth = max(1, bounds.width - 64)
                let fullAvailableHeight = max(1, (bounds.height - standardTop) - 58)
                basePageWidth = min(fullAvailableWidth, fullAvailableHeight * 148 / 210)
                let activeDesc = pages[activePageIndex].template
                InkGeometry.setPage(activeDesc)
                pageSize = displaySize(for: activeDesc)
                UIView.performWithoutAnimation {
                    activePaperTemplateView.template = activeDesc
                    activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)
                }
            }
            // V107 (#2 & #5): Do NOT run `pan = constrained(pan)` on sidebar / top-bar toggles —
            // `syncFingerScrollViewGeometry()` preserves exact screen-space origin without jumping!
            if let anchor = resizeAnchor {
                let layout = documentLayout
                let page = layout.localRect(forPage: activePageIndex)
                let z = max(0.05, fingerScrollView.zoomScale)
                pan = viewportPanForResize(anchor: anchor, page: page,
                                           docSize: layout.contentSize, zoom: z)
                gesturePan = pan
            } else if !chromeOnlyChanged && fingers.isEmpty && !ownedNavigationActive {
                pan = constrained(pan)
                gesturePan = pan
            }
            if inkLayerCount < 0 { rebuildInkLayers() }
            setNeedsDisplay()
            updateHoverCursor()
        }
        let capturedNativeLayoutAnim = hasNativeLayoutAnimation
        let syncAllNow = {
            self.pendingChromeNativeAnimation = capturedNativeLayoutAnim
            self.syncFingerScrollViewGeometry()
            self.pendingChromeNativeAnimation = false
            self.layoutMetalCanvasHost()
            self.syncRulerOverlayGeometry()
            self.updatePencilKitSurfaceGeometry()
            self.updateLaserVisibleRegion()
            self.updateSelectionOverlay()
            self.anchorPaperModelAtIdleIfNeeded()
        }
        if didSizeChange || didChromeOnlyChange {
            // During iPadOS multitasking split-screen/Stage Manager live resize or
            // sidebar/top-bar chrome transitions, keep paper, passive pages, shadows,
            // templates, and Metal ink locked 1:1 without inheriting UIKit's spring curve.
            UIView.performWithoutAnimation(syncAllNow)
        } else {
            syncAllNow()
        }
        if let overlay = moreTemplatesOverlay, overlay.superview === self {
            overlay.frame = bounds
            bringSubviewToFront(overlay)
            // V158 (P6): the classic hosted settings window (Größe /
            // Ausrichtung / Dicke) lives in `penBubble` ABOVE the modal
            // overlay. The old unconditional raise buried the bubble under
            // the overlay on every layout pass — the real reason the
            // V154–V156 hosted chain "never became visible". The V154
            // hitTest exemption already routes its touches; this keeps it
            // on top visually.
            if penPanel != nil, !penBubble.isHidden {
                bringSubviewToFront(penBubble)
            }
        }
        layoutZoomViewOverlays()
    }


    func isStylusTouch(_ touch: UITouch) -> Bool {
        touch.type == .pencil || touch === activeCapacitiveStylusTouch
    }

    /// V101 (#7): True whenever an Apple Pencil (or active capacitive stylus) drawing, erasing,
    /// lasso, forms, table, or laser gesture is actively touching the canvas — locks ALL UI bars,
    /// scrolling, zooming, and ruler.
    var isAnyActivePencilCanvasGesture: Bool {
        activePencil != nil ||
        activeCapacitiveStylusTouch != nil ||
        activeFormsTouch != nil ||
        activeTableDrawTouch != nil ||
        activeStickyNoteDrawTouch != nil ||
        (activeTableTouch.map { isStylusTouch($0) } ?? false) ||
        (transformTouch.map { isStylusTouch($0) } ?? false) ||
        (lassoTouch.map { isStylusTouch($0) } ?? false) ||
        (laserTouch.map { isStylusTouch($0) } ?? false)
    }

    /// V101 (#7): Globally freezes finger pan/zoom/inertia, all toolbar/bar buttons, and ruler
    /// gestures while the Apple Pencil is actively drawing on the canvas so charging/palm noise
    /// can never accidentally pan, zoom, switch tools, or nudge the ruler mid-stroke!
    func updateGlobalPencilLock() {
        let shouldLock = !isReadOnlyMode && isAnyActivePencilCanvasGesture
        guard shouldLock != isPencilCanvasLocked else {
            updateFingerScrollViewTouchPolicy()
            return
        }
        isPencilCanvasLocked = shouldLock
        if shouldLock {
            if fingerScrollView.isDecelerating {
                fingerScrollView.setContentOffset(fingerScrollView.contentOffset, animated: false)
            }
            // Cancel free glide immediately; preserve only an actual
            // out-of-bounds return while Pencil writes.
            let current = fingerScrollView.contentOffset
            let z = fingerScrollView.zoomScale
            let limit = ownedLimits(z, current)
            let minZ = effectiveMinimumZoom
            let elastic = ownedNavigationActive &&
                (z < minZ - 0.0003 || z > effectiveMaximumZoom + 0.0003 ||
                 hypot(current.x - limit.x, current.y - limit.y) > 0.2)
            ownedElasticPencilReturn = elastic
            if elastic {
                if ownedMotionLink == nil { ownedVelocity = .zero; ownedZoomVelocity = 0; startOwnedMotion() }
                if abs(current.x - limit.x) < 0.2 { ownedVelocity.x = 0 }
                if abs(current.y - limit.y) < 0.2 { ownedVelocity.y = 0 }
                if z >= minZ && z <= effectiveMaximumZoom { ownedZoomVelocity = 0 }
            } else if ownedGlideLink == nil {
                stopOwnedMotion()
                finishMetalCompositingNavigation()
            }
            prepareZoomAreaForPencil()
            ownedPan?.isEnabled = false
            ownedPinch?.isEnabled = false
            fingerScrollView.panGestureRecognizer.isEnabled = false
            fingerScrollView.pinchGestureRecognizer?.isEnabled = false
            rulerGesture?.isEnabled = false
            barContainer.isUserInteractionEnabled = false
            floatingBar.isUserInteractionEnabled = false
            historyBar.isUserInteractionEnabled = false
            compactStickyBar3.isUserInteractionEnabled = false
            timerBar.isUserInteractionEnabled = false
            selectionBar.isUserInteractionEnabled = false
            pagesSidebar.isUserInteractionEnabled = false
        } else {
            zoomNavigationPencilLocked = false
            zoomViewPanel.setFingerNavigationEnabled(true)
            zoomOverviewOverlay.setNavigationEnabled(true)
            ownedPan?.isEnabled = zoomAreaGestureRect == nil
            ownedPinch?.isEnabled = zoomAreaGestureRect == nil
            fingerScrollView.panGestureRecognizer.isEnabled = false
            fingerScrollView.pinchGestureRecognizer?.isEnabled = false
            rulerGesture?.isEnabled = true
            barContainer.isUserInteractionEnabled = true
            floatingBar.isUserInteractionEnabled = !isReadOnlyMode
            historyBar.isUserInteractionEnabled = !isReadOnlyMode
            compactStickyBar3.isUserInteractionEnabled = !isReadOnlyMode
            timerBar.isUserInteractionEnabled = true
            selectionBar.isUserInteractionEnabled = true
            pagesSidebar.isUserInteractionEnabled = true
        }
        updateFingerScrollViewTouchPolicy()
    }

    func updateFingerScrollViewTouchPolicy() {
        // V107 (#2 & #4): Allow Apple Pencil panning in BOTH Read-Only mode AND Zoom View Mode's
        // upper overview (while Zoom Area itself claims Apple Pencil for native high-priority writing!).
        let allowPencilScroll = (isReadOnlyMode || isZoomViewActive) && !hasActiveModalWindow
        fingerScrollView.allowsPencilScrolling = allowPencilScroll
        let touchTypes = allowPencilScroll
            ? [NSNumber(value: UITouch.TouchType.direct.rawValue),
               NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            : [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerScrollView.panGestureRecognizer.allowedTouchTypes = touchTypes
        ownedPan?.allowedTouchTypes = touchTypes
        // V106 (#4) / V107 (#2): Allow Apple Pencil tap in Read-Only mode so single Pencil tap toggles top bars!
        fingerTapRecognizer?.allowedTouchTypes = (isZoomViewActive || isReadOnlyMode)
            ? [NSNumber(value: UITouch.TouchType.direct.rawValue),
               NSNumber(value: UITouch.TouchType.pencil.rawValue)]
            : [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        // V99 (#7) & V101 (#7): Completely block finger pan/zoom while a large modal window is open
        // OR while Apple Pencil is actively drawing/editing on the canvas.
        fingerScrollView.shouldBlockFingerNavigation =
            hasActiveModalWindow || (!isReadOnlyMode && isAnyActivePencilCanvasGesture)
        // Only pass through all touches while a modal overlay owns input; non-modal popovers
        // live above `fingerScrollView` in the view hierarchy and allow canvas finger pan/zoom
        // to start & auto-dismiss the popover cleanly.
        fingerScrollView.shouldPassThroughAllTouches = hasActiveModalWindow
    }

    func pointHitsActiveSelectionControlOrBody(_ location: CGPoint) -> Bool {
        guard !hasActiveModalWindow else { return false }
        guard !selectedIDs.isEmpty, editingTextStrokeID == nil, textSelectionMode != .textEdit else {
            return false
        }
        // V100 (#12) & V101 (#6c) & V106 (#7): Claim direct finger drags on any Table Resize control / slid dot / gridline / body!
        if let tableStroke = selectedTableStroke, let td = tableStroke.tableData {
            if selectionResize && hitTableResizeControl(at: location, for: td, reach: 28.0) != nil {
                return true
            }
            return td.bounds.contains(normalized(location)) ||
                TableGeometry.hitTestLine(screenPoint: location, table: td,
                                          pageFrame: pageFrame, tolerancePt: 15)
        }
        if selectionResize {
            if let rot = selectionOverlay.rotationHandle(),
               hypot(rot.x - location.x, rot.y - location.y) < 26 {
                return true
            }
            let handles = selectionOverlay.resizeHandles()
            for idx in selectionOverlay.visibleResizeHandleIndices() where handles.indices.contains(idx) {
                if hypot(handles[idx].x - location.x, handles[idx].y - location.y) < 24 {
                    return true
                }
            }
        } else if selectionDirectShape != nil {
            for handle in selectionOverlay.shapeHandles.map(selectionOverlay.screen) {
                if hypot(handle.x - location.x, handle.y - location.y) < 24 {
                    return true
                }
            }
        }
        return canvasRect.contains(location) && selectionContains(normalized(location))
    }

    func setSelectionHiddenForNavigation(_ hidden: Bool) {
        guard selectionHiddenForNavigation != hidden else { return }
        selectionHiddenForNavigation = hidden
        if hidden {
            // V105 (#12): Keep `selectionOverlay` visible and smoothly tracking `pageFrame`
            // during 2-finger pinch/pan so the Lasso selection NEVER flickers or vanishes!
            // Hide only the floating action bar & open selection popovers while zooming.
            setSelectionBarVisible(false)
            if penSelectionOnly && penPanel != nil { closePenPanel(animated: false) }
        } else {
            updateSelectionOverlay()
        }
    }

    func restoreSelectionAfterNavigationIfSettled() {
        guard selectionHiddenForNavigation,
              !settlingFingerScrollInsets,
              !paperMotionOwnsConsumers,
              !ownedNavigationActive && !fingerScrollView.isDragging,
              !fingerScrollView.isDecelerating,
              !fingerScrollView.isZooming,
              !fingerScrollView.isZoomBouncing,
              fingers.isEmpty else { return }
        setSelectionHiddenForNavigation(false)
    }

    @objc func handleFingerCanvasTap(_ gesture: UITapGestureRecognizer) {
        // V105 (#24) / V107 (#2): In Read-Only mode, tapping anywhere on the canvas (finger OR
        // Apple Pencil!) smoothly toggles the top bars (including History bar, while Timer stays visible!).
        if isReadOnlyMode {
            guard !hasActiveModalWindow, gesture.state == .ended,
                  !ownedNavigationActive && !fingerScrollView.isDragging, !fingerScrollView.isZooming else { return }
            let location = gesture.location(in: self)
            if !timerBar.isHidden && timerBar.frame.contains(location) { return }
            if !revealTopBarButton.isHidden &&
               revealTopBarButton.frame.insetBy(dx: -8, dy: -8).contains(location) { return }
            if !isTopBarsHidden && barContainer.frame.contains(location) { return }
            if isSidebarOpen && !sidebarPresentedAsSheet && pagesSidebar.frame.contains(location) { return }
            setTopBarsHidden(!isTopBarsHidden, animated: true)
            return
        }
        // A tap during free glide grabs the sheet instead of being ignored.
        if gesture.state == .ended, ownedMotionLink != nil,
           ownedPan?.state != .began, ownedPan?.state != .changed,
           ownedPinch?.state != .began, ownedPinch?.state != .changed {
            stopOwnedMotion()
            finishMetalCompositingNavigation()
        }
        // V99 (#7): Ignore all background canvas taps while any large modal window is open.
        guard !hasActiveModalWindow else { return }
        guard gesture.state == .ended, activePencil == nil, scrubOriginal == nil,
              !ownedNavigationActive && !fingerScrollView.isDragging, !fingerScrollView.isZooming,
              !pasteMenuVisible else { return }
        let location = gesture.location(in: self)
        if !timerBar.isHidden && timerBar.frame.contains(location) { return }
        if isZoomViewActive {
            if zoomViewPanel.frame.contains(location) { return }
            if barContainer.frame.contains(location) { return }
            if !floatingBar.isHidden && floatingBar.frame.contains(location) { return }
            if isSidebarOpen && !sidebarPresentedAsSheet && pagesSidebar.frame.contains(location) { return }
            // V110 (#4a): Tapping anywhere on a page in the upper overview immediately moves the
            // green zoom box (centered on the tap point) and refreshes the Zoom Area!
            if location.y < zoomViewPanel.frame.minY,
               let tappedPageIdx = pageIndex(atScreenPoint: location) {
                let doc = documentFrame
                if doc.width > 1 {
                    let docX = (location.x - doc.minX) / doc.width
                    let docY = (location.y - doc.minY) / doc.width
                    dismissZoomAutoAdvancePreview()
                    let r = zoomViewState.zoomRectDoc
                    zoomViewState.zoomRectDoc = CGRect(
                        x: docX - r.width * 0.5,
                        y: docY - r.height * 0.5,
                        width: r.width,
                        height: r.height)
                    let boundsX = zoomDocBoundsX
                    zoomViewState.clamp(aspect: zoomAreaAspect,
                                        docHeightNorm: zoomDocHeightNorm,
                                        docMinX: boundsX.minX,
                                        docMaxX: boundsX.maxX,
                                        maxWidthNorm: zoomMaxPageWidthNorm)
                    if tappedPageIdx != activePageIndex {
                        switchActivePage(to: tappedPageIdx, scrollToVisible: false, suppressBridgeOverlay: false)
                    }
                    syncZoomOverviewOverlay()
                    syncZoomAreaProjection(forceCommitted: false, allowsHighResolutionRefresh: true)
                    ensureZoomBoxVisibleInOverview(animated: true)
                    return
                }
            }
            return
        }
        if pages.count > 1 && editingTextStrokeID == nil {
            _ = activatePageIfNeeded(at: location)
        }
        let onPage = containsPage(location)
        // V87 (#2): Allow interacting with protruding Lasso objects & handles
        // outside the paper margin anywhere within `canvasRect`.
        guard canvasRect.contains(location) else {
            if !selectedIDs.isEmpty { clearSelection() }
            return
        }
        let point = normalized(location)
        // 1. Folded Sticky Note: single tap in ANY tool unfolds it immediately.
        if onPage, let found = note(at: point), found.noteCollapsed {
            toggleNote(found.id)
            return
        }
        // 2. Text tool / active inline text editing (V92 Two-Step Tap-Outside + Red Pin).
        if editingTextStrokeID != nil {
            if isPointInsideTextEditor(location) ||
               (!selectionBar.isHidden && selectionBar.frame.contains(location)) ||
               (penPanel != nil && penBubble.frame.contains(location)) {
                return
            }
            // First tap outside in `.textEdit`: commit text & transition smoothly to `.textBoxEdit`!
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: true)
            return
        }
        if preparedTool == .table {
            guard onPage else { return }
            createTableByFingerTap(at: location)
            return
        }
        if preparedTool == .text {
            guard onPage else { return }
            if let existingID = hitTextStroke(at: point, among: page.strokes) {
                returnToTextToolWhenCleared = isTextToolPinned
                beginEditingTextStroke(withID: existingID, newlyCreated: false, tapScreenPoint: location)
            } else {
                createAndEditTextBox(at: location)
            }
            return
        }
        // 3. Notes tool on empty paper: place square Sticky Note and switch to Lasso Resize.
        if preparedTool == .note {
            guard onPage else { return }
            if let existing = note(at: point) {
                let targetID = resolveNoteTapTarget(at: point, note: existing, hitRadiusPoints: 12)
                select(.lasso)
                if indexedStroke(withID: targetID)?.isText == true {
                    enterTextBoxEdit(for: targetID)
                } else {
                    selectSingleStroke(targetID)
                    if targetID == existing.id { performSelectionAction(.resize, feedback: false) }
                }
            } else {
                placeStickyNote(at: location)
            }
            return
        }
        // 3b. V96 (#12) & V97 (#15): Forms tool shape placement on single tap;
        // line subtools (mixed, roundLines, angularLines) fall through so tapping
        // any existing curve/elbow/shape enters Edit Points immediately.
        if preparedTool == .forms && FormsToolPreferences.shared.selectedSubTool.isShapeTool {
            guard onPage else { return }
            placeFormsShapeByTap(at: location)
            return
        }
        // 3. Tape tap in ANY tool toggles reveal/hide.
        if handleTapeTap(at: point, pencil: false) {
            if !selectedIDs.isEmpty { clearSelection() }
            return
        }
        // 4. Active selection: second tap on Textfeld bearbeiten -> Text bearbeiten;
        //    tapping outside clears it (returning to Text tool if Red Pin is active!).
        if !selectedIDs.isEmpty {
            if textSelectionMode == .textBoxEdit, selectedIDs.count == 1,
               let id = selectedIDs.first, selectionContains(point) {
                beginEditingTextStroke(withID: id, newlyCreated: false, tapScreenPoint: location)
                return
            }
            if !selectionContains(point) {
                let returnToText = textSelectionMode == .textBoxEdit &&
                    returnToTextToolWhenCleared && isTextToolPinned
                clearSelection()
                if returnToText { returnToTextToolPreservingPin() }
            }
            return
        }
        // 4b & 5. V92 Unified Layer Order: compare topmost paper Text Box vs Sticky Note!
        if onPage {
            let topNote = note(at: point)
            let topText = hitTextStroke(at: point, among: page.strokes.filter { $0.noteParent == nil })
            let topNoteIdx = topNote.flatMap { indexedNoteIndex(withID: $0.id) } ?? -1
            let topTextIdx = topText.flatMap { indexOfStroke(withID: $0) } ?? -1
            if let textHit = topText, topTextIdx > topNoteIdx {
                select(.lasso)
                enterTextBoxEdit(for: textHit)
                return
            }
            if let found = topNote {
                let targetID = resolveNoteTapTarget(at: point, note: found, hitRadiusPoints: 12)
                select(.lasso)
                if indexedStroke(withID: targetID)?.isText == true {
                    enterTextBoxEdit(for: targetID)
                } else {
                    selectSingleStroke(targetID)
                    if targetID == found.id || indexedStroke(withID: targetID)?.isImage == true {
                        performSelectionAction(.resize, feedback: false)
                    }
                }
                return
            }
            if let textHit = topText {
                select(.lasso)
                enterTextBoxEdit(for: textHit)
                return
            }
        }
        // 6. Editable geometric shape (including protruding shapes owned by an
        // unfolded note, #14) or Image tap in ANY tool.
        let outsideCandidates = nearbyStrokes(at: point, radiusInPoints: 12)
            .filter { isVisibleForOutsideTap($0) }
        if let hit = SelectionGeometry.hitEditableShape(point,
                strokes: outsideCandidates,
                radius: 12 / max(1, pageFrame.width)) {
            select(.lasso)
            selectSingleStroke(hit)
            return
        }
        if let imgHit = hitImageStroke(at: point, among: outsideCandidates) {
            select(.lasso)
            selectSingleStroke(imgHit)
            performSelectionAction(.resize, feedback: false)
            return
        }
        // V100 (#12): Tapping a table line with a finger in ANY tool selects that table alone in Resize mode.
        if let tableID = hitTableLine(at: location) {
            selectTable(tableID)
            return
        }
        // V105 (#19): Direct tap on a locked Image or Text Box selects ONLY that locked item!
        if onPage, let lockedID = hitLockedObject(at: point) {
            selectLockedItem(lockedID)
        }
    }

    @objc func handleFingerCanvasLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard !isReadOnlyMode, !hasActiveModalWindow else { return }
        guard gesture.state == .began, activePencil == nil, scrubOriginal == nil,
              !ownedNavigationActive && !fingerScrollView.isDragging, !fingerScrollView.isZooming,
              selectedIDs.isEmpty else { return }
        let location = gesture.location(in: self)
        if pages.count > 1 { _ = activatePageIfNeeded(at: location) }
        guard containsPage(location) else { return }
        showPasteContext(at: location)
    }

}

// MARK: - NotebookView+MultiPageNavigation.swift

extension NotebookView {
    // MARK: - V103 (#16): Virtualized Multi-Page Document Management

    var documentFrame: CGRect {
        let docSize = documentLayout.contentSize
        return CGRect(x: canvasRect.midX + pan.x - docSize.width * zoom / 2,
                      y: canvasRect.midY + pan.y - docSize.height * zoom / 2,
                      width: docSize.width * zoom,
                      height: docSize.height * zoom)
    }

    func screenFrame(forPage index: Int) -> CGRect {
        let doc = documentFrame
        let local = documentLayout.localRect(forPage: index)
        return CGRect(x: doc.minX + local.minX * zoom,
                      y: doc.minY + local.minY * zoom,
                      width: local.width * zoom,
                      height: local.height * zoom)
    }

    func pageIndex(atScreenPoint point: CGPoint) -> Int? {
        guard canvasRect.contains(point), pageSize.width > 0, pageSize.height > 0 else { return nil }
        let doc = documentFrame
        let invZoom = 1 / max(0.01, zoom)
        let localX = (point.x - doc.minX) * invZoom
        let localY = (point.y - doc.minY) * invZoom
        guard localY >= -1 && localY <= documentLayout.totalHeight + 1 else { return nil }
        let idx = documentLayout.pageIndex(containingLocalY: localY)
        let localRect = documentLayout.localRect(forPage: idx)
        if localX >= localRect.minX - 2 && localX <= localRect.maxX + 2 &&
           localY >= localRect.minY - 2 && localY <= localRect.maxY + 2 {
            return idx
        }
        return nil
    }

    @discardableResult
    func activatePageIfNeeded(at screenPoint: CGPoint, suppressBridgeOverlay: Bool = false) -> Bool {
        guard pages.count > 1, let idx = pageIndex(atScreenPoint: screenPoint) else { return false }
        if idx != activePageIndex {
            switchActivePage(to: idx, scrollToVisible: false, suppressBridgeOverlay: suppressBridgeOverlay)
            return true
        }
        return false
    }

    @objc func handleNotebookMemoryWarning() {
        pageSpatialIndexCache.removeAll(keepingCapacity: false)
        strokeSpatialFingerprintCache.removeAll(keepingCapacity: false)
        zoomBakedPageCache.removeAll(keepingCapacity: false)
        adjacentPagePrewarmWork?.cancel()
        adjacentPagePrewarmWork = nil
        if isMetalEngineActive {
            metalCanvasView.releaseBackdropCache()
            zoomViewPanel.metalZoomCanvasView.releaseBackdropCache()
        }
    }

    func saveCurrentSpatialIndexToCache(pageIndex: Int) {
        guard pages.indices.contains(pageIndex),
              pageRevisions.indices.contains(pageIndex) else { return }
        let targetPage = pages[pageIndex]
        // Only cache when the spatial index is populated and matches this page's stroke count.
        guard targetPage.strokes.count == strokeIndex.count ||
              (!strokeIndicesByID.isEmpty && targetPage.strokes.count > 0) else { return }
        let aspectKey = Int((targetPage.template.aspectRatio * 10000).rounded())
        pageSpatialIndexClock &+= 1
        let pageID = targetPage.id
        pageSpatialIndexCache[pageID] = CachedPageSpatialIndex(
            revision: pageRevisions[pageIndex],
            aspectKey: aspectKey,
            strokeCount: targetPage.strokes.count,
            strokeIndex: strokeIndex,
            strokeIndicesByID: strokeIndicesByID,
            strokeIndicesByNoteParent: strokeIndicesByNoteParent,
            noteIndices: noteIndices,
            tableIndices: tableIndices,
            layerBuckets: layerBuckets,
            strokeBoundsCache: strokeBoundsCache,
            spatialGrid: spatialGrid,
            strokeGridCellsByID: strokeGridCellsByID,
            lastUse: pageSpatialIndexClock)
        if pageSpatialIndexCache.count > 8 {
            if let oldestKey = pageSpatialIndexCache.min(by: { $0.value.lastUse < $1.value.lastUse })?.key {
                pageSpatialIndexCache.removeValue(forKey: oldestKey)
            }
        }
    }

    func restoreSpatialIndexFromCache(pageIndex: Int) -> Bool {
        guard pages.indices.contains(pageIndex),
              pageRevisions.indices.contains(pageIndex) else { return false }
        let targetPage = pages[pageIndex]
        let pageID = targetPage.id
        let aspectKey = Int((targetPage.template.aspectRatio * 10000).rounded())
        guard var cached = pageSpatialIndexCache[pageID],
              cached.revision == pageRevisions[pageIndex],
              cached.aspectKey == aspectKey,
              cached.strokeCount == targetPage.strokes.count else {
            return false
        }
        pageSpatialIndexClock &+= 1
        cached.lastUse = pageSpatialIndexClock
        pageSpatialIndexCache[pageID] = cached
        strokeIndex = cached.strokeIndex
        strokeIndicesByID = cached.strokeIndicesByID
        noteIndices = cached.noteIndices
        tableIndices = cached.tableIndices
        strokeIndicesByNoteParent = cached.strokeIndicesByNoteParent
        layerBuckets = cached.layerBuckets
        strokeBoundsCache = cached.strokeBoundsCache
        spatialGrid = cached.spatialGrid
        strokeGridCellsByID = cached.strokeGridCellsByID
        return true
    }

    /// V111: Prewarms the immediate neighbor pages (`active ± 1`) in `PencilKitProjectionView`'s
    /// LRU `pageProjectionCache` on a background queue once scrolling/writing pauses so the next
    /// page focus switch hits O(1) cached `PKDrawing`s with ZERO main-thread projection cost!
    func scheduleAdjacentPagePrewarm(delay: TimeInterval = 0.22) {
        adjacentPagePrewarmWork?.cancel()
        adjacentPagePrewarmWork = nil
        guard pages.count > 1 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.adjacentPagePrewarmWork = nil
            guard self.activePencil == nil,
                  !self.ownedNavigationActive && !self.fingerScrollView.isDragging,
                  !self.fingerScrollView.isDecelerating,
                  !self.fingerScrollView.isZooming,
                  !self.fingerScrollView.isZoomBouncing else { return }
            let activeAspect = self.page.template.aspectRatio
            let neighbors = [self.activePageIndex + 1, self.activePageIndex - 1]
            for idx in neighbors where self.pages.indices.contains(idx) && self.pageRevisions.indices.contains(idx) {
                let neighbor = self.pages[idx]
                guard !neighbor.strokes.isEmpty else { continue }
                // Only prewarm same-aspect neighbors off-main so shape geometry reading
                // `InkGeometry.pageAspect` stays 100% consistent with the active page.
                guard abs(neighbor.template.aspectRatio - activeAspect) < 0.0005 else { continue }
                PencilKitProjectionView.prewarmPageProjection(
                    strokes: neighbor.strokes,
                    pageID: neighbor.id,
                    revision: self.pageRevisions[idx],
                    aspect: neighbor.template.aspectRatio)
            }
        }
        adjacentPagePrewarmWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func captureOutgoingPageSnapshotIfNeeded(pageIndex: Int) -> (image: UIImage, isCurrentRevision: Bool)? {
        guard pages.indices.contains(pageIndex) else { return nil }
        let targetPage = pages[pageIndex]
        // V110 (#3): Passive slots render their live CATiledLayer template via `slot.templateView`,
        // so empty pages require 0 bytes & 0 ms snapshot overhead; inked pages render ink-only!
        if targetPage.strokes.isEmpty { return nil }
        let localSize = documentLayout.localRect(forPage: pageIndex).size
        let screenW = max(localSize.width * zoom, 360) * contentScaleFactor
        let bucket = PageRenderCache.bucketWidth(forPixelWidth: screenW)
        let rev = pageRevisions[pageIndex]
        // V109 (#2) / V112: Instant O(1) cache hit ONLY when a full-resolution bucket (`>= bucket`)
        // already exists for `(pageIndex, rev)` — if only a lower-res image is cached, return it
        // marked `isCurrentRevision = false` so `updateVisiblePassivePages` upgrades it to Retina!
        if let existing = pageRenderCache.cachedImage(pageIndex: pageIndex, revision: rev, bucketWidth: bucket, inkOnly: true) {
            let existingPxW = Int(round(existing.size.width * existing.scale))
            if existingPxW >= bucket {
                return (existing, true)
            }
        }
        // V112: Best-quality zero-stall fast path for the outgoing active page!
        // 1) If already-baked Retina `zoomTiles` cover the full page, composite them in ~1-2 ms at
        //    full Retina resolution (works for ALL pages: ink, crayon, tape, notes, text, images, tables!).
        let targetBucket = min(bucket, 2048)
        let targetH = max(1, ceil(CGFloat(targetBucket) * targetPage.template.aspectRatio))
        if pageIndex == activePageIndex,
           pencilKitProjection.superview != nil,
           let tileSnap = pencilKitProjection.captureCompositeFromZoomTiles(
               pixelSize: CGSize(width: CGFloat(targetBucket), height: targetH)),
           tileSnap.coversFullPage {
            pageRenderCache.store(tileSnap.image, pageIndex: pageIndex, revision: rev,
                                  bucketWidth: targetBucket, inkOnly: true)
            return (tileSnap.image, targetBucket >= bucket)
        }
        // 2) Full-Retina GPU fast path for pure-ink outgoing active pages (~2-4 ms Metal rasterization
        //    at up to 1600px — NEVER blurry 640px — and still upgrades if zoomed beyond 1600px!).
        let fastBucket = min(bucket, 1600)
        let pxH = max(1, ceil(CGFloat(fastBucket) * targetPage.template.aspectRatio))
        if pageIndex == activePageIndex,
           pencilKitProjection.superview != nil,
           !targetPage.strokes.contains(where: { $0.isText || $0.isNote || $0.isImage || $0.isTable || $0.tool == .tape }),
           let gpuSnap = pencilKitProjection.captureFastInkDrawingSnapshot(
               pixelSize: CGSize(width: CGFloat(fastBucket), height: pxH)) {
            pageRenderCache.store(gpuSnap, pageIndex: pageIndex, revision: rev, bucketWidth: fastBucket, inkOnly: true)
            return (gpuSnap, fastBucket >= bucket)
        }
        // V111 / V112: For heavy mixed-content pages (> 60 strokes) without full zoom tiles,
        // never stall the main thread with a synchronous CPU render — show any prior cached image
        // immediately as a placeholder marked stale so `updateVisiblePassivePages` upgrades it to Retina!
        if targetPage.strokes.count > 60 {
            if let stale = pageRenderCache.latestCachedImage(pageIndex: pageIndex, inkOnly: true) {
                return (stale, false)
            }
            return nil
        }
        if isFingerNavigationActive {
            if let stale = pageRenderCache.latestCachedImage(pageIndex: pageIndex, inkOnly: true) {
                return (stale, false)
            }
            return nil
        }
        // Crisp 1280px ink-only snapshot for small mixed-content pages (< 4 ms); still upgrades if `bucket > 1280`.
        let smallBucket = min(bucket, 1280)
        let smallH = max(1, ceil(CGFloat(smallBucket) * targetPage.template.aspectRatio))
        if let snap = PassivePageRenderer.render(
            strokes: targetPage.strokes,
            template: targetPage.template,
            pixelSize: CGSize(width: CGFloat(smallBucket), height: smallH),
            includeTemplate: false) {
            pageRenderCache.store(snap, pageIndex: pageIndex, revision: rev, bucketWidth: smallBucket, inkOnly: true)
            return (snap, smallBucket >= bucket)
        }
        return nil
    }

    func switchActivePage(to newIndex: Int, scrollToVisible: Bool, suppressBridgeOverlay: Bool = false) {
        let willScrollToVisible = scrollToVisible && pageSize.width > 0 && canvasRect.height > 0
        let clamped = max(0, min(pages.count - 1, newIndex))
        if clamped != activePageIndex {
            if editingTextStrokeID != nil {
                commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
            }
            if !selectedIDs.isEmpty { clearSelection() }
            // V112: Clear any leftover live/handoff overlays from the outgoing page BEFORE moving
            // `activePaperSheet` so hovering from an upper page to a lower page NEVER flashes
            // upper-page strokes on top of the lower page!
            clearLegacyLiveInk(includeHandoff: true)
            clearPrecisionEraserHandoff()
            let oldIndex = activePageIndex
            // V111: Save the outgoing page's spatial index in LRU cache BEFORE switching pages!
            saveCurrentSpatialIndexToCache(pageIndex: oldIndex)
            let outgoingCapture = captureOutgoingPageSnapshotIfNeeded(pageIndex: oldIndex)
            let outgoingSnapshot = outgoingCapture?.image
            let outgoingSnapshotIsCurrent = outgoingCapture?.isCurrentRevision ?? false
            let layout = documentLayout
            let dark = traitCollection.userInterfaceStyle == .dark

            // V109 (#2) / V110 (#2, #3): Reuse existing ink-only passive slot bitmap ONLY when NOT
            // switching on immediate Pencil touch-down (`suppressBridgeOverlay == true`). Never cover
            // live Pencil strokes with a bridge image!
            let incomingRev = pageRevisions[clamped]
            let incomingBridgeImage: UIImage? = {
                guard !suppressBridgeOverlay, !pages[clamped].strokes.isEmpty else { return nil }
                if let existingImg = passivePageSlots[clamped]?.imageView.image,
                   passivePageSlots[clamped]?.pageIndex == clamped,
                   passivePageSlots[clamped]?.renderedRevision == incomingRev {
                    return existingImg
                }
                return pageRenderCache.cachedImage(pageIndex: clamped, revision: incomingRev, bucketWidth: 1440, inkOnly: true)
            }()

            // V105 (#9) / V106 (#5) / V107 (#3) / V110 (#3): Mount the outgoing page's PassivePageSlotView
            // with live CATiledLayer template BEFORE moving `activePaperSheet`!
            if pages.indices.contains(oldIndex) {
                let outgoingSlot = passivePageSlots[oldIndex]
                    ?? recycledPassiveSlots.popLast()
                    ?? PassivePageSlotView(frame: .zero)
                outgoingSlot.prepareForReuse()
                outgoingSlot.applyTheme(dark: dark)
                let outgoingTemplate = pages[oldIndex].template
                outgoingSlot.backgroundColor = outgoingTemplate.resolvedPaperUIColor
                outgoingSlot.setTemplateWithoutStaleTiles(outgoingTemplate)
                outgoingSlot.isHidden = false
                outgoingSlot.pageIndex = oldIndex
                outgoingSlot.renderedRevision = outgoingSnapshotIsCurrent
                    ? pageRevisions[oldIndex]
                    : (pageRevisions[oldIndex] ^ 1)
                outgoingSlot.renderedBucketWidth = outgoingSnapshotIsCurrent
                    ? (outgoingSnapshot.map { Int(round($0.size.width * $0.scale)) } ?? 0)
                    : 0
                outgoingSlot.imageView.image = outgoingSnapshot
                if outgoingSlot.superview !== fingerScrollContent {
                    fingerScrollContent.insertSubview(outgoingSlot, belowSubview: activePaperSheet)
                }
                fingerScrollContent.sendSubviewToBack(pageShadowsContainer)
                let outgoingRect = layout.localRect(forPage: oldIndex)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                outgoingSlot.frame = outgoingRect
                outgoingSlot.templateView.frame = CGRect(origin: .zero, size: outgoingRect.size)
                CATransaction.commit()
                passivePageSlots[oldIndex] = outgoingSlot
            }

            activePageIndex = clamped
            let newTemplate = pages[clamped].template
            InkGeometry.setPage(newTemplate)
            let newRect = layout.localRect(forPage: clamped)

            // Retire any passive slot currently occupying the newly active index.
            if let oldSlot = passivePageSlots.removeValue(forKey: clamped) {
                pageRenderCache.cancelRender(forPage: clamped)
                oldSlot.prepareForReuse()
                oldSlot.isHidden = true
                recycledPassiveSlots.append(oldSlot)
            }

            dismissScrubPreviewOverlay()
            activePageBridgeFallbackWork?.cancel()
            activePageBridgeFallbackWork = nil
            activePageBridgeToken &+= 1
            let bridgeToken = activePageBridgeToken

            pencilKitModelRevision &+= 1
            // V111: O(1) spatial index restore from per-page LRU cache (eliminates 8-15 ms
            // `rebuildStrokeIndex()` stall when switching back to a content-heavy page!).
            if !restoreSpatialIndexFromCache(pageIndex: clamped) {
                rebuildStrokeIndex()
            }
            // V110 (#2): Sync `inkLayerCount` immediately with the newly active page so the very
            // first stroke written after switching pages takes the O(1) incremental handoff path!
            inkLayerCount = page.strokes.count
            let isActivelyScrolling = !suppressBridgeOverlay && (
                ownedNavigationActive || fingerScrollView.isDragging ||
                fingerScrollView.isDecelerating ||
                fingerScrollView.isZooming ||
                fingerScrollView.isZoomBouncing
            )
            // V111 / V112: Perform the entire `activePaperSheet` reposition + `pencilKitProjection`
            // alpha-mask/rebind + `setCommitted` inside ONE single atomic CATransaction so Core
            // Animation NEVER renders a single frame showing upper-page ink on the lower page!
            let deferCanvasSync = (incomingBridgeImage != nil && !suppressBridgeOverlay)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            syncingFingerScrollView = true
            pageSize = newRect.size
            syncingFingerScrollView = false
            activePaperSheet.frame = newRect
            activePaperSheet.backgroundColor = newTemplate.resolvedPaperUIColor
            MultiPageShadowStyle.clear(from: activePaperSheet.layer)
            // V159 (P5): the user's suggested fix, implemented — the focused
            // page's template/background no longer flickers when a page newly
            // gains focus. The old code REPLACED the tiled layer on every
            // focus switch: a brand-new empty CATiledLayer briefly showed
            // nothing (or the slot colour) while its tiles redrew
            // asynchronously — the "Fenster flackert auf und zu" symptom. The
            // tiled layer now STAYS MOUNTED and only its `template` is
            // switched; the view keeps a solid paper-coloured backing, so the
            // swap is one frame of identical background instead of a blank
            // flash. Stale-tile bleed is handled inside the view (V159:
            // `CrispTemplateTiledLayer` clears its tiles on template change).
            activePaperTemplateView.template = newTemplate
            activePaperTemplateView.frame = CGRect(origin: .zero, size: newRect.size)
            pencilKitProjection.setHostedPageSize(newRect.size)
            scrubPreviewOverlayView.frame = CGRect(origin: .zero, size: newRect.size)
            lassoTransformClipContainer.frame = CGRect(origin: .zero, size: newRect.size)
            if let bridge = isMetalEngineActive ? nil : incomingBridgeImage {
                // Keep `isHidden = false` so async tile baking proceeds normally, while
                // `alpha = 0` completely hides old/unbaked projection layers behind the
                // transparent ink-only bridge (zero bleed-through, zero double-alpha!).
                pencilKitProjection.alpha = 0
                activePageBridgeView.isOpaque = false
                activePageBridgeView.backgroundColor = .clear
                activePageBridgeView.frame = CGRect(origin: .zero, size: newRect.size)
                activePageBridgeView.image = bridge
                activePageBridgeView.isHidden = false
                activePaperSheet.bringSubviewToFront(activePageBridgeView)
                activePageBridgeAwaitingSwap = true
                activePageBridgeTargetToken = pencilKitProjection.tileRevisionToken &+ 1
            } else {
                pencilKitProjection.alpha = 1
                activePageBridgeAwaitingSwap = false
                activePageBridgeView.isHidden = true
                activePageBridgeView.image = nil
            }
            pencilKitProjection.setCommitted(
                displayedPencilKitStrokes(),
                revision: pencilKitModelRevision,
                force: true,
                allowsHighResolutionRefresh: !isActivelyScrolling,
                pageCacheKey: activePageProjectionCacheKey(),
                deferCommittedCanvasSync: deferCanvasSync)
            if suppressBridgeOverlay {
                pencilKitProjection.flushDirtyCommittedCanvasesIfNeeded()
            }
            updatePencilKitSurfaceGeometry()
            if isMetalEngineActive {
                // V162: commit the incoming page's scene BEFORE presenting the
                // atomic replacement frame, and during active finger navigation
                // render the incoming page's new base once while keeping
                // `metalCompositingNavigation = true` so scrolling continues
                // affine-compositing seamlessly from the new page.
                metalPageScene.setCommittedStrokes(page.strokes,
                                                   aspect: newTemplate.aspectRatio)
                if willScrollToVisible {
                    // Defer Metal drawable render to `startCanvasOffsetAnimation` where
                    // `targetFrame` is guaranteed to be on-screen inside `metalCanvasRestingFrame`
                    // (otherwise rendering off-screen clips all strokes during the slide!).
                } else if isFingerNavigationActive,
                          metalPresTrackDisplayLink == nil,
                          !paperMotionOwnsConsumers {
                    metalCompositingNavigation = true
                    renderMetalPageRectInSelf(livePageScreenFrame(), syncWithTransaction: true)
                } else {
                    metalCompositingNavigation = false
                    syncMetalCanvasGeometry(syncWithTransaction: true)
                }
            }
            CATransaction.commit()

            updateVisiblePassivePages(forceRefresh: false)
            updateHoverCursor()
            scheduleAdjacentPagePrewarm()
            if isZoomViewActive {
                syncZoomOverviewOverlay()
                syncZoomAreaProjection(forceCommitted: false, allowsHighResolutionRefresh: true)
            }

            if !isMetalEngineActive && incomingBridgeImage != nil && !isActivelyScrolling {
                // V113 Zero-Flicker Safety Timer: Keep the bridge visible until the multi-core
                // vector tile bake completes atomically (never drop mid-bake!).
                scheduleActivePageBridgeSafetyFallback(bridgeToken: bridgeToken,
                                                       deadline: CACurrentMediaTime() + 2.5)
            }
        }

        if willScrollToVisible {
            if ownedNavigationActive || ownedMotionLink != nil {
                stopOwnedMotion()
            }
            if ownedGlideLink != nil {
                stopOwnedGlide()
                if !fingerScrollView.clipsToBounds { fingerScrollView.clipsToBounds = true }
            }
            let curZoom = max(effectiveMinimumZoom, fingerScrollView.zoomScale)
            let localRect = documentLayout.localRect(forPage: clamped)
            let targetCenterY = localRect.midY * curZoom
            let rawOffsetY = targetCenterY - canvasRect.height * 0.5
            let insets = restingFingerScrollViewInsets(for: curZoom, verticalOffset: rawOffsetY)
            let rawOffset = CGPoint(x: fingerScrollView.contentOffset.x, y: rawOffsetY)
            let clampedOffset = clampedFingerOffset(rawOffset, for: insets, zoomScale: curZoom)
            // V108 (#6): Smooth spring page-jump scroll animation that cannot be silently
            // cancelled by popover dismissal or same-tick layoutSubviews!
            updateVisiblePassivePages(forceRefresh: true)
            isAnimatingPageJump = true
            let fromOffset = fingerScrollView.contentOffset
            syncingFingerScrollView = true
            fingerScrollView.contentInset = insets
            syncingFingerScrollView = false
            startCanvasOffsetAnimation(from: fromOffset, to: clampedOffset, duration: 0.34)
        }
        refreshPagesSidebar(scrollToActive: false)
    }

    /// V105 (#22) / V108 (#6): Inserts one or more pages at `.beforeCurrent`, `.afterCurrent`, or `.lastPage`,
    /// keeping undo stacks & existing page offsets coherent, then smoothly scrolls to the first inserted page!
    func insertNewPages(_ newPages: [NotebookPage], at position: PageInsertPosition) {
        guard !newPages.isEmpty else { return }
        // Stop the independent frame driver before changing page arrays and
        // document bounds; it must not animate against a partially rebuilt stack.
        if ownedNavigationActive {
            let safeZoom = min(effectiveMaximumZoom, max(effectiveMinimumZoom, fingerScrollView.zoomScale))
            let safeOffset = ownedLimits(safeZoom, fingerScrollView.contentOffset)
            applyOwnedFrame(offset: safeOffset, zoom: safeZoom)
            stopOwnedMotion()
            finishMetalCompositingNavigation()
        }
        cancelPaperMotionForGesture()
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
        }
        if !selectedIDs.isEmpty { clearSelection() }

        let preInsertActive = activePageIndex
        let oldOffset = fingerScrollView.contentOffset
        let oldZoom = min(max(effectiveMinimumZoom, fingerScrollView.zoomScale), effectiveMaximumZoom)
        let oldActiveLocalY = (basePageWidth > 0 && pages.indices.contains(activePageIndex))
            ? documentLayout.localRect(forPage: activePageIndex).minY
            : 0
        let insertIndex: Int
        switch position {
        case .beforeCurrent: insertIndex = activePageIndex
        case .afterCurrent: insertIndex = min(pages.count, activePageIndex + 1)
        case .lastPage: insertIndex = pages.count
        }

        // Shift cached passive slots & undo/redo page indices if inserting before existing pages!
        let count = newPages.count
        if insertIndex < pages.count {
            pageRenderCache.invalidateAll()
            for (_, slot) in passivePageSlots {
                slot.prepareForReuse()
                slot.isHidden = true
                recycledPassiveSlots.append(slot)
            }
            passivePageSlots.removeAll()
            for i in undoStack.indices where undoStack[i].pageIndex >= insertIndex {
                undoStack[i].pageIndex += count
            }
            for i in redoStack.indices where redoStack[i].pageIndex >= insertIndex {
                redoStack[i].pageIndex += count
            }
            if activePageIndex >= insertIndex {
                activePageIndex += count
            }
        }

        pages.insert(contentsOf: newPages, at: insertIndex)
        pageRevisions.insert(contentsOf: Array(repeating: 0, count: count), at: insertIndex)
        lastDocumentPageCount = pages.count
        documentTemplateVersion &+= 1
        redoStack.removeAll()
        undoStack.append(HistoryEntry(
            pageIndex: insertIndex,
            before: [],
            after: [],
            insertedPages: newPages,
            insertedAtIndex: insertIndex,
            previousActivePageIndex: preInsertActive))
        if undoStack.count > 30 { undoStack.removeFirst() }
        updateHistoryButtons()

        if basePageWidth > 0 && canvasRect.width > 0 {
            let layout = documentLayout
            let newDocSize = layout.contentSize
            let activeLocal = layout.localRect(forPage: activePageIndex)
            // V108 (#6): When inserting BEFORE the current page, pre-shift contentOffset.y by
            // the inserted pages' height so the viewport remains visually anchored on the old page
            // first, then glides smoothly upward onto the newly inserted page!
            let shiftY = (activeLocal.minY - oldActiveLocalY) * oldZoom
            let anchoredOffset = CGPoint(x: oldOffset.x, y: oldOffset.y + shiftY)
            syncingFingerScrollView = true
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            UIView.performWithoutAnimation {
                pageSize = activeLocal.size
                fingerScrollView.minimumZoomScale = 0.15
                fingerScrollView.maximumZoomScale = effectiveMaximumZoom + max(3, effectiveMaximumZoom * 0.30 + 0.1)
                fingerScrollView.zoomScale = 1
                fingerScrollContent.transform = .identity
                fingerScrollContent.bounds = CGRect(origin: .zero, size: newDocSize)
                fingerScrollContent.center = CGPoint(x: newDocSize.width / 2,
                                                     y: newDocSize.height / 2)
                activePaperSheet.frame = activeLocal
                MultiPageShadowStyle.clear(from: activePaperSheet.layer)
                activePaperTemplateView.frame = CGRect(origin: .zero, size: activeLocal.size)
                if scrubPreviewOverlayView.isHidden {
                    scrubPreviewOverlayView.frame = CGRect(origin: .zero, size: activeLocal.size)
                }
                fingerScrollView.contentSize = newDocSize
                fingerScrollView.zoomScale = oldZoom
                let insets = restingFingerScrollViewInsets(for: oldZoom, verticalOffset: anchoredOffset.y)
                fingerScrollView.contentInset = insets
                fingerScrollView.contentOffset = clampedFingerOffset(anchoredOffset, for: insets, zoomScale: oldZoom)
                fingerScrollView.layoutIfNeeded()
            }
            CATransaction.commit()
            lastFingerContentSize = newDocSize
            lastSyncedTemplateVersion = documentTemplateVersion
            zoom = oldZoom
            syncingFingerScrollView = false
            layoutMetalCanvasHost()
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: false)
        }
        switchActivePage(to: insertIndex, scrollToVisible: true)
        if isZoomViewActive {
            syncZoomOverviewOverlay()
            syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
        }
        refreshPagesSidebar(scrollToActive: true)
    }

    func appendNewPage() {
        insertNewPages([NotebookPage(strokes: [], template: page.template)], at: .lastPage)
    }

    /// V104 (#14): Returns the page index occupying the LARGEST visible area in the viewport.
    func mostVisiblePageIndex() -> Int {
        guard pages.count > 1, pageSize.height > 0, canvasRect.height > 0 else { return activePageIndex }
        let doc = visibleDocumentScreenFrame
        let docWidth = max(1, documentLayout.contentSize.width)
        let visibleZoom = max(0.01, doc.width / docWidth)
        let invZoom = 1 / visibleZoom
        let visMinY = (canvasRect.minY - doc.minY) * invZoom
        let visMaxY = (canvasRect.maxY - doc.minY) * invZoom
        return documentLayout.mostVisiblePageIndex(minY: visMinY, maxY: visMaxY)
    }

    func dismissActivePageBridge() {
        activePageBridgeFallbackWork?.cancel()
        activePageBridgeFallbackWork = nil
        activePageBridgeAwaitingSwap = false
        // V111 / V112: Atomically reveal `pencilKitProjection` and retire the bridge in one
        // CATransaction frame, flushing deferred canvases first if tiles aren't yet populated.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if pencilKitProjection.superview != nil &&
           !pencilKitProjection.isViewportCoveredByPopulatedTiles() {
            pencilKitProjection.flushDirtyCommittedCanvasesIfNeeded()
        }
        pencilKitProjection.alpha = 1
        activePageBridgeView.isHidden = true
        activePageBridgeView.image = nil
        CATransaction.commit()
    }

    func scheduleActivePageBridgeSafetyFallback(bridgeToken: UInt64,
                                                        deadline: TimeInterval) {
        activePageBridgeFallbackWork?.cancel()
        let fallback = DispatchWorkItem { [weak self] in
            guard let self, self.activePageBridgeToken == bridgeToken,
                  self.activePageBridgeAwaitingSwap else { return }
            if self.pencilKitProjection.hasPendingTileRefresh && CACurrentMediaTime() < deadline {
                self.scheduleActivePageBridgeSafetyFallback(bridgeToken: bridgeToken,
                                                            deadline: deadline)
                return
            }
            self.dismissActivePageBridge()
        }
        activePageBridgeFallbackWork = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: fallback)
    }

    /// V107 (#3): Keeps a dedicated `PageShadowBackdropView` behind every visible page strictly
    /// inside `pageShadowsContainer` (Z-index 0 of `fingerScrollContent`) so NO page (active or
    /// passive) ever casts its drop shadow over an adjacent page above or below it!
    func syncPageShadowBackdrops(visibleRange: ClosedRange<Int>) {
        let layout = documentLayout
        let dark = traitCollection.userInterfaceStyle == .dark
        let docSize = layout.contentSize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if pageShadowsContainer.frame.size != docSize || pageShadowsContainer.frame.origin != .zero {
            pageShadowsContainer.frame = CGRect(origin: .zero, size: docSize)
        }
        fingerScrollContent.sendSubviewToBack(pageShadowsContainer)

        var requiredIndices = Set(visibleRange)
        if pages.indices.contains(activePageIndex) {
            requiredIndices.insert(activePageIndex)
        }
        let staleKeys = pageShadowBackdrops.keys.filter { !requiredIndices.contains($0) }
        for key in staleKeys {
            if let backdrop = pageShadowBackdrops.removeValue(forKey: key) {
                backdrop.isHidden = true
                recycledShadowBackdrops.append(backdrop)
            }
        }
        for idx in requiredIndices {
            guard pages.indices.contains(idx) else { continue }
            let backdrop: PageShadowBackdropView
            if let existing = pageShadowBackdrops[idx] {
                backdrop = existing
            } else {
                backdrop = recycledShadowBackdrops.popLast() ?? PageShadowBackdropView(frame: .zero)
                if backdrop.superview !== pageShadowsContainer {
                    pageShadowsContainer.addSubview(backdrop)
                }
                pageShadowBackdrops[idx] = backdrop
            }
            backdrop.isHidden = false
            backdrop.applyTheme(dark: dark)
            let rect = layout.localRect(forPage: idx)
            if backdrop.frame != rect {
                backdrop.frame = rect
            }
        }
        CATransaction.commit()
    }

    // MARK: - V123: own offset animation

    /// Drives `contentOffset` from `from` to `to` over `duration` with an ease-out curve.
    ///
    /// This exists because `setContentOffset(animated:)` cannot be relied on: UIKit silently
    /// cancels its own scroll animation whenever anything else touches the scroll view in the
    /// same turn (an inset write, a layout pass, a page swap). The result was an instant jump
    /// where a glide was expected. Driving the offset ourselves makes the move unconditional,
    /// and it stops the moment the user touches the canvas so it can never fight a gesture.
    func startCanvasOffsetAnimation(from: CGPoint, to: CGPoint,
                                            duration: TimeInterval) {
        if paperMotionOwnsConsumers || paperMotion.isAnimating {
            paperMotionOwnsConsumers = false
            paperMotionPageJump = false
            isAnimatingPageJump = false
            settlingFingerScrollInsets = false
            paperMotion.cancel()
        }
        let curZoom = min(effectiveMaximumZoom, max(effectiveMinimumZoom, fingerScrollView.zoomScale))
        let startFrame = pageFrame(forScrollOffset: from, zoomScale: curZoom)
        let targetFrame = pageFrame(forScrollOffset: to, zoomScale: curZoom)
        let distance = hypot(to.x - from.x, to.y - from.y)
        guard distance > 0.5 else {
            applyAnimatedCanvasOffset(to)
            isAnimatingPageJump = false
            isPageJumpGlideLocked = false
            paperMotionPageJump = false
            paperMotion.setCurrent(livePageScreenFrame(), notify: false)
            if isMetalEngineActive {
                metalPageScene.setCommittedStrokes(page.strokes, aspect: page.template.aspectRatio)
            }
            adoptFingerScrollViewState(
                fingerScrollView, allowsHighResolutionRefresh: true)
            return
        }
        stopMetalPresentationTracking()
        metalCompositingNavigation = false
        paperMotion.cancel()
        applyAnimatedCanvasOffset(from)
        if isMetalEngineActive {
            // Pre-render the destination page at `targetFrame` (guaranteed on-screen!) and
            // composite it onto `startFrame` so Metal ink glides smoothly with zero clipping!
            metalPageScene.setCommittedStrokes(page.strokes, aspect: page.template.aspectRatio)
            renderMetalPageRectInSelf(targetFrame, syncWithTransaction: true)
            compositeMetalCanvas(to: startFrame)
        }
        startOwnedGlide(toOffset: to, zoom: curZoom, duration: duration)
        isPageJumpGlideLocked = true
    }

    func applyAnimatedCanvasOffset(_ point: CGPoint) {
        syncingFingerScrollView = true
        fingerScrollView.contentOffset = point
        syncingFingerScrollView = false
    }

    func focusMostVisiblePageForInsertion() {
        guard pages.count > 1, pageSize.height > 0, canvasRect.height > 0 else { return }
        let target = mostVisiblePageIndex()
        if target != activePageIndex {
            switchActivePage(to: target, scrollToVisible: false, suppressBridgeOverlay: true)
        }
    }

    func activateCenteredVisiblePageIfIdle() {
        // V107 (#9) / V176: Never switch focused page mid-pinch, during inset-settling,
        // or while Zoom View is active (Zoom Area owns activePageIndex!).
        guard !isZoomViewActive,
              pages.count > 1,
              activePencil == nil,
              selectedIDs.isEmpty,
              editingTextStrokeID == nil,
              !isFingerNavigationActive,
              !fingerScrollView.isZooming,
              !fingerScrollView.isZoomBouncing,
              !paperMotionOwnsConsumers,
              !nativePaperMotionActive,
              metalPresTrackDisplayLink == nil,
              !isOverscrollOutOfRange,
              !settlingFingerScrollInsets,
              !isAnimatingPageJump,
              !isPageJumpGlideLocked,
              pageSize.height > 0, canvasRect.height > 0 else { return }
        let target = mostVisiblePageIndex()
        if target != activePageIndex {
            switchActivePage(to: target, scrollToVisible: false)
            // V154 (P5): The incoming page must show its ink IMMEDIATELY —
            // previously it could sit on a bare background until the user
            // moved again (the scene/tiles were only re-rendered by the next
            // gesture frame).
            refreshIncomingPageInkAfterFocusSwitch()
        }
    }

    /// V154 (P5): After a focus switch, force the incoming page's ink to be
    /// rendered right now instead of waiting for the next gesture frame.
    ///
    /// V158 (P5): the V155 version re-rendered the Metal canvas SYNCHRONOUSLY
    /// (`syncMetalCanvasGeometry` + `renderMetalCanvases`) and then scheduled
    /// a one-shot async safety re-render. While the finger still drives the
    /// scroll view that presented a SECOND drawable mid-gesture on top of the
    /// affine-composited one — exactly the "neue Seite flackert" report. The
    /// page switch itself is already atomic (`switchActivePage` presents the
    /// new scene inside one CATransaction); during finger navigation the
    /// compositing transform keeps the existing drawable locked to the paper
    /// and `finishMetalCompositingNavigation` re-renders once at the live
    /// frame when the gesture lands. So here we only re-commit the scene data
    /// and let the existing navigation path publish it — no extra present,
    /// no async retry.
    func refreshIncomingPageInkAfterFocusSwitch() {
        if isMetalEngineActive {
            if !isFingerNavigationActive {
                metalPageScene.setCommittedStrokes(page.strokes,
                                                   aspect: page.template.aspectRatio)
                syncMetalCanvasGeometry(syncWithTransaction: true)
                renderMetalCanvases(syncWithTransaction: true)
            }
        } else if pencilKitProjection.superview != nil {
            pencilKitProjection.setPageFrame(pageFrame, viewport: canvasRect,
                                             allowsHighResolutionRefresh: !isFingerNavigationActive)
        }
        updateVisiblePassivePages(forceRefresh: !isFingerNavigationActive)
    }

    /// V155 (P5): The focused page changes DURING scrolling — not only after
    /// it settles (V154's at-rest-only design was explicitly rejected). The
    /// page with the largest share of the visible band becomes the active
    /// page mid-gesture; `mostVisiblePageIndex` already carries the 120 pt /
    /// 18 % overlap threshold, so the focus cannot flap between two pages at
    /// a boundary. The incoming page's ink is refreshed immediately (with the
    /// V155 one-shot safety re-render), and `switchActivePage`'s bridge
    /// snapshot covers the very first frames.
    func updateActivePageFocusDuringScroll() {
        guard pages.count > 1,
              activePencil == nil,
              selectedIDs.isEmpty,
              editingTextStrokeID == nil,
              !isZoomViewActive,
              !isAnimatingPageJump,
              !isPageJumpGlideLocked,
              !paperMotionOwnsConsumers,
              !paperMotion.isAnimating,
              !fingerScrollView.isZooming,
              !fingerScrollView.isZoomBouncing,
              !isOverscrollOutOfRange,
              pageSize.height > 0, canvasRect.height > 0 else { return }
        let target = mostVisiblePageIndex()
        if target != activePageIndex {
            switchActivePage(to: target, scrollToVisible: false)
            refreshIncomingPageInkAfterFocusSwitch()
        }
    }



    /// V104 (#14) / V107 (#3): Virtualizes passive pages + background-only page shadows; wipes
    /// recycled slot bitmaps BEFORE repositioning so fast scrolling down NEVER flashes old pages!
    /// V125: Key describing which pages are currently in view, plus a coarse zoom bucket.
    ///
    /// Deliberately does NOT include the scroll position itself: passive slots live inside
    /// `fingerScrollContent`, they are moved by the scroll view automatically. Only the SET of
    /// pages has to change (and their bitmap resolution at a new zoom level). Keying on the
    /// offset would defeat the cache entirely.
    func visibleBandKey() -> Int {
        let doc = visibleDocumentScreenFrame
        let docWidth = max(1, documentLayout.contentSize.width)
        let visibleZoom = max(0.01, doc.width / docWidth)
        let invZoom = 1 / visibleZoom
        let visMinY = (canvasRect.minY - doc.minY) * invZoom
        let visMaxY = (canvasRect.maxY - doc.minY) * invZoom
        let first = documentLayout.pageIndex(containingLocalY: visMinY)
        let last = documentLayout.pageIndex(containingLocalY: visMaxY)
        // Coarse zoom bucket so a real zoom change still rebuilds the bitmaps.
        let zoomBucket = Int((visibleZoom * 200).rounded())
        return (first &* 4096 &+ last) &* 8192 &+ (zoomBucket & 8191)
    }

    func updateVisiblePassivePages(forceRefresh: Bool = false) {
        guard pageSize.width > 0, pageSize.height > 0, canvasRect.height > 0 else { return }
        if pages.count <= 1 {
            if !passivePageSlots.isEmpty {
                for (idx, slot) in passivePageSlots {
                    pageRenderCache.cancelRender(forPage: idx)
                    slot.prepareForReuse()
                    slot.isHidden = true
                    recycledPassiveSlots.append(slot)
                }
                passivePageSlots.removeAll()
            }
            syncPageShadowBackdrops(visibleRange: 0...0)
            lastVisibleBandKey = -1
            return
        }
        // V125: nothing relevant changed -> the existing slots are already correct AND already
        // positioned (they are children of the scrolling content, not of the screen).
        if !forceRefresh {
            let key = visibleBandKey()
            if key == lastVisibleBandKey { return }
            lastVisibleBandKey = key
        }

        // V120: the zoom-out floor follows what is on screen, but it is only WRITTEN at rest.
        // Refreshing it per scroll frame made UIScrollView re-clamp the zoom under the user's
        // fingers — the constant jumping.
        // V123 - THE "STAYS ZOOMED OUT" BUG.
        //
        // This ran on EVERY passive-page rebuild, i.e. every scroll frame. Assigning
        // `minimumZoomScale` makes UIScrollView clamp the current `zoomScale` against the new
        // value immediately. So while the user scrolled past pages, the floor was rewritten and
        // the zoom was dragged to whatever that frame's number happened to be - and it stayed
        // there. That is exactly "scroll to smaller pages and it stays zoomed out".
        //
        // The floor is a property of the CONTENT, so it is computed when the document changes
        // (see `syncFingerScrollViewGeometry`), never during scrolling.
        let doc = documentFrame
        let invZoom = 1 / max(0.01, zoom)
        let visMinY = (canvasRect.minY - doc.minY) * invZoom
        let visMaxY = (canvasRect.maxY - doc.minY) * invZoom
        let directVisibleRange = documentLayout.visiblePageRange(minY: visMinY, maxY: visMaxY, prefetch: 0)
        let visibleRange = documentLayout.visiblePageRange(minY: visMinY, maxY: visMaxY, prefetch: 3)
        syncPageShadowBackdrops(visibleRange: visibleRange)

        // Recycle slots outside visibleRange (or occupying activePageIndex), clearing image FIRST!
        let toRecycle = passivePageSlots.keys.filter { !visibleRange.contains($0) || $0 == activePageIndex }
        for idx in toRecycle {
            if let slot = passivePageSlots.removeValue(forKey: idx) {
                pageRenderCache.cancelRender(forPage: idx)
                slot.prepareForReuse()
                slot.isHidden = true
                recycledPassiveSlots.append(slot)
            }
        }

        let dark = traitCollection.userInterfaceStyle == .dark
        let layout = documentLayout

        for idx in visibleRange where idx != activePageIndex {
            let slot: PassivePageSlotView
            if let existing = passivePageSlots[idx] {
                slot = existing
            } else {
                slot = recycledPassiveSlots.popLast() ?? PassivePageSlotView(frame: .zero)
                // V107 (#3): Wipe stale bitmap & request token BEFORE showing/positioning!
                slot.prepareForReuse()
                slot.isHidden = false
                if slot.superview !== fingerScrollContent {
                    fingerScrollContent.insertSubview(slot, belowSubview: activePaperSheet)
                }
                fingerScrollContent.sendSubviewToBack(pageShadowsContainer)
                passivePageSlots[idx] = slot
            }
            slot.applyTheme(dark: dark)
            let rev = pageRevisions[idx]
            let targetPage = pages[idx]
            let strokes = targetPage.strokes
            let template = targetPage.template
            slot.backgroundColor = template.resolvedPaperUIColor

            // V109 (#4): Only clear stale bitmap if the slot was reassigned to a DIFFERENT page;
            // if the same page merely bumped revision or is upgrading resolution bucket, keep the
            // previous bitmap visible until the fresh render arrives (zero disappearing pages!).
            if slot.pageIndex != idx {
                slot.imageView.image = nil
                slot.renderedRevision = 0
                slot.renderedBucketWidth = 0
                slot.pendingRequestToken = 0
                slot.pageIndex = idx
            } else if slot.renderedRevision != rev {
                slot.renderedBucketWidth = 0
            }

            let targetRect = layout.localRect(forPage: idx)
            if slot.frame != targetRect {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                slot.frame = targetRect
                CATransaction.commit()
            }

            // V110 (#3): Passive pages render their template via the exact same live
            // CATiledLayer-backed `PageTemplateBackgroundView` as the active page so templates
            // remain razor-sharp at every zoom level (up to 600%), NEVER blurry raster bitmaps!
            if slot.templateView.template != template {
                slot.setTemplateWithoutStaleTiles(template)
            }
            if slot.templateView.frame != slot.bounds {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                slot.templateView.frame = slot.bounds
                CATransaction.commit()
            }

            if strokes.isEmpty {
                // Template is rendered live via `slot.templateView` — 0 bytes ink bitmap needed!
                slot.pageIndex = idx
                slot.renderedRevision = rev
                slot.renderedBucketWidth = 0
                slot.imageView.image = nil
                continue
            }

            let desiredPixelW = max(targetRect.width * zoom, 360) * contentScaleFactor
            let fullBucket = PageRenderCache.bucketWidth(forPixelWidth: desiredPixelW)
            let previewBucket = min(fullBucket, 1280)
            let bucket = directVisibleRange.contains(idx) ? fullBucket : previewBucket

            if !forceRefresh && slot.pageIndex == idx && slot.renderedRevision == rev &&
               slot.renderedBucketWidth >= bucket && slot.imageView.image != nil {
                continue
            }

            slot.pageIndex = idx
            if let cached = pageRenderCache.cachedImage(pageIndex: idx, revision: rev, bucketWidth: bucket, inkOnly: true) {
                slot.imageView.image = cached
                let cachedPxW = Int(round(cached.size.width * cached.scale))
                slot.renderedRevision = rev
                slot.renderedBucketWidth = cachedPxW
                if cachedPxW >= bucket {
                    continue
                }
            }

            // V109 (#4) / V110 (#3): Coalesced ink-only renders composite crisply above `templateView`.
            pageRenderCache.requestRender(
                pageIndex: idx,
                revision: rev,
                strokes: strokes,
                template: template,
                bucketWidth: bucket,
                inkOnly: true
            ) { [weak self, weak slot] image in
                guard let self, let slot, let image,
                      slot.pageIndex == idx,
                      self.pages.indices.contains(idx),
                      self.pageRevisions[idx] == rev else { return }
                let pxW = Int(round(image.size.width * image.scale))
                if slot.renderedRevision != rev || pxW >= slot.renderedBucketWidth || slot.imageView.image == nil {
                    slot.imageView.image = image
                    slot.renderedRevision = rev
                    slot.renderedBucketWidth = pxW
                }
            }
        }
    }

    func viewportPanForResize(anchor: CGPoint, page: CGRect,
                                      docSize: CGSize, zoom: CGFloat) -> CGPoint {
        let x = page.minX + anchor.x * page.width
        let y = page.minY + anchor.y * page.height
        return CGPoint(x: (docSize.width * 0.5 - x) * zoom,
                       y: (docSize.height * 0.5 - y) * zoom)
    }

    func syncFingerScrollViewGeometry() {
        updateFingerScrollViewTouchPolicy()
        guard pageSize.width > 0, canvasRect.width > 0 else { return }
        let layout = documentLayout
        let docSize = layout.contentSize
        guard lastFingerCanvasRect != canvasRect || lastFingerContentSize != docSize ||
              fingerScrollContent.bounds.size != docSize || lastDocumentPageCount != pages.count ||
              lastSyncedTemplateVersion != documentTemplateVersion else { return }
        guard !syncingFingerScrollView, !isAnimatingPageJump,
              !ownedNavigationActive, ownedMotionLink == nil,
              ownedGlideLink == nil else { return }
        // V152 (#3): When the window geometry or the document size genuinely changes
        // (multitasking resize, rotation, sidebar, template/page edits), every passive
        // slot frame and ink bucket is stale. `visibleBandKey()` alone cannot be trusted
        // to notice this — if the same pages stay visible the key may not change — so
        // the pages ABOVE and BELOW the focused one used to keep their old positions
        // until an unrelated scroll rebuilt them ("Seitenposition verrückt sich beim
        // Verkleinern/Vergrößern"). Force a full passive rebuild for this sync.
        if lastFingerCanvasRect != canvasRect || lastFingerContentSize != docSize {
            lastVisibleBandKey = -1
        }
        // Reconfigure UIScrollView geometry only when canvasRect, pageSize, pageCount, or template
        // genuinely changes (launch, rotation, split view, add page, template change), never mid-gesture.
        syncingFingerScrollView = true
        let currentZoom = min(max(effectiveMinimumZoom, zoom), effectiveMaximumZoom)
        let contentSizeChanged = lastFingerContentSize != docSize ||
            fingerScrollContent.bounds.size != docSize ||
            lastDocumentPageCount != pages.count ||
            lastSyncedTemplateVersion != documentTemplateVersion
        let shiftKind = pendingViewportShiftKind
        let preservedScreenOrigin = lastDocumentScreenOriginBeforeLayout
        pendingViewportShiftKind = .none
        lastDocumentScreenOriginBeforeLayout = nil

        let effectiveNativeLayoutAnimation = hasNativeLayoutAnimation || pendingChromeNativeAnimation
        pendingChromeNativeAnimation = false

        // V107 (#2 & #5): On Top-Bar hide/show or Sidebar open/close, NEVER animate `frame` +
        // `contentInset` + `contentOffset` together (which causes an S-curve jump!). Instead snap
        // `frame` + `contentInset` + exact screen-preserving `preservedOffset` without animation,
        // and let ONLY `contentOffset` glide smoothly into the target range!
        if !contentSizeChanged, shiftKind == .sidebar, preservedScreenOrigin != nil,
           lastFingerCanvasRect.width > 1, !ownedNavigationActive, !paperMotion.isAnimating {
            let previousOrigin = CGPoint(x: lastFingerCanvasRect.minX - fingerScrollView.contentOffset.x,
                                         y: lastFingerCanvasRect.minY - fingerScrollView.contentOffset.y)
            let preservedOffset = CGPoint(x: canvasRect.minX - previousOrigin.x,
                                          y: canvasRect.minY - previousOrigin.y)
            let insets = restingFingerScrollViewInsets(for: currentZoom,
                                                       verticalOffset: preservedOffset.y)
            // Keep the paper's horizontal alignment relative to the visible workspace
            // center (`canvasRect.midX`): opening the left sidebar shifts the paper
            // RIGHT by `+sidebarWidth / 2`; closing shifts it LEFT back to center.
            let deltaMidX = canvasRect.midX - lastFingerCanvasRect.midX
            let desiredShiftOffset = CGPoint(x: preservedOffset.x - deltaMidX,
                                             y: preservedOffset.y)
            let targetOffset = clampedFingerOffset(desiredShiftOffset, for: insets, zoomScale: currentZoom)
            let shouldGlide = effectiveNativeLayoutAnimation &&
                hypot(targetOffset.x - preservedOffset.x, targetOffset.y - preservedOffset.y) > 0.5
            // Pad glide insets around BOTH `preservedOffset` and `targetOffset` so UIScrollView
            // never clamps or attaches a rogue Core Animation mid-glide.
            let minGlideX = min(preservedOffset.x, targetOffset.x)
            let maxGlideX = max(preservedOffset.x, targetOffset.x)
            let minGlideY = min(preservedOffset.y, targetOffset.y)
            let maxGlideY = max(preservedOffset.y, targetOffset.y)
            let glideInsets = UIEdgeInsets(
                top: max(insets.top, -minGlideY),
                left: max(insets.left, -minGlideX),
                bottom: max(insets.bottom, maxGlideY + canvasRect.height - docSize.height * currentZoom),
                right: max(insets.right, maxGlideX + canvasRect.width - docSize.width * currentZoom))
            UIView.performWithoutAnimation {
                if shouldGlide {
                    fingerScrollView.clipsToBounds = false
                }
                fingerScrollView.frame = canvasRect
                fingerScrollView.minimumZoomScale = 0.15
                fingerScrollView.maximumZoomScale = effectiveMaximumZoom + max(3, effectiveMaximumZoom * 0.30 + 0.1)
                fingerScrollView.panGestureRecognizer.isEnabled = false
                fingerScrollView.pinchGestureRecognizer?.isEnabled = false
                fingerScrollView.contentInset = shouldGlide ? glideInsets : insets
                fingerScrollView.contentOffset = shouldGlide ? preservedOffset : targetOffset
                fingerScrollView.layoutIfNeeded()
            }
            lastFingerCanvasRect = canvasRect
            lastFingerContentSize = docSize
            lastDocumentPageCount = pages.count
            lastSyncedTemplateVersion = documentTemplateVersion
            syncingFingerScrollView = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            UIView.performWithoutAnimation {
                if shouldGlide {
                    startOwnedGlide(toOffset: targetOffset, zoom: currentZoom, duration: 0.28)
                }
                layoutMetalCanvasHost()
                if shouldGlide, isMetalEngineActive {
                    let targetFrame = pageFrame(forScrollOffset: targetOffset, zoomScale: currentZoom)
                    let startFrame = pageFrame(forScrollOffset: preservedOffset, zoomScale: currentZoom)
                    if targetFrame.width > 1, targetFrame.height > 1 {
                        renderMetalPageRectInSelf(targetFrame, syncWithTransaction: true)
                        compositeMetalCanvas(to: startFrame)
                    }
                }
                adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: !shouldGlide)
            }
            CATransaction.commit()
            return
        }
        if !contentSizeChanged, shiftKind != .none, let oldOrigin = preservedScreenOrigin {
            let preservedOffset = CGPoint(
                x: canvasRect.minX - oldOrigin.x,
                y: canvasRect.minY - oldOrigin.y)
            let insets = restingFingerScrollViewInsets(for: currentZoom,
                                                       verticalOffset: preservedOffset.y)
            var targetOffset = clampedFingerOffset(preservedOffset, for: insets, zoomScale: currentZoom)
            if shiftKind == .sidebar && currentZoom <= 1.02 {
                // At 100% zoom, smoothly center horizontally inside the new workspace while keeping
                // vertical position 100% unchanged!
                let hRange = horizontalOffsetRange(forVerticalOffset: targetOffset.y,
                                                   zoomScale: currentZoom)
                targetOffset.x = (hRange.minX + hRange.maxX) * 0.5
            }
            let preservedFrame = pageFrame(forScrollOffset: preservedOffset,
                                           zoomScale: currentZoom)
            let targetFrame = pageFrame(forScrollOffset: targetOffset,
                                        zoomScale: currentZoom)
            let needsMotion = hypot(targetOffset.x - preservedOffset.x,
                                    targetOffset.y - preservedOffset.y) > 0.5
            if !paperMotion.isAnimating {
                paperMotion.setCurrent(preservedFrame, notify: false)
            }
            let canAnimate = needsMotion && effectiveNativeLayoutAnimation
            if canAnimate {
                stopMetalPresentationTracking()
                metalCompositingNavigation = false
                paperMotionOwnsConsumers = true
            }
            UIView.performWithoutAnimation {
                if shiftKind == .sidebar {
                    fingerScrollView.clipsToBounds = false
                }
                fingerScrollView.frame = canvasRect
                fingerScrollView.minimumZoomScale = 0.15
                fingerScrollView.maximumZoomScale = effectiveMaximumZoom + max(3, effectiveMaximumZoom * 0.30 + 0.1)
                fingerScrollView.panGestureRecognizer.isEnabled = false
                fingerScrollView.pinchGestureRecognizer?.isEnabled = false
                fingerScrollView.contentInset = insets
                fingerScrollView.contentOffset = preservedOffset
            }
            lastFingerCanvasRect = canvasRect
            lastFingerContentSize = docSize
            lastDocumentPageCount = pages.count
            lastSyncedTemplateVersion = documentTemplateVersion
            // Animate the native offset and the coherent paper rectangle in
            // the same context. Consumers never see the destination value.
            if canAnimate {
                fingerScrollView.contentOffset = targetOffset
                paperMotion.animateInCurrentContext(to: targetFrame)
            } else {
                if paperMotionOwnsConsumers {
                    paperMotionOwnsConsumers = false
                    paperMotion.cancel()
                }
                paperMotion.setCurrent(targetFrame, notify: false)
            }
            let finalDocOrigin = CGPoint(x: canvasRect.minX - targetOffset.x,
                                         y: canvasRect.minY - targetOffset.y)
            pan = CGPoint(
                x: (finalDocOrigin.x + docSize.width * currentZoom * 0.5) - canvasRect.midX,
                y: (finalDocOrigin.y + docSize.height * currentZoom * 0.5) - canvasRect.midY)
            gesturePan = pan
            syncingFingerScrollView = false
            updateVisiblePassivePages(forceRefresh: false)
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            fingerScrollView.frame = canvasRect
            fingerScrollView.minimumZoomScale = 0.15
            fingerScrollView.maximumZoomScale = effectiveMaximumZoom + max(3, effectiveMaximumZoom * 0.30 + 0.1)
            fingerScrollView.panGestureRecognizer.isEnabled = false
            fingerScrollView.pinchGestureRecognizer?.isEnabled = false
            if contentSizeChanged {
                let activeLocal = layout.localRect(forPage: activePageIndex)
                pageSize = activeLocal.size
                fingerScrollView.zoomScale = 1
                fingerScrollContent.transform = .identity
                fingerScrollContent.bounds = CGRect(origin: .zero, size: docSize)
                fingerScrollContent.center = CGPoint(x: docSize.width / 2,
                                                     y: docSize.height / 2)
                activePaperSheet.frame = activeLocal
                MultiPageShadowStyle.clear(from: activePaperSheet.layer)
                activePaperTemplateView.frame = CGRect(origin: .zero, size: activeLocal.size)
                pencilKitProjection.setHostedPageSize(activeLocal.size)
                if scrubPreviewOverlayView.isHidden {
                    scrubPreviewOverlayView.frame = CGRect(origin: .zero, size: activeLocal.size)
                }
                lassoTransformClipContainer.frame = CGRect(origin: .zero, size: activeLocal.size)
                fingerScrollView.contentSize = docSize
                fingerScrollView.zoomScale = currentZoom
            }
            let desiredOffset = CGPoint(
                x: docSize.width * currentZoom / 2 - (canvasRect.width / 2 + pan.x),
                y: docSize.height * currentZoom / 2 - (canvasRect.height / 2 + pan.y))
            let insets = restingFingerScrollViewInsets(for: currentZoom, verticalOffset: desiredOffset.y)
            let targetOffset = clampedFingerOffset(desiredOffset, for: insets,
                                                   zoomScale: currentZoom)
            fingerScrollView.contentInset = insets
            fingerScrollView.contentOffset = targetOffset
            fingerScrollView.layoutIfNeeded()
        }
        CATransaction.commit()
        let settledOffset = fingerScrollView.contentOffset
        let targetFrame = pageFrame(forScrollOffset: settledOffset, zoomScale: currentZoom)
        lastFingerCanvasRect = canvasRect
        lastFingerContentSize = docSize
        lastDocumentPageCount = pages.count
        lastSyncedTemplateVersion = documentTemplateVersion
        syncingFingerScrollView = false
        UIView.performWithoutAnimation {
            layoutMetalCanvasHost()
            updateVisiblePassivePages(forceRefresh: lastVisibleBandKey == -1 || contentSizeChanged)
        }
        if contentSizeChanged {
            if paperMotionOwnsConsumers {
                paperMotionOwnsConsumers = false
                paperMotion.cancel()
            }
            paperMotion.setCurrent(targetFrame, notify: false)
            if isMetalEngineActive {
                renderMetalPageRectInSelf(targetFrame, syncWithTransaction: true)
            }
            adoptFingerScrollViewState(fingerScrollView,
                                       allowsHighResolutionRefresh: canBakeInkTilesWhileIdle)
        } else {
            // Window resize / rotation: snap Metal atomically with the snapped scroll frame
            // so ink never lags behind passive/active paper sheets during live multitasking resize.
            if paperMotionOwnsConsumers {
                paperMotionOwnsConsumers = false
                paperMotion.cancel()
            }
            paperMotion.setCurrent(targetFrame, notify: false)
            if isMetalEngineActive {
                renderMetalPageRectInSelf(targetFrame, syncWithTransaction: true)
            }
        }
    }

    /// V107 (#7): Computes exact horizontal `contentOffset.x` bounds for the pages ACTUALLY
    /// visible at `offsetY` — preventing scrolling onto a narrow page from stranding the user
    /// out in gray void left over from a wider page above/below!
    /// V121: Horizontal range depends ONLY on the zoom, never on the scroll position.
    ///
    /// This is the core of "make it behave like a normal scroll view". The old version derived
    /// left/right from the horizontal span of the pages currently in the visible band, so the
    /// inset changed on EVERY scroll frame — UIScrollView re-clamps `contentOffset` whenever its
    /// inset changes, which is exactly the constant jumping / rubber-band fight the user reported.
    /// A web page's side padding does not move while you scroll either.
    func edgeOverscrollInset(scaled: CGFloat, viewport: CGFloat,
                                     zoomScale: CGFloat, fraction: CGFloat) -> CGFloat {
        let centerInset = max(0, (viewport - scaled) / 2)
        guard zoomScale > 1.02 else { return centerInset }
        let progress = min(1, max(0, (zoomScale - 1.02) / 0.65))
        let smooth = progress * progress * (3 - 2 * progress)
        let comfortMargin = viewport * fraction * smooth
        return max(centerInset, comfortMargin)
    }

    /// V155 (P1 root cause): the horizontal limits used to be recomputed from
    /// the LIVE vertical band on every single pan frame — `visibleHorizontalSpan`
    /// shifts as the band grazes or crosses neighbouring pages, and at low zoom
    /// it can collapse to a single MOVING centre point. The owned pan then
    /// re-clamped against that oscillating limit every frame, which is exactly
    /// the "obstruction in the middle the sheet resists / gets yanked sideways"
    /// feeling at the start of a line.
    ///
    /// The span is now QUANTISED to the page at the band's centre: it is only
    /// recomputed when that centre page changes, so between two page boundaries

    func stableHorizontalSpan(bandMinY: CGFloat, bandMaxY: CGFloat)
        -> (minX: CGFloat, maxX: CGFloat) {
        let layout = documentLayout
        guard layout.pageCount > 0 else { return (0, layout.contentSize.width) }
        // V163: Use the continuous horizontal envelope across all pages intersecting
        // the viewport band instead of snapping abruptly at a single page's midpoint.
        return layout.visibleHorizontalSpan(minY: bandMinY, maxY: bandMaxY)
    }

    func horizontalOffsetRange(forVerticalOffset offsetY: CGFloat,
                                       zoomScale: CGFloat) -> (minX: CGFloat, maxX: CGFloat) {
        // V160: der unbenutzte `layout`-Wert wurde entfernt (Compiler-Warnung);
        // die Funktion rechnet ihren Span vollständig über `stableHorizontalSpan`.
        let invZoom = 1 / max(0.01, zoomScale)
        let visMinY = offsetY * invZoom
        let visMaxY = (offsetY + canvasRect.height) * invZoom
        let span = stableHorizontalSpan(bandMinY: visMinY, bandMaxY: visMaxY)
        let spanMinX = span.minX * zoomScale
        let spanMaxX = span.maxX * zoomScale
        let spanWidth = max(1, spanMaxX - spanMinX)
        let spanMidX = (spanMinX + spanMaxX) * 0.5
        if zoomScale <= 1.02 {
            if spanWidth <= canvasRect.width {
                let centered = spanMidX - canvasRect.width * 0.5
                return (centered, centered)
            }
            return (spanMinX, spanMaxX - canvasRect.width)
        }
        let comfort = edgeOverscrollInset(scaled: spanWidth, viewport: canvasRect.width,
                                          zoomScale: zoomScale, fraction: 0.42)
        let rawMinX = spanMinX - comfort
        let rawMaxX = spanMaxX + comfort - canvasRect.width
        if rawMinX <= rawMaxX {
            return (rawMinX, rawMaxX)
        }
        let centered = spanMidX - canvasRect.width * 0.5
        return (centered, centered)
    }

    /// V121: Constant insets — exactly the mental model of a web page.
    ///
    /// The doc occupies `contentSize * zoom` and is vertically centred only as far as it is
    /// SHORTER than the viewport (`(viewport - scaled) / 2`), otherwise the top padding is a
    /// small fixed value and the bottom padding is symmetric, so the last sheet can be scrolled
    /// fully into view with air above and below. Nothing here depends on the scroll position, so
    /// scrolling never changes the inset and UIScrollView never re-clamps the offset.
    ///
    /// The previous version mixed a zoom-dependent comfort margin ("edge overscroll") and a
    /// per-position horizontal span into the inset. Both moved while scrolling — that is what made
    /// panning and zooming feel broken.
    func restingFingerScrollViewInsets(for zoomScale: CGFloat,
                                               verticalOffset: CGFloat? = nil) -> UIEdgeInsets {
        let layout = documentLayout
        let docSize = layout.contentSize
        let scaledWidth = docSize.width * zoomScale
        let scaledHeight = docSize.height * zoomScale
        // V107 (#7): Derive left/right insets from the visible vertical band's horizontal span so
        // narrow pages stop smoothly at their OWN edges instead of a wider sibling page's edges!
        let refY = verticalOffset ?? fingerScrollView.contentOffset.y
        let hRange = horizontalOffsetRange(forVerticalOffset: refY, zoomScale: zoomScale)
        let leftInset = max(0, -hRange.minX)
        let rightInset = max(0, hRange.maxX + canvasRect.width - scaledWidth)
        let firstH = layout.localRect(forPage: 0).height
        let lastH = layout.localRect(forPage: max(0, pages.count - 1)).height
        let minTopY: CGFloat = pages.count > 1 ? max(24, (canvasRect.height - firstH) / 2) : 0
        let minBotY: CGFloat = pages.count > 1 ? max(24, (canvasRect.height - lastH) / 2) : 0
        let edgeY = edgeOverscrollInset(scaled: scaledHeight, viewport: canvasRect.height,
                                        zoomScale: zoomScale, fraction: 0.38)
        let lowZoomProgress = min(1, max(0, (zoomScale - 1) / 0.65))
        let lowZoomFade = 1 - lowZoomProgress * lowZoomProgress * (3 - 2 * lowZoomProgress)
        let extra = canvasRect.height * 0.20 * lowZoomFade
        let topY = max(minTopY, edgeY + extra)
        // V152 (P2 #3): While the Zoom View is active the panel covers the bottom of
        // the canvas, so the visible overview is only as tall as the area ABOVE the
        // panel. Without this coverage the scroll extent stayed clamped to the full
        // canvas height and the document's end remained hidden behind the panel —
        // "man kann nicht mehr nach unten bis zum Ende des Dokuments scrollen".
        let zoomPanelCoverage: CGFloat
        if isZoomViewActive, zoomViewPanel.superview != nil, !zoomViewPanel.isHidden {
            zoomPanelCoverage = max(0, bounds.height - zoomViewPanel.frame.minY)
        } else {
            zoomPanelCoverage = 0
        }
        let botY = max(minBotY, edgeY + extra) + (zoomPanelCoverage > 0 ? zoomPanelCoverage + 48 : 0)
        // V163 / V164 / V166: When Zoom View is active, guarantee enough top/bottom reach
        // so `ensureZoomBoxVisibleInOverview` can always glide any page's top or
        // bottom line cleanly into the overview band above the Zoom View panel even when zoomed out.
        let zoomOverviewTopMin: CGFloat = zoomPanelCoverage > 0
            ? max(0, (canvasRect.height - zoomPanelCoverage) * 0.90)
            : 0
        let finalTopY = max(topY, zoomOverviewTopMin)
        // V89: Reserve keyboard height in bottom inset so Text editing can pan
        // the canvas upward without EVER zooming.
        return UIEdgeInsets(top: finalTopY, left: leftInset, bottom: botY + activeKeyboardHeight, right: rightInset)
    }

    func clampedFingerOffset(_ offset: CGPoint, for insets: UIEdgeInsets,
                                     zoomScale: CGFloat) -> CGPoint {
        let docSize = documentLayout.contentSize
        let scaledHeight = docSize.height * zoomScale
        let minY = -insets.top
        let maxY = max(minY, scaledHeight + insets.bottom - canvasRect.height)
        let clampedY = min(maxY, max(minY, offset.y))
        let hRange = horizontalOffsetRange(forVerticalOffset: clampedY, zoomScale: zoomScale)
        let clampedX = min(hRange.maxX, max(hRange.minX, offset.x))
        return CGPoint(x: clampedX, y: clampedY)
    }

    func pruneInactiveFingerTouches() {
        fingers = fingers.filter { $0.key.phase != .ended && $0.key.phase != .cancelled }
        fingerDown = fingerDown.filter { $0.key.phase != .ended && $0.key.phase != .cancelled }
        if !fingerScrollView.isTracking && !ownedNavigationActive && !fingerScrollView.isDragging &&
           !fingerScrollView.isZooming {
            fingers.removeAll()
            fingerDown.removeAll()
        }
    }

    /// V121: True while UIScrollView owns the motion — a gesture, its deceleration, a pinch, the
    /// zoom bounce, or a programmatic `setContentOffset(animated:)` page jump.
    ///
    /// Its only job is to keep us out of the way: while this is true, the settle must not touch
    /// `contentInset` or `contentOffset`, because that is what produced the second slide-back on
    /// top of UIKit's own spring. The layer-animation keys are checked as well, because
    /// `isTracking`/`isDecelerating` are already `false` while the release spring is still running.
    var nativeScrollMotionIsRunning: Bool {
        if ownedNavigationActive { return true }
        if fingerScrollView.isTracking || fingerScrollView.isDragging ||
           fingerScrollView.isDecelerating || fingerScrollView.isZooming ||
           fingerScrollView.isZoomBouncing || isAnimatingPageJump {
            return true
        }
        let offset = fingerScrollView.contentOffset
        guard offset.x.isFinite, offset.y.isFinite else { return true }
        for key in ["bounds", "bounds.origin", "bounds.size", "position", "transform"] {
            if fingerScrollView.layer.animation(forKey: key) != nil { return true }
            if fingerScrollContent.layer.animation(forKey: key) != nil { return true }
        }
        return false
    }

    /// V121: Settling after a gesture is now genuinely trivial.
    ///
    /// Because `restingFingerScrollViewInsets` no longer depends on the scroll position or on the
    /// pages in view, releasing a pinch needs no inset change at all in the normal case — there is
    /// nothing to correct and therefore nothing that can animate on top of UIScrollView's own
    /// spring. Only two real cases remain: the keyboard height changed, or the sheet is genuinely
    /// outside its legal offset. Both are applied instantly inside one transaction with CA actions
    /// disabled, so no second motion is ever produced.
    func scheduleFingerInsetSettleRetry() {
        guard fingerInsetSettleRetry == nil,
              fingerInsetSettleRetryCount < 40 else { return }
        fingerInsetSettleRetryCount += 1
        fingerInsetSettleRetry = Timer.scheduledTimer(
            withTimeInterval: 0.05, repeats: false
        ) { [weak self] _ in
            guard let self else { return }
            self.fingerInsetSettleRetry = nil
            guard self.needsFingerInsetSettle else { return }
            self.settleFingerScrollViewInsets(animated: true)
        }
    }

    func settleFingerScrollViewInsets(animated: Bool) {
        guard pageSize.width > 0, canvasRect.width > 0 else { return }
        guard !nativeScrollMotionIsRunning,
              !fingerScrollView.isZoomBouncing,
              !isOverscrollOutOfRange,
              !paperMotionOwnsConsumers else {
            needsFingerInsetSettle = true
            scheduleFingerInsetSettleRetry()
            return
        }
        needsFingerInsetSettle = false
        fingerInsetSettleRetryCount = 0
        let currentZoom = min(max(effectiveMinimumZoom, fingerScrollView.zoomScale), effectiveMaximumZoom)
        let currentOffset = fingerScrollView.contentOffset
        let targetInsets = restingFingerScrollViewInsets(for: currentZoom,
                                                         verticalOffset: currentOffset.y)
        let targetOffset = clampedFingerOffset(currentOffset, for: targetInsets,
                                               zoomScale: currentZoom)
        let insetsChanged = fingerScrollView.contentInset != targetInsets
        let offsetNeedsSpring = hypot(targetOffset.x - currentOffset.x,
                                      targetOffset.y - currentOffset.y) > 0.5
        guard insetsChanged || offsetNeedsSpring else {
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
            return
        }
        let targetFrame = pageFrame(forScrollOffset: targetOffset,
                                    zoomScale: currentZoom)
        guard animated && offsetNeedsSpring else {
            // Inset and offset are committed together, with actions disabled,
            // so UIKit cannot auto-animate the offset on its own schedule.
            syncingFingerScrollView = true
            UIView.performWithoutAnimation {
                fingerScrollView.contentInset = targetInsets
                fingerScrollView.contentOffset = targetOffset
            }
            syncingFingerScrollView = false
            settlingFingerScrollInsets = false
            paperMotion.setCurrent(targetFrame, notify: false)
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
            restoreSelectionAfterNavigationIfSettled()
            return
        }

        // V136: one motion owner. The native scroll view and the coherent
        // paper rectangle are animated in the SAME UIView animation block;
        // there is no second inset spring and no destination-value setup
        // callback. Consumers follow the interpolated frame.
        stopMetalPresentationTracking()
        metalCompositingNavigation = false
        paperMotion.cancel()
        paperMotion.setCurrent(livePageScreenFrame(), notify: false)
        paperMotionOwnsConsumers = true
        settlingFingerScrollInsets = true
        syncingFingerScrollView = true
        UIView.performWithoutAnimation {
            fingerScrollView.contentInset = targetInsets
            fingerScrollView.contentOffset = currentOffset
        }
        syncingFingerScrollView = false
        // V157 (P1): faster settle (0.34 -> 0.22) — the limits pull back quicker.
        // V159 (P1): even quicker (0.22 -> 0.17) per the explicit user request.
        paperMotion.animate(to: targetFrame, duration: 0.17, beforeWrite: {
            self.fingerScrollView.contentOffset = targetOffset
        })
    }


    /// V131: The document rectangle in THIS view's coordinates, derived from the scroll
    /// state itself instead of from the content view's frame.
    ///
    /// `scrollViewDidScroll` / `scrollViewDidZoom` run BEFORE UIKit has moved the
    /// content layer to the new offset/zoom. Reading `fingerScrollContent.frame` (or
    /// converting it) therefore still describes the PREVIOUS frame, while
    /// `contentOffset` and `zoomScale` already hold the new state. Every content
    /// layer rendered from that frame was one scroll step behind the paper, on every
    /// gesture, at every zoom level, regardless of how much ink was on the page.
    ///
    /// The mapping is the exact inverse of the one `syncFingerScrollViewGeometry`
    /// already uses:
    ///     documentFrame.origin = canvasRect.origin - contentOffset
    ///     documentFrame.size   = documentLayout.contentSize * zoomScale
    func liveDocumentScreenFrame(from scrollView: UIScrollView) -> CGRect {
        let docSize = documentLayout.contentSize
        let liveZoom = max(0.05, scrollView.zoomScale)
        let offset = scrollView.contentOffset
        return CGRect(x: canvasRect.minX - offset.x,
                      y: canvasRect.minY - offset.y,
                      width: docSize.width * liveZoom,
                      height: docSize.height * liveZoom)
    }

    func adoptFingerScrollViewState(_ scrollView: UIScrollView,
                                            allowsHighResolutionRefresh: Bool? = nil) {
        guard !syncingFingerScrollView, scrollView === fingerScrollView,
              pageSize.width > 0, canvasRect.width > 0,
              scrollView.zoomScale.isFinite,
              scrollView.contentOffset.x.isFinite,
              scrollView.contentOffset.y.isFinite else { return }
        let docScreenFrame = liveDocumentScreenFrame(from: scrollView)
        guard docScreenFrame.width > 0, docScreenFrame.height > 0,
              docScreenFrame.minX.isFinite, docScreenFrame.minY.isFinite else { return }
        // V138: remember the elastic part of the live gesture. Once the
        // fingers lift, UIKit may expose only the clamped destination, so the
        // release path needs this fact from the last fingers-down frame.
        if isFingerDrivingScrollView,
           isOverscrollOutOfRange || scrollView.isZoomBouncing {
            // Sticky for this gesture: UIKit may clamp zoomScale/contentOffset
            // in the final fingers-down callback, so the release path must not
            // lose the fact that the user actually crossed a limit. Only a
            // real finger may arm this; otherwise the automatic bounce could
            // re-arm itself after `finishNativePaperMotion()` cleared it.
            fingerGestureExceededLimits = true
        }
        // V137: while native CA motion (rubber band / zoom bounce) or an
        // app-driven coordinator animation owns the visible paper, scroll
        // callbacks carry the destination state. They must not push it into
        // ink/overlays; the presentation follower / coordinator publishes the
        // interpolated frame instead.
        if paperMotionOwnsConsumers || nativePaperMotionActive { return }
        // V137: while the finger owns the scroll view, contentOffset/zoomScale
        // are the live on-screen state even beyond the legal limits. Keep the
        // model coherent so Zoom View/page logic never sees a frozen frame.
        // Only freeze the model while Core Animation owns a release motion,
        // where the scroll values already describe the clamped destination.
        let nativeReleaseOwnsModel = isNativeReleaseMotion
        if metalPresTrackDisplayLink == nil, !nativeReleaseOwnsModel {
            syncingFingerScrollView = true
            let docContentW = max(1, documentLayout.contentSize.width)
            zoom = max(0.05, docScreenFrame.width / docContentW)
            pan = CGPoint(x: docScreenFrame.midX - canvasRect.midX,
                          y: docScreenFrame.midY - canvasRect.midY)
            syncingFingerScrollView = false
        }
        // V116 (#1): Lasso outlines/handles follow the elastically animating sheet.
        // The coordinator returns earlier during CA-owned bounce/settle motion,
        // so this preserves V134's presentation-following scroll rubber-band.
        let activeScreenFrame = presentationAwarePageFrame()
        // Keep the coordinator's idle snapshot coherent for the ordinary
        // finger path (which remains V134's affine-composited path).
        if !paperMotion.isAnimating {
            paperMotion.setCurrent(activeScreenFrame, notify: false)
        }
        let refreshAllowed = allowsHighResolutionRefresh ?? canBakeInkTilesWhileIdle
        if isMetalEngineActive {
            // V133 — NATIVE COMPOSITING DURING FINGER NAVIGATION.
            //
            // The Metal canvas is a screen-space sibling of the scroll view. During
            // a drag/pinch we do NOT present a new drawable per callback: the
            // already-rendered layer is affine-transformed onto the live paper rect
            // in the same Core Animation transaction that moves the paper. The
            // drawable, `contentsScale`, and the Metal scene stay untouched.
            //
            // The CADisplayLink follower remains only for CA-owned motion (zoom
            // bounce, inset settle, page jumps), where it is the proven mechanism.
            if metalPresTrackDisplayLink != nil {
                // The bounce/settle follower owns this frame.
            } else if isFingerNavigationActive || ownedGlideLink != nil {
                metalCompositingNavigation = true
                updateMetalNavigationTransform()
            } else if metalCompositingNavigation {
                finishMetalCompositingNavigation()
            } else {
                syncMetalCanvasGeometry(syncWithTransaction: true)
            }
        }
        if pencilKitProjection.superview != nil {
            pencilKitProjection.setPageFrame(activeScreenFrame, viewport: canvasRect,
                allowsHighResolutionRefresh: refreshAllowed)
            if !isMetalEngineActive && !desiredLiveOverlayLayers().isEmpty {
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
            }
        }
        updateVisiblePassivePages(forceRefresh: false)
        updateLaserVisibleRegion()
        syncRulerOverlayGeometry()
        // V105 (#12) / V106 (#7): Keep active Lasso / Resize / Table outline locked to `pageFrame` at 120 Hz
        // during 2-finger zoom & pan with zero flicker, keeping slid divider dots below top bars!
        if !selectedIDs.isEmpty || lassoPoints.count >= 2 {
            selectionOverlay.paper = activeScreenFrame
            selectionOverlay.visibleViewport = effectiveTableVisibleViewport
            if !selectionOverlay.isHidden {
                selectionOverlay.setNeedsDisplay()
            }
            if !selectionHiddenForNavigation {
                layoutSelectionControls()
            }
        }
        if hoverActive { updateHoverCursor(updateLaser: false) }
        if editingTextStrokeID != nil { layoutActiveTextEditor() }
        // V111: Avoid redundant 120 Hz `updateSelectionOverlay()` when selection UI is hidden
        // for navigation or already updated above via `selectionOverlay.paper`/`layoutSelectionControls()`.
        if !selectedIDs.isEmpty && !selectionHiddenForNavigation {
            updateSelectionOverlay()
        }
    }

    // MARK: - V161 main system: THE one paper anchor

    /// V161: true until the full anchor chain has succeeded at least once.
    /// Replaces the V157/V159 `coldStartAnchorDone`/`coldStartAnchorInFlight`
    /// pair with ONE pending flag and ONE retry gate. Every consumer funnels
    /// through `anchorPaperModelCanonical` — there is no second anchor
    /// implementation and no silent exception path that can stay unanchored
    /// forever ("erst nach dem ersten Strich funktioniert alles" is over).

    /// THE canonical anchor chain — the exact sequence every proven path
    /// (layout pass, stroke commit, gesture end) runs, consolidated into ONE
    /// function: geometry sync → resting-inset settle → publish the live page
    /// frame to `paperMotion` + the Metal base drawable → adopt the scroll
    /// state. Returns true only when the WHOLE chain succeeded; the pending
    /// flag flips off exclusively here, so a partial chain can never mark the
    /// model anchored. `allowInsetSettle: false` is used at gesture entry,
    /// where a drag already owns the offset and nothing may move under the
    /// finger.
    @discardableResult
    func anchorPaperModelCanonical(allowInsetSettle: Bool = true) -> Bool {
        guard pageSize.width > 1, pageSize.height > 1,
              canvasRect.width > 1, canvasRect.height > 1,
              window != nil else { return false }
        syncFingerScrollViewGeometry()
        fingerScrollView.layoutIfNeeded()
        let gestureOwnsOffset = fingerScrollView.isDragging ||
            fingerScrollView.isZooming || fingerScrollView.isDecelerating
        if allowInsetSettle, !gestureOwnsOffset {
            settleFingerScrollViewInsets(animated: false)
            fingerScrollView.layoutIfNeeded()
        }
        let frame = livePageScreenFrame()
        guard frame.width > 1, frame.height > 1,
              frame.minX.isFinite, frame.minY.isFinite else { return false }
        paperMotion.setCurrent(frame, notify: false)
        if isMetalEngineActive {
            renderMetalPageRectInSelf(frame, syncWithTransaction: true)
        }
        adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
        paperModelAnchorPending = false
        return true
    }

    /// Gesture entry (owned pan AND owned pinch, both via
    /// `beginOwnedNavigation`): no gesture may start on an unanchored model.
    /// Runs the canonical chain SYNCHRONOUSLY — the inset settle is skipped
    /// while the gesture already owns the offset, so nothing jumps; the
    /// anchor only publishes the live geometry to `paperMotion`, the Metal
    /// base drawable and the model consumers BEFORE the first owned frame is
    /// computed. That removes the cold-start "springt extrem schnell zurück /
    /// wird nicht abgefedert": the first owned pan already has a real anchor.
    func anchorPaperModelForGestureIfNeeded() {
        guard paperModelAnchorPending else { return }
        _ = anchorPaperModelCanonical(allowInsetSettle: false)
        if paperModelAnchorPending { schedulePaperModelAnchorRetry() }
    }

    /// Idle/cold-start entry (layout pass): the FULL chain including the
    /// resting-inset settle. Every bail re-arms the one retry gate — the
    /// anchor can no longer vanish silently.
    func anchorPaperModelAtIdleIfNeeded() {
        guard paperModelAnchorPending else { return }
        guard !ownedNavigationActive,
              !fingerScrollView.isDragging, !fingerScrollView.isZooming,
              !fingerScrollView.isDecelerating else {
            schedulePaperModelAnchorRetry()
            return
        }
        if anchorPaperModelCanonical() { return }
        schedulePaperModelAnchorRetry()
    }

    func schedulePaperModelAnchorRetry() {
        guard paperModelAnchorPending, !paperModelAnchorRetryScheduled else { return }
        paperModelAnchorRetryScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.paperModelAnchorRetryScheduled = false
            self.anchorPaperModelAtIdleIfNeeded()
        }
    }

    // V142: UIScrollView is only a viewport. Gesture state, inertia and the
    // elastic return all use this single model, so paper and ink get the same
    // offset/zoom in the same transaction. The curves are approximations, not
    // a claim about UIKit's private spring implementation.
    func stopOwnedGlide() {
        ownedGlideLink?.invalidate()
        ownedGlideLink = nil
        isPageJumpGlideLocked = false
        isZoomVisibilityGlide = false
    }

    /// V163 / V164: Unified smooth programmatic scroll glide using the exact same
    /// `applyOwnedFrame` pipeline as interactive pan/zoom — zero UIKit
    /// `contentOffset` + `PaperMotionCoordinator` dual-animation fights.
    func startOwnedGlide(toOffset target: CGPoint, zoom: CGFloat, duration: TimeInterval = 0.26) {
        stopOwnedMotion()
        stopOwnedGlide()
        cancelPaperMotionForGesture()
        nativePaperMotionActive = false
        paperMotionOwnsConsumers = false
        settlingFingerScrollInsets = false
        isAnimatingPageJump = false
        stopMetalPresentationTracking()
        metalCompositingNavigation = true
        if !selectedIDs.isEmpty { setSelectionHiddenForNavigation(true) }

        ownedGlideStartOffset = fingerScrollView.contentOffset
        ownedGlideTargetOffset = target
        ownedGlideStartZoom = max(0.15, fingerScrollView.zoomScale)
        ownedGlideTargetZoom = zoom
        ownedGlideStartTime = 0
        ownedGlideDuration = max(0.12, duration)

        let link = CADisplayLink(target: self, selector: #selector(stepOwnedGlide(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        ownedGlideLink = link
    }

    @objc func stepOwnedGlide(_ link: CADisplayLink) {
        let userAborted = isZoomVisibilityGlide
            ? (fingerScrollView.isDragging || fingerScrollView.isZooming ||
               (ownedNavigationActive && !isZoomAreaDrawing && !zoomNavigationPencilLocked))
            : (ownedNavigationActive || fingerScrollView.isDragging || fingerScrollView.isZooming)
        guard !userAborted else {
            stopOwnedGlide()
            return
        }
        if ownedGlideStartTime == 0 {
            ownedGlideStartTime = link.timestamp
        }
        let elapsed = link.timestamp - ownedGlideStartTime
        let rawT = min(1.0, max(0.0, elapsed / ownedGlideDuration))
        // Smoothstep ease-in-out
        let eased = CGFloat(rawT * rawT * (3.0 - 2.0 * rawT))
        let cur = CGPoint(
            x: ownedGlideStartOffset.x + (ownedGlideTargetOffset.x - ownedGlideStartOffset.x) * eased,
            y: ownedGlideStartOffset.y + (ownedGlideTargetOffset.y - ownedGlideStartOffset.y) * eased)
        let curZ = ownedGlideStartZoom + (ownedGlideTargetZoom - ownedGlideStartZoom) * eased
        applyOwnedFrame(offset: cur, zoom: curZ)
        if rawT >= 1.0 {
            stopOwnedGlide()
            if !fingerScrollView.clipsToBounds {
                fingerScrollView.clipsToBounds = true
            }
            // Clear affine compositing transform BEFORE `layoutMetalCanvasHost()`
            // so `metalClipView.frame` & `metalCanvasView.frame` resize to final `canvasRect`,
            // then render Metal cleanly in the final resting geometry.
            metalCompositingNavigation = false
            if metalCanvasView.transform != .identity {
                setMetalCanvasTransform(.identity)
            }
            layoutMetalCanvasHost()
            settleFingerScrollViewInsets(animated: false)
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
            restoreSelectionAfterNavigationIfSettled()
            // V164: While Zoom View is active, do not bounce activePageIndex away
            // from the page the user is actively writing on in the Zoom Area.
            if !isZoomViewActive {
                activateCenteredVisiblePageIfIdle()
            }
            scheduleIdleHighResFocusSync(delay: 0.06)
        }
    }

    func ownedLimits(_ z: CGFloat, _ offset: CGPoint) -> CGPoint {
        let insets = restingFingerScrollViewInsets(for: z, verticalOffset: offset.y)
        return clampedFingerOffset(offset, for: insets, zoomScale: z)
    }

    func ownedRubber(_ value: CGFloat, target: CGFloat, dimension: CGFloat) -> CGFloat {
        let excess = value - target
        let d = max(1, dimension)
        return target + excess * 0.55 * d / (d + 0.55 * abs(excess))
    }

    func ownedUnrubber(_ value: CGFloat, target: CGFloat, dimension: CGFloat) -> CGFloat {
        let d = max(1, dimension)
        let excess = value - target
        let magnitude = min(abs(excess), d * 0.999)
        return target + (excess < 0 ? -1 : 1) * magnitude * d / (0.55 * (d - magnitude))
    }

    func ownedRubberVelocity(_ velocity: CGFloat, raw: CGFloat,
                                     target: CGFloat, dimension: CGFloat) -> CGFloat {
        let excess = abs(raw - target)
        guard excess > 0.0001 else { return velocity }
        let d = max(1, dimension)
        let denominator = 1 + 0.55 * excess / d
        return velocity * 0.55 / (denominator * denominator)
    }

    func ownedRebasePan() {
        let current = fingerScrollView.contentOffset
        let limit = ownedLimits(fingerScrollView.zoomScale, current)
        ownedRawOffset = CGPoint(
            x: ownedUnrubber(current.x, target: limit.x, dimension: canvasRect.width),
            y: ownedUnrubber(current.y, target: limit.y, dimension: canvasRect.height))
        ownedPan?.setTranslation(.zero, in: self)
    }

    func beginOwnedNavigation() {
        guard !isPageJumpGlideLocked else { return }
        if penPanel != nil || openPopover != nil || preparedPanelKind != nil ||
           arrowheadBarPopover != nil || activeSelectionSubmenuView != nil ||
           (isSidebarOpen && sidebarPresentedAsSheet) {
            dismissAllOpenPopovers(animated: true, restorePreparedTool: true)
        }
        stopOwnedGlide()
        ownedMotionLink?.invalidate()
        ownedMotionLink = nil
        ownedMotionLastTime = 0
        ownedVelocity = .zero
        ownedZoomVelocity = 0
        if !ownedNavigationActive {
            if isZoomViewActive, zoomAreaSettleLink != nil {
                stopZoomAreaSettle()
                let bx = zoomDocBoundsX
                zoomViewState.clamp(aspect: zoomAreaAspect, docHeightNorm: zoomDocHeightNorm,
                                    docMinX: bx.minX, docMaxX: bx.maxX,
                                    maxWidthNorm: zoomMaxPageWidthNorm)
                syncZoomOverviewOverlay()
                syncZoomAreaProjection(forceCommitted: false, allowsHighResolutionRefresh: false)
            }
            layoutIfNeeded()
            fingerScrollView.layoutIfNeeded()
            // V163: Only run cold-start anchor when the scroll geometry has not been
            // positioned yet — never overwrite an already live scroll state mid-session.
            if paperModelAnchorPending && lastFingerContentSize == .zero {
                anchorPaperModelForGestureIfNeeded()
            } else {
                paperModelAnchorPending = false
            }
            cancelPaperMotionForGesture()
            nativePaperMotionActive = false
            paperMotionOwnsConsumers = false
            settlingFingerScrollInsets = false
            isAnimatingPageJump = false
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: false)
            if isMetalEngineActive { renderMetalPageRectInSelf(livePageScreenFrame(), syncWithTransaction: true) }
            fingerInsetSettleRetry?.invalidate()
            fingerInsetSettleRetry = nil
            idleHighResFocusTimer?.invalidate()
            fingerHoldTimer?.invalidate()
            fingerGestureExceededLimits = false
            stopMetalPresentationTracking()
            ownedNavigationActive = true
            metalCompositingNavigation = true
            if !selectedIDs.isEmpty { setSelectionHiddenForNavigation(true) }
        }
        ownedRebasePan()
    }

    func applyOwnedFrame(offset: CGPoint, zoom scale: CGFloat) {
        guard offset.x.isFinite, offset.y.isFinite, scale.isFinite, scale > 0 else { return }
        ownedApplyingFrame = true
        syncingFingerScrollView = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        UIView.performWithoutAnimation {
            if abs(fingerScrollView.zoomScale - scale) > 0.000001 {
                fingerScrollView.zoomScale = scale
            }
            fingerScrollView.contentOffset = offset
        }
        syncingFingerScrollView = false
        ownedApplyingFrame = false
        adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: false)
        // V155 (P5): owned pans bypass `scrollViewDidScroll` (the frame is
        // applied with actions disabled), so the live focus switch needs its
        // own call here — same guards, same hysteresis. Skip mid-stroke in Zoom Area
        // so overview auto-scroll never steals activePageIndex mid-stroke.
        if !isZoomAreaDrawing {
            updateActivePageFocusDuringScroll()
        }
        if isZoomViewActive { syncZoomOverviewOverlay() }
        CATransaction.commit()
    }

    @objc func handleOwnedPan(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            if let pinch = ownedPinch, pinch.state != .began && pinch.state != .changed {
                ownedHasPinchAnchor = false
            }
            ownedPanTouchCount = gesture.numberOfTouches
            beginOwnedNavigation()
        case .changed:
            guard ownedNavigationActive else { return }
            if let pinch = ownedPinch, pinch.state == .began || pinch.state == .changed {
                ownedPanTouchCount = gesture.numberOfTouches
                gesture.setTranslation(.zero, in: self)
                return
            }
            // V163: Lifting or adding a finger shifts UIPanGestureRecognizer's centroid
            // instantaneously by half the finger spread; rebase cleanly so the page never jumps.
            if gesture.numberOfTouches != ownedPanTouchCount {
                ownedPanTouchCount = gesture.numberOfTouches
                gesture.setTranslation(.zero, in: self)
                ownedRebasePan()
                return
            }
            let delta = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            let z = fingerScrollView.zoomScale
            let prevOffset = fingerScrollView.contentOffset
            let prevLimit = ownedLimits(z, prevOffset)
            // V163: Only accumulate raw overscroll when actually past a limit;
            // if a moving limit caught up or the finger reverses inward, keep raw anchored.
            if abs(prevOffset.x - prevLimit.x) < 0.25 && abs(ownedRawOffset.x - prevLimit.x) > 0.25 {
                ownedRawOffset.x = prevOffset.x
            }
            if abs(prevOffset.y - prevLimit.y) < 0.25 && abs(ownedRawOffset.y - prevLimit.y) > 0.25 {
                ownedRawOffset.y = prevOffset.y
            }
            ownedRawOffset.x -= delta.x
            ownedRawOffset.y -= delta.y
            let limit = ownedLimits(z, ownedRawOffset)
            applyOwnedFrame(offset: CGPoint(
                x: ownedRubber(ownedRawOffset.x, target: limit.x, dimension: canvasRect.width),
                y: ownedRubber(ownedRawOffset.y, target: limit.y, dimension: canvasRect.height)), zoom: z)
            if abs(ownedRawOffset.x - limit.x) > 0.5 ||
                abs(ownedRawOffset.y - limit.y) > 0.5 {
                fingerGestureExceededLimits = true
            }
        case .ended, .cancelled, .failed:
            guard ownedNavigationActive, !isPencilCanvasLocked, zoomAreaGestureRect == nil else { return }
            if let pinch = ownedPinch,
               (pinch.state == .began || pinch.state == .changed),
               pinch.numberOfTouches >= 2 { return }
            let z = max(0.05, fingerScrollView.zoomScale)
            let minZ = effectiveMinimumZoom
            if !ownedHasPinchAnchor && (z < minZ - 0.0005 || z > effectiveMaximumZoom + 0.0005) {
                let pt = gesture.location(in: self)
                let local = (pt.x.isFinite && pt.y.isFinite && bounds.contains(pt))
                    ? CGPoint(x: pt.x - canvasRect.minX, y: pt.y - canvasRect.minY)
                    : CGPoint(x: canvasRect.width * 0.5, y: canvasRect.height * 0.5)
                let off = fingerScrollView.contentOffset
                ownedPinchAnchorDocument = CGPoint(x: (off.x + local.x) / z, y: (off.y + local.y) / z)
                ownedHasPinchAnchor = true
            }
            let v = gesture.velocity(in: self)
            let limit = ownedLimits(fingerScrollView.zoomScale, ownedRawOffset)
            ownedVelocity = gesture.state == .ended ? CGPoint(
                x: ownedRubberVelocity(-v.x, raw: ownedRawOffset.x,
                                       target: limit.x, dimension: canvasRect.width),
                y: ownedRubberVelocity(-v.y, raw: ownedRawOffset.y,
                                       target: limit.y, dimension: canvasRect.height)) : .zero
            startOwnedMotion()
        default: break
        }
    }

    func rebaseOwnedPinch(_ gesture: UIPinchGestureRecognizer) {
        ownedPinchStartZoom = unRubberBandZoom(fingerScrollView.zoomScale) / max(0.001, gesture.scale)
        let point = gesture.location(in: self)
        let local = CGPoint(x: point.x - canvasRect.minX, y: point.y - canvasRect.minY)
        let offset = fingerScrollView.contentOffset
        let z = max(0.05, fingerScrollView.zoomScale)
        ownedPinchAnchorDocument = CGPoint(x: (offset.x + local.x) / z,
                                           y: (offset.y + local.y) / z)
        ownedPinchTouchCount = gesture.numberOfTouches
        ownedHasPinchAnchor = true
    }

    func ownedPinchOffset(anchor: CGPoint, center: CGPoint, zoom: CGFloat) -> CGPoint {
        CGPoint(x: anchor.x * zoom - center.x, y: anchor.y * zoom - center.y)
    }

    @objc func handleOwnedPinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            beginOwnedNavigation()
            rebaseOwnedPinch(gesture)
        case .changed:
            guard ownedNavigationActive else { return }
            // UIKit may change the centroid when a third finger joins or one
            // lifts. Re-anchor to the visible frame before using the new set.
            if gesture.numberOfTouches != ownedPinchTouchCount {
                rebaseOwnedPinch(gesture)
            }
            let point = gesture.location(in: self)
            let local = CGPoint(x: point.x - canvasRect.minX, y: point.y - canvasRect.minY)
            let minZ = effectiveMinimumZoom
            let z = max(0.15, min(fingerScrollView.maximumZoomScale,
                                  rubberBandZoom(ownedPinchStartZoom * gesture.scale)))
            let raw = ownedPinchOffset(anchor: ownedPinchAnchorDocument, center: local, zoom: z)
            // During a pinch the centroid is the authority, not a moving edge.
            // Recompressing this offset on every zoom frame shifts the page even
            // when the fingers stay still; settle excess only after release.
            applyOwnedFrame(offset: raw, zoom: z)
            if z >= minZ - 0.0005 {
                updateZoomOutFloorRatchet(forSettledOrRisingZoom: z)
            }
            if z < minZ - 0.0005 || z > effectiveMaximumZoom + 0.0005 {
                fingerGestureExceededLimits = true
            }
        case .ended, .cancelled, .failed:
            guard ownedNavigationActive, !isPencilCanvasLocked, zoomAreaGestureRect == nil else { return }
            if let pan = ownedPan,
               (pan.state == .began || pan.state == .changed),
               pan.numberOfTouches > 0 {
                ownedHasPinchAnchor = false
                ownedRebasePan()
                return
            }
            ownedVelocity = .zero
            // Only carry zoom velocity into an actual over-limit bounce. Inside
            // the legal range the fingers' last visible zoom is the destination.
            let actualZoom = fingerScrollView.zoomScale
            let rawZoom = ownedPinchStartZoom * gesture.scale
            let rawVelocity = gesture.velocity * ownedPinchStartZoom
            let minZ = effectiveMinimumZoom
            if gesture.state == .ended && (actualZoom < minZ || actualZoom > effectiveMaximumZoom) {
                let resistance: CGFloat = actualZoom < minZ ? max(0.08, minZ * 0.28) : max(0.28, effectiveMaximumZoom * 0.30)
                let boundary: CGFloat = actualZoom < minZ ? minZ : effectiveMaximumZoom
                let excess = abs(rawZoom - boundary)
                let derivative = resistance * resistance / ((resistance + excess) * (resistance + excess))
                ownedZoomVelocity = min(2, max(-2, rawVelocity * derivative))
            } else {
                ownedZoomVelocity = 0
            }
            startOwnedMotion()
        default: break
        }
    }

    func stopOwnedMotion() {
        ownedMotionLink?.invalidate()
        ownedMotionLink = nil
        ownedMotionLastTime = 0
        ownedNavigationActive = false
        ownedElasticPencilReturn = false
        fingerGestureExceededLimits = false
        ownedHasPinchAnchor = false
        ownedPinchTouchCount = 0
        ownedVelocity = .zero
        ownedZoomVelocity = 0
    }

    func startOwnedMotion() {
        ownedMotionLink?.invalidate()
        // V159 (P4): the zoom LIMITS are the app's comfort bounds — 1 below
        // and `effectiveMaximumZoom` above (`rubberBandZoom` softens around
        // exactly that range; `minimumZoomScale` 0.5 is only the UIKit hard
        // stop). Releasing beyond a limit always targets the limit, and the
        // step below now pulls back with the STRONG over-limit omega — the
        // old spring (14) was too weak to feel ("Zoom-Limits ziehen nicht
        // zurück"), not the target wrong.
        ownedTargetZoom = min(effectiveMaximumZoom,
                              max(effectiveMinimumZoom, fingerScrollView.zoomScale))
        ownedMotionLastTime = 0
        let link = CADisplayLink(target: self, selector: #selector(stepOwnedMotion(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        ownedMotionLink = link
    }

    // Analytic critically damped spring: position and velocity remain
    // continuous, and the result is independent of 60/120 Hz step size.
    func ownedSpring(_ value: inout CGFloat, velocity: inout CGFloat,
                             target: CGFloat, dt: CGFloat,
                             omega: CGFloat = 17) {
        // V154 (P1): The return from an over-limit stretch now uses a much
        // gentler critically-damped spring (omega 6.5 for the offset axes).
        // With omega 14 the initial acceleration was omega²·x = 196·x — from
        // the large comfort-margin overshoot at the document start that is a
        // violent SNAP ("das Papier springt zurück statt zu gleiten"). At
        // omega 6.5 the same overshoot decays as a smooth, velocity-continuous
        // glide back to the limit. The zoom spring keeps its original stiffness.
        let x = value - target
        let c = velocity + omega * x
        let decay = CGFloat(exp(Double(-omega * dt)))
        value = target + (x + c * dt) * decay
        velocity = (velocity - omega * c * dt) * decay
    }

    /// V154 (P1): stiffness of the over-limit return spring. 14 was a violent
    /// snap from large comfort-margin overshoots; 6.5 glided back too slowly.
    /// V159 (P1): the user asked for the STRONGEST pull-back ("MAXH ... dass
    /// sie staerker zurueckziehen") — 15 is still critically damped (no
    /// overshoot, velocity-continuous), it simply returns ~2.3x faster than
    /// the original 6.5 and ~36 % faster than 11.
    /// V157 (P1): the user explicitly wants the limits to PULL BACK FASTER
    /// ("generell die Verschiebe- und Zoom-Limits schneller zurückziehen") —
    /// 11 is still critically damped (no overshoot, velocity-continuous) but
    /// returns ~70 % faster than 6.5. The zoom spring keeps its 14.
    /// V161: declared INSIDE the physics-contract region (between
    /// `ownedSpring` and `stepOwnedMotion`) so BOTH scroll-physics contract
    /// scripts extract it together with the functions that use it. As long as
    /// it sat before `ownedSpring`, the step harness referenced an
    /// out-of-region symbol — "Run owned scroll physics contracts" has been
    /// red since V157 because of exactly this.
    static let ownedOverLimitReturnOmega: CGFloat = 15

    @objc func stepOwnedMotion(_ link: CADisplayLink) {
        guard ownedNavigationActive, (!isPencilCanvasLocked || ownedElasticPencilReturn), !externalDropActive else {
            stopOwnedMotion()
            return
        }
        let dt = CGFloat(ownedMotionLastTime == 0 ? 1.0 / 60.0 :
            min(0.05, max(0.001, link.timestamp - ownedMotionLastTime)))
        ownedMotionLastTime = link.timestamp
        var z = fingerScrollView.zoomScale
        var offset = fingerScrollView.contentOffset
        // V159 (P4): one zoom limit pair — 1 below, `effectiveMaximumZoom`
        // above. Beyond EITHER bound the return uses the strongest critically
        // damped omega (user: "MAXH ... stärker zurückziehen"); an in-range
        // settle keeps the softer 17. The native zoom bounce never fought this
        // spring any more (the native pinch recognizers stay disabled — the
        // owned system is the single owner), so the release cannot flicker.
        let minZ = effectiveMinimumZoom
        let targetZoom = min(effectiveMaximumZoom, max(minZ, ownedTargetZoom))
        let zoomOutOfRange = z < minZ - 0.0005 || z > effectiveMaximumZoom + 0.0005
        if abs(z - targetZoom) > 0.00001 || abs(ownedZoomVelocity) > 0.001 {
            let oldZ = z
            let zoomOmega = zoomOutOfRange ? CGFloat(19) : CGFloat(17)
            ownedSpring(&z, velocity: &ownedZoomVelocity, target: targetZoom, dt: dt,
                        omega: zoomOmega)
            z = max(0.15, min(fingerScrollView.maximumZoomScale, z))
            if ownedHasPinchAnchor {
                offset.x += ownedPinchAnchorDocument.x * (z - oldZ)
                offset.y += ownedPinchAnchorDocument.y * (z - oldZ)
            }
        }
        let target = ownedLimits(z, offset)
        // User-requested higher friction: shorter travel after letting go.
        let decelerationRate = 0.9965
        let decay = CGFloat(pow(decelerationRate, Double(dt) * 1000))
        let k = CGFloat(-1000 * log(decelerationRate))
        if abs(offset.x - target.x) > 0.001 {
            ownedSpring(&offset.x, velocity: &ownedVelocity.x, target: target.x, dt: dt,
                        omega: Self.ownedOverLimitReturnOmega)
        } else if isPencilCanvasLocked {
            ownedVelocity.x = 0
        } else {
            offset.x += ownedVelocity.x * (1 - decay) / k
            ownedVelocity.x *= decay
        }
        if abs(offset.y - target.y) > 0.001 {
            ownedSpring(&offset.y, velocity: &ownedVelocity.y, target: target.y, dt: dt,
                        omega: Self.ownedOverLimitReturnOmega)
        } else if isPencilCanvasLocked {
            ownedVelocity.y = 0
        } else {
            offset.y += ownedVelocity.y * (1 - decay) / k
            ownedVelocity.y *= decay
        }
        let final = ownedLimits(z, offset)
        let done = abs(z - targetZoom) < 0.0003 && abs(ownedZoomVelocity) < 0.01 &&
            hypot(offset.x - final.x, offset.y - final.y) < 0.2 &&
            hypot(ownedVelocity.x, ownedVelocity.y) < 5
        if done { z = targetZoom; offset = ownedLimits(z, offset) }
        applyOwnedFrame(offset: offset, zoom: z)
        if done {
            stopOwnedMotion()
            finishMetalCompositingNavigation()
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
            settleFingerScrollViewInsets(animated: false)
            restoreSelectionAfterNavigationIfSettled()
            activateCenteredVisiblePageIfIdle()
            scheduleIdleHighResFocusSync(delay: 0.06)
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        scrollView === fingerScrollView ? fingerScrollContent : nil
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if scrollView === bar2ScrollView {
            bar2ScrollStartOffsetX = scrollView.contentOffset.x
            bar2ScrollMovedDuringDrag = true
            lastToolbarScrollTime = CACurrentMediaTime()
            if penPanel != nil || openPopover != nil || preparedPanelKind != nil ||
               arrowheadBarPopover != nil || activeSelectionSubmenuView != nil {
                dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
            }
            return
        }
        if scrollView === bar1TabsScrollView || scrollView === compactStickyScroll ||
           scrollView === floatingBarScroll || scrollView === penDock.colorsScroll {
            lastToolbarScrollTime = CACurrentMediaTime()
            if (scrollView === bar1TabsScrollView || scrollView === compactStickyScroll || scrollView === floatingBarScroll),
               penPanel != nil || openPopover != nil || preparedPanelKind != nil ||
               arrowheadBarPopover != nil || activeSelectionSubmenuView != nil {
                dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
            }
            return
        }
        guard scrollView === fingerScrollView else { return }
        if ownedNavigationActive || ownedMotionLink != nil || ownedGlideLink != nil {
            scrollView.panGestureRecognizer.isEnabled = false
            scrollView.pinchGestureRecognizer?.isEnabled = false
            return
        }
        // A new gesture always wins: any pending settle is simply forgotten.
        cancelPaperMotionForGesture()
        fingerGestureExceededLimits = false
        fingerInsetSettleRetry?.invalidate()
        fingerInsetSettleRetry = nil
        fingerInsetSettleRetryCount = 0
        needsFingerInsetSettle = false
        idleHighResFocusTimer?.invalidate()
        idleHighResFocusTimer = nil
        fingerHoldTimer?.invalidate()
        // V108 (#5): Clear raw finger tracking once UIScrollView takes over dragging so
        // `touchesMoved` NEVER fights `fingerScrollView` concurrently!
        fingers.removeAll()
        fingerDown.removeAll()
        lastPinchCenter = nil
        lastPinchDistance = nil
        pinchStartDistance = 0
        fingerScrollDidMove = true
        stopMetalPresentationTracking()
        metalCompositingNavigation = true
        if !selectedIDs.isEmpty { setSelectionHiddenForNavigation(true) }
        adoptFingerScrollViewState(scrollView, allowsHighResolutionRefresh: false)
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        guard scrollView === fingerScrollView, !ownedApplyingFrame, !syncingFingerScrollView else { return }
        if ownedNavigationActive || ownedMotionLink != nil || ownedGlideLink != nil {
            scrollView.panGestureRecognizer.isEnabled = false
            scrollView.pinchGestureRecognizer?.isEnabled = false
            return
        }
        // A new gesture always wins: any pending settle is simply forgotten.
        cancelPaperMotionForGesture()
        fingerGestureExceededLimits = false
        fingerInsetSettleRetry?.invalidate()
        fingerInsetSettleRetry = nil
        fingerInsetSettleRetryCount = 0
        needsFingerInsetSettle = false
        idleHighResFocusTimer?.invalidate()
        idleHighResFocusTimer = nil
        fingerHoldTimer?.invalidate()
        // V108 (#5): Clear raw finger tracking once UIScrollView's native pinch begins so
        // `touchesMoved` NEVER mutates `zoomScale`/`contentInset`/`contentOffset` concurrently
        // (which shifted the pinch anchor upward onto the previous page!).
        fingers.removeAll()
        fingerDown.removeAll()
        lastPinchCenter = nil
        lastPinchDistance = nil
        pinchStartDistance = 0
        fingerScrollDidMove = true
        needsFingerInsetSettle = true
        lastMultiTouchZoomOffset = scrollView.contentOffset
        lastMultiTouchZoomScale = scrollView.zoomScale
        if let pinch = scrollView.pinchGestureRecognizer, pinch.numberOfTouches >= 2 {
            let loc = pinch.location(in: self)
            let screenPt = CGPoint(x: loc.x - canvasRect.minX, y: loc.y - canvasRect.minY)
            let z = max(0.05, scrollView.zoomScale)
            zoomAnchorDocPoint = CGPoint(
                x: (scrollView.contentOffset.x + screenPt.x) / z,
                y: (scrollView.contentOffset.y + screenPt.y) / z)
            zoomAnchorTouchCount = pinch.numberOfTouches
        } else {
            zoomAnchorDocPoint = nil
            zoomAnchorTouchCount = 0
        }
        stopMetalPresentationTracking()
        metalCompositingNavigation = true
        if !selectedIDs.isEmpty { setSelectionHiddenForNavigation(true) }
        // V107 (#9): Do NOT mutate `scrollView.contentInset` here! Mutating `contentInset.top`
        // inside `scrollViewWillBeginZooming` shifts UIKit's pinch anchor backward by ~1 page!
        adoptFingerScrollViewState(scrollView, allowsHighResolutionRefresh: false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === fingerScrollView && ownedApplyingFrame { return }
        let userActivelyScrolling = scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating
        if scrollView === compactStickyScroll {
            if userActivelyScrolling {
                lastToolbarScrollTime = CACurrentMediaTime()
            }
            updateCompactStickyScrollMask()
            return
        }
        if scrollView === bar2ScrollView {
            // V110 (#8, #9): NEVER latch `bar2ScrollMovedDuringDrag` or `lastToolbarScrollTime`
            // from programmatic offset/layout adjustments! Only real user dragging counts.
            if userActivelyScrolling {
                if abs(scrollView.contentOffset.x - bar2ScrollStartOffsetX) > 1.5 ||
                   scrollView.isDragging || scrollView.isDecelerating {
                    bar2ScrollMovedDuringDrag = true
                    lastToolbarScrollTime = CACurrentMediaTime()
                }
            } else if bar2ScrollMovedDuringDrag {
                bar2ScrollMovedDuringDrag = false
            }
            return
        }
        if scrollView === bar1TabsScrollView || scrollView === floatingBarScroll ||
           scrollView === penDock.colorsScroll {
            if userActivelyScrolling {
                lastToolbarScrollTime = CACurrentMediaTime()
            }
            return
        }
        guard scrollView === fingerScrollView, !syncingFingerScrollView else { return }
        if ownedNavigationActive || ownedMotionLink != nil || ownedGlideLink != nil { return }
        resumeLiveFingerMotionIfNeeded()
        if externalDropActive, let locked = externalDropLockedOffset {
            if scrollView.contentOffset != locked {
                scrollView.setContentOffset(locked, animated: false)
            }
            return
        }
        // V163: Single motion owner — scrollViewDidScroll never mutates contentOffset
        // or spawns a competing native release follower over owned navigation.
        if isMetalEngineActive, !paperMotionOwnsConsumers {
            if isFingerDrivingScrollView, metalPresTrackDisplayLink != nil {
                stopMetalPresentationTracking()
                metalCompositingNavigation = true
            }
        }
        adoptFingerScrollViewState(scrollView, allowsHighResolutionRefresh: false)
        updateActivePageFocusDuringScroll()
        if isZoomViewActive { syncZoomOverviewOverlay() }
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard scrollView === fingerScrollView, !ownedApplyingFrame,
              !syncingFingerScrollView else { return }
        if ownedNavigationActive || ownedMotionLink != nil || ownedGlideLink != nil { return }
        resumeLiveFingerMotionIfNeeded()
        // V137: UIKit reports the final zoom while Core Animation animates the
        // paper back to its limit. The presentation follower owns the visible
        // frame from here; the live pinch path below is only for fingers-down
        // zooming (including elastic over-zoom).
        if isNativeReleaseMotion, !isAnimatingPageJump,
           !paperMotion.isAnimating, !paperMotionOwnsConsumers {
            startNativePaperMotionFollowing()
        }
        // V109 (#5): Keep the exact document point under the user's 2 fingers locked to the live
        // pinch centroid on every frame of zoom — completely eliminating UIKit's asymmetric-inset
        // upward drift when zooming in! Re-anchor smoothly if touch count changes (e.g. 2 <-> 3).
        let elasticZoom = scrollView.isZoomBouncing ||
            scrollView.zoomScale < scrollView.minimumZoomScale - 0.0005 ||
            scrollView.zoomScale > scrollView.maximumZoomScale + 0.0005
        if !elasticZoom, !isNativeReleaseMotion,
           let pinch = scrollView.pinchGestureRecognizer,
           pinch.numberOfTouches >= 2,
           (pinch.state == .began || pinch.state == .changed) {
            let loc = pinch.location(in: self)
            let screenPt = CGPoint(x: loc.x - canvasRect.minX, y: loc.y - canvasRect.minY)
            let z = max(0.25, scrollView.zoomScale)
            if zoomAnchorDocPoint == nil || zoomAnchorTouchCount != pinch.numberOfTouches {
                zoomAnchorDocPoint = CGPoint(
                    x: (scrollView.contentOffset.x + screenPt.x) / z,
                    y: (scrollView.contentOffset.y + screenPt.y) / z)
                zoomAnchorTouchCount = pinch.numberOfTouches
            } else if let anchorDoc = zoomAnchorDocPoint {
                let targetOffset = CGPoint(
                    x: anchorDoc.x * z - screenPt.x,
                    y: anchorDoc.y * z - screenPt.y)
                if targetOffset.x.isFinite && targetOffset.y.isFinite &&
                   hypot(targetOffset.x - scrollView.contentOffset.x,
                         targetOffset.y - scrollView.contentOffset.y) > 0.25 {
                    syncingFingerScrollView = true
                    scrollView.contentOffset = targetOffset
                    syncingFingerScrollView = false
                }
            }
            lastMultiTouchZoomOffset = scrollView.contentOffset
            lastMultiTouchZoomScale = scrollView.zoomScale
        }
        // V133: ordinary pinch zoom remains affine-composited (V134 path).
        adoptFingerScrollViewState(scrollView, allowsHighResolutionRefresh: false)
        if isZoomViewActive { syncZoomOverviewOverlay() }
    }

    /// V106 (#11): Ensures fast-scrolling zoomed-out Page 1 -> Page 2 -> zooming in ALWAYS
    /// focuses the visible page AND bakes crisp Retina ink once gesture/inset settling finishes!
    func scheduleIdleHighResFocusSync(delay: TimeInterval = 0.08) {
        idleHighResFocusTimer?.invalidate()
        idleHighResFocusTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.idleHighResFocusTimer = nil
            guard !self.ownedNavigationActive && !self.fingerScrollView.isDragging,
                  !self.fingerScrollView.isDecelerating,
                  !self.fingerScrollView.isZooming,
                  !self.fingerScrollView.isZoomBouncing,
                  !self.paperMotionOwnsConsumers,
                  self.metalPresTrackDisplayLink == nil,
                  !self.isOverscrollOutOfRange,
                  !self.settlingFingerScrollInsets,
                  !self.isAnimatingPageJump else {
                self.scheduleIdleHighResFocusSync(delay: 0.12)
                return
            }
            self.pruneInactiveFingerTouches()
            self.activateCenteredVisiblePageIfIdle()
            if self.pencilKitProjection.superview != nil {
                self.pencilKitProjection.setPageFrame(self.pageFrame, viewport: self.canvasRect,
                                                      allowsHighResolutionRefresh: true)
            }
            self.updateVisiblePassivePages(forceRefresh: true)
            self.scheduleAdjacentPagePrewarm(delay: 0.15)
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if scrollView === bar2ScrollView {
            lastToolbarScrollTime = CACurrentMediaTime()
            if !decelerate { bar2ScrollMovedDuringDrag = false }
            return
        }
        if scrollView === compactStickyScroll ||
           scrollView === floatingBarScroll || scrollView === penDock.colorsScroll {
            lastToolbarScrollTime = CACurrentMediaTime()
            return
        }
        guard scrollView === fingerScrollView else { return }
        // UIKit can report deceleration even for an elastic release. Hand off
        // immediately when the finger has stopped driving, rather than waiting
        // for a later didScroll callback after the paper has already moved.
        if decelerate, isNativeReleaseMotion, !isAnimatingPageJump,
           !paperMotion.isAnimating, !paperMotionOwnsConsumers {
            needsFingerInsetSettle = true
            startNativePaperMotionFollowing()
        }
        if !decelerate {
            // V137: an over-panned release is animated by UIKit from the
            // elastic position to the legal offset. Rendering the model here
            // would show the destination while the paper is still springing
            // back — the visible content jump. Let the presentation follower
            // own the whole release instead.
            let nativeRelease = isNativeReleaseMotion &&
                !isAnimatingPageJump && !paperMotion.isAnimating &&
                !paperMotionOwnsConsumers
            if !isFingerDrivingScrollView {
                if nativeRelease {
                    needsFingerInsetSettle = true
                    startNativePaperMotionFollowing()
                } else {
                    finishMetalCompositingNavigation()
                }
            }
            pruneInactiveFingerTouches()
            activateCenteredVisiblePageIfIdle()
            if !isFingerDrivingScrollView,
               !nativePaperMotionActive, !paperMotionOwnsConsumers {
                settleFingerScrollViewInsets(animated: true)
            }
            restoreSelectionAfterNavigationIfSettled()
            updateVisiblePassivePages(forceRefresh: false)
            scheduleIdleHighResFocusSync(delay: 0.06)
            if isZoomViewActive { syncZoomOverviewOverlay() }
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        if scrollView === bar2ScrollView {
            lastToolbarScrollTime = CACurrentMediaTime()
            bar2ScrollMovedDuringDrag = false
            return
        }
        if scrollView === compactStickyScroll ||
           scrollView === floatingBarScroll || scrollView === penDock.colorsScroll {
            lastToolbarScrollTime = CACurrentMediaTime()
            return
        }
        guard scrollView === fingerScrollView else { return }
        let nativeRelease = isNativeReleaseMotion &&
            !isAnimatingPageJump && !paperMotion.isAnimating &&
            !paperMotionOwnsConsumers
        if nativeRelease {
            needsFingerInsetSettle = true
            startNativePaperMotionFollowing()
        } else {
            finishMetalCompositingNavigation()
        }
        pruneInactiveFingerTouches()
        if !isFingerDrivingScrollView,
           !nativePaperMotionActive, !paperMotionOwnsConsumers {
            settleFingerScrollViewInsets(animated: true)
        }
        restoreSelectionAfterNavigationIfSettled()
        activateCenteredVisiblePageIfIdle()
        updateVisiblePassivePages(forceRefresh: false)
        scheduleIdleHighResFocusSync(delay: 0.06)
        if isZoomViewActive { syncZoomOverviewOverlay() }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        guard scrollView === fingerScrollView else { return }
        // V136 page jumps are coordinator-driven (a plain contentOffset write
        // inside its own UIView animation), so this callback no longer owns
        // their completion. The coordinator finishes its own CA animations.
        finishMetalCompositingNavigation()
        // V121: This is also where a programmatic page jump lands, because it now runs through
        // UIScrollView's own animation instead of a hand-rolled `UIView.animate`.
        // V136: page jumps are driven by the coordinator, so this callback only
        // services genuine UIScrollView animations.
        adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
        updateVisiblePassivePages(forceRefresh: false)
        activateCenteredVisiblePageIfIdle()
        if isZoomViewActive { syncZoomOverviewOverlay() }
        scheduleIdleHighResFocusSync(delay: 0.06)
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?,
                                 atScale scale: CGFloat) {
        guard scrollView === fingerScrollView, !ownedApplyingFrame,
              !syncingFingerScrollView, !ownedNavigationActive else { return }
        // V137: both over-zoom and over-pan release are native CA motion.
        // Follow the actual presentation rectangle until it lands; never
        // mirror a guessed animation and never write the destination model.
        let nativeRelease = isNativeReleaseMotion &&
            !isAnimatingPageJump && !paperMotion.isAnimating &&
            !paperMotionOwnsConsumers
        if nativeRelease {
            needsFingerInsetSettle = true
            startNativePaperMotionFollowing()
        } else if !isFingerDrivingScrollView {
            finishMetalCompositingNavigation()
        }
        pruneInactiveFingerTouches()

        // V109 (#5): Cancel any active single-finger pan carryover triggered when one pinch finger
        // lifts slightly before the other — eliminating the residual upward scroll/flick onto
        // the previous page at the end of a pinch zoom!
        let panRec = scrollView.panGestureRecognizer
        if panRec.state == .began || panRec.state == .changed {
            // Native navigation is not an owner in this implementation.
            panRec.isEnabled = false
        }
        // V125 ("das Zurückspringen ist wieder da").
        //
        // This block was V116's answer to "one pinch finger lifts slightly before the other and
        // leaves a residual one-finger scroll". It compares the live offset with a snapshot taken
        // at pinch start and, if they differ by more than 6 pt, HARD-SETS the offset back to the
        // snapshot with `animated: false`.
        //
        // It runs immediately BEFORE the settle spring below — so the sequence the user sees is:
        // pinch ends, sheet starts to land, offset is teleported backwards, spring then animates
        // from the teleported position. That is exactly "it slides back shortly before it should
        // land smoothly". The residual scroll is already cancelled by the pan-recognizer reset a
        // few lines above (`isEnabled = false / true`), which is the correct tool for it.
        zoomAnchorDocPoint = nil
        zoomAnchorTouchCount = 0
        lastMultiTouchZoomOffset = nil
        lastMultiTouchZoomScale = nil

        if !scrollView.isDragging && !scrollView.isDecelerating {
            if nativePaperMotionActive || paperMotionOwnsConsumers {
                // finishNativePaperMotion performs the settle after the
                // visible presentation has landed.
                needsFingerInsetSettle = true
            } else {
                settleFingerScrollViewInsets(animated: true)
            }
            restoreSelectionAfterNavigationIfSettled()
        }
        // V104 (#14) / V106 (#11): Immediately switch active focus to whichever page now occupies
        // the largest visible area, force crisp Retina hi-res refresh on active & passive pages,
        // and re-verify once any inset-settle animation finishes!
        activateCenteredVisiblePageIfIdle()
        if pencilKitProjection.superview != nil {
            pencilKitProjection.setPageFrame(
                presentationAwarePageFrame(), viewport: canvasRect,
                allowsHighResolutionRefresh: !paperMotionOwnsConsumers)
        }
        if !paperMotionOwnsConsumers {
            updateVisiblePassivePages(forceRefresh: true)
        }
        scheduleIdleHighResFocusSync(delay: 0.12)
        if isZoomViewActive { syncZoomOverviewOverlay() }
    }

    func updatePencilKitSurfaceGeometry() {
        if isMetalEngineActive {
            if metalCompositingNavigation || paperMotionOwnsConsumers || paperMotion.isAnimating || isFingerNavigationActive {
                if isFingerNavigationActive, metalPresTrackDisplayLink == nil, !paperMotionOwnsConsumers {
                    updateMetalNavigationTransform()
                }
            } else {
                syncMetalCanvasGeometry(syncWithTransaction: false)
            }
        }
        guard pencilKitProjection.superview != nil else { return }
        pencilKitProjection.setPageFrame(presentationAwarePageFrame(), viewport: canvasRect,
            allowsHighResolutionRefresh: canBakeInkTilesWhileIdle)
        // The live overlay stays screen-resolved while its parent tracks the page.
        if legacyLiveStroke != nil { pencilKitProjection.invalidateLiveInk() }
        if editingTextStrokeID != nil { layoutActiveTextEditor() }
        if isRulerVisible { syncRulerOverlayGeometry() }
    }

    var inkWidth: CGFloat {
        let options = penSettings.options(activePenFamily)
        // V151 (#4): nib millimeters resolve against the active page's physical width.
        let width = CGFloat(options.sizes[options.activeSize]) / max(1.0, InkGeometry.pageWidthMM) * pageFrame.width
        // A tiny antialiasing floor instead of the old 0.7 pt clamp makes
        // 0.1 mm and 0.2 mm visibly different already during hover.
        return max(0.05, width)
    }

    var pageFrame: CGRect {
        screenFrame(forPage: activePageIndex)
    }

    // MARK: - V136 unified visible-paper geometry

    /// The active page rectangle derived from an arbitrary scroll offset/zoom.
    /// This is the exact inverse of `syncFingerScrollViewGeometry`'s mapping.
    func pageFrame(forScrollOffset offset: CGPoint,
                           zoomScale: CGFloat) -> CGRect {
        let z = max(0.05, zoomScale)
        let docSize = documentLayout.contentSize
        let doc = CGRect(
            x: canvasRect.minX - offset.x,
            y: canvasRect.minY - offset.y,
            width: docSize.width * z,
            height: docSize.height * z)
        let local = documentLayout.localRect(forPage: activePageIndex)
        return CGRect(
            x: doc.minX + local.minX * z,
            y: doc.minY + local.minY * z,
            width: local.width * z,
            height: local.height * z)
    }

    /// The document rectangle currently visible on screen. During CA-owned
    /// motion it is derived from the one animatable paper frame; otherwise it
    /// is the model rectangle.
    var visibleDocumentScreenFrame: CGRect {
        guard paperMotionOwnsConsumers || paperMotion.isAnimating,
              paperMotion.hasValidFrame else { return documentFrame }
        let local = documentLayout.localRect(forPage: activePageIndex)
        guard local.width > 1, local.height > 1 else { return documentFrame }
        let z = max(0.05, paperMotion.current.width / local.width)
        let docSize = documentLayout.contentSize
        return CGRect(
            x: paperMotion.current.minX - local.minX * z,
            y: paperMotion.current.minY - local.minY * z,
            width: docSize.width * z,
            height: docSize.height * z)
    }

    var hasNativeLayoutAnimation: Bool {
        if UIView.inheritedAnimationDuration > 0.001 { return true }
        if CATransaction.animationTimingFunction() != nil { return true }
        return false
    }

    /// V137: If a finger takes ownership again while a native release is still
    /// being followed (e.g. one finger remains after a pinch), immediately
    /// return to V134's live path. The follower must never freeze a live drag.
    func resumeLiveFingerMotionIfNeeded() {
        guard isFingerDrivingScrollView else { return }
        // V161: a takeover must COMMIT what is on screen BEFORE the live
        // consumers take over. The follower publishes the sampled
        // presentation rect every tick, so `displayedRect` IS what the user
        // sees; `setCurrent` cancels any in-flight paper animation
        // atomically. The first live frame therefore renders exactly where
        // the paper already is — a takeover can no longer flicker
        // ("beim Zoomen flackert es beim Loslassen"). Landing stays the
        // default path (`finishNativePaperMotion`); this only covers the
        // case where a NEW finger lands mid-flight.
        if let displayed = paperMotion.displayedRect {
            paperMotion.setCurrent(displayed, notify: false)
        }
        if nativePaperMotionActive {
            nativePaperMotionActive = false
            nativePaperMotionStableFrames = 0
            nativePaperMotionSawActivity = false
            stopMetalPresentationTracking()
            paperMotionOwnsConsumers = false
            metalCompositingNavigation = true
        } else if metalPresTrackDisplayLink != nil {
            stopMetalPresentationTracking()
            metalCompositingNavigation = true
        }
    }

    /// V137: Starts the single presentation follower used for native
    /// rubber-band release and zoom bounce. UIKit does not expose a reliable
    /// combined animation for zoom + offset, so the visible paper rectangle is
    /// sampled from the actual presentation layers and published to every
    /// consumer. The model is committed only after the motion has landed.
    func startNativePaperMotionFollowing() {
        if paperMotion.isAnimating {
            paperMotion.cancel()
            paperMotionPageJump = false
            isAnimatingPageJump = false
            settlingFingerScrollInsets = false
        }
        let wasActive = nativePaperMotionActive
        nativePaperMotionActive = true
        if !wasActive {
            nativePaperMotionStartTime = CACurrentMediaTime()
            nativePaperMotionStableFrames = 0
            nativePaperMotionSawActivity = false
            nativePaperMotionLastRect = .zero
        }
        // V138: keep the last rendered drawable and move it with an affine
        // transform. No synchronous redraw, no drawable present and therefore
        // no top-left flash or one-frame-late ink during the native bounce.
        startMetalPresentationTracking(duration: 0.5)
        metalCompositingNavigation = true
        paperMotionOwnsConsumers = true
        guard !wasActive else { return }
        var rect = nativePresentationPageFrame()
        if rect.width <= 1 || rect.height <= 1 ||
           !rect.minX.isFinite || !rect.minY.isFinite {
            // V161: a cold start that was never anchored has NO presentation
            // truth to sample (the paper layer was never positioned). Publish
            // the live geometry as the anchor FIRST, then follow it. Without
            // this the follower ran with `paperMotionOwnsConsumers = true`
            // on a stale/never-set base — the release flickered on a fresh
            // empty page (first zoom on the empty A5).
            _ = anchorPaperModelCanonical(allowInsetSettle: false)
            rect = livePageScreenFrame()
        }
        guard rect.width > 1, rect.height > 1,
              rect.minX.isFinite, rect.minY.isFinite else { return }
        nativePaperMotionLastRect = rect
        paperMotion.setCurrent(rect, notify: false)
        applyPaperMotionFrame(rect)
    }

    /// One presentation-driven frame for native CA-owned release motion.
    func tickNativePaperMotion() {
        let now = CACurrentMediaTime()
        let rect = nativePresentationPageFrame()
        guard rect.width > 1, rect.height > 1,
              rect.minX.isFinite, rect.minY.isFinite else {
            finishNativePaperMotion()
            return
        }
        paperMotion.setCurrent(rect, notify: false)
        applyPaperMotionFrame(rect)
        let moved = abs(rect.minX - nativePaperMotionLastRect.minX) > 0.05 ||
            abs(rect.minY - nativePaperMotionLastRect.minY) > 0.05 ||
            abs(rect.width - nativePaperMotionLastRect.width) > 0.05 ||
            abs(rect.height - nativePaperMotionLastRect.height) > 0.05
        nativePaperMotionLastRect = rect
        let model = livePageScreenFrame()
        let atModel = abs(rect.minX - model.minX) < 0.2 &&
            abs(rect.minY - model.minY) < 0.2 &&
            abs(rect.width - model.width) < 0.2 &&
            abs(rect.height - model.height) < 0.2
        let caActive = isCoreAnimationSettling || isOverscrollOutOfRange ||
            fingerScrollView.isZoomBouncing
        if caActive || moved || !atModel {
            nativePaperMotionSawActivity = true
        }
        // V137/V138: never finish while UIKit still reports elastic/CA
        // activity. A first presentation sample can still equal the model
        // before the bounce starts; only observed activity (or a genuinely
        // static no-op release) may complete the follower.
        let elapsed = now - nativePaperMotionStartTime
        // V139: a momentary pause is not the same thing as landing. Once
        // activity was observed, only the actual model destination counts.
        // V151 (#1): measured isim evidence showed the presentation layer can
        // report a stuck origin (0,0 with correct width/height) after an
        // over-limit release, so `atModel` can never become true and the
        // follower used to run into the 5-s hard cap — consumers stayed
        // owned/frozen seconds after the paper had landed. When UIKit no
        // longer reports ANY elastic/CA activity and the presented rect is
        // stationary for several ticks, the paper has landed even if the
        // presentation origin cannot be trusted: finish instead of waiting
        // for the cap. During a genuine bounce `moved` or `caActive` is true
        // on every tick, so this can never fire mid-flight.
        let stillAndQuiet = !moved && !caActive
        let visuallySettled = nativePaperMotionSawActivity
            ? (atModel || (stillAndQuiet && elapsed > 0.3))
            : (!moved && elapsed > 0.25)
        if !caActive && visuallySettled {
            nativePaperMotionStableFrames += 1
        } else {
            nativePaperMotionStableFrames = 0
        }
        let hardCapExceeded = elapsed > 5.0
        let requiredStableFrames = nativePaperMotionSawActivity ? 3 : 8
        let settled = nativePaperMotionStableFrames >= requiredStableFrames &&
            elapsed > 0.12
        if settled || hardCapExceeded {
            finishNativePaperMotion()
        } else {
            metalPresTrackEndTime = now + 0.25
        }
    }

    /// Atomic model commit after the native presentation has landed.
    func finishNativePaperMotion() {
        guard nativePaperMotionActive else { return }
        nativePaperMotionActive = false
        nativePaperMotionStableFrames = 0
        nativePaperMotionSawActivity = false
        stopMetalPresentationTracking()
        paperMotionOwnsConsumers = false
        metalCompositingNavigation = false
        fingerGestureExceededLimits = false
        let finalFrame = livePageScreenFrame()
        if finalFrame.width > 1, finalFrame.height > 1,
           finalFrame.minX.isFinite, finalFrame.minY.isFinite {
            paperMotion.setCurrent(finalFrame, notify: false)
            // V138: one atomic final render. The affine transform is reset in
            // the same transaction that presents the freshly rendered frame.
            if isMetalEngineActive {
                renderMetalPageRectInSelf(finalFrame, syncWithTransaction: true)
            }
            if pencilKitProjection.superview != nil {
                pencilKitProjection.setPageFrame(
                    finalFrame, viewport: canvasRect,
                    allowsHighResolutionRefresh: true)
            }
        }
        adoptFingerScrollViewState(
            fingerScrollView, allowsHighResolutionRefresh: true)
        updateVisiblePassivePages(forceRefresh: true)
        updatePencilKitSurfaceGeometry()
        if isZoomViewActive {
            syncZoomOverviewOverlay()
            syncZoomAreaProjection(
                forceCommitted: false, allowsHighResolutionRefresh: true)
        }
        restoreSelectionAfterNavigationIfSettled()
        activateCenteredVisiblePageIfIdle()
        scheduleIdleHighResFocusSync(delay: 0.06)
        if needsFingerInsetSettle {
            needsFingerInsetSettle = false
            settleFingerScrollViewInsets(animated: true)
        }
    }

    /// The single per-frame consumer update during CA-owned motion.
    func applyPaperMotionFrame(_ rect: CGRect) {
        guard paperMotionOwnsConsumers,
              rect.width > 1, rect.height > 1,
              rect.minX.isFinite, rect.minY.isFinite else { return }
        if isMetalEngineActive {
            // V138: transform-only. The page is moving in Core Animation; a
            // synchronous redraw here would present a new drawable every tick
            // and reset the compositing transform, which is exactly the V137
            // jump/flicker. The final crisp render happens once, after landing.
            compositeMetalCanvas(to: rect)
        }
        // Non-Metal PencilKit content is a child of `activePaperSheet`, so it
        // already moves/zooms atomically with the paper. Updating its screen
        // frame during the bounce would only schedule tile work; it is synced
        // once in `finishNativePaperMotion()`.
        updateLaserVisibleRegion()
        syncRulerOverlayGeometry()
        if !selectedIDs.isEmpty || lassoPoints.count >= 2 {
            selectionOverlay.paper = rect
            selectionOverlay.visibleViewport = effectiveTableVisibleViewport
            if !selectionOverlay.isHidden {
                selectionOverlay.setNeedsDisplay()
            }
            if !selectionHiddenForNavigation {
                layoutSelectionControls()
            }
        }
        if hoverActive { updateHoverCursor(updateLaser: false) }
        if editingTextStrokeID != nil { layoutActiveTextEditor() }
        if isZoomViewActive { syncZoomOverviewOverlay() }
    }

    /// Atomic model commit after the visible motion has landed.
    func finishPaperMotionIfNeeded() {
        guard paperMotionOwnsConsumers, !nativePaperMotionActive else { return }
        paperMotionOwnsConsumers = false
        let wasPageJump = paperMotionPageJump
        paperMotionPageJump = false
        isAnimatingPageJump = false
        settlingFingerScrollInsets = false
        adoptFingerScrollViewState(
            fingerScrollView, allowsHighResolutionRefresh: true)
        updateVisiblePassivePages(forceRefresh: true)
        updatePencilKitSurfaceGeometry()
        if isZoomViewActive {
            syncZoomOverviewOverlay()
            syncZoomAreaProjection(
                forceCommitted: false, allowsHighResolutionRefresh: true)
        }
        restoreSelectionAfterNavigationIfSettled()
        if !wasPageJump {
            activateCenteredVisiblePageIfIdle()
        }
        scheduleIdleHighResFocusSync(delay: wasPageJump ? 0.06 : 0.12)
        if needsFingerInsetSettle {
            needsFingerInsetSettle = false
            settleFingerScrollViewInsets(animated: true)
        }
    }

    func cancelPaperMotionForGesture() {
        guard paperMotionOwnsConsumers || paperMotion.isAnimating ||
              nativePaperMotionActive else { return }
        // V153 (#1 re-fix): The model can sit at a destination the paper has
        // not reached yet (app-driven animation writes the offset immediately;
        // the native release follower commits only after landing). Handing the
        // consumers back to that stale model would bake the first gesture
        // frame's ink at the old position — the ~1 ms flash. Move the model to
        // the visible paper position FIRST, then cancel as before.
        anchorModelToVisiblePaperIfNeeded()
        nativePaperMotionActive = false
        nativePaperMotionStableFrames = 0
        nativePaperMotionSawActivity = false
        fingerGestureExceededLimits = false
        stopMetalPresentationTracking()
        paperMotionOwnsConsumers = false
        paperMotionPageJump = false
        isAnimatingPageJump = false
        settlingFingerScrollInsets = false
        fingerInsetSettleRetry?.invalidate()
        fingerInsetSettleRetry = nil
        fingerInsetSettleRetryCount = 0
        paperMotion.cancel()
        adoptFingerScrollViewState(
            fingerScrollView, allowsHighResolutionRefresh: false)
        // V155 (P1): a pending settle was dropped when the retry timer was
        // invalidated above. Re-arm it once so the resting insets converge
        // even if no further gesture ever arrives (the retry loop bails out
        // while the new gesture owns the motion and lands right after it).
        if needsFingerInsetSettle {
            fingerInsetSettleRetryCount = 0
            scheduleFingerInsetSettleRetry()
        }
    }

    /// V153 (#1 re-fix): Move the scroll view's MODEL to the position that is
    /// ACTUALLY on screen before a gesture takes over. Only ever called from
    /// `cancelPaperMotionForGesture`, i.e. only while one of the app's motion
    /// systems (app-driven settle/page-jump, native release follower, or the
    /// presentation-owning consumer path) currently owns the visuals. The
    /// visible rect comes from the SAME source the per-frame consumers use
    /// (`PaperMotionCoordinator.displayedRect` — the presentation sample of
    /// the animated paper keys), never from `fingerScrollView.layer`, and a
    /// sanity cap rejects implausible samples (V151 measured stuck (0,0)
    /// presentation origins after over-limit releases). With the model sitting
    /// at the visible position, `ownedRebasePan`, the ink bake and the paper
    /// slots all share ONE frame from touch-down — the original ~1 ms flash
    /// stays fixed without ever corrupting the scroll state.
    func anchorModelToVisiblePaperIfNeeded() {
        // V155 (P1 root cause): this runs ONLY from `cancelPaperMotionForGesture`,
        // i.e. only while the app's own motion owns the visuals — exactly when
        // the model sits at a stale animation DESTINATION while the paper is
        // still mid-flight. A finger that grabs at that moment is a TAKEOVER of
        // the app's motion, not a fight for it: the bail-out on `isDragging`
        // used to skip the anchor precisely in that case, leaving the model at
        // the destination so the first owned-pan frame yanked the sheet sideways
        // ("zuckt nach rechts"). Pinch and native deceleration keep their bail-out
        // — there the scroll view (not an app animation) is truth.
        guard !fingerScrollView.isZooming,
              !fingerScrollView.isDecelerating else { return }
        guard let visible = paperMotion.displayedRect,
              visible.width > 1, visible.height > 1,
              visible.minX.isFinite, visible.minY.isFinite else {
            // V161: "never anchored" is no longer a silent skip. Publish the
            // live geometry as the anchor (inset settle skipped — a gesture
            // already owns the offset); the model then already sits at the
            // live position, so there is nothing to move and the takeover
            // proceeds on a REAL frame from the first owned tick.
            _ = anchorPaperModelCanonical(allowInsetSettle: false)
            return
        }
        let local = documentLayout.localRect(forPage: activePageIndex)
        guard local.width > 1, local.height > 1 else { return }
        // Exact inverse of `pageFrame(forScrollOffset:zoomScale:)` and the same
        // derivation `visibleDocumentScreenFrame` uses during CA-owned motion.
        let z = max(0.05, visible.width / local.width)
        let visibleOffset = CGPoint(
            x: canvasRect.minX - visible.minX + local.minX * z,
            y: canvasRect.minY - visible.minY + local.minY * z)
        guard visibleOffset.x.isFinite, visibleOffset.y.isFinite else { return }
        let dx = abs(visibleOffset.x - fingerScrollView.contentOffset.x)
        let dy = abs(visibleOffset.y - fingerScrollView.contentOffset.y)
        guard dx > 0.5 || dy > 0.5 else { return }
        // Stop any leftover native scroll animation, then write the model
        // EXACTLY ONCE to the visible position.
        fingerScrollView.layer.removeAllAnimations()
        syncingFingerScrollView = true
        fingerScrollView.contentOffset = visibleOffset
        syncingFingerScrollView = false
    }

    func smoothStroke(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 4 else { return points }
        var result = points
        // Two gentle Gaussian passes eliminate high-frequency pencil jitter.
        // Keep both endpoints fixed; cap displacement so deliberate corners
        // and small handwriting details are not rounded out of existence.
        for _ in 0..<2 {
            var next = result
            for i in 1..<(points.count - 1) {
                let a = result[max(0, i - 2)]
                let b = result[i - 1]
                let c = result[i]
                let d = result[i + 1]
                let e = result[min(result.count - 1, i + 2)]
                let average = CGPoint(x: (a.x + 4*b.x + 6*c.x + 4*d.x + e.x) / 16,
                                      y: (a.y + 4*b.y + 6*c.y + 4*d.y + e.y) / 16)
                let dx = average.x - c.x, dy = average.y - c.y
                let distance = hypot(dx, dy)
                let weight = min(1, (1.8 * zoom) / max(0.0001, distance))
                next[i] = CGPoint(x: c.x + dx * weight, y: c.y + dy * weight)
            }
            result = next
        }
        return result
    }

    func schedulePencilKitProjectionSync() {
        guard pencilKitProjection.superview != nil, !pencilKitProjectionSyncQueued else { return }
        pencilKitProjectionSyncQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pencilKitProjectionSyncQueued = false
            self.syncPencilKitProjection()
        }
    }

    func resetLiveStrokeBacking(releaseBuffer: Bool = false) {
        liveFrozenStrokeID = nil
        liveFrozenSampleCount = 0
        if releaseBuffer {
            liveFrozenContext = nil
            liveFrozenScreenRect = .null
            liveFrozenScale = 1
        }
        liveFrozenPencilSoftenedForce = 0
        pencilKitProjection.clearAllFrozenLiveImages()
    }

    func desiredLiveOverlayLayers() -> Set<Int> {
        var layers: Set<Int> = []
        if let live = legacyLiveStroke, !live.samples.isEmpty {
            layers.insert(inkLayer(for: live))
        }
        if let preview = formsPreviewStroke {
            layers.insert(inkLayer(for: preview))
        }
        for entry in pendingHandoffStrokes {
            layers.insert(entry.layer)
        }
        layers.formUnion(precisionEraserActiveLayers)
        for layer in precisionEraserHandoffPieces.keys {
            layers.insert(layer)
        }
        if let directID = lassoDirectLiveStrokeID, let stroke = indexedStroke(withID: directID) {
            layers.insert(inkLayer(for: stroke))
        }
        for editedID in lassoLiveEditedStrokeIDs {
            if let stroke = indexedStroke(withID: editedID) {
                layers.insert(inkLayer(for: stroke))
            }
        }
        if (lassoTransformSnapshotActive && (dropTargetNoteID != nil || dragSourceNoteID != nil)) ||
            lassoLiveSelectionTransform || !tableMovedCellIDs.isEmpty {
            layers.insert(3)
        }
        return layers
    }

    func syncActiveLiveOverlayLayers() {
        guard pencilKitProjection.superview != nil else { return }
        let layers = desiredLiveOverlayLayers()
        pencilKitProjection.setActiveLiveInkLayers(layers)
    }

    func handleCommittedTilesSwapped() {
        // V101 (#11): Atomic start-hide reveal on the exact frame the hidden tiles vanish!
        if lassoTransformAwaitingReveal &&
           pencilKitProjection.tileRevisionToken >= lassoTransformRevealTargetToken {
            lassoTransformAwaitingReveal = false
            let clippingToNote = dropTargetNoteID != nil || dragSourceNoteID != nil
            let target = lassoTransformPendingTargetTransform
            lassoTransformPreviewView.isHidden = clippingToNote
            if !clippingToNote {
                let movedDist = hypot(target.tx, target.ty)
                if movedDist > 2.5 {
                    lassoTransformPreviewView.transform = .identity
                    UIView.animate(withDuration: 0.065, delay: 0,
                                   options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                        self.lassoTransformPreviewView.transform = target
                    }
                } else {
                    lassoTransformPreviewView.transform = target
                }
            }
        }
        // V101 (#11): Atomic drop-commit swap — clear GPU preview ONLY once the target commit revision swaps!
        if lassoTransformAwaitingSwap &&
           pencilKitProjection.tileRevisionToken >= lassoTransformSwapTargetToken {
            clearLassoTransformPreview()
        }
        // V107 (#3): Atomic page-focus bridge reveal — remove bridge ONLY once freshly baked
        // committed tiles for the newly focused page are visible (eliminates 1ms blank flash!).
        if activePageBridgeAwaitingSwap &&
           pencilKitProjection.tileRevisionToken >= activePageBridgeTargetToken {
            dismissActivePageBridge()
        }
        // V107 (#1): Atomic undo/redo scrub preview reveal — keep scrub overlay until new
        // committed tiles finish baking and swap in seamlessly (zero flash!).
        if scrubPreviewAwaitingSwap &&
           pencilKitProjection.tileRevisionToken >= scrubPreviewTargetToken {
            dismissScrubPreviewOverlay()
        }
        if precisionEraserAwaitingSwap {
            clearPrecisionEraserHandoff()
        }
        if !pendingHandoffStrokes.isEmpty {
            let committed = pencilKitProjectionRevision ?? pencilKitModelRevision
            pendingHandoffStrokes.removeAll { $0.revision <= committed }
        }
        if activePencil == nil {
            liveInkHandoffWork?.cancel()
            liveInkHandoffWork = nil
            liveInkHandoffGeneration &+= 1
            if legacyLiveStroke != nil {
                legacyLiveStroke = nil
                resetLiveStrokeBacking()
            }
            pencilKitProjection.setLiveCrayonStroke(nil)
            zoomViewPanel.zoomProjectionView.setLiveCrayonStroke(nil)
            pencilKitProjection.invalidateDecorations()
        }
        syncActiveLiveOverlayLayers()
        if !desiredLiveOverlayLayers().isEmpty {
            updateLiveOverlayTipRectForCurrentState()
            pencilKitProjection.invalidateLiveInk()
        }
    }

    func syncLegacyLiveInk() {
        guard pencilKitProjection.superview != nil else { return }
        let isLiveDrawing = activePencil != nil && tool != .eraser && tool != .lasso &&
            preparedTool == nil
        guard isLiveDrawing, let live = page.strokes.last,
              !live.samples.isEmpty else {
            clearLegacyLiveInk(includeHandoff: false)
            return
        }
        if isMetalEngineActive {
            legacyLiveStroke = live
            syncMetalInteractiveStateAndRender()
            return
        }
        let oldNeedsFill = legacyLiveStroke.map { $0.appearance.fillOpacity > 0 } ?? false
        let newStroke = legacyLiveStroke?.id != live.id
        liveInkHandoffWork?.cancel()
        liveInkHandoffWork = nil
        liveInkHandoffGeneration &+= 1
        legacyLiveStroke = live
        if live.tool == .pencil && !live.isClosedFragment && live.noteParent == nil {
            // V108 (#9): Route live Buntstift directly to PencilKit's GPU Metal .crayon surface!
            pencilKitProjection.setLiveCrayonStroke(live)
            if isZoomViewActive {
                zoomViewPanel.zoomProjectionView.setLiveCrayonStroke(live)
            }
        } else {
            pencilKitProjection.setLiveCrayonStroke(nil)
            zoomViewPanel.zoomProjectionView.setLiveCrayonStroke(nil)
        }
        if newStroke || live.shape != nil || heldShape != nil || previewShape != nil {
            if liveFrozenStrokeID != nil && (newStroke || live.shape != nil || heldShape != nil || previewShape != nil) {
                resetLiveStrokeBacking()
            }
        }
        if newStroke {
            syncActiveLiveOverlayLayers()
        }
        // V88 (#3, #6): Only invalidate shape fills when fillOpacity > 0 —
        // NEVER re-render Sticky Notes or Images on every 120Hz Pencil sample!
        if oldNeedsFill || live.appearance.fillOpacity > 0 {
            pencilKitProjection.invalidateDecorations()
        }
    }

    func canIncrementallyFreeze(_ stroke: InkStroke) -> Bool {
        // V88 (#3, #6): Also allow incremental freezing for strokes written
        // inside Sticky Notes so long handwriting on notes stays O(1) per sample!
        guard activePencil != nil,
              stroke.shape == nil, heldShape == nil, previewShape == nil,
              !stroke.isNote, !stroke.isImage, !stroke.isText,
              !stroke.isClosedFragment, !stroke.wasPrecisionClipped,
              stroke.appearance.pattern == .solid,
              stroke.appearance.fillOpacity == 0 else { return false }
        // V108 (#9): Native PencilKit Crayon renders on GPU Metal `liveCrayonCanvas` (no CPU freeze needed).
        if stroke.tool == .pencil { return false }
        if stroke.tool == .fineliner {
            return stroke.appearance.kind == "ballpoint" ||
                stroke.appearance.kind == "brush" ||
                stroke.appearance.kind == "fountain"
        }
        return false
    }

    func prepareLiveInkFrame() {
        if isMetalEngineActive { return }
        guard pencilKitProjection.superview != nil else { return }
        advanceFrozenLiveStrokeIfEligible()
        updateLiveOverlayTipRectForCurrentState()
    }

    func advanceFrozenLiveStrokeIfEligible() {
        guard let stroke = legacyLiveStroke, canIncrementallyFreeze(stroke) else {
            if liveFrozenSampleCount > 0 { resetLiveStrokeBacking() }
            return
        }
        let frame = pageFrame
        let visiblePaper = frame.intersection(canvasRect).integral
        guard !visiblePaper.isNull, visiblePaper.width >= 2, visiblePaper.height >= 2 else { return }
        let screenScale = window?.screen.scale ?? UIScreen.main.scale
        let geometryChanged = (liveFrozenScreenRect != visiblePaper ||
                               abs(liveFrozenScale - screenScale) > 0.01)
        if geometryChanged {
            resetLiveStrokeBacking(releaseBuffer: true)
        } else if liveFrozenStrokeID != stroke.id && liveFrozenSampleCount > 0 {
            resetLiveStrokeBacking(releaseBuffer: false)
        }
        let adjusted = effectiveStabilization(for: stroke)
        let radius = adjusted > 0 ? stabilizationRadius(for: adjusted) : 0
        let lockTail = adjusted > 0 ? (2 * radius + 10) : 12
        // V88 (#9): Keep short/medium strokes purely inside the 128pt quantized
        // tipView (avoiding full-screen bitmap snapshot latency on every letter);
        // start incremental freezing once a stroke grows beyond 72 samples.
        let minimumChunk = liveFrozenSampleCount == 0 ? 72 : 16
        guard stroke.samples.count >= liveFrozenSampleCount + lockTail + minimumChunk else { return }

        if liveFrozenContext == nil {
            let pixelWidth = Int(ceil(visiblePaper.width * screenScale))
            let pixelHeight = Int(ceil(visiblePaper.height * screenScale))
            guard pixelWidth > 0, pixelHeight > 0,
                  pixelWidth * pixelHeight <= 12_000_000 else { return }
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue |
                CGBitmapInfo.byteOrder32Little.rawValue
            guard let ctx = CGContext(data: nil, width: pixelWidth, height: pixelHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: colorSpace, bitmapInfo: bitmapInfo) else { return }
            // Convert CG bitmap origin to top-left UIKit coordinates in screen points.
            ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
            ctx.scaleBy(x: screenScale, y: -screenScale)
            ctx.translateBy(x: -visiblePaper.minX, y: -visiblePaper.minY)
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            liveFrozenContext = ctx
            liveFrozenScreenRect = visiblePaper
            liveFrozenScale = screenScale
        }

        guard let ctx = liveFrozenContext else { return }
        if liveFrozenStrokeID != stroke.id {
            ctx.clear(visiblePaper)
            liveFrozenStrokeID = stroke.id
            liveFrozenSampleCount = 0
            if let firstSample = stroke.samples.first {
                liveFrozenPencilSoftenedForce = CGFloat(firstSample.force)
            }
        }
        let newFrozenEnd = stroke.samples.count - lockTail
        guard newFrozenEnd > liveFrozenSampleCount else { return }
        renderIncrementalStrokeRange(stroke, in: ctx, frame: frame,
                                     startIndex: liveFrozenSampleCount,
                                     endIndex: newFrozenEnd,
                                     softenedForce: &liveFrozenPencilSoftenedForce)
        liveFrozenSampleCount = newFrozenEnd
        if let frozenImage = ctx.makeImage() {
            pencilKitProjection.setFrozenLiveImage(frozenImage,
                                                   screenRect: visiblePaper,
                                                   scale: screenScale,
                                                   forLayer: inkLayer(for: stroke))
        }
    }

    /// Renders an incremental settled sample range `[startIndex, endIndex)` into
    /// either the persistent frozen bitmap or the active live tip context.
    func renderIncrementalStrokeRange(_ stroke: InkStroke, in ctx: CGContext,
                                              frame: CGRect,
                                              startIndex: Int, endIndex: Int,
                                              softenedForce: inout CGFloat) {
        let count = stroke.samples.count
        guard count > 0, startIndex < endIndex, endIndex <= count else { return }
        let appearance = stroke.appearance
        let color = PenPalette.color(appearance.color)
        let width = inkWidth(for: stroke, frame: frame)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: frame)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if stroke.tool == .pencil {
            // V108 (#9): Always render Buntstift with native Apple PencilKit Crayon (`.crayon`).
            PencilKitProjectionView.renderCrayonStroke(stroke, in: ctx, pageFrame: frame)
            return
        }

        // Opaque fineliner families (ballpoint, brush, fountain): smooth only a
        // small local window around [startIndex, endIndex) and draw from
        // max(0, startIndex - 1) so the overlap join is completely seamless.
        let windowStart = max(0, startIndex - 10)
        let windowEnd = min(count, endIndex + 6)
        var rawPoints: [CGPoint] = []
        rawPoints.reserveCapacity(windowEnd - windowStart)
        for i in windowStart..<windowEnd {
            let s = stroke.samples[i]
            rawPoints.append(CGPoint(x: frame.minX + CGFloat(s.x) * frame.width,
                                     y: frame.minY + CGFloat(s.y) * frame.height))
        }
        let smoothed = smoothStroke(rawPoints)
        let drawFirstLocal = max(0, startIndex - 1) - windowStart
        let drawLastLocal = min(smoothed.count - 1, endIndex - 1 - windowStart)
        guard drawFirstLocal <= drawLastLocal else { return }

        if appearance.kind == "brush" {
            let windowSamples = Array(stroke.samples[windowStart..<windowEnd])
            let allWidths = BrushNib.strokeWidths(
                points: smoothed, samples: windowSamples, baseWidth: width,
                pageWidth: frame.width, sensitivity: appearance.pressure,
                initialForce: windowStart == 0 ? brushHoverForce : nil,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect)
            let subPoints = Array(smoothed[drawFirstLocal...drawLastLocal])
            let subWidths = Array(allWidths[drawFirstLocal...drawLastLocal])
            ctx.addPath(BrushNib.sweptPath(points: subPoints, widths: subWidths))
            ctx.fillPath()
        } else if appearance.kind == "fountain" {
            // V96 (#9): Use unified zoom-invariant FountainNib.resolvedForces so live,
            // frozen, and committed PencilKit rendering match identically with zero
            // start-of-stroke large-width flicker or speed-pressure jump on lift.
            let windowSamples = Array(stroke.samples[windowStart..<windowEnd])
            let forces = FountainNib.resolvedForces(
                samples: windowSamples,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect)
            let rolls = windowSamples.map { -CGFloat($0.roll) }
            let subPoints = Array(smoothed[drawFirstLocal...drawLastLocal])
            let subForces = Array(forces[drawFirstLocal...drawLastLocal])
            let subRolls = Array(rolls[drawFirstLocal...drawLastLocal])
            // V87 (#14): Only taper true start (sample 0); keep trailing end untapered
            // during live stroke freezing so earlier chunks never pinch.
            let isTrueStart = (windowStart + drawFirstLocal) == 0
            let isTrueEnd = (windowStart + drawLastLocal) >= count - 1 && activePencil == nil
            let fountainRefScale = frame.width > 0 ? (720.0 / frame.width) : 1.0
            ctx.addPath(FountainNib.sweptPath(points: subPoints, forces: subForces,
                rolls: subRolls, baseWidth: width, pressure: appearance.pressure,
                rounding: appearance.rounding, sharpness: appearance.sharpness,
                rotates: appearance.fountainRotation,
                taperStart: isTrueStart, taperEnd: isTrueEnd,
                referenceScale: fountainRefScale))
            ctx.fillPath()
        } else {
            // Ballpoint Catmull-Rom curve over the local slice with clamped tangents.
            var curvePoints: [CGPoint] = [smoothed[drawFirstLocal]]
            curvePoints.reserveCapacity(drawLastLocal - drawFirstLocal + 1)
            if drawLastLocal > drawFirstLocal {
                for idx in (drawFirstLocal + 1)..<drawLastLocal {
                    let pt = smoothed[idx]
                    if let prev = curvePoints.last, hypot(pt.x - prev.x, pt.y - prev.y) >= 0.15 {
                        curvePoints.append(pt)
                    }
                }
                let lastPt = smoothed[drawLastLocal]
                if let prev = curvePoints.last, hypot(lastPt.x - prev.x, lastPt.y - prev.y) >= 0.15 {
                    curvePoints.append(lastPt)
                } else if curvePoints.count > 1 {
                    curvePoints[curvePoints.count - 1] = lastPt
                }
            }
            if curvePoints.count == 1 {
                let dot = curvePoints[0]
                ctx.fillEllipse(in: CGRect(x: dot.x - width / 2, y: dot.y - width / 2,
                                           width: width, height: width))
            } else {
                ctx.beginPath()
                ctx.move(to: curvePoints[0])
                for i in 0..<(curvePoints.count - 1) {
                    let a = curvePoints[max(0, i - 1)], b = curvePoints[i]
                    let c = curvePoints[i + 1], d = curvePoints[min(curvePoints.count - 1, i + 2)]
                    let segX = c.x - b.x, segY = c.y - b.y
                    let segLength = hypot(segX, segY)
                    guard segLength > 0.0001 else { continue }
                    var t1x = (c.x - a.x) / 6, t1y = (c.y - a.y) / 6
                    var t2x = (d.x - b.x) / 6, t2y = (d.y - b.y) / 6
                    if (t1x * segX + t1y * segY) < 0 { t1x = segX / 3; t1y = segY / 3 }
                    if (t2x * segX + t2y * segY) < 0 { t2x = segX / 3; t2y = segY / 3 }
                    let maxHandle = segLength * 0.45
                    let len1 = hypot(t1x, t1y)
                    if len1 > maxHandle { let s = maxHandle / len1; t1x *= s; t1y *= s }
                    let len2 = hypot(t2x, t2y)
                    if len2 > maxHandle { let s = maxHandle / len2; t2x *= s; t2y *= s }
                    ctx.addCurve(to: c,
                                 control1: CGPoint(x: b.x + t1x, y: b.y + t1y),
                                 control2: CGPoint(x: c.x - t2x, y: c.y - t2y))
                }
                ctx.strokePath()
            }
        }
    }

    func screenTipRect(for samples: ArraySlice<StrokeSample>,
                               stroke: InkStroke, frame: CGRect) -> CGRect {
        if stroke.isNote || stroke.isImage || stroke.isText || stroke.isTable {
            return SelectionGeometry.bounds(of: stroke, in: frame).insetBy(dx: -36, dy: -36)
        }
        guard let first = samples.first else { return .null }
        var minX = CGFloat(first.x), maxX = CGFloat(first.x)
        var minY = CGFloat(first.y), maxY = CGFloat(first.y)
        for sample in samples.dropFirst() {
            minX = min(minX, CGFloat(sample.x)); maxX = max(maxX, CGFloat(sample.x))
            minY = min(minY, CGFloat(sample.y)); maxY = max(maxY, CGFloat(sample.y))
        }
        let pad = max(40, inkPadding(for: stroke, frame: frame) * 2.5)
        return CGRect(
            x: frame.minX + minX * frame.width - pad,
            y: frame.minY + minY * frame.height - pad,
            width: (maxX - minX) * frame.width + 2 * pad,
            height: (maxY - minY) * frame.height + 2 * pad)
    }

    func updateLiveOverlayTipRectForCurrentState() {
        guard pencilKitProjection.superview != nil else { return }
        let frame = pageFrame
        let visiblePaper = frame.intersection(canvasRect)
        guard !visiblePaper.isNull, !visiblePaper.isEmpty else { return }
        let layers = desiredLiveOverlayLayers()
        for layer in layers {
            var unionRect = CGRect.null
            if let preview = formsPreviewStroke, inkLayer(for: preview) == layer {
                let rect = screenTipRect(for: preview.samples[...], stroke: preview, frame: frame)
                if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
            }
            if let live = legacyLiveStroke, !live.samples.isEmpty, inkLayer(for: live) == layer {
                let tailStart = (liveFrozenStrokeID == live.id && liveFrozenSampleCount > 0)
                    ? max(0, liveFrozenSampleCount - 2) : 0
                let tailRect = screenTipRect(for: live.samples[tailStart...], stroke: live, frame: frame)
                if !tailRect.isNull { unionRect = unionRect.isNull ? tailRect : unionRect.union(tailRect) }
                if !predictedGhostSamples.isEmpty {
                    let predRect = screenTipRect(for: predictedGhostSamples[...], stroke: live, frame: frame)
                    if !predRect.isNull { unionRect = unionRect.isNull ? predRect : unionRect.union(predRect) }
                }
                if live.tool == .drawShape, let shape = previewShape {
                    var preview = live
                    preview.setShape(shape)
                    let shapeRect = screenTipRect(for: preview.samples[...], stroke: preview, frame: frame)
                    if !shapeRect.isNull { unionRect = unionRect.isNull ? shapeRect : unionRect.union(shapeRect) }
                }
            }
            for entry in pendingHandoffStrokes where entry.layer == layer {
                let rect = screenTipRect(for: entry.stroke.samples[...], stroke: entry.stroke, frame: frame)
                if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
            }
            if activePencil != nil && tool == .eraser && !precisionEraserHiddenIDs.isEmpty {
                for (index, pieces) in eraserWorkingStrokes
                    where !pieces.isEmpty && page.strokes.indices.contains(index) {
                    let orig = page.strokes[index]
                    let targetLayer = orig.noteParent != nil ? 3 : inkLayer(for: orig)
                    guard targetLayer == layer else { continue }
                    // V113: O(1) cached normalized bounds instead of re-scanning every sample
                    // of every previously erased fragment at 120 Hz!
                    if let nb = eraserWorkingNormBounds[index], !nb.isNull && !nb.isEmpty {
                        let rect = CGRect(
                            x: frame.minX + nb.minX * frame.width,
                            y: frame.minY + nb.minY * frame.height,
                            width: nb.width * frame.width,
                            height: nb.height * frame.height
                        ).insetBy(dx: -24, dy: -24)
                        unionRect = unionRect.isNull ? rect : unionRect.union(rect)
                    } else {
                        for piece in pieces {
                            let rect = screenTipRect(for: piece.samples[...], stroke: piece, frame: frame)
                            if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
                        }
                    }
                }
            }
            if let handoffPieces = precisionEraserHandoffPieces[layer] {
                for piece in handoffPieces {
                    let rect = screenTipRect(for: piece.samples[...], stroke: piece, frame: frame)
                    if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
                }
            }
            if let directID = lassoDirectLiveStrokeID, let stroke = indexedStroke(withID: directID),
               inkLayer(for: stroke) == layer {
                let rect = screenTipRect(for: stroke.samples[...], stroke: stroke, frame: frame)
                if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
            }
            for editedID in lassoLiveEditedStrokeIDs {
                if let stroke = indexedStroke(withID: editedID), inkLayer(for: stroke) == layer {
                    let rect = screenTipRect(for: stroke.samples[...], stroke: stroke, frame: frame)
                    if !rect.isNull { unionRect = unionRect.isNull ? rect : unionRect.union(rect) }
                }
            }
            if layer == 3 && ((lassoTransformSnapshotActive && (dropTargetNoteID != nil || dragSourceNoteID != nil)) ||
                              lassoLiveSelectionTransform) {
                unionRect = visiblePaper
            }
            let clamped = unionRect.isNull ? .zero : unionRect.intersection(visiblePaper).integral
            pencilKitProjection.updateLiveTipRect(clamped, forLayer: layer)
        }
    }

    func scheduleLegacyLiveInkHandoff(for strokeID: UUID,
                                              after delay: TimeInterval? = nil,
                                              until deadline: TimeInterval? = nil) {
        let isTracked = legacyLiveStroke?.id == strokeID ||
            pendingHandoffStrokes.contains(where: { $0.stroke.id == strokeID })
        guard isTracked else { return }
        liveInkHandoffWork?.cancel()
        liveInkHandoffGeneration &+= 1
        let generation = liveInkHandoffGeneration
        let retryDeadline = deadline ?? CACurrentMediaTime() + 2.5
        let handoffDelay = delay ?? (1.0 / 60.0)
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.liveInkHandoffGeneration == generation else { return }
            if CACurrentMediaTime() < retryDeadline &&
                !self.pencilKitProjection.hasCurrentHighResolutionTilesForViewport() {
                self.scheduleLegacyLiveInkHandoff(for: strokeID,
                                                  after: 1.0 / 60.0,
                                                  until: retryDeadline)
                return
            }
            self.liveInkHandoffWork = nil
            self.pendingHandoffStrokes.removeAll { $0.stroke.id == strokeID }
            if self.legacyLiveStroke?.id == strokeID && self.activePencil == nil {
                self.legacyLiveStroke = nil
                self.resetLiveStrokeBacking()
            }
            self.syncActiveLiveOverlayLayers()
            self.pencilKitProjection.invalidateDecorations()
        }
        liveInkHandoffWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + handoffDelay, execute: work)
    }

    func clearLegacyLiveInk(includeHandoff: Bool = true) {
        if isMetalEngineActive {
            liveInkHandoffWork?.cancel()
            liveInkHandoffWork = nil
            liveInkHandoffGeneration &+= 1
            let hadLive = legacyLiveStroke != nil || metalPageScene.hasActiveLiveStroke ||
                (includeHandoff && !pendingHandoffStrokes.isEmpty)
            legacyLiveStroke = nil
            if includeHandoff {
                pendingHandoffStrokes.removeAll(keepingCapacity: true)
            }
            metalPageScene.clearLiveStrokes()
            if hadLive {
                syncMetalInteractiveStateAndRender()
            }
            return
        }
        liveInkHandoffWork?.cancel()
        liveInkHandoffWork = nil
        liveInkHandoffGeneration &+= 1
        let hadLive = legacyLiveStroke != nil || liveFrozenSampleCount > 0 ||
            (includeHandoff && !pendingHandoffStrokes.isEmpty)
        legacyLiveStroke = nil
        resetLiveStrokeBacking()
        pencilKitProjection.setLiveCrayonStroke(nil)
        zoomViewPanel.zoomProjectionView.setLiveCrayonStroke(nil)
        if includeHandoff {
            pendingHandoffStrokes.removeAll(keepingCapacity: true)
        }
        guard hadLive else { return }
        syncActiveLiveOverlayLayers()
        pencilKitProjection.invalidateDecorations()
    }

}
