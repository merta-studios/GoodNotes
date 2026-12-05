import UIKit
import GoodNotesEngine

// MARK: - NotebookView+ToolsAndHistory.swift

extension NotebookView {
    func applyTheme() {
        let dark = traitCollection.userInterfaceStyle == .dark
        // V107 (#3): All page shadows live exclusively inside `pageShadowsContainer` behind
        // every sheet — never on `fingerScrollContent` or `activePaperSheet` directly.
        fingerScrollContent.layer.shadowOpacity = 0
        MultiPageShadowStyle.clear(from: activePaperSheet.layer)
        for backdrop in pageShadowBackdrops.values {
            backdrop.applyTheme(dark: dark)
        }
        for backdrop in recycledShadowBackdrops {
            backdrop.applyTheme(dark: dark)
        }
        for slot in passivePageSlots.values {
            slot.applyTheme(dark: dark)
        }
        for slot in recycledPassiveSlots {
            slot.applyTheme(dark: dark)
        }
        zoomViewPanel.applyTheme()
        floatingBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        historyBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        compactStickyShape.fillColor = AppTheme.surface.resolvedColor(with: traitCollection).cgColor
        compactStickyBorder.strokeColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        // V105 (#16): Use thicker official B06UndoThick icons (matching Squeeze Bar),
        // horizontally mirrored for Redo!
        let thickUndoName = "B06UndoThick" + (dark ? "White" : "Black")
        let thickUndoImg = UIImage(named: thickUndoName, in: .module, compatibleWith: nil)
            .map { raw in
                UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { _ in
                    raw.draw(in: CGRect(x: 0, y: 0, width: 24, height: 24))
                }.withRenderingMode(.alwaysOriginal)
            }
        if let thickUndoImg {
            undoButton.setArtwork(thickUndoImg)
            redoButton.setArtwork(thickUndoImg.withHorizontallyFlippedOrientation())
        } else {
            undoButton.setArtwork(BlattwerkArtwork.fixed("BWUndo" + (dark ? "White" : "Black"), traits: traitCollection))
            redoButton.setArtwork(BlattwerkArtwork.fixed("BWRedo" + (dark ? "White" : "Black"), traits: traitCollection))
        }
        undoButton.updateAppearance()
        redoButton.updateAppearance()
        updateToolArtwork()
        penDock.display(activePenFamily, options: penSettings.options(activePenFamily))
        sizeButtons.forEach { $0.setNeedsDisplay() }
        squeezeRing.refreshAppearance()
        undoTimeline.setNeedsDisplay()
    }

    /// V104 (#3) / V106 (#2) / V110 (#8, #9): Suppress button & hover haptics ONLY during active
    /// user scrolling of Bar 2 or Bar 3 — NEVER lock buttons or haptics after programmatic scroll/layout!
    var isAnyToolbarScrolling: Bool {
        let bar2ActiveDrag = bar2ScrollView.isTracking || bar2ScrollView.isDragging || bar2ScrollView.isDecelerating
        return (bar2ScrollMovedDuringDrag && bar2ActiveDrag) ||
        bar2ScrollView.isDragging || bar2ScrollView.isDecelerating ||
        compactStickyScroll.isDragging || compactStickyScroll.isDecelerating ||
        floatingBarScroll.isDragging || floatingBarScroll.isDecelerating ||
        penDock.colorsScroll.isDragging || penDock.colorsScroll.isDecelerating ||
        (CACurrentMediaTime() - lastToolbarScrollTime) < 0.12
    }

