import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

extension NotebookView {
    func setupFloatingAndDocks() {
        // Retain the stored subordinate tool: the initial main-pen selection
        // must not overwrite it before the first eraser/double-tap.
        penDock.mainKind = penSettings.options(.main).activeKind
        penDock.display(activePenFamily, options: penSettings.options(activePenFamily))
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        contentMode = .redraw

        barContainer.isUserInteractionEnabled = true
        upperBar.isUserInteractionEnabled = false // Rounded seam must never block tool taps.
        upperShape.fillColor = UIColor(red: 0.14, green: 0.35, blue: 0.24, alpha: 1).cgColor
        lowerShape.fillColor = UIColor(red: 0.62, green: 0.79, blue: 0.65, alpha: 1).cgColor
        upperBar.layer.addSublayer(upperShape)
        lowerBar.layer.addSublayer(lowerShape)
        addSubview(barContainer)
        floatingBar.backgroundColor = AppTheme.surface
        floatingBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        floatingBar.layer.borderWidth = 1
        floatingBar.layer.shadowColor = UIColor.black.cgColor
        floatingBar.layer.shadowOpacity = 0.20
        floatingBar.layer.shadowRadius = 12
        floatingBar.layer.shadowOffset = CGSize(width: 0, height: 5)
        floatingBar.isUserInteractionEnabled = true
        floatingBar.accessibilityLabel = "Werkzeugleiste ziehen und andocken"
        floatingBar.layer.masksToBounds = false
        // V103 (#10): Internal scroll view lets side-docked Bar 3 scroll vertically when window
        // height is too tight, while leaving horizontal/standard docks flush and unclipped.
        floatingBarScroll.backgroundColor = .clear
        floatingBarScroll.showsHorizontalScrollIndicator = false
        floatingBarScroll.showsVerticalScrollIndicator = false
        floatingBarScroll.alwaysBounceHorizontal = false
        floatingBarScroll.alwaysBounceVertical = false
        floatingBarScroll.delaysContentTouches = false
        floatingBarScroll.canCancelContentTouches = true
        floatingBarScroll.clipsToBounds = true
        floatingBarScroll.isScrollEnabled = false
        floatingBarScroll.layer.cornerRadius = 12
        floatingBar.addSubview(floatingBarScroll)
        // Clip only the three rings; the dock shadow must remain outside.
        eraserSizesClip.clipsToBounds = true
        floatingBarScroll.addSubview(eraserSizesClip)
        modeButton.addTarget(self, action: #selector(openModes), for: .touchUpInside)
        modeButton.display(eraserMode)
        floatingBarScroll.addSubview(modeButton)
        let controlImage = UIImage(named: "EraserControls", in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        controlsButton.setImage(controlImage, for: .normal)
        controlsButton.imageView?.contentMode = .scaleAspectFit
        controlsButton.accessibilityLabel = "Erweiterte Einstellungen"
        controlsButton.addTarget(self, action: #selector(openControls), for: .touchUpInside)
        floatingBarScroll.addSubview(controlsButton)
        for sizeButton in sizeButtons {
            sizeButton.isSelectedSize = sizeButton.index == eraserSizeIndex
            sizeButton.addTarget(self, action: #selector(selectEraserSize(_:)), for: .touchUpInside)
            eraserSizesClip.addSubview(sizeButton)
        }
        floatingIcon.contentMode = .scaleAspectFit
        floatingIcon.isUserInteractionEnabled = false
        floatingIcon.isHidden = true
        floatingBar.addSubview(floatingIcon)
        floatingBarScroll.addSubview(penDock)
        floatingBarScroll.addSubview(noteDock)
        floatingBarScroll.addSubview(textDock)
        floatingBarScroll.addSubview(formsDock)
        noteDock.onSelect = { [weak self] _, pencil in
            guard let self else { return }
            self.interactionFeedback(self.noteDock, pencil: pencil)
            self.syncSqueezeRingState()
        }
        textDock.onSelectControl = { [weak self] control, source, fromPencil in
            self?.handleTextDockControl(control, from: source, fromPencil: fromPencil)
        }
        formsDock.onSelectSubTool = { [weak self] subTool, source, fromPencil in
            guard let self, self.activePencil == nil else { return }
            self.buttonFeedback(source, wasPencil: fromPencil)
            // V96 (#12): Any Bar 3 action closes open Forms popovers immediately.
            if self.penPanel != nil { self.closePenPanel(animated: true) }
            if self.openPopover != nil { self.closePopover(animated: true) }
            guard FormsToolPreferences.shared.selectedSubTool != subTool else { return }
            FormsToolPreferences.shared.selectedSubTool = subTool
            self.formsDock.display(subTool: subTool,
                                   colorHex: FormsToolPreferences.shared.colorHex,
                                   animated: true)
            self.syncSqueezeRingState()
        }
        formsDock.onThickness = { [weak self] source, fromPencil in
            guard let self, self.activePencil == nil else { return }
            self.openFormsStrokeSettings(from: source, fromPencil: fromPencil)
        }
        formsDock.onColor = { [weak self] source, fromPencil in
            guard let self, self.activePencil == nil else { return }
            self.openFormsColorPicker(from: source, fromPencil: fromPencil)
        }
        formsDock.display(subTool: FormsToolPreferences.shared.selectedSubTool,
                          colorHex: FormsToolPreferences.shared.colorHex,
                          animated: false)
        configureTextEditorOverlay()
        configurePenDock()
        // The custom recognizer does not cancel a button tap on minor Pencil
        // slip: it only begins after a real 32-point drag.
        let dockHold = DockDragRecognizer(target: self, action: #selector(dragFloating(_:)))
        dockHold.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                      NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        // V104 (#6): Strict mutual exclusion between Bar 3 scrolling & perpendicular undock!
        // Dragging vertically inside a low-height side-docked Bar 3 strictly scrolls ONLY;
        // dragging horizontally off the side-docked bar strictly undocks ONLY (even from colors!).
        dockHold.scrollAxisForStart = { [weak self] windowPoint in
            guard let self else { return .none }
            self.floatingBarScrollStartOffset = self.floatingBarScroll.contentOffset
            self.penColorsScrollStartOffset = self.penDock.colorsScroll.contentOffset
            let isSide = (self.floatingDock == .left || self.floatingDock == .right)
            if isSide && self.floatingBarScroll.isScrollEnabled {
                return .vertical
            }
            if !self.penDock.isHidden &&
               self.penDock.colorsScroll.contentSize.width > self.penDock.colorsScroll.bounds.width + 1 {
                let ptInColors = self.penDock.colorsScroll.convert(windowPoint, from: nil)
                if self.penDock.colorsScroll.bounds.contains(ptInColors) {
                    return isSide ? .vertical : .horizontal
                }
            }
            return .none
        }
        dockHold.shouldAbortDrag = { [weak self] in
            guard let self else { return true }
            return self.penDock.isReorderingColors
        }
        dockHold.onDidBeginDrag = { [weak self] in
            guard let self else { return }
            if self.floatingBarScroll.panGestureRecognizer.state == .began ||
               self.floatingBarScroll.panGestureRecognizer.state == .changed {
                self.floatingBarScroll.panGestureRecognizer.isEnabled = false
                self.floatingBarScroll.panGestureRecognizer.isEnabled = true
                self.floatingBarScroll.setContentOffset(self.floatingBarScrollStartOffset, animated: false)
            }
            if self.penDock.colorsScroll.panGestureRecognizer.state == .began ||
               self.penDock.colorsScroll.panGestureRecognizer.state == .changed {
                self.penDock.colorsScroll.panGestureRecognizer.isEnabled = false
                self.penDock.colorsScroll.panGestureRecognizer.isEnabled = true
                self.penDock.colorsScroll.setContentOffset(self.penColorsScrollStartOffset, animated: false)
            }
        }
        floatingBar.addGestureRecognizer(dockHold)
        dockHold.delegate = self
        dockHoldRecognizer = dockHold
        // The green bars cover the dock as it exits/enters the top edge.
        insertSubview(floatingBar, belowSubview: barContainer)
        // V102 (#15): Unified white sticky top bar matching Bar 2's outward-curved edge
        // used when narrow multitasking widths would make Bar 3 touch the Undo/Redo bar.
        compactStickyBar3.isHidden = true
        compactStickyBar3.backgroundColor = .clear
        compactStickyShape.fillColor = AppTheme.surface.resolvedColor(with: traitCollection).cgColor
        compactStickyShape.shadowColor = UIColor.black.cgColor
        compactStickyShape.shadowOpacity = 0.14
        compactStickyShape.shadowRadius = 8
        compactStickyShape.shadowOffset = CGSize(width: 0, height: 3)
        compactStickyBorder.fillColor = UIColor.clear.cgColor
        compactStickyBorder.strokeColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        compactStickyBorder.lineWidth = 1
        compactStickyBar3.layer.addSublayer(compactStickyShape)
        compactStickyBar3.layer.addSublayer(compactStickyBorder)
        compactStickyScroll.backgroundColor = .clear
        compactStickyScroll.showsHorizontalScrollIndicator = false
        compactStickyScroll.showsVerticalScrollIndicator = false
        compactStickyScroll.alwaysBounceHorizontal = true
        compactStickyScroll.delaysContentTouches = false
        compactStickyScroll.canCancelContentTouches = true
        compactStickyScroll.clipsToBounds = false
        compactStickyScroll.delegate = self
        compactStickyScrollMask.fillColor = UIColor.black.cgColor
        compactStickyScroll.layer.mask = compactStickyScrollMask
        compactStickyBar3.addSubview(compactStickyScroll)
        compactStickyBar3.scrollView = compactStickyScroll
        compactStickyDivider.backgroundColor = AppTheme.border
        compactStickyDivider.isUserInteractionEnabled = false
        compactStickyScroll.addSubview(compactStickyDivider)
        insertSubview(compactStickyBar3, belowSubview: barContainer)
        historyBar.backgroundColor = AppTheme.surface
        historyBar.layer.borderColor = floatingBar.layer.borderColor
        historyBar.layer.borderWidth = 1
        historyBar.layer.cornerRadius = 12
        historyBar.layer.shadowColor = UIColor.black.cgColor
        historyBar.layer.shadowOpacity = 0.17
        historyBar.layer.shadowRadius = 10
        historyBar.layer.shadowOffset = CGSize(width: 0, height: 4)
        historyBar.isAccessibilityElement = false
        addSubview(historyBar)
        configureHistoryButton(undoButton, image: "Undo", label: "Rückgängig",
                               action: #selector(undoAction))
        configureHistoryButton(redoButton, image: "Redo", label: "Wiederholen",
                               action: #selector(redoAction))
        historyBar.addSubview(undoButton)
        historyBar.addSubview(redoButton)
        updateHistoryButtons()
        let scrub = HistoryScrubRecognizer(target: self, action: #selector(scrubUndo(_:)))
        historyBar.addGestureRecognizer(scrub)
        historyScrubRecognizer = scrub
        undoTimeline.isUserInteractionEnabled = false
        undoTimeline.isHidden = true
        historyBar.insertSubview(undoTimeline, at: 0)
        sheetBackdropView.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        sheetBackdropView.alpha = 0
        sheetBackdropView.isHidden = true
        sheetBackdropView.isUserInteractionEnabled = false
        sheetBackdropView.addGestureRecognizer(
            UITapGestureRecognizer(target: self, action: #selector(handleSheetBackdropTap)))
        addSubview(sheetBackdropView)
    }

    func setupPopoversAndBar2Chrome() {
        configurePopover()
        popover.onSheetDismiss = { [weak self] in self?.closePopover(animated: true) }
        popover.onSheetDragProgress = { [weak self] p in self?.updateSheetBackdropDragProgress(p) }
        penBubble.clipsContentToBody = true
        penBubble.isHidden = true
        penBubble.onSheetDismiss = { [weak self] in self?.closePenPanel(animated: true) }
        penBubble.onSheetDragProgress = { [weak self] p in self?.updateSheetBackdropDragProgress(p) }
        addSubview(penBubble)
        preparedPanel.onSheetDismiss = { [weak self] in self?.closePreparedPanel(restoreTool: true) }
        preparedPanel.onSheetDragProgress = { [weak self] p in self?.updateSheetBackdropDragProgress(p) }
        arrowheadSheetBubble.isBottomSheet = true
        arrowheadSheetBubble.isHidden = true
        arrowheadSheetBubble.onSheetDismiss = { [weak self] in self?.closeArrowheadBar(animated: true) }
        arrowheadSheetBubble.onSheetDragProgress = { [weak self] p in self?.updateSheetBackdropDragProgress(p) }
        addSubview(arrowheadSheetBubble)
        sidebarSheetBubble.isBottomSheet = true
        sidebarSheetBubble.isHidden = true
        sidebarSheetBubble.onSheetDismiss = { [weak self] in self?.setSidebarOpen(false, animated: true) }
        sidebarSheetBubble.onSheetDragProgress = { [weak self] p in self?.updateSheetBackdropDragProgress(p) }
        addSubview(sidebarSheetBubble)
        let dismiss = OutsidePopoverTouch(target: nil, action: nil)
        dismiss.cancelsTouchesInView = false
        dismiss.delaysTouchesBegan = false
        dismiss.outsideTouch = { [weak self] touch, point in
            guard let self else { return }
            if !self.squeezeRing.isHidden {
                if self.isSqueezeMoveDragging || self.squeezeRing.isHistoryScrubbing { return }
                let ringPt = self.squeezeRing.convert(point, from: self)
                if self.squeezeRing.containsArcPoint(ringPt) {
                    return
                }
                if touch.type != .pencil {
                    let isRestingPalm = touch.majorRadius >= 44 || self.activePencil != nil
                    if isRestingPalm {
                        return
                    }
                }
                self.hideSqueezeRing()
            }
            // V152 (P2 #8): An open bubble can cover the very button that opened it
            // (e.g. the Zoom View settings button in the panel's upper bar). A tap on
            // that button position must still act as a re-tap of the button and CLOSE
            // the window — otherwise the settings window can never be toggled shut from
            // its own opener while the bubble sits on top of it. Taps on real controls
            // INSIDE the bubble are left to those controls.
            if self.penPanel != nil, let source = self.penSource,
               self.penBubble.frame.contains(point),
               source.convert(source.bounds, to: self).insetBy(dx: -8, dy: -8).contains(point),
               !(touch.view?.isDescendant(of: source) ?? false) {
                var hitsBubbleControl = false
                var responder: UIView? = touch.view
                while let current = responder {
                    if current === self.penBubble { break }
                    if current is UIControl { hitsBubbleControl = true; break }
                    responder = current.superview
                }
                if !hitsBubbleControl {
                    self.closePenPanel(animated: true)
                    return
                }
            }
            let onOpenBubble =
                (self.penPanel != nil && (touch.view?.isDescendant(of: self.penBubble) == true ||
                    self.penBubble.frame.contains(point))) ||
                (self.openPopover != nil && (touch.view?.isDescendant(of: self.popover) == true ||
                    self.popover.frame.contains(point))) ||
                (self.preparedPanelKind != nil && (touch.view?.isDescendant(of: self.preparedPanel) == true ||
                    self.preparedPanel.frame.contains(point)))
            let onArrowheadBar = (self.arrowheadBarPopover.map { bar in
                !bar.isHidden && (touch.view?.isDescendant(of: bar) == true ||
                    bar.convert(bar.bounds, to: self).contains(point))
            } ?? false) || (!self.arrowheadSheetBubble.isHidden &&
                (touch.view?.isDescendant(of: self.arrowheadSheetBubble) == true ||
                 self.arrowheadSheetBubble.frame.contains(point)))
            let onSubmenuFlyout = self.activeSelectionSubmenuView.map { sub in
                sub.superview != nil && !sub.isHidden &&
                (touch.view?.isDescendant(of: sub) == true || sub.frame.contains(point))
            } ?? false
            let onSidebarSheet = self.isSidebarOpen && self.sidebarPresentedAsSheet &&
                (touch.view?.isDescendant(of: self.sidebarSheetBubble) == true ||
                 self.sidebarSheetBubble.frame.contains(point))
            let hasTopPopup = self.penPanel != nil || self.openPopover != nil ||
                self.preparedPanelKind != nil || self.arrowheadBarPopover != nil ||
                self.activeSelectionSubmenuView != nil
            if onOpenBubble || onArrowheadBar || onSubmenuFlyout { return }
            // V173: Only exempt the exact opener control that opened the current top popover
            // (so tapping it again toggles cleanly on touchUpInside; dragging it dismisses in touchesMoved).
            // Tapping ANY OTHER button/tab/area across Bar 1, Bar 2, Bar 3, sidebar, or canvas dismisses!
            if hasTopPopup {
                let openers: [UIView] = [
                    self.penPanel != nil ? self.penSource : nil,
                    self.openPopover.flatMap { kind -> UIView? in
                        switch kind {
                        case .laser: return self.preparedButtons.first(where: { $0.0 == .laser })?.1
                        case .modes: return self.modeButton
                        case .controls: return self.controlsButton
                        case .lasso: return self.lassoButton
                        }
                    },
                    self.preparedPanelKind.flatMap { kind in
                        self.preparedButtons.first(where: { $0.0 == kind })?.1
                    },
                    self.arrowheadBarPopover != nil ? self.arrowheadBarAnchor : nil
                ].compactMap { $0 }
                let onExactOpener = openers.contains { opener in
                    !opener.isHidden &&
                    (touch.view?.isDescendant(of: opener) == true ||
                     opener.convert(opener.bounds, to: self).contains(point))
                }
                if onExactOpener {
                    self.outsidePopoverPendingOpenerTouches[ObjectIdentifier(touch)] = point
                    return
                }
            }
            // If tapping inside the sheet sidebar while no top popover is open, keep the sheet sidebar interactive!
            if onSidebarSheet && !hasTopPopup { return }
            // V104 (#14): Tapping ANYWHERE outside the active popover/opener closes it immediately!
            let hasAnyPopup = hasTopPopup || (self.isSidebarOpen && self.sidebarPresentedAsSheet)
            guard hasAnyPopup else { return }
            let isSidebarPopup = self.penPanel is SidebarPageMenuPopoverViewController ||
                self.penPanel is BubbleConfirmPopoverViewController ||
                self.penPanel is BubbleTextInputPopoverViewController
            let onToolbar = [self.barContainer, self.compactStickyScroll, self.floatingBar,
                             self.historyBar, self.timerBar, self.selectionBar].contains { surface in
                !surface.isHidden && (surface !== self.compactStickyScroll || !self.compactStickyBar3.isHidden) &&
                    (touch.view?.isDescendant(of: surface) == true ||
                    surface.convert(surface.bounds, to: self).contains(point))
            }
            if touch.type == .pencil {
                if !onToolbar &&
                   (self.canvasRect.contains(point) || onSidebarSheet ||
                    ((self.isSidebarOpen || self.pagesWindowOverlay != nil) && isSidebarPopup)) &&
                   !self.draggingFloating {
                    self.consumedWindowTouches.insert(touch)
                }
                if onSidebarSheet && hasTopPopup {
                    if self.penPanel != nil { self.closePenPanel(animated: true) }
                    if self.openPopover != nil { self.closePopover(animated: true) }
                    if self.preparedPanelKind != nil { self.closePreparedPanel(restoreTool: true) }
                    if self.arrowheadBarPopover != nil { self.closeArrowheadBar(animated: true) }
                    self.activeSelectionSubmenuView?.removeFromSuperview()
                    self.activeSelectionSubmenuView = nil
                } else {
                    self.dismissAllOpenPopovers(animated: true, restorePreparedTool: true)
                }
                if !onToolbar {
                    self.suppressHoverUntilLift = true
                    self.windowDismissalLiftObserved = false
                    self.dismissedHoverPoint = point
                    self.hoverExpiry?.invalidate()
                    self.hoverActive = false
                    self.suppressWindowHoverImmediately()
                    self.updateHoverCursor()
                }
                return
            }
            // Finger touch outside active popover & opener
            let isPalmDuringPencilPopover = touch.majorRadius >= 34 || self.activePencil != nil ||
                (self.hoverActive && CACurrentMediaTime() < self.pencilIntentUntil &&
                 self.penPanel != nil &&
                 self.penBubble.frame.insetBy(dx: -54, dy: -54).contains(self.pencilPosition))
            if isPalmDuringPencilPopover { return }
            if onSidebarSheet && hasTopPopup {
                if self.penPanel != nil { self.closePenPanel(animated: true) }
                if self.openPopover != nil { self.closePopover(animated: true) }
                if self.preparedPanelKind != nil { self.closePreparedPanel(restoreTool: true) }
                if self.arrowheadBarPopover != nil { self.closeArrowheadBar(animated: true) }
                self.activeSelectionSubmenuView?.removeFromSuperview()
                self.activeSelectionSubmenuView = nil
            } else {
                self.dismissAllOpenPopovers(animated: true, restorePreparedTool: true)
            }
        }
        dismiss.outsideTouchMoved = { [weak self] touch, point in
            guard let self else { return }
            let key = ObjectIdentifier(touch)
            guard let startPt = self.outsidePopoverPendingOpenerTouches[key] else { return }
            if hypot(point.x - startPt.x, point.y - startPt.y) > 6 {
                self.outsidePopoverPendingOpenerTouches.removeValue(forKey: key)
                let hasTopPopup = self.penPanel != nil || self.openPopover != nil ||
                    self.preparedPanelKind != nil || self.arrowheadBarPopover != nil ||
                    self.activeSelectionSubmenuView != nil
                if hasTopPopup {
                    self.dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
                }
            }
        }
        addGestureRecognizer(dismiss)
        // The upper bar's real circular corners reveal the light green bar underneath.
        barContainer.addSubview(lowerBar)
        barContainer.addSubview(upperBar)
        // V102 (#14): Unified horizontal scroll container hosting all Bar 2 controls so
        // full-screen iPad stays pixel-identical while compact multitasking scrolls smoothly.
        bar2ScrollView.backgroundColor = .clear
        bar2ScrollView.showsHorizontalScrollIndicator = false
        bar2ScrollView.showsVerticalScrollIndicator = false
        bar2ScrollView.alwaysBounceHorizontal = true
        bar2ScrollView.delaysContentTouches = false
        bar2ScrollView.canCancelContentTouches = true
        bar2ScrollView.clipsToBounds = true
        bar2ScrollView.isScrollEnabled = false
        bar2ScrollView.scrollsToTop = false
        bar2ScrollView.delegate = self
        compactStickyScroll.scrollsToTop = false
        floatingBarScroll.scrollsToTop = false
        floatingBarScroll.delegate = self
        penDock.colorsScroll.scrollsToTop = false
        penDock.colorsScroll.delegate = self
        lowerBar.addSubview(bar2ScrollView)
        barContainer.bar2ScrollView = bar2ScrollView
        bar2CompactLeftDivider.backgroundColor = AppTheme.border
        bar2CompactLeftDivider.isHidden = true
        bar2CompactLeftDivider.isUserInteractionEnabled = false
        bar2ScrollView.addSubview(bar2CompactLeftDivider)
        bar2CompactRightDivider.backgroundColor = AppTheme.border
        bar2CompactRightDivider.isHidden = true
        bar2CompactRightDivider.isUserInteractionEnabled = false
        bar2ScrollView.addSubview(bar2CompactRightDivider)
        // V96 (#11) & V104 (#9/#16) & V105 (#20): White selection tiles behind Sidebar, Add Page,
        // Share, More (`…`), Zoom View, Ruler, and Timer while active/open.
        for tile in [sidebarSelectedTile, addPageSelectedTile, shareSelectedTile, moreSelectedTile,
                     zoomViewSelectedTile, timerSelectedTile, rulerSelectedTile] {
            tile.backgroundColor = .white
            tile.layer.cornerRadius = 13
            tile.alpha = 0
            tile.isUserInteractionEnabled = false
            bar2ScrollView.addSubview(tile)
        }

        let leftNames = ["B01SidebarBlack", "B01SearchBlack", "B01WorldBlack", "B01ReadModeBlack"]
        let rightNames = ["B01AddPageBlack", "B01ShareBlack", "B01MoreBlack"]
        let leftLabels = ["Seitenleiste", "Suche", "Weltkugel", "Nur Lesen"]
        let rightLabels = ["Seite hinzufügen", "Teilen", "Weitere Optionen"]
        for (buttons, names, labels) in [(bar2Left, leftNames, leftLabels),
                                         (bar2Right, rightNames, rightLabels)] {
            for (index, button) in buttons.enumerated() {
                button.setArtwork(UIImage(named: names[index], in: .module, compatibleWith: nil))
                button.restingColor = .clear
                button.hoverSurfaceColor = AppTheme.toolHover
                button.pressedSurfaceColor = AppTheme.pressed
                let isSidebarBtn = (button === bar2Left[0])
                let isReadOnlyBtn = (button === bar2Left[3])
                let isAddPageBtn = (button === bar2Right[0])
                let isShareBtn = (button === bar2Right[1])
                let isMoreBtn = (button === bar2Right[2])
                if isSidebarBtn || isReadOnlyBtn || isAddPageBtn || isShareBtn || isMoreBtn {
                    button.suppressPressFlash = true
                    button.animatePressScale = true
                }
                if isSidebarBtn {
                    button.onPressedChange = { [weak self] in self?.updateSidebarTilePress() }
                }
                if isAddPageBtn {
                    button.onPressedChange = { [weak self] in self?.updateAddPageTilePress() }
                }
                if isShareBtn {
                    button.onPressedChange = { [weak self] in self?.updateShareTilePress() }
                }
                if isMoreBtn {
                    button.onPressedChange = { [weak self] in self?.updateMoreTilePress() }
                }
                if isReadOnlyBtn {
                    // V96 (#1): Animate the entire Read-Only pill (including white background) on tap.
                    button.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
                }
                button.accessibilityLabel = (isSidebarBtn || isReadOnlyBtn || isAddPageBtn || isShareBtn || isMoreBtn)
                    ? labels[index]
                    : (labels[index] + " (noch ohne Funktion)")
                button.layer.cornerRadius = 10
                button.onActivation = { [weak self] view, pencil in
                    guard let self, !self.isAnyToolbarScrolling else { return }
                    self.buttonFeedback(view, wasPencil: pencil)
                    if isSidebarBtn {
                        self.toggleSidebar()
                    } else if isReadOnlyBtn {
                        self.toggleReadOnlyMode()
                    } else if isAddPageBtn {
                        self.toggleAddPagePopover()
                    } else if isShareBtn {
                        self.toggleSharePopover()
                    } else if isMoreBtn {
                        self.toggleMorePopover()
                    }
                }
                // V105 (#4): Never emit passive hover haptics on Bar 2 buttons (especially during scroll)!
                bar2ScrollView.addSubview(button)
            }
        }
        // V94: Compact "Nur lesen" label revealed inside bar2Left[3] when Read-Only mode is active.
        readOnlyLabel.text = "Nur lesen"
        readOnlyLabel.font = AppTheme.futuraDemi(13)
        readOnlyLabel.adjustsFontSizeToFitWidth = true
        readOnlyLabel.minimumScaleFactor = 0.85
        readOnlyLabel.textColor = UIColor(red: 0.06, green: 0.34, blue: 0.25, alpha: 1)
        readOnlyLabel.alpha = 0
        readOnlyLabel.isUserInteractionEnabled = false
        bar2Left[3].addSubview(readOnlyLabel)
        homeButton.setArtwork(BlattwerkArtwork.fixed("BWHomeWhite", traits: traitCollection))
        homeButton.iconSize = 22 // Original white art, not a tinted configuration image.
        // V98 (#6): Slightly smaller, sleeker hover & click background around the Home icon.
        homeButton.hoverHaloSize = 30
        homeButton.pressFlashSize = 30
        homeButton.haloCornerRadius = 9
        homeButton.accessibilityLabel = "Startseite (noch ohne Funktion)"
        // V105 (#4): No unwanted hover/tap haptics on placeholder Home button.
        upperBar.addSubview(homeButton)
        // V105 (#24): Small round gray down-arrow button shown top-left (Home spot) while top bars are hidden.
        revealTopBarButton.setImage(
            UIImage(systemName: "chevron.down",
                    withConfiguration: UIImage.SymbolConfiguration(pointSize: 13.5, weight: .bold)),
            for: .normal)
        revealTopBarButton.tintColor = UIColor.label.withAlphaComponent(0.82)
        revealTopBarButton.restingColor = UIColor.secondarySystemBackground.withAlphaComponent(0.92)
        revealTopBarButton.hoverSurfaceColor = UIColor.tertiarySystemBackground
        revealTopBarButton.pressedSurfaceColor = AppTheme.pressed
        revealTopBarButton.layer.cornerRadius = 16
        revealTopBarButton.layer.borderWidth = 0.8
        revealTopBarButton.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        revealTopBarButton.layer.shadowColor = UIColor.black.cgColor
        revealTopBarButton.layer.shadowOpacity = 0.16
        revealTopBarButton.layer.shadowRadius = 6
        revealTopBarButton.layer.shadowOffset = CGSize(width: 0, height: 2)
        revealTopBarButton.animatePressScale = true
        revealTopBarButton.isHidden = true
        revealTopBarButton.alpha = 0
        revealTopBarButton.accessibilityLabel = "Obere Leiste einblenden"
        revealTopBarButton.addTarget(self, action: #selector(revealTopBarsTapped), for: .touchUpInside)
        addSubview(revealTopBarButton)
        // V170 / V172 (#7): Horizontally scrollable Bar 1 tabs hosted directly on `barContainer`
        // (not `upperBar`, whose `isUserInteractionEnabled = false` blocked scroll gestures).
        bar1TabsScrollView.backgroundColor = .clear
        bar1TabsScrollView.showsHorizontalScrollIndicator = false
        bar1TabsScrollView.showsVerticalScrollIndicator = false
        bar1TabsScrollView.alwaysBounceHorizontal = true
        bar1TabsScrollView.delaysContentTouches = false
        bar1TabsScrollView.canCancelContentTouches = true
        bar1TabsScrollView.clipsToBounds = true
        bar1TabsScrollView.scrollsToTop = false
        bar1TabsScrollView.isScrollEnabled = true
        bar1TabsScrollView.panGestureRecognizer.allowedTouchTypes = [
            NSNumber(value: UITouch.TouchType.direct.rawValue),
            NSNumber(value: UITouch.TouchType.pencil.rawValue)
        ]
        bar1TabsScrollView.delegate = self
        barContainer.addSubview(bar1TabsScrollView)
        barContainer.bar1TabsScrollView = bar1TabsScrollView
        let tabReorder = UILongPressGestureRecognizer(target: self, action: #selector(handleBar1TabReorder(_:)))
        tabReorder.minimumPressDuration = 0.28
        tabReorder.cancelsTouchesInView = false
        tabReorder.delegate = self
        bar1TabsScrollView.addGestureRecognizer(tabReorder)
        bar1TabReorderRecognizer = tabReorder
        initializeBar1TabsIfNeeded()
        rebuildBar1TabViews()
        barContainer.extraButtons = bar2Left + bar2Right + [homeButton]
        configure(lassoButton, image: "BWLassoBlack", label: "Lasso", action: #selector(selectLasso))
        updateLassoIcon()
        setLassoIconInsets(selected: false)
        lassoChevron.contentMode = .scaleAspectFit
        // V92: Keep Bar 2 chevrons medium-gray in both Light and Dark Mode
        // (selected tile stays white in both appearances!).
        lassoChevron.tintColor = UIColor(white: 0.42, alpha: 1)
        lassoChevron.isUserInteractionEnabled = false
        lassoButton.addSubview(lassoChevron)
        lassoDivider.backgroundColor = AppTheme.border
        bar2ScrollView.addSubview(lassoDivider)
        configure(penButton, image: "BWPenColor", label: "Fineliner", action: #selector(selectPen))
        configure(eraserButton, image: "BWEraserBlack", label: "Radiergummi", action: #selector(selectEraser))
        // Bar 2 keeps its selected tile white in both appearances.
        selectedTile.backgroundColor = .white
        selectedTile.layer.cornerRadius = 13
        selectedTile.isUserInteractionEnabled = false
        for plate in [lassoHoverFrame, penHoverFrame, eraserHoverFrame] {
            plate.backgroundColor = AppTheme.toolHover
            plate.layer.cornerRadius = 13
            plate.alpha = 0
            plate.isUserInteractionEnabled = false
            bar2ScrollView.addSubview(plate) // Dark translucent frame stays BEHIND the white tile.
        }
        lassoButton.hoverFrame = lassoHoverFrame
        penButton.hoverFrame = penHoverFrame
        eraserButton.hoverFrame = eraserHoverFrame
        lassoButton.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
        penButton.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
        eraserButton.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
        bar2ScrollView.addSubview(selectedTile)
        bar2ScrollView.addSubview(lassoButton)
        bar2ScrollView.addSubview(penButton)
        bar2ScrollView.addSubview(eraserButton)
        for (kind, button) in preparedButtons {
            button.setArtwork(BlattwerkArtwork.image(kind.icon, selected: false,
                traits: UITraitCollection(userInterfaceStyle: .light)))
            button.accessibilityLabel = kind.title + (kind == .laser ? " – Fenster" : " – noch ohne Funktion")
            button.layer.cornerRadius = 10
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button, !self.isAnyToolbarScrolling else { return }
                self.selectPrepared(kind, from: button)
            }, for: .touchUpInside)
            if kind == .laser {
                laserChevron.tintColor = UIColor(white: 0.42, alpha: 1)
                laserChevron.isUserInteractionEnabled = false
                laserChevron.isHidden = true
                button.addSubview(laserChevron)
            }
            let hover = UIView()
            hover.backgroundColor = AppTheme.toolHover
            hover.layer.cornerRadius = 13
            hover.alpha = 0
            hover.isUserInteractionEnabled = false
            preparedHoverFrames.append(hover)
            bar2ScrollView.addSubview(hover)
            button.hoverFrame = hover
            button.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
            bar2ScrollView.addSubview(button)
        }
        // V97 (#17) / V98 (#12): Divider right of Laser Pointer + utility buttons with haptics
        // (Zoomansicht, Lineal, Tabelle [via PreparedTool.table], Zeitmesser).
        rightToolsDivider.backgroundColor = AppTheme.border
        bar2ScrollView.addSubview(rightToolsDivider)
        for (kind, button) in bar2UtilityButtons {
            button.setArtwork(UIImage(named: kind.blackIcon, in: .module, compatibleWith: nil))
            button.accessibilityLabel = kind.title
            button.layer.cornerRadius = 10
            if kind == .timer {
                button.onPressedChange = { [weak self] in self?.updateTimerTilePress() }
            } else if kind == .ruler {
                button.onPressedChange = { [weak self] in self?.updateRulerTilePress() }
            } else if kind == .zoomView {
                button.onPressedChange = { [weak self] in self?.updateZoomViewTilePress() }
            }
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button, !self.isAnyToolbarScrolling else { return }
                self.buttonFeedback(button, wasPencil: button.wasPressedByPencil)
                if kind == .timer {
                    self.toggleTimerBar(animated: true)
                } else if kind == .ruler {
                    self.toggleRuler(animated: true)
                } else if kind == .zoomView {
                    self.toggleZoomView(animated: true)
                }
            }, for: .touchUpInside)
            let hover = UIView()
            hover.backgroundColor = AppTheme.toolHover
            hover.layer.cornerRadius = 13
            hover.alpha = 0
            hover.isUserInteractionEnabled = false
            bar2UtilityHoverFrames.append(hover)
            bar2ScrollView.addSubview(hover)
            button.hoverFrame = hover
            bar2ScrollView.addSubview(button)
        }
        bar2ScrollView.insertSubview(selectedTile, belowSubview: bar2Left[0])
        bar2ScrollView.insertSubview(addPageSelectedTile, belowSubview: bar2Right[0])
        bar2ScrollView.insertSubview(shareSelectedTile, belowSubview: bar2Right[1])
        bar2ScrollView.insertSubview(moreSelectedTile, belowSubview: bar2Right[2])
        if let zoomBtn = bar2UtilityButtons.first(where: { $0.0 == .zoomView })?.1 {
            bar2ScrollView.insertSubview(zoomViewSelectedTile, belowSubview: zoomBtn)
        }
        if let timerBtn = bar2UtilityButtons.first(where: { $0.0 == .timer })?.1 {
            bar2ScrollView.insertSubview(timerSelectedTile, belowSubview: timerBtn)
        }
        if let rulerBtn = bar2UtilityButtons.first(where: { $0.0 == .ruler })?.1 {
            bar2ScrollView.insertSubview(rulerSelectedTile, belowSubview: rulerBtn)
        }
        barContainer.extraButtons.append(contentsOf: preparedButtons.map { $0.1 })
        barContainer.extraButtons.append(contentsOf: bar2UtilityButtons.map { $0.1 })
        barContainer.extraButtons.append(normalOverflowButton)
        barContainer.extraButtons.append(accessoryOverflowButton)
        barContainer.lassoButton = lassoButton
        barContainer.penButton = penButton
        barContainer.eraserButton = eraserButton
        normalOverflowButton.accessibilityLabel = "Weitere Werkzeuge"
        normalOverflowButton.addTarget(self, action: #selector(handleNormalOverflowTapped(_:)), for: .touchUpInside)
        bar2ScrollView.addSubview(normalOverflowButton)
        accessoryOverflowButton.accessibilityLabel = "Weitere Hilfsmittel"
        accessoryOverflowButton.addTarget(self, action: #selector(handleAccessoryOverflowTapped(_:)), for: .touchUpInside)
        bar2ScrollView.addSubview(accessoryOverflowButton)
        bar2ToolbarObserver = NotificationCenter.default.addObserver(
            forName: AppSettingsStore.toolbarLayoutDidChangeNotification,
            object: nil,
            queue: .main) { [weak self] _ in
            self?.syncBar2CustomToolbarState(animated: true, fromSettingsChange: true)
        }
        syncBar2CustomToolbarState(animated: false, fromSettingsChange: false)
        refreshSelection()

    }

    func setupTimerRulerAndZoomView() {
        // V100 (#13) & V101 (#8): Floating Zeitmesser bar sliding right-to-left directly
        // behind Bar 2's right corner, matching HistoryBarView's design & screen margins.
        timerBar.isHidden = true
        timerBar.alpha = 0
        timerBar.onSizeChanged = { [weak self] in
            self?.layoutTimerBar(animated: true)
        }
        timerBar.onTimeButtonTapped = { [weak self] source, wasPencil in
            guard let self else { return }
            self.interactionFeedback(source, pencil: wasPencil)
            self.showTimerSettingsPopover(from: source)
        }
        timerBar.onPlayStarted = { [weak self] in
            guard let self else { return }
            if self.penPanel is TimerSettingsPopoverViewController {
                self.closePenPanel(animated: true)
            }
        }
        timerBar.onCloseTapped = { [weak self] _ in
            self?.setTimerBarVisible(false, animated: true)
        }
        timerBar.onActionFeedback = { [weak self] view, wasPencil in
            self?.interactionFeedback(view, pencil: wasPencil)
        }
        insertSubview(timerBar, belowSubview: barContainer)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleTimerFinished),
            name: TimerEngine.didFinishNotification,
            object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleNotebookMemoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification,
            object: nil)
        let restoredTimerVisible = UserDefaults.standard.bool(forKey: "goodnotes.timerBarVisible")
        if TimerEngine.shared.consumeAutoShowOnLaunch() || restoredTimerVisible {
            isTimerBarVisible = true
            UserDefaults.standard.set(true, forKey: "goodnotes.timerBarVisible")
            timerBar.isHidden = false
            timerBar.alpha = 1
            timerSelectedTile.alpha = 1
            squeezeRing.isTimerActive = true
            refreshBar2UtilityActiveIcons()
        }

        previewOverlay.isUserInteractionEnabled = false
        previewOverlay.backgroundColor = .clear
        previewOverlay.alpha = 0
        insertSubview(previewOverlay, belowSubview: floatingBar)
        hoverOverlay.isUserInteractionEnabled = false
        hoverOverlay.backgroundColor = .clear
        hoverOverlay.alpha = 0
        addSubview(hoverOverlay) // Above both bars, including their outward corners.
        hoverOverlay.layer.zPosition = 1001
        laserOverlay.backgroundColor = .clear
        laserOverlay.isUserInteractionEnabled = false
        // Laser ink is screen-space over the paper, but always behind every
        // toolbar/window. Its draw clip also excludes those surfaces.
        insertSubview(laserOverlay, belowSubview: floatingBar)
        // V101 (#13): Lineal sits strictly ABOVE everything on the canvas (even Laser Pointer)
        // and strictly BELOW all Bars, Popovers, Sidebar, and Squeeze Bar!
        rulerOverlay.isHidden = true
        rulerOverlay.alpha = 0
        insertSubview(rulerOverlay, aboveSubview: laserOverlay)
        let rulerGR = RulerGestureRecognizer(target: nil, action: nil)
        rulerGR.rulerView = rulerOverlay
        rulerGR.shouldAllowStart = { [weak self] in
            guard let self else { return false }
            return !self.hasActiveModalWindow && !self.isAnyActivePencilCanvasGesture
        }
        // V105 (#1): Ruler behind Bar 1/2/3, History, Timer, Lasso Bar, Sidebar, Squeeze Bar, or
        // popovers MUST NEVER intercept or block taps on foreground UI controls!
        rulerGR.shouldIgnoreTouchAtPoint = { [weak self] point in
            guard let self else { return false }
            let foregroundSurfaces: [UIView] = [
                self.barContainer, self.compactStickyBar3, self.floatingBar,
                self.historyBar, self.timerBar, self.selectionBar,
                self.revealTopBarButton, self.penBubble, self.popover,
                self.preparedPanel, self.pagesSidebar, self.sidebarSheetBubble,
                self.arrowheadSheetBubble, self.zoomViewPanel
            ]
            for surface in foregroundSurfaces {
                guard !surface.isHidden, surface.alpha > 0.01 else { continue }
                let rect = surface.convert(surface.bounds, to: self)
                if rect.contains(point) { return true }
            }
            if let arrowBar = self.arrowheadBarPopover, !arrowBar.isHidden, arrowBar.alpha > 0.01 {
                if arrowBar.convert(arrowBar.bounds, to: self).contains(point) { return true }
            }
            if !self.squeezeRing.isHidden && self.squeezeRing.alpha > 0.01 {
                let ringPt = self.squeezeRing.convert(point, from: self)
                if self.squeezeRing.containsArcPoint(ringPt) { return true }
            }
            return false
        }
        rulerGR.onSnapFeedback = { [weak self] in
            guard let self else { return }
            self.legacyFeedback.selectionChanged()
            self.legacyFeedback.prepare()
        }
        addGestureRecognizer(rulerGR)
        rulerGesture = rulerGR
        // V104 (#16): Zoom View Mode overlays (upper green box/margin + bottom Zoom Panel).
        // Positioned above canvas & laser, strictly below toolbars, popovers, Sidebar, and Squeeze Bar.
        zoomOverviewOverlay.isHidden = true
        zoomOverviewOverlay.alpha = 0
        insertSubview(zoomOverviewOverlay, aboveSubview: rulerOverlay)
        zoomViewPanel.isHidden = true
        zoomViewPanel.alpha = 0
        insertSubview(zoomViewPanel, aboveSubview: zoomOverviewOverlay)
        configureZoomViewCallbacks()
        pencilKitProjection.drawFills = { [weak self] context, dirty in
            guard let self else { return }
            self.drawPencilKitShapeFills(in: context, dirty: dirty)
        }
        pencilKitProjection.drawUnderlayObjects = { [weak self] context, dirty in
            guard let self else { return }
            self.drawPencilKitUnderlayObjects(in: context, dirty: dirty)
        }
        pencilKitProjection.hasAnyUnderlayObjects = { [weak self] in
            guard let self else { return false }
            return self.hasUnderlayPaperImages()
        }
        pencilKitProjection.didPaperInkChangeUnderlayMembership = { [weak self] in
            guard let self else { return false }
            let nowHasUnderlay = self.hasUnderlayPaperImages()
            let nowCount = self.underlayPaperImageCount()
            let changed = (nowHasUnderlay != self.lastKnownHasUnderlayImages) ||
                (nowCount != self.lastKnownUnderlayImageCount)
            self.lastKnownHasUnderlayImages = nowHasUnderlay
            self.lastKnownUnderlayImageCount = nowCount
            return changed
        }
        pencilKitProjection.drawObjects = { [weak self] context, dirty in
            guard let self else { return }
            self.drawPencilKitObjects(in: context, dirty: dirty)
        }
        pencilKitProjection.hasAnyObjects = { [weak self] in
            guard let self else { return false }
            if !self.noteIndices.isEmpty { return true }
            // V105 (#19): Locked Images & Locked Text Boxes stay at their exact Layer 1 Z-order!
            return self.page.strokes.contains {
                $0.isNote || $0.noteParent != nil || $0.isImage || $0.isText
            }
        }
        // V92 Unified Layer 1: Main-thread snapshot callbacks for Text Boxes & Sticky Notes (+ children).
        pencilKitProjection.snapshotTextBox = { [weak self] stroke, scale in
            self?.snapshotTextBoxForLayer1(stroke, scale: scale)
        }
        pencilKitProjection.snapshotStickyNoteGroup = { [weak self] note, children, scale in
            self?.snapshotStickyNoteGroupForLayer1(note, children: children, scale: scale)
        }
        pencilKitProjection.isHidden = true
        pencilKitProjection.drawLiveInk = { [weak self] context, dirty in
            self?.drawLiveInk(in: context, dirty: dirty)
        }
        pencilKitProjection.drawLiveInkForLayer = { [weak self] context, dirty, layer in
            self?.drawLiveInk(in: context, dirty: dirty, layer: layer)
        }
        // The committed tiles and the live vector must never be visible in the
        // same frame. Remove handoff overlays in the exact turn the tiles swap in.
        pencilKitProjection.onCommittedTilesSwapped = { [weak self] in
            guard let self else { return }
            self.handleCommittedTilesSwapped()
        }
        pencilKitProjection.coordinateHostView = self
    }

    func setupFingerScrollAndPaperHost() {
        fingerScrollView.backgroundColor = .clear
        fingerScrollView.isOpaque = false
        fingerScrollView.contentInsetAdjustmentBehavior = .never
        fingerScrollView.showsHorizontalScrollIndicator = false
        fingerScrollView.showsVerticalScrollIndicator = false
        fingerScrollView.delaysContentTouches = false
        fingerScrollView.clipsToBounds = true
        fingerScrollView.bounces = false
        fingerScrollView.bouncesZoom = false
        fingerScrollView.alwaysBounceHorizontal = true
        fingerScrollView.alwaysBounceVertical = true
        fingerScrollView.decelerationRate = .normal
        fingerScrollView.minimumZoomScale = 0.15
        fingerScrollView.scrollsToTop = false // V105 (#2): Tapping Bar 1 / status bar must NEVER scroll page to top!
        fingerScrollView.delegate = self
        fingerScrollView.panGestureRecognizer.isEnabled = false
        fingerScrollView.pinchGestureRecognizer?.isEnabled = false
        let ownPan = UIPanGestureRecognizer(target: self, action: #selector(handleOwnedPan(_:)))
        ownPan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        ownPan.cancelsTouchesInView = false
        ownPan.delegate = self
        fingerScrollView.addGestureRecognizer(ownPan)
        ownedPan = ownPan
        let ownPinch = UIPinchGestureRecognizer(target: self, action: #selector(handleOwnedPinch(_:)))
        ownPinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        ownPinch.cancelsTouchesInView = false
        ownPinch.delegate = self
        fingerScrollView.addGestureRecognizer(ownPinch)
        ownedPinch = ownPinch
        fingerScrollView.panGestureRecognizer.allowedTouchTypes =
            [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerScrollView.panGestureRecognizer.cancelsTouchesInView = false
        fingerScrollView.pinchGestureRecognizer?.allowedTouchTypes =
            [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerScrollView.pinchGestureRecognizer?.cancelsTouchesInView = false
        fingerScrollView.shouldTreatDirectTouchAsStylus = { [weak self] touch, event in
            guard let self else { return false }
            return CapacitiveTouchClassifier.isStylusOrPencil(
                touch, allTouches: event?.allTouches, activeStylusTouch: self.activeCapacitiveStylusTouch)
        }
        fingerScrollView.shouldIgnorePalmTouch = { [weak self] touch, event in
            guard let self else { return false }
            return CapacitiveTouchClassifier.isPalm(
                touch, allTouches: event?.allTouches, activeStylusTouch: self.activeCapacitiveStylusTouch)
        }
        fingerScrollView.shouldClaimDirectTouchAtPoint = { [weak self] scrollPoint in
            guard let self else { return false }
            let location = self.fingerScrollView.convert(scrollPoint, to: self)
            // V101 (#13): Finger touches on the Lineal move/rotate ONLY the ruler, never the page!
            if self.isRulerVisible && self.rulerOverlay.containsScreenPoint(location, extraPadding: 10) {
                return true
            }
            // V105 (#12 & #19): Never claim direct touches when 2-finger zoom is active or
            // when a locked Image/Text is preview-selected!
            guard !self.selectedIDs.isEmpty,
                  self.activePencil == nil,
                  !self.isLockedSelectionActive,
                  !self.fingerScrollView.isZooming,
                  (self.fingerScrollView.pinchGestureRecognizer?.numberOfTouches ?? 0) < 2 else {
                return false
            }
            if self.transformTouch?.type == .direct { return true }
            return self.pointHitsActiveSelectionControlOrBody(location)
        }
        let fingerTap = UITapGestureRecognizer(target: self, action: #selector(handleFingerCanvasTap(_:)))
        fingerTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerTap.cancelsTouchesInView = false
        fingerTap.delaysTouchesBegan = false
        fingerTap.delegate = self
        // Observe taps at the common ancestor: while a tool popover passes
        // canvas touches through, the scroll view is no longer the hit target.
        addGestureRecognizer(fingerTap)
        fingerTapRecognizer = fingerTap
        let fingerLongPress = UILongPressGestureRecognizer(target: self, action: #selector(handleFingerCanvasLongPress(_:)))
        fingerLongPress.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        fingerLongPress.minimumPressDuration = 0.55
        fingerLongPress.allowableMovement = 8
        fingerLongPress.cancelsTouchesInView = false
        fingerLongPress.delaysTouchesBegan = false
        fingerLongPress.delegate = self
        fingerScrollView.addGestureRecognizer(fingerLongPress)
        // V103 (#16): `fingerScrollContent` is a transparent vertical multi-page stack
        // container; `activePaperSheet` is the live white sheet hosting PencilKit & live ink
        // at `documentLayout.localRect(forPage: activePageIndex)`, while other visible pages
        // use recycled lightweight `PassivePageSlotView` instances.
        fingerScrollContent.backgroundColor = .clear
        fingerScrollContent.isOpaque = false
        fingerScrollContent.clipsToBounds = false
        fingerScrollContent.isUserInteractionEnabled = false
        fingerScrollContent.layer.shadowOpacity = 0
        // V107 (#3): Backdrop shadow container stays permanently at Z-index 0 behind ALL pages
        // (passive + active) so focused pages NEVER cast shadows onto adjacent pages!
        pageShadowsContainer.backgroundColor = .clear
        pageShadowsContainer.isOpaque = false
        pageShadowsContainer.clipsToBounds = false
        pageShadowsContainer.isUserInteractionEnabled = false
        fingerScrollContent.addSubview(pageShadowsContainer)

        activePaperSheet.backgroundColor = .white
        activePaperSheet.isOpaque = false
        activePaperSheet.clipsToBounds = false
        activePaperSheet.isUserInteractionEnabled = false
        MultiPageShadowStyle.clear(from: activePaperSheet.layer)
        activePaperTemplateView.isUserInteractionEnabled = false
        activePaperTemplateView.template = pages[0].template
        activePaperSheet.addSubview(activePaperTemplateView)
        activePaperSheet.addSubview(pencilKitProjection)
        scrubPreviewOverlayView.backgroundColor = .clear
        scrubPreviewOverlayView.contentMode = .scaleToFill
        scrubPreviewOverlayView.isUserInteractionEnabled = false
        scrubPreviewOverlayView.isHidden = true
        activePaperSheet.addSubview(scrubPreviewOverlayView)
        activePageBridgeView.backgroundColor = .clear
        activePageBridgeView.contentMode = .scaleToFill
        activePageBridgeView.isUserInteractionEnabled = false
        activePageBridgeView.isHidden = true
        activePaperSheet.addSubview(activePageBridgeView)
        lassoTransformClipContainer.backgroundColor = .clear
        lassoTransformClipContainer.isOpaque = false
        lassoTransformClipContainer.isUserInteractionEnabled = false
        lassoTransformClipContainer.clipsToBounds = true
        lassoTransformPreviewView.backgroundColor = .clear
        lassoTransformPreviewView.isOpaque = false
        lassoTransformPreviewView.isUserInteractionEnabled = false
        lassoTransformPreviewView.contentMode = .scaleToFill
        lassoTransformPreviewView.isHidden = true
        lassoTransformClipContainer.addSubview(lassoTransformPreviewView)
        activePaperSheet.addSubview(lassoTransformClipContainer)
        fingerScrollContent.addSubview(activePaperSheet)
        fingerScrollView.addSubview(fingerScrollContent)
        // Reassert single ownership after the zoomable content is installed.
        // UIKit may configure its native recognizers while the zoom view is attached.
        fingerScrollView.panGestureRecognizer.isEnabled = false
        fingerScrollView.pinchGestureRecognizer?.isEnabled = false
        insertSubview(fingerScrollView, at: 0)
        // V136: invisible animation surface. It never draws or receives
        // touches; it only lets Core Animation interpolate the visible paper
        // rectangle in the same transaction as the native scroll view.
        paperMotion.hostView.frame = bounds
        insertSubview(paperMotion.hostView, at: 0)
        paperMotion.onDisplay = { [weak self] rect in
            self?.applyPaperMotionFrame(rect)
        }
        paperMotion.onFinish = { [weak self] in
            self?.finishPaperMotionIfNeeded()
        }
        if isMetalEngineActive {
            pencilKitProjection.metalScene = metalPageScene
            pencilKitProjection.onMetalSceneNeedsRender = { [weak self] sync in
                self?.renderMetalCanvases(syncWithTransaction: sync)
            }
            pencilKitProjection.onMetalLiveStateSyncRequested = { [weak self] in
                self?.syncMetalInteractiveStateAndRender()
            }
            pencilKitProjection.isHidden = true
            metalCanvasView.scene = metalPageScene
            // V133: the Metal canvas stays OUTSIDE the scroll content. A fixed clipping host
            // gives it a stable viewport while its layer is affine-transformed during a
            // gesture. This is not the V142 reparenting: the scroll view never transforms
            // the canvas, and the canvas keeps a constant drawable size.
            metalClipView.backgroundColor = .clear
            metalClipView.isOpaque = false
            metalClipView.clipsToBounds = true
            metalClipView.isUserInteractionEnabled = false
            insertSubview(metalClipView, aboveSubview: fingerScrollView)
            metalClipView.addSubview(metalCanvasView)
            zoomViewPanel.metalZoomCanvasView.scene = metalPageScene
            zoomViewPanel.metalZoomCanvasView.isHidden = false
            zoomViewPanel.zoomProjectionView.isHidden = true
            zoomViewPanel.liveOverlay.isHidden = true
        }
        selectionOverlay.isHidden = true
        if isMetalEngineActive {
            insertSubview(selectionOverlay, aboveSubview: metalClipView)
        } else {
            insertSubview(selectionOverlay, aboveSubview: fingerScrollView) // Custom Lasso stays above projected/live ink.
        }
        selectionBar.isHidden = true
        selectionBar.onAction = { [weak self] action in self?.performSelectionAction(action) }
        selectionBar.onScrollBegan = { [weak self] in
            guard let self else { return }
            // V102 (#13): Scrolling the Lasso Bar horizontally dismisses attached Lasso popovers.
            if self.penSelectionOnly, self.penPanel != nil {
                self.closePenPanel(animated: true)
            }
            if self.arrowheadBarPopover != nil {
                self.closeArrowheadBar(animated: true)
            }
        }
        selectionBar.menuProvider = { [weak self] in self?.selectionActionsMenu() ?? UIMenu(children: []) }
    }

    func setupSelectionBarGesturesAndSession() {
        // V105 (#15): Keep Lasso Action Bar strictly ABOVE the Ruler (and Zoom View) while still below toolbars/windows!
        insertSubview(selectionBar, aboveSubview: zoomViewPanel)
        copyNotice.text = "✓  Kopiert"
        copyNotice.font = AppTheme.futuraDemi(18)
        copyNotice.textColor = .white
        copyNotice.textAlignment = .center
        copyNotice.numberOfLines = 0
        copyNotice.backgroundColor = UIColor(white: 0.08, alpha: 0.90)
        copyNotice.layer.cornerRadius = 13
        copyNotice.clipsToBounds = true
        copyNotice.isHidden = true
        addSubview(copyNotice)
        // V99 (#10): Red bottom warning banner shown whenever table resizing/insertion shifts
        // page content past the right or bottom page margin.
        tableOverflowBanner.text = "Warnung: Einige Inhalte sind durch eine Tabelle hinter den Rand verrutscht!"
        tableOverflowBanner.font = AppTheme.futuraDemi(14)
        tableOverflowBanner.textColor = .white
        tableOverflowBanner.textAlignment = .center
        tableOverflowBanner.numberOfLines = 2
        tableOverflowBanner.backgroundColor = UIColor.systemRed.withAlphaComponent(0.94)
        tableOverflowBanner.layer.cornerRadius = 14
        tableOverflowBanner.layer.cornerCurve = .continuous
        tableOverflowBanner.clipsToBounds = true
        tableOverflowBanner.isHidden = true
        tableOverflowBanner.alpha = 0
        tableOverflowBanner.isUserInteractionEnabled = false
        addSubview(tableOverflowBanner)
        pasteMenuInteraction = UIEditMenuInteraction(delegate: self)
        addInteraction(pasteMenuInteraction)
        bringSubviewToFront(hoverOverlay) // Pencil shadow remains above all app UI.
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        addGestureRecognizer(hover)
        // Ancestor recognizer also sees Pencil contact on child buttons/bars.
        // It never cancels their touches or tool selection.
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handleCanvasPinch(_:)))
        pinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pinch.cancelsTouchesInView = false
        pinch.delaysTouchesBegan = false
        pinch.delegate = self
        pinch.isEnabled = false // UIScrollView owns finger pan/zoom in V79.
        canvasPinch = pinch
        addGestureRecognizer(pinch)
        let pose = PencilPoseRecognizer()
        pose.cancelsTouchesInView = false
        pose.delaysTouchesBegan = false
        pose.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        pose.onPose = { [weak self] touch, contacting in
            guard let self else { return }
            self.shadowContact = contacting
            if contacting && touch.phase == .began {
                if #available(iOS 17.5, *),
                   touch.view?.isDescendant(of: self.barContainer) == true ||
                   touch.view?.isDescendant(of: self.floatingBar) == true ||
                   touch.view?.isDescendant(of: self.historyBar) == true {
                    // Prepare on Pencil contact; emit only on button release.
                    self.canvasFeedback.prepare()
                }
            }
            if !contacting && self.suppressHoverUntilLift {
                self.windowDismissalLiftObserved = true
            }
            let location = touch.location(in: self)
            // V93: Never latch `pencilOnAccessory` during an active canvas stroke (e.g. dragging
            // the Eraser from paper over Bar 3 and back onto paper); `overControls` already hides
            // the preview while physically over Bar 3 and restores it immediately back on paper!
            if self.activePencil != nil {
                self.pencilOnAccessory = false
            } else if contacting && !self.pencilOnAccessory && !self.floatingBar.isHidden &&
                self.floatingBar.frame.contains(location) {
                self.pencilOnAccessory = true
                self.hoverActive = false
                self.hoverExpiry?.invalidate()
            }
            if !contacting { self.pencilOnAccessory = false }
            if !self.suppressHoverUntilLift { self.trackPencilPose(touch) }
            if self.preparedTool == .laser && !self.laserPointMode {
                if contacting {
                    if touch === self.laserTouch { self.appendLaserLine(touch) }
                    else if touch.phase == .began && self.laserTouch == nil {
                        // Laser input may begin only on unobstructed paper;
                        // bar taps stay button taps and cannot seed a line.
                        self.startLaserLine(touch)
                    }
                } else { self.endLaserLine(touch) }
            }
            self.updateHoverCursor()
        }
        addGestureRecognizer(pose)
        if #available(iOS 17.5, *) {
            addInteraction(UIPencilInteraction(delegate: self))
        } else {
            let pencilInteraction = UIPencilInteraction()
            pencilInteraction.delegate = self
            addInteraction(pencilInteraction)
        }
        // V88 (#13): Accept drag-and-drop images from other iPadOS apps in Multitasking.
        addInteraction(UIDropInteraction(delegate: self))
        legacyFeedback.prepare()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in
            view.applyTheme()
            view.setNeedsDisplay()
        }
        bringSubviewToFront(hoverOverlay)
        applyTheme()
    }
}
