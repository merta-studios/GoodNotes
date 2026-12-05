import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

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
        let minSquareToolsWidth: CGFloat = CGFloat(visibleToolCount) * 42 + 14 + overflowNormalW + overflowAccW + gapsW
        let needsReadOnlyScroll = isReadOnlyMode && (bounds.width < leftNavRightEdge + 12 + rightNavWidth)
        let needsCompactBar2 = isReadOnlyMode
            ? needsReadOnlyScroll
            : (bounds.width < (leftNavRightEdge + 14 + minSquareToolsWidth + 14 + rightNavWidth))
        let enteringCompactBar2 = needsCompactBar2 && !isBar2CompactScroll
        isBar2CompactScroll = needsCompactBar2

        if isReadOnlyMode {
            // V103 (#7): Dedicated compact/wide Read-Only layout with ZERO empty gap from hidden tools!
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
                        let ySquare = (secondBarHeight - buttonSize) * 0.5
                        button.frame = CGRect(x: cx, y: ySquare, width: buttonSize, height: buttonSize)
                    } else {
                        button.frame = CGRect(x: cx, y: barButtonY, width: buttonSize, height: buttonSize - 4)
                    }
                    cx += buttonSize + 2
                }
                addPageSelectedTile.layer.cornerRadius = 13
                addPageSelectedTile.frame = bar2Right[0].frame.insetBy(dx: 1, dy: 1)
                addPageSelectedTile.alpha = (penPanel is AddPagePopoverViewController && !addPageOpenedFromSidebar) ? 1 : 0
                shareSelectedTile.layer.cornerRadius = 13
                shareSelectedTile.frame = bar2Right[1].frame.insetBy(dx: 1, dy: 1)
                shareSelectedTile.alpha = (penPanel is SharePopoverViewController) ? 1 : 0
                moreSelectedTile.layer.cornerRadius = 13
                moreSelectedTile.frame = bar2Right[2].frame.insetBy(dx: 1, dy: 1)
                moreSelectedTile.alpha = (penPanel is MorePopoverViewController) ? 1 : 0
                bar2ScrollView.contentSize = CGSize(width: max(bounds.width, cx + 10), height: secondBarHeight)
            } else {
                bar2ScrollView.isScrollEnabled = false
                bar2ScrollView.contentSize = CGSize(width: bounds.width, height: secondBarHeight)
                if bar2ScrollView.contentOffset.x != 0 { bar2ScrollView.contentOffset = .zero }
                bar2CompactRightDivider.isHidden = true
                for (index, button) in bar2Right.enumerated() {
                    let rx = bounds.width - 13 - CGFloat(bar2Right.count - index) * 43
                    let ySquare = (secondBarHeight - buttonSize) * 0.5
                    button.frame = CGRect(x: rx, y: ySquare, width: buttonSize, height: buttonSize)
                }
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
            if !animatingSelectedTile && !animatingReadOnlyMode {
                selectedTile.frame = expandedReadOnlyButtonFrame()
            }
            selectedTile.isHidden = false
        } else if needsCompactBar2 {
            bar2ScrollView.isScrollEnabled = true
            bar2CompactLeftDivider.isHidden = false
            bar2CompactRightDivider.isHidden = false
            if !animatingToolRow {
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
                cx += 4
                bar2CompactRightDivider.frame = CGRect(x: cx, y: 9, width: 1, height: 28)
                cx += 8
                for button in bar2Right {
                    let ySquare = (secondBarHeight - buttonSize) * 0.5
                    button.frame = CGRect(x: cx, y: ySquare, width: buttonSize, height: buttonSize)
                    cx += buttonSize + 2
                }
                addPageSelectedTile.layer.cornerRadius = 13
                addPageSelectedTile.frame = bar2Right[0].frame.insetBy(dx: 1, dy: 1)
                addPageSelectedTile.alpha = (penPanel is AddPagePopoverViewController && !addPageOpenedFromSidebar) ? 1 : 0
                shareSelectedTile.layer.cornerRadius = 13
                shareSelectedTile.frame = bar2Right[1].frame.insetBy(dx: 1, dy: 1)
                shareSelectedTile.alpha = (penPanel is SharePopoverViewController) ? 1 : 0
                moreSelectedTile.layer.cornerRadius = 13
                moreSelectedTile.frame = bar2Right[2].frame.insetBy(dx: 1, dy: 1)
                moreSelectedTile.alpha = (penPanel is MorePopoverViewController) ? 1 : 0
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
                        ? bar2Left[3].frame
                        : selectedButton.frame.insetBy(dx: 1, dy: 1)
                    syncToolChevrons()
                }
                selectedTile.isHidden = false
                bar2ScrollView.contentSize = CGSize(width: max(bounds.width, cx + 10), height: secondBarHeight)
                if enteringCompactBar2 {
                    scrollBar2ToActiveTool(animated: false)
                }
            }
        } else {
            bar2ScrollView.isScrollEnabled = false
            bar2ScrollView.contentSize = CGSize(width: bounds.width, height: secondBarHeight)
            if bar2ScrollView.contentOffset.x != 0 {
                bar2ScrollView.contentOffset = .zero
            }
            bar2CompactLeftDivider.isHidden = true
            bar2CompactRightDivider.isHidden = true
            for (index, button) in bar2Left.enumerated() {
                if index == 0 {
                    // V97 (#9): Square frame matching Bar 2 tool buttons so sidebarSelectedTile
                    // is an exact square (40×40) identical to selectedTile.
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
            addPageSelectedTile.layer.cornerRadius = 13
            addPageSelectedTile.frame = bar2Right[0].frame.insetBy(dx: 1, dy: 1)
            addPageSelectedTile.alpha = (penPanel is AddPagePopoverViewController && !addPageOpenedFromSidebar) ? 1 : 0
            shareSelectedTile.layer.cornerRadius = 13
            shareSelectedTile.frame = bar2Right[1].frame.insetBy(dx: 1, dy: 1)
            shareSelectedTile.alpha = (penPanel is SharePopoverViewController) ? 1 : 0
            moreSelectedTile.layer.cornerRadius = 13
            moreSelectedTile.frame = bar2Right[2].frame.insetBy(dx: 1, dy: 1)
            moreSelectedTile.alpha = (penPanel is MorePopoverViewController) ? 1 : 0
            // V103 (#4): In wide 3-zone mode, EVERY tool tile remains a crisp 42×42 square
            // (narrower widths already transitioned smoothly to unified horizontal scrolling!).
            if !animatingToolRow {
            let gap: CGFloat = bounds.width < 1060 ? 3 : 5
            let toolSide: CGFloat = 42
            let activeExtra: CGFloat = 14
            let lassoWidth: CGFloat = tool == .lasso && preparedTool == nil ? (toolSide + activeExtra) : toolSide
            let laserWidth: CGFloat = preparedTool == .laser ? (toolSide + activeExtra) : toolSide
            let normalW = orderedNormalTools.reduce(CGFloat(0)) {
                $0 + ($1 == .laser ? laserWidth : toolSide) + gap
            }
            let normOverflowW: CGFloat = showNormalOverflow ? (overflowSide + gap) : 0
            let hasRightSection = !orderedAccessories.isEmpty || showAccessoryOverflow
            let dividerW: CGFloat = hasRightSection ? gap : 0
            let accW = CGFloat(orderedAccessories.count) * (toolSide + gap)
            let accOverflowW: CGFloat = showAccessoryOverflow ? (overflowSide + gap) : 0
            let total = max(0, lassoWidth + 2 * gap + normalW + normOverflowW + dividerW + accW + accOverflowW - gap)
            var x = (bounds.width - total) / 2
            let y = (secondBarHeight - toolSide) / 2
            if !animatingLassoWidth { lassoButton.frame = CGRect(x: x, y: y, width: lassoWidth, height: toolSide) }
            x += lassoWidth + 2 * gap
            for nTool in orderedNormalTools {
                let pair = normalToolViewPair(nTool)
                let width = nTool == .laser ? laserWidth : toolSide
                if nTool == .laser {
                    pair.button.iconTrailingSpace = preparedTool == .laser ? 17 : 0
                    if !animatingLaserWidth {
                        pair.button.frame = CGRect(x: x, y: y, width: width, height: toolSide)
                        pair.hover.frame = pair.button.frame.insetBy(dx: 1, dy: 1)
                        laserChevron.frame = CGRect(x: width - 20, y: (toolSide - 12) / 2,
                                                    width: 12, height: 12)
                    }
                } else {
                    pair.button.frame = CGRect(x: x, y: y, width: width, height: toolSide)
                    pair.hover.frame = pair.button.frame.insetBy(dx: 1, dy: 1)
                }
                x += width + gap
            }
            if showNormalOverflow {
                normalOverflowButton.frame = CGRect(
                    x: x, y: (secondBarHeight - overflowSide) * 0.5,
                    width: overflowSide, height: overflowSide)
                x += overflowSide + gap
            }
            rightToolsDivider.isHidden = !hasRightSection
            if hasRightSection {
                rightToolsDivider.frame = CGRect(x: x - 0.5, y: 9, width: 1, height: 28)
                x += gap
            }
            for acc in orderedAccessories {
                let pair = accessoryViewPair(acc)
                pair.button.frame = CGRect(x: x, y: y, width: toolSide, height: toolSide)
                pair.hover.frame = pair.button.frame.insetBy(dx: 1, dy: 1)
                if let tile = pair.tile {
                    let tileRect = pair.button.frame.insetBy(dx: 1, dy: 1)
                    tile.bounds = CGRect(origin: .zero, size: tileRect.size)
                    tile.center = CGPoint(x: tileRect.midX, y: tileRect.midY)
                    tile.layer.cornerRadius = min(13, tileRect.height * 0.32)
                }
                x += toolSide + gap
            }
            if showAccessoryOverflow {
                accessoryOverflowButton.frame = CGRect(
                    x: x, y: (secondBarHeight - overflowSide) * 0.5,
                    width: overflowSide, height: overflowSide)
                x += overflowSide + gap
            }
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
        }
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