    // UIKit chooses whether a Pencil Pro actually produces tactile feedback.
    // Request it only for successfully activated buttons, never passive hover or scrolling.
    func buttonFeedback(_ button: UIView, wasPencil: Bool) {
        guard !isAnyToolbarScrolling else { return }
        // V106 (#2) / V110 (#9): Reliable haptics on Bar 2, Bar 3, Compact Sticky Bar, and History
        // for BOTH Apple Pencil Pro (canvasFeedback) and finger taps (selectionFeedback)!
        let inToolbar = button.isDescendant(of: barContainer) ||
            button.isDescendant(of: floatingBar) ||
            button.isDescendant(of: compactStickyBar3) ||
            button.isDescendant(of: historyBar)
        guard inToolbar else { return }
        let location = button.convert(CGPoint(x: button.bounds.midX,
                                              y: button.bounds.midY), to: self)
        if wasPencil {
            AppSettingsStore.shared.recordApplePencilInputIfNeeded()
            if #available(iOS 17.5, *) {
                // The view-bound selection generator only addresses selection UI;
                // Pencil Pro contact needs a canvas feedback event at the tip.
                canvasFeedback.pathCompleted(at: location)
                canvasFeedback.prepare()
            } else {
                shapeFeedback.impactOccurred()
                shapeFeedback.prepare()
            }
        } else {
            if #available(iOS 17.5, *) {
                selectionFeedback.selectionChanged(at: location)
                selectionFeedback.prepare()
            } else {
                legacyFeedback.selectionChanged()
                legacyFeedback.prepare()
            }
        }
    }

    func interactionFeedback(_ button: UIView, pencil: Bool) {
        guard !isAnyToolbarScrolling else { return }
        if pencil {
            AppSettingsStore.shared.recordApplePencilInputIfNeeded()
            let location = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: self)
            if #available(iOS 17.5, *) {
                canvasFeedback.pathCompleted(at: location)
                canvasFeedback.prepare()
            } else {
                shapeFeedback.impactOccurred()
                shapeFeedback.prepare()
            }
            return
        }
        let position = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: self)
        if #available(iOS 17.5, *) {
            selectionFeedback.selectionChanged(at: position)
            selectionFeedback.prepare()
        } else { legacyFeedback.selectionChanged(); legacyFeedback.prepare() }
    }

    func configure(_ button: ToolButton, image: String, label: String, action: Selector) {
        button.setArtwork(UIImage(named: image, in: .module, compatibleWith: nil))
        // The icon asset uses alwaysOriginal; ToolButton animates its own
        // background for highlight and hover without deprecated UIButton APIs.
        button.layer.cornerRadius = 10
        button.accessibilityLabel = label
        button.accessibilityHint = "Zeichenwerkzeug auswählen"
        // Commit only on successful release inside the button; dragging away
        // or cancelling must leave the white selection on its previous tool.
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    @objc func selectLasso(_ sender: ToolButton) {
        guard !isAnyToolbarScrolling else { return }
        select(.lasso, from: sender)
    }
    func selectPrepared(_ kind: PreparedTool, from button: ToolButton,
                                userInitiated: Bool = true) {
        guard activePencil == nil, !isAnyToolbarScrolling else { return }
        if preparedPanelKind == kind {
            if userInitiated { buttonFeedback(button, wasPencil: button.wasPressedByPencil) }
            closePreparedPanel(restoreTool: true)
            return
        }
        // V106 (#8): Capture open Laser popover state BEFORE closing unrelated popovers so
        // tapping Laser again while its popover is open closes it instead of reopening!
        let hadLaserPopoverOpen = (preparedTool == .laser && kind == .laser && openPopover == .laser)
        let hadOpenPopoverForSamePrepared = (preparedTool == kind && (openPopover != nil || penPanel != nil))
        // V104 (#15/#16): Close any unrelated open popovers & deactivate Zoom View Mode
        // (Zoom View is mutually exclusive with Text, Objects, Images, Forms, Notes, Laser, Tables).
        dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
        if isZoomViewActive { setZoomViewActive(false, animated: true) }
        if hadLaserPopoverOpen || hadOpenPopoverForSamePrepared {
            if userInitiated { buttonFeedback(button, wasPencil: button.wasPressedByPencil) }
            return
        }
        if preparedTool == .text && kind != .text {
            commitActiveTextEditing(returnIfUnpinned: false)
        }
        // V92: Switching away from `.text` to any other prepared tool expires the Red Pin!
        if kind != .text && (isTextToolPinned || returnToTextToolWhenCleared) {
            isTextToolPinned = false
            returnToTextToolWhenCleared = false
            refreshTextDock()
        }
        if kind == .text && preparedTool != .text {
            if let prevPrepared = preparedTool, !prevPrepared.isTransientPanel {
                preparedBeforeTextTool = prevPrepared
            } else {
                preparedBeforeTextTool = nil
            }
            toolBeforeTextTool = preparedTool == nil ? tool : lastNonEraserTool
        }
        // V99 (#5): Transient panel tools (`Objekte`, `Bilder`, `Tabelle`) ignore each other
        // mutually when remembering the previously active tool.
        if kind.isTransientPanel && preparedTool?.isTransientPanel != true {
            preparedBeforePreparedPanel = preparedTool
            toolBeforePreparedPanel = tool
        }
        if userInitiated { buttonFeedback(button, wasPencil: button.wasPressedByPencil) }
        closePenPanel(animated: false)
        if preparedTool == kind {
            if kind.isTransientPanel {
                // A freshly restored session has a selected prepared tool
                // but no transient window. Reopen it on the first tap.
                if preparedPanelKind == nil {
                    toolBeforePreparedPanel = lastNonEraserTool
                    preparedBeforePreparedPanel = nil
                    showPreparedPanel(kind)
                } else { closePreparedPanel(restoreTool: true) }
                return
            }
            if kind == .laser {
                // Laser has no Bar 3. The selected Bar-2 button is the
                // type-window opener; showPopover owns repeat-tap toggling.
                showPopover(.laser)
            } else {
                closePopover(animated: false)
                if kind.hasEmptyDock { setFloatingHidden(!floatingHidden) }
            }
            if kind == .laser {
                laserChevron.layer.removeAllAnimations()
                laserChevron.isHidden = false
                laserChevron.alpha = 1
                laserChevron.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
                selectedTile.layer.removeAllAnimations()
                selectedTile.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
                UIView.animate(withDuration: 0.18) {
                    self.laserChevron.transform = .identity
                    self.selectedTile.transform = .identity
                }
            }
            return
        }
        closePopover(animated: false)
        clearSelection() // A Lasso selection never belongs to a prepared tool.
        let comingFromLasso = tool == .lasso && preparedTool == nil && kind == .laser
        let oldTile = selectedTile.layer.presentation()?.frame ?? selectedTile.frame
        let rowStart = captureToolRow()
        selectedTile.layer.removeAllAnimations()
        let wasVisible = !floatingBar.isHidden && !floatingHidden
        let departing = wasVisible ? floatingBar.snapshotView(afterScreenUpdates: false) : nil
        departing?.bounds = floatingBar.bounds
        departing?.center = floatingBar.layer.presentation()?.position ?? floatingBar.center
        departing?.transform = floatingBar.transform
        if !compactStickyActive, let departing {
            departing.isUserInteractionEnabled = false
            insertSubview(departing, belowSubview: barContainer)
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) {
                departing.center = self.offscreenCenter(for: self.floatingDock)
            } completion: { _ in departing.removeFromSuperview() }
        }
        preparedTool = kind
        tool = .fineliner // Placeholder selection is not an ink family.
        // V105 (#26): Persist last tool/sub-tool EXCEPT excluded tools (Table, Ruler, Zoom View)
        // and transient popovers (Images, Objects).
        if kind != .table && !kind.isTransientPanel {
            UserDefaults.standard.set(kind.rawValue, forKey: "goodnotes.preparedTool")
            UserDefaults.standard.set(kind.rawValue, forKey: PreferenceKey.tool)
        }
        floatingHidden = false
        floatingBar.isHidden = isTopBarsHidden || !kind.hasEmptyDock
        configureFloating(square: false, edge: compactStickyActive ? .top : floatingDock)
        if compactStickyActive {
            layoutCompactStickyBar3()
            compactStickyScroll.setContentOffset(.zero, animated: true)
        } else if kind.hasEmptyDock && !isTopBarsHidden {
            floatingVisibilityEpoch += 1
            let epoch = floatingVisibilityEpoch
            animatingFloatingVisibility = true
            floatingBar.layer.removeAllAnimations()
            floatingBar.center = offscreenCenter(for: floatingDock)
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) {
                self.floatingBar.center = self.dockCenter(self.floatingDock)
            } completion: { _ in
                guard self.floatingVisibilityEpoch == epoch else { return }
                self.animatingFloatingVisibility = false
                self.setNeedsLayout()
            }
        }
        selectedTileEpoch &+= 1
        let tileEpoch = selectedTileEpoch
        let lassoWasVisible = comingFromLasso || (!lassoChevron.isHidden && lassoChevron.alpha > 0.01)
        let laserWasVisible = !laserChevron.isHidden && laserChevron.alpha > 0.01
        let laserWillShow = kind == .laser
        animatingSelectedTile = true
        animatingLassoWidth = false
        animatingLaserWidth = false
        animatingToolRow = false
        let tempDelta = updateBar2TempToolModels(fromSettingsChange: false)
        refreshSelection()
        setNeedsLayout()
        layoutIfNeeded()
        let destination = button.frame.insetBy(dx: 1, dy: 1)
        let rowTarget = captureToolRow(presentation: false)
        animateToolRow(from: rowStart, to: rowTarget)
        animateBar2TempTools(appearing: tempDelta.appearing, disappearing: tempDelta.disappearing, animated: true)
        lassoChevron.layer.removeAllAnimations()
        laserChevron.layer.removeAllAnimations()
        lassoChevron.transform = .identity
        laserChevron.transform = .identity
        lassoChevron.isHidden = !lassoWasVisible
        lassoChevron.alpha = lassoWasVisible ? 1 : 0
        laserChevron.isHidden = !(laserWasVisible || laserWillShow)
        laserChevron.alpha = laserWasVisible ? 1 : 0
        // One white selection surface slides across the whole row; neither
        // end is replaced by a newly popping pill/snapshot.
        selectedTile.frame = oldTile
        selectedTile.alpha = 1
        selectedTile.transform = .identity
        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
            self.selectedTile.frame = destination
            self.selectedTile.transform = .identity
            self.selectedTile.alpha = 1
            self.lassoChevron.alpha = 0
            self.laserChevron.alpha = laserWillShow ? 1 : 0
        } completion: { _ in
            guard self.selectedTileEpoch == tileEpoch else { return }
            self.animatingSelectedTile = false
            self.syncToolChevrons()
            self.setNeedsLayout()
        }
        updateHoverCursor()
        scrollBar2ToActiveTool(animated: true)
        if isTimerBarVisible { layoutTimerBar(animated: true) }
        if kind.isTransientPanel { showPreparedPanel(kind) }
        // Laser type selection lives in the Bar-2 window; no Laser Bar 3.
    }

    /// V85 (#3): Single debounced Apple Pencil / haptic emitter for all canvas
    /// snapping & shape-recognition events so back-to-back snaps (e.g. straight-
    /// line recognition immediately followed by 90° snap) never double-buzz.
    func emitCanvasSnapFeedback(at location: CGPoint,
                                        pathCompleted: Bool = false,
                                        isPencil: Bool = true,
                                        minInterval: TimeInterval = 0.28) {
        let now = CACurrentMediaTime()
        guard now - lastCanvasSnapFeedbackTime >= minInterval else { return }
        lastCanvasSnapFeedbackTime = now
        if isPencil {
            if #available(iOS 17.5, *) {
                if pathCompleted {
                    canvasFeedback.pathCompleted(at: location)
                } else {
                    canvasFeedback.alignmentOccurred(at: location)
                }
                canvasFeedback.prepare()
            } else {
                shapeFeedback.impactOccurred()
                shapeFeedback.prepare()
            }
        } else {
            legacyFeedback.selectionChanged()
            legacyFeedback.prepare()
        }
    }

    func layoutPreparedPanel() {
        // V104 (#7): Never overwrite bottom-sheet frame while the user is actively dragging it downward!
        if preparedPanel.isInteractivelyDraggingSheet { return }
        guard let kind = preparedPanelKind,
              let opener = preparedButtons.first(where: { $0.0 == kind })?.1 else { return }
        let isSheet = usesBottomSheetPopovers
        preparedPanel.isBottomSheet = isSheet
        let anchor = opener.convert(opener.bounds, to: self)
        let width: CGFloat
        let height: CGFloat
        let contentW: CGFloat
        let top: CGFloat
        let below: Bool
        if isSheet {
            let prefW: CGFloat = kind == .images ? 364 : kind == .stickers ? 382 : 360
            let prefH: CGFloat = kind == .images
                ? (68 + ImagePickerGridView.preferredGridHeight(forContentWidth: min(prefW, max(300, bounds.width))) + 12)
                : kind == .stickers ? 504 : 320
            let sheet = bottomSheetFrame(preferredSize: CGSize(width: prefW, height: prefH))
            preparedPanel.resetAnchorToCenter()
            preparedPanel.setAnchorSafeFrame(sheet)
            let bodyH = max(1, sheet.height - 18)
            contentW = sheet.width
            width = sheet.width
            // Keep header pinned & let internal photo/object grids scroll smoothly inside the sheet!
            height = (kind == .images || kind == .stickers) ? bodyH : max(bodyH, prefH)
            preparedPanel.contentView.contentSize = CGSize(width: contentW, height: height)
            preparedPanel.contentView.isScrollEnabled = !(kind == .images || kind == .stickers) && height > bodyH + 1
            top = 0
            below = true
        } else {
            if kind == .images {
                width = min(364, bounds.width - 24)
                let gridH = ImagePickerGridView.preferredGridHeight(forContentWidth: width)
                let maxH = max(240, bounds.height - safeAreaInsets.bottom - anchor.maxY - 24)
                height = min(maxH, 68 + gridH + 12)
            } else if kind == .stickers {
                // V98 (#13): Slightly taller window for "Objekte" (header + category label + 3-col grid + bottom category bar).
                width = min(382, bounds.width - 24)
                let maxH = max(320, bounds.height - safeAreaInsets.bottom - anchor.maxY - 24)
                height = min(maxH, 504)
            } else {
                let side = min(360, bounds.width - 24, bounds.height - 92)
                width = side
                height = min(320, side)
            }
            contentW = width
            below = anchor.maxY + height + 12 <= bounds.height - safeAreaInsets.bottom
            let x = min(max(workspaceLeft + 12, anchor.midX - width / 2), bounds.width - width - 12)
            let y = below ? anchor.maxY + 8 : max(12, anchor.minY - height - 8)
            preparedPanel.setAnchorSafeFrame(CGRect(x: x, y: y, width: width, height: height))
            preparedPanel.pointerEdge = below ? .top : .bottom
            preparedPanel.pointerX = anchor.midX - x
            let bodyHeight = max(1, height - 12)
            preparedPanel.contentView.contentSize = CGSize(width: width, height: bodyHeight)
            top = below ? 12 : 0
        }
        _ = contentW
        if kind == .images {
            // V105 (#19): Settings / Locked Images removed from Images panel (unlocking now happens
            // directly on canvas by tapping the locked Image/Text!).
            showingImageSettings = false
            let btnSide: CGFloat = 42
            let btnY = top + 14
            let gap: CGFloat = 8
            preparedPanelClose.frame = CGRect(x: width - 16 - btnSide, y: btnY,
                                              width: btnSide, height: btnSide)
            preparedPanelAdd.frame = CGRect(x: preparedPanelClose.frame.minX - gap - btnSide,
                                            y: btnY, width: btnSide, height: btnSide)
            preparedPanelAdd.isHidden = false
            preparedPanelSettings.isHidden = true
            preparedPanelBack.isHidden = true
            preparedPanelTitle.textAlignment = .left
            let titleX: CGFloat = 22
            let titleRight: CGFloat = preparedPanelAdd.frame.minX - 8
            preparedPanelTitle.frame = CGRect(x: titleX, y: top + 15,
                                              width: max(40, titleRight - titleX), height: 40)
            let contentTop = top + 66
            let contentFrame = CGRect(x: 0, y: contentTop,
                                      width: width,
                                      height: max(40, height - contentTop - (below ? 4 : 16)))
            imagePickerGrid.frame = contentFrame
            imageSettingsView.frame = contentFrame
            imagePickerGrid.isHidden = false
            imageSettingsView.isHidden = true
            objectsBrowserView.isHidden = true
            objectsSettingsView.isHidden = true
        } else if kind == .stickers {
            // V98 (#13): Top-left Liquid Glass Settings (or Back in Settings), centered title, top-right Close.
            let inSettings = showingObjectsSettings
            let btnSide: CGFloat = 42
            let btnY = top + 12
            preparedPanelSettings.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
            preparedPanelBack.frame = CGRect(x: 14, y: btnY, width: btnSide, height: btnSide)
            preparedPanelClose.frame = CGRect(x: width - 14 - btnSide, y: btnY,
                                              width: btnSide, height: btnSide)
            preparedPanelAdd.isHidden = true
            preparedPanelSettings.isHidden = inSettings
            preparedPanelBack.isHidden = !inSettings
            preparedPanelTitle.textAlignment = .center
            let titleLeft = preparedPanelSettings.frame.maxX + 8
            let titleRight = preparedPanelClose.frame.minX - 8
            preparedPanelTitle.frame = CGRect(x: titleLeft, y: top + 13,
                                              width: max(60, titleRight - titleLeft), height: 40)
            let contentTop = top + 62
            let contentFrame = CGRect(x: 0, y: contentTop,
                                      width: width,
                                      height: max(60, height - contentTop - (below ? 0 : 12)))
            objectsBrowserView.frame = contentFrame
            objectsSettingsView.frame = contentFrame
            objectsBrowserView.isHidden = inSettings
            objectsSettingsView.isHidden = !inSettings
            imagePickerGrid.isHidden = true
            imageSettingsView.isHidden = true
        } else {
            preparedPanelTitle.textAlignment = .left
            preparedPanelTitle.frame = CGRect(x: 24, y: top + 17,
                                              width: width - 100, height: 40)
            preparedPanelClose.frame = CGRect(x: width - 70, y: top + 9,
                                              width: 54, height: 54)
            preparedPanelAdd.isHidden = true
            preparedPanelSettings.isHidden = true
            preparedPanelBack.isHidden = true
            imagePickerGrid.isHidden = true
            imageSettingsView.isHidden = true
            objectsBrowserView.isHidden = true
            objectsSettingsView.isHidden = true
        }
    }

    func showPreparedPanel(_ kind: PreparedTool) {
        preparedPanelKind = kind
        showingImageSettings = false
        showingObjectsSettings = false
        updateHoverCursor()
        preparedPanelTitle.text = kind.title
        // V100 (#5): Proportionally sized icons inside compact 42×42 Liquid Glass buttons.
        preparedPanelClose.setSymbol(name: "xmark", pointSize: 13.5, weight: .semibold)
        preparedPanelBack.setSymbol(name: "chevron.left", pointSize: 14.0, weight: .semibold)
        if kind == .images {
            preparedPanelSettings.accessibilityLabel = "Bild-Einstellungen"
            refreshImageAddMenu()
        } else if kind == .stickers {
            preparedPanelSettings.accessibilityLabel = "Objekte-Einstellungen"
            objectsSettingsView.presenterViewController = hostViewController ?? window?.rootViewController
        }
        preparedPanel.layer.removeAllAnimations()
        preparedPanel.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        preparedPanel.transform = .identity
        layoutPreparedPanel()
        if kind == .images {
            // V87 (#12): Always reload recent photos & reset scroll position to top.
            imagePickerGrid.prepareForPresentation()
        } else if kind == .stickers {
            // V98 (#13): Always open on pinned "Zuletzt" category first.
            objectsBrowserView.prepareForPresentation()
            objectsSettingsView.reload()
        }
        preparedPanel.isHidden = false
        preparedPanel.isUserInteractionEnabled = true
        bringSubviewToFront(preparedPanel)
        bringSubviewToFront(hoverOverlay)
        if preparedPanel.isBottomSheet {
            showSheetBackdrop(below: preparedPanel, animated: true)
            preparedPanel.alpha = 1
            preparedPanel.transform = CGAffineTransform(translationX: 0, y: preparedPanel.frame.height + 24)
            UIView.animate(withDuration: 0.34, delay: 0,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0.14,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.preparedPanel.transform = .identity
            }
        } else {
            preparedPanel.alpha = 0
            preparedPanel.pinAnimationToPointer()
            preparedPanel.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.79, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.preparedPanel.alpha = 1
                self.preparedPanel.transform = .identity
            }
        }
    }

    /// V87 (#10) / V98 (#12): Restores the previously active tool when the Images,
    /// Objects, or Table window is dismissed without inserting.
    func restoreToolAfterPreparedPanel() {
        guard preparedTool?.isTransientPanel == true else { return }
        if let previous = preparedBeforePreparedPanel, !previous.isTransientPanel,
           let button = preparedButtons.first(where: { $0.0 == previous })?.1 {
            selectPrepared(previous, from: button, userInitiated: false)
        } else {
            select(toolBeforePreparedPanel)
        }
    }

    /// V87 (#8): Computes a comfortable vertical insertion anchor centered where
    /// the Images window body sits (using `frame.midX/midY`, NOT `center`, which
    /// `pinAnimationToPointer()` shifts up to the top pointer right under Bar 2).
    func imageInsertionAnchorScreenPoint() -> CGPoint {
        let panelFrame = preparedPanel.frame
        let rawX = panelFrame.width > 40 ? panelFrame.midX : bounds.midX
        let rawY = panelFrame.height > 40 ? panelFrame.midY : canvasRect.midY
        let minY = canvasRect.minY + min(140, canvasRect.height * 0.25)
        let maxY = canvasRect.maxY - min(110, canvasRect.height * 0.18)
        let clampedY = max(minY, min(maxY, rawY))
        let clampedX = max(canvasRect.minX + 40, min(canvasRect.maxX - 40, rawX))
        return CGPoint(x: clampedX, y: clampedY)
    }

    /// Bar-3 edits and history changes must not leave stale windows open.
    /// The settings panel itself stays open while its own controls are used.
    func dismissBar3Windows(keepPenPanel: Bool = false) {
        if !keepPenPanel { closePenPanel(animated: true) }
        if openPopover != nil { closePopover(animated: true) }
        if preparedPanelKind != nil { closePreparedPanel(restoreTool: false) }
    }

    func closePreparedPanel(restoreTool: Bool) {
        guard let kind = preparedPanelKind else { return }
        preparedPanelKind = nil
        showingImageSettings = false
        showingObjectsSettings = false
        preparedPanel.layer.removeAllAnimations()
        preparedPanel.isUserInteractionEnabled = false
        if preparedPanel.isBottomSheet {
            hideSheetBackdropIfNoSheet(animated: true)
            let slideY = preparedPanel.frame.height + 24
            UIView.animate(withDuration: 0.24, delay: 0,
                           options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
                self.preparedPanel.transform = CGAffineTransform(translationX: 0, y: slideY)
            } completion: { _ in
                guard self.preparedPanelKind == nil else { return }
                self.preparedPanel.isHidden = true
                self.preparedPanel.transform = .identity
            }
        } else {
            UIView.animate(withDuration: 0.17, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.preparedPanel.alpha = 0
                self.preparedPanel.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            } completion: { _ in
                guard self.preparedPanelKind == nil else { return }
                self.preparedPanel.isHidden = true
                self.preparedPanel.transform = .identity
            }
        }
        if restoreTool && preparedTool == kind {
            // Images and objects are transient placeholders, never each
            // other's remembered tool. Returning is automatic: no button haptic.
            restoreToolAfterPreparedPanel()
        }
    }

    @objc func closePreparedPanelButton(_ sender: GlassCloseButton) {
        closePreparedPanel(restoreTool: true)
    }

    func animateImagePanelTransition(toSettings: Bool) {
        let outgoing: UIView = toSettings ? imagePickerGrid : imageSettingsView
        let incoming: UIView = toSettings ? imageSettingsView : imagePickerGrid
        let shift: CGFloat = max(240, preparedPanel.contentView.bounds.width) * (toSettings ? 1 : -1)

        showingImageSettings = toSettings
        preparedPanelTitle.text = toSettings ? "Einstellungen" : "Bilder"
        if toSettings { refreshLockedImagesSettingsList() }
        layoutPreparedPanel()

        // V89: Real-view smooth horizontal slide matching Pen Settings / Pen Palette
        // (0.36s .curveEaseInOut, no snapshot glitch or alpha flash).
        outgoing.layer.removeAllAnimations()
        incoming.layer.removeAllAnimations()
        outgoing.isHidden = false
        outgoing.alpha = 1
        outgoing.transform = .identity
        incoming.isHidden = false
        incoming.alpha = 1
        incoming.transform = CGAffineTransform(translationX: shift, y: 0)

        UIView.animate(withDuration: 0.36, delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
            outgoing.transform = CGAffineTransform(translationX: -shift, y: 0)
            incoming.transform = .identity
        } completion: { _ in
            outgoing.isHidden = true
            outgoing.transform = .identity
            incoming.transform = .identity
        }
    }

    func animateObjectsPanelTransition(toSettings: Bool) {
        let outgoing: UIView = toSettings ? objectsBrowserView : objectsSettingsView
        let incoming: UIView = toSettings ? objectsSettingsView : objectsBrowserView
        let shift: CGFloat = max(240, preparedPanel.contentView.bounds.width) * (toSettings ? 1 : -1)

        showingObjectsSettings = toSettings
        preparedPanelTitle.text = toSettings ? "Einstellungen" : "Objekte"
        if toSettings {
            objectsSettingsView.presenterViewController = hostViewController ?? window?.rootViewController
            objectsSettingsView.reload()
        }
        layoutPreparedPanel()

        outgoing.layer.removeAllAnimations()
        incoming.layer.removeAllAnimations()
        outgoing.isHidden = false
        outgoing.alpha = 1
        outgoing.transform = .identity
        incoming.isHidden = false
        incoming.alpha = 1
        incoming.transform = CGAffineTransform(translationX: shift, y: 0)

        UIView.animate(withDuration: 0.34, delay: 0,
                       options: [.curveEaseInOut, .beginFromCurrentState, .allowUserInteraction]) {
            outgoing.transform = CGAffineTransform(translationX: -shift, y: 0)
            incoming.transform = .identity
        } completion: { _ in
            outgoing.isHidden = true
            outgoing.transform = .identity
            incoming.transform = .identity
        }
    }

    @objc func openImageToolSettingsButton(_ sender: GlassIconButton) {
        if preparedPanelKind == .images && !showingImageSettings {
            animateImagePanelTransition(toSettings: true)
        } else if preparedPanelKind == .stickers && !showingObjectsSettings {
            animateObjectsPanelTransition(toSettings: true)
        }
    }

    @objc func backFromImageToolSettingsButton(_ sender: GlassBackButton) {
        if preparedPanelKind == .images && showingImageSettings {
            animateImagePanelTransition(toSettings: false)
        } else if preparedPanelKind == .stickers && showingObjectsSettings {
            animateObjectsPanelTransition(toSettings: false)
        }
    }

    func refreshLockedImagesSettingsList() {
        let locked = page.strokes.filter { $0.isImage && $0.isLocked }
        imageSettingsView.reload(lockedStrokes: locked)
    }

    @objc func selectPen(_ sender: ToolButton) {
        guard !isAnyToolbarScrolling else { return }
        // The selected Bar-2 tile is shared by every Bar-3 drawing family.
        // Read the real tool BEFORE any window or dock transition.
        if PenButtonTransition.action(current: tool.rawValue,
                                      prepared: preparedTool != nil) == .toggleDock {
            guard activePencil == nil else { return }
            buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
            if penPanel != nil { closePenPanel(animated: true); return }
            if openPopover != nil { closePopover(animated: true); return }
            if let presented = window?.rootViewController?.presentedViewController {
                presented.dismiss(animated: false)
                return
            }
            setFloatingHidden(!floatingHidden)
        } else {
            // Return from Lasso, eraser or prepared tools to the last Bar-3
            // family. Never overwrite that family with the main-pen placeholder.
            select(lastNonEraserTool, from: sender)
        }
    }
    @objc func selectEraser(_ sender: ToolButton) {
        guard !isAnyToolbarScrolling else { return }
        select(.eraser, from: sender)
    }

    func select(_ newTool: DrawingTool, from button: ToolButton? = nil,
                        pencilGesture: Bool = false, keepActiveTextEdit: Bool = false) {
        guard scrubOriginal == nil else { return }
        if editingTextStrokeID != nil && !keepActiveTextEdit {
            commitActiveTextEditing(returnIfUnpinned: false)
        }
        // V92: Manually switching to any drawing/eraser/lasso tool outside the active
        // text creation flow expires the ephemeral Red Pin immediately.
        if !keepActiveTextEdit && (isTextToolPinned || returnToTextToolWhenCleared) {
            isTextToolPinned = false
            returnToTextToolWhenCleared = false
            refreshTextDock()
        }
        // V106 (#8): Capture open popover state BEFORE closing it so re-tapping Lasso (or any
        // active tool) while its popover is open closes it cleanly instead of reopening!
        let wasSameDrawingTool = (preparedTool == nil && tool == newTool)
        let hadOpenPopover = openPopover
        let hadPenPanel = (penPanel != nil)
        closePreparedPanel(restoreTool: false)
        // V104 (#15/#16): Switching tools closes any stale popovers; picking Lasso turns Zoom View off;
        // switching to/from Draw Shape toggles the Zoom Area Draw-Shape compatibility banner.
        if openPopover != nil { closePopover(animated: true) }
        if penPanel != nil { closePenPanel(animated: true) }
        if arrowheadBarPopover != nil { closeArrowheadBar(animated: true) }
        if newTool == .lasso && isZoomViewActive {
            setZoomViewActive(false, animated: true)
        } else if isZoomViewActive {
            zoomViewPanel.showsDrawShapeNotice = (newTool == .drawShape)
        }
        let fromPencil = pencilGesture || button?.wasPressedByPencil == true
        if wasSameDrawingTool && (hadOpenPopover != nil || hadPenPanel) {
            if let button { buttonFeedback(button, wasPencil: fromPencil) }
            return
        }
        let oldPrepared = preparedTool
        let comingFromPrepared = oldPrepared != nil
        let comingFromLaser = oldPrepared == .laser && newTool == .lasso
        let comingFromImageOrObject =
            (oldPrepared == .images || oldPrepared == .stickers) && newTool == .lasso
        let returningToLasso = comingFromLaser || comingFromImageOrObject
        let rowStart = captureToolRow()
        let previousInk = oldPrepared == nil && tool != .eraser && tool != .lasso ? tool : nil
        if newTool == .eraser {
            if let prevPrepared = oldPrepared {
                previousToolBeforeEraser = .prepared(prevPrepared)
            } else if tool != .eraser {
                previousToolBeforeEraser = .drawing(tool)
            }
        }
        if preparedTool != nil {
            preparedTool = nil
            UserDefaults.standard.removeObject(forKey: "goodnotes.preparedTool")
            // Do not collapse the new selection into the old tool's repeat
            // branch: restore the actual Bar 3 content and highlight.
            if tool == newTool { tool = newTool == .eraser ? .fineliner : .eraser }
        }
        if activePencil != nil {
            // Don't merge a pen stroke with erasing if a double tap arrives mid-stroke.
            // A second double tap can cancel the pending change before lift.
            queuedTool = newTool == tool ? nil : (newTool, fromPencil)
            return
        }
        if tool == newTool {
            if penPanel != nil {
                closePenPanel(animated: true)
                return // Repeat closes the current window, not Bar 3.
            }
            if openPopover != nil { closePopover(animated: true); return }
            if let presented = window?.rootViewController?.presentedViewController {
                presented.dismiss(animated: false)
                return // A second tap closes the window; it must not hide Bar 3.
            }
            if let button {
                buttonFeedback(button, wasPencil: fromPencil)
                if newTool == .lasso {
                    floatingBar.isHidden = true // Lasso never owns Bar 3.
                    showPopover(.lasso)
                }
                else { setFloatingHidden(!floatingHidden) }
            }
            return
        }
        let last = PenButtonTransition.remembered(previous: previousInk?.rawValue,
                                                   target: newTool.rawValue)
        if let last, let remembered = DrawingTool(rawValue: last) {
            // Also save the family being left for the eraser; never persist
            // the temporary .fineliner placeholder of a prepared tool.
            lastNonEraserTool = remembered
            UserDefaults.standard.set(remembered.rawValue, forKey: PreferenceKey.lastDrawingTool)
        }
        // A new tool always restores the dock, but its visibility is NOT saved.
        let barWasVisibleBeforeSwitch = !floatingBar.isHidden && !floatingHidden
        if floatingHidden { floatingHidden = false; floatingBar.isHidden = false }
        closePopover(animated: false)
        closePenPanel(animated: true)
        if let presented = window?.rootViewController?.presentedViewController {
            presented.dismiss(animated: false)
        }
        if newTool != .lasso { clearSelection() }
        // If the user switches again mid-flight, start from the actually
        // visible presentation position; never accumulate stale snapshots.
        let visibleCenter = floatingBar.layer.presentation()?.position ?? floatingBar.center
        // V91 (#5): Switching from ANY prepared tool (Text, Objects, Images,
        // Shapes, Sticky Note, Laser) to a Pen tool must NEVER be treated as
        // pen-to-pen — always restore the slide-in-from-edge Bar 3 animation!
        let penToPen = !comingFromPrepared && tool != .lasso && tool != .eraser &&
            newTool != .lasso && newTool != .eraser
        let hadVisiblePreviousBar = barWasVisibleBeforeSwitch &&
            (!comingFromPrepared || oldPrepared?.hasEmptyDock == true)
        let previous = (tool == .lasso || penToPen || !hadVisiblePreviousBar) ? nil :
            floatingBar.snapshotView(afterScreenUpdates: false)
        floatingBar.layer.removeAllAnimations()
        outgoingBar?.layer.removeAllAnimations()
        outgoingBar?.removeFromSuperview()
        outgoingBar = nil
        if !compactStickyActive, let previous, !draggingFloating {
            previous.bounds = floatingBar.bounds
            previous.center = visibleCenter
            previous.transform = floatingBar.transform
            previous.isUserInteractionEnabled = false
            outgoingBar = previous
            insertSubview(previous, belowSubview: barContainer)
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) {
                previous.center = self.offscreenCenter(for: self.floatingDock)
            } completion: { _ in
                previous.removeFromSuperview()
                if self.outgoingBar === previous { self.outgoingBar = nil }
            }
        }
        tool = newTool
        UserDefaults.standard.set(newTool.rawValue, forKey: PreferenceKey.tool)
        // V105 (#24): Keep Bar 3 hidden across tool & Squeeze Bar switches while Top Bars are hidden!
        floatingBar.isHidden = isTopBarsHidden || newTool == .lasso
        if newTool != .lasso { configureFloating(square: false, edge: compactStickyActive ? .top : floatingDock) }
        let previousTileFrame = selectedTile.layer.presentation()?.frame ?? selectedTile.frame
        selectedTile.layer.removeAllAnimations()
        selectedTileEpoch &+= 1
        let tileEpoch = selectedTileEpoch
        let lassoWasVisible = !lassoChevron.isHidden && lassoChevron.alpha > 0.01
        let laserWasVisible = comingFromLaser || (!laserChevron.isHidden && laserChevron.alpha > 0.01)
        let lassoWillShow = returningToLasso || newTool == .lasso
        animatingSelectedTile = true // Layout must not move the white tile yet.
        animatingLassoWidth = false
        animatingLaserWidth = false
        animatingToolRow = false
        let tempDelta = updateBar2TempToolModels(fromSettingsChange: false)
        refreshSelection()
        penDock.mainKind = penSettings.options(.main).activeKind
        penDock.display(activePenFamily, options: penSettings.options(activePenFamily))
        setNeedsLayout()
        layoutIfNeeded()
        let targetButton = newTool == .lasso ? lassoButton :
            newTool == .eraser ? eraserButton : penButton
        let tileTarget = targetButton.frame.insetBy(dx: 1, dy: 1)
        let rowTarget = captureToolRow(presentation: false)
        animateToolRow(from: rowStart, to: rowTarget)
        animateBar2TempTools(appearing: tempDelta.appearing, disappearing: tempDelta.disappearing, animated: true)
        lassoChevron.layer.removeAllAnimations()
        laserChevron.layer.removeAllAnimations()
        lassoChevron.transform = .identity
        laserChevron.transform = .identity
        lassoChevron.isHidden = !(lassoWillShow || lassoWasVisible)
        lassoChevron.alpha = lassoWasVisible ? 1 : 0
        laserChevron.isHidden = !laserWasVisible
        laserChevron.alpha = laserWasVisible ? 1 : 0
        selectedTile.frame = previousTileFrame
        selectedTile.alpha = 1
        selectedTile.transform = .identity
        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
            self.selectedTile.frame = tileTarget
            self.selectedTile.alpha = 1
            self.selectedTile.transform = .identity
            self.lassoChevron.alpha = lassoWillShow ? 1 : 0
            self.laserChevron.alpha = 0
        } completion: { _ in
            guard self.selectedTileEpoch == tileEpoch else { return }
            self.animatingSelectedTile = false
            self.syncToolChevrons()
            self.setNeedsLayout()
        }
        refreshFloatingIcon()
        if compactStickyActive {
            layoutCompactStickyBar3()
            // V104 (#4): Keep Sticky Bar 3 scroll position stable when switching between
            // Pen sub-tools (Main Pen / Highlighter / Pencil / Tape / Draw Shape).
            if !penToPen {
                compactStickyScroll.setContentOffset(.zero, animated: true)
            }
        } else if !draggingFloating && newTool != .lasso && !penToPen {
            floatingBar.center = offscreenCenter(for: floatingDock)
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) {
                self.floatingBar.center = self.dockCenter(self.floatingDock)
            }
        }
        scrollBar2ToActiveTool(animated: true)
        if isTimerBarVisible { layoutTimerBar(animated: true) }
        let target = targetButton
        updateHoverCursor()
        let location = target.convert(CGPoint(x: target.bounds.midX, y: target.bounds.midY), to: self)
        if let button {
            // Only a real toolbar touch emits haptics; note creation,
            // auto-deselect, Squeeze and double-tap do not masquerade as taps.
            interactionFeedback(button, pencil: fromPencil)
        }
        _ = location
    }

    func configurePopover() {
        popover.isHidden = true
        popoverTitle.font = AppTheme.futuraDemi(20)
        popoverTitle.textColor = AppTheme.ink
        popoverTitle.textAlignment = .center
        popover.contentView.addSubview(popoverTitle)
        popoverClose.addTarget(self, action: #selector(closePopoverButton), for: .touchUpInside)
        popover.contentView.addSubview(popoverClose)
        popoverBack.isHidden = true
        for (index, choice) in laserChoices.enumerated() {
            choice.setTitle(index == 0 ? "Punkt" : "Linie", for: .normal)
            choice.setImage(LaserTypeArtwork.image(point: index == 0), for: .normal)
            var style = UIButton.Configuration.plain()
            style.imagePlacement = .top
            style.imagePadding = 6
            style.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 3, bottom: 4, trailing: 3)
            choice.configuration = style
            choice.setTitleColor(AppTheme.ink, for: .normal)
            choice.titleLabel?.font = AppTheme.futuraDemi(16)
            choice.restingColor = AppTheme.modeRest
            choice.selectedSurfaceColor = AppTheme.penSelection
            choice.accessibilityLabel = index == 0 ? "Laserpunkt" : "Laserlinie"
            choice.tag = index
            choice.addTarget(self, action: #selector(selectLaserType(_:)), for: .touchUpInside)
            popover.contentView.addSubview(choice)
        }
        for choice in modeChoices {
            choice.addTarget(self, action: #selector(selectEraserMode(_:)), for: .touchUpInside)
            popover.contentView.addSubview(choice)
        }
        eraserModeDescription.font = AppTheme.futuraDemi(12)
        eraserModeDescription.textColor = AppTheme.muted
        eraserModeDescription.textAlignment = .center
        eraserModeDescription.numberOfLines = 2
        popover.contentView.addSubview(eraserModeDescription)
        addSubview(popover)
        configureSettings()
        configureLassoPopover()
        setupExtraFilters()
        configurePreparedPanelSubviews()
        configureSqueezeRingCallbacks()
        configurePagesSidebarCallbacks()
    }

    private func configurePreparedPanelSubviews() {
        preparedPanelTitle.font = AppTheme.futuraDemi(22)
        preparedPanelTitle.textColor = AppTheme.ink
        preparedPanel.contentView.addSubview(preparedPanelTitle)
        preparedPanelClose.addTarget(self, action: #selector(closePreparedPanelButton), for: .touchUpInside)
        preparedPanel.contentView.addSubview(preparedPanelClose)
        preparedPanelBack.addTarget(self, action: #selector(backFromImageToolSettingsButton), for: .touchUpInside)
        preparedPanelBack.isHidden = true
        preparedPanel.contentView.addSubview(preparedPanelBack)
        preparedPanelAdd.isHidden = true
        preparedPanel.contentView.addSubview(preparedPanelAdd)
        preparedPanelSettings.addTarget(self, action: #selector(openImageToolSettingsButton), for: .touchUpInside)
        preparedPanelSettings.isHidden = true
        preparedPanel.contentView.addSubview(preparedPanelSettings)
        imagePickerGrid.isHidden = true
        imagePickerGrid.onSelectImage = { [weak self] image in
            guard let self else { return }
            let anchorScreen = self.imageInsertionAnchorScreenPoint()
            self.closePreparedPanel(restoreTool: false)
            self.insertCanvasImage(image, atScreenPoint: anchorScreen)
        }
        imagePickerGrid.onOpenSystemPicker = { [weak self] in
            self?.openSystemPhotoPicker()
        }
        preparedPanel.contentView.addSubview(imagePickerGrid)
        imageSettingsView.isHidden = true
        imageSettingsView.onUnlock = { [weak self] strokeID in
            self?.unlockLockedImage(withID: strokeID)
        }
        imageSettingsView.onUnlockAll = { [weak self] in
            self?.unlockAllLockedImages()
        }
        preparedPanel.contentView.addSubview(imageSettingsView)
        // V98 (#13): Objekte browser & settings subpage inside preparedPanel.
        objectsBrowserView.isHidden = true
        objectsBrowserView.onInteractionFeedback = { [weak self] view, wasPencil in
            self?.interactionFeedback(view, pencil: wasPencil)
        }
        objectsBrowserView.onSelectObject = { [weak self] object in
            self?.insertSavedObject(object)
        }
        preparedPanel.contentView.addSubview(objectsBrowserView)
        objectsSettingsView.isHidden = true
        objectsSettingsView.onInteractionFeedback = { [weak self] view, wasPencil in
            self?.interactionFeedback(view, pencil: wasPencil)
        }
        preparedPanel.contentView.addSubview(objectsSettingsView)
        preparedPanel.isHidden = true
        addSubview(preparedPanel)
    }

    private func configureSqueezeRingCallbacks() {
        squeezeRing.isHidden = true
        squeezeRing.onToggleTimer = { [weak self] wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.toggleTimerBar(animated: true)
        }
        squeezeRing.onToggleRuler = { [weak self] wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.toggleRuler(animated: true)
        }
        squeezeRing.onToggleZoomView = { [weak self] wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.toggleZoomView(animated: true)
        }
        squeezeRing.onSelectFormsSubTool = { [weak self] subTool, wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            guard FormsToolPreferences.shared.selectedSubTool != subTool else { return }
            FormsToolPreferences.shared.selectedSubTool = subTool
            self.formsDock.display(subTool: subTool,
                                   colorHex: FormsToolPreferences.shared.colorHex,
                                   animated: true)
            self.syncSqueezeRingState()
        }
        squeezeRing.onUndo = { [weak self] wasPencil in
            guard let self, !self.undoStack.isEmpty else { return }
            if wasPencil, #available(iOS 17.5, *) {
                let pt = self.squeezeRing.convert(CGPoint(x: self.squeezeRing.bounds.midX,
                                                          y: self.squeezeRing.bounds.midY), to: self)
                self.canvasFeedback.alignmentOccurred(at: pt)
            } else {
                self.legacyFeedback.selectionChanged()
            }
            self.performUndo(steps: 1)
            self.syncSqueezeRingState()
        }
        squeezeRing.onSelectTool = { [weak self] squeezeTool, wasPencil in
            self?.handleSqueezeToolSelection(squeezeTool, wasPencil: wasPencil)
        }
        squeezeRing.onSelectLassoMode = { [weak self] mode, wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.lassoMode = mode
            UserDefaults.standard.set(self.lassoMode.rawValue, forKey: "goodnotes.lassoMode")
            self.lassoModeChoices.forEach { $0.setSelected($0.mode == self.lassoMode) }
            self.updateLassoIcon()
            self.syncSqueezeRingState()
        }
        squeezeRing.onSelectLaserPointMode = { [weak self] isPoint, wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.laserPointMode = isPoint
            UserDefaults.standard.set(self.laserPointMode, forKey: "goodnotes.laserPointMode")
            for (index, button) in self.laserChoices.enumerated() {
                button.isSelectedMode = (index == 0) == self.laserPointMode
                button.setTitleColor(button.isSelectedMode ? .white : AppTheme.ink, for: .normal)
            }
            self.laserOverlay.pointMode = self.laserPointMode
            self.laserOverlay.setNeedsDisplay()
            self.syncSqueezeRingState()
        }
        squeezeRing.onSelectPenSize = { [weak self] index, wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            let family = self.activePenFamily
            self.penSettings.edit(family) { options in
                guard options.sizes.indices.contains(index) else { return }
                options.activeSize = index
            }
            self.refreshPenUI()
            self.dismissBar3Windows()
        }
        squeezeRing.onSelectPenColor = { [weak self] index, wasPencil in
            guard let self else { return }
            self.squeezeFeedback(pencil: wasPencil)
            let family = self.activePenFamily
            self.penSettings.edit(family) { options in
                guard options.colors.indices.contains(index) else { return }
                options.activeColor = index
            }
            self.refreshPenUI()
            self.dismissBar3Windows()
        }
        squeezeRing.onSelectNoteColor = { [weak self] index, wasPencil in
            guard let self, NoteColorDock.colors.indices.contains(index) else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.noteDock.selectedIndex = index
            UserDefaults.standard.set(index, forKey: "goodnotes.noteColorIndex")
            self.syncSqueezeRingState()
        }
        squeezeRing.onMoveHintRequested = { [weak self] source in
            self?.showSqueezeMoveHint(from: source)
        }
        squeezeRing.onMoveDragBegan = { [weak self] _ in
            guard let self else { return }
            self.dismissSqueezeMoveHint()
            self.isSqueezeMoveDragging = true
            self.fingerScrollView.setContentOffset(self.fingerScrollView.contentOffset, animated: false)
            UIView.animate(withDuration: 0.12, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.squeezeRing.alpha = 0
            }
        }
        squeezeRing.onMoveDragChanged = { [weak self] delta, _ in
            self?.panCanvasForSqueezeMove(delta: delta)
        }
        squeezeRing.onMoveDragEnded = { [weak self] windowPoint in
            guard let self else { return }
            self.isSqueezeMoveDragging = false
            // V116 (#7): A Blitz-Move drag in Zoom View Mode also elastically springs the
            // Zoom Box back to its legal position once the finger lifts.
            if self.isZoomViewActive, self.zoomAreaGestureRect != nil {
                self.endZoomAreaGesture()
            }
            self.adoptFingerScrollViewState(self.fingerScrollView, allowsHighResolutionRefresh: true)
            let ptInSelf = self.convert(windowPoint, from: nil)
            self.squeezeRing.setActiveOuterBar(.blitz, animated: false)
            self.positionSqueezeRingWithMoveButton(at: ptInSelf)
            self.squeezeRing.setNeedsLayout()
            self.squeezeRing.layoutIfNeeded()
            self.bringSubviewToFront(self.squeezeRing)
            self.bringSubviewToFront(self.hoverOverlay)
            UIView.animate(withDuration: 0.15, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.squeezeRing.alpha = 1
            }
        }
        squeezeRing.onMoveDragCancelled = { [weak self] in
            guard let self else { return }
            self.isSqueezeMoveDragging = false
            if self.isZoomViewActive, self.zoomAreaGestureRect != nil {
                self.endZoomAreaGesture()
            }
            self.adoptFingerScrollViewState(self.fingerScrollView, allowsHighResolutionRefresh: true)
            UIView.animate(withDuration: 0.15, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.squeezeRing.alpha = 1
            }
        }
        squeezeRing.onSelectEraserSize = { [weak self] idx, wasPencil in
            guard let self, (0..<3).contains(idx) else { return }
            self.squeezeFeedback(pencil: wasPencil)
            self.eraserSizeIndex = idx
            UserDefaults.standard.set(idx, forKey: PreferenceKey.eraserSize)
            self.sizeButtons.forEach { $0.isSelectedSize = $0.index == idx }
            self.dismissBar3Windows()
            self.updateHoverCursor()
            self.syncSqueezeRingState()
        }
        squeezeRing.onHistoryScrubBegan = { [weak self] isRedo in
            self?.beginSqueezeHistoryScrub(isRedo: isRedo)
        }
        squeezeRing.onHistoryScrubChanged = { [weak self] step, isRedo in
            self?.updateSqueezeHistoryScrub(step: step, isRedo: isRedo)
        }
        squeezeRing.onHistoryScrubEnded = { [weak self] cancelled in
            self?.endSqueezeHistoryScrub(cancelled: cancelled)
        }
        squeezeRing.onGeometryChanged = { [weak self] animated in
            self?.clampSqueezeRingToWindowBounds(animated: animated)
        }
        syncSqueezeRingState()
        addSubview(squeezeRing)
    }

    private func handleSqueezeToolSelection(_ squeezeTool: SqueezeTool, wasPencil: Bool) {
        if wasPencil, #available(iOS 17.5, *) {
            let pt = squeezeRing.convert(CGPoint(x: squeezeRing.bounds.midX,
                                                 y: squeezeRing.bounds.midY), to: self)
            canvasFeedback.alignmentOccurred(at: pt)
        } else {
            legacyFeedback.selectionChanged()
        }
        switch squeezeTool {
        case .lasso:
            select(.lasso, pencilGesture: wasPencil)
        case .mainPen:
            select(.fineliner, pencilGesture: wasPencil)
        case .highlighter:
            select(.highlighter, pencilGesture: wasPencil)
        case .pencil:
            select(.pencil, pencilGesture: wasPencil)
        case .tape:
            select(.tape, pencilGesture: wasPencil)
        case .drawShape:
            select(.drawShape, pencilGesture: wasPencil)
        case .eraser:
            select(.eraser, pencilGesture: wasPencil)
        case .text:
            activatePreparedFromSqueeze(.text)
        case .stickers:
            activatePreparedFromSqueeze(.stickers)
            hideSqueezeRing()
        case .images:
            activatePreparedFromSqueeze(.images)
            hideSqueezeRing()
        case .table:
            activatePreparedFromSqueeze(.table)
        case .zoomView:
            toggleZoomView(animated: true)
        case .ruler:
            toggleRuler(animated: true)
        case .timer:
            toggleTimerBar(animated: true)
        case .forms:
            activatePreparedFromSqueeze(.forms)
        case .note:
            activatePreparedFromSqueeze(.note)
        case .laser:
            activatePreparedFromSqueeze(.laser)
        }
        syncSqueezeRingState()
    }

    private func configurePagesSidebarCallbacks() {
        // V96 (#11) / V108 (#12): Functional slide-in Pages sidebar positioned beneath Bar 1 & Bar 2.
        pagesSidebar.isHidden = true
        pagesSidebar.onClose = { [weak self] in
            self?.setSidebarOpen(false, animated: true)
        }
        pagesSidebar.onInteraction = { [weak self] view, pencil in
            self?.interactionFeedback(view, pencil: pencil)
        }
        pagesSidebar.onDisplayModeChanged = { [weak self] mode in
            self?.handlePagesDisplayModeChange(mode)
        }
        pagesSidebar.onSelectPage = { [weak self] index in
            guard let self else { return }
            if self.sidebarPresentedAsSheet || self.sidebarPresentedAsWindow {
                self.setSidebarOpen(false, animated: true)
            }
            self.switchActivePage(to: index, scrollToVisible: true)
            if self.isZoomViewActive {
                self.syncZoomOverviewOverlay()
                self.syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
            }
        }
        pagesSidebar.onBeginDrag = { [weak self] in
            self?.dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
        }
        pagesSidebar.onRenameOutline = { [weak self] index, newTitle in
            guard let self, self.pages.indices.contains(index) else { return }
            self.pages[index].outlineTitle = newTitle
            self.pageRevisions[index] &+= 1
            self.refreshPagesSidebar(scrollToActive: false)
        }
        pagesSidebar.onDeleteOutline = { [weak self] index in
            self?.confirmAndDeleteOutline(at: index)
        }
        pagesSidebar.onAddPageAtEnd = { [weak self] in
            self?.appendNewPage()
        }
        pagesSidebar.onAddPageFromEndSlot = { [weak self] sourceView in
            self?.presentAddPagePopoverFromSidebarEndTile(sourceView)
        }
        pagesSidebar.onAddPageRelative = { [weak self] index, position in
            guard let self, self.pages.indices.contains(index) else { return }
            let tpl = self.pages[index].template
            if index != self.activePageIndex {
                self.switchActivePage(to: index, scrollToVisible: false)
            }
            self.insertNewPages([NotebookPage(strokes: [], template: tpl)], at: position)
        }
        pagesSidebar.onDuplicatePage = { [weak self] index in
            self?.duplicatePage(at: index)
        }
        pagesSidebar.onRotatePage = { [weak self] index, direction in
            guard let self, self.pages.indices.contains(index) else { return }
            if index != self.activePageIndex {
                self.switchActivePage(to: index, scrollToVisible: false)
            }
            self.rotateActivePage(by: direction)
        }
        pagesSidebar.onChangeTemplate = { [weak self] index in
            guard let self, self.pages.indices.contains(index) else { return }
            if index != self.activePageIndex {
                self.switchActivePage(to: index, scrollToVisible: false)
            }
            self.presentMoreTemplatesOverlay(changeCurrentPage: true)
        }
        pagesSidebar.onDeletePage = { [weak self] index in
            self?.deletePage(at: index)
        }
        pagesSidebar.onMovePage = { [weak self] fromIndex, toIndex in
            self?.movePage(from: fromIndex, to: toIndex)
        }
        pagesSidebar.onToggleBookmark = { [weak self] index in
            self?.toggleBookmark(at: index)
        }
        pagesSidebar.onRequestPageMenu = { [weak self] index, cardView, chevronView in
            self?.presentSidebarPageMenu(for: index, cardView: cardView, chevronView: chevronView)
        }
        pagesSidebar.onRequestConfirmDeletePage = { [weak self] index, sourceView in
            self?.confirmAndDeletePage(at: index, from: sourceView)
        }
        pagesSidebar.onRequestRenameOutline = { [weak self] index, currentTitle, sourceView in
            self?.promptRenameOutline(forPageAt: index, currentTitle: currentTitle, from: sourceView)
        }
        pagesSidebar.onShouldIgnorePageTap = { [weak self] in
            self?.isPageJumpGlideLocked == true
        }
        pagesSidebar.onCopySelectedPages = { [weak self] indices in
            self?.copyPages(at: indices)
        }
        pagesSidebar.onRotateSelectedPages = { [weak self] indices in
            self?.rotatePages(at: indices, by: .clockwise90)
        }
        pagesSidebar.onExportSelectedPages = { [weak self] _, _ in
            self?.presentExportModalOverlay()
        }
        pagesSidebar.onDeleteSelectedPages = { [weak self] indices, sourceView in
            self?.confirmAndDeletePages(indices: indices, from: sourceView)
        }
        insertSubview(pagesSidebar, belowSubview: barContainer)
        bringSubviewToFront(hoverOverlay)
    }

    func configureSettings() {
        func label(_ label: UILabel, text: String, size: CGFloat, muted: Bool = false) {
            label.text = text
            label.font = AppTheme.futuraDemi(size)
            label.textColor = muted ? AppTheme.muted : AppTheme.ink
            popover.contentView.addSubview(label)
        }
        label(filterHeading, text: "Filter", size: 17)
        label(filterLabel, text: "Stift", size: 15)
        label(filterHint, text: "Schalte alles aus, was vom Radierer ignoriert werden soll!",
              size: 11, muted: true)
        filterHint.adjustsFontSizeToFitWidth = true
        filterHint.minimumScaleFactor = 0.8
        label(autoLabel, text: "Automatisch abwählen", size: 15)
        settingsDivider.backgroundColor = AppTheme.border
        popover.contentView.addSubview(settingsDivider)
        for row in [filterHoverRow, autoHoverRow] {
            row.backgroundColor = AppTheme.hover
            row.layer.cornerRadius = 10
            row.isUserInteractionEnabled = false
            row.alpha = 0
            popover.contentView.insertSubview(row, at: 0)
        }
        for toggle in [filterSwitch, autoSwitch] {
            toggle.onTintColor = .systemGreen
            popover.contentView.addSubview(toggle)
        }
        filterSwitch.isOn = includeFineliner
        autoSwitch.isOn = autoDeselectEraser
        filterSwitch.accessibilityLabel = "Stift mitradieren"
        autoSwitch.accessibilityLabel = "Radierer nach dem Radieren abwählen"
        filterSwitch.addTarget(self, action: #selector(changePenFilter(_:)), for: .valueChanged)
        autoSwitch.addTarget(self, action: #selector(changeAutoDeselect(_:)), for: .valueChanged)
        for (button, title, action) in [
            (clearPageButton, "Seite leeren", #selector(confirmClearPage(_:))),
            (resetEraserButton, "Radierereinstellungen zurücksetzen", #selector(confirmResetEraser(_:)))
        ] {
            button.setLabel(title, destructive: true)
            button.accessibilityLabel = title
            button.addTarget(self, action: action, for: .touchUpInside)
            popover.contentView.addSubview(button)
        }
    }

    func updateEraserFilterLockState() {
        let rows: [(PencilSwitch, UILabel, UIImageView)] = [
            (filterSwitch, filterLabel, filterIcon),
            (extraEraserSwitches[0], extraEraserLabels[0], extraEraserIcons[0]),
            (extraEraserSwitches[1], extraEraserLabels[1], extraEraserIcons[1]),
            (extraEraserSwitches[2], extraEraserLabels[2], extraEraserIcons[2])
        ]
        var states = [includeFineliner, extraEraserFilters[0], extraEraserFilters[1], extraEraserFilters[2]]
        // Safety net: never allow all Eraser filters to be disabled simultaneously.
        if !states.contains(true) {
            includeFineliner = true
            filterSwitch.isOn = true
            UserDefaults.standard.set(true, forKey: PreferenceKey.includePen)
            states[0] = true
        }
        let enabledCount = states.filter { $0 }.count
        for (idx, (toggle, label, icon)) in rows.enumerated() {
            let lockLast = (enabledCount == 1 && states[idx])
            toggle.isEnabled = !lockLast
            label.alpha = lockLast ? 0.50 : 1.0
            icon.alpha = lockLast ? 0.50 : 1.0
        }
    }

    func updateLassoFilterLockState() {
        let rows: [(PencilSwitch, UILabel, UIImageView)] = [
            (lassoFilterSwitch, lassoFilterLabel, lassoFilterIcon),
            (extraLassoSwitches[0], extraLassoLabels[0], extraLassoIcons[0]),
            (extraLassoSwitches[1], extraLassoLabels[1], extraLassoIcons[1]),
            (extraLassoSwitches[2], extraLassoLabels[2], extraLassoIcons[2]),
            (noteLassoSwitch, noteLassoLabel, noteLassoIcon),
            (imageLassoSwitch, imageLassoLabel, imageLassoIcon),
            (textLassoSwitch, textLassoLabel, textLassoIcon)
        ]
        var states = [
            lassoIncludePen,
            extraLassoFilters[0], extraLassoFilters[1], extraLassoFilters[2],
            lassoIncludeNotes, lassoIncludeImages, lassoIncludeText
        ]
        // Safety net: never allow all Lasso filters to be disabled simultaneously.
        if !states.contains(true) {
            lassoIncludePen = true
            lassoFilterSwitch.isOn = true
            UserDefaults.standard.set(true, forKey: "goodnotes.lassoIncludePen")
            states[0] = true
        }
        let enabledCount = states.filter { $0 }.count
        for (idx, (toggle, label, icon)) in rows.enumerated() {
            let lockLast = (enabledCount == 1 && states[idx])
            toggle.isEnabled = !lockLast
            label.alpha = lockLast ? 0.50 : 1.0
            icon.alpha = lockLast ? 0.50 : 1.0
        }
    }

    @objc func changePenFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        includeFineliner = sender.isOn
        UserDefaults.standard.set(includeFineliner, forKey: PreferenceKey.includePen)
        UserDefaults.standard.removeObject(forKey: PreferenceKey.protectPen)
        updateEraserFilterLockState()
    }

    @objc func changeAutoDeselect(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        autoDeselectEraser = sender.isOn
        UserDefaults.standard.set(autoDeselectEraser, forKey: PreferenceKey.autoDeselect)
    }

    func confirm(_ title: String, detail: String, action: @escaping () -> Void) {
        guard let presenter = window?.rootViewController else { return }
        let alert = UIAlertController(title: title, message: detail, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: title, style: .destructive) { _ in action() })
        presenter.present(alert, animated: true)
    }

    @objc func confirmClearPage(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        guard activePencil == nil else { return }
        // V104 (#14): Always target the page occupying the largest visible area in the viewport!
        let visibleTarget = mostVisiblePageIndex()
        if visibleTarget != activePageIndex {
            switchActivePage(to: visibleTarget, scrollToVisible: false)
        }
        confirmAndClearPage(at: visibleTarget) { [weak self] in
            self?.closePopover()
        }
    }

    func confirmAndClearPage(at index: Int, from sourceView: UIView? = nil, onCleared: (() -> Void)? = nil) {
        guard pages.indices.contains(index) else { return }
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closeArrowheadBar(animated: false)
        let panel = BubbleConfirmPopoverViewController(
            title: "Seite leeren?",
            message: "Möchtest du wirklich alles auf dieser Seite entfernen? Das kann rückgängig gemacht werden.",
            confirmTitle: "Seite leeren",
            destructive: true)
        panel.onFeedback = { [weak self] view, wasPencil in
            self?.interactionFeedback(view, pencil: wasPencil)
        }
        panel.onConfirm = { [weak self] in
            self?.clearPage(at: index)
            onCleared?()
        }
        let anchor = sourceView ?? bar2Right[2]
        let edge: DockEdge? = (sourceView != nil && isSidebarOpen && !sidebarPresentedAsSheet && !sidebarPresentedAsWindow) ? .left : nil
        showPenPanel(panel, from: anchor, forSelection: false, forBar2Anchor: sourceView == nil, preferredEdge: edge)
    }

    func clearPage(at index: Int) {
        guard pages.indices.contains(index), !pages[index].strokes.isEmpty else { return }
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
        }
        if !selectedIDs.isEmpty { clearSelection() }
        let before = pages[index].strokes
        pages[index].strokes.removeAll()
        pageRevisions[index] &+= 1
        pageRenderCache.invalidate(pageIndex: index)
        zoomBakedPageCache.removeValue(forKey: index)
        undoStack.append(HistoryEntry(pageIndex: index, pageID: pages[index].id, before: before, after: []))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()
        if index == activePageIndex {
            pencilKitModelRevision &+= 1
            rebuildStrokeIndex()
            inkLayerCount = 0
            invalidateInkLayers()
            if pencilKitProjection.superview != nil {
                pencilKitProjection.setCommitted(
                    [],
                    revision: pencilKitModelRevision,
                    force: true,
                    allowsHighResolutionRefresh: true)
                pencilKitProjectionRevision = pencilKitModelRevision
                updatePencilKitSurfaceGeometry()
            }
            if isMetalEngineActive {
                metalPageScene.setCommittedStrokes([], aspect: page.template.aspectRatio)
                renderMetalCanvases(syncWithTransaction: true)
            }
            invalidateInk(bounds)
            if isZoomViewActive { refreshZoomViewSlice(immediate: true) }
        } else {
            updateVisiblePassivePages(forceRefresh: true)
        }
        updateHistoryButtons()
        updateHoverCursor()
        refreshPagesSidebar(scrollToActive: false)
    }

    func deleteObjects(in categories: Set<PageObjectCategory>, onPageAt index: Int) {
        guard !categories.isEmpty, pages.indices.contains(index) else { return }
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
        }
        if !selectedIDs.isEmpty { clearSelection() }
        let before = pages[index].strokes
        let removedNoteIDs: Set<UUID> = categories.contains(.notes)
            ? Set(before.filter(\.isNote).map(\.id))
            : []
        let after = before.filter { stroke in
            if let cat = PageObjectCategory.category(of: stroke), categories.contains(cat) { return false }
            if let parent = stroke.noteParent, removedNoteIDs.contains(parent) { return false }
            return true
        }
        guard after.count != before.count else { return }
        pages[index].strokes = after
        pageRevisions[index] &+= 1
        pageRenderCache.invalidate(pageIndex: index)
        zoomBakedPageCache.removeValue(forKey: index)
        undoStack.append(HistoryEntry(pageIndex: index, pageID: pages[index].id, before: before, after: after))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()
        if index == activePageIndex {
            pencilKitModelRevision &+= 1
            rebuildStrokeIndex()
            inkLayerCount = after.count
            invalidateInkLayers()
            if pencilKitProjection.superview != nil {
                pencilKitProjection.setCommitted(
                    displayedPencilKitStrokes(),
                    revision: pencilKitModelRevision,
                    force: true,
                    allowsHighResolutionRefresh: true)
                pencilKitProjectionRevision = pencilKitModelRevision
                updatePencilKitSurfaceGeometry()
            }
            if isMetalEngineActive {
                metalPageScene.setCommittedStrokes(after, aspect: page.template.aspectRatio)
                renderMetalCanvases(syncWithTransaction: true)
            }
            invalidateInk(bounds)
            if isZoomViewActive { refreshZoomViewSlice(immediate: true) }
        } else {
            updateVisiblePassivePages(forceRefresh: true)
        }
        updateHistoryButtons()
        updateHoverCursor()
        refreshPagesSidebar(scrollToActive: false)
    }

    func confirmAndDeletePage(at index: Int, from sourceView: UIView? = nil) {
        guard pages.count > 1, pages.indices.contains(index),
              let host = nearestViewController() ?? window?.rootViewController else { return }
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closeArrowheadBar(animated: false)
        let alert = UIAlertController(
            title: "Seite \(index + 1) in den Papierkorb?",
            message: "Du kannst diese Aktion jederzeit rückgängig machen.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: "In den Papierkorb", style: .destructive) { [weak self] _ in
            self?.deletePage(at: index)
        })
        host.present(alert, animated: true)
    }

    @objc func confirmResetEraser(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        guard activePencil == nil else { return }
        confirm("Radierereinstellungen zurücksetzen", detail:
            "Das kann nicht rückgängig gemacht werden!") { [weak self] in
            guard let self else { return }
            self.eraserMode = .standard
            self.eraserSizeIndex = 1
            self.includeFineliner = true
            self.autoDeselectEraser = false
            self.floatingDock = .top
            self.lastPreviewDock = .top
            for key in [PreferenceKey.eraserMode, PreferenceKey.eraserSize,
                        PreferenceKey.protectPen, PreferenceKey.includePen,
                        PreferenceKey.autoDeselect, PreferenceKey.dock] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            self.modeButton.display(.standard)
            self.modeChoices.forEach { $0.setSelected($0.mode == .standard) }
            self.sizeButtons.forEach { $0.isSelectedSize = $0.index == 1 }
            self.filterSwitch.isOn = true
            self.extraEraserFilters = [true, true, true]
            for (index, toggle) in self.extraEraserSwitches.enumerated() {
                toggle.isOn = true
                UserDefaults.standard.removeObject(forKey:
                    "goodnotes.eraserFilter.\(["Textmarker", "Buntstift", "Tape"][index])")
            }
            self.autoSwitch.isOn = false
            self.updateEraserFilterLockState()
            self.configureFloating(square: false, edge: .top)
            self.floatingBar.center = self.floatingHidden ? self.offscreenCenter(for: .top) : self.dockCenter(.top)
            self.updateHoverCursor()
            self.closePopover()
        }
    }

    func setupExtraFilters() {
        noteLassoLabel.text = "Notizzettel"
        noteLassoLabel.font = AppTheme.futuraDemi(15)
        noteLassoIcon.image = UIImage(named: "BWNoteColor", in: .module, compatibleWith: nil)
        noteLassoIcon.contentMode = .scaleAspectFit
        noteLassoSwitch.isOn = lassoIncludeNotes
        noteLassoSwitch.onTintColor = .systemGreen
        noteLassoSwitch.accessibilityLabel = "Notizzettel in Auswahl inbegriffen"
        noteLassoSwitch.addTarget(self, action: #selector(changeNoteLassoFilter(_:)),
                                  for: .valueChanged)
        noteLassoRow.backgroundColor = AppTheme.hover
        noteLassoRow.layer.cornerRadius = 10
        noteLassoRow.alpha = 0
        noteLassoRow.isUserInteractionEnabled = false
        popover.contentView.insertSubview(noteLassoRow, at: 0)
        for view in [noteLassoLabel, noteLassoIcon, noteLassoSwitch] {
            popover.contentView.addSubview(view)
        }
        // V88 (#8): Lasso "Bilder" filter toggle.
        imageLassoLabel.text = "Bilder"
        imageLassoLabel.font = AppTheme.futuraDemi(15)
        imageLassoLabel.textColor = AppTheme.ink
        imageLassoIcon.image = UIImage(named: "BWImagesColor", in: .module, compatibleWith: nil)
            ?? UIImage(systemName: "photo")
        imageLassoIcon.tintColor = AppTheme.selected
        imageLassoIcon.contentMode = .scaleAspectFit
        imageLassoIcon.isUserInteractionEnabled = false
        imageLassoSwitch.isOn = lassoIncludeImages
        imageLassoSwitch.onTintColor = .systemGreen
        imageLassoSwitch.accessibilityLabel = "Bilder in Auswahl inbegriffen"
        imageLassoSwitch.addTarget(self, action: #selector(changeImageLassoFilter(_:)),
                                   for: .valueChanged)
        imageLassoRow.backgroundColor = AppTheme.hover
        imageLassoRow.layer.cornerRadius = 10
        imageLassoRow.alpha = 0
        imageLassoRow.isUserInteractionEnabled = false
        popover.contentView.insertSubview(imageLassoRow, at: 0)
        for view in [imageLassoLabel, imageLassoIcon, imageLassoSwitch] {
            popover.contentView.addSubview(view)
        }
        // V89: Lasso "Text" filter toggle.
        textLassoLabel.text = "Text"
        textLassoLabel.font = AppTheme.futuraDemi(15)
        textLassoLabel.textColor = AppTheme.ink
        textLassoIcon.image = UIImage(named: "BWTextColor", in: .module, compatibleWith: nil)
            ?? UIImage(systemName: "textformat")
        textLassoIcon.tintColor = AppTheme.selected
        textLassoIcon.contentMode = .scaleAspectFit
        textLassoIcon.isUserInteractionEnabled = false
        textLassoSwitch.isOn = lassoIncludeText
        textLassoSwitch.onTintColor = .systemGreen
        textLassoSwitch.accessibilityLabel = "Text in Auswahl inbegriffen"
        textLassoSwitch.addTarget(self, action: #selector(changeTextLassoFilter(_:)),
                                  for: .valueChanged)
        textLassoRow.backgroundColor = AppTheme.hover
        textLassoRow.layer.cornerRadius = 10
        textLassoRow.alpha = 0
        textLassoRow.isUserInteractionEnabled = false
        popover.contentView.insertSubview(textLassoRow, at: 0)
        for view in [textLassoLabel, textLassoIcon, textLassoSwitch] {
            popover.contentView.addSubview(view)
        }
        for (index, title) in ["Textmarker", "Buntstift", "Tape"].enumerated() {
            for (label, toggle, row, lasso) in [
                (extraLassoLabels[index], extraLassoSwitches[index], extraLassoRows[index], true),
                (extraEraserLabels[index], extraEraserSwitches[index], extraEraserRows[index], false)
            ] {
                let icon = lasso ? extraLassoIcons[index] : extraEraserIcons[index]
                let art = ["BWHighlighterColor", "BWPencilColor", "BWTapeColor"][index]
                icon.image = UIImage(named: art, in: .module, compatibleWith: nil)
                icon.contentMode = .scaleAspectFit
                icon.isUserInteractionEnabled = false
                popover.contentView.addSubview(icon)
                label.text = title
                label.font = AppTheme.futuraDemi(15)
                label.textColor = AppTheme.ink
                popover.contentView.addSubview(label)
                toggle.tag = index
                toggle.isOn = lasso ? extraLassoFilters[index] : extraEraserFilters[index]
                toggle.onTintColor = .systemGreen
                toggle.addTarget(self, action: lasso ? #selector(changeExtraLassoFilter(_:)) :
                    #selector(changeExtraEraserFilter(_:)), for: .valueChanged)
                popover.contentView.addSubview(toggle)
                row.backgroundColor = AppTheme.hover
                row.layer.cornerRadius = 10
                row.alpha = 0
                row.isUserInteractionEnabled = false
                popover.contentView.insertSubview(row, at: 0)
            }
        }
        updateEraserFilterLockState()
        updateLassoFilterLockState()
    }
    @objc func changeNoteLassoFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        lassoIncludeNotes = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey: "goodnotes.lassoFilter.Notizzettel")
        updateLassoFilterLockState()
    }
    @objc func changeImageLassoFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        lassoIncludeImages = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey: "goodnotes.lassoFilter.Bilder")
        updateLassoFilterLockState()
    }
    @objc func changeTextLassoFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        lassoIncludeText = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey: "goodnotes.lassoFilter.Text")
        updateLassoFilterLockState()
    }
    @objc func changeExtraLassoFilter(_ sender: PencilSwitch) {
        guard extraLassoFilters.indices.contains(sender.tag) else { return }
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        extraLassoFilters[sender.tag] = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey:
            "goodnotes.lassoFilter.\(["Textmarker", "Buntstift", "Tape"][sender.tag])")
        updateLassoFilterLockState()
    }
    @objc func changeExtraEraserFilter(_ sender: PencilSwitch) {
        guard extraEraserFilters.indices.contains(sender.tag) else { return }
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        extraEraserFilters[sender.tag] = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey:
            "goodnotes.eraserFilter.\(["Textmarker", "Buntstift", "Tape"][sender.tag])")
        updateEraserFilterLockState()
    }
    func filtered(_ stroke: InkStroke, lasso: Bool) -> Bool {
        // V105 (#19): Normal Lasso loops & Eraser completely ignore locked Images & Text Boxes!
        if stroke.isLocked { return false }
        if stroke.isNote { return lasso && lassoIncludeNotes }
        if stroke.isImage { return lasso && lassoIncludeImages }
        if stroke.isText { return lasso && lassoIncludeText }
        switch stroke.tool {
        case .fineliner, .drawShape: return lasso ? lassoIncludePen : includeFineliner
        case .highlighter: return lasso ? extraLassoFilters[0] : extraEraserFilters[0]
        case .pencil: return lasso ? extraLassoFilters[1] : extraEraserFilters[1]
        case .tape: return lasso ? extraLassoFilters[2] : extraEraserFilters[2]
        case .lasso, .eraser: return false
        }
    }

    func configureLassoPopover() {
        for choice in lassoModeChoices {
            choice.addTarget(self, action: #selector(selectLassoMode(_:)), for: .touchUpInside)
            popover.contentView.addSubview(choice)
        }
        let labelSpecs: [(UILabel, String, CGFloat)] = [
            (lassoFilterHeading, "In Auswahl inbegriffen:", 16),
            (lassoFilterLabel, "Stift", 15)
        ]
        for (label, text, size) in labelSpecs {
            label.text = text
            label.font = AppTheme.futuraDemi(size)
            label.textColor = AppTheme.ink
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.8
            popover.contentView.addSubview(label)
        }
        lassoFilterHoverRow.backgroundColor = AppTheme.hover
        lassoFilterHoverRow.layer.cornerRadius = 10
        lassoFilterHoverRow.alpha = 0
        lassoFilterHoverRow.isUserInteractionEnabled = false
        popover.contentView.insertSubview(lassoFilterHoverRow, at: 0)
        lassoFilterSwitch.onTintColor = .systemGreen
        popover.contentView.addSubview(lassoFilterSwitch)
        for icon in [lassoFilterIcon, filterIcon] {
            icon.image = UIImage(named: "BWPenColor", in: .module, compatibleWith: nil)
            icon.contentMode = .scaleAspectFit
            icon.isUserInteractionEnabled = false
            popover.contentView.addSubview(icon)
        }
        lassoFilterSwitch.isOn = lassoIncludePen
        lassoFilterSwitch.accessibilityLabel = "Stift in Auswahl inbegriffen"
        lassoFilterSwitch.addTarget(self, action: #selector(changeLassoFilter(_:)), for: .valueChanged)
        lassoResetButton.setLabel("Lassoeinstellungen zurücksetzen", destructive: true)
        lassoResetButton.addTarget(self, action: #selector(confirmResetLasso(_:)), for: .touchUpInside)
        popover.contentView.addSubview(lassoResetButton)
    }
    @objc func selectLassoMode(_ sender: LassoModeChoice) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        lassoMode = sender.mode
        UserDefaults.standard.set(lassoMode.rawValue, forKey: "goodnotes.lassoMode")
        lassoModeChoices.forEach { $0.setSelected($0.mode == lassoMode) }
        updateLassoIcon()
        syncSqueezeRingState()
    }
    func updateLassoIcon() { updateToolArtwork() }

    func updateToolArtwork() {
        // Bar 2 remains light green even in Dark Mode, so idle icons stay
        // black; Bar 3 and the popovers choose their monochrome by surface.
        // V88 (#5): Only highlight Bar 2 main tools when NO prepared tool is active.
        let lightBar = UITraitCollection(userInterfaceStyle: .light)
        let lasso = lassoMode == .freehand ? "BWLasso" : "BWBoxLasso"
        lassoButton.setArtwork(BlattwerkArtwork.image(lasso,
            selected: preparedTool == nil && tool == .lasso, traits: lightBar))
        penButton.accessibilityLabel = preparedTool == nil && tool == .fineliner ?
            "Haupt Stift – Leiste ein- oder ausfahren" : "Haupt Stift auswählen"
        penButton.setArtwork(BlattwerkArtwork.image("BWPen",
            selected: preparedTool == nil && tool != .lasso && tool != .eraser, traits: lightBar))
        eraserButton.setArtwork(BlattwerkArtwork.image("BWEraser",
            selected: preparedTool == nil && tool == .eraser, traits: lightBar))
    }

    func setLassoIconInsets(selected: Bool) {
        lassoButton.iconTrailingSpace = selected ? 17 : 0
    }
    @objc func changeLassoFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        lassoIncludePen = sender.isOn
        UserDefaults.standard.set(lassoIncludePen, forKey: "goodnotes.lassoIncludePen")
        updateLassoFilterLockState()
    }
    @objc func confirmResetLasso(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        confirm("Lassoeinstellungen zurücksetzen", detail: "Das kann nicht rückgängig gemacht werden!") { [weak self] in
            guard let self else { return }
            self.lassoMode = .freehand
            self.lassoIncludePen = true
            for key in ["goodnotes.lassoMode", "goodnotes.lassoIncludePen",
                        "goodnotes.closeLassoWhileDrawing", "goodnotes.lassoColor"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            self.lassoFilterSwitch.isOn = true
            self.lassoIncludeNotes = true
            self.noteLassoSwitch.isOn = true
            UserDefaults.standard.removeObject(forKey: "goodnotes.lassoFilter.Notizzettel")
            self.lassoIncludeImages = true
            self.imageLassoSwitch.isOn = true
            UserDefaults.standard.removeObject(forKey: "goodnotes.lassoFilter.Bilder")
            self.lassoIncludeText = true
            self.textLassoSwitch.isOn = true
            UserDefaults.standard.removeObject(forKey: "goodnotes.lassoFilter.Text")
            self.extraLassoFilters = [true, true, true]
            for (index, toggle) in self.extraLassoSwitches.enumerated() {
                toggle.isOn = true
                UserDefaults.standard.removeObject(forKey:
                    "goodnotes.lassoFilter.\(["Textmarker", "Buntstift", "Tape"][index])")
            }
            self.selectionOverlay.inkColor = Self.defaultLassoColor
            self.lassoModeChoices.forEach { $0.setSelected($0.mode == .freehand) }
            self.updateLassoFilterLockState()
            self.updateLassoIcon()
            self.syncSqueezeRingState()
            self.closePopover()
        }
    }

    @objc func openModes(_ sender: EraserModeButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        showPopover(.modes)
    }
    @objc func openControls(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        showPopover(.controls)
    }
    @objc func closePopoverButton(_ sender: GlassCloseButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        closePopover()
    }

    func showPopover(_ kind: PopoverKind) {
        guard activePencil == nil else { return }
        if openPopover == kind {
            closePopover(animated: true) // Always use the animated dismissal.
            return
        }
        if openPopover != nil { closePopover(animated: false) }
        openPopover = kind
        popover.isHidden = false
        popoverTitle.text = kind == .laser ? "Laserpointer" :
            kind == .modes ? "Radierertyp" :
            kind == .lasso ? "Lasso" : "Erweiterte Einstellungen"
        popoverTitle.font = AppTheme.futuraDemi(kind == .modes || kind == .lasso || kind == .laser ? 20 : 16)
        popoverBack.isHidden = true
        for item in lassoItems {
            item.isHidden = kind != .lasso
            item.transform = .identity
            item.alpha = 1
        }
        lassoModeChoices.forEach { $0.setSelected($0.mode == lassoMode) }
        if kind == .controls { updateEraserFilterLockState() }
        if kind == .lasso { updateLassoFilterLockState() }
        for item in settingsItems { item.isHidden = kind != .controls }
        eraserModeDescription.isHidden = kind != .modes
        updateEraserModeDescription()
        for (index, choice) in laserChoices.enumerated() {
            choice.isHidden = kind != .laser
            choice.isSelectedMode = (index == 0) == laserPointMode
            choice.setTitleColor(choice.isSelectedMode ? .white : AppTheme.ink, for: .normal)
        }
        for choice in modeChoices {
            choice.isHidden = kind != .modes
            choice.setSelected(choice.mode == eraserMode)
        }
        popover.layer.removeAllAnimations()
        popover.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        popover.transform = .identity
        positionPopover(animated: false, keepSize: false)
        lassoDepartingButton?.removeFromSuperview()
        lassoDepartingButton = nil
        // Grow from the bubble's pointed corner toward the content, or slide up as a bottom sheet.
        bringSubviewToFront(popover)
        bringSubviewToFront(hoverOverlay)
        popover.layer.removeAllAnimations()
        if popover.isBottomSheet {
            showSheetBackdrop(below: popover, animated: true)
            popover.alpha = 1
            popover.transform = CGAffineTransform(translationX: 0, y: popover.frame.height + 24)
            UIView.animate(withDuration: 0.34, delay: 0,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0.14,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.popover.transform = .identity
            }
        } else {
            popover.alpha = 0
            popover.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            UIView.animate(withDuration: 0.28, delay: 0,
                           usingSpringWithDamping: 0.79, initialSpringVelocity: 0,
                           options: [.allowUserInteraction]) {
                self.popover.alpha = 1
                self.popover.transform = .identity
            }
        }
        updateHoverCursor()
    }

    func positionPopover(animated: Bool, keepSize: Bool = false) {
        // V104 (#7): Never overwrite bottom-sheet frame while the user is actively dragging it downward!
        if popover.isInteractivelyDraggingSheet { return }
        guard let kind = openPopover else { return }
        let isSheet = usesBottomSheetPopovers
        popover.isBottomSheet = isSheet
        let isLasso = kind == .lasso
        // V99 (#9): Always anchor Laser popover specifically to the `.laser` tool button (not `.last!`).
        let source: UIView = isLasso ? lassoButton : kind == .laser
            ? (preparedButtons.first(where: { $0.0 == .laser })?.1 ?? preparedButtons.last!.1)
            : kind == .modes ? modeButton : controlsButton
        let anchor = source.convert(source.bounds, to: self)
        let naturalWidth: CGFloat = kind == .laser ? 290 : kind == .modes ? 410 : kind == .controls ? 358 : 390
        let desiredHeight: CGFloat = kind == .laser ? 210 : kind == .modes ? 258 : kind == .controls ? 490 : 588
        let target: CGRect
        let width: CGFloat
        let contentTop: CGFloat
        let contentLeft: CGFloat
        let contentRight: CGFloat
        if isSheet {
            let sheet = bottomSheetFrame(preferredSize: CGSize(width: naturalWidth, height: desiredHeight))
            target = keepSize ? CGRect(x: sheet.minX, y: bounds.height - popover.bounds.height,
                                       width: sheet.width, height: popover.bounds.height) : sheet
            width = min(naturalWidth, sheet.width)
            let sideInset = max(0, floor((sheet.width - width) * 0.5))
            contentTop = 0
            contentLeft = sideInset
            contentRight = sideInset
            // V108 (#10): Match bottom sheet height cleanly without +16pt synthetic overflow!
            popover.contentView.contentSize = CGSize(width: sheet.width, height: desiredHeight)
            let sheetScrolls = desiredHeight > max(1, target.height - 18) + 1
            popover.contentView.isScrollEnabled = sheetScrolls
            popover.contentView.alwaysBounceVertical = sheetScrolls
            if !sheetScrolls && popover.contentView.contentOffset.y != 0 {
                popover.contentView.contentOffset = .zero
            }
        } else {
            width = naturalWidth
            let height = keepSize ? popover.bounds.height :
                min(desiredHeight, max(kind == .laser ? 210 : 190,
                                       bounds.height - safeAreaInsets.top - safeAreaInsets.bottom - 30))
            let needsScroll = height + 1 < desiredHeight
            popover.contentView.contentSize = CGSize(width: width, height: needsScroll ? desiredHeight : height)
            popover.contentView.isScrollEnabled = needsScroll
            popover.contentView.alwaysBounceVertical = needsScroll
            if !needsScroll && popover.contentView.contentOffset.y != 0 {
                popover.contentView.contentOffset = .zero
            }
            let edge: DockEdge = (isLasso || kind == .laser || compactStickyActive) ? .top : floatingDock
            let x: CGFloat, y: CGFloat
            let pointer: AccessoryBubble.PointerEdge
            switch edge {
            case .left:
                x = min(bounds.width - width - 12, max(workspaceLeft + 12, anchor.maxX + 8))
                y = min(max(12, anchor.midY - height / 2), bounds.height - height - 12)
                pointer = .left
            case .right:
                x = max(workspaceLeft + 12, anchor.minX - width - 8)
                y = min(max(12, anchor.midY - height / 2), bounds.height - height - 12)
                pointer = .right
            case .top, .bottom:
                x = min(max(workspaceLeft + 12, anchor.midX - width / 2), bounds.width - width - 12)
                let below = edge == .top && anchor.maxY + height + 10 < bounds.maxY - safeAreaInsets.bottom
                y = min(max(12, below ? anchor.maxY + 8 : anchor.minY - height - 8),
                        bounds.height - height - 12)
                pointer = below ? .top : .bottom
            }
            target = CGRect(x: x, y: y, width: width, height: height)
            popover.pointerEdge = pointer
            popover.pointerX = anchor.midX - target.minX
            popover.pointerY = anchor.midY - target.minY
            contentTop = pointer == .top ? 12 : 0
            contentLeft = pointer == .left ? 12 : 0
            contentRight = pointer == .right ? 12 : 0
        }
        popoverTitle.frame = CGRect(x: contentLeft + 35, y: contentTop + 16,
                                     width: width - 70 - contentLeft - contentRight, height: 31)
        popoverClose.frame = CGRect(x: width - 65 - contentRight, y: contentTop + 9,
                                    width: 52, height: 52)
        popoverBack.frame = CGRect(x: contentLeft + 13, y: contentTop + 9,
                                   width: 52, height: 52)
        if kind == .laser {
            for (index, choice) in laserChoices.enumerated() {
                choice.frame = CGRect(x: contentLeft + 16 + CGFloat(index) * 132, y: contentTop + 75,
                                      width: 124, height: 96)
            }
        } else if kind == .modes {
            let margin: CGFloat = 16 + contentLeft
            let gap: CGFloat = 10
            let cardWidth = (width - contentLeft - contentRight - 32 - 2 * gap) / 3
            for (index, choice) in modeChoices.enumerated() {
                choice.frame = CGRect(x: margin + CGFloat(index) * (cardWidth + gap),
                                      y: contentTop + 70, width: cardWidth, height: 112)
            }
            eraserModeDescription.frame = CGRect(x: margin + 8, y: contentTop + 191,
                width: width - 48 - contentLeft - contentRight, height: 44)
        } else if kind == .controls {
            let left: CGFloat = 24 + contentLeft
            let right: CGFloat = width - 75 - contentRight
            filterHeading.frame = CGRect(x: left, y: contentTop + 68, width: 180, height: 25)
            filterIcon.frame = CGRect(x: left, y: contentTop + 103, width: 23, height: 26)
            filterLabel.frame = CGRect(x: left + 29, y: contentTop + 103, width: 190, height: 31)
            filterHoverRow.frame = CGRect(x: left - 8, y: contentTop + 98,
                                          width: width - 32 - contentLeft - contentRight, height: 42)
            filterSwitch.frame = CGRect(x: right, y: contentTop + 101, width: 58, height: 34)
            for index in 0..<3 {
                let rowY = contentTop + 143 + CGFloat(index) * 40
                extraEraserRows[index].frame = CGRect(x: left - 8, y: rowY - 4,
                    width: width - 32 - contentLeft - contentRight, height: 39)
                extraEraserIcons[index].frame = CGRect(x: left, y: rowY + 1, width: 23, height: 25)
                extraEraserLabels[index].frame = CGRect(x: left + 29, y: rowY, width: 180, height: 29)
                extraEraserSwitches[index].frame = CGRect(x: right, y: rowY, width: 58, height: 34)
            }
            filterHint.frame = CGRect(x: left, y: contentTop + 268,
                                      width: width - 48 - contentLeft - contentRight, height: 23)
            settingsDivider.frame = CGRect(x: left, y: contentTop + 298,
                                           width: width - 48 - contentLeft - contentRight, height: 1)
            clearPageButton.frame = CGRect(x: left, y: contentTop + 306,
                                           width: width - 48 - contentLeft - contentRight, height: 40)
            autoLabel.frame = CGRect(x: left, y: contentTop + 354, width: 245, height: 29)
            autoHoverRow.frame = CGRect(x: left - 8, y: contentTop + 345,
                                        width: width - 32 - contentLeft - contentRight, height: 42)
            autoSwitch.frame = CGRect(x: right, y: contentTop + 350, width: 58, height: 34)
            resetEraserButton.frame = CGRect(x: left, y: contentTop + 404,
                width: width - 48 - contentLeft - contentRight, height: 40)
        } else if kind == .lasso {
            let left: CGFloat = contentLeft + 18
            let cardWidth = (width - contentLeft - contentRight - 46) / 2
            for (index, choice) in lassoModeChoices.enumerated() {
                choice.frame = CGRect(x: left + CGFloat(index) * (cardWidth + 10),
                                      y: contentTop + 68, width: cardWidth, height: 98)
            }
            lassoFilterHeading.frame = CGRect(x: left + 4, y: contentTop + 181,
                                              width: width - 55, height: 25)
            lassoFilterIcon.frame = CGRect(x: left + 4, y: contentTop + 214, width: 23, height: 26)
            lassoFilterLabel.frame = CGRect(x: left + 33, y: contentTop + 214,
                                            width: 210, height: 29)
            lassoFilterHoverRow.frame = CGRect(x: left, y: contentTop + 209,
                width: width - 2 * left - contentRight, height: 42)
            lassoFilterSwitch.frame = CGRect(x: width - 76 - contentRight,
                                             y: contentTop + 211, width: 58, height: 34)
            for index in 0..<3 {
                let rowY = contentTop + 250 + CGFloat(index) * 42
                extraLassoRows[index].frame = CGRect(x: left, y: rowY - 3,
                    width: width - 2 * left - contentRight, height: 39)
                extraLassoIcons[index].frame = CGRect(x: left + 4, y: rowY + 1, width: 23, height: 25)
                extraLassoLabels[index].frame = CGRect(x: left + 33, y: rowY, width: 180, height: 29)
                extraLassoSwitches[index].frame = CGRect(x: width - 76 - contentRight,
                    y: rowY, width: 58, height: 34)
            }
            noteLassoRow.frame = CGRect(x: left, y: contentTop + 373,
                width: width - 2 * left - contentRight, height: 39)
            noteLassoIcon.frame = CGRect(x: left + 4, y: contentTop + 377,
                width: 23, height: 25)
            noteLassoLabel.frame = CGRect(x: left + 33, y: contentTop + 376,
                width: 180, height: 29)
            noteLassoSwitch.frame = CGRect(x: width - 76 - contentRight,
                y: contentTop + 376, width: 58, height: 34)
            imageLassoRow.frame = CGRect(x: left, y: contentTop + 415,
                width: width - 2 * left - contentRight, height: 39)
            imageLassoIcon.frame = CGRect(x: left + 4, y: contentTop + 419,
                width: 23, height: 25)
            imageLassoLabel.frame = CGRect(x: left + 33, y: contentTop + 418,
                width: 180, height: 29)
            imageLassoSwitch.frame = CGRect(x: width - 76 - contentRight,
                y: contentTop + 418, width: 58, height: 34)
            textLassoRow.frame = CGRect(x: left, y: contentTop + 457,
                width: width - 2 * left - contentRight, height: 39)
            textLassoIcon.frame = CGRect(x: left + 4, y: contentTop + 461,
                width: 23, height: 25)
            textLassoLabel.frame = CGRect(x: left + 33, y: contentTop + 460,
                width: 180, height: 29)
            textLassoSwitch.frame = CGRect(x: width - 76 - contentRight,
                y: contentTop + 460, width: 58, height: 34)
            lassoResetButton.frame = CGRect(x: left, y: contentTop + 514,
                width: width - 2 * left - contentRight, height: 42)
        }
        if animated {
            UIView.animate(withDuration: 0.52, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.popover.setAnchorSafeFrame(target)
                if !self.popover.isBottomSheet { self.popover.pinAnimationToPointer() }
            }
        } else {
            if popover.isBottomSheet { popover.resetAnchorToCenter() }
            popover.setAnchorSafeFrame(target)
            if !popover.isBottomSheet { popover.pinAnimationToPointer() }
        }
    }

    func closePopover(animated: Bool = true) {
        guard openPopover != nil else { return }
        lassoPageEpoch += 1 // Invalidate any pending page-slide completion.
        lassoDepartingButton?.removeFromSuperview()
        lassoDepartingButton = nil
        openPopover = nil
        popover.isUserInteractionEnabled = true
        for item in lassoItems { item.transform = .identity }
        popover.layer.removeAllAnimations()
        if popover.isBottomSheet { hideSheetBackdropIfNoSheet(animated: animated) }
        if !animated {
            popover.isHidden = true
            popover.alpha = 1
            popover.transform = .identity
            popover.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            return
        }
        if popover.isBottomSheet {
            let slideY = popover.frame.height + 24
            UIView.animate(withDuration: 0.24, delay: 0,
                           options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
                self.popover.transform = CGAffineTransform(translationX: 0, y: slideY)
            } completion: { _ in
                if self.openPopover == nil {
                    self.popover.isHidden = true
                    self.popover.alpha = 1
                    self.popover.transform = .identity
                    self.popover.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                }
            }
            return
        }
        UIView.animate(withDuration: 0.17, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.popover.alpha = 0
            self.popover.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        } completion: { _ in
            if self.openPopover == nil {
                self.popover.isHidden = true
                self.popover.transform = .identity
                self.popover.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            }
        }
    }

    @objc func selectLaserType(_ choice: AccessoryButton) {
        interactionFeedback(choice, pencil: choice.wasPressedByPencil)
        laserPointMode = choice.tag == 0
        UserDefaults.standard.set(laserPointMode, forKey: "goodnotes.laserPointMode")
        for (index, button) in laserChoices.enumerated() {
            button.isSelectedMode = (index == 0) == laserPointMode
            button.setTitleColor(button.isSelectedMode ? .white : AppTheme.ink, for: .normal)
        }
        laserOverlay.pointMode = laserPointMode
        laserOverlay.setNeedsDisplay()
        syncSqueezeRingState()
    }

    func renewLaserExpiry() {
        laserEpoch += 1
        let epoch = laserEpoch
        laserExpiry?.invalidate()
        laserFadeLink?.invalidate()
        laserFadeLink = nil
        laserOverlay.marksOpacity = 1
        laserExpiry = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            guard let self, self.laserEpoch == epoch else { return }
            self.laserFadeStart = CACurrentMediaTime()
            let link = CADisplayLink(target: self, selector: #selector(self.fadeLaserMarksStep))
            link.add(to: .main, forMode: .common)
            self.laserFadeLink = link
        }
    }

    @objc func fadeLaserMarksStep() {
        let fraction = min(1, (CACurrentMediaTime() - laserFadeStart) / 0.5)
        laserOverlay.marksOpacity = CGFloat(1 - fraction)
        if fraction >= 1 {
            laserFadeLink?.invalidate()
            laserFadeLink = nil
            laserOverlay.marks.removeAll()
            laserOverlay.marksOpacity = 1
        }
    }

    @objc func selectEraserMode(_ choice: EraserModeChoice) {
        buttonFeedback(choice, wasPencil: choice.wasPressedByPencil)
        eraserMode = choice.mode
        UserDefaults.standard.set(eraserMode.rawValue, forKey: PreferenceKey.eraserMode)
        modeButton.display(eraserMode)
        modeChoices.forEach { $0.setSelected($0.mode == eraserMode) }
        updateEraserModeDescription()
        // Keep the type window open so modes can be compared immediately.
        updateHoverCursor()
    }

    func updateEraserModeDescription() {
        switch eraserMode {
        case .standard: eraserModeDescription.text = "Effizientes Löschen ohne Spuren zu hinterlassen."
        case .precision: eraserModeDescription.text = "Präzises Löschen für kleine Details."
        case .stroke: eraserModeDescription.text = "Ganze Striche durch einmaliges Berühren löschen."
        }
    }

    @objc func selectEraserSize(_ button: EraserSizeButton) {
        buttonFeedback(button, wasPencil: button.wasPressedByPencil)
        eraserSizeIndex = button.index
        UserDefaults.standard.set(eraserSizeIndex, forKey: PreferenceKey.eraserSize)
        sizeButtons.forEach { $0.isSelectedSize = $0.index == eraserSizeIndex }
        dismissBar3Windows()
        updateHoverCursor()
        syncSqueezeRingState()
    }

    func configureHistoryButton(_ button: HistoryButton, image: String,
                                        label: String, action: Selector) {
        // V105 (#16): Thicker official B06UndoThick icon (mirrored for Redo) matching Squeeze Bar.
        let dark = traitCollection.userInterfaceStyle == .dark
        let thickName = "B06UndoThick" + (dark ? "White" : "Black")
        if let raw = UIImage(named: thickName, in: .module, compatibleWith: nil) {
            let scaled = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: 24, height: 24))
            }.withRenderingMode(.alwaysOriginal)
            button.setArtwork(image == "Undo" ? scaled : scaled.withHorizontallyFlippedOrientation())
        } else {
            let base = image == "Undo" ? "BWUndo" : "BWRedo"
            button.setArtwork(BlattwerkArtwork.fixed(base + (dark ? "White" : "Black"),
                traits: traitCollection))
        }
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    func updateHistoryButtons() {
        let idle = activePencil == nil
        // During writing these controls keep their normal appearance but
        // never accept input; no distracting grey/disabled transition.
        if !idle {
            undoButton.isPencilHovered = false
            redoButton.isPencilHovered = false
        }
        // Freeze the visual state while a Pencil stroke is in progress:
        // disable interaction, but do not fade or newly light either button.
        if idle {
            undoButton.showsUnavailable = undoStack.isEmpty
            redoButton.showsUnavailable = redoStack.isEmpty
            squeezeRing.canUndo = !undoStack.isEmpty
            squeezeRing.undoCount = undoStack.count
            squeezeRing.redoCount = redoStack.count
        }
        undoButton.isEnabled = !undoStack.isEmpty && idle
        redoButton.isEnabled = !redoStack.isEmpty && idle
    }

    func diagnosticInteractionPath() -> String {
        if draggingFloating { return "BAR-ZIEHEN" }
        if lassoTouch != nil { return "LASSO-\(lassoMode.rawValue.uppercased())" }
        if transformTouch != nil { return "AUSWAHL-TRANSFORM" }
        if activePencil != nil { return "PENCIL-\(tool.rawValue.uppercased())" }
        if recognizerPinching || fingers.count > 1 { return "PINCH" }
        if !fingers.isEmpty { return "PAN" }
        if spring != nil { return "NACHLAUF" }
        return "LEERLAUF"
    }

    func diagnosticContext() -> String {
        let active: String
        if activePencil != nil { active = tool == .eraser ? "Pencil/Radierer aktiv" : "Pencil/Zeichnen aktiv" }
        else if recognizerPinching || fingers.count > 1 { active = "Pinch aktiv" }
        else if !fingers.isEmpty { active = "Finger/Pan aktiv" }
        else if spring != nil { active = "Nachlauf aktiv" }
        else { active = "Ruhezustand" }
        let toolName = preparedTool?.rawValue ?? tool.rawValue
        let bytesMB = Double(inkTileCacheBytes) / 1_048_576
        var strokeCountsByTool: [String: Int] = [:]
        var sampleCountsByTool: [String: Int] = [:]
        var totalSamples = 0
        for stroke in page.strokes {
            let toolName = stroke.tool.rawValue
            totalSamples += stroke.samples.count
            strokeCountsByTool[toolName, default: 0] += 1
            sampleCountsByTool[toolName, default: 0] += stroke.samples.count
        }
        let sampleValueMiB = Double(totalSamples) * Double(MemoryLayout<StrokeSample>.stride) / 1_048_576
        let perToolCounts = strokeCountsByTool.keys.sorted().map {
            "\($0)=\(strokeCountsByTool[$0] ?? 0) Striche/\(sampleCountsByTool[$0] ?? 0) Samples"
        }.joined(separator: " | ")
        let normalizedViewport = normalizedInkRect(inkViewportReferenceRects(frame: pageFrame).visible)
        let visibleCandidates = normalizedViewport.isNull ? [] : strokes(intersecting: normalizedViewport)
        var visibleStrokeCountsByTool: [String: Int] = [:]
        var visibleSampleCountsByTool: [String: Int] = [:]
        var visibleCandidateSamples = 0
        for stroke in visibleCandidates {
            let toolName = stroke.tool.rawValue
            visibleCandidateSamples += stroke.samples.count
            visibleStrokeCountsByTool[toolName, default: 0] += 1
            visibleSampleCountsByTool[toolName, default: 0] += stroke.samples.count
        }
        let visiblePerToolCounts = visibleStrokeCountsByTool.keys.sorted().map {
            "\($0)=\(visibleStrokeCountsByTool[$0] ?? 0) Striche/\(visibleSampleCountsByTool[$0] ?? 0) Samples"
        }.joined(separator: " | ")
        let viewportDescription: String
        if normalizedViewport.isNull {
            viewportDescription = "Sichtbarer Seitenausschnitt normiert: nicht verfügbar"
        } else {
            viewportDescription = String(format: "Sichtbarer Seitenausschnitt normiert: x=%.3f y=%.3f w=%.3f h=%.3f",
                normalizedViewport.origin.x, normalizedViewport.origin.y,
                normalizedViewport.width, normalizedViewport.height)
        }
        return String(format: "Werkzeug: %@ | Zustand: %@\nStriche: %d | Cache-Präfix: %d\nSamples: %d | Sample-Zahlenwerte≈%.2f MiB (Array-/Modell-Overhead nicht enthalten)\nStriche/Samples je Werkzeug: %@\nSichtbare Raumindex-Kandidaten: %d Striche / %d Samples | je Werkzeug: %@\nZoom: %.2f× | sichtbare Fläche: %.0f × %.0f pt\nTiles: %d | geschätzter Cache: %.1f MiB | Limit: %.0f MiB\nIndex: %d Strich-IDs / %d Rasterzellen\nRenderqualität: %@\n%@",
            toolName, active, page.strokes.count, inkLayerCount, totalSamples, sampleValueMiB,
            perToolCounts.isEmpty ? "keine" : perToolCounts,
            visibleCandidates.count, visibleCandidateSamples,
            visiblePerToolCounts.isEmpty ? "keine" : visiblePerToolCounts,
            zoom, canvasRect.width, canvasRect.height, inkTiles.count, bytesMB,
            Double(inkTileMemoryLimit) / 1_048_576, strokeIndicesByID.count, spatialGrid.count,
            renderQuality.shortDescription, viewportDescription)
    }

    func updateRenderQuality(_ quality: RenderQualitySettings) {
        guard quality != renderQuality else { return }
        renderQuality = quality
        previewOverlay.renderQuality = quality
        previewOverlay.setNeedsDisplay()
        performanceDiagnostics.updateRenderQuality(quality)
        // Keep the old cached image visible as a correct interim image. The
        // existing idle-frame tile bake replaces at most one stale-quality
        // tile per draw instead of rebuilding the whole viewport on the slider.
        cancelInkTileBake()
        if !diagnosticPanelVisible { setNeedsDisplay(bounds) }
    }

    func resumeDiagnosticFrameSampling() {
        guard performanceDiagnostics.isRecording, !diagnosticPanelVisible,
              diagnosticDisplayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(sampleDiagnosticFrame(_:)))
        link.add(to: .main, forMode: .common)
        diagnosticDisplayLink = link
        lastDiagnosticFrameTimestamp = nil
    }

    func pauseDiagnosticFrameSampling() {
        diagnosticDisplayLink?.invalidate()
        diagnosticDisplayLink = nil
        lastDiagnosticFrameTimestamp = nil
    }

    @objc func sampleDiagnosticFrame(_ link: CADisplayLink) {
        guard performanceDiagnostics.isRecording, !diagnosticPanelVisible,
              UIApplication.shared.applicationState == .active else {
            lastDiagnosticFrameTimestamp = nil
            return
        }
        let timestamp = link.timestamp
        if let previous = lastDiagnosticFrameTimestamp {
            let interval = timestamp - previous
            // Background/suspension gaps are not rendering jank. Normal missed
            // refreshes stay visible in the distribution and slow-event log.
            if interval > 0, interval <= 1 {
                let actual = interval * 1000
                let expected = expectedDiagnosticFrameMilliseconds(for: link)
                performanceDiagnostics.recordFrameInterval(actualMilliseconds: actual,
                    expectedMilliseconds: expected,
                    interactionPath: diagnosticInteractionPath())
            }
        }
        lastDiagnosticFrameTimestamp = timestamp
    }

    func expectedDiagnosticFrameMilliseconds(for link: CADisplayLink) -> Double {
        // `targetTimestamp - timestamp` is the display link's target refresh
        // interval in seconds. A 0.1-second minimum is 100 ms, not a harmless
        // epsilon, and hid most missed refreshes in the V60 report.
        let targetInterval = link.targetTimestamp - link.timestamp
        if targetInterval.isFinite, targetInterval > 0, targetInterval <= 1 {
            return targetInterval * 1000
        }
        let maximumFPS = max(1, window?.screen.maximumFramesPerSecond ?? 60)
        return 1000 / Double(maximumFPS)
    }

    func joinConnectedLines() -> Bool {
        guard page.strokes.count >= 2, let newest = page.strokes.last,
              newest.tool == .drawShape || newest.tool == .fineliner,
              let current = newest.shape, current.kind.mergesIntoPolyline else { return false }
        for index in page.strokes.indices.dropLast().reversed() {
            let old = page.strokes[index]
            guard old.tool == newest.tool, old.appearance == newest.appearance,
                  let previous = old.shape, previous.kind.mergesIntoPolyline,
                  let shape = ShapeChains.joining(previous, with: current,
                                                  pageWidth: pageFrame.width) else { continue }
            var combined = InkStroke(tool: old.tool, samples: [], appearance: old.appearance)
            combined.setShape(shape)
            page.strokes.removeLast()
            page.strokes.remove(at: index)
            page.strokes.append(combined)
            return true
        }
        return false
    }

    func recordCompletedGesture() {
        guard let before = pendingHistoryBefore else { return }
        pendingHistoryBefore = nil
        if tool == .drawShape, let index = page.strokes.indices.last {
            let samples = page.strokes[index].samples
            let recognized = ShapeRecognition.recognize(samples, pageWidth: pageFrame.width)
            let polygon = ShapeChains.contour(samples.map(\.point), pageWidth: pageFrame.width)
            let alignEnabled = penSettings.options(.shape).alignShapes
            let existingAnchors: [CGPoint] = alignEnabled ? page.strokes.dropLast().flatMap { stroke -> [CGPoint] in
                guard stroke.tool == .drawShape || stroke.tool == .fineliner,
                      let shape = stroke.shape, shape.kind.supportsShapeSnapping else { return [] }
                return shape.anchors()
            } : []
            let existingLinePairs: [(CGPoint, CGPoint)] = alignEnabled
                ? existingStraightLinePairs(excludingCurrent: true) : []
            let first = samples.first?.point
            let last = samples.last?.point
            let extent = SelectionGeometry.bounds(of: [page.strokes[index]])
            let nearStart: Bool
            if let first, let last, let extent, samples.count >= 8 {
                let distance = hypot((last.x - first.x) * pageFrame.width,
                                     (last.y - first.y) * pageFrame.height)
                let reach = max(extent.width * pageFrame.width,
                                extent.height * pageFrame.height)
                nearStart = distance < 10 && reach > 24
            } else { nearStart = false }
            if let polygon, recognized == nil || recognized?.kind == .polyline ||
                recognized?.kind == .line || recognized?.kind == .curve {
                if nearStart {
                    // V157 (P7): a contour returning to its start point is a
                    // CLOSED loop — endpoint snapping would tear the loop open
                    // and poison the shapes drawn right afterwards ("zeichnet
                    // weiter, geht es immer noch nicht richtig"). It keeps its
                    // raw polygon shape and gets the closed-fragment flag so
                    // every renderer draws the closing edge.
                    page.strokes[index].setShape(polygon)
                    page.strokes[index].isClosedFragment = true
                } else {
                    // V88 (#14): Snap silently ONLY on lift — no haptics in Draw Shape.
                    page.strokes[index].setShape(ShapeChains.snappingEndpoints(polygon,
                        to: existingAnchors, pageWidth: pageFrame.width,
                        connectedLinePairs: existingLinePairs))
                }
            } else if nearStart, recognized == nil ||
                recognized?.kind == .line || recognized?.kind == .curve {
                // V156 (P7): The close-confirmation bubble is removed
                // entirely on user request. A freehand contour that returns
                // to its start point closes automatically again — exactly the
                // proven V154 behaviour, with no prompt, no extra state, and
                // nothing interrupting the drawing flow.
                page.strokes[index].isClosedFragment = true
                page.strokes[index].wasPrecisionClipped = true
            } else if var recognized {
                if recognized.kind == .polyline {
                    let corners = ShapeChains.strongCorners(recognized.vertices,
                        pageWidth: pageFrame.width)
                    if corners.count >= 2 {
                        recognized.vertices = corners
                        recognized.start = corners[0]
                        recognized.end = corners[corners.count - 1]
                    }
                }
                if recognized.kind != .line {
                    recognized = ShapeRecognition.snapRightAngles(recognized, thresholdDegrees: 9)
                }
                page.strokes[index].setShape(ShapeChains.snappingEndpoints(recognized,
                    to: existingAnchors, pageWidth: pageFrame.width,
                    connectedLinePairs: existingLinePairs))
            }
            if let line = page.strokes[index].shape, line.kind == .line {
                // Single unified silent snap pass for recognized straight lines on lift.
                page.strokes[index].setShape(
                    snappingRecognizedLine(line, touch: activePencil, emitHaptics: false))
            }
            if alignEnabled {
                // A newly completed line/polyline segment may join an existing
                // chain repeatedly, including closing a polygon. Curves never merge.
                for _ in 0..<min(64, page.strokes.count) {
                    if !joinConnectedLines() { break }
                }
            }
        }
        if tool == .fineliner, penSettings.options(.main).alignShapes,
           let index = page.strokes.indices.last,
           let shape = page.strokes[index].shape, shape.kind.mergesIntoPolyline {
            for _ in 0..<min(64, page.strokes.count) {
                if !joinConnectedLines() { break }
            }
        }
        if tool == .highlighter, penSettings.options(.marker).straightLine,
           let index = page.strokes.indices.last,
           page.strokes[index].shape == nil,
           let first = page.strokes[index].samples.first?.point,
           let last = page.strokes[index].samples.last?.point,
           hypot((last.x - first.x) * pageFrame.width,
                 (last.y - first.y) * pageFrame.height) > 8 {
            let line = InkShape(kind: .line, start: first, end: last)
            let snapped = snappingHighlighterLineToRightAngle(line)
            // V84: preserve "rounded" marker kind on straight lines so ends stay
            // crisp rounded rectangles perpendicular to the line direction.
            page.strokes[index].setShape(snapped)
            if legacyLiveStroke?.id == page.strokes[index].id {
                legacyLiveStroke = page.strokes[index]
            }
        }
        // A connected Draw Shape chain is committed as ONE undo step from
        // the pre-gesture snapshot; unrelated ink remains independent.
        previewShape = nil
        guard before != page.strokes else { return }
        // Keep the pre-gesture cache intact until touchesEnded can rebake the
        // eraser's dirty region. A rejected partial rebake still fully rebuilds.
        // The live stroke already contains both smoothing passes. Its geometry
        // and the undo snapshot are identical at lift: no second pass, delayed
        // morph or transient white cache redraw after releasing the Pencil.
        undoStack.append(HistoryEntry(pageIndex: activePageIndex, pageID: page.id, before: before, after: page.strokes))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll() // A new stroke invalidates the redo branch.
        updateHistoryButtons()
        reconcileSelectionAfterHistory()
        refreshPagesSidebar()
    }

    var availableScrubSteps: Int {
        let barTopInSelf = historyBar.convert(historyBar.bounds, to: self).minY
        let room = max(0, bounds.height - safeAreaInsets.bottom - barTopInSelf - 58)
        return min(scrubRedoMode ? redoStack.count : undoStack.count, Int(room / 46))
    }

    func layoutUndoTimeline(animateSnap: Bool = false) {
        let steps = availableScrubSteps
        undoTimeline.steps = steps
        undoTimeline.selectedSteps = scrubCount
        undoTimeline.currentStepFloat = scrubTravel / 46.0
        let height = barHeight + CGFloat(steps) * 46
        let railTarget = CGRect(x: scrubRailFrame.minX + (scrubRedoMode ? 47 : 0),
                                y: scrubRailFrame.minY, width: 48, height: height)
        if historyBar.frame != railTarget && !restoringHistoryBar {
            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.historyBar.frame = railTarget
                self.historyBar.layer.shadowPath = UIBezierPath(roundedRect: self.historyBar.bounds,
                    cornerRadius: 12).cgPath
            }
        }
        undoTimeline.frame = CGRect(x: 0, y: 0, width: 48, height: height)
        // V100 (#1): Crisp elastic detent snapping between dividers matching the Squeeze Bar —
        // taut rubber-band play inside each square slot before popping elastically across
        // each divider onto the next step!
        let nearest = CGFloat(scrubCount) * 46
        let rawDelta = scrubTravel - nearest
        let elasticPlay = max(-8.5, min(8.5, rawDelta * 0.38))
        let target = CGRect(x: 4, y: 4 + nearest + elasticPlay,
                            width: 40, height: 40)
        let activeBtn = scrubRedoMode ? redoButton : undoButton
        if animateSnap {
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.72, initialSpringVelocity: 0.9,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                activeBtn.frame = target
            }
        } else {
            UIView.animate(withDuration: 0.06, delay: 0,
                           options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                activeBtn.frame = target
            }
        }
    }

    /// Canonical resting geometry for the top-left Undo/Redo rail and buttons.
    /// Shared by `layoutSubviews()` and `scrubUndo(_:)` so rapid back-to-back
    /// scrubs can never snapshot an animated/shrunk frame as the resting size.
    func canonicalHistoryFrames() -> (rail: CGRect, undo: CGRect, redo: CGRect) {
        let historyWidth = 2 * barHeight
        let topY: CGFloat = isTopBarsHidden
            ? (resolvedStatusInset() + 44)
            : (dockCenter(.top).y - barHeight / 2)
        let rail = CGRect(x: workspaceLeft + 12, y: topY,
                          width: historyWidth, height: barHeight)
        let historyButtonWidth: CGFloat = 44
        let historyButtonHeight: CGFloat = 42
        let historyGap: CGFloat = 4
        let historyStart = (historyWidth - 2 * historyButtonWidth - historyGap) / 2
        let undo = CGRect(x: historyStart, y: (barHeight - historyButtonHeight) / 2,
                          width: historyButtonWidth, height: historyButtonHeight)
        let redo = CGRect(x: historyStart + historyButtonWidth + historyGap,
                          y: (barHeight - historyButtonHeight) / 2,
                          width: historyButtonWidth, height: historyButtonHeight)
        return (rail, undo, redo)
    }

    @objc func scrubUndo(_ gesture: HistoryScrubRecognizer) {
        switch gesture.state {
        case .began:
            restoringHistoryBar = false
            undoTimeline.alpha = 1
            historyBar.layer.removeAllAnimations()
            undoButton.layer.removeAllAnimations()
            redoButton.layer.removeAllAnimations()
            // V103 (#5): NEVER reparent `historyBar` inside `.began` (reparenting cancels
            // `HistoryScrubRecognizer` mid-gesture!). Keep `historyBar` inside `compactStickyScroll`
            // (which has a horizontal-only `layer.mask` extending downward) and lock horizontal scroll.
            historyScrubWasCompactSticky = compactStickyActive && historyBar.superview === compactStickyScroll
            let canonical = canonicalHistoryFrames()
            let baseRailFrame = historyScrubWasCompactSticky
                ? CGRect(x: 8, y: 0, width: canonical.rail.width, height: barHeight)
                : canonical.rail
            scrubRedoMode = gesture.initialLocationInView.x >= baseRailFrame.width / 2
            guard activePencil == nil,
                  !(scrubRedoMode ? redoStack : undoStack).isEmpty else {
                historyBar.frame = baseRailFrame
                undoButton.frame = canonical.undo
                redoButton.frame = canonical.redo
                historyScrubWasCompactSticky = false
                return
            }
            if historyScrubWasCompactSticky {
                compactStickyScroll.isScrollEnabled = false
                compactStickyBar3.scrubbingHistoryBar = historyBar
                compactStickyScroll.bringSubviewToFront(historyBar)
                historyBar.backgroundColor = AppTheme.surface
                historyBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
                historyBar.layer.borderWidth = 1
                historyBar.layer.cornerRadius = 12
                historyBar.layer.shadowOpacity = 0.17
                updateCompactStickyScrollMask()
            }
            closePopover()
            scrubOriginal = page.strokes
            scrubIsPencil = gesture.wasPressedByPencil
            scrubCount = 0
            scrubTravel = 0
            scrubRailFrame = baseRailFrame
            scrubUndoFrame = canonical.undo
            scrubRedoFrame = canonical.redo
            (scrubRedoMode ? undoButton : redoButton).isHidden = true
            clearSelection()
            (scrubRedoMode ? redoButton : undoButton).isScrubbing = true
            undoTimeline.isHidden = false
            layoutUndoTimeline()
            if scrubIsPencil, #available(iOS 17.5, *) { canvasFeedback.prepare() }
            else { legacyFeedback.prepare() }
            fallthrough
        case .changed:
            guard let original = scrubOriginal else { return }
            scrubTravel = min(CGFloat(availableScrubSteps) * 46,
                              max(0, gesture.translation(in: self).y))
            let count = min(availableScrubSteps, Int((scrubTravel / 46).rounded()))
            let previousCount = scrubCount
            scrubCount = count
            layoutUndoTimeline(animateSnap: count != previousCount)
            guard count != previousCount else { return }
            if count == 0 {
                page.strokes = original
            } else {
                let targetEntry = scrubRedoMode
                    ? redoStack[redoStack.count - count]
                    : undoStack[undoStack.count - count]
                if !targetEntry.isPageCountMutation {
                    let targetIdx = targetEntry.pageID.flatMap { id in pages.firstIndex(where: { $0.id == id }) } ?? targetEntry.pageIndex
                    if targetIdx == activePageIndex {
                        page.strokes = scrubRedoMode ? targetEntry.after : targetEntry.before
                    }
                }
            }
            // V107 (#1): Keep live Undo/Redo scrubbing 120 Hz fluid on complex steps with ZERO
            // tile flicker or main-thread lag: delay/coalesce preview rendering off-main-thread
            // into `scrubPreviewOverlayView` while keeping existing committed tiles intact!
            if count == 0 {
                dismissScrubPreviewOverlay()
                if isZoomViewActive {
                    syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
                    refreshZoomBluePreviewAfterDocumentMutation()
                }
            } else {
                if isZoomViewActive && zoomViewState.autoAdvancePreviewActive {
                    refreshZoomBluePreviewAfterDocumentMutation()
                }
                scheduleDebouncedScrubPreview(strokes: page.strokes)
            }
            let barScreen = historyBar.convert(historyBar.bounds, to: self)
            for step in stride(from: previousCount + (count > previousCount ? 1 : -1),
                               through: count, by: count > previousCount ? 1 : -1) where step > 0 {
                if scrubIsPencil, #available(iOS 17.5, *) {
                    canvasFeedback.alignmentOccurred(at: CGPoint(x: barScreen.midX,
                        y: barScreen.minY + CGFloat(step) * 46 + 23))
                    canvasFeedback.prepare()
                } else { legacyFeedback.selectionChanged(); legacyFeedback.prepare() }
            }
        case .ended, .cancelled, .failed:
            guard let original = scrubOriginal else { return }
            let steps = gesture.state == .ended ? scrubCount : 0
            page.strokes = original
            rebuildStrokeIndex()
            scrubOriginal = nil
            scrubCount = 0
            scrubTravel = 0
            (scrubRedoMode ? redoButton : undoButton).isScrubbing = false
            if steps > 0 {
                // Keep any active scrub preview pinned until the committed tiles swap in atomically.
                armScrubPreviewSwapHandoff()
            } else {
                dismissScrubPreviewOverlay()
                if isZoomViewActive {
                    syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
                }
            }
            undoButton.isHidden = false
            redoButton.isHidden = false
            restoringHistoryBar = true
            let canonical = canonicalHistoryFrames()
            let targetRail: CGRect = (historyScrubWasCompactSticky && compactStickyActive)
                ? CGRect(x: 8, y: 0, width: canonical.rail.width, height: barHeight)
                : canonical.rail
            let targetUndo = canonical.undo
            let targetRedo = canonical.redo
            UIView.animate(withDuration: 0.27, delay: 0,
                           usingSpringWithDamping: 0.82, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.historyBar.frame = targetRail
                self.undoButton.frame = targetUndo
                self.redoButton.frame = targetRedo
                self.undoTimeline.alpha = 0
                self.historyBar.layer.shadowPath = UIBezierPath(
                    roundedRect: self.historyBar.bounds, cornerRadius: 12).cgPath
            } completion: { _ in
                guard self.restoringHistoryBar else { return }
                self.undoTimeline.isHidden = true
                self.undoTimeline.alpha = 1
                self.restoringHistoryBar = false
                self.compactStickyBar3.scrubbingHistoryBar = nil
                if self.historyScrubWasCompactSticky && self.compactStickyActive {
                    self.historyScrubWasCompactSticky = false
                    self.historyBar.backgroundColor = .clear
                    self.historyBar.layer.borderWidth = 0
                    self.historyBar.layer.shadowOpacity = 0
                    self.historyBar.layer.cornerRadius = 0
                    self.layoutCompactStickyBar3()
                } else {
                    self.historyScrubWasCompactSticky = false
                    let rest = self.canonicalHistoryFrames()
                    self.historyBar.frame = rest.rail
                    self.undoButton.frame = rest.undo
                    self.redoButton.frame = rest.redo
                }
            }
            if steps > 0 {
                if scrubRedoMode { performRedo(steps: steps) }
                else { performUndo(steps: steps) }
            }
            else { invalidateInk(bounds) }
        default: break
        }
    }

    // MARK: - V107 (#1) / V108 (#1): Crisp Full-Zoom Viewport-Cropped Background Scrub Preview

    func scheduleDebouncedScrubPreview(strokes: [InkStroke]) {
        if isMetalEngineActive {
            scrubPreviewOverlayView.isHidden = true
            metalPageScene.setCommittedStrokes(strokes, aspect: page.template.aspectRatio)
            renderMetalCanvases(syncWithTransaction: false)
            if isZoomViewActive {
                syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
                refreshZoomBluePreviewAfterDocumentMutation()
            }
            return
        }
        scrubPreviewDebounceWork?.cancel()
        scrubPreviewFallbackWork?.cancel()
        scrubPreviewAwaitingSwap = false
        scrubPreviewRenderToken &+= 1
        let token = scrubPreviewRenderToken
        let template = page.template
        let sheetBounds = activePaperSheet.bounds
        guard sheetBounds.width > 1, sheetBounds.height > 1 else { return }

        // V108 (#1): Compute the visible viewport crop in activePaperSheet coordinates and render
        // at full `screenScale * zoom` so Undo/Redo scrubbing stays 100% Retina-crisp at ANY zoom!
        let screenScale = window?.screen.scale ?? UIScreen.main.scale
        let effectiveZoom = max(1.0, fingerScrollView.zoomScale)
        var cropRect = sheetBounds
        let sheetInSelf = activePaperSheet.convert(sheetBounds, to: self)
        let visibleInSelf = sheetInSelf.intersection(bounds)
        if !visibleInSelf.isNull, !visibleInSelf.isEmpty,
           sheetInSelf.width > 1, sheetInSelf.height > 1 {
            let sx = sheetBounds.width / sheetInSelf.width
            let sy = sheetBounds.height / sheetInSelf.height
            let visibleInSheet = CGRect(
                x: (visibleInSelf.minX - sheetInSelf.minX) * sx,
                y: (visibleInSelf.minY - sheetInSelf.minY) * sy,
                width: visibleInSelf.width * sx,
                height: visibleInSelf.height * sy)
            let pad = max(24.0, 40.0 / effectiveZoom)
            let padded = visibleInSheet.insetBy(dx: -pad, dy: -pad).intersection(sheetBounds)
            if !padded.isNull, padded.width >= 8, padded.height >= 8 {
                cropRect = padded
            }
        }
        let targetScale = screenScale * effectiveZoom

        let work = DispatchWorkItem { [weak self] in
            guard let self, self.scrubPreviewRenderToken == token else { return }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let image = PassivePageRenderer.renderCrop(
                    strokes: strokes,
                    template: template,
                    pageSize: sheetBounds.size,
                    cropRectInPage: cropRect,
                    scale: targetScale)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.scrubPreviewRenderToken == token else { return }
                    guard self.scrubOriginal != nil || self.squeezeScrubOriginal != nil else { return }
                    self.scrubPreviewOverlayView.frame = cropRect
                    self.scrubPreviewOverlayView.image = image
                    self.scrubPreviewOverlayView.isHidden = false
                    self.activePaperSheet.bringSubviewToFront(self.scrubPreviewOverlayView)
                    if !self.activePageBridgeView.isHidden {
                        self.activePaperSheet.bringSubviewToFront(self.activePageBridgeView)
                    }
                    if self.isZoomViewActive {
                        self.syncZoomAreaProjection(forceCommitted: true,
                                                    allowsHighResolutionRefresh: false)
                        self.refreshZoomBluePreviewAfterDocumentMutation()
                    }
                }
            }
        }
        scrubPreviewDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035, execute: work)
    }

    func armScrubPreviewSwapHandoff() {
        scrubPreviewDebounceWork?.cancel()
        scrubPreviewDebounceWork = nil
        scrubPreviewRenderToken &+= 1
        scrubPreviewFallbackWork?.cancel()
        guard !scrubPreviewOverlayView.isHidden else {
            scrubPreviewAwaitingSwap = false
            return
        }
        scrubPreviewAwaitingSwap = true
        scrubPreviewTargetToken = pencilKitProjection.tileRevisionToken &+ 1
        let fallback = DispatchWorkItem { [weak self] in
            self?.dismissScrubPreviewOverlay()
        }
        scrubPreviewFallbackWork = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.40, execute: fallback)
    }

    func dismissScrubPreviewOverlay() {
        scrubPreviewDebounceWork?.cancel()
        scrubPreviewDebounceWork = nil
        scrubPreviewFallbackWork?.cancel()
        scrubPreviewFallbackWork = nil
        scrubPreviewRenderToken &+= 1
        scrubPreviewAwaitingSwap = false
        scrubPreviewOverlayView.isHidden = true
        scrubPreviewOverlayView.image = nil
    }

    func changedRegion(before: [InkStroke], after: [InkStroke]) -> CGRect {
        let localFrame = CGRect(origin: .zero, size: pageFrame.size)
        var beforeByID: [UUID: [InkStroke]] = [:]
        var afterByID: [UUID: [InkStroke]] = [:]
        beforeByID.reserveCapacity(before.count)
        afterByID.reserveCapacity(after.count)
        for stroke in before { beforeByID[stroke.id, default: []].append(stroke) }
        for stroke in after { afterByID[stroke.id, default: []].append(stroke) }
        guard beforeByID.values.allSatisfy({ $0.count == 1 }),
              afterByID.values.allSatisfy({ $0.count == 1 }) else { return .null }
        let beforeOrder = before.map(\.id).filter { afterByID[$0] != nil }
        let afterOrder = after.map(\.id).filter { beforeByID[$0] != nil }
        // Reordering unchanged strokes can alter translucent compositing even
        // when their individual values are identical; do a full rebuild then.
        guard beforeOrder == afterOrder else { return .null }
        var identifiers = Set(beforeByID.keys)
        identifiers.formUnion(afterByID.keys)

        var region = CGRect.null
        var foundChange = false
        func include(_ stroke: InkStroke) -> Bool {
            let dirty = dirtyRect(for: stroke, frame: localFrame)
            guard !dirty.isNull, !dirty.isEmpty else { return false }
            region = region.isNull ? dirty : region.union(dirty)
            return true
        }
        for id in identifiers {
            let old = beforeByID[id] ?? []
            let new = afterByID[id] ?? []
            for index in 0..<max(old.count, new.count) {
                let previous: InkStroke? = index < old.count ? old[index] : nil
                let current: InkStroke? = index < new.count ? new[index] : nil
                if let previous, let current, previous == current { continue }
                foundChange = true
                if let previous, !include(previous) { return .null }
                if let current, !include(current) { return .null }
            }
        }
        // A no-op history entry has no dirty region; keep the safe full fallback.
        return foundChange ? region : .null
    }

    /// V111: Stable per-page projection cache key for the currently active page (returns `nil`
    /// while an active eraser preview temporarily alters `displayedPencilKitStrokes()`).
    func activePageProjectionCacheKey() -> PencilKitProjectionView.PageCacheKey? {
        guard pages.indices.contains(activePageIndex),
              pageRevisions.indices.contains(activePageIndex) else { return nil }
        if activePencil != nil && tool == .eraser && !eraserWorkingStrokes.isEmpty {
            return nil
        }
        let activePage = pages[activePageIndex]
        return PencilKitProjectionView.PageCacheKey(
            pageID: activePage.id,
            revision: pageRevisions[activePageIndex],
            aspect: activePage.template.aspectRatio)
    }

    /// Computes local dirty rectangles in PencilKit reference coordinates for
    /// any structural mutation (add, remove, modify, or z-order swap via LIS)
    /// so unaffected high-resolution tiles stay sharp without full-page rebuild.
    func referenceDirtyRects(from before: [InkStroke], to after: [InkStroke]) -> [CGRect] {
        let refFrame = CGRect(origin: .zero, size: pencilKitProjection.instanceReferenceSize)
        var beforeByID: [UUID: InkStroke] = [:]
        var afterByID: [UUID: InkStroke] = [:]
        beforeByID.reserveCapacity(before.count)
        afterByID.reserveCapacity(after.count)
        for stroke in before { beforeByID[stroke.id] = stroke }
        for stroke in after { afterByID[stroke.id] = stroke }
        guard beforeByID.count == before.count, afterByID.count == after.count else { return [] }

        var dirtyIDs: Set<UUID> = []
        for (id, old) in beforeByID {
            if let new = afterByID[id] {
                if old != new { dirtyIDs.insert(id) }
            } else {
                dirtyIDs.insert(id)
            }
        }
        for id in afterByID.keys where beforeByID[id] == nil {
            dirtyIDs.insert(id)
        }

        // Detect minimal moved strokes for Bring-to-Front / Send-to-Back using
        // Longest Increasing Subsequence over the surviving IDs' indices.
        let commonBefore = before.map(\.id).filter { afterByID[$0] != nil }
        let commonAfter = after.map(\.id).filter { beforeByID[$0] != nil }
        if commonBefore != commonAfter && !commonAfter.isEmpty {
            var beforePos: [UUID: Int] = [:]
            beforePos.reserveCapacity(commonBefore.count)
            for (idx, id) in commonBefore.enumerated() { beforePos[id] = idx }
            let seq = commonAfter.compactMap { beforePos[$0] }
            var tails: [Int] = []
            var tailIndices: [Int] = []
            var prev = Array(repeating: -1, count: seq.count)
            for (i, val) in seq.enumerated() {
                var lo = 0, hi = tails.count
                while lo < hi {
                    let mid = (lo + hi) >> 1
                    if tails[mid] < val { lo = mid + 1 } else { hi = mid }
                }
                if lo == tails.count {
                    tails.append(val)
                    tailIndices.append(i)
                } else {
                    tails[lo] = val
                    tailIndices[lo] = i
                }
                if lo > 0 { prev[i] = tailIndices[lo - 1] }
            }
            var keptInOrder: Set<Int> = []
            var cursor = tailIndices.last ?? -1
            while cursor >= 0 {
                keptInOrder.insert(cursor)
                cursor = prev[cursor]
            }
            for (i, id) in commonAfter.enumerated() where !keptInOrder.contains(i) {
                dirtyIDs.insert(id)
            }
        }

        var rects: [CGRect] = []
        rects.reserveCapacity(dirtyIDs.count * 2)
        for id in dirtyIDs {
            if let old = beforeByID[id] {
                let r = dirtyRect(for: old, frame: refFrame).insetBy(dx: -6, dy: -6).intersection(refFrame)
                if !r.isNull, !r.isEmpty { rects.append(r) }
            }
            if let new = afterByID[id] {
                let r = dirtyRect(for: new, frame: refFrame).insetBy(dx: -6, dy: -6).intersection(refFrame)
                if !r.isNull, !r.isEmpty { rects.append(r) }
            }
        }
        return rects
    }

    func isPureSuffixAppend(from before: [InkStroke], to after: [InkStroke]) -> Bool {
        guard after.count > before.count else { return false }
        for i in 0..<before.count {
            if before[i].id != after[i].id || before[i] != after[i] {
                return false
            }
        }
        return true
    }

    func syncPencilKitDiff(from before: [InkStroke], to after: [InkStroke],
                                   knownPureAppend: Bool = false) -> Bool {
        guard pencilKitProjection.superview != nil else { return false }
        // V111: O(K) incremental batch-append fast path for Duplicate, Paste, Object Insert, and Redo!
        // Appends only the K newly added strokes via `PKDrawing.appending(...)` without rebuilding N existing strokes.
        if (knownPureAppend && after.count > before.count) || isPureSuffixAppend(from: before, to: after) {
            let appended = Array(after[before.count...])
            let refFrame = CGRect(origin: .zero, size: pencilKitProjection.instanceReferenceSize)
            var appendRects: [CGRect] = []
            appendRects.reserveCapacity(appended.count)
            for stroke in appended {
                let r = dirtyRect(for: stroke, frame: refFrame).insetBy(dx: -6, dy: -6).intersection(refFrame)
                if !r.isNull, !r.isEmpty { appendRects.append(r) }
                if let pid = stroke.noteParent, let parent = indexedStroke(withID: pid) {
                    let pr = dirtyRect(for: parent, frame: refFrame).insetBy(dx: -6, dy: -6).intersection(refFrame)
                    if !pr.isNull, !pr.isEmpty { appendRects.append(pr) }
                }
            }
            if pencilKitProjection.appendCommittedBatch(
                appended,
                previousSourceCount: before.count,
                revision: pencilKitModelRevision,
                dirtyRects: appendRects.isEmpty ? nil : appendRects,
                allowsHighResolutionRefresh: canBakeInkTilesWhileIdle,
                pageCacheKey: activePageProjectionCacheKey()) {
                inkLayerCount = after.count
                pencilKitProjectionRevision = pencilKitModelRevision
                syncActiveLiveOverlayLayers()
                return true
            }
        }
        let dirtyRects = referenceDirtyRects(from: before, to: after)
        guard !dirtyRects.isEmpty else { return false }
        if let live = legacyLiveStroke,
           !after.contains(where: { $0.id == live.id && $0 == live }) {
            clearLegacyLiveInk(includeHandoff: false)
        }
        if !pendingHandoffStrokes.isEmpty {
            let validIDs = Set(after.map(\.id))
            pendingHandoffStrokes.removeAll { !validIDs.contains($0.stroke.id) }
        }
        inkLayerCount = after.count
        pencilKitProjection.setCommitted(
            displayedPencilKitStrokes(),
            revision: pencilKitModelRevision,
            force: true,
            dirtyRects: dirtyRects,
            preserveUnaffectedTiles: true,
            allowsHighResolutionRefresh: canBakeInkTilesWhileIdle,
            pageCacheKey: activePageProjectionCacheKey())
        pencilKitProjectionRevision = pencilKitModelRevision
        syncActiveLiveOverlayLayers()
        return true
    }

    /// Repairs only cached viewport tiles touched by a mutation. Uncached page
    /// areas stay absent and are rasterized from the current model only if they
    /// later enter the viewport-plus-margin rectangle.
    func rebakeInkRegion(_ region: CGRect, previousStrokeCount: Int) -> Bool {
        if pencilKitProjection.superview != nil {
            guard !region.isNull, !region.isEmpty,
                  pageFrame.width > 0, pageFrame.height > 0 else { return false }
            let refSize = PencilKitProjectionView.referenceSize
            let refBounds = CGRect(origin: .zero, size: refSize)
            let scaleX = refSize.width / pageFrame.width
            let scaleY = refSize.height / pageFrame.height
            let refRegion = CGRect(
                x: region.minX * scaleX,
                y: region.minY * scaleY,
                width: region.width * scaleX,
                height: region.height * scaleY
            ).insetBy(dx: -8, dy: -8).intersection(refBounds)
            guard !refRegion.isNull, !refRegion.isEmpty else { return false }
            inkLayerCount = page.strokes.count
            pencilKitProjection.setCommitted(
                displayedPencilKitStrokes(),
                revision: pencilKitModelRevision,
                force: true,
                dirtyRects: [refRegion],
                preserveUnaffectedTiles: true,
                allowsHighResolutionRefresh: canBakeInkTilesWhileIdle)
            pencilKitProjectionRevision = pencilKitModelRevision
            syncActiveLiveOverlayLayers()
            return true
        }
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        var repaired = false
        var diagnosticCandidateCount = 0
        var diagnosticTileCount = 0
        var diagnosticRenderedStrokeCount = 0
        defer {
            if diagnosticStart > 0 {
                let elapsed = (CACurrentMediaTime() - diagnosticStart) * 1000
                performanceDiagnostics.record(.regionalRepair, milliseconds: elapsed)
                performanceDiagnostics.recordRegionalRepair(width: region.width,
                    height: region.height, candidates: diagnosticCandidateCount,
                    tiles: diagnosticTileCount, renderedStrokes: diagnosticRenderedStrokeCount,
                    succeeded: repaired, milliseconds: elapsed)
                performanceDiagnostics.increment(repaired ? .regionalRepairSuccesses : .regionalRepairFailures)
            }
        }
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0,
              inkLayerCount == previousStrokeCount,
              inkTiles.values.allSatisfy({ $0.strokeCount == previousStrokeCount }),
              !region.isNull, !region.isEmpty else { return false }

        let referenceScale = CGSize(width: spatialReferenceWidth / frame.width,
                                    height: inkReferenceFrame.height / frame.height)
        let pageRegion = CGRect(x: region.minX * referenceScale.width,
                                y: region.minY * referenceScale.height,
                                width: region.width * referenceScale.width,
                                height: region.height * referenceScale.height)
            .insetBy(dx: -inkTileCandidateMargin, dy: -inkTileCandidateMargin)
        let clippedPageRegion = pageRegion.intersection(inkReferenceFrame)
        guard !clippedPageRegion.isNull, !clippedPageRegion.isEmpty else {
            inkLayerCount = page.strokes.count
            for key in Array(inkTiles.keys) {
                guard var tile = inkTiles[key] else { continue }
                tile.strokeCount = page.strokes.count
                storeInkTile(tile, for: key)
            }
            repaired = true
            return true
        }

        let queryRegion = clippedPageRegion.insetBy(dx: -inkTileCandidateMargin,
                                                    dy: -inkTileCandidateMargin)
        let localCandidates = cachedInkStrokes(
            intersecting: normalizedInkRect(queryRegion),
            prefixCount: page.strokes.count)
        diagnosticCandidateCount = localCandidates.count
        let referenceFrame = inkReferenceFrame
        for key in Array(inkTiles.keys) where inkTileRect(for: key).intersects(clippedPageRegion) {
            diagnosticTileCount += 1
            guard var tile = inkTiles[key], tile.strokeCount == previousStrokeCount else {
                return false
            }
            let tileContent = inkTileContentRect(for: key)
            let clippedRegion = clippedPageRegion.intersection(tileContent)
            guard !clippedRegion.isNull, !clippedRegion.isEmpty else { continue }
            for layerIndex in 0...3 {
                let intersecting = orderedLayerStrokes(
                    localCandidates.filter { inkLayer(for: $0) == layerIndex },
                    layer: layerIndex).filter {
                        dirtyRect(for: $0, frame: referenceFrame).intersects(clippedRegion)
                    }
                diagnosticRenderedStrokeCount += intersecting.count
                let layer: CGLayer
                if let existing = tile.layers[layerIndex] {
                    layer = existing
                } else if !intersecting.isEmpty,
                          let created = makeInkLayer(size: tileContent.size, scale: tile.scale) {
                    layer = created
                } else if !intersecting.isEmpty {
                    return false
                } else {
                    continue
                }
                guard let bitmap = layer.context else { return false }
                bitmap.saveGState()
                bitmap.translateBy(x: -tileContent.minX, y: -tileContent.minY)
                bitmap.clip(to: clippedRegion)
                bitmap.clear(clippedRegion)
                prepareInkContext(bitmap)
                for stroke in intersecting {
                    renderInk(stroke, in: bitmap, frame: referenceFrame, preview: false,
                              cachedBase: true, stage: .regionalRepair)
                }
                bitmap.restoreGState()
                tile.layers[layerIndex] = layer
            }
            tile.strokeCount = page.strokes.count
            tile.estimatedBytes = inkTileEstimatedBytes(tileContent, scale: tile.scale,
                                                        layers: tile.layers)
            storeInkTile(tile, for: key)
        }

        inkLayerCount = page.strokes.count
        // Tiles outside the changed region are still correct; only their model
        // prefix changed, not their already-composited pixels.
        for key in Array(inkTiles.keys) {
            guard var tile = inkTiles[key], tile.strokeCount != page.strokes.count else { continue }
            tile.strokeCount = page.strokes.count
            storeInkTile(tile, for: key)
        }
        invalidateInk(region.offsetBy(dx: frame.minX, dy: frame.minY))
        repaired = true
        return true
    }

    func cancelActiveScrollAnimationsForDocumentMutation() {
        if ownedNavigationActive {
            let safeZoom = min(effectiveMaximumZoom, max(effectiveMinimumZoom, fingerScrollView.zoomScale))
            let safeOffset = ownedLimits(safeZoom, fingerScrollView.contentOffset)
            applyOwnedFrame(offset: safeOffset, zoom: safeZoom)
            stopOwnedMotion()
            finishMetalCompositingNavigation()
        } else if ownedMotionLink != nil {
            stopOwnedMotion()
        }
        if ownedGlideLink != nil {
            stopOwnedGlide()
            metalCompositingNavigation = false
            if metalCanvasView.transform != .identity { setMetalCanvasTransform(.identity) }
            if !fingerScrollView.clipsToBounds { fingerScrollView.clipsToBounds = true }
            layoutMetalCanvasHost()
        }
        cancelPaperMotionForGesture()
        stopMetalPresentationTracking()
        metalCompositingNavigation = false
    }

    func recomputePanForActivePage() {
        guard basePageWidth > 0, canvasRect.width > 0, pages.indices.contains(activePageIndex) else { return }
        let layout = documentLayout
        let docSize = layout.contentSize
        let z = min(max(effectiveMinimumZoom, zoom), effectiveMaximumZoom)
        let localRect = layout.localRect(forPage: activePageIndex)
        let targetCenterY = localRect.midY * z
        let rawOffsetY = targetCenterY - canvasRect.height * 0.5
        let desiredX = docSize.width * z * 0.5 - (canvasRect.width * 0.5 + pan.x)
        let insets = restingFingerScrollViewInsets(for: z, verticalOffset: rawOffsetY)
        let clamped = clampedFingerOffset(CGPoint(x: desiredX, y: rawOffsetY), for: insets, zoomScale: z)
        pan = CGPoint(
            x: docSize.width * z * 0.5 - (canvasRect.width * 0.5 + clamped.x),
            y: docSize.height * z * 0.5 - (canvasRect.height * 0.5 + clamped.y))
        gesturePan = pan
    }

    func captureCanvasTransitionSnapshot() -> UIView? {
        guard canvasRect.width > 1, canvasRect.height > 1, window != nil else { return nil }
        guard let snap = resizableSnapshotView(from: canvasRect, afterScreenUpdates: false, withCapInsets: .zero) else {
            return nil
        }
        snap.frame = canvasRect
        snap.isUserInteractionEnabled = false
        insertSubview(snap, belowSubview: barContainer)
        if isSidebarOpen && !sidebarPresentedAsSheet && !sidebarPresentedAsWindow && pagesSidebar.superview === self {
            insertSubview(snap, belowSubview: pagesSidebar)
        }
        return snap
    }

    func animatePageCountTransition(snapshot: UIView?, removing: Bool) {
        guard let snapshot else { return }
        let dy: CGFloat = removing ? -22 : 22
        let incomingViews: [UIView] = isMetalEngineActive
            ? [fingerScrollView, metalCanvasView]
            : [fingerScrollView]
        for v in incomingViews {
            v.alpha = 0
            v.transform = CGAffineTransform(translationX: 0, y: -dy * 0.65)
        }
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.90, initialSpringVelocity: 0.14,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            snapshot.alpha = 0
            snapshot.transform = CGAffineTransform(scaleX: 0.95, y: 0.95).translatedBy(x: 0, y: dy)
            for v in incomingViews {
                v.alpha = 1
                v.transform = .identity
            }
        } completion: { _ in
            snapshot.removeFromSuperview()
        }
    }

    func performUndo(steps: Int) {
        guard activePencil == nil, steps > 0, !undoStack.isEmpty else { return }
        dismissBar3Windows()
        clearSelection()
        cancelActiveScrollAnimationsForDocumentMutation()
        let willMutatePageCount = undoStack.suffix(min(steps, undoStack.count)).contains { $0.isPageCountMutation }
        let pageSnapshot = willMutatePageCount ? captureCanvasTransitionSnapshot() : nil
        let preMutVisibleIdx = mostVisiblePageIndex()
        let preMutVisiblePageID = pages.indices.contains(preMutVisibleIdx) ? pages[preMutVisibleIdx].id : nil
        let preMutAnchorLocalY = (willMutatePageCount && basePageWidth > 0 && canvasRect.width > 0 && pages.indices.contains(preMutVisibleIdx))
            ? documentLayout.localRect(forPage: preMutVisibleIdx).minY : 0
        let preMutOffset = fingerScrollView.contentOffset
        let preMutZoom = zoom
        let preMutZoomPageID = (isZoomViewActive && pages.indices.contains(zoomPrimaryPageIndex()))
            ? pages[zoomPrimaryPageIndex()].id : nil
        var targetPage = activePageIndex
        let beforeActive = page.strokes
        var affectedPages: Set<Int> = []
        var templateChanged = false
        var pageCountChanged = false
        var pageCountRemoved = false
        var restoredDeletedAtViewport = false
        for _ in 0..<min(steps, undoStack.count) {
            let entry = undoStack.removeLast()
            if !entry.deletedPages.isEmpty {
                // V109 (#12) / V175: Restore deleted page(s) atomically at their original indices.
                let sortedRestores = entry.deletedPages.sorted { $0.index < $1.index }
                for item in sortedRestores {
                    let insertIdx = max(0, min(pages.count, item.index))
                    pages.insert(item.page, at: insertIdx)
                    pageRevisions.insert(item.revision &+ 1, at: insertIdx)
                }
                pageCountChanged = true
                pageCountRemoved = false
                templateChanged = true
                documentTemplateVersion &+= 1
                let restoredMinIdx = sortedRestores[0].index
                let restoredMaxIdx = sortedRestores.last?.index ?? restoredMinIdx
                if let prevVisible = entry.previousActivePageIndex,
                   prevVisible >= restoredMinIdx && prevVisible <= restoredMaxIdx + 1,
                   abs(preMutVisibleIdx - restoredMinIdx) <= 1 {
                    restoredDeletedAtViewport = true
                    targetPage = max(0, min(pages.count - 1, prevVisible))
                } else {
                    targetPage = max(0, min(pages.count - 1, entry.previousActivePageIndex ?? restoredMinIdx))
                }
                redoStack.append(entry)
                if redoStack.count > 30 { redoStack.removeFirst() }
                continue
            }
            if !entry.insertedPages.isEmpty, let insIdx = entry.insertedAtIndex {
                // V175: Undo page insertion(s) atomically while keeping at least 1 page.
                let count = entry.insertedPages.count
                if pages.count - count >= 1, insIdx >= 0, insIdx + count <= pages.count {
                    pages.removeSubrange(insIdx..<(insIdx + count))
                    pageRevisions.removeSubrange(insIdx..<(insIdx + count))
                    pageCountChanged = true
                    pageCountRemoved = true
                    templateChanged = true
                    documentTemplateVersion &+= 1
                    let restoredTarget = entry.previousActivePageIndex ?? max(0, insIdx - 1)
                    targetPage = max(0, min(pages.count - 1, restoredTarget))
                }
                redoStack.append(entry)
                if redoStack.count > 30 { redoStack.removeFirst() }
                continue
            }
            let pIdx = entry.pageID.flatMap { id in pages.firstIndex(where: { $0.id == id }) }
                ?? max(0, min(pages.count - 1, entry.pageIndex))
            pages[pIdx].strokes = entry.before
            if let prevTpl = entry.beforeTemplate, pages[pIdx].template != prevTpl {
                pages[pIdx].template = prevTpl
                documentTemplateVersion &+= 1
                templateChanged = true
            }
            pageRevisions[pIdx] &+= 1
            pageRenderCache.invalidate(pageIndex: pIdx)
            affectedPages.insert(pIdx)
            targetPage = pIdx
            redoStack.append(entry)
            if redoStack.count > 30 { redoStack.removeFirst() }
        }
        if pageCountChanged {
            pageRenderCache.invalidateAll()
            zoomBakedPageCache.removeAll()
            pagesSidebar.invalidateAllThumbnails()
            for (_, slot) in passivePageSlots {
                slot.prepareForReuse()
                slot.isHidden = true
                recycledPassiveSlots.append(slot)
            }
            passivePageSlots.removeAll()
            lastDocumentPageCount = pages.count
            let survivedIdx = preMutVisiblePageID.flatMap { id in pages.firstIndex(where: { $0.id == id }) }
            if let survivedIdx, !restoredDeletedAtViewport {
                activePageIndex = survivedIdx
            } else {
                activePageIndex = max(0, min(pages.count - 1, targetPage))
            }
            let tpl = pages[activePageIndex].template
            InkGeometry.setPage(tpl)
            activePaperTemplateView.template = tpl
            let newActiveSize = displaySize(for: tpl)
            if newActiveSize.width > 1 { pageSize = newActiveSize }
            activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)
            if basePageWidth > 0 && canvasRect.width > 0 {
                let layout = documentLayout
                let docSize = layout.contentSize
                let z = min(max(effectiveMinimumZoom, preMutZoom), effectiveMaximumZoom)
                let desiredOffset: CGPoint
                if let survivedIdx, !restoredDeletedAtViewport {
                    let shiftY = (layout.localRect(forPage: survivedIdx).minY - preMutAnchorLocalY) * z
                    desiredOffset = CGPoint(x: preMutOffset.x, y: preMutOffset.y + shiftY)
                } else {
                    desiredOffset = preMutOffset
                }
                let insets = restingFingerScrollViewInsets(for: z, verticalOffset: desiredOffset.y)
                let clampedOffset = clampedFingerOffset(desiredOffset, for: insets, zoomScale: z)
                zoom = z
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
                metalPageScene.pageTemplate = tpl
                metalPageScene.setCommittedStrokes(page.strokes, aspect: tpl.aspectRatio)
                renderMetalCanvases(syncWithTransaction: true)
            }
            updatePencilKitSurfaceGeometry()
            updateVisiblePassivePages(forceRefresh: true)
            updateHistoryButtons()
            updateHoverCursor()
            if isZoomViewActive {
                if let zId = preMutZoomPageID, pages.contains(where: { $0.id == zId }) {
                    // Keep zoom rect anchored on its surviving page without yanking it.
                } else {
                    moveZoomRectToPage(at: activePageIndex)
                }
                syncZoomOverviewOverlay()
                syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
                refreshZoomBluePreviewAfterDocumentMutation()
            }
            refreshPagesSidebar(scrollToActive: false)
            if survivedIdx == nil || restoredDeletedAtViewport {
                animatePageCountTransition(snapshot: pageSnapshot, removing: pageCountRemoved)
            } else {
                pageSnapshot?.removeFromSuperview()
            }
            return
        }
        pageSnapshot?.removeFromSuperview()
        for idx in affectedPages { zoomBakedPageCache.removeValue(forKey: idx) }
        if targetPage != activePageIndex {
            if templateChanged { syncFingerScrollViewGeometry() }
            switchActivePage(to: targetPage, scrollToVisible: true)
        } else {
            if templateChanged {
                let tpl = pages[activePageIndex].template
                InkGeometry.setPage(tpl)
                activePaperTemplateView.template = tpl
                let newActiveSize = displaySize(for: tpl)
                if newActiveSize.width > 1 { pageSize = newActiveSize }
                activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)
                syncFingerScrollViewGeometry()
            }
            pencilKitModelRevision &+= 1
            rebuildStrokeIndex()
            if pencilKitProjection.superview != nil {
                // V111: Preserve unaffected high-res tiles on Undo (only re-bake touched tiles!)
                // and try O(K) incremental batch-append when Undo restores appended strokes.
                if !templateChanged && syncPencilKitDiff(from: beforeActive, to: page.strokes) {
                    // Already synced incrementally with preserved unaffected tiles.
                } else {
                    let dirtyRects = templateChanged ? [] : referenceDirtyRects(from: beforeActive, to: page.strokes)
                    inkLayerCount = page.strokes.count
                    pencilKitProjection.setCommitted(
                        displayedPencilKitStrokes(),
                        revision: pencilKitModelRevision,
                        force: true,
                        dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                        preserveUnaffectedTiles: !templateChanged && !dirtyRects.isEmpty,
                        allowsHighResolutionRefresh: true,
                        keepExistingTilesUntilBaked: !templateChanged,
                        pageCacheKey: activePageProjectionCacheKey())
                    pencilKitProjectionRevision = pencilKitModelRevision
                }
                if templateChanged {
                    pencilKitProjection.setPageFrame(pageFrame, viewport: canvasRect,
                                                     allowsHighResolutionRefresh: true)
                }
                if isMetalEngineActive {
                    metalPageScene.pageTemplate = page.template
                    metalPageScene.setCommittedStrokes(page.strokes, aspect: page.template.aspectRatio)
                    renderMetalCanvases(syncWithTransaction: true)
                }
            } else {
                let dirty = changedRegion(before: beforeActive, after: page.strokes)
                if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: beforeActive.count) {
                    invalidateInkLayers()
                    rebuildInkLayers()
                }
                if isMetalEngineActive {
                    metalPageScene.pageTemplate = page.template
                    metalPageScene.setCommittedStrokes(page.strokes, aspect: page.template.aspectRatio)
                    renderMetalCanvases(syncWithTransaction: true)
                }
            }
        }
        if affectedPages.contains(where: { $0 != activePageIndex }) {
            updateVisiblePassivePages(forceRefresh: true)
        }
        updateHistoryButtons()
        updateHoverCursor()
        if isZoomViewActive {
            syncZoomOverviewOverlay()
            refreshZoomViewSlice(immediate: true)
            refreshZoomBluePreviewAfterDocumentMutation()
        }
        refreshPagesSidebar()
    }

    @objc func undoAction(_ sender: HistoryButton) {
        guard activePencil == nil, !undoStack.isEmpty else { return }
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        performUndo(steps: 1)
    }

    func performRedo(steps: Int) {
        guard activePencil == nil, steps > 0, !redoStack.isEmpty else { return }
        dismissBar3Windows()
        clearSelection()
        cancelActiveScrollAnimationsForDocumentMutation()
        let willMutatePageCount = redoStack.suffix(min(steps, redoStack.count)).contains { $0.isPageCountMutation }
        let pageSnapshot = willMutatePageCount ? captureCanvasTransitionSnapshot() : nil
        let preMutVisibleIdx = mostVisiblePageIndex()
        let preMutVisiblePageID = pages.indices.contains(preMutVisibleIdx) ? pages[preMutVisibleIdx].id : nil
        let preMutAnchorLocalY = (willMutatePageCount && basePageWidth > 0 && canvasRect.width > 0 && pages.indices.contains(preMutVisibleIdx))
            ? documentLayout.localRect(forPage: preMutVisibleIdx).minY : 0
        let preMutOffset = fingerScrollView.contentOffset
        let preMutZoom = zoom
        let preMutZoomPageID = (isZoomViewActive && pages.indices.contains(zoomPrimaryPageIndex()))
            ? pages[zoomPrimaryPageIndex()].id : nil
        var targetPage = activePageIndex
        let beforeActive = page.strokes
        var affectedPages: Set<Int> = []
        var templateChanged = false
        var pageCountChanged = false
        var pageCountRemoved = false
        for _ in 0..<min(steps, redoStack.count) {
            let entry = redoStack.removeLast()
            if !entry.deletedPages.isEmpty {
                let descending = entry.deletedPages.sorted { $0.index > $1.index }
                for item in descending {
                    if pages.count > 1, pages.indices.contains(item.index) {
                        pages.remove(at: item.index)
                        pageRevisions.remove(at: item.index)
                    }
                }
                pageCountChanged = true
                pageCountRemoved = true
                templateChanged = true
                documentTemplateVersion &+= 1
                let minDel = descending.last?.index ?? 0
                targetPage = min(pages.count - 1, max(0, minDel - 1))
                undoStack.append(entry)
                if undoStack.count > 30 { undoStack.removeFirst() }
                continue
            }
            if !entry.insertedPages.isEmpty, let insIdx = entry.insertedAtIndex {
                let clampedIdx = max(0, min(pages.count, insIdx))
                pages.insert(contentsOf: entry.insertedPages, at: clampedIdx)
                pageRevisions.insert(contentsOf: Array(repeating: 0, count: entry.insertedPages.count), at: clampedIdx)
                pageCountChanged = true
                pageCountRemoved = false
                templateChanged = true
                documentTemplateVersion &+= 1
                targetPage = max(0, min(pages.count - 1, clampedIdx))
                undoStack.append(entry)
                if undoStack.count > 30 { undoStack.removeFirst() }
                continue
            }
            let pIdx = entry.pageID.flatMap { id in pages.firstIndex(where: { $0.id == id }) }
                ?? max(0, min(pages.count - 1, entry.pageIndex))
            pages[pIdx].strokes = entry.after
            if let nextTpl = entry.afterTemplate, pages[pIdx].template != nextTpl {
                pages[pIdx].template = nextTpl
                documentTemplateVersion &+= 1
                templateChanged = true
            }
            pageRevisions[pIdx] &+= 1
            pageRenderCache.invalidate(pageIndex: pIdx)
            affectedPages.insert(pIdx)
            targetPage = pIdx
            undoStack.append(entry)
            if undoStack.count > 30 { undoStack.removeFirst() }
        }
        if pageCountChanged {
            pageRenderCache.invalidateAll()
            zoomBakedPageCache.removeAll()
            pagesSidebar.invalidateAllThumbnails()
            for (_, slot) in passivePageSlots {
                slot.prepareForReuse()
                slot.isHidden = true
                recycledPassiveSlots.append(slot)
            }
            passivePageSlots.removeAll()
            lastDocumentPageCount = pages.count
            let survivedIdx = preMutVisiblePageID.flatMap { id in pages.firstIndex(where: { $0.id == id }) }
            if let survivedIdx {
                activePageIndex = survivedIdx
            } else {
                activePageIndex = max(0, min(pages.count - 1, targetPage))
            }
            let tpl = pages[activePageIndex].template
            InkGeometry.setPage(tpl)
            activePaperTemplateView.template = tpl
            let newActiveSize = displaySize(for: tpl)
            if newActiveSize.width > 1 { pageSize = newActiveSize }
            activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)
            if basePageWidth > 0 && canvasRect.width > 0 {
                let layout = documentLayout
                let docSize = layout.contentSize
                let z = min(max(effectiveMinimumZoom, preMutZoom), effectiveMaximumZoom)
                let desiredOffset: CGPoint
                if let survivedIdx {
                    let shiftY = (layout.localRect(forPage: survivedIdx).minY - preMutAnchorLocalY) * z
                    desiredOffset = CGPoint(x: preMutOffset.x, y: preMutOffset.y + shiftY)
                } else {
                    desiredOffset = preMutOffset
                }
                let insets = restingFingerScrollViewInsets(for: z, verticalOffset: desiredOffset.y)
                let clampedOffset = clampedFingerOffset(desiredOffset, for: insets, zoomScale: z)
                zoom = z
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
                metalPageScene.pageTemplate = tpl
                metalPageScene.setCommittedStrokes(page.strokes, aspect: tpl.aspectRatio)
                renderMetalCanvases(syncWithTransaction: true)
            }
            updatePencilKitSurfaceGeometry()
            updateVisiblePassivePages(forceRefresh: true)
            updateHistoryButtons()
            updateHoverCursor()
            if isZoomViewActive {
                if let zId = preMutZoomPageID, pages.contains(where: { $0.id == zId }) {
                    // Keep zoom rect anchored on its surviving page.
                } else {
                    moveZoomRectToPage(at: activePageIndex)
                }
                syncZoomOverviewOverlay()
                syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
                refreshZoomBluePreviewAfterDocumentMutation()
            }
            refreshPagesSidebar(scrollToActive: false)
            if survivedIdx == nil {
                animatePageCountTransition(snapshot: pageSnapshot, removing: pageCountRemoved)
            } else {
                pageSnapshot?.removeFromSuperview()
            }
            return
        }
        pageSnapshot?.removeFromSuperview()
        for idx in affectedPages { zoomBakedPageCache.removeValue(forKey: idx) }
        if targetPage != activePageIndex {
            if templateChanged { syncFingerScrollViewGeometry() }
            switchActivePage(to: targetPage, scrollToVisible: true)
        } else {
            if templateChanged {
                let tpl = pages[activePageIndex].template
                InkGeometry.setPage(tpl)
                activePaperTemplateView.template = tpl
                let newActiveSize = displaySize(for: tpl)
                if newActiveSize.width > 1 { pageSize = newActiveSize }
                activePaperTemplateView.frame = CGRect(origin: .zero, size: pageSize)
                syncFingerScrollViewGeometry()
            }
            pencilKitModelRevision &+= 1
            rebuildStrokeIndex()
            if pencilKitProjection.superview != nil {
                // V111: Use O(K) incremental batch-append on Redo of drawn/duplicated strokes
                // and preserve unaffected high-res tiles on structural Redo!
                if !templateChanged && syncPencilKitDiff(from: beforeActive, to: page.strokes) {
                    // Already synced incrementally with preserved unaffected tiles.
                } else {
                    let dirtyRects = templateChanged ? [] : referenceDirtyRects(from: beforeActive, to: page.strokes)
                    inkLayerCount = page.strokes.count
                    pencilKitProjection.setCommitted(
                        displayedPencilKitStrokes(),
                        revision: pencilKitModelRevision,
                        force: true,
                        dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                        preserveUnaffectedTiles: !templateChanged && !dirtyRects.isEmpty,
                        allowsHighResolutionRefresh: true,
                        keepExistingTilesUntilBaked: !templateChanged,
                        pageCacheKey: activePageProjectionCacheKey())
                    pencilKitProjectionRevision = pencilKitModelRevision
                }
                if templateChanged {
                    pencilKitProjection.setPageFrame(pageFrame, viewport: canvasRect,
                                                     allowsHighResolutionRefresh: true)
                }
                if isMetalEngineActive {
                    metalPageScene.pageTemplate = page.template
                    metalPageScene.setCommittedStrokes(page.strokes, aspect: page.template.aspectRatio)
                    renderMetalCanvases(syncWithTransaction: true)
                }
            } else {
                let dirty = changedRegion(before: beforeActive, after: page.strokes)
                if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: beforeActive.count) {
                    invalidateInkLayers()
                    rebuildInkLayers()
                }
                if isMetalEngineActive {
                    metalPageScene.pageTemplate = page.template
                    metalPageScene.setCommittedStrokes(page.strokes, aspect: page.template.aspectRatio)
                    renderMetalCanvases(syncWithTransaction: true)
                }
            }
        }
        if affectedPages.contains(where: { $0 != activePageIndex }) {
            updateVisiblePassivePages(forceRefresh: true)
        }
        updateHistoryButtons()
        updateHoverCursor()
        if isZoomViewActive {
            syncZoomOverviewOverlay()
            refreshZoomViewSlice(immediate: true)
            refreshZoomBluePreviewAfterDocumentMutation()
        }
        refreshPagesSidebar()
    }

    @objc func redoAction(_ sender: HistoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        performRedo(steps: 1)
    }

    func togglePencilTool() {
        // The system-wide "Off" choice must remain off. The two supported
        // switch actions have identical behavior with one drawing tool. No
        // color palette exists yet, so tool toggling is a safe fallback there.
        // V99 (#7): Block Pencil double-tap while any large modal window is open.
        guard !isReadOnlyMode, !hasActiveModalWindow else { return }
        guard UIPencilInteraction.preferredTapAction != .ignore else { return }
        let currentlySelected = queuedTool?.tool ?? tool
        select(currentlySelected == .eraser ? lastNonEraserTool : .eraser,
               pencilGesture: true)
    }

}

