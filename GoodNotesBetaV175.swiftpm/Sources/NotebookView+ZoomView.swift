import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

extension NotebookView {
    // MARK: - V104 (#16) & V105 (#10): Zoom View Mode ("Zoom Ansicht Modus")

    /// Document-normalized page rects (x & y in units of `documentLayout.contentSize.width`).
    /// V116 (#7): The page that occupies the largest share of the Zoom View rectangle —
    /// the ONLY page the two return lines are drawn on.
    var zoomReturnLinePageDocRect: CGRect {
        let rects = zoomPageDocRects
        guard !rects.isEmpty else {
            return CGRect(x: 0, y: 0, width: 1, height: InkGeometry.pageAspect)
        }
        return rects[zoomReturnLinePageIndex()]
    }

    /// V152 (P2 #2/#4): Index of the return-line page — identical selection as
    /// `zoomReturnLinePageDocRect`, so the template of exactly that page can be read.
    func zoomReturnLinePageIndex() -> Int {
        let rects = zoomPageDocRects
        guard !rects.isEmpty else { return max(0, min(pages.count - 1, activePageIndex)) }
        let r = zoomViewState.zoomRectDoc
        var bestIdx = 0
        var bestOverlap: CGFloat = -1
        for (idx, pageRect) in rects.enumerated() {
            let inter = pageRect.intersection(r)
            let area = inter.isNull ? 0 : inter.width * inter.height
            if area > bestOverlap {
                bestOverlap = area
                bestIdx = idx
            }
        }
        return bestIdx
    }

    var zoomPageDocRects: [CGRect] {
        let layout = documentLayout
        let docW = max(1, layout.contentSize.width)
        return (0..<pages.count).map { idx in
            let r = layout.localRect(forPage: idx)
            return CGRect(x: r.minX / docW, y: r.minY / docW,
                          width: r.width / docW, height: r.height / docW)
        }
    }

    var zoomPageGapNorm: CGFloat {
        let docW = max(1, documentLayout.contentSize.width)
        return documentLayout.pageGap / docW
    }

    /// V116 (#7): Template-owned automatic line spacing normalized to document width,
    /// or `nil` when the current template has no automatic spacing.
    var zoomAutomaticLineStepNorm: CGFloat? {
        let pattern = pages.indices.contains(activePageIndex)
            ? pages[activePageIndex].template.pattern : page.template.pattern
        guard let stepMM = pattern.automaticLineStepMillimeters else { return nil }
        let widthMM = max(10, zoomDocWidthMM)
        return (stepMM * CGFloat(max(0.1, min(2.0, page.template.lineWidthMultiplier)))) / widthMM
    }

    var zoomDocHeightNorm: CGFloat {
        let layout = documentLayout
        let docW = max(1, layout.contentSize.width)
        return max(InkGeometry.pageAspect, layout.totalHeight / docW)
    }

    var zoomAreaAspect: CGFloat {
        let sz = zoomViewPanel.zoomArea.bounds.size
        guard sz.width > 1, sz.height > 1 else {
            return max(1.2, workspaceWidth / max(120, zoomViewPanel.zoomAreaHeight))
        }
        return max(0.3, sz.width / sz.height)
    }

    var zoomAreaEffectivePageWidth: CGFloat {
        let w = zoomViewPanel.zoomArea.bounds.width
        guard w > 1, zoomViewState.zoomRectDoc.width > 0.001 else { return max(1, pageFrame.width) }
        let pRects = zoomPageDocRects
        let activeWFrac = pRects.indices.contains(activePageIndex) ? pRects[activePageIndex].width : 1.0
        return (w / zoomViewState.zoomRectDoc.width) * activeWFrac
    }

    /// V106 (#14): Physical millimeter width corresponding to normalized document width `1.0`
    /// across mixed page sizes (so physical cm jumps like Enter line height are exact!).
    var zoomDocWidthMM: CGFloat {
        let maxW = pages.map { CGFloat($0.template.effectiveWidthMM) }.max() ?? 148.0
        return max(10.0, maxW)
    }

    /// V106 (#14): Normalized X/Y doc rect of the page currently under the Zoom Box center.
    var activeZoomPageDocRect: CGRect {
        let rects = zoomPageDocRects
        guard !rects.isEmpty else {
            return CGRect(x: 0, y: 0, width: 1, height: InkGeometry.pageAspect)
        }
        let cy = zoomViewState.zoomRectDoc.midY
        if let hit = rects.first(where: { cy >= $0.minY && cy <= $0.maxY }) {
            return hit
        }
        return rects.min(by: {
            min(abs(cy - $0.minY), abs(cy - $0.maxY)) < min(abs(cy - $1.minY), abs(cy - $1.maxY))
        }) ?? rects[0]
    }

    /// V107 (#7): Dynamic horizontal X span of ONLY the pages currently intersecting the Zoom
    /// Box vertically — so dragging/navigating onto a narrower page smoothly clamps horizontally
    /// into that narrower page's bounds instead of drifting out into gray void!
    var zoomDocBoundsX: (minX: CGFloat, maxX: CGFloat) {
        let rects = zoomPageDocRects
        guard !rects.isEmpty else { return (0, 1) }
        let r = zoomViewState.zoomRectDoc
        var lo = CGFloat.greatestFiniteMagnitude
        var hi = -CGFloat.greatestFiniteMagnitude
        for pageRect in rects where pageRect.maxY >= r.minY && pageRect.minY <= r.maxY {
            lo = min(lo, pageRect.minX)
            hi = max(hi, pageRect.maxX)
        }
        if lo > hi {
            let fallback = activeZoomPageDocRect
            return (fallback.minX, max(fallback.minX + 0.1, fallback.maxX))
        }
        return (lo, max(lo + 0.1, hi))
    }

    var zoomMaxPageWidthNorm: CGFloat {
        let rects = zoomPageDocRects
        guard !rects.isEmpty else { return 1.0 }
        let r = zoomViewState.zoomRectDoc
        let intersecting = rects.filter { $0.maxY >= r.minY && $0.minY <= r.maxY }
        if let minW = intersecting.map(\.width).min(), minW > 0.05 {
            return minW
        }
        return max(0.1, activeZoomPageDocRect.width)
    }

    /// V107 (#4): Index of the page occupying the center/largest overlap of the Zoom Area.
    func zoomPrimaryPageIndex() -> Int {
        let rects = zoomPageDocRects
        guard !rects.isEmpty else { return max(0, min(pages.count - 1, activePageIndex)) }
        let r = zoomViewState.zoomRectDoc
        var bestIdx = max(0, min(pages.count - 1, activePageIndex))
        var bestOverlap: CGFloat = -1
        for (idx, pRect) in rects.enumerated() {
            let inter = pRect.intersection(r)
            if !inter.isNull {
                let area = inter.width * inter.height
                if area > bestOverlap {
                    bestOverlap = area
                    bestIdx = idx
                }
            }
        }
        if bestOverlap > 0 { return bestIdx }
        let cy = r.midY
        return rects.enumerated().min(by: {
            min(abs(cy - $0.element.minY), abs(cy - $0.element.maxY)) <
            min(abs(cy - $1.element.minY), abs(cy - $1.element.maxY))
        })?.offset ?? bestIdx
    }

    func configureZoomViewCallbacks() {
        // V107 (#4): Wire the Zoom Area's native `PencilKitProjectionView` identically to the
        // main canvas so Zoom Area rendering, writing, panning, and zooming achieve native
        // 120 FPS Retina quality with ZERO flicker or hover/stroke lag!
        zoomViewPanel.zoomProjectionView.snapshotTextBox = { [weak self] stroke, scale in
            self?.snapshotTextBoxForLayer1(stroke, scale: scale)
        }
        zoomViewPanel.zoomProjectionView.snapshotStickyNoteGroup = { [weak self] note, children, scale in
            self?.snapshotStickyNoteGroupForLayer1(note, children: children, scale: scale)
        }
        zoomViewPanel.zoomProjectionView.onCommittedTilesSwapped = { [weak self] in
            self?.handleZoomCommittedTilesSwapped()
        }

        // Upper Overview Green Box & Return Margin Line callbacks
        zoomOverviewOverlay.onZoomBoxBegin = { [weak self] in
            guard let self, !self.zoomNavigationPencilLocked else { return }
            self.zoomOverviewGestureActive = true
            self.beginZoomAreaGesture()
        }
        zoomOverviewOverlay.onDragZoomBoxDelta = { [weak self] delta in
            guard let self, self.isZoomViewActive else { return }
            let docW = max(1, self.documentFrame.width)
            self.moveZoomAreaDocument(dx: delta.x / docW, dy: delta.y / docW)
        }
        zoomOverviewOverlay.onPinchZoomBoxScale = { [weak self] scale in
            guard let self, self.isZoomViewActive, scale > 0.05 else { return }
            self.pinchZoomArea(scale: 1 / scale, anchor: CGPoint(x: 0.5, y: 0.5))
        }
        zoomOverviewOverlay.onZoomBoxEnd = { [weak self] in
            guard let self, !self.zoomNavigationPencilLocked else { return }
            self.zoomOverviewGestureActive = false
            if !self.zoomPanelGestureActive { self.endZoomAreaGesture() }
        }
        zoomOverviewOverlay.onDragMarginLineX = { [weak self] screenX in
            guard let self, self.isZoomViewActive else { return }
            let doc = self.documentFrame
            guard doc.width > 1 else { return }
            let normX = (screenX - doc.minX) / doc.width
            self.zoomViewState.marginXDoc = normX
            let boundsX = self.zoomDocBoundsX
            // V155 (P2): the DRAGGED line stops at the constant spacing limit —
            // the other line never moves (no more "one line drags the other").
            self.zoomViewState.clampMarginLine(docMinX: boundsX.minX, docMaxX: boundsX.maxX,
                                               moving: .left)
            // V163: Derive marginPageOffset strictly AFTER clamping so syncZoomOverviewOverlay()
            // never feeds an unclamped offset back into applyReturnLineOffsets and pushes the right line.
            let pageRect = self.activeZoomPageDocRect
            if pageRect.width > 0.001 {
                self.zoomViewState.marginPageOffset =
                    max(0, min(1, (self.zoomViewState.marginXDoc - pageRect.minX) / pageRect.width))
            }
            // V164: Dismiss green Auto-Advance box whenever return lines are moved.
            self.dismissZoomAutoAdvancePreview()
            self.syncZoomOverviewOverlay()
        }
        zoomOverviewOverlay.onDragRightMarginLineX = { [weak self] screenX in
            guard let self, self.isZoomViewActive else { return }
            let doc = self.documentFrame
            guard doc.width > 1 else { return }
            let normX = (screenX - doc.minX) / doc.width
            self.zoomViewState.rightMarginXDoc = normX
            let boundsX = self.zoomDocBoundsX
            // V155 (P2): same constant limit, same direction-independent rule.
            self.zoomViewState.clampMarginLine(docMinX: boundsX.minX, docMaxX: boundsX.maxX,
                                               moving: .right)
            let pageRect = self.activeZoomPageDocRect
            if pageRect.width > 0.001 {
                self.zoomViewState.rightMarginPageOffset =
                    max(0, min(1, (pageRect.maxX - self.zoomViewState.rightMarginXDoc) / pageRect.width))
            }
            // V164: Dismiss green Auto-Advance box whenever return lines are moved.
            self.dismissZoomAutoAdvancePreview()
            self.syncZoomOverviewOverlay()
        }

        // Bottom Zoom Panel callbacks
        zoomViewPanel.maxTotalHeightProvider = { [weak self] in
            guard let self else { return 500 }
            let topBarEnd = self.upperGreenBaseHeight + self.secondBarHeight + self.resolvedStatusInset()
                + (self.compactStickyActive ? self.barHeight : (self.hasVisibleBar3Content && self.floatingDock == .top ? self.barHeight + 16 : 8))
            let minOverviewHeight: CGFloat = 110
            let maxAllowed = self.bounds.height - topBarEnd - minOverviewHeight
            let minPanel = ZoomViewPanelView.upperBarHeight + ZoomViewPanelView.minZoomAreaHeight + ZoomViewPanelView.lowerBarHeight
            return max(minPanel, maxAllowed)
        }
        // V105 (#10d): Vertical resizing of Zoom Area NEVER stretches or squashes content!
        // Keep `zoomRectDoc.width` fixed (constant magnification) and adjust ONLY `height`
        // (anchoring top edge when dragging lower handle, or bottom edge when dragging upper handle).
        zoomViewPanel.onHeightChanged = { [weak self] anchorTop in
            guard let self, self.isZoomViewActive else { return }
            self.dismissZoomAutoAdvancePreview()
            let oldRect = self.zoomViewState.zoomRectDoc
            self.layoutZoomViewOverlays()
            let newH = oldRect.width / self.zoomAreaAspect
            if anchorTop {
                self.zoomViewState.zoomRectDoc = CGRect(
                    x: oldRect.minX,
                    y: oldRect.minY,
                    width: oldRect.width,
                    height: newH)
            } else {
                self.zoomViewState.zoomRectDoc = CGRect(
                    x: oldRect.minX,
                    y: oldRect.maxY - newH,
                    width: oldRect.width,
                    height: newH)
            }
            let boundsX = self.zoomDocBoundsX
            self.zoomViewState.clamp(aspect: self.zoomAreaAspect,
                                     docHeightNorm: self.zoomDocHeightNorm,
                                     docMinX: boundsX.minX, docMaxX: boundsX.maxX,
                                     maxWidthNorm: self.zoomMaxPageWidthNorm)
            self.syncZoomOverviewOverlay()
            self.refreshZoomViewSlice(immediate: false)
        }
        zoomViewPanel.onShiftLeft = { [weak self] btn, wasPencil in
            guard let self, self.isZoomViewActive else { return }
            self.interactionFeedback(btn, pencil: wasPencil)
            self.zoomLineRightmostDocX = nil
            let boundsX = self.zoomDocBoundsX
            self.zoomViewState.shiftHorizontal(fraction: -0.75,
                                               docHeightNorm: self.zoomDocHeightNorm,
                                               aspect: self.zoomAreaAspect,
                                               docMinX: boundsX.minX, docMaxX: boundsX.maxX)
            self.zoomViewPanel.setBluePreview(visible: false, image: nil, animated: true)
            self.syncZoomOverviewOverlay()
            self.syncZoomAreaProjection(forceCommitted: false, allowsHighResolutionRefresh: true)
            self.zoomViewPanel.animateHorizontalShift(direction: -1,
                                                      newImage: self.zoomViewPanel.committedImageView.image)
            self.ensureZoomBoxVisibleInOverview(animated: true)
        }
        zoomViewPanel.onShiftRight = { [weak self] btn, wasPencil in
            guard let self, self.isZoomViewActive else { return }
            self.interactionFeedback(btn, pencil: wasPencil)
            self.zoomLineRightmostDocX = nil
            let boundsX = self.zoomDocBoundsX
            self.zoomViewState.shiftHorizontal(fraction: 0.75,
                                               docHeightNorm: self.zoomDocHeightNorm,
                                               aspect: self.zoomAreaAspect,
                                               docMinX: boundsX.minX, docMaxX: boundsX.maxX)
            self.zoomViewPanel.setBluePreview(visible: false, image: nil, animated: true)
            self.syncZoomOverviewOverlay()
            self.syncZoomAreaProjection(forceCommitted: false, allowsHighResolutionRefresh: true)
            self.zoomViewPanel.animateHorizontalShift(direction: 1,
                                                      newImage: self.zoomViewPanel.committedImageView.image)
            self.ensureZoomBoxVisibleInOverview(animated: true)
        }
        zoomViewPanel.onReturnLine = { [weak self] btn, wasPencil in
            guard let self, self.isZoomViewActive else { return }
            self.interactionFeedback(btn, pencil: wasPencil)
            self.zoomLineRightmostDocX = nil
            // V106 (#6) / V107 (#4): Enter button jumps IMMEDIATELY with NO animation!
            let boundsX = self.zoomDocBoundsX
            self.zoomViewState.advanceNewLine(docHeightNorm: self.zoomDocHeightNorm,
                                              aspect: self.zoomAreaAspect,
                                              docMinX: boundsX.minX, docMaxX: boundsX.maxX,
                                              docWidthMM: self.zoomDocWidthMM,
                                              automaticStep: self.zoomAutomaticLineStepNorm)
            self.zoomViewPanel.setBluePreview(visible: false, image: nil, animated: true)
            self.syncZoomOverviewOverlay()
            self.syncZoomAreaProjection(forceCommitted: false, allowsHighResolutionRefresh: true)
            self.zoomViewPanel.setCommittedImageImmediate(self.zoomViewPanel.committedImageView.image)
            self.ensureZoomBoxVisibleInOverview(animated: true)
        }
        zoomViewPanel.onClose = { [weak self] btn, wasPencil in
            guard let self else { return }
            self.interactionFeedback(btn, pencil: wasPencil)
            self.setZoomViewActive(false, animated: true)
        }
        zoomViewPanel.onMore = { [weak self] btn, wasPencil in
            guard let self, self.isZoomViewActive else { return }
            self.interactionFeedback(btn, pencil: wasPencil)
            if self.penPanel is ZoomMorePopoverViewController {
                self.closePenPanel(animated: true)
                return
            }
            self.dismissAllOpenPopovers(animated: false, restorePreparedTool: false)
            let activePattern = self.pages.indices.contains(self.activePageIndex)
                ? self.pages[self.activePageIndex].template.pattern : .blank
            let panel = ZoomMorePopoverViewController(
                lineHeightCM: self.zoomViewState.returnLineHeightCM,
                autoAdvanceEnabled: self.zoomViewState.autoAdvanceEnabled,
                autoLineHeightEnabled: self.zoomViewState.autoLineHeightEnabled,
                lineHeightTemplateSupported: activePattern.supportsAutomaticLineHeight)
            panel.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            panel.onResetMarginLine = { [weak self] in
                guard let self else { return }
                // V154 (P2): Reset moves BOTH lines to the TEMPLATE's standard
                // writing margin (e.g. the first grid/ruling column of a
                // "Mit Rand" squared/lined template) — NOT to the page edge.
                // Only templates without a margin (blank/ohne Rand/foreign)
                // fall back to the page edge, exactly like the automatic
                // width/template-change policy in `syncZoomOverviewOverlay`.
                let linePageIndex = self.zoomReturnLinePageIndex()
                let lineTemplate = self.pages.indices.contains(linePageIndex)
                    ? self.pages[linePageIndex].template : nil
                var marginOffset: CGFloat = 0
                if let t = lineTemplate, let marginMM = t.standardWritingMarginMM {
                    let templateWidthMM = max(1.0, CGFloat(t.physicalSizeMM.width))
                    marginOffset = max(0, min(1, marginMM / templateWidthMM))
                }
                self.zoomViewState.marginPageOffset = marginOffset
                self.zoomViewState.rightMarginPageOffset = marginOffset
                // V164: Dismiss green Auto-Advance box whenever return lines are reset.
                self.dismissZoomAutoAdvancePreview()
                // `syncZoomOverviewOverlay` re-applies the offsets onto the
                // authoritative return-line page rect immediately afterwards.
                self.syncZoomOverviewOverlay()
            }
            panel.onAutoLineHeightToggled = { [weak self] enabled in
                guard let self else { return }
                self.zoomViewState.autoLineHeightEnabled = enabled
            }
            panel.onLineHeightChanged = { [weak self] cm in
                self?.zoomViewState.returnLineHeightCM = cm
            }
            panel.onAutoAdvanceToggled = { [weak self] enabled in
                guard let self else { return }
                self.zoomViewState.autoAdvanceEnabled = enabled
                if !enabled {
                    self.dismissZoomAutoAdvancePreview()
                }
            }
            self.showPenPanel(panel, from: btn, forSelection: false, forBar2Anchor: false)
        }
        zoomViewPanel.onDismissBluePreview = { [weak self] btn, wasPencil in
            guard let self else { return }
            self.interactionFeedback(btn, pencil: wasPencil)
            self.dismissZoomAutoAdvancePreview()
        }
        zoomViewPanel.onZoomAreaGestureBegan = { [weak self] in
            guard let self, !self.zoomNavigationPencilLocked else { return }
            self.zoomPanelGestureActive = true
            self.beginZoomAreaGesture()
        }
        zoomViewPanel.onZoomAreaPanDelta = { [weak self] delta in
            self?.panZoomAreaByScreenDelta(delta)
        }
        zoomViewPanel.onZoomAreaPinch = { [weak self] relScale, anchor in
            guard let self, self.isZoomViewActive, relScale > 0.05 else { return }
            let area = self.zoomViewPanel.zoomArea.bounds
            guard area.width > 1, area.height > 1 else { return }
            self.pinchZoomArea(scale: relScale,
                anchor: CGPoint(x: max(0, min(1, anchor.x / area.width)),
                                y: max(0, min(1, anchor.y / area.height))))
        }
        zoomViewPanel.onZoomAreaGestureEnded = { [weak self] velocity in
            guard let self, !self.zoomNavigationPencilLocked else { return }
            let area = self.zoomViewPanel.zoomArea.bounds
            let rect = self.zoomViewState.zoomRectDoc
            self.zoomAreaReleaseVelocity = CGPoint(
                x: -velocity.x / max(1, area.width) * rect.width,
                y: -velocity.y / max(1, area.height) * rect.height)
            self.zoomPanelGestureActive = false
            if !self.zoomOverviewGestureActive { self.endZoomAreaGesture() }
        }
        zoomViewPanel.onPencilBeganInZoomArea = { [weak self] touch, locInZoom, inBluePreview in
            self?.beginZoomAreaPencilTouch(touch, locInZoom: locInZoom, inBluePreview: inBluePreview)
        }
        zoomViewPanel.onPencilMovedInZoomArea = { [weak self] touch, event, _ in
            guard let self, self.isZoomAreaDrawing else { return }
            self.touchesMoved([touch], with: event)
        }
        zoomViewPanel.onPencilEndedInZoomArea = { [weak self] touch, _ in
            guard let self, self.isZoomAreaDrawing else { return }
            self.touchesEnded([touch], with: nil)
        }
        zoomViewPanel.onPencilCancelledInZoomArea = { [weak self] touch in
            guard let self, self.isZoomAreaDrawing else { return }
            self.touchesCancelled([touch], with: nil)
        }
        zoomViewPanel.onPencilHoverInZoomArea = { [weak self] locInZoom, active in
            guard let self, self.isZoomViewActive else { return }
            if active {
                AppSettingsStore.shared.recordApplePencilInputIfNeeded()
            }
            guard self.activePencil == nil, !self.isZoomAreaDrawing else { return }
            // V105 (#10a): Update BOTH hoverOverlay & previewOverlay locations so Apple Pencil
            // hover nib + eraser preview follow the tip live inside Zoom Area!
            let ptInSelf = self.zoomViewPanel.zoomArea.convert(locInZoom, to: self)
            self.hoverActive = active
            if active {
                let now = CACurrentMediaTime()
                if let prevPt = self.lastAirborneHoverPoint, self.lastAirborneHoverTime > 0 {
                    let dt = now - self.lastAirborneHoverTime
                    if dt > 0.001 && dt < 0.25 {
                        let instantSpeed = hypot(ptInSelf.x - prevPt.x, ptInSelf.y - prevPt.y) / CGFloat(dt)
                        self.airborneHoverSpeedPtPerSec = self.airborneHoverSpeedPtPerSec * 0.45 + instantSpeed * 0.55
                    } else if dt >= 0.25 {
                        self.airborneHoverSpeedPtPerSec = 0
                    }
                } else {
                    self.airborneHoverSpeedPtPerSec = 0
                }
                self.lastAirborneHoverPoint = ptInSelf
                self.lastAirborneHoverTime = now
                self.pencilPosition = ptInSelf
                self.hoverOverlay.location = ptInSelf
                self.previewOverlay.location = ptInSelf
            } else {
                self.lastAirborneHoverPoint = nil
                self.airborneHoverSpeedPtPerSec = 0
            }
            self.updateHoverCursor()
        }
        zoomViewPanel.liveOverlay.drawHandler = { [weak self] ctx, bounds in
            self?.drawZoomAreaLiveStroke(in: ctx, bounds: bounds)
        }
    }

