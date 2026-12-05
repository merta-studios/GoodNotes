import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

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

    func scaledMenuAsset(_ name: String, fallbackSymbol: String, size: CGFloat = 22) -> UIImage? {
        if let raw = UIImage(named: name, in: .module, compatibleWith: traitCollection) {
            return UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
                raw.draw(in: CGRect(x: 0, y: 0, width: size, height: size))
            }.withRenderingMode(.alwaysOriginal)
        }
        return UIImage(systemName: fallbackSymbol)
    }

    func canInsertImageFromClipboard() -> Bool {
        let pb = UIPasteboard.general
        let items = pb.items
        guard items.count == 1, pb.itemProviders.count <= 1 else { return false }
        let item = items[0]
        if Self.clipboardItemHasVideo(item) || Self.clipboardItemHasGIF(item) || item[UTType.pdf.identifier] != nil {
            return false
        }
        return Self.extractStaticImage(from: item) != nil || pb.image != nil
    }

    func refreshImageAddMenu() {
        let deferred = UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else {
                completion([])
                return
            }
            var actions: [UIAction] = [
                UIAction(title: "Fotos",
                         image: self.scaledMenuAsset("B03ImageGreen", fallbackSymbol: "photo.on.rectangle")) { [weak self] _ in
                    self?.openSystemPhotoPicker()
                },
                UIAction(title: "Kamera",
                         image: self.scaledMenuAsset("B03CameraGreen", fallbackSymbol: "camera")) { [weak self] _ in
                    self?.openSystemCamera()
                },
                UIAction(title: "Dokument scannen",
                         image: self.scaledMenuAsset("B03ScanDocumentGreen", fallbackSymbol: "doc.viewfinder")) { [weak self] _ in
                    self?.openDocumentScanner()
                },
                UIAction(title: "Dateien",
                         image: self.scaledMenuAsset("B03FileGreen", fallbackSymbol: "folder")) { [weak self] _ in
                    self?.openFilesImagePicker()
                },
                UIAction(title: "Zwischenablage",
                         image: self.scaledMenuAsset("B01Paste", fallbackSymbol: "doc.on.clipboard"),
                         attributes: self.canInsertImageFromClipboard() ? [] : [.disabled]) { [weak self] _ in
                    self?.insertImageFromClipboard()
                }
            ]
            #if canImport(ImagePlayground)
            if #available(iOS 18.2, *), ImagePlaygroundViewController.isAvailable {
                let icon = self.scaledMenuAsset("B03AIImagePlaygroundGreen", fallbackSymbol: "sparkles")
                actions.append(UIAction(title: "Playground", image: icon) { [weak self] _ in
                    self?.openImagePlayground()
                })
            }
            #endif
            completion(actions)
        }
        preparedPanelAdd.menu = UIMenu(title: "", children: [deferred])
        preparedPanelAdd.showsMenuAsPrimaryAction = true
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
            guard let self else { return }
            if wasPencil, #available(iOS 17.5, *) {
                let pt = self.squeezeRing.convert(CGPoint(x: self.squeezeRing.bounds.midX,
                                                          y: self.squeezeRing.bounds.midY), to: self)
                self.canvasFeedback.alignmentOccurred(at: pt)
            } else {
                self.legacyFeedback.selectionChanged()
            }
            switch squeezeTool {
            case .lasso:
                self.select(.lasso, pencilGesture: wasPencil)
            case .mainPen:
                self.select(.fineliner, pencilGesture: wasPencil)
            case .highlighter:
                self.select(.highlighter, pencilGesture: wasPencil)
            case .pencil:
                self.select(.pencil, pencilGesture: wasPencil)
            case .tape:
                self.select(.tape, pencilGesture: wasPencil)
            case .drawShape:
                self.select(.drawShape, pencilGesture: wasPencil)
            case .eraser:
                self.select(.eraser, pencilGesture: wasPencil)
            case .text:
                self.activatePreparedFromSqueeze(.text)
            case .stickers:
                self.activatePreparedFromSqueeze(.stickers)
                self.hideSqueezeRing()
            case .images:
                self.activatePreparedFromSqueeze(.images)
                self.hideSqueezeRing()
            case .table:
                self.activatePreparedFromSqueeze(.table)
            case .zoomView:
                self.toggleZoomView(animated: true)
            case .ruler:
                self.toggleRuler(animated: true)
            case .timer:
                self.toggleTimerBar(animated: true)
            case .forms:
                self.activatePreparedFromSqueeze(.forms)
            case .note:
                self.activatePreparedFromSqueeze(.note)
            case .laser:
                self.activatePreparedFromSqueeze(.laser)
            }
            self.syncSqueezeRingState()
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