// MARK: - NotebookView+TextAndForms.swift

// MARK: - V89: Text Tool Lifecycle, Two-Mode Lasso, Inline Style Runs & Keyboard Auto-Pan

extension NotebookView: UITextViewDelegate {
    func configureTextEditorOverlay() {
        textEditorContainer.isHidden = true
        textEditorContainer.backgroundColor = .clear
        textEditorContainer.layer.cornerCurve = .continuous
        textEditorContainer.clipsToBounds = false

        textEditorView.backgroundColor = .clear
        textEditorView.isScrollEnabled = false
        textEditorView.delegate = self
        textEditorView.textContainer.lineFragmentPadding = 0
        textEditorView.textContainerInset = .zero
        textEditorView.autocorrectionType = .default
        textEditorView.spellCheckingType = .default
        textEditorView.tintColor = AppTheme.selected
        textEditorContainer.addSubview(textEditorView)

        // V89: Clean solid border only in "Text bearbeiten" (drawn by SelectionOverlay).
        // Keep legacy handles hidden so there are no extra floating pills in Text Edit mode.
        textEditorMovePill.isHidden = true
        textEditorWidthHandle.isHidden = true

        insertSubview(textEditorContainer, belowSubview: selectionOverlay)

        // V89: Keyboard observers for PAN-ONLY auto-scroll (never zooming).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardDidHideNotification,
            object: nil)
    }

    func isPointInsideTextEditor(_ screenPoint: CGPoint) -> Bool {
        guard editingTextStrokeID != nil, !textEditorContainer.isHidden else { return false }
        let local = textEditorContainer.convert(screenPoint, from: self)
        return textEditorContainer.bounds.insetBy(dx: -8, dy: -8).contains(local)
    }

    func refreshTextDock(vertical: Bool? = nil) {
        let isVert = vertical ?? (floatingDock == .left || floatingDock == .right)
        textDock.update(formatting: activeTextFormatting,
                        isPinned: isTextToolPinned,
                        activeControl: activeTextPopoverControl,
                        vertical: isVert)
        if editingTextStrokeID != nil {
            selectionBar.updateTextActionVisuals(formatting: activeTextFormatting,
                                                 activeAction: activeSelectionTextAction)
            selectionBar.setColors([activeTextFormatting.colorHex])
        }
    }

    func hitTextStroke(at point: CGPoint, among candidates: [InkStroke]) -> UUID? {
        // Standalone Text Boxes sit on the very highest layer above Sticky Notes.
        // V105 (#19): Ignore locked Text Boxes in normal hit-testing (they use dedicated locked-tap selection).
        for stroke in candidates.reversed() where stroke.isText && !stroke.isLocked && stroke.noteParent == nil {
            let corners = TextBoxGeometry.corners(of: stroke)
            if SelectionGeometry.contains(point, polygon: corners) {
                return stroke.id
            }
        }
        // V91 (#39): Text Boxes attached inside unfolded Sticky Notes.
        for stroke in candidates.reversed() where stroke.isText && !stroke.isLocked && stroke.noteParent != nil {
            if let pid = stroke.noteParent, indexedStroke(withID: pid)?.noteCollapsed == true {
                continue
            }
            let corners = TextBoxGeometry.corners(of: stroke)
            if SelectionGeometry.contains(point, polygon: corners) {
                return stroke.id
            }
        }
        return nil
    }

    /// V91 (#33): When the Selection Bar sits BELOW the active text box, grow/shrink
    /// the box UPWARD (anchorBottom = true) so the Selection Bar stays completely still;
    /// when the bar sits ABOVE, grow/shrink DOWNWARD (anchorBottom = false).
    var shouldAnchorTextBoxBottom: Bool {
        guard !selectionBar.isHidden, selectionBar.alpha > 0.01,
              let box = SelectionGeometry.bounds(of: selectedStrokes) else { return false }
        let boxScreen = selectionOverlay.screen(box)
        return selectionBar.center.y > boxScreen.midY
    }

    /// V89: Mode 2 — "Textfeld bearbeiten": solid border + ONLY left/right width
    /// handles [6, 7] + top rotation handle + Selection Bar with the 6 text options.
    func enterTextBoxEdit(for id: UUID) {
        guard let stroke = indexedStroke(withID: id), stroke.isText else { return }
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false)
        }
        selectedIDs = [id]
        selectionDirectShape = nil
        clippedHandleIndices = []
        selectionResize = true
        textSelectionMode = .textBoxEdit
        selectionPath = TextBoxGeometry.corners(of: stroke)
        updateSelectionOverlay()
    }

    /// Applies a box-wide formatting mutation to ALL currently selected text boxes
    /// (preserving each box's rotation angle and anchoring the edge nearest the
    /// Selection Bar so the bar does not jump while resizing font/family!).
    func applySelectionTextMutation(_ mutate: (inout TextBoxData) -> Void) {
        let targets = selectedStrokes.filter(\.isText)
        guard !targets.isEmpty else { return }
        let anchorBottom = shouldAnchorTextBoxBottom
        let before = page.strokes
        let aspect = InkGeometry.pageAspect
        let refH = TextBoxGeometry.referenceWidth * aspect
        for i in page.strokes.indices where selectedIDs.contains(page.strokes[i].id) && page.strokes[i].isText {
            guard var data = page.strokes[i].textData else { continue }
            let oldInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            mutate(&data)
            let newInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            page.strokes[i].textData = data
            page.strokes[i].appearance.color = data.formatting.colorHex
            // V93: When Rahmenabstand / border thickness changes, expand or contract the
            // box around its text column so the border visibly moves outward/inward!
            if abs(newInset - oldInset) > 0.01 {
                let refBox = TextBoxGeometry.referenceBox(of: page.strokes[i])
                let newWidth = max(TextBoxGeometry.minimumWidthRef,
                                   min(TextBoxGeometry.referenceWidth * 0.94,
                                       refBox.widthRef + 2.0 * (newInset - oldInset)))
                let newHeight = TextBoxGeometry.measureHeightRef(data: data, widthRef: newWidth)
                let centerNorm = CGPoint(x: refBox.centerRef.x / TextBoxGeometry.referenceWidth,
                                         y: refBox.centerRef.y / refH)
                page.strokes[i] = TextBoxGeometry.updatingOrientedBox(
                    centerNormalized: centerNorm, widthRef: newWidth, heightRef: newHeight,
                    angle: refBox.angle, on: page.strokes[i])
            } else {
                page.strokes[i] = TextBoxGeometry.updatingHeight(of: page.strokes[i],
                                                                 anchorBottom: anchorBottom)
            }
        }
        if let firstFmt = selectedStrokes.first?.textData?.formatting {
            activeTextFormatting = firstFmt
            TextToolPreferences.shared.formatting = firstFmt
            selectionBar.updateTextActionVisuals(formatting: firstFmt,
                                                 activeAction: activeSelectionTextAction)
            refreshTextDock()
        }
        if selectedIDs.count == 1, let id = selectedIDs.first,
           let updated = indexedStroke(withID: id), updated.isText {
            selectionPath = TextBoxGeometry.corners(of: updated)
        }
        commitSelectionMutation(before)
        updateSelectionOverlay()
        if penSelectionOnly && penPanel != nil { layoutPenPanel(animated: false) }
    }

    /// V91: Handles the 6 Text Selection Bar actions (FontSize, FontFamily, BoxStyle,
    /// Alignment, LineSpacing, Format) cleanly in BOTH `.textEdit` (live UITextView)
    /// AND `.textBoxEdit`!
    func handleSelectionTextAction(_ action: SelectionAction) {
        let targets = selectedStrokes.filter(\.isText)
        guard !targets.isEmpty,
              let primaryData = targets.first?.textData,
              let button = selectionBar.buttons.first(where: { $0.0 == action })?.1 else { return }
        if activeSelectionTextAction == action && penPanel != nil {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        activeSelectionTextAction = action
        let isLiveEdit = editingTextStrokeID != nil
        let fmt = isLiveEdit ? activeTextFormatting : primaryData.formatting
        selectionBar.updateTextActionVisuals(formatting: fmt, activeAction: action)

        switch action {
        case .textFontSize:
            let vc = TextFontSizePopoverViewController(
                fontSize: fmt.fontSize,
                defaultSize: TextToolPreferences.shared.defaultFormatting.fontSize)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeSize = { [weak self] sz in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontSize = sz }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontSize = sz }
                }
            }
            vc.onResetSize = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.fontSize
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontSize = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontSize = def }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textFontFamily:
            let vc = TextFontFamilyPopoverViewController(
                selectedFamily: fmt.fontFamily,
                defaultFamily: TextToolPreferences.shared.defaultFormatting.fontFamily)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onSelectFont = { [weak self] fam in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontFamily = fam }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontFamily = fam }
                }
            }
            vc.onResetFont = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.fontFamily
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.fontFamily = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.fontFamily = def }
                }
            }
            vc.onFontListChanged = { [weak self] in
                self?.refreshTextDock()
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textBoxStyle:
            let vc = TextBoxStylePopoverViewController(formatting: fmt, penStore: penSettings)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeBoxStyle = { [weak self] style in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.boxStyle = style }
                } else {
                    self.applySelectionTextMutation { $0.formatting.boxStyle = style }
                }
            }
            vc.onResetBoxStyle = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.boxStyle
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.boxStyle = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.boxStyle = def }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textAlignment:
            let vc = TextAlignmentPopoverViewController(alignment: fmt.alignment)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onSelectAlignment = { [weak self] mode in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.alignment = mode }
                } else {
                    self.applySelectionTextMutation { $0.formatting.alignment = mode }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textLineSpacing:
            let vc = TextLineSpacingPopoverViewController(
                lineSpacing: fmt.lineSpacing,
                defaultLineSpacing: TextToolPreferences.shared.defaultFormatting.lineSpacing)
            vc.hideSettingsButton = true
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeLineSpacing = { [weak self] spacing in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.lineSpacing = spacing }
                } else {
                    self.applySelectionTextMutation { $0.formatting.lineSpacing = spacing }
                }
            }
            vc.onResetLineSpacing = { [weak self] in
                guard let self else { return }
                let def = TextToolPreferences.shared.defaultFormatting.lineSpacing
                if self.editingTextStrokeID != nil {
                    self.applyBoxWideTextFormattingChange { $0.lineSpacing = def }
                } else {
                    self.applySelectionTextMutation { $0.formatting.lineSpacing = def }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        case .textFormat:
            let states = isLiveEdit
                ? currentEditorFormatStates()
                : aggregatedSelectionFormatFlags(for: targets)
            let vc = TextFormattingPopoverViewController(
                bold: states.bold, italic: states.italic,
                underline: states.underline, strikethrough: states.strikethrough)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onToggleFlag = { [weak self] flag, enabled in
                guard let self else { return }
                if self.editingTextStrokeID != nil {
                    self.applyFormatFlagToggle(flag, enabled: enabled)
                } else {
                    self.applySelectionTextMutation { data in
                        switch flag {
                        case .bold:
                            data.formatting.isBold = enabled
                            data.clearInlineOverrides(bold: true)
                        case .italic:
                            data.formatting.isItalic = enabled
                            data.clearInlineOverrides(italic: true)
                        case .underline:
                            data.formatting.isUnderline = enabled
                            data.clearInlineOverrides(underline: true)
                        case .strikethrough:
                            data.formatting.isStrikethrough = enabled
                            data.clearInlineOverrides(strikethrough: true)
                        }
                    }
                }
            }
            showPenPanel(vc, from: button, forSelection: true)

        default:
            break
        }
    }

    func aggregatedSelectionFormatFlags(for strokes: [InkStroke])
        -> (bold: Bool?, italic: Bool?, underline: Bool?, strikethrough: Bool?) {
        var bVals: Set<Bool> = [], iVals: Set<Bool> = []
        var uVals: Set<Bool> = [], sVals: Set<Bool> = []
        for s in strokes {
            guard let d = s.textData else { continue }
            let len = (d.text as NSString).length
            let flags = len > 0
                ? d.effectiveFlags(in: NSRange(location: 0, length: len))
                : (d.formatting.isBold, d.formatting.isItalic, d.formatting.isUnderline, d.formatting.isStrikethrough)
            if let v = flags.bold { bVals.insert(v) } else { bVals.insert(true); bVals.insert(false) }
            if let v = flags.italic { iVals.insert(v) } else { iVals.insert(true); iVals.insert(false) }
            if let v = flags.underline { uVals.insert(v) } else { uVals.insert(true); uVals.insert(false) }
            if let v = flags.strikethrough { sVals.insert(v) } else { sVals.insert(true); sVals.insert(false) }
        }
        return (
            bVals.count == 1 ? bVals.first : nil,
            iVals.count == 1 ? iVals.first : nil,
            uVals.count == 1 ? uVals.first : nil,
            sVals.count == 1 ? sVals.first : nil
        )
    }

    /// Applies a box-wide formatting change (FontFamily, FontSize, BoxStyle, Alignment, LineSpacing, Favorite)
    /// to active formatting + currently edited text box (or selected text boxes).
    func applyBoxWideTextFormattingChange(_ mutate: (inout TextFormatting) -> Void,
                                                  clearAllInlineRuns: Bool = false) {
        mutate(&activeTextFormatting)
        mutate(&activeTypingFormatting)
        TextToolPreferences.shared.formatting = activeTextFormatting
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           page.strokes[idx].isText, var data = page.strokes[idx].textData {
            let oldInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            mutate(&data.formatting)
            let newInset = TextBoxGeometry.uniformInsetRef(for: data.formatting)
            if clearAllInlineRuns {
                data.clearInlineOverrides(color: true, bold: true, italic: true,
                                          underline: true, strikethrough: true)
            }
            page.strokes[idx].textData = data
            page.strokes[idx].appearance.color = data.formatting.colorHex
            if !textEditorIsAutoGrowing && abs(newInset - oldInset) > 0.01 {
                let refBox = TextBoxGeometry.referenceBox(of: page.strokes[idx])
                let aspect = InkGeometry.pageAspect
                let refH = TextBoxGeometry.referenceWidth * aspect
                let newWidth = max(TextBoxGeometry.minimumWidthRef,
                                   min(TextBoxGeometry.referenceWidth * 0.94,
                                       refBox.widthRef + 2.0 * (newInset - oldInset)))
                let newHeight = TextBoxGeometry.measureHeightRef(data: data, widthRef: newWidth)
                let centerNorm = CGPoint(x: refBox.centerRef.x / TextBoxGeometry.referenceWidth,
                                         y: refBox.centerRef.y / refH)
                page.strokes[idx] = TextBoxGeometry.updatingOrientedBox(
                    centerNormalized: centerNorm, widthRef: newWidth, heightRef: newHeight,
                    angle: refBox.angle, on: page.strokes[idx])
            }
            syncLiveTextEditorStyle(from: page.strokes[idx], preserveRange: true)
            recomputeEditingTextBoxGeometry()
            layoutActiveTextEditor()
            selectionBar.updateTextActionVisuals(formatting: activeTextFormatting,
                                                 activeAction: activeSelectionTextAction)
        } else if !selectedIDs.isEmpty && selectedStrokes.allSatisfy(\.isText) {
            applySelectionTextMutation { data in
                mutate(&data.formatting)
                if clearAllInlineRuns {
                    data.clearInlineOverrides(color: true, bold: true, italic: true,
                                              underline: true, strikethrough: true)
                }
            }
        }
        refreshTextDock()
    }

    /// V89: Range-aware Format flag toggle (Bold / Italic / Underline / Strikethrough).
    /// - Marked selection in active UITextView -> applies ONLY to selected range!
    /// - Caret only in active UITextView -> updates active typing attributes for new characters!
    /// - No active editor -> applies to default formatting & selected text boxes!
    func applyFormatFlagToggle(_ flag: TextFormattingPopoverViewController.FormatFlag,
                                       enabled: Bool) {
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           page.strokes[idx].isText, var data = page.strokes[idx].textData {
            let sel = textEditorView.selectedRange
            if sel.length > 0 {
                switch flag {
                case .bold:          data.applyInlineOverride(to: sel, bold: enabled)
                case .italic:        data.applyInlineOverride(to: sel, italic: enabled)
                case .underline:     data.applyInlineOverride(to: sel, underline: enabled)
                case .strikethrough: data.applyInlineOverride(to: sel, strikethrough: enabled)
                }
                page.strokes[idx].textData = data
                syncLiveTextEditorStyle(from: page.strokes[idx], preserveRange: true)
                recomputeEditingTextBoxGeometry()
                layoutActiveTextEditor()
            } else {
                // Caret only: apply to future typing at cursor (and box base if text is still empty).
                switch flag {
                case .bold:          activeTypingFormatting.isBold = enabled
                case .italic:        activeTypingFormatting.isItalic = enabled
                case .underline:     activeTypingFormatting.isUnderline = enabled
                case .strikethrough: activeTypingFormatting.isStrikethrough = enabled
                }
                if data.text.isEmpty {
                    data.formatting.isBold = activeTypingFormatting.isBold
                    data.formatting.isItalic = activeTypingFormatting.isItalic
                    data.formatting.isUnderline = activeTypingFormatting.isUnderline
                    data.formatting.isStrikethrough = activeTypingFormatting.isStrikethrough
                    page.strokes[idx].textData = data
                }
                let scale = max(0.25, pageFrame.width / TextBoxGeometry.referenceWidth)
                textEditorView.typingAttributes = TextToolPreferences.attributes(
                    for: activeTypingFormatting, scale: scale)
            }
            activeTextFormatting.isBold = activeTypingFormatting.isBold
            activeTextFormatting.isItalic = activeTypingFormatting.isItalic
            activeTextFormatting.isUnderline = activeTypingFormatting.isUnderline
            activeTextFormatting.isStrikethrough = activeTypingFormatting.isStrikethrough
            TextToolPreferences.shared.formatting = activeTextFormatting
            refreshTextDock()
            return
        }

        // Not in inline editor: update default formatting + any selected text boxes.
        applyBoxWideTextFormattingChange { fmt in
            switch flag {
            case .bold:          fmt.isBold = enabled
            case .italic:        fmt.isItalic = enabled
            case .underline:     fmt.isUnderline = enabled
            case .strikethrough: fmt.isStrikethrough = enabled
            }
        }
        if !selectedIDs.isEmpty && selectedStrokes.allSatisfy(\.isText) {
            applySelectionTextMutation { data in
                switch flag {
                case .bold:          data.clearInlineOverrides(bold: true)
                case .italic:        data.clearInlineOverrides(italic: true)
                case .underline:     data.clearInlineOverrides(underline: true)
                case .strikethrough: data.clearInlineOverrides(strikethrough: true)
                }
            }
        }
    }

    /// V89: Range-aware Color change in Bar 3:
    /// - Marked selection -> recolors ONLY selected range!
    /// - Caret only -> sets typing color for newly typed characters!
    /// - No active editor -> updates default color + selected text boxes!
    func applyTextColorChange(_ hex: String) {
        activeTextFormatting.colorHex = hex
        activeTypingFormatting.colorHex = hex
        TextToolPreferences.shared.formatting = activeTextFormatting
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           page.strokes[idx].isText, var data = page.strokes[idx].textData {
            let sel = textEditorView.selectedRange
            if sel.length > 0 {
                data.applyInlineOverride(to: sel, colorHex: hex)
                page.strokes[idx].textData = data
                syncLiveTextEditorStyle(from: page.strokes[idx], preserveRange: true)
            } else {
                if data.text.isEmpty {
                    data.formatting.colorHex = hex
                    page.strokes[idx].textData = data
                    page.strokes[idx].appearance.color = hex
                }
                let scale = max(0.25, pageFrame.width / TextBoxGeometry.referenceWidth)
                textEditorView.typingAttributes = TextToolPreferences.attributes(
                    for: activeTypingFormatting, scale: scale)
            }
            refreshTextDock()
            selectionBar.setColors(selectedColorsForSelectionBar())
            return
        }
        if !selectedIDs.isEmpty && selectedStrokes.allSatisfy(\.isText) {
            recolorSelection(hex)
        }
        refreshTextDock()
        selectionBar.setColors(selectedColorsForSelectionBar())
    }

    func currentEditorFormatStates()
        -> (bold: Bool?, italic: Bool?, underline: Bool?, strikethrough: Bool?) {
        if let editID = editingTextStrokeID, let idx = indexOfStroke(withID: editID),
           let data = page.strokes[idx].textData {
            let sel = textEditorView.selectedRange
            if sel.length > 0 {
                return data.effectiveFlags(in: sel)
            }
            return (activeTypingFormatting.isBold, activeTypingFormatting.isItalic,
                    activeTypingFormatting.isUnderline, activeTypingFormatting.isStrikethrough)
        }
        return (activeTextFormatting.isBold, activeTextFormatting.isItalic,
                activeTextFormatting.isUnderline, activeTextFormatting.isStrikethrough)
    }

    func openFormsColorPicker(from source: AccessoryButton, fromPencil: Bool) {
        buttonFeedback(source, wasPencil: fromPencil)
        if penPanel != nil {
            let same = (penSource === source)
            closePenPanel(animated: same)
            if same { return }
        }
        if openPopover != nil { closePopover(animated: false) }
        let prefs = FormsToolPreferences.shared
        let pal = PenPaletteViewController(
            family: .main, store: penSettings,
            addingFromDock: false,
            initialColorHex: prefs.colorHex)
        pal.customTitle = "Farbe"
        pal.hideSettingsButton = true
        pal.formsFillEnabled = prefs.fillEnabled
        pal.formsFillOpacityStep = prefs.fillOpacityStep
        pal.onFormsFillChange = { [weak self] enabled, step in
            FormsToolPreferences.shared.fillEnabled = enabled
            FormsToolPreferences.shared.fillOpacityStep = step
            self?.formsDock.refreshShapeIcons()
            self?.syncSqueezeRingState()
        }
        pal.singleResetTitle = "Farbe zurücksetzen"
        pal.isSingleResetEnabled = {
            let p = FormsToolPreferences.shared
            return p.colorHex != FormsToolPreferences.defaultColorHex ||
                p.fillEnabled ||
                p.fillOpacityStep != 0
        }
        pal.onSingleReset = { [weak self, weak pal] in
            FormsToolPreferences.shared.colorHex = FormsToolPreferences.defaultColorHex
            FormsToolPreferences.shared.fillEnabled = false
            FormsToolPreferences.shared.fillOpacityStep = 0
            pal?.formsFillEnabled = false
            pal?.formsFillOpacityStep = 0
            self?.formsDock.display(subTool: FormsToolPreferences.shared.selectedSubTool,
                                    colorHex: FormsToolPreferences.shared.colorHex,
                                    animated: false)
            self?.formsDock.refreshShapeIcons()
            self?.syncSqueezeRingState()
        }
        pal.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        pal.onSelectionColor = { [weak self] hex in
            FormsToolPreferences.shared.colorHex = hex
            self?.formsDock.display(subTool: FormsToolPreferences.shared.selectedSubTool,
                                    colorHex: hex,
                                    animated: false)
            self?.syncSqueezeRingState()
        }
        showPenPanel(pal, from: source)
    }

    func openFormsStrokeSettings(from source: AccessoryButton, fromPencil: Bool) {
        buttonFeedback(source, wasPencil: fromPencil)
        if penPanel != nil {
            let same = (penSource === source)
            closePenPanel(animated: same)
            if same { return }
        }
        if openPopover != nil { closePopover(animated: false) }
        let panel = FormsStrokeSettingsViewController()
        panel.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
        panel.onChange = { [weak self] in
            self?.formsDock.refreshShapeIcons()
            self?.syncSqueezeRingState()
        }
        showPenPanel(panel, from: source)
    }

    // MARK: - V96 (#12): Forms Tool Shape Creation (Tap 1:1 / Drag Live -> Immediate Lasso Resize)

    func buildFormsShapeStroke(subTool: FormsSubTool,
                                       startScreen: CGPoint,
                                       endScreen: CGPoint,
                                       isTap: Bool) -> InkStroke? {
        guard subTool.isShapeTool, pageFrame.width > 1, pageFrame.height > 1 else { return nil }
        let prefs = FormsToolPreferences.shared
        let rounding = prefs.effectiveCornerRounding
        let appearance = InkAppearance(
            color: prefs.colorHex,
            widthMM: prefs.widthMM,
            pattern: prefs.pattern,
            kind: "ballpoint",
            fillOpacity: prefs.effectiveFillOpacity)

        let rectNorm: CGRect
        if isTap {
            let centerNorm = normalized(startScreen)
            // Zoom-scaled 1:1 square matching Sticky Note's responsive screen size feel.
            let screenSide = min(176, max(104, min(canvasRect.width, canvasRect.height) * 0.22))
            let nw = min(0.92, screenSide / pageFrame.width)
            let nh = min(0.92, screenSide / pageFrame.height)
            let minX = max(0.015, min(0.985 - nw, centerNorm.x - nw * 0.5))
            let minY = max(0.015, min(0.985 - nh, centerNorm.y - nh * 0.5))
            rectNorm = CGRect(x: minX, y: minY, width: nw, height: nh)
        } else {
            let a = normalized(startScreen)
            let b = normalized(endScreen)
            let minX = max(0.005, min(0.995, min(a.x, b.x)))
            let maxX = max(0.005, min(0.995, max(a.x, b.x)))
            let minY = max(0.005, min(0.995, min(a.y, b.y)))
            let maxY = max(0.005, min(0.995, max(a.y, b.y)))
            let nw = max(12 / pageFrame.width, maxX - minX)
            let nh = max(12 / pageFrame.height, maxY - minY)
            rectNorm = CGRect(x: minX, y: minY, width: nw, height: nh)
        }

        let shape: InkShape
        switch subTool {
        case .square:
            let tl = CGPoint(x: rectNorm.minX, y: rectNorm.minY)
            let tr = CGPoint(x: rectNorm.maxX, y: rectNorm.minY)
            let br = CGPoint(x: rectNorm.maxX, y: rectNorm.maxY)
            let bl = CGPoint(x: rectNorm.minX, y: rectNorm.maxY)
            shape = InkShape(kind: .rectangle, start: tl, end: br,
                             corners: [tl, tr, br, bl], cornerRounding: rounding)
        case .circle:
            let center = CGPoint(x: rectNorm.midX, y: rectNorm.midY)
            if isTap {
                let rx = max(0.002, rectNorm.width * 0.5)
                shape = InkShape(kind: .circle, start: center,
                                 end: CGPoint(x: center.x + rx, y: center.y))
            } else {
                let rx = max(0.002, rectNorm.width * 0.5)
                let ry = max(0.002, rectNorm.height * 0.5)
                shape = InkShape(kind: .ellipse, start: center,
                                 end: CGPoint(x: center.x + rx, y: center.y + ry))
            }
        case .triangle:
            let apex = CGPoint(x: rectNorm.midX, y: rectNorm.minY)
            let br = CGPoint(x: rectNorm.maxX, y: rectNorm.maxY)
            let bl = CGPoint(x: rectNorm.minX, y: rectNorm.maxY)
            // V97 (#8): Pass `vertices:` (not `corners:`) so InkShape.polyline renders the triangle!
            shape = InkShape(kind: .polyline, start: apex, end: apex,
                             vertices: [apex, br, bl, apex], cornerRounding: rounding)
        case .diamond:
            // 45°-rotated rectangle whose vertices touch the 4 cardinal midpoints of rectNorm
            // (exact 45°-rotated 90° square on tap, and cleanly scalable diamond on drag).
            let top = CGPoint(x: rectNorm.midX, y: rectNorm.minY)
            let right = CGPoint(x: rectNorm.maxX, y: rectNorm.midY)
            let bottom = CGPoint(x: rectNorm.midX, y: rectNorm.maxY)
            let left = CGPoint(x: rectNorm.minX, y: rectNorm.midY)
            shape = InkShape(kind: .rectangle, start: top, end: bottom,
                             corners: [top, right, bottom, left], cornerRounding: rounding)
        case .mixed, .roundLines, .angularLines:
            return nil
        }

        // Attach to unfolded Sticky Note if created inside one.
        let centerNorm = CGPoint(x: rectNorm.midX, y: rectNorm.midY)
        let parentNoteID: UUID? = noteIndices.reversed().first(where: { index in
            page.strokes.indices.contains(index) && page.strokes[index].isNote &&
                !page.strokes[index].noteCollapsed &&
                StickyNoteGeometry.contains(centerNorm, note: page.strokes[index])
        }).map { page.strokes[$0].id }

        var stroke = InkStroke(tool: .drawShape, samples: [], shape: shape,
                               appearance: appearance, noteParent: parentNoteID)
        stroke.setShape(shape)
        return stroke
    }

    func commitFormsShapeAndEnterLassoResize(_ stroke: InkStroke) {
        let before = page.strokes
        page.strokes.append(stroke)
        commitSelectionMutation(before)
        select(.lasso)
        selectSingleStroke(stroke.id)
        performSelectionAction(.resize, feedback: false)
    }

    func placeFormsShapeByTap(at location: CGPoint) {
        guard containsPage(location) else { return }
        let subTool = FormsToolPreferences.shared.selectedSubTool
        guard let stroke = buildFormsShapeStroke(
            subTool: subTool, startScreen: location, endScreen: location, isTap: true) else {
            return
        }
        commitFormsShapeAndEnterLassoResize(stroke)
    }

    func beginFormsShapeTouch(_ touch: UITouch, at location: CGPoint) {
        guard activeFormsTouch == nil else { return }
        if penPanel != nil { closePenPanel(animated: true) }
        if openPopover != nil { closePopover(animated: true) }
        closeArrowheadBar(animated: true)
        activeFormsTouch = touch
        updateGlobalPencilLock()
        formsDragStartScreen = location
        formsDragCurrentScreen = location
        formsHasDragged = false
        formsPreviewStroke = nil
        formsFreehandSamples.removeAll(keepingCapacity: true)
        formsFreehandParentNote = nil
        let subTool = FormsToolPreferences.shared.selectedSubTool
        if !subTool.isShapeTool {
            formsFreehandStartTime = touch.timestamp
            let startNorm = normalized(location)
            formsFreehandParentNote = noteIndices.reversed().first(where: { index in
                page.strokes.indices.contains(index) && page.strokes[index].isNote &&
                    !page.strokes[index].noteCollapsed &&
                    StickyNoteGeometry.contains(startNorm, note: page.strokes[index])
            }).map { page.strokes[$0].id }
            let s = StrokeSample(x: Double(startNorm.x), y: Double(startNorm.y),
                                 time: 0, force: 0.5, altitude: 1, azimuth: 0, roll: 0)
            formsFreehandSamples.append(s)
        }
    }

    func updateFormsShapeTouch(_ touch: UITouch, event: UIEvent? = nil) {
        guard touch === activeFormsTouch else { return }
        let pt = touch.location(in: self)
        formsDragCurrentScreen = pt
        let subTool = FormsToolPreferences.shared.selectedSubTool
        if !subTool.isShapeTool {
            let updates = event?.coalescedTouches(for: touch) ?? [touch]
            for u in updates {
                let loc = u.preciseLocation(in: self)
                let norm = normalized(loc)
                if let last = formsFreehandSamples.last,
                   hypot((norm.x - CGFloat(last.x)) * pageFrame.width,
                         (norm.y - CGFloat(last.y)) * pageFrame.height) < 1.0 {
                    continue
                }
                let s = StrokeSample(x: Double(norm.x), y: Double(norm.y),
                                     time: max(0, u.timestamp - formsFreehandStartTime),
                                     force: 0.5, altitude: 1, azimuth: 0, roll: 0)
                formsFreehandSamples.append(s)
            }
            if !formsHasDragged && hypot(pt.x - formsDragStartScreen.x, pt.y - formsDragStartScreen.y) >= 6 {
                formsHasDragged = true
            }
            guard formsFreehandSamples.count >= 2 else { return }
            let prefs = FormsToolPreferences.shared
            let appearance = InkAppearance(
                color: prefs.colorHex,
                widthMM: prefs.widthMM,
                pattern: prefs.pattern,
                kind: "ballpoint",
                fillOpacity: 0)
            formsPreviewStroke = InkStroke(
                tool: .drawShape,
                samples: formsFreehandSamples,
                appearance: appearance,
                noteParent: formsFreehandParentNote)
            syncActiveLiveOverlayLayers()
            updateLiveOverlayTipRectForCurrentState()
            pencilKitProjection.invalidateLiveInk()
            if pencilKitProjection.superview == nil { setNeedsDisplay() }
            return
        }
        if !formsHasDragged && hypot(pt.x - formsDragStartScreen.x, pt.y - formsDragStartScreen.y) >= 10 {
            formsHasDragged = true
        }
        guard formsHasDragged else { return }
        formsPreviewStroke = buildFormsShapeStroke(
            subTool: subTool,
            startScreen: formsDragStartScreen,
            endScreen: formsDragCurrentScreen,
            isTap: false)
        syncActiveLiveOverlayLayers()
        updateLiveOverlayTipRectForCurrentState()
        pencilKitProjection.invalidateLiveInk()
        if pencilKitProjection.superview == nil { setNeedsDisplay() }
    }

    func endFormsShapeTouch(_ touch: UITouch, cancelled: Bool) {
        guard touch === activeFormsTouch else { return }
        let endPt = touch.location(in: self)
        let wasDrag = formsHasDragged
        let startPt = formsDragStartScreen
        let freehandSamples = formsFreehandSamples
        let freehandParent = formsFreehandParentNote
        activeFormsTouch = nil
        updateGlobalPencilLock()
        formsHasDragged = false
        formsPreviewStroke = nil
        formsFreehandSamples.removeAll(keepingCapacity: true)
        formsFreehandParentNote = nil
        syncActiveLiveOverlayLayers()
        pencilKitProjection.invalidateLiveInk()
        if pencilKitProjection.superview == nil { setNeedsDisplay() }
        guard !cancelled else { return }
        let subTool = FormsToolPreferences.shared.selectedSubTool
        if !subTool.isShapeTool {
            guard freehandSamples.count >= 2 else { return }
            let prefs = FormsToolPreferences.shared
            var finalAppearance = InkAppearance(
                color: prefs.colorHex,
                widthMM: prefs.widthMM,
                pattern: prefs.pattern,
                kind: "ballpoint",
                fillOpacity: 0)
            let resultShape: InkShape?
            switch subTool {
            case .roundLines:
                resultShape = DynamicCurveGeometry.fitDynamicCurve(
                    samples: freehandSamples,
                    startArrow: prefs.startArrowhead,
                    endArrow: prefs.endArrowhead)
            case .angularLines:
                resultShape = DynamicCurveGeometry.fitDynamicElbow(
                    samples: freehandSamples,
                    startArrow: prefs.startArrowhead,
                    endArrow: prefs.endArrowhead)
            case .mixed:
                let recognized = DynamicCurveGeometry.classifyMixedFormsStroke(
                    samples: freehandSamples,
                    pageWidth: pageFrame.width,
                    rounding: prefs.effectiveCornerRounding,
                    startArrow: prefs.startArrowhead,
                    endArrow: prefs.endArrowhead)
                if let s = recognized,
                   (s.kind == .circle || s.kind == .ellipse || s.kind == .rectangle || s.isClosed) {
                    finalAppearance.fillOpacity = prefs.effectiveFillOpacity
                }
                resultShape = recognized
            default:
                resultShape = nil
            }
            guard let finalShape = resultShape else { return }
            var stroke = InkStroke(tool: .drawShape, samples: [], shape: finalShape,
                                   appearance: finalAppearance, noteParent: freehandParent)
            stroke.setShape(finalShape)
            let before = page.strokes
            page.strokes.append(stroke)
            commitSelectionMutation(before)
            return
        }
        guard let stroke = buildFormsShapeStroke(
            subTool: subTool,
            startScreen: startPt,
            endScreen: endPt,
            isTap: !wasDrag) else { return }
        commitFormsShapeAndEnterLassoResize(stroke)
    }

    // MARK: - V97 (#15): Floating Arrowhead Selector Bar & Delete Point Prompt

    func openArrowheadBar(for action: SelectionAction, from anchor: UIView) {
        closeArrowheadBar(animated: false)
        let isStart = (action == .lineStartArrow)
        let currentStyle: FormsArrowheadStyle = selectedStrokes.first?.shape.map {
            isStart ? $0.startArrowhead : $0.endArrowhead
        } ?? .none
        let bar = ArrowheadBarPopoverView(frame: .zero)
        bar.configure(isEnd: !isStart, currentStyle: currentStyle)
        bar.onSelect = { [weak self] style in
            self?.applyArrowheadChange(style: style, isStart: isStart)
        }
        arrowheadBarPopover = bar
        arrowheadBarAction = action
        arrowheadBarAnchor = anchor
        // V99 (#4): Highlight the exact line/curve endpoint currently being edited with a red circle.
        if let shape = selectedStrokes.first?.shape {
            let endpoint = isStart ? (shape.vertices.first ?? shape.start) : (shape.vertices.last ?? shape.end)
            selectionOverlay.highlightedArrowEndpoint = endpoint
            selectionOverlay.setNeedsDisplay()
        }
        positionArrowheadBar()
        if usesBottomSheetPopovers {
            arrowheadSheetBubble.layer.removeAllAnimations()
            arrowheadSheetBubble.isHidden = false
            arrowheadSheetBubble.alpha = 1
            arrowheadSheetBubble.transform = CGAffineTransform(translationX: 0, y: arrowheadSheetBubble.frame.height + 24)
            showSheetBackdrop(below: arrowheadSheetBubble, animated: true)
            UIView.animate(withDuration: 0.34, delay: 0,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0.14,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.arrowheadSheetBubble.transform = .identity
            }
        } else {
            arrowheadSheetBubble.isHidden = true
            bar.alpha = 0
            bar.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            addSubview(bar)
            bringSubviewToFront(hoverOverlay)
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                bar.alpha = 1
                bar.transform = .identity
            }
        }
    }

    /// V98 (#11) / V102 (#16): Positions the arrowhead picker bar either above/below `selectionBar`
    /// or inside the bottom slide-in sheet when the window is compact.
    func positionArrowheadBar() {
        // V104 (#7): Never overwrite bottom-sheet frame while the user is actively dragging it downward!
        if arrowheadSheetBubble.isInteractivelyDraggingSheet { return }
        guard let bar = arrowheadBarPopover else { return }
        let size = ArrowheadBarPopoverView.barSize
        if usesBottomSheetPopovers {
            let sheet = bottomSheetFrame(preferredSize: CGSize(width: size.width, height: size.height + 32))
            arrowheadSheetBubble.isBottomSheet = true
            arrowheadSheetBubble.isHidden = false
            arrowheadSheetBubble.frame = sheet
            arrowheadSheetBubble.layoutIfNeeded()
            if bar.superview !== arrowheadSheetBubble.contentView {
                bar.removeFromSuperview()
                arrowheadSheetBubble.contentView.addSubview(bar)
            }
            let contentW = max(sheet.width, size.width + 24)
            let bodyH = max(size.height + 24, arrowheadSheetBubble.contentView.bounds.height)
            arrowheadSheetBubble.contentView.contentSize = CGSize(width: contentW, height: bodyH)
            bar.alpha = 1
            bar.transform = .identity
            bar.frame = CGRect(x: (contentW - size.width) * 0.5,
                               y: 12,
                               width: size.width,
                               height: size.height)
            return
        }
        if bar.superview !== self {
            bar.removeFromSuperview()
            addSubview(bar)
        }
        arrowheadSheetBubble.isHidden = true
        let anchorView = arrowheadBarAnchor ?? selectionBar
        let anchorRect = anchorView.convert(anchorView.bounds, to: self)
        let safeLeft = workspaceLeft + 10
        let safeRight = bounds.maxX - 10 - size.width
        let x = max(safeLeft, min(safeRight, anchorRect.midX - size.width * 0.5))
        let gap: CGFloat = 8
        let safeTop = canvasRect.minY + (compactStickyActive ? barHeight : 0) + 8
        let safeBottom = bounds.height - max(safeAreaInsets.bottom, activeKeyboardHeight) - 8
        let spaceAbove = selectionBar.frame.minY - safeTop
        let spaceBelow = safeBottom - selectionBar.frame.maxY
        let aboveY = selectionBar.frame.minY - gap - size.height
        let belowY = selectionBar.frame.maxY + gap
        let placeBelow = (spaceBelow > spaceAbove && belowY + size.height <= safeBottom) ||
            (aboveY < safeTop && belowY + size.height <= safeBottom)
        let rawY = placeBelow ? belowY : aboveY
        let y = max(safeTop, min(safeBottom - size.height, rawY))
        bar.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
    }

    func closeArrowheadBar(animated: Bool) {
        if selectionOverlay.highlightedArrowEndpoint != nil {
            selectionOverlay.highlightedArrowEndpoint = nil
            selectionOverlay.setNeedsDisplay()
        }
        guard let bar = arrowheadBarPopover else { return }
        arrowheadBarPopover = nil
        arrowheadBarAction = nil
        arrowheadBarAnchor = nil
        if !arrowheadSheetBubble.isHidden {
            hideSheetBackdropIfNoSheet(animated: animated)
            let finishSheet = {
                bar.removeFromSuperview()
                if self.arrowheadBarPopover == nil {
                    self.arrowheadSheetBubble.isHidden = true
                    self.arrowheadSheetBubble.transform = .identity
                }
            }
            if animated {
                let slideY = arrowheadSheetBubble.frame.height + 24
                UIView.animate(withDuration: 0.24, delay: 0,
                               options: [.curveEaseIn, .beginFromCurrentState, .allowUserInteraction]) {
                    self.arrowheadSheetBubble.transform = CGAffineTransform(translationX: 0, y: slideY)
                } completion: { _ in finishSheet() }
            } else {
                finishSheet()
            }
            return
        }
        if animated {
            UIView.animate(withDuration: 0.12, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                bar.alpha = 0
                bar.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
            } completion: { _ in
                bar.removeFromSuperview()
            }
        } else {
            bar.removeFromSuperview()
        }
    }

    func applyArrowheadChange(style: FormsArrowheadStyle, isStart: Bool) {
        let before = page.strokes
        var changed = false
        for idx in page.strokes.indices where selectedIDs.contains(page.strokes[idx].id) {
            guard page.strokes[idx].supportsArrowheads,
                  var shape = page.strokes[idx].shape else { continue }
            if isStart {
                if shape.startArrowhead != style {
                    shape.startArrowhead = style
                    page.strokes[idx].setShape(shape)
                    changed = true
                }
            } else {
                if shape.endArrowhead != style {
                    shape.endArrowhead = style
                    page.strokes[idx].setShape(shape)
                    changed = true
                }
            }
        }
        arrowheadBarPopover?.configure(isEnd: !isStart, currentStyle: style)
        guard changed else { return }
        commitSelectionMutation(before)
        pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                         force: true, allowsHighResolutionRefresh: true)
        pencilKitProjectionRevision = pencilKitModelRevision
        invalidateInk(bounds)
    }

}