    func toggleZoomView(animated: Bool) {
        // V104 (#15): Activating/toggling Zoom View reliably closes any open popover/window!
        dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
        setZoomViewActive(!isZoomViewActive, animated: animated)
    }

    func setZoomViewActive(_ active: Bool, animated: Bool) {
        guard isZoomViewActive != active else { return }
        if active {
            guard !isReadOnlyMode else { return }
            // Mutual exclusion with Ruler
            if isRulerVisible { setRulerVisible(false, animated: animated) }
            // Mutual exclusion with Lasso, Text, Objects, Images, Forms, Notes, Laser, Tables:
            // automatically switch to Main Pen when activating Zoom View from any of those!
            if preparedTool != nil || tool == .lasso {
                select(.fineliner, from: nil, pencilGesture: false)
            }
            if !selectedIDs.isEmpty { clearSelection() }
            if editingTextStrokeID != nil {
                commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
            }
        }
        isZoomViewActive = active
        isZoomAreaDrawing = false
        squeezeRing.isZoomViewActive = active
        refreshBar2UtilityActiveIcons()
        syncBar2CustomToolbarState(animated: animated)
        updateFingerScrollViewTouchPolicy()

        if active {
            zoomViewPanel.showsDrawShapeNotice = (tool == .drawShape)
            if !hasInitializedZoomPanelHeights {
                // V152 (P2 #7): The two bars' heights ARE remembered across app
                // restarts (written when a bar drag finishes). First ever launch falls
                // back to the classic session defaults. `layoutZoomViewOverlays` still
                // trims an oversized restore down to the legal maximum.
                let savedArea = UserDefaults.standard.double(forKey: ZoomViewPanelView.areaHeightDefaultsKey)
                let savedPalm = UserDefaults.standard.double(forKey: ZoomViewPanelView.palmRestDefaultsKey)
                let defaultZoomH = max(ZoomViewPanelView.minZoomAreaHeight,
                                       min(320, floor(bounds.height * 0.25)))
                let defaultPalmH = max(36, safeAreaInsets.bottom + 36)
                zoomViewPanel.zoomAreaHeight = savedArea >= ZoomViewPanelView.minZoomAreaHeight
                    ? CGFloat(savedArea) : defaultZoomH
                zoomViewPanel.palmRestHeight = savedPalm >= 0 ? CGFloat(savedPalm) : defaultPalmH
                hasInitializedZoomPanelHeights = true
            }
            zoomOverviewOverlay.isHidden = false
            zoomViewPanel.isHidden = false
            insertSubview(zoomOverviewOverlay, aboveSubview: rulerOverlay)
            insertSubview(zoomViewPanel, aboveSubview: zoomOverviewOverlay)
            // V105 (#10a & #15): Keep previewOverlay (hover nib) & selectionBar above Zoom View Panel!
            if selectionBar.superview === self {
                insertSubview(selectionBar, aboveSubview: zoomViewPanel)
            }
            if previewOverlay.superview === self && hoverOverlay.superview === self {
                insertSubview(previewOverlay, belowSubview: hoverOverlay)
            }
            // Keep docked Sidebar, Bar 2, Bar 3, Popovers, Squeeze Ring, Hover strictly above Zoom View!
            if isSidebarOpen && !sidebarPresentedAsSheet && pagesSidebar.superview === self {
                insertSubview(pagesSidebar, belowSubview: barContainer)
            }
            layoutZoomViewOverlays()
            // V116 (#7): The zoom itself is NEVER persisted — after an app restart it
            // is gone. V152 (P2 #7): a session zoom (Zoom View already activated once
            // in this app run) is kept EXACTLY as the user left it; only the very first
            // activation after launch derives a fresh zoom from the current template so
            // that 2 lines fit between the bars, centered on the screen.
            if hasZoomViewBeenActivated {
                // V153: The session zoom LEVEL (box width) is kept, but the box
                // ALWAYS re-appears centered on the document point under the
                // SCREEN CENTER — never at a stale position from an earlier
                // activation ("taucht manchmal an veralteten Stellen auf").
                // `centerZoomRectOnCurrentOverview(keepWidth:)` re-clamps to the
                // document bounds internally, exactly like the old clamp did.
                centerZoomRectOnCurrentOverview(keepWidth: true)
            } else {
                centerZoomRectOnCurrentOverview(twoLineDerived: true)
                hasZoomViewBeenActivated = true
            }
            syncZoomOverviewOverlay()
            refreshZoomViewSlice(immediate: true)

            if animated {
                let slideH = zoomViewPanel.totalHeight
                zoomViewPanel.alpha = 1
                zoomViewPanel.transform = CGAffineTransform(translationX: 0, y: slideH)
                zoomOverviewOverlay.alpha = 0
                UIView.animate(withDuration: 0.26, delay: 0,
                               usingSpringWithDamping: 0.90, initialSpringVelocity: 0.2,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    self.zoomViewPanel.transform = .identity
                    self.zoomOverviewOverlay.alpha = 1
                    self.zoomViewSelectedTile.alpha = 1
                }
            } else {
                zoomViewPanel.alpha = 1
                zoomViewPanel.transform = .identity
                zoomOverviewOverlay.alpha = 1
                zoomViewSelectedTile.alpha = 1
            }
        } else {
            dismissZoomAutoAdvancePreview()
            // V116 (#7): A running elastic settle must not keep mutating the box after the
            // Zoom View has been closed.
            stopZoomAreaSettle()
            zoomAreaGestureRect = nil
            zoomOverviewGestureActive = false
            zoomPanelGestureActive = false
            if !isPencilCanvasLocked {
                ownedPan?.isEnabled = true
                ownedPinch?.isEnabled = true
            }
            zoomSliceWorkItem?.cancel()
            zoomSliceWorkItem = nil
            zoomHandoffClearWork?.cancel()
            zoomHandoffClearWork = nil
            zoomHandoffStrokes.removeAll()
            zoomUpperOverviewRefreshWork?.cancel()
            zoomUpperOverviewRefreshWork = nil
            zoomProjectionPageIndex = -1
            zoomProjectionRevision = nil
            zoomProjectionStrokeCount = 0
            zoomLineRightmostDocX = nil
            // V152 (P2 #6): A slice key from a previous session must never skip the
            // first composite of the next one.
            zoomCommittedSliceKey = nil
            zoomNeighborBakeInFlight.removeAll()
            if pencilKitProjection.superview != nil {
                pencilKitProjection.setPageFrame(pageFrame, viewport: canvasRect,
                                                 allowsHighResolutionRefresh: true)
            }
            if penPanel is ZoomMorePopoverViewController {
                closePenPanel(animated: animated)
            }
            if animated {
                let slideH = zoomViewPanel.totalHeight
                UIView.animate(withDuration: 0.22, delay: 0,
                               options: [.beginFromCurrentState, .curveEaseIn, .allowUserInteraction]) {
                    self.zoomViewPanel.transform = CGAffineTransform(translationX: 0, y: slideH)
                    self.zoomOverviewOverlay.alpha = 0
                    self.zoomViewSelectedTile.alpha = 0
                } completion: { _ in
                    if !self.isZoomViewActive {
                        self.zoomViewPanel.isHidden = true
                        self.zoomViewPanel.transform = .identity
                        self.zoomOverviewOverlay.isHidden = true
                    }
                }
            } else {
                zoomViewPanel.isHidden = true
                zoomViewPanel.transform = .identity
                zoomOverviewOverlay.isHidden = true
                zoomOverviewOverlay.alpha = 0
                zoomViewSelectedTile.alpha = 0
            }
        }
        // V152 (P2 #3): The resting scroll extent now depends on whether the Zoom Panel
        // covers the bottom of the canvas — re-apply the insets on toggle so the
        // document END is reachable while the Zoom View is open (and the normal extent
        // returns when it closes). `syncFingerScrollViewGeometry` preserves the pan,
        // so the document never jumps — the extent simply grows/shrinks.
        lastFingerCanvasRect = .zero
        syncFingerScrollViewGeometry()
        updateHoverCursor()
    }

    func updateZoomViewTilePress() {
        guard let zoomBtn = bar2UtilityButtons.first(where: { $0.0 == .zoomView })?.1 else { return }
        let pressed = zoomBtn.isHighlighted && isZoomViewActive
        UIView.animate(withDuration: pressed ? 0.08 : 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.zoomViewSelectedTile.transform = pressed ? CGAffineTransform(scaleX: 0.90, y: 0.90) : .identity
        }
    }

    func layoutZoomViewOverlays() {
        guard isZoomViewActive else { return }
        // V104 (#16): Left Sidebar ALWAYS takes priority and shifts Zoom View cleanly to the right!
        let leftX = activeSidebarWidth
        let availW = max(200, bounds.width - leftX)
        let maxTotal = zoomViewPanel.maxTotalHeightProvider?() ?? (bounds.height * 0.65)
        if zoomViewPanel.totalHeight > maxTotal {
            let overflow = zoomViewPanel.totalHeight - maxTotal
            let trimPalm = min(zoomViewPanel.palmRestHeight, overflow)
            zoomViewPanel.palmRestHeight -= trimPalm
            let rem = overflow - trimPalm
            if rem > 0 {
                zoomViewPanel.zoomAreaHeight = max(ZoomViewPanelView.minZoomAreaHeight,
                                                   zoomViewPanel.zoomAreaHeight - rem)
            }
        }
        let oldAspect = zoomAreaAspect
        let panelH = zoomViewPanel.totalHeight
        zoomViewPanel.bounds = CGRect(origin: .zero, size: CGSize(width: availW, height: panelH))
        zoomViewPanel.center = CGPoint(x: leftX + availW * 0.5, y: bounds.height - panelH * 0.5)
        zoomViewPanel.setNeedsLayout()
        zoomViewPanel.layoutIfNeeded()
        // V108 (#3): When the window narrows or the sidebar opens/closes, Zoom Area's aspect
        // ratio changes — immediately rescale `zoomRectDoc` to match `newAspect` so the Green Box
        // never distorts or shows different horizontal bounds than the Zoom Area!
        let newAspect = zoomAreaAspect
        if abs(newAspect - oldAspect) > 0.002, zoomViewState.zoomRectDoc.height > 0.0001 {
            let oldRect = zoomViewState.zoomRectDoc
            let newW = oldRect.height * newAspect
            zoomViewState.zoomRectDoc = CGRect(
                x: oldRect.midX - newW * 0.5,
                y: oldRect.minY,
                width: newW,
                height: oldRect.height)
            let boundsX = zoomDocBoundsX
            zoomViewState.clamp(aspect: newAspect, docHeightNorm: zoomDocHeightNorm,
                                docMinX: boundsX.minX, docMaxX: boundsX.maxX,
                                maxWidthNorm: zoomMaxPageWidthNorm)
        }
        zoomOverviewOverlay.frame = bounds
        syncZoomOverviewOverlay()
        if abs(newAspect - oldAspect) > 0.002 {
            syncZoomAreaProjection(forceCommitted: false, allowsHighResolutionRefresh: true)
        }
    }