// Keyboard Auto-Pan & UITextViewDelegate
extension NotebookView {
    // MARK: - V89 Keyboard Auto-Pan (PAN ONLY — NEVER ZOOM!)

    @objc func handleKeyboardWillChangeFrame(_ notification: Notification) {
        guard let info = notification.userInfo,
              let endFrameScreen = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else {
            return
        }
        // V96 (#6): Ignore empty/zero frames (e.g. Scribble / hardware keyboard),
        // convert properly from screen -> window -> self, and ONLY treat genuinely
        // bottom-docked keyboards as overlapping the bottom of the canvas.
        let overlap: CGFloat
        if endFrameScreen.isNull || endFrameScreen.isEmpty ||
           endFrameScreen.width < 1 || endFrameScreen.height < 1 {
            overlap = 0
        } else {
            let endFrameInWindow: CGRect
            if let window {
                endFrameInWindow = window.convert(endFrameScreen, from: nil)
            } else {
                endFrameInWindow = endFrameScreen
            }
            let endFrameLocal = convert(endFrameInWindow, from: window)
            let clipped = endFrameLocal.intersection(bounds)
            let touchesBottom = !clipped.isNull && !clipped.isEmpty &&
                endFrameLocal.maxY >= bounds.maxY - 24
            let dockedWidth = endFrameLocal.width >= bounds.width * 0.70
            overlap = (touchesBottom && dockedWidth && clipped.height > 20) ? clipped.height : 0
        }
        activeKeyboardHeight = overlap
        let currentZoom = min(max(effectiveMinimumZoom, fingerScrollView.zoomScale), effectiveMaximumZoom)
        let updatedInsets = restingFingerScrollViewInsets(for: currentZoom)
        syncingFingerScrollView = true
        UIView.performWithoutAnimation {
            fingerScrollView.contentInset = updatedInsets
        }
        syncingFingerScrollView = false
        if editingTextStrokeID != nil {
            ensureEditingCaretVisible(animated: true)
        }
        if !selectedIDs.isEmpty { layoutSelectionControls() }
        if penPanel != nil { layoutPenPanel(animated: true) }
    }

    @objc func handleKeyboardWillHide(_ notification: Notification) {
        let wasEditingText = (editingTextStrokeID != nil)
        if activeKeyboardHeight > 0 {
            activeKeyboardHeight = 0
            settleFingerScrollViewInsets(animated: true)
        }
        if wasEditingText && notification.name == UIResponder.keyboardWillHideNotification {
            // Closing the keyboard during Lasso text editing automatically switches to
            // `.textBoxEdit` (Textfeld-verändern-Modus).
            commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: true)
            return
        }
        if !selectedIDs.isEmpty { layoutSelectionControls() }
        if penPanel != nil { layoutPenPanel(animated: true) }
    }

    /// Pans `fingerScrollView` vertically ONLY (never changing zoom!) so the active
    /// text box stays comfortably visible above the software keyboard without
    /// overshooting or pushing zoomed-in boxes above the top of the canvas.
    func ensureEditingTextBoxVisibleAboveKeyboard(animated: Bool) {
        guard let id = editingTextStrokeID,
              let idx = indexOfStroke(withID: id),
              activeKeyboardHeight > 0,
              !textEditorContainer.isHidden,
              pageSize.width > 0, canvasRect.height > 0 else { return }
        // V96 (#6): Measure directly from authoritative model geometry in `pageFrame`
        // (idempotent across repeated keyboard notifications and mid-animation states),
        // and clamp upward shift so zoomed-in tall boxes NEVER fly above `canvasRect.minY`.
        let box = TextBoxGeometry.boxTransform(
            of: page.strokes[idx], in: presentationAwarePageFrame())
        let halfH = abs(cos(box.angle)) * box.height * 0.5 + abs(sin(box.angle)) * box.width * 0.5
        let boxMinY = box.center.y - halfH
        let boxMaxY = box.center.y + halfH

        let keyboardTop = bounds.maxY - activeKeyboardHeight
        let comfortMargin: CGFloat = 20
        let visibleBottomLimit = keyboardTop - comfortMargin
        let safeTopY = canvasRect.minY + 18
        guard boxMaxY > visibleBottomLimit else { return }

        let rawShiftY = boxMaxY - visibleBottomLimit
        let maxShiftKeepingTopVisible = max(0, boxMinY - safeTopY)
        let shiftY = min(rawShiftY, maxShiftKeepingTopVisible)
        guard shiftY > 0.5 else { return }

        let currentZoom = min(max(effectiveMinimumZoom, fingerScrollView.zoomScale), effectiveMaximumZoom)
        let insets = restingFingerScrollViewInsets(for: currentZoom)
        if paperMotionOwnsConsumers || paperMotion.isAnimating {
            paperMotionOwnsConsumers = false
            paperMotionPageJump = false
            isAnimatingPageJump = false
            settlingFingerScrollInsets = false
            fingerInsetSettleRetry?.invalidate()
            fingerInsetSettleRetry = nil
            fingerInsetSettleRetryCount = 0
            paperMotion.cancel()
        }
        syncingFingerScrollView = true
        UIView.performWithoutAnimation {
            fingerScrollView.contentInset = insets
        }
        syncingFingerScrollView = false
        let targetPanY = pan.y - shiftY
        let desiredOffset = CGPoint(
            x: pageSize.width * currentZoom / 2 - (canvasRect.width / 2 + pan.x),
            y: pageSize.height * currentZoom / 2 - (canvasRect.height / 2 + targetPanY))
        let clamped = clampedFingerOffset(desiredOffset, for: insets, zoomScale: currentZoom)
        if animated {
            startOwnedGlide(toOffset: clamped, zoom: currentZoom, duration: 0.24)
        } else {
            applyOwnedFrame(offset: clamped, zoom: currentZoom)
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
        }
    }

    /// Scrolls `fingerScrollView` minimally in X and Y so the active text box's
    /// typing cursor (caret) remains comfortably inside the visible unobstructed
    /// viewport on every keystroke, deletion, or selection move.
    func ensureEditingCaretVisible(animated: Bool) {
        guard let id = editingTextStrokeID,
              indexOfStroke(withID: id) != nil,
              !textEditorContainer.isHidden,
              pageSize.width > 0, canvasRect.height > 0 else { return }
        textEditorContainer.layoutIfNeeded()
        textEditorView.layoutIfNeeded()
        let caretRectInSelf: CGRect
        if let sel = textEditorView.selectedTextRange {
            let localCaret = textEditorView.caretRect(for: sel.end)
            if !localCaret.isNull && !localCaret.isInfinite &&
               localCaret.minX.isFinite && localCaret.minY.isFinite &&
               localCaret.height > 0 {
                caretRectInSelf = textEditorView.convert(localCaret, to: self)
            } else {
                caretRectInSelf = textEditorContainer.frame
            }
        } else {
            caretRectInSelf = textEditorContainer.frame
        }
        guard caretRectInSelf.minX.isFinite && caretRectInSelf.minY.isFinite else { return }

        let safeLeft = activeSidebarWidth + 20
        let safeRight = max(safeLeft + 40, bounds.width - 20)
        let topBarPad = compactStickyActive ? barHeight : 0
        let safeTop = canvasRect.minY + topBarPad + 18
        let bottomBound = activeKeyboardHeight > 0
            ? (bounds.maxY - activeKeyboardHeight - 24)
            : (bounds.maxY - max(safeAreaInsets.bottom, 18) - 24)
        let safeBottom = max(safeTop + 32, bottomBound)

        var dx: CGFloat = 0
        if caretRectInSelf.minX < safeLeft {
            dx = caretRectInSelf.minX - safeLeft
        } else if caretRectInSelf.maxX > safeRight {
            dx = caretRectInSelf.maxX - safeRight
        }

        var dy: CGFloat = 0
        if caretRectInSelf.minY < safeTop {
            dy = caretRectInSelf.minY - safeTop
        } else if caretRectInSelf.maxY > safeBottom {
            dy = caretRectInSelf.maxY - safeBottom
        }

        guard abs(dx) > 0.5 || abs(dy) > 0.5 else { return }

        let currentZoom = min(max(effectiveMinimumZoom, fingerScrollView.zoomScale), effectiveMaximumZoom)
        let rawTarget = CGPoint(
            x: fingerScrollView.contentOffset.x + dx,
            y: fingerScrollView.contentOffset.y + dy)
        let insets = restingFingerScrollViewInsets(for: currentZoom, verticalOffset: rawTarget.y)
        let clamped = clampedFingerOffset(rawTarget, for: insets, zoomScale: currentZoom)
        guard hypot(clamped.x - fingerScrollView.contentOffset.x,
                    clamped.y - fingerScrollView.contentOffset.y) > 0.5 else { return }
        if animated, ownedGlideLink != nil,
           hypot(ownedGlideTargetOffset.x - clamped.x,
                 ownedGlideTargetOffset.y - clamped.y) < 1.0 {
            return
        }

        if paperMotionOwnsConsumers || paperMotion.isAnimating {
            paperMotionOwnsConsumers = false
            paperMotionPageJump = false
            isAnimatingPageJump = false
            settlingFingerScrollInsets = false
            fingerInsetSettleRetry?.invalidate()
            fingerInsetSettleRetry = nil
            fingerInsetSettleRetryCount = 0
            paperMotion.cancel()
        }
        syncingFingerScrollView = true
        UIView.performWithoutAnimation {
            fingerScrollView.contentInset = insets
        }
        syncingFingerScrollView = false
        if animated {
            startOwnedGlide(toOffset: clamped, zoom: currentZoom, duration: 0.20)
        } else {
            applyOwnedFrame(offset: clamped, zoom: currentZoom)
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
        }
    }

    // MARK: - UITextViewDelegate

    func textViewDidChange(_ textView: UITextView) {
        guard textView === textEditorView else { return }
        recomputeEditingTextBoxGeometry()
        layoutActiveTextEditor()
        selectionBar.setColors(selectedColorsForSelectionBar())
        ensureEditingCaretVisible(animated: true)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        guard textView === textEditorView,
              textView.markedTextRange == nil,
              let id = editingTextStrokeID, let idx = indexOfStroke(withID: id),
              let data = page.strokes[idx].textData else { return }
        let sel = textView.selectedRange
        if sel.length == 0 {
            ensureEditingCaretVisible(animated: true)
        }
        let totalLen = (data.text as NSString).length
        if sel.length == 0 {
            // Sync active typing formatting from the character immediately preceding the caret.
            var nextTyping = data.formatting
            if totalLen > 0 {
                let probeLoc = max(0, min(totalLen - 1, sel.location > 0 ? sel.location - 1 : 0))
                let probeRange = NSRange(location: probeLoc, length: 1)
                let flags = data.effectiveFlags(in: probeRange)
                nextTyping.isBold = flags.bold ?? data.formatting.isBold
                nextTyping.isItalic = flags.italic ?? data.formatting.isItalic
                nextTyping.isUnderline = flags.underline ?? data.formatting.isUnderline
                nextTyping.isStrikethrough = flags.strikethrough ?? data.formatting.isStrikethrough
                if let c = data.colorHexes(in: probeRange).first {
                    nextTyping.colorHex = c
                }
            }
            activeTypingFormatting = nextTyping
            activeTextFormatting.colorHex = nextTyping.colorHex
            let scale = max(0.25, pageFrame.width / TextBoxGeometry.referenceWidth)
            textEditorView.typingAttributes = TextToolPreferences.attributes(
                for: activeTypingFormatting, scale: scale)
            refreshTextDock()
        } else {
            let colors = data.colorHexes(in: sel)
            if colors.count == 1, let single = colors.first {
                activeTextFormatting.colorHex = single
                refreshTextDock()
            }
        }
        // V92: Immediately reflect single, split, or multi-color text ranges on the Selection Bar color circle!
        selectionBar.setColors(selectedColorsForSelectionBar())
        // Keep open Format popover synchronized with mixed / uniform range states!
        if let formatVC = penPanel as? TextFormattingPopoverViewController {
            let states = currentEditorFormatStates()
            formatVC.updateStates(bold: states.bold, italic: states.italic,
                                  underline: states.underline, strikethrough: states.strikethrough)
        }
    }

    /// V91 (#32): Suppress ALL iPadOS floating text edit menus (Select, Select All,
    /// AutoFill, Look Up, Apple Intelligence / Writing Tools) inside active text boxes
    /// so our Selection Bar owns all editing cleanly.
    func textView(_ textView: UITextView,
                  editMenuForTextIn range: NSRange,
                  suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard textView === textEditorView else { return nil }
        return UIMenu(children: [])
    }

}