    /// V152 (P2 #7): Box width so that exactly TWO template lines fit vertically
    /// between the two bars of the Zoom View. Own templates use their real automatic
    /// line spacing. V158 (P2d): foreign templates (blank/imported) no longer use a
    /// blind 10 mm — that made the default box 20 mm tall, i.e. room for FOUR writing
    /// lines instead of two ("zu riesig"). They now use the app's own writing-line
    /// step (the Enter-key line height, 0.5 cm default), so the default zoom frames
    /// exactly two writing lines like a squared page frames two squares.
    /// The caller runs the result through `clamp`, so the zoom min/max are respected.
    func deriveTwoLineZoomWidth(aspect: CGFloat) -> CGFloat {
        let widthMM = max(10.0, zoomDocWidthMM)
        let pattern = pages.indices.contains(activePageIndex)
            ? pages[activePageIndex].template.pattern : page.template.pattern
        let stepNorm: CGFloat
        if let stepMM = pattern.automaticLineStepMillimeters, stepMM > 0.01 {
            stepNorm = stepMM / widthMM
        } else {
            // Fremdvorlage (Leer/Importiert): die eigene SchreibZeilenhöhe
            // der App (Enter-Sprung, Standard 0,5 cm) — genau zwei Zeilen.
            stepNorm = zoomViewState.effectiveReturnLineStepNorm(docWidthMM: widthMM,
                                                                 automaticStep: nil)
        }
        return 2 * stepNorm * max(0.25, aspect)
    }

    func centerZoomRectOnCurrentOverview(preferMaximumZoom: Bool = false,
                                                 keepWidth: Bool = false,
                                                 twoLineDerived: Bool = false) {
        let aspect = zoomAreaAspect
        let activeRect = activeZoomPageDocRect
        // V116 (#7): 0.32 ≈ the deepest allowed magnification (30 % of the sheet).
        // V152 (P2 #7): `twoLineDerived` replaces the fixed fractions — the first
        // activation after launch frames exactly 2 lines between the bars.
        let boxW: CGFloat
        if twoLineDerived {
            boxW = deriveTwoLineZoomWidth(aspect: aspect)
        } else {
            boxW = keepWidth
                ? zoomViewState.zoomRectDoc.width
                : (preferMaximumZoom ? min(activeRect.width * 0.32, 0.44)
                                     : min(activeRect.width * 0.68, 0.44))
        }
        let boxH = boxW / aspect
        let doc = documentFrame
        let overviewBottom = isZoomViewActive ? zoomViewPanel.frame.minY : canvasRect.maxY
        let overviewCenter = CGPoint(x: activeSidebarWidth + max(1, bounds.width - activeSidebarWidth) * 0.5,
                                     y: (canvasRect.minY + overviewBottom) * 0.5)
        let docCenterX = doc.width > 1 ? (overviewCenter.x - doc.minX) / doc.width : activeRect.midX
        let docCenterY = doc.width > 1 ? (overviewCenter.y - doc.minY) / doc.width : activeRect.midY
        zoomViewState.zoomRectDoc = CGRect(
            x: docCenterX - boxW * 0.5,
            y: docCenterY - boxH * 0.5,
            width: boxW,
            height: boxH)
        zoomViewState.autoAdvancePreviewActive = false
        let boundsX = zoomDocBoundsX
        if twoLineDerived {
            zoomViewState.clampTwoLineBoxPosition(aspect: aspect,
                                                  docHeightNorm: zoomDocHeightNorm,
                                                  docMinX: boundsX.minX,
                                                  docMaxX: boundsX.maxX,
                                                  maxWidthNorm: zoomMaxPageWidthNorm)
        } else {
            zoomViewState.clamp(aspect: aspect, docHeightNorm: zoomDocHeightNorm,
                                docMinX: boundsX.minX, docMaxX: boundsX.maxX,
                                maxWidthNorm: zoomMaxPageWidthNorm)
        }
    }

    func moveZoomRectToPage(at targetIndex: Int) {
        let pRects = zoomPageDocRects
        guard pRects.indices.contains(targetIndex) else { return }
        let targetRect = pRects[targetIndex]
        let oldRect = zoomViewState.zoomRectDoc
        let boxW = min(targetRect.width, max(0.05, oldRect.width))
        let boxH = boxW / max(0.25, zoomAreaAspect)
        let marginX = min(targetRect.width * 0.10, 0.04)
        let marginY = min(targetRect.height * 0.12, 0.06)
        let minX = targetRect.minX + marginX
        let maxX = max(targetRect.minX, targetRect.maxX - boxW)
        let minY = targetRect.minY + marginY
        let maxY = max(targetRect.minY, targetRect.maxY - boxH)
        let nextX = min(maxX, max(targetRect.minX, minX))
        let nextY = min(maxY, max(targetRect.minY, minY))
        zoomViewState.zoomRectDoc = CGRect(x: nextX, y: nextY, width: boxW, height: boxH)
        zoomViewState.autoAdvancePreviewActive = false
        let boundsX = zoomDocBoundsX
        zoomViewState.clamp(aspect: zoomAreaAspect,
                            docHeightNorm: zoomDocHeightNorm,
                            docMinX: boundsX.minX,
                            docMaxX: boundsX.maxX,
                            maxWidthNorm: zoomMaxPageWidthNorm)
    }

    /// V110 (#4b) / V164: When the green zoom box lies wholly or partially outside the visible upper
    /// overview viewport (above `zoomViewPanel`, including when hidden behind the panel), smoothly
    /// glides `fingerScrollView` by the MINIMAL delta needed to bring the green box cleanly back inside.
    func ensureZoomBoxVisibleInOverview(animated: Bool, attempt: Int = 0) {
        guard isZoomViewActive else { return }
        if animated { zoomBoxPendingVisibilityAnimated = true }
        // V167: If residual inertia / paper motion is winding down while the user
        // is NOT touching the screen (or a resting palm shouldn't block Pencil writing in Zoom Area),
        // stop it immediately so auto-scroll runs reliably.
        let zoomPencilControlling = isZoomAreaDrawing || zoomNavigationPencilLocked
        let userActivelyTouching = (!zoomPencilControlling && ownedNavigationActive) ||
            fingerScrollView.isDragging || fingerScrollView.isZooming
        if attempt == 0 {
            zoomBoxVisibilityRetryPending = false
        }
        if !userActivelyTouching {
            if ownedNavigationActive {
                stopOwnedMotion()
                ownedNavigationActive = false
                finishMetalCompositingNavigation()
            } else if ownedMotionLink != nil {
                stopOwnedMotion()
            }
            if ownedGlideLink != nil && !isZoomVisibilityGlide { stopOwnedGlide() }
            if fingerScrollView.isDecelerating {
                fingerScrollView.setContentOffset(fingerScrollView.contentOffset, animated: false)
            }
            if paperMotionOwnsConsumers || paperMotion.isAnimating || nativePaperMotionActive {
                cancelPaperMotionForGesture()
            }
            settlingFingerScrollInsets = false
            fingerInsetSettleRetry?.invalidate()
            fingerInsetSettleRetry = nil
            isAnimatingPageJump = false
        }
        let motionBlocked = (!zoomPencilControlling && ownedNavigationActive) ||
            ownedMotionLink != nil ||
            (ownedGlideLink != nil && !isZoomVisibilityGlide) ||
            fingerScrollView.isDragging || fingerScrollView.isZooming ||
            fingerScrollView.isDecelerating || paperMotion.isAnimating ||
            nativePaperMotionActive || settlingFingerScrollInsets
        guard !motionBlocked, pageSize.width > 0, canvasRect.height > 0 else {
            if motionBlocked, attempt < 80 {
                let nextAttempt = attempt + 1
                if !zoomBoxVisibilityRetryPending {
                    zoomBoxVisibilityRetryPending = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                        guard let self else { return }
                        self.zoomBoxVisibilityRetryPending = false
                        self.ensureZoomBoxVisibleInOverview(
                            animated: self.zoomBoxPendingVisibilityAnimated,
                            attempt: nextAttempt)
                    }
                }
            }
            return
        }
        zoomBoxVisibilityRetryPending = false
        let useAnimation = animated || zoomBoxPendingVisibilityAnimated
        zoomBoxPendingVisibilityAnimated = false
        layoutIfNeeded()
        zoomViewPanel.layoutIfNeeded()

        let doc = liveDocumentScreenFrame(from: fingerScrollView)
        guard doc.width > 1 else { return }
        let r = zoomViewState.zoomRectDoc
        let greenBox = CGRect(
            x: doc.minX + r.minX * doc.width,
            y: doc.minY + r.minY * doc.width,
            width: r.width * doc.width,
            height: r.height * doc.width)

        let margin: CGFloat = 14
        let safeTop = canvasRect.minY + margin
        let panelTop: CGFloat
        if zoomViewPanel.superview != nil, !zoomViewPanel.isHidden,
           zoomViewPanel.frame.minY > canvasRect.minY + 40 {
            panelTop = zoomViewPanel.frame.minY
        } else {
            panelTop = bounds.maxY
        }
        let safeBottom = max(safeTop + 20, panelTop - margin)
        let safeLeft = activeSidebarWidth + margin
        let safeRight = max(safeLeft + 20, bounds.width - margin)

        // V167: Snap zoom to >= effectiveMinimumZoom FIRST and project the final greenBox size about
        // its center before clamping into [safeLeft..safeRight] / [safeTop..safeBottom]
        // so zoomed-out (< 100%) auto-scroll lands the full green box cleanly inside.
        let curZoom = max(0.15, fingerScrollView.zoomScale)
        let finalZoom = min(effectiveMaximumZoom, max(effectiveMinimumZoom, curZoom))
        let zoomNeedsSnap = abs(finalZoom - curZoom) > 0.002
        let scaleRatio = finalZoom / curZoom
        let finalDocWidth = doc.width * scaleRatio
        let newGreenBox = CGRect(
            x: greenBox.midX - (r.width * finalDocWidth) * 0.5,
            y: greenBox.midY - (r.height * finalDocWidth) * 0.5,
            width: r.width * finalDocWidth,
            height: r.height * finalDocWidth)

        var dy: CGFloat = 0
        if newGreenBox.height >= (safeBottom - safeTop) {
            let dyTop = newGreenBox.minY - safeTop
            let dyBottom = newGreenBox.maxY - safeBottom
            dy = abs(dyTop) <= abs(dyBottom) ? dyTop : dyBottom
        } else if newGreenBox.minY < safeTop + 2 {
            dy = newGreenBox.minY - safeTop
        } else if newGreenBox.maxY > safeBottom - 2 {
            dy = newGreenBox.maxY - safeBottom
        }

        var dx: CGFloat = 0
        if newGreenBox.width >= (safeRight - safeLeft) {
            let dxLeft = newGreenBox.minX - safeLeft
            let dxRight = newGreenBox.maxX - safeRight
            dx = abs(dxLeft) <= abs(dxRight) ? dxLeft : dxRight
        } else if newGreenBox.minX < safeLeft {
            dx = newGreenBox.minX - safeLeft
        } else if newGreenBox.maxX > safeRight {
            dx = newGreenBox.maxX - safeRight
        }

        guard abs(dx) >= 1.5 || abs(dy) >= 1.5 || zoomNeedsSnap else { return }

        let zoomShiftX = r.midX * doc.width * (scaleRatio - 1)
        let zoomShiftY = r.midY * doc.width * (scaleRatio - 1)
        let rawTarget = CGPoint(
            x: fingerScrollView.contentOffset.x + dx + zoomShiftX,
            y: fingerScrollView.contentOffset.y + dy + zoomShiftY)
        let finalInsets = restingFingerScrollViewInsets(for: finalZoom, verticalOffset: rawTarget.y)
        let finalTarget = clampedFingerOffset(rawTarget, for: finalInsets, zoomScale: finalZoom)
        guard zoomNeedsSnap ||
              hypot(finalTarget.x - fingerScrollView.contentOffset.x,
                    finalTarget.y - fingerScrollView.contentOffset.y) >= 1.0 else {
            if ownedGlideLink != nil && isZoomVisibilityGlide { stopOwnedGlide() }
            return
        }