// MARK: - NotebookView+TablesTimerRuler.swift

extension NotebookView {
    // MARK: - V100 (#12): Complete Table Tool Overhaul (Direct 1×1 Draw, Resize Box, Green Divider Dots & Drag-to-Delete, Collision & Leapfrog Move)

    enum TableResizeControlHit {
        case addColumn
        case addRow
        case dividerDot(Int)
        case boxHandle(Int)
    }

    var selectedTableStroke: InkStroke? {
        guard selectedIDs.count == 1, let id = selectedIDs.first,
              let stroke = indexedStroke(withID: id), stroke.isTable else { return nil }
        return stroke
    }

    func createTableByFingerTap(at location: CGPoint) {
        let center = normalized(location)
        let existing = activePageTables().compactMap(\.tableData)
        guard !TableGeometry.isPointInsideExistingTable(center, existingTables: existing) else { return }
        let end = CGPoint(x: center.x + 0.14, y: center.y + 0.085)
        let origin = CGPoint(x: center.x - 0.14, y: center.y - 0.085)
        let a = TableGeometry.clampedCreationRect(anchor: center, current: end, existingTables: existing)
        let b = TableGeometry.clampedCreationRect(anchor: center, current: origin, existingTables: existing)
        let rect: CGRect?
        if let a, let b { rect = a.union(b) } else { rect = a ?? b }
        guard let rect, rect.width >= 0.015, rect.height >= 0.015,
              !existing.contains(where: { $0.bounds.intersects(rect) }) else { return }
        let table = TableGeometry.makeSingleCellTable(from: rect)
        let width = TableGeometry.autoWidthMM(forNormalizedRect: table.bounds, pageWidth: pageFrame.width)
        let stroke = TableGeometry.makeStroke(table: table, widthMM: width)
        let before = page.strokes
        page.strokes.append(stroke)
        rebuildStrokeIndex()
        select(.lasso)
        selectTable(stroke.id)
        commitSelectionMutation(before)
        pencilKitProjection.invalidateDecorations()
        updateHistoryButtons()
    }

    func beginStickyNoteDrawTouch(_ touch: UITouch, at location: CGPoint) {
        guard activeStickyNoteDrawTouch == nil,
              containsPage(location),
              pageFrame.width > 0, pageFrame.height > 0 else { return }
        closePenPanel(animated: true)
        closePopover(animated: true)
        clearSelection()
        activeStickyNoteDrawTouch = touch
        updateGlobalPencilLock()
        stickyNoteDrawStartScreen = location
        stickyNoteDrawCurrentScreen = location
        stickyNoteDrawHasDragged = false
        formsPreviewStroke = nil
        updateHistoryButtons()
        updateHoverCursor()
    }

    func stickyNotePreviewRect(from startScreen: CGPoint, to endScreen: CGPoint) -> CGRect {
        let p0 = normalized(startScreen)
        let p1 = normalized(endScreen)
        let x0 = min(1, max(0, p0.x))
        let y0 = min(1, max(0, p0.y))
        let x1 = min(1, max(0, p1.x))
        let y1 = min(1, max(0, p1.y))
        let w = max(0.025, min(0.92, abs(x1 - x0)))
        let h = max(0.025 / InkGeometry.pageAspect, min(0.92, abs(y1 - y0)))
        let x = min(max(0, min(x0, x1)), max(0, 1 - w))
        let y = min(max(0, min(y0, y1)), max(0, 1 - h))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    func updateStickyNoteDrawTouch(_ touch: UITouch) {
        let loc = touch.location(in: self)
        stickyNoteDrawCurrentScreen = loc
        let dist = hypot(loc.x - stickyNoteDrawStartScreen.x, loc.y - stickyNoteDrawStartScreen.y)
        if !stickyNoteDrawHasDragged && dist > 8 {
            stickyNoteDrawHasDragged = true
        }
        guard stickyNoteDrawHasDragged else { return }
        let rect = stickyNotePreviewRect(from: stickyNoteDrawStartScreen, to: loc)
        let color = NoteColorDock.colors[noteDock.selectedIndex]
        var preview = InkStroke(tool: .fineliner, samples: [])
        preview.isNote = true
        preview.appearance.color = color
        preview.appearance.fillOpacity = 0.72
        preview.setShape(InkShape(kind: .rectangle,
                                  start: rect.origin,
                                  end: CGPoint(x: rect.maxX, y: rect.maxY)))
        formsPreviewStroke = preview
        syncActiveLiveOverlayLayers()
        updateLiveOverlayTipRectForCurrentState()
        pencilKitProjection.invalidateLiveInk()
        invalidateInk(bounds)
    }

    func endStickyNoteDrawTouch(_ touch: UITouch, cancelled: Bool) {
        let startScreen = stickyNoteDrawStartScreen
        let endScreen = touch.location(in: self)
        let hadDrag = stickyNoteDrawHasDragged
        activeStickyNoteDrawTouch = nil
        updateGlobalPencilLock()
        stickyNoteDrawHasDragged = false
        formsPreviewStroke = nil
        syncActiveLiveOverlayLayers()
        pencilKitProjection.invalidateLiveInk()

        guard !cancelled else {
            invalidateInk(bounds)
            updateHistoryButtons()
            updateHoverCursor()
            return
        }
        if !hadDrag {
            placeStickyNote(at: startScreen)
            updateHistoryButtons()
            updateHoverCursor()
            return
        }
        let rect = stickyNotePreviewRect(from: startScreen, to: endScreen)
        let before = page.strokes
        let color = NoteColorDock.colors[noteDock.selectedIndex]
        let note = StickyNoteGeometry.make(
            at: CGPoint(x: rect.midX, y: rect.midY),
            color: color,
            size: rect.size)
        page.strokes.append(note)
        commitSelectionMutation(before)
        select(.lasso)
        selectSingleStroke(note.id)
        performSelectionAction(.resize, feedback: false)
        updateHistoryButtons()
        updateHoverCursor()
    }

    func beginTableDrawTouch(_ touch: UITouch, at location: CGPoint) {
        guard activeTableDrawTouch == nil else { return }
        // V101 (#6h): Never allow starting a new table inside an existing table!
        let existingTables = activePageTables().compactMap(\.tableData)
        if TableGeometry.isPointInsideExistingTable(normalized(location), existingTables: existingTables) {
            return
        }
        closePenPanel(animated: true)
        closePopover(animated: true)
        clearSelection()
        activeTableDrawTouch = touch
        activePencil = touch
        updateGlobalPencilLock()
        tableDrawStartScreen = location
        tableDrawCurrentScreen = location
        tableDrawHasDragged = false
        formsPreviewStroke = nil
        updateHistoryButtons()
        updateHoverCursor()
    }

    func updateTableDrawTouch(_ touch: UITouch) {
        let loc = touch.location(in: self)
        tableDrawCurrentScreen = loc
        let dist = hypot(loc.x - tableDrawStartScreen.x, loc.y - tableDrawStartScreen.y)
        if !tableDrawHasDragged && dist >= 5 {
            tableDrawHasDragged = true
        }
        guard tableDrawHasDragged else { return }
        let startNorm = normalized(tableDrawStartScreen)
        let curNorm = normalized(loc)
        let existingTables = activePageTables().compactMap(\.tableData)
        // V101 (#6h): Clamp live preview so new tables NEVER overlap existing tables!
        if let rect = TableGeometry.clampedCreationRect(anchor: startNorm,
                                                        current: curNorm,
                                                        existingTables: existingTables) {
            let table = TableGeometry.makeSingleCellTable(from: rect)
            let widthMM = TableGeometry.autoWidthMM(forNormalizedRect: table.bounds, pageWidth: pageFrame.width)
            formsPreviewStroke = TableGeometry.makeStroke(table: table, widthMM: widthMM)
        } else {
            formsPreviewStroke = nil
        }
        syncActiveLiveOverlayLayers()
        updateLiveOverlayTipRectForCurrentState()
        pencilKitProjection.invalidateLiveInk()
        invalidateInk(bounds)
    }

    func endTableDrawTouch(_ touch: UITouch, cancelled: Bool) {
        let startScreen = tableDrawStartScreen
        let endScreen = touch.location(in: self)
        let hadDrag = tableDrawHasDragged
        activeTableDrawTouch = nil
        activePencil = nil
        updateGlobalPencilLock()
        tableDrawHasDragged = false
        formsPreviewStroke = nil
        syncActiveLiveOverlayLayers()
        pencilKitProjection.invalidateLiveInk()

        guard !cancelled else {
            invalidateInk(bounds)
            updateHistoryButtons()
            updateHoverCursor()
            return
        }

        let startNorm = normalized(startScreen)
        let existingTables = activePageTables().compactMap(\.tableData)
        let maybeRect: CGRect?
        if hadDrag {
            maybeRect = TableGeometry.clampedCreationRect(anchor: startNorm,
                                                          current: normalized(endScreen),
                                                          existingTables: existingTables)
        } else {
            // Quick tap without dragging: place a clean default 1×1 table centered on the tap,
            // clamped cleanly outside any neighboring existing tables!
            let halfW: CGFloat = 0.14
            let halfH: CGFloat = 0.085
            let rawOrigin = CGPoint(x: startNorm.x - halfW, y: startNorm.y - halfH)
            let rawEnd = CGPoint(x: startNorm.x + halfW, y: startNorm.y + halfH)
            if let r1 = TableGeometry.clampedCreationRect(anchor: startNorm, current: rawEnd, existingTables: existingTables),
               let r2 = TableGeometry.clampedCreationRect(anchor: startNorm, current: rawOrigin, existingTables: existingTables) {
                maybeRect = r1.union(r2)
            } else {
                maybeRect = TableGeometry.clampedCreationRect(anchor: startNorm, current: rawEnd, existingTables: existingTables)
                    ?? TableGeometry.clampedCreationRect(anchor: startNorm, current: rawOrigin, existingTables: existingTables)
            }
        }
        // Final overlap safety check: if no valid non-overlapping area exists, skip creation.
        guard let rect = maybeRect,
              rect.width >= 0.015, rect.height >= 0.015,
              !existingTables.contains(where: { $0.bounds.intersects(rect) }) else {
            invalidateInk(bounds)
            updateHistoryButtons()
            updateHoverCursor()
            return
        }
        let table = TableGeometry.makeSingleCellTable(from: rect)
        let widthMM = TableGeometry.autoWidthMM(forNormalizedRect: table.bounds, pageWidth: pageFrame.width)
        let stroke = TableGeometry.makeStroke(table: table, widthMM: widthMM)

        let before = page.strokes
        page.strokes.append(stroke)
        rebuildStrokeIndex()
        select(.lasso)
        selectTable(stroke.id)
        commitSelectionMutation(before)
        pencilKitProjection.invalidateDecorations()
        updateHistoryButtons()
        updateHoverCursor()
    }

    func selectTable(_ id: UUID) {
        guard let stroke = indexedStroke(withID: id), stroke.isTable, let td = stroke.tableData else { return }
        if tool != .lasso || preparedTool != nil {
            select(.lasso)
        }
        selectedIDs = [id]
        selectionDirectShape = nil
        textSelectionMode = .none
        clippedHandleIndices = []
        selectionResize = true
        let b = td.bounds
        selectionPath = [
            CGPoint(x: b.minX, y: b.minY),
            CGPoint(x: b.maxX, y: b.minY),
            CGPoint(x: b.maxX, y: b.maxY),
            CGPoint(x: b.minX, y: b.maxY)
        ]
        updateSelectionOverlay()
        selectionOverlay.setNeedsDisplay()
    }

    func activePageTables() -> [InkStroke] {
        guard !tableIndices.isEmpty else { return [] }
        var result: [InkStroke] = []
        result.reserveCapacity(tableIndices.count)
        for idx in tableIndices where page.strokes.indices.contains(idx) && page.strokes[idx].isTable {
            result.append(page.strokes[idx])
        }
        return result
    }

    func hitTableLine(at screenPoint: CGPoint) -> UUID? {
        for idx in tableIndices.reversed() where page.strokes.indices.contains(idx) {
            let stroke = page.strokes[idx]
            guard stroke.isTable, let td = stroke.tableData else { continue }
            if TableGeometry.hitTestLine(screenPoint: screenPoint,
                                         table: td,
                                         pageFrame: pageFrame,
                                         tolerancePt: 13.0) {
                return stroke.id
            }
        }
        return nil
    }

    func hitTableResizeControl(at screenPoint: CGPoint,
                                       for table: TableData,
                                       reach: CGFloat = 22.0) -> TableResizeControlHit? {
        // V106 (#7): Check slid & normal green divider dots FIRST with generous grab reach
        // (extra +8pt when slid into the safe viewport!) so zoomed-in divider dots grab effortlessly!
        let dots = TableGeometry.dividerDots(for: table)
        var bestDot: Int?
        var bestDotDist = CGFloat.greatestFiniteMagnitude
        for (idx, dot) in dots.enumerated() {
            let info = selectionOverlay.screenPointInfo(for: dot, table: table)
            let dotReach = info.isSlid ? max(28.0, reach + 8.0) : max(21.0, reach)
            let d = hypot(info.point.x - screenPoint.x, info.point.y - screenPoint.y)
            if d <= dotReach && d < bestDotDist {
                bestDotDist = d
                bestDot = idx
            }
        }
        if let bestDot { return .dividerDot(bestDot) }

        let geom = TableGeometry.resizeBoxGeometry(for: table, pageFrame: pageFrame)
        let addReach = max(20.0, reach)
        if table.columnCount < TableGeometry.maxGridCount,
           hypot(screenPoint.x - geom.addColumnCenter.x,
                 screenPoint.y - geom.addColumnCenter.y) <= addReach {
            return .addColumn
        }
        if table.rowCount < TableGeometry.maxGridCount,
           hypot(screenPoint.x - geom.addRowCenter.x,
                 screenPoint.y - geom.addRowCenter.y) <= addReach {
            return .addRow
        }

        let box = geom.boxRect
        let boxHandles: [CGPoint] = [
            CGPoint(x: box.minX, y: box.minY), // 0: TL
            CGPoint(x: box.maxX, y: box.minY), // 1: TR
            CGPoint(x: box.maxX, y: box.maxY), // 2: BR
            CGPoint(x: box.minX, y: box.maxY), // 3: BL
            CGPoint(x: box.midX, y: box.minY), // 4: Top
            CGPoint(x: box.midX, y: box.maxY), // 5: Bottom
            CGPoint(x: box.minX, y: box.midY), // 6: Left
            CGPoint(x: box.maxX, y: box.midY)  // 7: Right
        ]
        var visibleBoxIndices = [0, 1, 2, 3]
        if box.width > 86 { visibleBoxIndices += [4, 5] }
        if box.height > 86 { visibleBoxIndices += [6, 7] }
        var bestHandle: Int?
        var bestHandleDist = reach + 2
        for idx in visibleBoxIndices {
            let pt = boxHandles[idx]
            let d = hypot(pt.x - screenPoint.x, pt.y - screenPoint.y)
            if d < bestHandleDist {
                bestHandleDist = d
                bestHandle = idx
            }
        }
        if let bestHandle { return .boxHandle(bestHandle) }
        return nil
    }

    func beginTableInteraction(_ touch: UITouch, at screenPoint: CGPoint) -> Bool {
        guard activeTableTouch == nil,
              let tableStroke = selectedTableStroke,
              let td = tableStroke.tableData else { return false }
        defer {
            if activeTableTouch != nil { updateGlobalPencilLock() }
        }

        let reach: CGFloat = isStylusTouch(touch) ? 18 : 22
        let isPencil = isStylusTouch(touch)

        // 1. Table Resize Mode controls: green `+` buttons, green divider dots, 4 corner + 4 edge handles.
        if selectionResize, let hit = hitTableResizeControl(at: screenPoint, for: td, reach: reach) {
            switch hit {
            case .addColumn:
                if let updated = TableGeometry.appendColumn(tableID: tableStroke.id, in: page.strokes) {
                    let before = page.strokes
                    page.strokes = updated
                    rebuildStrokeIndex()
                    refreshSelectedTablePath(tableID: tableStroke.id)
                    commitSelectionMutation(before)
                    pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                                     force: true, allowsHighResolutionRefresh: true)
                    pencilKitProjectionRevision = pencilKitModelRevision
                    pencilKitProjection.invalidateDecorations()
                    updateSelectionOverlay()
                    selectionOverlay.setNeedsDisplay()
                    interactionFeedback(selectionOverlay, pencil: isPencil)
                } else {
                    // V102 (#6): Show exact Pipette/Squeeze red speech-bubble warning anchored to the `+` button!
                    if let host = window {
                        let geom = TableGeometry.resizeBoxGeometry(for: td, pageFrame: pageFrame)
                        let btnRect = CGRect(x: geom.addColumnCenter.x - 14, y: geom.addColumnCenter.y - 14,
                                             width: 28, height: 28)
                        showRedWarningBubble(message: "Kein Platz für eine weitere Spalte!",
                                             fromRectInHost: convert(btnRect, to: host))
                    } else {
                        showTableBannerMessage("Kein Platz für eine weitere Spalte!")
                    }
                }
                if touch === activePencil {
                    activePencil = nil
                    updateHistoryButtons()
                }
                return true

            case .addRow:
                if let updated = TableGeometry.appendRow(tableID: tableStroke.id, in: page.strokes) {
                    let before = page.strokes
                    page.strokes = updated
                    rebuildStrokeIndex()
                    refreshSelectedTablePath(tableID: tableStroke.id)
                    commitSelectionMutation(before)
                    pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                                     force: true, allowsHighResolutionRefresh: true)
                    pencilKitProjectionRevision = pencilKitModelRevision
                    pencilKitProjection.invalidateDecorations()
                    updateSelectionOverlay()
                    selectionOverlay.setNeedsDisplay()
                    interactionFeedback(selectionOverlay, pencil: isPencil)
                } else {
                    // V102 (#6): Show exact Pipette/Squeeze red speech-bubble warning anchored to the `+` button!
                    if let host = window {
                        let geom = TableGeometry.resizeBoxGeometry(for: td, pageFrame: pageFrame)
                        let btnRect = CGRect(x: geom.addRowCenter.x - 14, y: geom.addRowCenter.y - 14,
                                             width: 28, height: 28)
                        showRedWarningBubble(message: "Kein Platz für eine weitere Zeile!",
                                             fromRectInHost: convert(btnRect, to: host))
                    } else {
                        showTableBannerMessage("Kein Platz für eine weitere Zeile!")
                    }
                }
                if touch === activePencil {
                    activePencil = nil
                    updateHistoryButtons()
                }
                return true

            case .dividerDot(let dotIdx):
                let dots = TableGeometry.dividerDots(for: td)
                guard dots.indices.contains(dotIdx) else { return false }
                let dot = dots[dotIdx]
                activeTableTouch = touch
                tableTouchDownScreen = screenPoint
                tableTouchMoved = false
                tablePendingDeleteAxis = nil
                tablePendingDeleteIndex = nil
                tableDeleteHapticActive = false
                tableDragSession = TableGeometry.beginDragSession(
                    tableID: tableStroke.id,
                    target: .dividerDot(dot),
                    startNormPoint: normalized(screenPoint),
                    strokes: page.strokes)
                selectionOverlay.activeTableDotIndex = dotIdx
                selectionOverlay.activeTableBoxHandleIndex = nil
                selectionOverlay.manipulating = true
                setSelectionBarVisible(false)
                selectionOverlay.setNeedsDisplay()
                return true

            case .boxHandle(let handleIdx):
                activeTableTouch = touch
                tableTouchDownScreen = screenPoint
                tableTouchMoved = false
                tablePendingDeleteAxis = nil
                tablePendingDeleteIndex = nil
                let target: TableResizeDragTarget = handleIdx < 4
                    ? .corner(handleIdx)
                    : .edge(handleIdx)
                tableDragSession = TableGeometry.beginDragSession(
                    tableID: tableStroke.id,
                    target: target,
                    startNormPoint: normalized(screenPoint),
                    strokes: page.strokes)
                selectionOverlay.activeTableBoxHandleIndex = handleIdx
                selectionOverlay.activeTableDotIndex = nil
                selectionOverlay.manipulating = true
                setSelectionBarVisible(false)
                selectionOverlay.setNeedsDisplay()
                return true
            }
        }