        if useAnimation {
            if ownedGlideLink != nil && isZoomVisibilityGlide &&
               abs(ownedGlideTargetZoom - finalZoom) < 0.002 &&
               hypot(ownedGlideTargetOffset.x - finalTarget.x,
                     ownedGlideTargetOffset.y - finalTarget.y) < 2.0 {
                return
            }
            // V163 / V164 / V175: Pre-render the destination frame in Metal before starting
            // the DisplayLink glide so overview auto-scroll glides smoothly with zero clipping.
            let startOffset = fingerScrollView.contentOffset
            let startFrame = pageFrame(forScrollOffset: startOffset, zoomScale: curZoom)
            let targetFrame = pageFrame(forScrollOffset: finalTarget, zoomScale: finalZoom)
            let minSpanZoom = min(curZoom, finalZoom)
            let glideInsets = UIEdgeInsets(
                top: max(finalInsets.top, -startOffset.y, -finalTarget.y),
                left: max(finalInsets.left, -startOffset.x, -finalTarget.x),
                bottom: max(finalInsets.bottom,
                            startOffset.y + canvasRect.height - documentLayout.contentSize.height * minSpanZoom,
                            finalTarget.y + canvasRect.height - documentLayout.contentSize.height * minSpanZoom),
                right: max(finalInsets.right,
                           startOffset.x + canvasRect.width - documentLayout.contentSize.width * minSpanZoom,
                           finalTarget.x + canvasRect.width - documentLayout.contentSize.width * minSpanZoom))
            syncingFingerScrollView = true
            UIView.performWithoutAnimation {
                self.fingerScrollView.contentInset = glideInsets
            }
            syncingFingerScrollView = false
            if isMetalEngineActive {
                metalPageScene.setCommittedStrokes(page.strokes, aspect: page.template.aspectRatio)
                renderMetalPageRectInSelf(targetFrame, syncWithTransaction: true)
                compositeMetalCanvas(to: startFrame)
            }
            startOwnedGlide(toOffset: finalTarget, zoom: finalZoom, duration: 0.26)
            isZoomVisibilityGlide = true
        } else {
            stopOwnedGlide()
            syncingFingerScrollView = true
            fingerScrollView.contentInset = finalInsets
            syncingFingerScrollView = false
            applyOwnedFrame(offset: finalTarget, zoom: finalZoom)
            adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: true)
            syncZoomOverviewOverlay()
        }
    }

    func syncZoomOverviewOverlay() {
        guard isZoomViewActive else { return }
        let doc = visibleDocumentScreenFrame
        let r = zoomViewState.zoomRectDoc
        let greenBox = CGRect(
            x: doc.minX + r.minX * doc.width,
            y: doc.minY + r.minY * doc.width,
            width: r.width * doc.width,
            height: r.height * doc.width)
        // V116 (#7): The return lines only span the page the Zoom View is mostly on, so
        // they never run through neighbouring pages in a stacked multi-page document.
        let linePage = zoomReturnLinePageDocRect
        // V152 (P2 #2/#4): Return-line position policy.
        // - Navigate onto a page with the SAME width: the lines stay exactly where they are.
        // - A page with a DIFFERENT width (or the first display): reset — own templates
        //   switched to "Mit Rand" automatically get the standard position at their
        //   margin; every other template falls back to the page edge.
        let linePageIndex = zoomReturnLinePageIndex()
        // V153 (P2 #2 fix): The reset key is the FULL template signature
        // (pattern + physical size + standard margin), not just the page width.
        // Switching between "Mit Rand" and "ohne Rand" templates at the SAME
        // width now resets the return lines too, and the policy is re-checked
        // on every sync instead of only when the width changes.
        let lineTemplate = pages.indices.contains(linePageIndex)
            ? pages[linePageIndex].template : nil
        let templateKey: String = {
            guard let t = lineTemplate else { return "-" }
            let margin = t.standardWritingMarginMM.map { String(format: "%.2f", $0) } ?? "none"
            return "\(t.pattern)|\(t.physicalSizeMM.width)x\(t.physicalSizeMM.height)|\(margin)"
        }()
        if templateKey != lastReturnLineTemplateKey {
            lastReturnLineTemplateKey = templateKey
            var marginOffset: CGFloat = 0
            if let t = lineTemplate, let marginMM = t.standardWritingMarginMM {
                let templateWidthMM = max(1.0, CGFloat(t.physicalSizeMM.width))
                marginOffset = max(0, min(1, marginMM / templateWidthMM))
            }
            zoomViewState.marginPageOffset = marginOffset
            zoomViewState.rightMarginPageOffset = marginOffset
        }
        zoomViewState.applyReturnLineOffsets(toPage: linePage)
        let marginX = doc.minX + zoomViewState.marginXDoc * doc.width
        let rightMarginX = doc.minX + zoomViewState.rightMarginXDoc * doc.width
        let overviewViewport = CGRect(
            x: activeSidebarWidth,
            y: canvasRect.minY,
            width: max(1, bounds.width - activeSidebarWidth),
            height: max(1, zoomViewPanel.frame.minY - canvasRect.minY))
        // V155 (P2, two-page fix): the return lines are drawn on EVERY page the
        // green box intersects — before, only the dominant-overlap page showed
        // a line, so in a two-page document the overview "showed only one page".
        // The union span drives grips/hit-range, the per-page spans drive the
        // line paths (each line stops at its page edge, never floating over
        // the grey gap between pages).
        let boxPageIdxs = zoomIntersectingPageIdxs(docRect: r)
        let lineSpansY: [(minY: CGFloat, maxY: CGFloat)] = boxPageIdxs.isEmpty
            ? [(minY: doc.minY + linePage.minY * doc.width,
                maxY: doc.minY + linePage.maxY * doc.width)]
            : boxPageIdxs.map { idx in
                let pRect = zoomPageDocRects[idx]
                return (minY: doc.minY + pRect.minY * doc.width,
                        maxY: doc.minY + pRect.maxY * doc.width)
              }
        let unionMinY = lineSpansY.map { $0.minY }.min() ?? (doc.minY + linePage.minY * doc.width)
        let unionMaxY = lineSpansY.map { $0.maxY }.max() ?? (doc.minY + linePage.maxY * doc.width)
        zoomOverviewOverlay.updateGeometry(
            greenBox: greenBox,
            marginX: marginX,
            docMinY: unionMinY,
            docMaxY: unionMaxY,
            overviewViewport: overviewViewport,
            rightMarginX: rightMarginX,
            pageSpansY: lineSpansY)
        let edge = min(linePage.maxX, zoomViewState.rightMarginXDoc)
        let visible = min(1, max(0, (edge - r.minX) / max(0.00001, r.width)))
        zoomViewPanel.updateReturnLines(left: zoomViewState.marginXDoc, right: zoomViewState.rightMarginXDoc,
                                        pageMinY: linePage.minY, pageMaxY: linePage.maxY,
                                        docRect: r, previewFraction: 0.35 * visible)
        // V158 (P2): the return lines must ALSO live in the visible-area
        // preview box — even while no auto-advance slide is active. Feed the
        // strip with the box's own document rect so the two solid lines stay
        // exactly on the return lines of the current zoom view.
        let stripDoc = zoomViewState.autoAdvancePreviewDocRect()
        if stripDoc.width > 0.0001 {
            zoomViewPanel.updateAutoAdvanceReturnLines(docRect: stripDoc,
                                                       leftX: zoomViewState.marginXDoc,
                                                       rightX: zoomViewState.rightMarginXDoc)
        }
        let boundsX = zoomDocBoundsX
        zoomViewPanel.updateNavigationAvailability(
            canLeft: zoomViewState.canShiftLeft(docMinX: boundsX.minX),
            canRight: zoomViewState.canShiftRight(docMaxX: boundsX.maxX))
    }

    // MARK: - V116 (#7): Elastic pan/zoom inside the Zoom Area
    // (`zoomAreaGestureRect` / `zoomAreaSettleTarget` are stored on the class itself —
    // this MARK lives in an extension, where stored properties are not allowed.)

    func zoomAreaWidthLimits() -> (min: CGFloat, max: CGFloat) {
        let span = max(0.2, zoomDocBoundsX.maxX - zoomDocBoundsX.minX)
        let pageCap = zoomMaxPageWidthNorm
        let maxWidth = min(ZoomViewState.maxBoxWidthNorm * pageCap, span, pageCap,
                           max(ZoomViewState.minBoxWidthNorm, zoomDocHeightNorm * max(0.25, zoomAreaAspect)))
        return (min(ZoomViewState.minBoxWidthNorm, maxWidth), maxWidth)
    }

    // The zoom ratio is inverse box width. Use the same rubber-band curves as
    // the page and retain the uncompressed state until the gesture ends.
    func displayedZoomAreaRect(_ raw: CGRect) -> CGRect {
        let limits = zoomAreaWidthLimits()
        let minScale = 1 / limits.max, maxScale = 1 / limits.min
        let scale = 1 / max(0.00001, raw.width)
        let displayedScale: CGFloat
        if scale > maxScale {
            let d = maxScale * 0.34, x = scale - maxScale
            displayedScale = maxScale + d * x / (d + x)
        } else if scale < minScale {
            let d = minScale * 0.28, x = minScale - scale
            displayedScale = minScale - d * x / (d + x)
        } else { displayedScale = scale }
        let w = 1 / displayedScale
        let h = w / max(0.25, zoomAreaAspect)
        let anchor = zoomAreaPinchAnchor
        let rect = CGRect(x: raw.minX + anchor.x * (raw.width - w),
                          y: raw.minY + anchor.y * (raw.height - h), width: w, height: h)
        let bx = zoomDocBoundsX
        return zoomViewState.rubberBanded(rect, docMinX: bx.minX, docMaxX: bx.maxX,
                                          docHeightNorm: zoomDocHeightNorm)
    }

    // Rebase an interrupted spring or changed pinch centroid without applying
    // resistance a second time to the already displayed rectangle.
    func rawZoomAreaRect(from displayed: CGRect, anchor: CGPoint) -> CGRect {
        let bx = zoomDocBoundsX
        let overX = displayed.width * ZoomViewState.edgeOverhangFraction
        let overY = displayed.height * ZoomViewState.edgeOverhangFraction
        func inverse(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat, _ dimension: CGFloat) -> CGFloat {
            let edge = value < low ? low : (value > high ? high : value)
            let excess = value - edge
            let d = max(0.000001, dimension * 0.55)
            let magnitude = min(abs(excess), d * 0.999)
            return edge + (excess < 0 ? -1 : 1) * magnitude * d / (0.38 * (d - magnitude))
        }
        let minX = bx.minX - overX, maxX = bx.maxX - displayed.width + overX
        let minY = -overY, maxY = zoomDocHeightNorm - displayed.height + overY
        let x = inverse(displayed.minX, min(minX, maxX), max(minX, maxX), displayed.width)
        let y = inverse(displayed.minY, min(minY, maxY), max(minY, maxY), displayed.height)
        let limits = zoomAreaWidthLimits()
        let minScale = 1 / limits.max, maxScale = 1 / limits.min
        let scale = 1 / max(0.00001, displayed.width)
        var rawScale = scale
        if scale > maxScale {
            let d = maxScale * 0.34, x = min(scale - maxScale, d * 0.999)
            rawScale = maxScale + d * x / (d - x)
        } else if scale < minScale {
            let d = minScale * 0.28, x = min(minScale - scale, d * 0.999)
            rawScale = minScale - d * x / (d - x)
        }
        let w = 1 / max(0.00001, rawScale)
        let h = w / max(0.25, zoomAreaAspect)
        return CGRect(x: x - anchor.x * (w - displayed.width),
                      y: y - anchor.y * (h - displayed.height), width: w, height: h)
    }

    func beginZoomAreaGesture() {
        guard isZoomViewActive, !zoomNavigationPencilLocked else { return }
        let first = zoomAreaGestureRect == nil
        let raw = rawZoomAreaRect(from: zoomViewState.zoomRectDoc, anchor: zoomAreaPinchAnchor)
        stopZoomAreaSettle()
        zoomAreaGestureRect = raw
        if first {
            if ownedNavigationActive {
                let z = min(effectiveMaximumZoom, max(effectiveMinimumZoom, fingerScrollView.zoomScale))
                let offset = ownedLimits(z, fingerScrollView.contentOffset)
                applyOwnedFrame(offset: offset, zoom: z)
            }
            stopOwnedMotion()
            finishMetalCompositingNavigation()
            // A finger on the lower area or the green box owns navigation,
            // including when another finger is on the overview simultaneously.
            ownedPan?.isEnabled = false
            ownedPinch?.isEnabled = false
        }
    }

    func publishZoomAreaGesture(_ raw: CGRect) {
        zoomAreaGestureRect = raw
        zoomLineRightmostDocX = nil
        dismissZoomAutoAdvancePreview()
        zoomViewState.zoomRectDoc = displayedZoomAreaRect(raw)
        syncZoomOverviewOverlay()
        syncZoomAreaProjection(forceCommitted: false, allowsHighResolutionRefresh: false)
    }

    func moveZoomAreaDocument(dx: CGFloat, dy: CGFloat) {
        var raw = zoomAreaGestureRect ?? rawZoomAreaRect(from: zoomViewState.zoomRectDoc, anchor: zoomAreaPinchAnchor)
        stopZoomAreaSettle()
        raw.origin.x += dx
        raw.origin.y += dy
        publishZoomAreaGesture(raw)
    }

    func panZoomAreaByScreenDelta(_ delta: CGPoint) {
        guard isZoomViewActive else { return }
        let area = zoomViewPanel.zoomArea.bounds
        guard area.width > 1, area.height > 1 else { return }
        let rect = zoomAreaGestureRect ?? zoomViewState.zoomRectDoc
        moveZoomAreaDocument(dx: -delta.x / area.width * rect.width,
                             dy: -delta.y / area.height * rect.height)
    }

    func pinchZoomArea(scale: CGFloat, anchor: CGPoint) {
        var raw = rawZoomAreaRect(from: zoomViewState.zoomRectDoc, anchor: anchor)
        stopZoomAreaSettle()
        zoomAreaPinchAnchor = anchor
        let old = raw
        let limits = zoomAreaWidthLimits()
        // Finite raw state without clipping any displayed elastic range.
        let w = min(limits.max * 8, max(limits.min * 0.08, old.width / scale))
        let h = w / max(0.25, zoomAreaAspect)
        raw = CGRect(x: old.minX + anchor.x * (old.width - w),
                     y: old.minY + anchor.y * (old.height - h), width: w, height: h)
        publishZoomAreaGesture(raw)
    }

    func endZoomAreaGesture() {
        guard let raw = zoomAreaGestureRect else { return }
        zoomAreaGestureRect = nil
        if !zoomNavigationPencilLocked && !isPencilCanvasLocked {
            ownedPan?.isEnabled = true
            ownedPinch?.isEnabled = true
        }
        let rect = zoomViewState.zoomRectDoc
        let limits = zoomAreaWidthLimits()
        let width = min(limits.max, max(limits.min, rect.width))
        let height = width / max(0.25, zoomAreaAspect)
        let anchor = zoomAreaPinchAnchor
        var targetState = zoomViewState
        targetState.zoomRectDoc = CGRect(x: rect.minX + anchor.x * (rect.width - width),
                                        y: rect.minY + anchor.y * (rect.height - height),
                                        width: width, height: height)
        let bx = zoomDocBoundsX
        targetState.clamp(aspect: zoomAreaAspect, docHeightNorm: zoomDocHeightNorm,
                          docMinX: bx.minX, docMaxX: bx.maxX)
        zoomAreaSettleTarget = targetState.zoomRectDoc
        func resistedVelocity(_ v: CGFloat, rawValue: CGFloat, lower: CGFloat,
                              upper: CGFloat, dimension: CGFloat) -> CGFloat {
            let edge = min(max(rawValue, lower), upper)
            let excess = abs(rawValue - edge)
            guard excess > 0.000001 else { return v }
            let denominator = 1 + 0.38 * excess / max(0.000001, dimension * 0.55)
            return v * 0.38 / (denominator * denominator)
        }
        let overX = rect.width * ZoomViewState.edgeOverhangFraction
        let overY = rect.height * ZoomViewState.edgeOverhangFraction
        let minX = bx.minX - overX, maxX = bx.maxX - rect.width + overX
        let minY = -overY, maxY = zoomDocHeightNorm - rect.height + overY
        zoomAreaSettleVelocity = CGPoint(
            x: resistedVelocity(zoomAreaReleaseVelocity.x, rawValue: raw.minX,
                                lower: min(minX, maxX), upper: max(minX, maxX), dimension: rect.width),
            y: resistedVelocity(zoomAreaReleaseVelocity.y, rawValue: raw.minY,
                                lower: min(minY, maxY), upper: max(minY, maxY), dimension: rect.height))
        zoomAreaReleaseVelocity = .zero
        zoomAreaSettleWidthVelocity = 0
        zoomAreaSettleLastTime = 0
        zoomAreaSettleLink?.invalidate()
        let link = CADisplayLink(target: self, selector: #selector(stepZoomAreaSettle(_:)))
        if #available(iOS 15.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        }
        link.add(to: .main, forMode: .common)
        zoomAreaSettleLink = link
    }

    func prepareZoomAreaForPencil() {
        guard isZoomViewActive, !zoomNavigationPencilLocked else { return }
        zoomNavigationPencilLocked = true
        zoomOverviewGestureActive = false
        zoomPanelGestureActive = false
        if zoomAreaGestureRect != nil { endZoomAreaGesture() }
        var legal = zoomViewState
        let bx = zoomDocBoundsX
        legal.clamp(aspect: zoomAreaAspect, docHeightNorm: zoomDocHeightNorm,
                    docMinX: bx.minX, docMaxX: bx.maxX)
        let rect = zoomViewState.zoomRectDoc
        let out = abs(rect.minX - legal.zoomRectDoc.minX) > 0.00001 ||
            abs(rect.minY - legal.zoomRectDoc.minY) > 0.00001 ||
            abs(rect.width - legal.zoomRectDoc.width) > 0.00001
        zoomAreaPencilReturn = out && zoomAreaSettleLink != nil
        if !zoomAreaPencilReturn { stopZoomAreaSettle() }
        zoomViewPanel.setFingerNavigationEnabled(false)
        zoomOverviewOverlay.setNavigationEnabled(false)
    }

    func stopZoomAreaSettle() {
        zoomAreaSettleLink?.invalidate()
        zoomAreaSettleLink = nil
        zoomAreaPencilReturn = false
        zoomAreaSettleTarget = nil
        zoomAreaSettleLastTime = 0
        zoomAreaReleaseVelocity = .zero
    }

    @objc func stepZoomAreaSettle(_ link: CADisplayLink) {
        guard let target = zoomAreaSettleTarget else { stopZoomAreaSettle(); return }
        let dt = CGFloat(zoomAreaSettleLastTime == 0 ? 1.0 / 60.0 :
            min(0.05, max(0.001, link.timestamp - zoomAreaSettleLastTime)))
        zoomAreaSettleLastTime = link.timestamp
        var rect = zoomViewState.zoomRectDoc
        let oldWidth = rect.width
        var width = oldWidth
        // V159 (P4): one spring character everywhere — the green box's size
        // and position springs now use the SAME strong critically damped
        // omega as the pan/zoom limits ("stärker zurückziehen", one system).
        ownedSpring(&width, velocity: &zoomAreaSettleWidthVelocity, target: target.width,
                    dt: dt, omega: Self.ownedOverLimitReturnOmega)
        let height = width / max(0.25, zoomAreaAspect)
        rect.origin.x += zoomAreaPinchAnchor.x * (oldWidth - width)
        rect.origin.y += zoomAreaPinchAnchor.y * (rect.height - height)
        rect.size = CGSize(width: width, height: height)
        let bx = zoomDocBoundsX
        var legal = zoomViewState
        legal.zoomRectDoc = rect
        legal.clamp(aspect: zoomAreaAspect, docHeightNorm: zoomDocHeightNorm,
                    docMinX: bx.minX, docMaxX: bx.maxX)
        let decay = CGFloat(pow(0.9965, Double(dt) * 1000))
        let k = CGFloat(-1000 * log(0.9965))
        if abs(rect.minX - legal.zoomRectDoc.minX) > 0.000001 {
            ownedSpring(&rect.origin.x, velocity: &zoomAreaSettleVelocity.x,
                        target: legal.zoomRectDoc.minX, dt: dt,
                        omega: Self.ownedOverLimitReturnOmega)
        } else if zoomNavigationPencilLocked {
            zoomAreaSettleVelocity.x = 0
        } else {
            rect.origin.x += zoomAreaSettleVelocity.x * (1 - decay) / k
            zoomAreaSettleVelocity.x *= decay
        }
        if abs(rect.minY - legal.zoomRectDoc.minY) > 0.000001 {
            ownedSpring(&rect.origin.y, velocity: &zoomAreaSettleVelocity.y,
                        target: legal.zoomRectDoc.minY, dt: dt,
                        omega: Self.ownedOverLimitReturnOmega)
        } else if zoomNavigationPencilLocked {
            zoomAreaSettleVelocity.y = 0
        } else {
            rect.origin.y += zoomAreaSettleVelocity.y * (1 - decay) / k
            zoomAreaSettleVelocity.y *= decay
        }
        let done = abs(width - target.width) < 0.00001 && abs(zoomAreaSettleWidthVelocity) < 0.0001 &&
            abs(rect.minX - legal.zoomRectDoc.minX) < 0.00001 &&
            abs(rect.minY - legal.zoomRectDoc.minY) < 0.00001 &&
            hypot(zoomAreaSettleVelocity.x, zoomAreaSettleVelocity.y) < 0.0001
        if done {
            zoomViewState.zoomRectDoc = rect
            zoomViewState.clamp(aspect: zoomAreaAspect, docHeightNorm: zoomDocHeightNorm,
                                docMinX: bx.minX, docMaxX: bx.maxX,
                                maxWidthNorm: zoomMaxPageWidthNorm)
            stopZoomAreaSettle()
        } else { zoomViewState.zoomRectDoc = rect }
        syncZoomOverviewOverlay()
        syncZoomAreaProjection(forceCommitted: false, allowsHighResolutionRefresh: done)
    }

    // MARK: - V107 (#4): Native High-Priority PencilKit Projection Inside Zoom Area

    func handleZoomCommittedTilesSwapped() {
        zoomHandoffClearWork?.cancel()
        zoomHandoffClearWork = nil
        if !zoomHandoffStrokes.isEmpty {
            zoomHandoffStrokes.removeAll()
            zoomViewPanel.refreshLiveOverlay()
        }
    }

    func scheduleZoomHandoffFallbackClear() {
        zoomHandoffClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.handleZoomCommittedTilesSwapped()
        }
        zoomHandoffClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
    }

    func scheduleZoomUpperOverviewIdleRefresh() {
        zoomUpperOverviewRefreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.activePencil == nil, self.pencilKitProjection.superview != nil else { return }
            self.pencilKitProjection.setPageFrame(self.pageFrame, viewport: self.canvasRect,
                                                  allowsHighResolutionRefresh: true)
        }
        zoomUpperOverviewRefreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    func zoomPageScreenRect(forPage idx: Int, in areaSize: CGSize) -> CGRect {
        let r = zoomViewState.zoomRectDoc
        let pxPerDocX = areaSize.width / max(0.0001, r.width)
        let pxPerDocY = areaSize.height / max(0.0001, r.height)
        let pRects = zoomPageDocRects
        let pRect = pRects.indices.contains(idx)
            ? pRects[idx]
            : CGRect(x: 0, y: CGFloat(idx) * (InkGeometry.pageAspect + zoomPageGapNorm),
                     width: 1, height: InkGeometry.pageAspect)
        return CGRect(
            x: (pRect.minX - r.minX) * pxPerDocX,
            y: (pRect.minY - r.minY) * pxPerDocY,
            width: pRect.width * pxPerDocX,
            height: pRect.height * pxPerDocY)
    }

    /// V153 (P2 #6 fix): Makes sure the committed Zoom-View slice ALWAYS shows
    /// EVERY page intersecting the box with its OWN content — never a flat
    /// color, never another page's content, never blank. V152's neighbor-only
    /// composite could leave one page empty forever (its bake never reached the
    /// visible image because the slice key blocked the rebuild) and writing on
    /// such a page blanked BOTH pages.
    ///
    /// Two stages, ONE state key:
    /// 1. Synchronous filler (immediate): every intersecting page is drawn
    ///    with its fresh baked image (paper + template + ink) when available —
    ///    a stale/missing bake falls back to the page's OWN paper + template
    ///    via the exact vector renderer, plus an async full-page bake. No page
    ///    is ever blank, not even for one frame.
    /// 2. Async upgrade: `scheduleZoomVectorCrispUp` renders the full
    ///    multi-page slice (templates + ALL ink) off-main and swaps it in
    ///    atomically. The old image stays visible until the new one arrives —
    ///    no flicker.
    ///
    /// The key (box rect + every intersecting page's revision, INCLUDING the
    /// primary) guarantees: identical states are never rebuilt, and any change
    /// — box move, page switch, or a stroke committed to ANY page inside the
    /// box — produces exactly one fresh slice. Uncommitted live ink stays out
    /// of the key (the Metal canvas / live overlay draws it on top).
    func ensureZoomCommittedSlice(areaSize: CGSize) {
        let r = zoomViewState.zoomRectDoc
        guard r.width > 0.0001, r.height > 0.0001,
              areaSize.width >= 4, areaSize.height >= 4 else { return }
        let pageIdxs = zoomIntersectingPageIdxs(docRect: r)
        // V154 (P2): NO early return for the gap case! When the box sits over
        // pure gap / outside the paper, the OLD slice (rendered for an older
        // box position) used to stay on screen and leak a page's content into
        // the Zoom Area — one of the "sometimes a page disappears / something
        // foreign is visible" reports. An empty box state now renders an empty
        // canvas slice and owns its own state key.
        let stateKey = zoomSliceStateKey(docRect: r, pageIdxs: pageIdxs)
        if zoomCommittedSliceKey == stateKey,
           zoomViewPanel.committedImageView.image != nil {
            return
        }
        // V159 (P2b): while a stroke is LIVE, never replace the delivered
        // slice with a filler that lacks a fresh bake for any intersecting
        // page — that is how the NEIGHBOUR page "blinked empty while drawing
        // on the other one" (the just-written page makes its own bake stale,
        // and the template-only filler then dropped the neighbour's ink for
        // as long as the stroke lasted). The current image stays on screen:
        // the live stroke shows through Metal/overlay, and the stroke-end path
        // re-bakes every intersecting page synchronously (V158) before it
        // swaps in the complete new slice.
        if isZoomAreaDrawing, zoomViewPanel.committedImageView.image != nil {
            let allFresh = pageIdxs.allSatisfy { idx in
                let rev = pageRevisions.indices.contains(idx) ? pageRevisions[idx] : 0
                return zoomBakedPageCache[idx]?.revision == rev
            }
            if !allFresh { return }
        }
        let dark = traitCollection.userInterfaceStyle == .dark
        let targetScale = max(2.0, window?.screen.scale ?? contentScaleFactor)
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = targetScale
        fmt.opaque = true
        let renderer = UIGraphicsImageRenderer(size: areaSize, format: fmt)
        var needsCrispUpgrade = false
        let img = renderer.image { imgCtx in
            let ctx = imgCtx.cgContext
            ctx.interpolationQuality = .high
            let canvasBg = dark
                ? UIColor(red: 0.065, green: 0.077, blue: 0.071, alpha: 1)
                : UIColor(red: 0.92, green: 0.93, blue: 0.92, alpha: 1)
            ctx.setFillColor(canvasBg.cgColor)
            ctx.fill(CGRect(origin: .zero, size: areaSize))
            let pxPerDocX = areaSize.width / max(0.0001, r.width)
            let pxPerDocY = areaSize.height / max(0.0001, r.height)
            let pDocRects = zoomPageDocRects
            for idx in pageIdxs {
                let pRect = pDocRects[idx]
                guard pRect.intersects(r) else { continue }
                let dest = CGRect(
                    x: (pRect.minX - r.minX) * pxPerDocX,
                    y: (pRect.minY - r.minY) * pxPerDocY,
                    width: pRect.width * pxPerDocX,
                    height: pRect.height * pxPerDocY)
                let currentRev = pageRevisions.indices.contains(idx) ? pageRevisions[idx] : 0
                let baked = bakedZoomPageImage(forPage: idx)
                if let baked, zoomBakedPageCache[idx]?.revision == currentRev {
                    baked.draw(in: dest)
                    // V163: If the Zoom slice magnifies this page beyond the 1600px
                    // full-page bake, queue a razor-sharp slice-resolution vector render
                    // so non-focused pages remain crisp even when zoomed deep in.
                    let bakedPx = baked.size.width * baked.scale
                    let neededPx = dest.width * targetScale
                    if neededPx > bakedPx * 1.05 {
                        needsCrispUpgrade = true
                    }
                    continue
                }
                if let baked, (scrubOriginal == nil && squeezeScrubOriginal == nil) {
                    // Previous revision as a 0 ms placeholder (never blocks main) when NOT scrubbing.
                    baked.draw(in: dest)
                } else {
                    // V153 / V176: THIS page's own paper + template with the exact
                    // 720pt reference-width vector renderer (identical line thicknesses).
                    ctx.saveGState()
                    ctx.clip(to: dest)
                    let refW = PencilKitProjectionView.referenceWidth
                    let refH = refW * (dest.height / max(0.001, dest.width))
                    ctx.saveGState()
                    ctx.translateBy(x: dest.minX, y: dest.minY)
                    ctx.scaleBy(x: dest.width / refW, y: dest.height / refH)
                    PageTemplateRenderer.draw(template: pages[idx].template,
                                              in: ctx,
                                              frame: CGRect(x: 0, y: 0, width: refW, height: refH))
                    ctx.restoreGState()
                    ctx.restoreGState()
                }
                scheduleZoomNeighborFullBake(forPage: idx)
                needsCrispUpgrade = true
            }
        }
        zoomViewPanel.committedImageView.image = img
        if needsCrispUpgrade {
            // The async full slice (with ALL ink) upgrades this filler and sets
            // the delivered state key itself on completion.
            scheduleZoomVectorCrispUp()
        } else {
            // Every page already had a fresh bake — the filler IS the slice.
            zoomCommittedSliceKey = stateKey
        }
    }

    /// V153 (P2 #6 fix): Every page whose document rect intersects the zoom
    /// box — primary AND neighbors. The committed slice always covers all of
    /// them, so a stroke committed on any of them must refresh the slice.
    func zoomIntersectingPageIdxs(docRect: CGRect) -> [Int] {
        let pDocRects = zoomPageDocRects
        return (0..<pages.count).filter {
            pDocRects.indices.contains($0) && pDocRects[$0].intersects(docRect)
        }
    }

    /// V153 (P2 #6 fix): Identity of the exact Zoom-View state a delivered
    /// slice was rendered for: box rect + EVERY intersecting page with its
    /// revision (primary included — the slice now contains all pages' ink, so
    /// a committed stroke anywhere inside the box must invalidate it).
    func zoomSliceStateKey(docRect: CGRect, pageIdxs: [Int]) -> String {
        var parts = [String(format: "%.4f|%.4f|%.4f|%.4f",
                            docRect.minX, docRect.minY, docRect.width, docRect.height)]
        for idx in pageIdxs {
            let rev = pageRevisions.indices.contains(idx) ? pageRevisions[idx] : 0
            parts.append("\(idx):\(rev)")
        }
        return parts.joined(separator: ",")
    }

    /// V158 (P2): Synchronous full-page bake (paper + template + ALL ink) for
    /// one page, stored directly into `zoomBakedPageCache`. Used when a stroke
    /// ends inside the Zoom Area so the committed slice can be rebuilt with
    /// the new line on the SAME frame — no blank filler frame, no delayed
    /// stroke on the neighbouring page. Cost is bounded to the pages the box
    /// actually intersects (1–2 pages) and only runs on stroke end.
    func bakeZoomPageNow(forPage idx: Int) {
        guard pages.indices.contains(idx), pageRevisions.indices.contains(idx) else { return }
        let rev = pageRevisions[idx]
        if zoomBakedPageCache[idx]?.revision == rev { return }
        let page = pages[idx]
        let template = page.template
        // Same vector renderer the async bake uses — identical appearance.
        guard let baked = PassivePageRenderer.render(
            strokes: page.strokes,
            template: template,
            pixelSize: CGSize(width: 1600,
                              height: ceil(1600 * max(0.05, template.aspectRatio))),
            includeTemplate: true) else { return }
        if zoomBakedPageCache.count >= 6 {
            let farthest = zoomBakedPageCache.keys.max {
                abs($0 - idx) < abs($1 - idx)
            }
            if let farthest { zoomBakedPageCache.removeValue(forKey: farthest) }
        }
        zoomBakedPageCache[idx] = (rev, baked)
    }

    /// V152 (P2 #6): Bakes a FULL page snapshot (paper + template + ink) for a neighbor
    /// page into `zoomBakedPageCache` off the main thread. Uses the dedicated Zoom cache
    /// — never `pageRenderCache` — so the passive slots' ink-only renders are not
    /// cancelled or disturbed.
    func scheduleZoomNeighborFullBake(forPage idx: Int) {
        guard pages.indices.contains(idx), pageRevisions.indices.contains(idx) else { return }
        let rev = pageRevisions[idx]
        if zoomBakedPageCache[idx]?.revision == rev { return }
        guard !zoomNeighborBakeInFlight.contains(idx) else { return }
        zoomNeighborBakeInFlight.insert(idx)
        let page = pages[idx]
        let strokes = page.strokes
        let template = page.template
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let baked = PassivePageRenderer.render(
                strokes: strokes,
                template: template,
                pixelSize: CGSize(width: 1600,
                                  height: ceil(1600 * max(0.05, template.aspectRatio))),
                includeTemplate: true)
            DispatchQueue.main.async {
                guard let self else { return }
                self.zoomNeighborBakeInFlight.remove(idx)
                guard self.pageRevisions.indices.contains(idx),
                      self.pageRevisions[idx] == rev else { return }
                guard let baked else { return }
                if self.zoomBakedPageCache.count >= 6 {
                    let farthest = self.zoomBakedPageCache.keys.max {
                        abs($0 - idx) < abs($1 - idx)
                    }
                    if let farthest { self.zoomBakedPageCache.removeValue(forKey: farthest) }
                }
                self.zoomBakedPageCache[idx] = (rev, baked)
            }
        }
    }

    /// V107 (#4): Keeps Zoom Area's native `zoomPageTemplateView` + `zoomProjectionView` locked
    /// to `zoomViewState.zoomRectDoc` at 120 FPS Retina quality (identical to normal canvas!).
    func syncZoomAreaProjection(forceCommitted: Bool, allowsHighResolutionRefresh: Bool) {
        guard isZoomViewActive else { return }
        let areaBounds = zoomViewPanel.zoomArea.bounds
        guard areaBounds.width >= 4, areaBounds.height >= 4 else { return }
        let primaryIdx = zoomPrimaryPageIndex()
        guard pages.indices.contains(primaryIdx) else { return }

        let pageScreenRect = zoomPageScreenRect(forPage: primaryIdx, in: areaBounds.size)
        let template = pages[primaryIdx].template
        let dark = traitCollection.userInterfaceStyle == .dark
        zoomViewPanel.zoomCanvasStage.backgroundColor = dark
            ? UIColor(red: 0.065, green: 0.077, blue: 0.071, alpha: 1)
            : UIColor(red: 0.92, green: 0.93, blue: 0.92, alpha: 1)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let tplView = zoomViewPanel.zoomPageTemplateView
        if tplView.template != template {
            tplView.template = template
        }
        // V108 (#3, #7): Keep constant 720-wide logical bounds on `zoomPageTemplateView`
        // and position/scale via GPU `transform` + `CATiledLayer` (zero backing-store reallocation,
        // 120 FPS fluid pan/zoom, and razor-sharp vector template tiles at any magnification!).
        let baseTplSize = CGSize(width: PencilKitProjectionView.referenceWidth,
                                 height: PencilKitProjectionView.referenceWidth * max(0.05, template.aspectRatio))
        if abs(tplView.bounds.width - baseTplSize.width) > 0.5 ||
           abs(tplView.bounds.height - baseTplSize.height) > 0.5 {
            tplView.bounds = CGRect(origin: .zero, size: baseTplSize)
        }
        tplView.center = CGPoint(x: pageScreenRect.midX, y: pageScreenRect.midY)
        let sx = pageScreenRect.width / max(1, baseTplSize.width)
        let sy = pageScreenRect.height / max(1, baseTplSize.height)
        tplView.transform = CGAffineTransform(scaleX: sx, y: sy)

        // V163: Also keep a secondary vector template view synced when the Zoom Box spans
        // two pages so non-focused neighboring pages stay razor-sharp at any zoom level.
        let secTplView = zoomViewPanel.secondaryZoomPageTemplateView
        let visiblePages = zoomIntersectingPageIdxs(docRect: zoomViewState.zoomRectDoc)
        if let secondaryIdx = visiblePages.first(where: { $0 != primaryIdx }),
           pages.indices.contains(secondaryIdx) {
            let secScreenRect = zoomPageScreenRect(forPage: secondaryIdx, in: areaBounds.size)
            let secTemplate = pages[secondaryIdx].template
            if secTplView.template != secTemplate {
                secTplView.template = secTemplate
            }
            let secBaseSize = CGSize(
                width: PencilKitProjectionView.referenceWidth,
                height: PencilKitProjectionView.referenceWidth * max(0.05, secTemplate.aspectRatio))
            if abs(secTplView.bounds.width - secBaseSize.width) > 0.5 ||
               abs(secTplView.bounds.height - secBaseSize.height) > 0.5 {
                secTplView.bounds = CGRect(origin: .zero, size: secBaseSize)
            }
            secTplView.center = CGPoint(x: secScreenRect.midX, y: secScreenRect.midY)
            secTplView.transform = CGAffineTransform(
                scaleX: secScreenRect.width / max(1, secBaseSize.width),
                y: secScreenRect.height / max(1, secBaseSize.height))
            secTplView.isHidden = false
        } else {
            secTplView.isHidden = true
        }
        CATransaction.commit()

        ensureZoomCommittedSlice(areaSize: areaBounds.size)

        let targetRev: UInt64 = (primaryIdx == activePageIndex)
            ? pencilKitModelRevision
            : pageRevisions[primaryIdx]

        if isMetalEngineActive {
            // V114: Native Metal GPU Zoom View sharing the exact same `MetalPageScene` as the
            // active canvas — ZERO duplicated geometry, 120 FPS razor-sharp vector ink at 1000%+!
            zoomViewPanel.zoomProjectionView.isHidden = true
            // V154 (P2): While the user WRITES on a page that is NOT the box's
            // primary page (box spans two pages, pencil lands on the lower
            // one), the Metal canvas shows the primary page's scene only —
            // the live ink of the written page was completely invisible
            // ("man schreibt und im Zoom-Fenster erscheint nichts"). In
            // exactly that case the vector live overlay stays on top; it
            // draws the live stroke clipped to the ACTIVE page's rect.
            // V159 (P2b): `activePencil` is still NIL at the exact pencil-down
            // moment (it is registered by `touchesBegan` afterwards), so the
            // old condition hid the overlay precisely when the projection
            // re-sync ran at landing — and the live line on the written page
            // stayed invisible. `isZoomAreaDrawing` alone is the truth here.
            let writingOnSecondaryPage = isZoomAreaDrawing &&
                primaryIdx != activePageIndex
            zoomViewPanel.liveOverlay.isHidden = !writingOnSecondaryPage
            zoomViewPanel.metalZoomCanvasView.isHidden = false
            if zoomViewPanel.metalZoomCanvasView.frame != areaBounds {
                zoomViewPanel.metalZoomCanvasView.frame = areaBounds
            }
            if primaryIdx == activePageIndex {
                metalPageScene.pageTemplate = template
                if zoomViewPanel.metalZoomCanvasView.scene !== metalPageScene {
                    zoomViewPanel.metalZoomCanvasView.scene = metalPageScene
                }
            } else {
                let rev = pageRevisions[primaryIdx]
                metalZoomAlternateScene.pageTemplate = template
                if metalZoomAlternatePageIndex != primaryIdx || metalZoomAlternateRevision != rev {
                    metalZoomAlternateScene.setCommittedStrokes(
                        pages[primaryIdx].strokes, aspect: template.aspectRatio
                    )
                    metalZoomAlternatePageIndex = primaryIdx
                    metalZoomAlternateRevision = rev
                }
                if zoomViewPanel.metalZoomCanvasView.scene !== metalZoomAlternateScene {
                    zoomViewPanel.metalZoomCanvasView.scene = metalZoomAlternateScene
                }
            }
            zoomProjectionPageIndex = primaryIdx
            zoomProjectionRevision = targetRev
            zoomProjectionStrokeCount = pages[primaryIdx].strokes.count
            let syncZoomTx = zoomOverviewGestureActive || zoomPanelGestureActive || zoomAreaSettleLink != nil
            zoomViewPanel.metalZoomCanvasView.updatePageScreenFrame(
                pageScreenRect, syncWithTransaction: syncZoomTx
            )
            return
        }

        let needsCommit = forceCommitted ||
            zoomProjectionPageIndex != primaryIdx ||
            zoomProjectionRevision != targetRev

        if needsCommit {
            let strokes: [InkStroke]
            if primaryIdx == activePageIndex {
                strokes = displayedPencilKitStrokes()
            } else {
                strokes = pages[primaryIdx].strokes
            }
            let switchedZoomPage = zoomProjectionPageIndex != primaryIdx
            zoomProjectionPageIndex = primaryIdx
            zoomProjectionRevision = targetRev
            zoomProjectionStrokeCount = strokes.count
            let zoomCacheKey: PencilKitProjectionView.PageCacheKey? = {
                guard pages.indices.contains(primaryIdx),
                      pageRevisions.indices.contains(primaryIdx) else { return nil }
                if primaryIdx == activePageIndex && activePencil != nil && tool == .eraser && !eraserWorkingStrokes.isEmpty {
                    return nil
                }
                let p = pages[primaryIdx]
                return PencilKitProjectionView.PageCacheKey(
                    pageID: p.id, revision: pageRevisions[primaryIdx], aspect: p.template.aspectRatio)
            }()
            zoomViewPanel.zoomProjectionView.setCommitted(
                strokes,
                revision: targetRev,
                force: true,
                preserveUnaffectedTiles: false,
                allowsHighResolutionRefresh: allowsHighResolutionRefresh,
                clearHiddenStrokeIDs: switchedZoomPage,
                keepExistingTilesUntilBaked: true,
                pageCacheKey: zoomCacheKey)
        }
        zoomViewPanel.zoomProjectionView.setPageFrame(
            pageScreenRect,
            viewport: areaBounds,
            allowsHighResolutionRefresh: allowsHighResolutionRefresh)
    }

    /// V106 (#6) / V110 (#4c): Returns a cached bitmap for `pageIndex` with ZERO synchronous
    /// main-thread rendering! Eliminates the 30-120 ms per-stroke lag spike when writing in Zoom View
    /// while the async Retina slice render upgrades the Blue Auto-Advance box off-main-thread.
    func bakedZoomPageImage(forPage idx: Int) -> UIImage? {
        guard pages.indices.contains(idx), pageRevisions.indices.contains(idx) else { return nil }
        let rev = pageRevisions[idx]
        if let entry = zoomBakedPageCache[idx], entry.revision == rev {
            return entry.image
        }
        if let cached = pageRenderCache.cachedImage(pageIndex: idx, revision: rev, bucketWidth: 1600, inkOnly: false),
           Int(round(cached.size.width * cached.scale)) >= 800 {
            if zoomBakedPageCache.count >= 6 {
                let farthest = zoomBakedPageCache.keys.max(by: { abs($0 - idx) < abs($1 - idx) })
                if let farthest { zoomBakedPageCache.removeValue(forKey: farthest) }
            }
            zoomBakedPageCache[idx] = (rev, cached)
            return cached
        }
        // Return the most recent previous-revision cached image as an instant 0 ms placeholder
        // rather than blocking the main thread with an 1800px `PassivePageRenderer.render`!
        return zoomBakedPageCache[idx]?.image
    }

    /// V106 (#6): Sub-millisecond 120 FPS compositor that blits cached high-res page bitmaps
    /// for interactive Zoom Area pan, pinch, green-box drag, Left/Right slides, and Blue Box!
    func renderZoomSliceFromBakedPages(docRect: CGRect, outputSize: CGSize) -> UIImage? {
        guard outputSize.width >= 4, outputSize.height >= 4,
              docRect.width > 0.0001, docRect.height > 0.0001 else { return nil }
        let dark = traitCollection.userInterfaceStyle == .dark
        let pDocRects = zoomPageDocRects
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = min(2.0, contentScaleFactor)
        fmt.opaque = true
        let renderer = UIGraphicsImageRenderer(size: outputSize, format: fmt)
        return renderer.image { imgCtx in
            let ctx = imgCtx.cgContext
            ctx.interpolationQuality = .high
            let canvasBg = dark
                ? UIColor(red: 0.065, green: 0.077, blue: 0.071, alpha: 1)
                : UIColor(red: 0.92, green: 0.93, blue: 0.92, alpha: 1)
            ctx.setFillColor(canvasBg.cgColor)
            ctx.fill(CGRect(origin: .zero, size: outputSize))

            let pxPerDocX = outputSize.width / docRect.width
            let pxPerDocY = outputSize.height / docRect.height
            for idx in 0..<pages.count where pDocRects.indices.contains(idx) {
                let pRect = pDocRects[idx]
                guard pRect.intersects(docRect) else { continue }
                let dest = CGRect(
                    x: (pRect.minX - docRect.minX) * pxPerDocX,
                    y: (pRect.minY - docRect.minY) * pxPerDocY,
                    width: pRect.width * pxPerDocX,
                    height: pRect.height * pxPerDocY)
                if let baked = bakedZoomPageImage(forPage: idx) {
                    baked.draw(in: dest)
                } else {
                    ctx.setFillColor(pages[idx].template.resolvedPaperUIColor.cgColor)
                    ctx.fill(dest)
                }
            }
        }
    }

    func scheduleZoomVectorCrispUp() {
        guard isZoomViewActive else { return }
        let areaSize = zoomViewPanel.zoomArea.bounds.size
        guard areaSize.width >= 4, areaSize.height >= 4 else { return }
        let pagesCopy = pages
        let gapNorm = zoomPageGapNorm
        let docRect = zoomViewState.zoomRectDoc
        let pDocRects = zoomPageDocRects
        let dark = traitCollection.userInterfaceStyle == .dark
        let scale = max(2.0, window?.screen.scale ?? contentScaleFactor)
        let hidden = precisionEraserHiddenIDs
        // V153 (P2 #6 fix): This slice covers ALL pages intersecting the box,
        // so its state key includes the PRIMARY page's revision too — a stroke
        // committed to any page inside the box refreshes the slice, and an
        // identical state is never rebuilt while the box stays put.
        let pageIdxs = zoomIntersectingPageIdxs(docRect: docRect)
        let stateKey = pageIdxs.isEmpty
            ? nil
            : zoomSliceStateKey(docRect: docRect, pageIdxs: pageIdxs)
        zoomSliceRequestToken &+= 1
        let token = zoomSliceRequestToken
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            let crisp = PassivePageRenderer.renderDocumentSlice(
                pages: pagesCopy,
                pageGapNorm: gapNorm,
                docRect: docRect,
                outputSize: areaSize,
                scale: scale,
                darkCanvas: dark,
                hiddenStrokeIDs: hidden,
                pageDocRects: pDocRects)
            DispatchQueue.main.async {
                guard let self, self.isZoomViewActive, self.zoomSliceRequestToken == token else { return }
                // V154 (P2): The box may have MOVED while this slice was in
                // flight. Swapping in a stale-geometry image — or worse, its
                // stale state key — is exactly what blanked the Zoom Area and
                // made pages disappear. Verify the box state is unchanged; if
                // not, drop the result and rebuild the CURRENT state right
                // away (the synchronous filler guarantees no blank frame).
                let currentRect = self.zoomViewState.zoomRectDoc
                let currentIdxs = self.zoomIntersectingPageIdxs(docRect: currentRect)
                let currentKey: String? = currentIdxs.isEmpty
                    ? nil
                    : self.zoomSliceStateKey(docRect: currentRect, pageIdxs: currentIdxs)
                guard currentKey == stateKey else {
                    self.ensureZoomCommittedSlice(areaSize: areaSize)
                    return
                }
                self.zoomViewPanel.committedImageView.image = crisp
                self.zoomCommittedSliceKey = stateKey
            }
        }
    }

    func renderCurrentZoomSliceImage() -> UIImage? {
        let areaSize = zoomViewPanel.zoomArea.bounds.size
        return renderZoomSliceFromBakedPages(docRect: zoomViewState.zoomRectDoc, outputSize: areaSize)
    }

    func refreshZoomViewSlice(immediate: Bool) {
        guard isZoomViewActive else { return }
        syncZoomAreaProjection(forceCommitted: immediate,
                               allowsHighResolutionRefresh: immediate)
    }

    /// V106 (#6): Updates & smoothly slides the left Blue Auto-Advance box ONLY AFTER a completed
    /// stroke (ZERO lag during drawing!), framing written ink at ~25% from the left edge (75% free)
    /// or previewing the start of the next line when near the right page edge!
    func updateZoomAutoAdvanceAfterStroke(writtenDocX: CGFloat) {
        guard isZoomViewActive, zoomViewState.autoAdvanceEnabled else { return }
        let wasActive = zoomViewState.autoAdvancePreviewActive
        let oldTargetX = zoomViewState.autoAdvanceTargetXDoc
        let oldTargetY = zoomViewState.autoAdvanceTargetYDoc
        let activeRect = activeZoomPageDocRect
        let boundsX = zoomDocBoundsX
        let active = zoomViewState.updateAutoAdvanceAfterStroke(
            lastWrittenMaxXDoc: writtenDocX,
            activePageMinX: activeRect.minX,
            activePageMaxX: max(activeRect.minX, min(activeRect.maxX, zoomViewState.rightMarginXDoc)),
            docHeightNorm: zoomDocHeightNorm,
            docMinX: boundsX.minX,
            docMaxX: boundsX.maxX,
            docWidthMM: zoomDocWidthMM,
            automaticStep: zoomAutomaticLineStepNorm)
        guard active else {
            dismissZoomAutoAdvancePreview()
            return
        }
        let slideDir: CGPoint
        // V116 (#7): The blue box may only animate to its new place by the EXACT screen
        // delta of the document shift (never from a far-away start position).
        var panDelta = CGPoint.zero
        if wasActive {
            let dx = zoomViewState.autoAdvanceTargetXDoc - oldTargetX
            let dy = zoomViewState.autoAdvanceTargetYDoc - oldTargetY
            if abs(dy) > 0.005 {
                slideDir = CGPoint(x: 0, y: dy > 0 ? 1 : -1)
            } else if abs(dx) > 0.002 {
                slideDir = CGPoint(x: dx > 0 ? 1 : -1, y: 0)
            } else {
                slideDir = .zero
            }
            let areaW = zoomViewPanel.zoomArea.bounds.width
            let boxW = max(0.0001, zoomViewState.zoomRectDoc.width)
            panDelta = CGPoint(x: -dx / boxW * areaW * zoomViewState.autoAdvancePreviewFraction,
                               y: 0)
            if abs(dy) > 0.005 {
                let areaH = zoomViewPanel.zoomArea.bounds.height
                let boxH = max(0.0001, zoomViewState.zoomRectDoc.height)
                panDelta.y = -dy / boxH * areaH
            }
        } else {
            slideDir = .zero
        }
        renderZoomBluePreviewImage(animated: true, slideDirection: slideDir,
                                   panDeltaPoints: panDelta)
    }

    func refreshZoomBluePreviewAfterDocumentMutation() {
        guard isZoomViewActive, zoomViewState.autoAdvancePreviewActive else { return }
        renderZoomBluePreviewImage(animated: false)
    }

    func renderZoomBluePreviewImage(animated: Bool = true, slideDirection: CGPoint = .zero,
                                            panDeltaPoints: CGPoint = .zero) {
        guard isZoomViewActive, zoomViewState.autoAdvancePreviewActive else { return }
        let areaSize = zoomViewPanel.zoomArea.bounds.size
        guard areaSize.width >= 12, areaSize.height >= 12 else { return }
        let previewSize = CGSize(width: max(8, floor(areaSize.width * zoomViewState.autoAdvancePreviewFraction)), height: areaSize.height)
        let previewDoc = zoomViewState.autoAdvancePreviewDocRect()
        // V157 (P2): the green auto-advance strip marks the two return lines
        // SOLID — exactly "bei der mit der man weiter schreibt".
        zoomViewPanel.updateAutoAdvanceReturnLines(docRect: previewDoc,
                                                   leftX: zoomViewState.marginXDoc,
                                                   rightX: zoomViewState.rightMarginXDoc)
        // Always render the compact green auto-advance strip synchronously at full Retina scale
        // using the exact 720pt template reference frame so both template thickness AND live ink
        // (1-step Undo/Redo, timeline scrubbing, squeeze scrubbing) match the Zoom Area immediately.
        zoomBluePreviewRenderToken &+= 1
        let retinaScale = max(2.0, window?.screen.scale ?? UIScreen.main.scale)
        let img = PassivePageRenderer.renderDocumentSlice(
            pages: pages,
            pageGapNorm: zoomPageGapNorm,
            docRect: previewDoc,
            outputSize: previewSize,
            scale: retinaScale,
            darkCanvas: traitCollection.userInterfaceStyle == .dark,
            hiddenStrokeIDs: precisionEraserHiddenIDs,
            pageDocRects: zoomPageDocRects)
        zoomViewPanel.setBluePreview(visible: true, image: img,
                                     animated: animated, slideDirection: slideDirection,
                                     panDeltaPoints: panDeltaPoints)
    }

    func dismissZoomAutoAdvancePreview() {
        zoomBluePreviewRenderToken &+= 1
        zoomLineRightmostDocX = nil
        guard zoomViewState.autoAdvancePreviewActive || zoomViewPanel.isBluePreviewVisible else { return }
        zoomViewState.autoAdvancePreviewActive = false
        zoomViewState.autoAdvanceIsNextLine = false
        // V158 (P2): do NOT zero the cached strip doc-rect here!
        // `setBluePreview(false)` already clears the lines' PATH — but
        // zeroing the cached rect destroyed the stored position, so every
        // re-show of the green strip (next completed stroke) laid out
        // against a .zero rect and the two SOLID return lines stayed missing
        // until some overview sync happened to re-feed them. The feed in
        // `syncZoomOverviewOverlay` refreshes the rect on every box change,
        // so the cache can never stay stale for long.
        zoomViewPanel.setBluePreview(visible: false, image: nil, animated: true)
    }

    func normalizedFromZoomAreaScreenPoint(_ screenPoint: CGPoint) -> CGPoint {
        let localInZoom = zoomViewPanel.zoomArea.convert(screenPoint, from: self)
        let area = zoomViewPanel.zoomArea.bounds
        let fx = localInZoom.x / max(1, area.width)
        let fy = localInZoom.y / max(1, area.height)
        let docX = zoomViewState.zoomRectDoc.minX + fx * zoomViewState.zoomRectDoc.width
        let docY = zoomViewState.zoomRectDoc.minY + fy * zoomViewState.zoomRectDoc.height
        let pRects = zoomPageDocRects
        let pRect = pRects.indices.contains(activePageIndex)
            ? pRects[activePageIndex]
            : CGRect(x: 0, y: CGFloat(activePageIndex) * (InkGeometry.pageAspect + zoomPageGapNorm),
                     width: 1, height: InkGeometry.pageAspect)
        let nx = (docX - pRect.minX) / max(0.001, pRect.width)
        let ny = (docY - pRect.minY) / max(0.001, pRect.height)
        // V163: Clamp active Zoom Area ink strokes to [0, 1] of their own page so
        // strokes drawn on focused or non-focused pages never spill over page borders.
        if isZoomAreaDrawing, tool != .lasso, preparedTool != .laser {
            return CGPoint(x: min(1, max(0, nx)), y: min(1, max(0, ny)))
        }
        return CGPoint(x: nx, y: ny)
    }

    func beginZoomAreaPencilTouch(_ touch: UITouch, locInZoom: CGPoint, inBluePreview: Bool) {
        guard isZoomViewActive, !isReadOnlyMode, tool != .drawShape,
              !consumedWindowTouches.contains(touch) else { return }
        prepareZoomAreaForPencil()
        dismissAllOpenPopovers(animated: true, restorePreparedTool: false)
        if tool != .eraser {
            previewOverlay.layer.removeAllAnimations()
            previewOverlay.alpha = 0
            previewTargetVisible = false
        }
        // V107 (#4): Writing inside the left-35% Blue Auto-Advance box jumps IMMEDIATELY
        // with ZERO horizontal or vertical sliding animation so your stroke lands cleanly!
        var needsOverviewVisibilityCheck = false
        if inBluePreview && zoomViewState.autoAdvancePreviewActive {
            let boundsX = zoomDocBoundsX
            zoomViewState.commitAutoAdvanceJump(aspect: zoomAreaAspect,
                                                docHeightNorm: zoomDocHeightNorm,
                                                docMinX: boundsX.minX, docMaxX: boundsX.maxX)
            zoomLineRightmostDocX = nil
            zoomBluePreviewRenderToken &+= 1
            zoomViewPanel.setBluePreview(visible: false, image: nil, animated: false)
            syncZoomOverviewOverlay()
            syncZoomAreaProjection(forceCommitted: false, allowsHighResolutionRefresh: true)
            zoomViewPanel.setCommittedImageImmediate(zoomViewPanel.committedImageView.image)
            needsOverviewVisibilityCheck = true
        } else {
            // V173: Starting ANY stroke in the Zoom Area when the user manually scrolled the
            // green box out of the upper overview smoothly auto-scrolls the overview back to it!
            needsOverviewVisibilityCheck = true
        }
        zoomLastStrokeDocMaxX = nil
        // Determine which page this Zoom Area coordinate lands on (strictly per-page bounds!).
        let area = zoomViewPanel.zoomArea.bounds
        let fx = locInZoom.x / max(1, area.width)
        let fy = locInZoom.y / max(1, area.height)
        let docX = zoomViewState.zoomRectDoc.minX + fx * zoomViewState.zoomRectDoc.width
        let docY = zoomViewState.zoomRectDoc.minY + fy * zoomViewState.zoomRectDoc.height
        let docPt = CGPoint(x: docX, y: docY)
        let pRects = zoomPageDocRects
        var targetPage: Int?
        for (idx, r) in pRects.enumerated() {
            if r.contains(docPt) {
                targetPage = idx
                break
            }
        }
        // V163: Do not allow writing outside any page's boundaries (gray margins/inter-page gap)
        // except for laser pointer or dragging an existing lasso selection.
        guard let resolvedPage = targetPage else {
            if preparedTool == .laser || (tool == .lasso && !selectedIDs.isEmpty) {
                isZoomAreaDrawing = true
                if needsOverviewVisibilityCheck {
                    if ownedNavigationActive {
                        stopOwnedMotion()
                        ownedNavigationActive = false
                        finishMetalCompositingNavigation()
                    }
                    cancelPaperMotionForGesture()
                    ensureZoomBoxVisibleInOverview(animated: true)
                }
                touchesBegan([touch], with: nil)
                if !isAnyActivePencilCanvasGesture {
                    isZoomAreaDrawing = false
                    zoomNavigationPencilLocked = false
                    zoomViewPanel.setFingerNavigationEnabled(true)
                    zoomOverviewOverlay.setNavigationEnabled(true)
                }
            } else if needsOverviewVisibilityCheck {
                ensureZoomBoxVisibleInOverview(animated: true)
            }
            return
        }
        if resolvedPage != activePageIndex {
            zoomLineRightmostDocX = nil
            switchActivePage(to: resolvedPage, scrollToVisible: false, suppressBridgeOverlay: true)
            layoutIfNeeded()
        }
        isZoomAreaDrawing = true
        if needsOverviewVisibilityCheck {
            if ownedNavigationActive {
                stopOwnedMotion()
                ownedNavigationActive = false
                finishMetalCompositingNavigation()
            }
            cancelPaperMotionForGesture()
            ensureZoomBoxVisibleInOverview(animated: true)
        }
        // V154 (P2): Decide the live-overlay visibility the moment the pencil
        // lands — `syncZoomAreaProjection` may not run again before the first
        // `refreshLiveOverlay`, and writing on a non-primary page must show
        // its live ink through the overlay (Metal canvas only covers the
        // primary page).
        if isMetalEngineActive {
            let primaryIdx = zoomPrimaryPageIndex()
            zoomViewPanel.liveOverlay.isHidden = !(primaryIdx != activePageIndex)
        }
        // V159 (P2b): FULL projection re-sync the moment the pencil lands. The
        // Metal scene assignment (`metalPageScene` vs `metalZoomAlternateScene`)
        // only happened inside `syncZoomAreaProjection` — which may not run
        // again before the first live sample. When the previous stroke was on
        // the OTHER page of the two-page box, the canvas kept showing the old
        // page's scene while the new live stroke went into the active scene:
        // the live line was invisible until lift ("man sieht die Linie live
        // beim Zeichnen nicht", "den Strich sieht man erst danach"). With the
        // re-sync here, scene, alternate scene and overlay are correct from
        // frame zero — on BOTH pages of the box.
        syncZoomAreaProjection(forceCommitted: false,
                               allowsHighResolutionRefresh: false)
        touchesBegan([touch], with: nil)
        if !isAnyActivePencilCanvasGesture {
            // A rejected/consumed touch must not leave navigation locked.
            isZoomAreaDrawing = false
            zoomNavigationPencilLocked = false
            zoomViewPanel.setFingerNavigationEnabled(true)
            zoomOverviewOverlay.setNavigationEnabled(true)
        }
    }

    func drawZoomAreaLiveStroke(in ctx: CGContext, bounds: CGRect) {
        guard isZoomViewActive, tool != .eraser else { return }
        let liveStroke: InkStroke? = (isZoomAreaDrawing && !(page.strokes.last?.samples.isEmpty ?? true))
            ? page.strokes.last
            : nil
        guard liveStroke != nil || !zoomHandoffStrokes.isEmpty else { return }
        let r = zoomViewState.zoomRectDoc
        guard r.width > 0.0001, r.height > 0.0001, bounds.width > 1, bounds.height > 1 else { return }
        // V158 (P2): clip to the WHOLE zoom area, not just the active page —
        // "man schreibt oben und die seite untern wird leer" / "keine live
        // linie auf der anderen seite". A stroke may legitimately start on the
        // bottom page and run up into the top page of a two-page overview;
        // clipping to one page's rect cut it off at the page boundary and hid
        // it completely on the other page.
        let pageClip = zoomPageScreenRect(forPage: activePageIndex, in: bounds.size)
            .intersection(bounds.insetBy(dx: 0.5, dy: 0.5))
        guard !pageClip.isNull, !pageClip.isEmpty else { return }
        ctx.saveGState()
        ctx.clip(to: pageClip)
        // V158 (P2): a stroke's page can differ from `activePageIndex` when it
        // starts on one page of a two-page overview and runs into the next —
        // draw each handoff stroke through the zoom rect itself (the live
        // strokes are all on the projection page; using the shared rect keeps
        // them aligned with the committed slice until the projection swaps).
        for handoff in zoomHandoffStrokes {
            let frame = zoomPageScreenRect(forPage: activePageIndex, in: bounds.size)
            PassivePageRenderer.drawStroke(handoff, in: ctx, frame: frame)
        }
        if let live = liveStroke {
            // V158 (P7 #4): on the PencilKit fallback path the live crayon line
            // is ALREADY drawn by `zoomProjectionView.setLiveCrayonStroke`
            // (syncLegacyLiveInk routes it there). Drawing it again in this
            // overlay stacked a second semi-transparent wax layer onto the very
            // same line while writing — exactly the "two crayon layers" look.
            // With the Metal engine the overlay stays authoritative (it covers
            // the secondary-page case the shared scene cannot show).
            let pkLiveCrayonSurface = !isMetalEngineActive && live.tool == .pencil &&
                live.noteParent == nil && !live.isClosedFragment
            if !pkLiveCrayonSurface {
                let frame = zoomPageScreenRect(forPage: activePageIndex, in: bounds.size)
                PassivePageRenderer.drawStroke(live, in: ctx, frame: frame)
            }
        }
        ctx.restoreGState()
    }

    func rulerConstrainedPredictedSamples(from predictions: [UITouch]) -> [StrokeSample] {
        var ghost = speedAdaptivePredictedSamples(from: predictions)
        if isRulerVisible, heldShape == nil, let guide = activeRulerGuide, !guide.immune {
            var scratch = guide
            for idx in ghost.indices {
                let rawPt = CGPoint(
                    x: pageFrame.minX + CGFloat(ghost[idx].x) * pageFrame.width,
                    y: pageFrame.minY + CGFloat(ghost[idx].y) * pageFrame.height)
                let clamped = rulerOverlay.constrainStrokePoint(rawPt, session: &scratch)
                let norm = normalized(clamped)
                ghost[idx].x = Double(norm.x)
                ghost[idx].y = Double(norm.y)
            }
        }
        return ghost
    }

    func canonicalTimerBarFrame() -> CGRect {
        let canonicalHistory = canonicalHistoryFrames().rail
        let rightEdge = bounds.width - 14
        let maxW = max(180, bounds.width - 28)
        let width = min(maxW, timerBar.preferredWidth())
        let normalX = max(14, rightEdge - width)

        // V102 (#15) & V105 (#18, #24): Only drop Timer Bar beneath sticky Bar 3 when a sticky
        // Bar 3 is ACTUALLY visible (NOT in Read-Only mode, Lasso, or when top bars are hidden!).
        let statusInset = resolvedStatusInset()
        let topToolbarBottom = isTopBarsHidden
            ? statusInset
            : (upperGreenBaseHeight + secondBarHeight + statusInset)
        let stickyBar3Shown = (compactStickyActive || isCompactStickyBar3) &&
            !isTopBarsHidden && !isReadOnlyMode && hasVisibleBar3Content && !compactStickyBar3.isHidden
        if stickyBar3Shown {
            let underStickyY = topToolbarBottom + barHeight + 6
            let compactX = max(workspaceLeft + 10, min(bounds.width - 10 - width,
                                                       bounds.width - 12 - width))
            return CGRect(x: compactX, y: underStickyY, width: width, height: canonicalHistory.height)
        }
        if isTopBarsHidden {
            return CGRect(x: normalX, y: statusInset + 8, width: width, height: canonicalHistory.height)
        }
        if hasVisibleBar3Content && !isReadOnlyMode && floatingDock == .top {
            let bar3Right = dockCenter(.top).x + dockSize(for: .top).width * 0.5
            if normalX < bar3Right + 12 {
                let underBar3Y = dockCenter(.top).y + barHeight * 0.5 + 8
                return CGRect(x: normalX, y: underBar3Y, width: width, height: canonicalHistory.height)
            }
        }
        // V103 (#9): If Bar 3 is right-docked and overlaps the Timer Bar, shift the Timer Bar left!
        if hasVisibleBar3Content && !isReadOnlyMode && floatingDock == .right {
            let rightDockCenter = dockCenter(.right)
            let bar3Left = rightDockCenter.x - barHeight * 0.5
            let bar3VisualLen = min(dockSize(for: .right).width, maxSideDockVisibleLength())
            let bar3Top = rightDockCenter.y - bar3VisualLen * 0.5
            if (normalX + width) > (bar3Left - 10) && (canonicalHistory.maxY + 8) > bar3Top {
                let minLeft = workspaceLeft + 12 + 2 * barHeight + 10
                let shiftedX = max(minLeft, bar3Left - 10 - width)
                return CGRect(x: shiftedX, y: canonicalHistory.minY,
                              width: width, height: canonicalHistory.height)
            }
        }
        return CGRect(x: normalX,
                      y: canonicalHistory.minY,
                      width: width,
                      height: canonicalHistory.height)
    }

    func layoutTimerBar(animated: Bool) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let target = canonicalTimerBarFrame()
        if !isTimerBarVisible {
            timerBar.frame = CGRect(x: bounds.width + 16, y: target.minY,
                                    width: target.width, height: target.height)
            return
        }
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0,
                           usingSpringWithDamping: 0.86, initialSpringVelocity: 0.15,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.timerBar.frame = target
                self.timerBar.layoutIfNeeded()
                if self.penPanel is TimerSettingsPopoverViewController {
                    self.layoutPenPanel(animated: false)
                }
            }
        } else {
            timerBar.frame = target
            if penPanel is TimerSettingsPopoverViewController {
                layoutPenPanel(animated: false)
            }
        }
    }

    func updateTimerTilePress() {
        guard let timerBtn = bar2UtilityButtons.first(where: { $0.0 == .timer })?.1 else { return }
        let pressed = timerBtn.isHighlighted && isTimerBarVisible
        UIView.animate(withDuration: pressed ? 0.08 : 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.timerSelectedTile.transform = pressed ? CGAffineTransform(scaleX: 0.90, y: 0.90) : .identity
        }
    }

    func showTimerSettingsPopover(from source: UIView) {
        // V101 (#8): Timer settings popover is strictly only openable when idle (not running/paused/finished).
        guard TimerEngine.shared.state == .idle else {
            if penPanel is TimerSettingsPopoverViewController {
                closePenPanel(animated: true)
            }
            return
        }
        if penPanel is TimerSettingsPopoverViewController {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closePreparedPanel(restoreTool: false)
        let vc = TimerSettingsPopoverViewController()
        vc.onFeedback = { [weak self] view, wasPencil in
            self?.interactionFeedback(view, pencil: wasPencil)
        }
        showPenPanel(vc, from: source, forSelection: false, forBar2Anchor: true)
    }

    @objc func handleTimerFinished() {
        if !isTimerBarVisible {
            setTimerBarVisible(true, animated: true)
        } else {
            layoutTimerBar(animated: true)
        }
    }

    // MARK: - V100 (#8): App-Style Speech-Bubble Popover for Deleting a Dynamic Curve / Elbow Point

    func promptDeleteDynamicPoint(strokeID: UUID, handleIndex: Int, sourcePoint: CGPoint) {
        if penPanel != nil { closePenPanel(animated: false) }
        closePopover(animated: false)
        closeArrowheadBar(animated: false)
        selectionOverlay.tappedDynamicPointIndex = handleIndex
        selectionOverlay.setNeedsDisplay()

        let panel = DynamicPointDeletePopoverViewController()
        panel.onFeedback = { [weak self] view, wasPencil in
            self?.selectionActionFeedback(view, pencil: wasPencil)
        }
        panel.onCancelDelete = { [weak self] in
            self?.selectionOverlay.tappedDynamicPointIndex = nil
            self?.selectionOverlay.setNeedsDisplay()
        }
        panel.onConfirmDelete = { [weak self] in
            guard let self else { return }
            self.selectionOverlay.tappedDynamicPointIndex = nil
            guard let idx = self.indexOfStroke(withID: strokeID),
                  var shape = self.page.strokes[idx].shape else {
                self.selectionOverlay.setNeedsDisplay()
                return
            }
            let before = self.page.strokes
            if shape.kind == .dynamicCurve, shape.vertices.count >= 3,
               shape.vertices.indices.contains(handleIndex) {
                shape.vertices.remove(at: handleIndex)
                shape.start = shape.vertices.first ?? shape.start
                shape.end = shape.vertices.last ?? shape.end
                self.page.strokes[idx].setShape(shape)
                self.commitSelectionMutation(before)
            } else if shape.kind == .dynamicElbow,
                      let reduced = DynamicCurveGeometry.removeElbowGrip(
                          corners: shape.vertices, gripIndex: handleIndex) {
                shape.vertices = reduced
                shape.start = reduced.first ?? shape.start
                shape.end = reduced.last ?? shape.end
                self.page.strokes[idx].setShape(shape)
                self.commitSelectionMutation(before)
            }
            self.updateSelectionOverlay()
        }
        showPenPanel(panel, from: selectionOverlay, forSelection: true,
                     anchorPointInSelf: sourcePoint)
    }

    func handleTextDockControl(_ control: TextDockView.Control,
                                       from source: UIView, fromPencil: Bool) {
        guard activePencil == nil else { return }
        interactionFeedback(source, pencil: fromPencil)
        // V91 (#15): Pin button is a direct immediate toggle (no popover).
        if control == .pin {
            if penPanel != nil { closePenPanel(animated: true) }
            isTextToolPinned.toggle()
            refreshTextDock()
            return
        }
        if activeTextPopoverControl == control && penPanel != nil {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        activeTextPopoverControl = control
        refreshTextDock()

        switch control {
        case .fontFamily:
            let vc = TextFontFamilyPopoverViewController(
                selectedFamily: activeTextFormatting.fontFamily,
                defaultFamily: TextToolPreferences.shared.defaultFormatting.fontFamily)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onSelectFont = { [weak self] fam in
                self?.applyBoxWideTextFormattingChange { $0.fontFamily = fam }
            }
            vc.onResetFont = { [weak self] in
                let def = TextToolPreferences.shared.defaultFormatting.fontFamily
                self?.applyBoxWideTextFormattingChange { $0.fontFamily = def }
            }
            vc.onFontListChanged = { [weak self] in
                self?.refreshTextDock()
            }
            showPenPanel(vc, from: source)

        case .fontSize:
            let vc = TextFontSizePopoverViewController(
                fontSize: activeTextFormatting.fontSize,
                defaultSize: TextToolPreferences.shared.defaultFormatting.fontSize)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeSize = { [weak self] sz in
                self?.applyBoxWideTextFormattingChange { $0.fontSize = sz }
            }
            vc.onResetSize = { [weak self] in
                let def = TextToolPreferences.shared.defaultFormatting.fontSize
                self?.applyBoxWideTextFormattingChange { $0.fontSize = def }
            }
            showPenPanel(vc, from: source)

        case .color:
            let pal = PenPaletteViewController(
                family: .main, store: penSettings,
                addingFromDock: false,
                initialColorHex: activeTextFormatting.colorHex)
            pal.customTitle = "Farbe"
            pal.hideSettingsButton = true
            pal.singleResetTitle = "Farbe zurücksetzen"
            pal.isSingleResetEnabled = { [weak self] in
                guard let self else { return false }
                return self.activeTextFormatting.colorHex !=
                    TextToolPreferences.shared.defaultFormatting.colorHex
            }
            pal.onSingleReset = { [weak self] in
                let def = TextToolPreferences.shared.defaultFormatting.colorHex
                self?.applyTextColorChange(def)
            }
            pal.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            pal.onSelectionColor = { [weak self] hex in
                self?.applyTextColorChange(hex)
            }
            showPenPanel(pal, from: source)

        case .boxStyle:
            let vc = TextBoxStylePopoverViewController(formatting: activeTextFormatting,
                                                       penStore: penSettings)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeBoxStyle = { [weak self] style in
                self?.applyBoxWideTextFormattingChange { $0.boxStyle = style }
            }
            vc.onResetBoxStyle = { [weak self] in
                let def = TextToolPreferences.shared.defaultFormatting.boxStyle
                self?.applyBoxWideTextFormattingChange { $0.boxStyle = def }
            }
            showPenPanel(vc, from: source)

        case .alignment:
            let vc = TextAlignmentPopoverViewController(alignment: activeTextFormatting.alignment)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onSelectAlignment = { [weak self] mode in
                self?.applyBoxWideTextFormattingChange { $0.alignment = mode }
            }
            showPenPanel(vc, from: source)

        case .lineSpacing:
            let vc = TextLineSpacingPopoverViewController(
                lineSpacing: activeTextFormatting.lineSpacing,
                defaultLineSpacing: TextToolPreferences.shared.defaultFormatting.lineSpacing)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onChangeLineSpacing = { [weak self] spacing in
                self?.applyBoxWideTextFormattingChange { $0.lineSpacing = spacing }
            }
            vc.onResetLineSpacing = { [weak self] in
                let def = TextToolPreferences.shared.defaultFormatting.lineSpacing
                self?.applyBoxWideTextFormattingChange { $0.lineSpacing = def }
            }
            showPenPanel(vc, from: source)

        case .formatting:
            let states = currentEditorFormatStates()
            let vc = TextFormattingPopoverViewController(
                bold: states.bold, italic: states.italic,
                underline: states.underline, strikethrough: states.strikethrough)
            vc.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            vc.onToggleFlag = { [weak self] flag, enabled in
                self?.applyFormatFlagToggle(flag, enabled: enabled)
            }
            showPenPanel(vc, from: source)

        case .pin:
            break
        }
    }

    func createAndEditTextBox(at screenPoint: CGPoint) {
        commitActiveTextEditing(returnIfUnpinned: false)
        clearSelection()
        let before = page.strokes
        let tapNorm = normalized(screenPoint)
        let (rect, clampedAnchorX) = TextBoxGeometry.initialCreationRect(
            anchorNormalized: tapNorm, formatting: activeTextFormatting)
        let data = TextBoxData(text: "", formatting: activeTextFormatting)
        // V91 (#39): If created inside an unfolded Sticky Note, attach as child!
        let parentNoteID: UUID? = noteIndices.reversed().first(where: { index in
            page.strokes.indices.contains(index) && page.strokes[index].isNote &&
                !page.strokes[index].noteCollapsed &&
                StickyNoteGeometry.contains(tapNorm, note: page.strokes[index])
        }).map { page.strokes[$0].id }
        let stroke = TextBoxGeometry.make(rect: rect, data: data, noteParent: parentNoteID)
        page.strokes.append(stroke)
        rebuildStrokeIndex()
        editingTextBeforeStrokes = before
        textEditorIsAutoGrowing = true
        textEditorAnchorPointNorm = CGPoint(x: clampedAnchorX, y: rect.minY)
        // V92 Red Pin: Remember pinned creation flow across `.textEdit` -> `.textBoxEdit`!
        returnToTextToolWhenCleared = isTextToolPinned
        beginEditingTextStroke(withID: stroke.id, newlyCreated: true, tapScreenPoint: nil)
    }

    func beginEditingTextStroke(withID id: UUID, newlyCreated: Bool,
                                        tapScreenPoint: CGPoint? = nil) {
        if editingTextStrokeID == id { return }
        if editingTextStrokeID != nil {
            commitActiveTextEditing(returnIfUnpinned: false)
        }
        guard let idx = indexOfStroke(withID: id), page.strokes[idx].isText,
              let data = page.strokes[idx].textData else { return }
        // Keep clean selection state in Mode 1 ("Text bearbeiten"): solid border + Selection Bar.
        if penSelectionOnly && penPanel != nil { closePenPanel(animated: false) }
        if !newlyCreated {
            editingTextBeforeStrokes = page.strokes
            textEditorIsAutoGrowing = false
        }
        editingTextStrokeID = id
        editingTextWasNewlyCreated = newlyCreated
        activeTextFormatting = data.formatting
        activeTypingFormatting = data.formatting
        TextToolPreferences.shared.formatting = data.formatting

        // Enter Mode 1 ("Text bearbeiten"): solid frame + Selection Bar, no handles/rotation.
        selectedIDs = [id]
        selectionDirectShape = nil
        clippedHandleIndices = []
        selectionResize = false
        textSelectionMode = .textEdit
        selectionPath = TextBoxGeometry.corners(of: page.strokes[idx])

        // Present the inline editor & claim keyboard focus FIRST so tapping to create a
        // text box shows the box, caret, and keyboard instantaneously without waiting on
        // tool-switch bar animations or synchronous tile bakes.
        syncLiveTextEditorStyle(from: page.strokes[idx], preserveRange: false)
        textEditorContainer.isHidden = false
        insertSubview(textEditorContainer, belowSubview: selectionOverlay)
        layoutActiveTextEditor()
        textEditorView.becomeFirstResponder()

        // Place caret at exact tapped location (or end of text if no tap point).
        let textLen = (textEditorView.text as NSString).length
        if let tapPoint = tapScreenPoint, textLen > 0 {
            let localInText = textEditorView.convert(tapPoint, from: self)
            if let pos = textEditorView.closestPosition(to: localInText) {
                let offset = textEditorView.offset(from: textEditorView.beginningOfDocument, to: pos)
                textEditorView.selectedRange = NSRange(location: max(0, min(textLen, offset)), length: 0)
            }
        } else {
            textEditorView.selectedRange = NSRange(location: textLen, length: 0)
        }

        // V92: Creating (or opening) a text box from `.text` ALWAYS switches active tool
        // to `.lasso` in `.textEdit` mode (preserving `isTextToolPinned` & `returnToTextToolWhenCleared`!).
        if preparedTool == .text {
            select(.lasso, keepActiveTextEdit: true)
        } else {
            refreshTextDock()
        }

        // V92 Unified Layer 1: Hide the committed text box from Layer 1 tiles when editing an existing box.
        if !newlyCreated, let currentIdx = indexOfStroke(withID: id) {
            let refRect = referenceDirtyRect(for: [page.strokes[currentIdx]])
            syncProjectionHiddenStrokeIDs(dirtyRects: refRect.isNull ? nil : [refRect],
                                          allowsHighResolutionRefresh: true)
            pencilKitProjection.refreshCrispObjects(scope: .foreground, contentChanged: true)
        }

        bringSubviewToFront(selectionBar)
        if !floatingBar.isHidden { bringSubviewToFront(floatingBar) }
        if penPanel != nil { bringSubviewToFront(penBubble) }
        bringSubviewToFront(barContainer)
        bringSubviewToFront(hoverOverlay)
        updateSelectionOverlay()
        ensureEditingCaretVisible(animated: true)
    }

    func syncLiveTextEditorStyle(from stroke: InkStroke, preserveRange: Bool) {
        guard let data = stroke.textData else { return }
        let pf = presentationAwarePageFrame()
        let fmt = data.formatting
        let scale = max(0.25, pf.width / TextBoxGeometry.referenceWidth)
        let st = fmt.boxStyle

        if st.isNone {
            textEditorContainer.backgroundColor = .clear
            textEditorContainer.layer.cornerRadius = 0
            textEditorContainer.layer.borderWidth = 0
            textEditorContainer.layer.borderColor = nil
            textEditorContainer.layer.shadowOpacity = 0
            textEditorContainer.layer.shadowRadius = 0
        } else {
            let box = TextBoxGeometry.boxTransform(of: stroke, in: pf)
            let boxSize = CGSize(width: max(36, box.width), height: max(28, box.height))
            if let bgHex = st.backgroundColorHex, st.effectiveBackgroundAlpha > 0.001 {
                textEditorContainer.backgroundColor = PenPalette.color(bgHex)
                    .withAlphaComponent(st.effectiveBackgroundAlpha)
            } else {
                textEditorContainer.backgroundColor = .clear
            }
            textEditorContainer.layer.cornerRadius = TextBoxGeometry.resolvedCornerRadius(
                for: st, boxSize: boxSize, scale: scale)
            let hasBorder = st.borderColorHex != nil && st.borderWidthPt > 0 && st.effectiveBorderAlpha > 0.001
            textEditorContainer.layer.borderWidth = hasBorder ? (st.borderWidthPt * scale) : 0
            textEditorContainer.layer.borderColor = hasBorder
                ? PenPalette.color(st.borderColorHex!).withAlphaComponent(st.effectiveBorderAlpha).cgColor
                : nil
            textEditorContainer.layer.shadowColor = UIColor.black.cgColor
            textEditorContainer.layer.shadowOpacity = st.hasShadow ? 0.16 : 0
            textEditorContainer.layer.shadowRadius = st.hasShadow ? 8 * scale : 0
            textEditorContainer.layer.shadowOffset = CGSize(width: 0, height: 3 * scale)
        }

        let previousRange = textEditorView.selectedRange
        let attr = data.attributedString(scale: scale)
        textEditorLastAppliedScale = scale
        textEditorView.attributedText = attr
        textEditorView.typingAttributes = TextToolPreferences.attributes(
            for: activeTypingFormatting, scale: scale)
        textEditorView.textAlignment = fmt.alignment.nsAlignment
        let len = (textEditorView.text as NSString).length
        if preserveRange {
            let safeLoc = max(0, min(previousRange.location, len))
            let safeLen = max(0, min(previousRange.length, len - safeLoc))
            textEditorView.selectedRange = NSRange(location: safeLoc, length: safeLen)
        } else {
            textEditorView.selectedRange = NSRange(location: len, length: 0)
        }
    }

    func recomputeEditingTextBoxGeometry() {
        guard let id = editingTextStrokeID, let idx = indexOfStroke(withID: id),
              var data = page.strokes[idx].textData else { return }
        data.syncFromAttributedText(textEditorView.attributedText ?? NSAttributedString())
        page.strokes[idx].textData = data
        if textEditorIsAutoGrowing {
            let grown = TextBoxGeometry.autoGrowingRect(
                anchorX: textEditorAnchorPointNorm.x,
                topY: textEditorAnchorPointNorm.y,
                data: data)
            page.strokes[idx] = TextBoxGeometry.updatingRect(grown, on: page.strokes[idx])
        } else {
            page.strokes[idx] = TextBoxGeometry.updatingHeight(
                of: page.strokes[idx], anchorBottom: shouldAnchorTextBoxBottom)
        }
        selectionPath = TextBoxGeometry.corners(of: page.strokes[idx])
        updateSelectionOverlay()
        if penSelectionOnly && penPanel != nil { layoutPenPanel(animated: false) }
    }

    func layoutActiveTextEditor() {
        guard let id = editingTextStrokeID, let idx = indexOfStroke(withID: id),
              let data = page.strokes[idx].textData else { return }
        let pf = presentationAwarePageFrame()
        let scale = max(0.25, pf.width / TextBoxGeometry.referenceWidth)
        let box = TextBoxGeometry.boxTransform(of: page.strokes[idx], in: pf)

        textEditorContainer.transform = .identity
        textEditorContainer.bounds = CGRect(
            origin: .zero,
            size: CGSize(width: max(36, box.width), height: max(28, box.height)))
        textEditorContainer.center = box.center
        textEditorContainer.transform = CGAffineTransform(rotationAngle: box.angle)

        // Uniform 4-side padding matching Core Graphics TextBoxGeometry.draw pixel-for-pixel!
        let inset = TextBoxGeometry.uniformInsetRef(for: data.formatting) * scale
        textEditorView.frame = CGRect(
            x: inset, y: inset,
            width: max(16, textEditorContainer.bounds.width - inset * 2),
            height: max(16, textEditorContainer.bounds.height - inset * 2))

        // Refresh font scale cleanly ONLY when canvas zoom actually changed and
        // never mid-IME/autocorrect composition (protects umlauts/Scribble!).
        if abs(scale - textEditorLastAppliedScale) > 0.01 && textEditorView.markedTextRange == nil {
            let prevRange = textEditorView.selectedRange
            textEditorLastAppliedScale = scale
            textEditorView.attributedText = data.attributedString(scale: scale)
            textEditorView.typingAttributes = TextToolPreferences.attributes(
                for: activeTypingFormatting, scale: scale)
            let len = (textEditorView.text as NSString).length
            let loc = max(0, min(prevRange.location, len))
            let rLen = max(0, min(prevRange.length, len - loc))
            textEditorView.selectedRange = NSRange(location: loc, length: rLen)
        }
    }

    func commitActiveTextEditing(returnIfUnpinned: Bool,
                                         enterTextBoxEditOnCommit: Bool = false) {
        guard let id = editingTextStrokeID else { return }
        let before = editingTextBeforeStrokes
        let wasNew = editingTextWasNewlyCreated
        let attributedSnapshot = textEditorView.attributedText ?? NSAttributedString()
        let finalText = attributedSnapshot.string
        let editRefRect: CGRect = indexOfStroke(withID: id).map {
            referenceDirtyRect(for: [page.strokes[$0]])
        } ?? .null

        editingTextStrokeID = nil
        editingTextBeforeStrokes = nil
        editingTextWasNewlyCreated = false
        textEditorIsAutoGrowing = false
        textEditorView.resignFirstResponder()
        textEditorContainer.isHidden = true
        textEditorContainer.transform = .identity

        let trimmed = finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        var keptBoxID: UUID?
        if let idx = indexOfStroke(withID: id) {
            if trimmed.isEmpty {
                page.strokes.remove(at: idx)
                rebuildStrokeIndex()
                syncProjectionHiddenStrokeIDs(dirtyRects: editRefRect.isNull ? nil : [editRefRect],
                                              allowsHighResolutionRefresh: false)
                if !wasNew, let before {
                    commitSelectionMutation(before)
                } else {
                    pencilKitModelRevision &+= 1
                    pencilKitProjection.setCommitted(displayedPencilKitStrokes(),
                                                     revision: pencilKitModelRevision,
                                                     force: true,
                                                     dirtyRects: editRefRect.isNull ? nil : [editRefRect],
                                                     preserveUnaffectedTiles: !editRefRect.isNull,
                                                     allowsHighResolutionRefresh: true)
                    pencilKitProjectionRevision = pencilKitModelRevision
                    inkLayerCount = page.strokes.count
                }
            } else {
                var data = page.strokes[idx].textData ??
                    TextBoxData(text: finalText, formatting: activeTextFormatting)
                data.syncFromAttributedText(attributedSnapshot)
                page.strokes[idx].textData = data
                page.strokes[idx].appearance.color = data.formatting.colorHex
                page.strokes[idx] = TextBoxGeometry.updatingHeight(of: page.strokes[idx])
                keptBoxID = id
                let finalRefRect = referenceDirtyRect(for: [page.strokes[idx]])
                var dirtyRects: [CGRect] = []
                if !editRefRect.isNull && !editRefRect.isEmpty { dirtyRects.append(editRefRect) }
                if !finalRefRect.isNull && !finalRefRect.isEmpty { dirtyRects.append(finalRefRect) }
                syncProjectionHiddenStrokeIDs(dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                                              allowsHighResolutionRefresh: false)
                if let before, before != page.strokes {
                    commitSelectionMutation(before)
                } else {
                    pencilKitModelRevision &+= 1
                    pencilKitProjection.setCommitted(displayedPencilKitStrokes(),
                                                     revision: pencilKitModelRevision,
                                                     force: true,
                                                     dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                                                     preserveUnaffectedTiles: !dirtyRects.isEmpty,
                                                     allowsHighResolutionRefresh: true)
                    pencilKitProjectionRevision = pencilKitModelRevision
                    inkLayerCount = page.strokes.count
                }
            }
        } else {
            syncProjectionHiddenStrokeIDs(allowsHighResolutionRefresh: true)
        }

        // V92 Two-Step Tap-Outside:
        // - If non-empty & `enterTextBoxEditOnCommit`: transition smoothly from `.textEdit` -> `.textBoxEdit`!
        // - If empty (deleted) & Red Pin is active: return immediately to `.text` tool!
        if enterTextBoxEditOnCommit, let keptBoxID, indexedStroke(withID: keptBoxID) != nil {
            if penSelectionOnly && penPanel != nil { closePenPanel(animated: false) }
            enterTextBoxEdit(for: keptBoxID)
            return
        }

        // Clear the Mode 1 selection frame cleanly.
        if textSelectionMode == .textEdit {
            selectedIDs.removeAll()
            selectionPath.removeAll()
            textSelectionMode = .none
            selectionResize = false
            updateSelectionOverlay()
        }

        if enterTextBoxEditOnCommit && keptBoxID == nil && returnToTextToolWhenCleared && isTextToolPinned {
            returnToTextToolPreservingPin()
            return
        }

        if returnIfUnpinned && !isTextToolPinned && preparedTool == .text {
            restoreToolAfterTextTool()
        }
    }

    func restoreToolAfterTextTool() {
        if let prevPrepared = preparedBeforeTextTool, prevPrepared != .text,
           prevPrepared != .images, prevPrepared != .stickers,
           let button = preparedButtons.first(where: { $0.0 == prevPrepared })?.1 {
            selectPrepared(prevPrepared, from: button, userInitiated: false)
        } else {
            select(toolBeforeTextTool)
        }
    }

}