        // 2. V101 (#6c) / V102 (#5): In BOTH Resize Mode and Normal Lasso Mode, grabbing ANY
        // free area inside the table body, inside the drawn lasso loop, or on any table line drags/moves the table!
        let normPt = normalized(screenPoint)
        let inLassoLoop = !selectionResize && selectionPath.count >= 3 &&
            SelectionGeometry.containsRegion(normPt, polygon: selectionPath)
        let hitsMoveTarget = inLassoLoop || td.bounds.contains(normPt) ||
            TableGeometry.hitTestLine(screenPoint: screenPoint,
                                      table: td,
                                      pageFrame: pageFrame,
                                      tolerancePt: isPencil ? 14 : 16)
        if hitsMoveTarget {
            activeTableTouch = touch
            tableTouchDownScreen = screenPoint
            tableTouchMoved = false
            tablePendingDeleteAxis = nil
            tablePendingDeleteIndex = nil
            tableDragInitialSelectionPath = selectionPath
            tableDragInitialBounds = td.bounds
            tableDragSession = TableGeometry.beginDragSession(
                tableID: tableStroke.id,
                target: .moveLine,
                startNormPoint: normPt,
                strokes: page.strokes)
            selectionOverlay.activeTableBoxHandleIndex = nil
            selectionOverlay.activeTableDotIndex = nil
            selectionOverlay.manipulating = true
            // V100 (#12) & V101 (#6a): Always hide Lasso Bar while moving a table!
            setSelectionBarVisible(false)
            selectionOverlay.setNeedsDisplay()
            return true
        }
        return false
    }

    func updateTableInteraction(_ touch: UITouch) {
        guard var session = tableDragSession else { return }
        let loc = touch.location(in: self)
        let startingMove = !tableTouchMoved && hypot(loc.x - tableTouchDownScreen.x, loc.y - tableTouchDownScreen.y) >= 4
        if startingMove {
            tableTouchMoved = true
            // V101 (#6b): Hide any cell content strokes ONCE at drag start and draw them on
            // the live vector overlay at 120 FPS — ZERO mid-drag raster tile rebuilds!
            if !session.cellContents.isEmpty {
                let ids = Set(session.cellContents.keys)
                let cellStrokes = session.initialStrokes.filter { ids.contains($0.id) }
                tableDragStartCellDirtyRect = referenceDirtyRect(for: cellStrokes)
                tableMovedCellIDs = ids
                let dirtyList = tableDragStartCellDirtyRect.isNull ? nil : [tableDragStartCellDirtyRect]
                syncProjectionHiddenStrokeIDs(dirtyRects: dirtyList, allowsHighResolutionRefresh: true)
                syncActiveLiveOverlayLayers()
                updateLiveOverlayTipRectForCurrentState()
            }
        }
        guard tableTouchMoved else { return }

        let outcome = TableGeometry.evaluateDrag(session: &session, currentNormPoint: normalized(loc))
        tableDragSession = session
        tablePendingDeleteAxis = outcome.deleteAxis
        tablePendingDeleteIndex = outcome.deleteCellIndex
        let prevSuppress = suppressPencilKitModelSync
        suppressPencilKitModelSync = true
        page.strokes = outcome.updatedStrokes
        suppressPencilKitModelSync = prevSuppress
        pencilKitModelRevision &+= 1
        // V101 (#6b) / V174: Interactive vector-only + live-override table update (ZERO full-scene rebuilds!).
        pencilKitProjection.updateTablesOnly(page.strokes, revision: pencilKitModelRevision, interactive: true)
        pencilKitProjectionRevision = pencilKitModelRevision
        if !tableMovedCellIDs.isEmpty {
            updateLiveOverlayTipRectForCurrentState()
            pencilKitProjection.invalidateLiveInk()
        }

        if let td = indexedStroke(withID: session.tableID)?.tableData {
            if selectionResize || tableDragInitialSelectionPath.count < 3 {
                let b = td.bounds
                selectionPath = [
                    CGPoint(x: b.minX, y: b.minY),
                    CGPoint(x: b.maxX, y: b.minY),
                    CGPoint(x: b.maxX, y: b.maxY),
                    CGPoint(x: b.minX, y: b.maxY)
                ]
            } else {
                // V102 (#5): Translate the user's drawn lasso polygon cleanly with the table!
                let dx = td.bounds.minX - tableDragInitialBounds.minX
                let dy = td.bounds.minY - tableDragInitialBounds.minY
                selectionPath = tableDragInitialSelectionPath.map {
                    CGPoint(x: $0.x + dx, y: $0.y + dy)
                }
            }
            selectionOverlay.activeTableData = td
            selectionOverlay.tableDividerDots = TableGeometry.dividerDots(for: td)
            selectionOverlay.selectedPath = selectionPath
        }
        let isDeleting = outcome.deleteHighlightRect != nil
        var badgePt: CGPoint? = nil
        if let delRect = outcome.deleteHighlightRect {
            var pt = loc
            if outcome.deleteAxis == .vertical {
                let prevLineX = pageFrame.minX + delRect.minX * pageFrame.width
                pt.x = max(prevLineX, pt.x)
            } else if outcome.deleteAxis == .horizontal {
                let prevLineY = pageFrame.minY + delRect.minY * pageFrame.height
                pt.y = max(prevLineY, pt.y)
            }
            badgePt = pt
        }
        if isDeleting != tableDeleteHapticActive {
            tableDeleteHapticActive = isDeleting
            if #available(iOS 17.5, *) {
                canvasFeedback.alignmentOccurred(at: badgePt ?? loc)
            } else {
                legacyFeedback.selectionChanged()
            }
        }
        selectionOverlay.tableDeleteHighlightRect = outcome.deleteHighlightRect
        selectionOverlay.tableDeleteBadgeScreenPoint = badgePt
        setSelectionBarVisible(false)
        selectionOverlay.setNeedsDisplay()
    }

    func endTableInteraction(_ touch: UITouch, cancelled: Bool) {
        let wasMoved = tableTouchMoved
        let session = tableDragSession
        let deleteAxis = tablePendingDeleteAxis
        let deleteIdx = tablePendingDeleteIndex
        let hadMovedCells = !tableMovedCellIDs.isEmpty
        let movedCellIDsSnapshot = tableMovedCellIDs
        let startCellDirty = tableDragStartCellDirtyRect

        activeTableTouch = nil
        tableDragSession = nil
        tablePendingDeleteAxis = nil
        tablePendingDeleteIndex = nil
        tableDeleteHapticActive = false
        tableMovedCellIDs.removeAll()
        tableDragStartCellDirtyRect = .null
        selectionOverlay.activeTableBoxHandleIndex = nil
        selectionOverlay.activeTableDotIndex = nil
        selectionOverlay.tableDeleteHighlightRect = nil
        selectionOverlay.tableDeleteBadgeScreenPoint = nil
        selectionOverlay.manipulating = false

        if let session {
            if cancelled {
                page.strokes = session.initialStrokes
                rebuildStrokeIndex()
                refreshSelectedTablePath(tableID: session.tableID)
                pencilKitModelRevision &+= 1
                if hadMovedCells {
                    let dirty = startCellDirty.isNull ? nil : [startCellDirty]
                    pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                                     force: true, dirtyRects: dirty,
                                                     preserveUnaffectedTiles: dirty != nil,
                                                     allowsHighResolutionRefresh: true,
                                                     clearHiddenStrokeIDs: true)
                } else {
                    pencilKitProjection.updateTablesOnly(page.strokes, revision: pencilKitModelRevision)
                }
                pencilKitProjectionRevision = pencilKitModelRevision
            } else if let axis = deleteAxis, let targetIdx = deleteIdx {
                // Commit drag-to-delete column/row (and its cell contents)!
                let deleted: [InkStroke]?
                switch axis {
                case .vertical:
                    deleted = TableGeometry.deleteColumn(at: targetIdx, session: session)
                case .horizontal:
                    deleted = TableGeometry.deleteRow(at: targetIdx, session: session)
                }
                if let deleted {
                    page.strokes = deleted
                    rebuildStrokeIndex()
                    refreshSelectedTablePath(tableID: session.tableID)
                    commitSelectionMutation(session.initialStrokes, rasterAlreadyUpdated: true)
                    var dirtyRects: [CGRect] = []
                    if !startCellDirty.isNull && !startCellDirty.isEmpty { dirtyRects.append(startCellDirty) }
                    let finalCells = page.strokes.filter { movedCellIDsSnapshot.contains($0.id) }
                    let endDirty = referenceDirtyRect(for: finalCells)
                    if !endDirty.isNull && !endDirty.isEmpty { dirtyRects.append(endDirty) }
                    if hadMovedCells {
                        let targetRev = pencilKitModelRevision
                        for stroke in finalCells {
                            pendingHandoffStrokes.append((stroke: stroke, layer: 3, revision: targetRev))
                        }
                    }
                    pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                                     force: true,
                                                     dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                                                     preserveUnaffectedTiles: !dirtyRects.isEmpty,
                                                     allowsHighResolutionRefresh: true,
                                                     clearHiddenStrokeIDs: hadMovedCells)
                    pencilKitProjectionRevision = pencilKitModelRevision
                }
            } else if wasMoved {
                rebuildStrokeIndex()
                refreshSelectedTablePath(tableID: session.tableID)
                commitSelectionMutation(session.initialStrokes, rasterAlreadyUpdated: true)
                if hadMovedCells {
                    let finalCells = page.strokes.filter { movedCellIDsSnapshot.contains($0.id) }
                    var dirtyRects: [CGRect] = []
                    if !startCellDirty.isNull && !startCellDirty.isEmpty { dirtyRects.append(startCellDirty) }
                    let endDirty = referenceDirtyRect(for: finalCells)
                    if !endDirty.isNull && !endDirty.isEmpty { dirtyRects.append(endDirty) }
                    let targetRev = pencilKitModelRevision
                    for stroke in finalCells {
                        pendingHandoffStrokes.append((stroke: stroke, layer: 3, revision: targetRev))
                    }
                    pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                                                     force: true,
                                                     dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                                                     preserveUnaffectedTiles: !dirtyRects.isEmpty,
                                                     allowsHighResolutionRefresh: true,
                                                     clearHiddenStrokeIDs: true)
                } else {
                    pencilKitProjection.updateTablesOnly(page.strokes, revision: pencilKitModelRevision)
                }
                pencilKitProjectionRevision = pencilKitModelRevision
            }
        }
        syncActiveLiveOverlayLayers()
        if isMetalEngineActive && wasMoved {
            syncMetalInteractiveStateAndRender()
        }
        if !desiredLiveOverlayLayers().isEmpty {
            updateLiveOverlayTipRectForCurrentState()
            pencilKitProjection.invalidateLiveInk()
        }
        tableDragInitialSelectionPath.removeAll()
        updateSelectionOverlay()
        selectionOverlay.setNeedsDisplay()

        // V170 (#12): Tapping an interior divider in Table Resize mode offers combining two
        // adjacent unmerged cells (with live dimmed-divider preview) or restoring a removed line.
        if !cancelled && !wasMoved, selectionResize, let session, session.target == .moveLine,
           let tableStroke = indexedStroke(withID: session.tableID),
           let td = tableStroke.tableData,
           let hit = TableGeometry.hitTestInteriorDivider(
                screenPoint: tableTouchDownScreen,
                table: td,
                pageFrame: pageFrame,
                tolerancePt: isStylusTouch(touch) ? 13.0 : 16.0) {
            if hit.isRemoved || td.canCombineDivider(hit.divider) {
                interactionFeedback(selectionOverlay, pencil: isStylusTouch(touch))
                promptTableDividerAction(tableID: session.tableID,
                                         divider: hit.divider,
                                         isRemoved: hit.isRemoved,
                                         anchorPoint: hit.screenAnchor)
            }
        }
    }

    func clearActiveTableDimmedDividerIfNeeded() {
        var didChange = false
        for idx in page.strokes.indices {
            if page.strokes[idx].isTable, page.strokes[idx].tableData?.dimmedDivider != nil {
                page.strokes[idx].tableData?.dimmedDivider = nil
                didChange = true
            }
        }
        if didChange {
            pencilKitModelRevision &+= 1
            pencilKitProjection.updateTablesOnly(page.strokes, revision: pencilKitModelRevision)
            pencilKitProjectionRevision = pencilKitModelRevision
        }
    }

    func promptTableDividerAction(tableID: UUID,
                                          divider: TableRemovedDivider,
                                          isRemoved: Bool,
                                          anchorPoint: CGPoint) {
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closeArrowheadBar(animated: false)

        if let idx = indexOfStroke(withID: tableID) {
            page.strokes[idx].tableData?.dimmedDivider = divider
            pencilKitModelRevision &+= 1
            pencilKitProjection.updateTablesOnly(page.strokes, revision: pencilKitModelRevision)
            pencilKitProjectionRevision = pencilKitModelRevision
        }

        let prompt = isRemoved
            ? "Möchtest du die Linie wiederherstellen?"
            : "Möchtest du die zwei angrenzenden Felder kombinieren?"
        let panel = TableDividerActionPopoverViewController(promptText: prompt)
        panel.onFeedback = { [weak self] view, wasPencil in
            self?.selectionActionFeedback(view, pencil: wasPencil)
        }
        panel.onCancel = { [weak self] in
            self?.clearActiveTableDimmedDividerIfNeeded()
        }
        panel.onConfirm = { [weak self] in
            guard let self else { return }
            self.clearActiveTableDimmedDividerIfNeeded()
            guard let idx = self.indexOfStroke(withID: tableID),
                  var td = self.page.strokes[idx].tableData else { return }
            let before = self.page.strokes
            if isRemoved {
                td.removedDividers.removeAll { $0 == divider }
            } else if td.canCombineDivider(divider) {
                td.removedDividers.append(divider)
            }
            td.dimmedDivider = nil
            self.page.strokes[idx].tableData = td
            self.commitSelectionMutation(before)
            self.pencilKitProjection.setCommitted(self.page.strokes, revision: self.pencilKitModelRevision,
                                                  force: true, allowsHighResolutionRefresh: true)
            self.pencilKitProjectionRevision = self.pencilKitModelRevision
            self.updateSelectionOverlay()
            self.selectionOverlay.setNeedsDisplay()
        }
        showPenPanel(panel, from: selectionOverlay, forSelection: true,
                     anchorPointInSelf: anchorPoint)
    }

    func refreshSelectedTablePath(tableID: UUID) {
        guard let td = indexedStroke(withID: tableID)?.tableData else { return }
        if !selectionResize && tableDragInitialSelectionPath.count >= 3 {
            // V102 (#5): Preserve the drawn Normal-Lasso polygon shape when moving a table.
            let dx = td.bounds.minX - tableDragInitialBounds.minX
            let dy = td.bounds.minY - tableDragInitialBounds.minY
            selectionPath = tableDragInitialSelectionPath.map {
                CGPoint(x: $0.x + dx, y: $0.y + dy)
            }
            return
        }
        let b = td.bounds
        selectionPath = [
            CGPoint(x: b.minX, y: b.minY),
            CGPoint(x: b.maxX, y: b.minY),
            CGPoint(x: b.maxX, y: b.maxY),
            CGPoint(x: b.minX, y: b.maxY)
        ]
    }

    func layoutTableOverflowBanner() {
        let maxW = min(560, bounds.width - 32)
        let padX: CGFloat = 18
        let font = tableOverflowBanner.font ?? AppTheme.futuraDemi(14)
        let textRect = ((tableOverflowBanner.text ?? "") as NSString).boundingRect(
            with: CGSize(width: max(80, maxW - padX * 2), height: 80),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil)
        let bannerW = min(maxW, ceil(textRect.width) + padX * 2)
        let bannerH = max(44, ceil(textRect.height) + 18)
        let bottomY = bounds.height - max(safeAreaInsets.bottom, 16) - bannerH - 12
        tableOverflowBanner.frame = CGRect(
            x: workspaceMidX - bannerW * 0.5,
            y: bottomY,
            width: bannerW,
            height: bannerH)
    }

    func showTableBannerMessage(_ message: String) {
        tableOverflowBanner.text = message
        layoutTableOverflowBanner()
        bringSubviewToFront(tableOverflowBanner)
        bringSubviewToFront(hoverOverlay)
        tableOverflowBanner.isHidden = false
        tableOverflowBanner.transform = CGAffineTransform(translationX: 0, y: 16)
        UIView.animate(withDuration: 0.22, delay: 0,
                       usingSpringWithDamping: 0.85, initialSpringVelocity: 0.2,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.tableOverflowBanner.alpha = 1
            self.tableOverflowBanner.transform = .identity
        }
        tableOverflowTimer?.invalidate()
        tableOverflowTimer = Timer.scheduledTimer(withTimeInterval: 3.6, repeats: false) { [weak self] _ in
            guard let self else { return }
            UIView.animate(withDuration: 0.22, animations: {
                self.tableOverflowBanner.alpha = 0
                self.tableOverflowBanner.transform = CGAffineTransform(translationX: 0, y: 12)
            }, completion: { _ in
                if self.tableOverflowBanner.alpha < 0.05 {
                    self.tableOverflowBanner.isHidden = true
                    self.tableOverflowBanner.transform = .identity
                }
            })
        }
    }

    // MARK: - V100 (#13) & V101 (#8): Zeitmesser (Timer & Stopwatch) Floating Bar & Settings Popover

    func refreshBar2UtilityActiveIcons() {
        for (kind, button) in bar2UtilityButtons {
            if kind == .timer {
                let iconName = isTimerBarVisible ? "G12TimerColor" : kind.blackIcon
                button.setArtwork(UIImage(named: iconName, in: .module, compatibleWith: nil))
                if isTimerBarVisible { button.isPencilHovered = false }
            } else if kind == .ruler {
                let iconName = isRulerVisible ? "G12RulerColor" : kind.blackIcon
                button.setArtwork(UIImage(named: iconName, in: .module, compatibleWith: nil))
                if isRulerVisible { button.isPencilHovered = false }
            } else if kind == .zoomView {
                let base = UIImage(named: kind.blackIcon, in: .module, compatibleWith: nil)
                if isZoomViewActive, let base {
                    let green = base.withTintColor(AppTheme.penSelection, renderingMode: .alwaysOriginal)
                    button.setArtwork(green)
                    button.isPencilHovered = false
                } else {
                    button.setArtwork(base)
                }
            }
        }
    }

    func toggleTimerBar(animated: Bool) {
        // V104 (#15): Toggling Timer closes any unrelated open popover/window (e.g. Lasso settings).
        if !(penPanel is TimerSettingsPopoverViewController) {
            dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
        }
        setTimerBarVisible(!isTimerBarVisible, animated: animated)
    }

    func setTimerBarVisible(_ visible: Bool, animated: Bool) {
        guard isTimerBarVisible != visible else { return }
        isTimerBarVisible = visible
        // V105 (#26): Persist Timer active visibility across app relaunches.
        UserDefaults.standard.set(visible, forKey: "goodnotes.timerBarVisible")
        // V105 (#11): Honor user's optional "Pausieren, wenn das Zeitmesser Tool deaktiviert wird" setting.
        if !visible {
            TimerEngine.shared.handleToolDeactivated()
        }
        squeezeRing.isTimerActive = visible
        refreshBar2UtilityActiveIcons()
        syncBar2CustomToolbarState(animated: animated)
        if !visible && (penPanel is TimerSettingsPopoverViewController) {
            closePenPanel(animated: true)
        }
        let targetFrame = canonicalTimerBarFrame()
        let hiddenFrame = CGRect(x: bounds.width + 16, y: targetFrame.minY,
                                 width: targetFrame.width, height: targetFrame.height)
        if visible {
            timerBar.isHidden = false
            // V101 (#8): Always keep timerBar strictly BELOW barContainer so its slide-in
            // emerges cleanly from BEHIND Bar 2's curved right corner!
            insertSubview(timerBar, belowSubview: barContainer)
            bringSubviewToFront(penBubble)
            bringSubviewToFront(hoverOverlay)
            if animated {
                animatingTimerBar = true
                timerBar.frame = hiddenFrame
                timerBar.alpha = 0.2
                UIView.animate(withDuration: 0.30, delay: 0,
                               usingSpringWithDamping: 0.84, initialSpringVelocity: 0.2,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.timerBar.frame = targetFrame
                    self.timerBar.alpha = 1
                    self.timerSelectedTile.alpha = 1
                } completion: { _ in
                    self.animatingTimerBar = false
                }
            } else {
                timerBar.frame = targetFrame
                timerBar.alpha = 1
                timerSelectedTile.alpha = 1
            }
        } else {
            if animated {
                animatingTimerBar = true
                UIView.animate(withDuration: 0.24, delay: 0,
                               options: [.beginFromCurrentState, .curveEaseIn, .allowUserInteraction]) {
                    self.timerBar.frame = hiddenFrame
                    self.timerBar.alpha = 0
                    self.timerSelectedTile.alpha = 0
                } completion: { _ in
                    self.animatingTimerBar = false
                    if !self.isTimerBarVisible {
                        self.timerBar.isHidden = true
                    }
                }
            } else {
                timerBar.isHidden = true
                timerBar.alpha = 0
                timerSelectedTile.alpha = 0
            }
        }
        updateHoverCursor()
    }

    // MARK: - V101 (#13): Lineal (Physical A5 Screen-Sticky Ruler)

    func toggleRuler(animated: Bool) {
        // V104 (#15): Activating/toggling Ruler reliably closes any open popover/window.
        dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
        setRulerVisible(!isRulerVisible, animated: animated)
    }

    func setRulerVisible(_ visible: Bool, animated: Bool) {
        guard isRulerVisible != visible else { return }
        // V104 (#16): Ruler and Zoom View Mode are mutually exclusive!
        if visible && isZoomViewActive {
            setZoomViewActive(false, animated: animated)
        }
        isRulerVisible = visible
        activeRulerGuide = nil
        squeezeRing.isRulerActive = visible
        refreshBar2UtilityActiveIcons()
        syncBar2CustomToolbarState(animated: animated)
        syncRulerOverlayGeometry()
        if visible {
            rulerOverlay.resetToDefaultSpawn(in: canvasRect)
            rulerOverlay.isHidden = false
            insertSubview(rulerOverlay, aboveSubview: laserOverlay)
            // V105 (#15): Keep Selection Bar floating ABOVE both Ruler & Zoom View Panel!
            if selectionBar.superview === self {
                insertSubview(selectionBar, aboveSubview: zoomViewPanel)
            }
            if animated {
                rulerOverlay.alpha = 0
                UIView.animate(withDuration: 0.22, delay: 0,
                               options: [.beginFromCurrentState, .curveEaseOut, .allowUserInteraction]) {
                    self.rulerOverlay.alpha = 1
                    self.rulerSelectedTile.alpha = 1
                }
            } else {
                rulerOverlay.alpha = 1
                rulerSelectedTile.alpha = 1
            }
        } else {
            rulerOverlay.cancelSlideAnimation()
            rulerOverlay.isRotating = false
            if animated {
                UIView.animate(withDuration: 0.18, delay: 0,
                               options: [.beginFromCurrentState, .curveEaseIn, .allowUserInteraction]) {
                    self.rulerOverlay.alpha = 0
                    self.rulerSelectedTile.alpha = 0
                } completion: { _ in
                    if !self.isRulerVisible {
                        self.rulerOverlay.isHidden = true
                    }
                }
            } else {
                rulerOverlay.isHidden = true
                rulerOverlay.alpha = 0
                rulerSelectedTile.alpha = 0
            }
        }
        updateHoverCursor()
    }

    func updateRulerTilePress() {
        guard let rulerBtn = bar2UtilityButtons.first(where: { $0.0 == .ruler })?.1 else { return }
        let pressed = rulerBtn.isHighlighted && isRulerVisible
        UIView.animate(withDuration: pressed ? 0.08 : 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.rulerSelectedTile.transform = pressed ? CGAffineTransform(scaleX: 0.90, y: 0.90) : .identity
        }
    }

    func syncRulerOverlayGeometry() {
        let paperRect = presentationAwarePageFrame()
        rulerOverlay.frame = bounds
        rulerOverlay.visibleCanvasRect = canvasRect
        if paperRect.width > 1 {
            // A5 paper physical width = 14.8 cm!
            rulerOverlay.pointsPerCm = max(4.0, paperRect.width / 14.8)
        }
        if isRulerVisible && !rulerOverlay.isRotating {
            rulerOverlay.originInHost = rulerOverlay.clampedOrigin(rulerOverlay.originInHost)
        }
    }

}
