import UIKit
import GoodNotesEngine

// MARK: - NotebookView+SelectionAndTransform.swift

extension NotebookView {
    // MARK: - Lasso, whole-stroke selection and editing

    // Every index-based lookup below trusts `strokeIndicesByID` only when the
    // recorded slot still holds the requested ID. A page mutation that has not
    // rebuilt the index yet therefore degrades to the old linear scan instead
    // of returning a wrong or missing stroke.
    func strokeIndices(of id: UUID) -> [Int] {
        if let cached = strokeIndicesByID[id], !cached.isEmpty,
           cached.allSatisfy({ page.strokes.indices.contains($0) && page.strokes[$0].id == id }) {
            return cached
        }
        var scanned: [Int] = []
        for index in page.strokes.indices where page.strokes[index].id == id {
            scanned.append(index)
        }
        return scanned
    }

    /// Page-ordered hit candidates around a contact point. Geometry still runs
    /// through the exact existing hit test; the spatial grid only removes ink
    /// whose padded bounds cannot intersect this local contact area.
    func nearbyStrokeIndices(at normalizedPoint: CGPoint,
                                     radiusInPoints: CGFloat) -> [Int] {
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0 else { return [] }
        let center = CGPoint(x: frame.minX + normalizedPoint.x * frame.width,
                             y: frame.minY + normalizedPoint.y * frame.height)
        let radius = max(0, radiusInPoints)
        let query = CGRect(x: center.x - radius, y: center.y - radius,
                           width: 2 * radius, height: 2 * radius)
        // Notes and strokes share the same padded page-space grid, so even a
        // note sheet with no Pencil samples is a local lookup, not a page scan.
        let candidateIDs = strokeIDs(near: query)
        var indices: [Int] = []
        for id in candidateIDs { indices.append(contentsOf: strokeIndicesByID[id] ?? []) }
        return Array(Set(indices)).sorted()
    }

    func nearbyStrokes(at normalizedPoint: CGPoint,
                               radiusInPoints: CGFloat) -> [InkStroke] {
        nearbyStrokeIndices(at: normalizedPoint, radiusInPoints: radiusInPoints)
            .compactMap { page.strokes.indices.contains($0) ? page.strokes[$0] : nil }
    }

    func strokes(intersecting normalizedRect: CGRect) -> [InkStroke] {
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0,
              !normalizedRect.isNull, !normalizedRect.isEmpty else { return [] }
        let query = CGRect(x: frame.minX + normalizedRect.minX * frame.width,
                           y: frame.minY + normalizedRect.minY * frame.height,
                           width: normalizedRect.width * frame.width,
                           height: normalizedRect.height * frame.height)
        let candidateIDs = strokeIDs(near: query)
        var indices: [Int] = []
        for id in candidateIDs { indices.append(contentsOf: strokeIndicesByID[id] ?? []) }
        return Array(Set(indices)).sorted()
            .compactMap { page.strokes.indices.contains($0) ? page.strokes[$0] : nil }
    }

    func indexOfStroke(withID id: UUID) -> Int? {
        if let index = strokeIndex[id], page.strokes.indices.contains(index),
           page.strokes[index].id == id {
            return index
        }
        return strokeIndices(of: id).first
    }

    /// First note sheet carrying `id`, matching the former
    /// `firstIndex(where: { $0.id == id && $0.isNote })` order exactly.
    func indexedNoteIndex(withID id: UUID) -> Int? {
        for index in strokeIndices(of: id) where page.strokes[index].isNote {
            return index
        }
        return nil
    }

    func indexedStroke(withID id: UUID) -> InkStroke? {
        guard let index = indexOfStroke(withID: id) else { return nil }
        return page.strokes[index]
    }

    /// First note sheet carrying `id`, matching the former
    /// `first(where: { $0.id == id && $0.isNote })` order exactly.
    func indexedNote(withID id: UUID) -> InkStroke? {
        guard let index = indexedNoteIndex(withID: id) else { return nil }
        return page.strokes[index]
    }

    /// Selected strokes in page order. Reading the order index avoids walking
    /// the whole page for every overlay and hit-test pass; the sort keeps the
    /// pre-existing ordering contract of the former `filter`.
    var selectedStrokes: [InkStroke] {
        guard !selectedIDs.isEmpty else { return [] }
        var indices: [Int] = []
        indices.reserveCapacity(selectedIDs.count)
        for id in selectedIDs { indices.append(contentsOf: strokeIndices(of: id)) }
        guard !indices.isEmpty else { return [] }
        if indices.count > 1 { indices.sort() }
        return indices.map { page.strokes[$0] }
    }

    /// V105 (#19): True when the current selection consists solely of a single tapped locked
    /// Image or Text Box — shows green border ONLY (no handles) + wide single "Entsperren" button.
    var isLockedSelectionActive: Bool {
        selectedStrokes.count == 1 &&
        selectedStrokes[0].isLocked &&
        (selectedStrokes[0].isImage || selectedStrokes[0].isText)
    }

    func hitLockedObject(at point: CGPoint) -> UUID? {
        for stroke in page.strokes.reversed() where stroke.isLocked && (stroke.isImage || stroke.isText) {
            if let pid = stroke.noteParent, indexedStroke(withID: pid)?.noteCollapsed == true {
                continue
            }
            if stroke.isImage {
                if SelectionGeometry.contains(point, polygon: ImageGeometry.corners(of: stroke)) {
                    return stroke.id
                }
            } else if stroke.isText {
                if SelectionGeometry.contains(point, polygon: TextBoxGeometry.corners(of: stroke)) {
                    return stroke.id
                }
            }
        }
        return nil
    }

    func selectLockedItem(_ strokeID: UUID) {
        guard let stroke = indexedStroke(withID: strokeID),
              stroke.isLocked, (stroke.isImage || stroke.isText) else { return }
        closePenPanel(animated: false)
        closeArrowheadBar(animated: false)
        lassoPoints.removeAll()
        selectedIDs = [strokeID]
        selectionResize = false
        selectionDirectShape = nil
        textSelectionMode = .none
        clippedHandleIndices = []
        selectionPath = stroke.isImage
            ? ImageGeometry.corners(of: stroke)
            : TextBoxGeometry.corners(of: stroke)
        updateSelectionOverlay()
    }

    /// V106 (#7): Safe visible viewport for slid green table divider dots — inset cleanly below
    /// any top bars (`compactStickyBar3`, top-docked `floatingBar`, `historyBar`) so slid dots
    /// NEVER hide behind foreground chrome and are always effortless to grab!
    var effectiveTableVisibleViewport: CGRect {
        var topInset: CGFloat = 0
        if !isTopBarsHidden {
            if compactStickyActive && !compactStickyBar3.isHidden {
                topInset = max(topInset, compactStickyBar3.frame.maxY - canvasRect.minY)
            } else {
                if !floatingBar.isHidden && !floatingHidden && floatingDock == .top {
                    topInset = max(topInset, floatingBar.frame.maxY - canvasRect.minY)
                }
                if !historyBar.isHidden {
                    topInset = max(topInset, historyBar.frame.maxY - canvasRect.minY)
                }
            }
        }
        let safeTop = canvasRect.minY + max(0, topInset)
        return CGRect(x: canvasRect.minX,
                      y: safeTop,
                      width: canvasRect.width,
                      height: max(1, canvasRect.maxY - safeTop))
    }

    func updateSelectionOverlay() {
        updateFingerScrollViewTouchPolicy()
        selectionOverlay.paper = presentationAwarePageFrame()
        // V105 (#13) / V106 (#7): Provide unobstructed visible canvas rect so slid green table
        // divider dots sit cleanly below top bars and away from screen bezels!
        selectionOverlay.visibleViewport = effectiveTableVisibleViewport
        let clipTop = canvasRect.minY
        // V85 (#4): Never clip Lasso contours, Resize handles, rotation knob,
        // or Edit Points handles to pageFrame — allow rendering beyond paper edges.
        selectionOverlay.clipRect = CGRect(x: 0, y: clipTop,
            width: bounds.width, height: max(0, bounds.height - clipTop))
        selectionOverlay.transferHighlight = (dropTargetNoteID ?? dragSourceNoteID).flatMap { id in
            indexedNote(withID: id).map(StickyNoteGeometry.rect)
        }
        selectionOverlay.inkColor = Self.defaultLassoColor
        selectionOverlay.closeWhileDrawing = lassoMode == .rectangle
        selectionOverlay.directShape = selectionDirectShape != nil
        selectionOverlay.lasso = lassoPoints
        selectionOverlay.selectedPath = selectionPath
        if let id = selectionDirectShape, let stroke = indexedStroke(withID: id) {
            selectionOverlay.shapeHandles = stroke.shape?.editHandles() ??
                (stroke.wasPrecisionClipped ? clippedHandleIndices.compactMap {
                    stroke.samples.indices.contains($0) ? stroke.samples[$0].point : nil
                } : [])
            // V84: Never show dashed frame lines around circles/ovals in Edit Points.
            selectionOverlay.shapeFrameCorners = []
            // V97 (#15): Populate dynamic curve "+" handles & elbow pill grip visuals.
            if let shape = stroke.shape, shape.kind == .dynamicCurve {
                selectionOverlay.dynamicCurveMode = true
                selectionOverlay.dynamicElbowMode = false
                let plusList = DynamicCurveGeometry.curvePlusHandles(
                    controlPoints: shape.vertices, paperRect: pageFrame)
                selectionOverlay.dynamicPlusHandles = plusList.map(\.point)
                selectionOverlay.dynamicElbowPillAngles = [:]
            } else if let shape = stroke.shape, shape.kind == .dynamicElbow {
                selectionOverlay.dynamicCurveMode = false
                selectionOverlay.dynamicElbowMode = true
                selectionOverlay.dynamicPlusHandles = []
                let grips = DynamicCurveGeometry.elbowEditHandles(corners: shape.vertices)
                var pillAngles: [Int: CGFloat] = [:]
                for (idx, grip) in grips.enumerated() where grip.segmentIndex != nil {
                    pillAngles[idx] = grip.isHorizontal ? 0 : (.pi * 0.5)
                }
                selectionOverlay.dynamicElbowPillAngles = pillAngles
            } else {
                selectionOverlay.dynamicCurveMode = false
                selectionOverlay.dynamicElbowMode = false
                selectionOverlay.dynamicPlusHandles = []
                selectionOverlay.dynamicElbowPillAngles = [:]
            }
        } else {
            selectionOverlay.shapeHandles = []
            selectionOverlay.shapeFrameCorners = []
            selectionOverlay.dynamicCurveMode = false
            selectionOverlay.dynamicElbowMode = false
            selectionOverlay.dynamicPlusHandles = []
            selectionOverlay.dynamicElbowPillAngles = [:]
            selectionOverlay.tappedDynamicPointIndex = nil
        }
        let currentSelection = selectedIDs.isEmpty ? [] : selectedStrokes
        let lockedMode = currentSelection.count == 1 &&
            currentSelection[0].isLocked &&
            (currentSelection[0].isImage || currentSelection[0].isText)
        selectionOverlay.lockedPreviewMode = lockedMode
        selectionOverlay.resizeMode = selectionResize && !lockedMode
        selectionOverlay.textEditMode = textSelectionMode == .textEdit && !lockedMode
        selectionOverlay.textBoxEditMode = textSelectionMode == .textBoxEdit && !lockedMode
        if let tableStroke = selectedTableStroke, let td = tableStroke.tableData, selectionResize {
            selectionOverlay.tableMode = true
            selectionOverlay.activeTableData = td
            selectionOverlay.tableDividerDots = TableGeometry.dividerDots(for: td)
            selectionOverlay.allowsRotation = false
        } else {
            selectionOverlay.tableMode = false
            selectionOverlay.activeTableData = nil
            selectionOverlay.tableDividerDots = []
            selectionOverlay.hoveredTableBoxHandleIndex = nil
            selectionOverlay.activeTableBoxHandleIndex = nil
            selectionOverlay.hoveredTableDotIndex = nil
            selectionOverlay.activeTableDotIndex = nil
            selectionOverlay.hoveredTableAddColumn = false
            selectionOverlay.hoveredTableAddRow = false
            selectionOverlay.tableDeleteHighlightRect = nil
            selectionOverlay.tableDeleteBadgeScreenPoint = nil
            selectionOverlay.allowsRotation = !lockedMode &&
                textSelectionMode != .textEdit &&
                selectedTableStroke == nil &&
                !currentSelection.contains(where: { $0.isNote })
        }
        // V105 (#12): Keep `selectionOverlay` visible during 2-finger pan/zoom so the Lasso
        // contour/box tracks `pageFrame` smoothly at 120 Hz without disappearing or flickering!
        let visible = lassoPoints.count >= 2 || !selectedIDs.isEmpty
        let wasHidden = selectionOverlay.isHidden
        selectionOverlay.isHidden = !visible
        if visible && wasHidden && !selectionHiddenForNavigation {
            selectionOverlay.alpha = 0
            UIView.animate(withDuration: 0.12) { self.selectionOverlay.alpha = 1 }
        } else if visible {
            selectionOverlay.alpha = 1
        }
        layoutSelectionControls(precomputedSelection: currentSelection)
    }

    func setSelectionBarVisible(_ visible: Bool) {
        guard selectionBarVisible != visible else { return }
        if !visible { closeArrowheadBar(animated: false) }
        selectionBarVisible = visible
        selectionBar.layer.removeAllAnimations()
        if visible {
            selectionBar.alpha = 0
            selectionBar.isHidden = false
        }
        UIView.animate(withDuration: 0.10, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.selectionBar.alpha = visible ? 1 : 0
        } completion: { _ in
            if !self.selectionBarVisible { self.selectionBar.isHidden = true }
        }
    }

    func layoutSelectionControls(precomputedSelection: [InkStroke]? = nil) {
        guard !selectionHiddenForNavigation, transformTouch == nil,
              activeTableTouch == nil, tableDragSession == nil,
              !selectedIDs.isEmpty else {
            setSelectionBarVisible(false)
            return
        }
        // V111: Compute `selectedStrokes` ONCE per layout instead of 10x repeated array allocations!
        let selection = precomputedSelection ?? selectedStrokes
        guard let selected = SelectionGeometry.bounds(of: selection) else {
            setSelectionBarVisible(false)
            return
        }
        // Direct point mode must still expose the switch to bounding-box resize.
        // V105 (#19): Locked Image/Text tap-selection displays ONLY the wide "Entsperren" button.
        let lockedMode = selection.count == 1 &&
            selection[0].isLocked &&
            (selection[0].isImage || selection[0].isText)
        selectionBar.lockedOnlyMode = lockedMode
        let noResize = selectionResize
        selectionBar.resizing = noResize
        let textOnlySelection = (textSelectionMode == .textBoxEdit || textSelectionMode == .textEdit) &&
            !selection.isEmpty && selection.allSatisfy(\.isText)
        selectionBar.allowsTextActions = textOnlySelection
        if textOnlySelection, let fmt = selection.first?.textData?.formatting {
            let displayedFmt = (editingTextStrokeID != nil) ? activeTextFormatting : fmt
            selectionBar.updateTextActionVisuals(formatting: displayedFmt, activeAction: activeSelectionTextAction)
        }
        selectionBar.allowsRecolor = selection.contains { !$0.isImage }
        selectionBar.allowsStrokeSettings = selection.contains { eligibleForStrokeSettings($0) }
        selectionBar.allowsArrowheadActions = !selection.isEmpty &&
            selection.allSatisfy(\.supportsArrowheads)
        let isSingleTableSelection = selectedTableStroke != nil
        selectionBar.allowsResize = !(isSingleTableSelection && selectionResize) &&
            !selection.allSatisfy { $0.isNote && $0.noteCollapsed }
        // V100 (#12): Duplicate is disabled for tables (tables cannot overlap other tables).
        selectionBar.allowsDuplicate = !isSingleTableSelection && !selection.contains(where: \.isTable)
        let selectedImages = selection.filter(\.isImage)
        // V100 (#4): Enable "Bild zuschneiden" whenever at least 1 and at most 1 image is
        // selected, regardless of what other objects are also selected!
        selectionBar.allowsCropImage = selectedImages.count == 1
        let notes = selection.filter(\.isNote)
        // V84: "Einklappen" is available whenever min 1 & max 1 unfolded note is selected
        // (and "Aufklappen" when a single folded note is selected in Normal mode).
        selectionBar.noteAction = notes.count == 1 ?
            (notes[0].noteCollapsed && !selectionResize ? .unfold :
                !notes[0].noteCollapsed ? .fold : nil) : nil
        // V84: "Punkte verschieben" is available whenever min 1 & max 1 editable geometric object is selected.
        let editableGeometryCount = selection.filter { editablePointShape($0) }.count
        selectionBar.allowsPointsMode = selectionDirectShape == nil && editableGeometryCount == 1
        // Unified screen-edge placement across all modes: compare free vertical
        // space above vs below the selection (also respecting the software keyboard
        // in `.textEdit`) and clamp width so horizontal scrolling takes over cleanly.
        let safeTop = canvasRect.minY + (compactStickyActive ? barHeight : 0) + 8
        let safeBottom = bounds.height - max(safeAreaInsets.bottom, activeKeyboardHeight) - 8
        let safeLeft = workspaceLeft + 8
        let safeRight = bounds.maxX - 8
        let safeWidth = max(120, safeRight - safeLeft)
        guard safeBottom - safeTop >= 44 else {
            setSelectionBarVisible(false)
            return
        }
        let barHeight: CGFloat = 40
        let barWidth = min(selectionBar.preferredWidth, safeWidth)
        // Anchor to the actual selected contour / shape bounds.
        // V98 (#4): In Edit Points mode, union the visual contour with ALL actual editable
        // handle points (e.g., heavily rounded triangle apex vertices sit well above the rounded
        // curve!) so the Lasso Bar never overlaps the top edit point.
        let pathBox: CGRect
        if let shapeID = selectionDirectShape {
            var expanded = selected
            var handlePts: [CGPoint] = []
            if let directStroke = indexedStroke(withID: shapeID) {
                if let shape = directStroke.shape {
                    if shape.kind == .dynamicElbow {
                        handlePts = DynamicCurveGeometry.elbowEditHandles(corners: shape.vertices).map(\.point)
                    } else if shape.kind == .dynamicCurve {
                        handlePts = shape.vertices
                    } else if !shape.vertices.isEmpty {
                        handlePts = shape.vertices
                    } else if !shape.corners.isEmpty {
                        handlePts = shape.corners
                    } else {
                        handlePts = [shape.start, shape.end]
                    }
                } else {
                    handlePts = selectionOverlay.shapeHandles
                }
            }
            for pt in handlePts {
                let minX = min(expanded.minX, pt.x)
                let minY = min(expanded.minY, pt.y)
                let maxX = max(expanded.maxX, pt.x)
                let maxY = max(expanded.maxY, pt.y)
                expanded = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
            pathBox = expanded
        } else if let first = selectionPath.first {
            let xs = selectionPath.map(\.x), ys = selectionPath.map(\.y)
            let minX = xs.min() ?? first.x, maxX = xs.max() ?? first.x
            let minY = ys.min() ?? first.y, maxY = ys.max() ?? first.y
            pathBox = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        } else { pathBox = selected }
        var box = selectionOverlay.screen(pathBox)
        if let tableStroke = selectedTableStroke, let td = tableStroke.tableData, selectionResize {
            // V119: table handles must sit on the presentation sheet like every other overlay.
            box = TableGeometry.resizeBoxGeometry(for: td,
                                                  pageFrame: presentationAwarePageFrame()).boxRect
        }
        let handleClearance: CGFloat = selectionDirectShape != nil ? 12 : (selectionResize ? 10 : 0)
        let rawTop = box.minY - handleClearance
        let boxTop = selectionOverlay.rotationHandle().map { min(rawTop, $0.y - 16) } ?? rawTop
        let boxBottom = box.maxY + handleClearance
        let gap: CGFloat = 14
        let spaceAbove = boxTop - safeTop
        let spaceBelow = safeBottom - boxBottom
        let needed = barHeight + gap
        let y: CGFloat
        if spaceAbove >= needed && spaceBelow >= needed {
            // Both sides fit comfortably: keep below in Resize (away from top
            // rotation grip), above in Normal/Edit Points, or pick side with
            // clearly more room near the top edge.
            y = selectionResize ? (boxBottom + gap) : (boxTop - gap - barHeight)
        } else if spaceAbove >= needed {
            y = boxTop - gap - barHeight
        } else if spaceBelow >= needed {
            y = boxBottom + gap
        } else {
            // Selection spans nearly the whole viewport height: anchor cleanly
            // to whichever edge has more screen room, never hiding the bar.
            y = spaceAbove >= spaceBelow ? safeTop : (safeBottom - barHeight)
        }
        let clampedY = max(safeTop, min(safeBottom - barHeight, y))
        // V100 (#9): Horizontally center the Lasso Bar on the VISIBLE on-screen portion
        // of the selection (not the off-screen total selection center).
        let visibleViewport = CGRect(x: safeLeft, y: safeTop,
                                     width: max(1, safeRight - safeLeft),
                                     height: max(1, safeBottom - safeTop))
        let visibleSelection = box.intersection(visibleViewport)
        let anchorMidX = (!visibleSelection.isNull && visibleSelection.width > 1)
            ? visibleSelection.midX
            : box.midX
        let clampedX = max(safeLeft, min(safeRight - barWidth, anchorMidX - barWidth / 2))
        selectionBar.frame = CGRect(x: clampedX, y: clampedY, width: barWidth, height: barHeight)
        selectionBar.setColors(selectedColorsForSelectionBar())
        setSelectionBarVisible(true)
        if penSelectionOnly && penPanel != nil { layoutPenPanel(animated: false) }
        if arrowheadBarPopover != nil { positionArrowheadBar() }
    }

    /// V92: Resolves exact colors for the Selection Bar color circle:
    /// - In `.textEdit`: selected character range colors (`TextBoxData.colorHexes(in:)`)
    ///   or current caret typing color when selection is empty.
    /// - In `.textBoxEdit` / general selection: all distinct colors inside selected Text Boxes
    ///   plus appearance colors of selected non-image ink/shapes (enabling split/rainbow circles).
    func selectedColorsForSelectionBar() -> [String] {
        if let editID = editingTextStrokeID,
           let data = indexedStroke(withID: editID)?.textData {
            let sel = textEditorView.selectedRange
            if sel.length > 0 {
                let colors = data.colorHexes(in: sel)
                if !colors.isEmpty { return colors }
            }
            return [activeTypingFormatting.colorHex]
        }
        var colors: [String] = []
        for stroke in selectedStrokes {
            if stroke.isText, let data = stroke.textData {
                let len = (data.text as NSString).length
                if len > 0 {
                    colors.append(contentsOf: data.colorHexes(in: NSRange(location: 0, length: len)))
                } else {
                    colors.append(data.formatting.colorHex)
                }
            } else if !stroke.isImage {
                colors.append(stroke.appearance.color)
            }
        }
        return colors
    }

    func returnToTextToolPreservingPin() {
        returnToTextToolWhenCleared = false
        guard isTextToolPinned,
              let textBtn = preparedButtons.first(where: { $0.0 == .text })?.1 else { return }
        selectPrepared(.text, from: textBtn, userInitiated: false)
        refreshTextDock()
    }

    func reconcileSelectionAfterHistory() {
        selectedIDs.formIntersection(Set(page.strokes.map(\.id)))
        if selectedIDs.isEmpty { clearSelection() }
        else { updateSelectionOverlay() }
    }

    func clearSelection() {
        selectionOverlay.endGPUOutlineDrag()
        // Fade a snapshot of the old contour/handles; the real overlay can
        // immediately stop intercepting and be cleared for the next selection.
        if !selectionOverlay.isHidden,
           let fading = selectionOverlay.snapshotView(afterScreenUpdates: false) {
            fading.frame = selectionOverlay.frame
            fading.isUserInteractionEnabled = false
            insertSubview(fading, aboveSubview: selectionOverlay)
            UIView.animate(withDuration: 0.12, animations: {
                fading.alpha = 0
            }, completion: { _ in fading.removeFromSuperview() })
        }
        selectedIDs.removeAll()
        dropTargetNoteID = nil
        dragSourceNoteID = nil
        selectionHiddenForNavigation = false
        if !lassoLiveEditedStrokeIDs.isEmpty {
            lassoLiveEditedStrokeIDs.removeAll()
            syncProjectionHiddenStrokeIDs(allowsHighResolutionRefresh: true)
            syncActiveLiveOverlayLayers()
            pencilKitProjection.invalidateLiveInk()
        }
        selectionPath.removeAll()
        lassoPoints.removeAll()
        selectionDirectShape = nil
        clippedHandleIndices = []
        selectionResize = false
        textSelectionMode = .none
        tableDragSession = nil
        tablePendingDeleteAxis = nil
        tablePendingDeleteIndex = nil
        activeTableTouch = nil
        pasteMenuInteraction.dismissMenu()
        selectionMenuRequested = false
        pasteMenuVisible = false
        closeArrowheadBar(animated: false)
        selectionOverlay.hoveredHandleIndex = nil
        selectionOverlay.hoveredPlusIndex = nil
        selectionOverlay.hoveredRotationHandle = false
        selectionOverlay.tappedDynamicPointIndex = nil
        if penSelectionOnly && penPanel != nil { closePenPanel(animated: true) }
        updateSelectionOverlay()
    }

    func isDirectEditableShape(_ stroke: InkStroke?) -> Bool {
        guard let stroke, !stroke.isNote, !stroke.isImage, !stroke.isText, stroke.tool != .tape else { return false }
        return stroke.shape != nil || stroke.wasPrecisionClipped || stroke.isClosedFragment
    }

    func selectSingleStroke(_ id: UUID) {
        // V93: Single-tapped Text Boxes (including inside Sticky Notes) ALWAYS enter
        // dedicated `.textBoxEdit` mode and NEVER fall into normal Lasso selection!
        if indexedStroke(withID: id)?.isText == true {
            enterTextBoxEdit(for: id)
            return
        }
        selectedIDs = [id]
        selectionResize = false
        textSelectionMode = .none
        let stroke = indexedStroke(withID: id)
        selectionDirectShape = isDirectEditableShape(stroke) ? id : nil
        if stroke?.isText != true && (isTextToolPinned || returnToTextToolWhenCleared) {
            isTextToolPinned = false
            returnToTextToolWhenCleared = false
            refreshTextDock()
        }
        if let stroke, stroke.wasPrecisionClipped && stroke.shape == nil {
            clippedHandleIndices = SelectionGeometry.editableIndices(of: stroke)
        } else { clippedHandleIndices = [] }
        if let stroke, stroke.isNote {
            let box = StickyNoteGeometry.rect(stroke)
            selectionPath = [CGPoint(x: box.minX, y: box.minY),
                             CGPoint(x: box.maxX, y: box.minY),
                             CGPoint(x: box.maxX, y: box.maxY),
                             CGPoint(x: box.minX, y: box.maxY)]
        } else if let stroke, stroke.isImage {
            selectionPath = ImageGeometry.corners(of: stroke)
        } else if let stroke, stroke.isText {
            selectionPath = TextBoxGeometry.corners(of: stroke)
        } else if let shape = stroke?.shape {
            selectionPath = shape.points()
        } else if let stroke, stroke.wasPrecisionClipped {
            selectionPath = stroke.samples.map(\.point)
        } else if let stroke, let box = SelectionGeometry.bounds(of: [stroke]) {
            // A tiny dot or vertical line still needs a visible, movable
            // selection; otherwise its Bar appears with no selected outline.
            let pad = 7 / max(1, pageFrame.width)
            let x0 = box.minX - pad, x1 = box.maxX + pad
            let yPad = pad / InkGeometry.pageAspect
            let y0 = box.minY - yPad, y1 = box.maxY + yPad
            selectionPath = [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0),
                             CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1)]
        } else {
            selectionPath = []
        }
        lassoPoints.removeAll()
        updateSelectionOverlay()
    }

    func tappableNoteGeometry(_ stroke: InkStroke) -> Bool {
        stroke.noteParent != nil && !stroke.isNote && stroke.shape != nil
    }

    func note(at point: CGPoint) -> InkStroke? {
        for index in noteIndices.reversed() where page.strokes.indices.contains(index) {
            let candidate = page.strokes[index]
            if StickyNoteGeometry.contains(point, note: candidate) { return candidate }
        }
        return nil
    }

    func toggleNote(_ id: UUID) {
        guard let index = indexedNoteIndex(withID: id) else { return }
        let before = page.strokes
        page.strokes[index] = StickyNoteGeometry.toggle(page.strokes[index])
        clearSelection()
        commitSelectionMutation(before)
    }

    func tapeIndex(at point: CGPoint) -> Int? {
        let frame = pageFrame
        let screen = CGPoint(x: frame.minX + point.x * frame.width,
                             y: frame.minY + point.y * frame.height)
        for index in page.strokes.indices.reversed() {
            let stroke = page.strokes[index]
            guard stroke.tool == .tape, !stroke.samples.isEmpty else { continue }
            let step = max(1, stroke.samples.count / 700)
            var indices = Array(stride(from: 0, to: stroke.samples.count, by: step))
            if let last = stroke.samples.indices.last, indices.last != last { indices.append(last) }
            var positions: [CGPoint] = indices.map { i in
                let sample = stroke.samples[i]
                return CGPoint(x: frame.minX + CGFloat(sample.x) * frame.width,
                               y: frame.minY + CGFloat(sample.y) * frame.height)
            }
            if stroke.appearance.straightTape && positions.count > 4 {
                let count = min(9, positions.count - 1)
                let tail = positions.suffix(count)
                positions[positions.count - 1] = CGPoint(
                    x: tail.reduce(0) { $0 + $1.x } / CGFloat(count),
                    y: tail.reduce(0) { $0 + $1.y } / CGFloat(count))
            }
            if stroke.appearance.straightTape && positions.count > 1 {
                positions = [positions[0], positions[positions.count - 1]]
            }
            let rolls: [CGFloat]
            if stroke.appearance.straightTape && positions.count > 1 {
                let a = positions[0], b = positions[1]
                let angle = atan2(b.y - a.y, b.x - a.x)
                rolls = [angle, angle]
            } else {
                rolls = TapeNib.stabilizedRolls(indices.map { i in
                    stroke.appearance.reactToRotation ? -CGFloat(stroke.samples[i].roll) : 0
                })
            }
            let height = max(8, CGFloat(stroke.appearance.widthMM) / max(1.0, InkGeometry.pageWidthMM) * frame.width)
            let painted = TapeNib.sweptPath(points: positions, height: height, rolls: rolls)
            if painted.contains(screen, using: .winding, transform: .identity) { return index }
        }
        return nil
    }

    func handleTapeTap(at point: CGPoint, pencil: Bool = false) -> Bool {
        // V84: Tapping Tape (Pencil in Lasso or finger in ANY tool) toggles reveal
        // (no shadow + semi-transparent; second tap restores opaque + shadow).
        if pencil && (tool != .lasso || !extraLassoFilters[2]) { return false }
        guard let index = tapeIndex(at: point), page.strokes.indices.contains(index) else {
            return false
        }
        let before = page.strokes
        let previousSuppress = suppressPencilKitModelSync
        if pencilKitProjection.superview != nil { suppressPencilKitModelSync = true }
        page.strokes[index].tapeRevealed.toggle()
        suppressPencilKitModelSync = previousSuppress
        rebuildStrokeIndex()
        if !syncPencilKitDiff(from: before, to: page.strokes) {
            let dirty = changedRegion(before: before, after: page.strokes)
            if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: before.count) {
                rebuildInkLayers()
            }
        }
        return true
    }

    /// Places a square Sticky Note sized relative to the current screen/zoom in
    /// fixed page coordinates, in the selected note color, unfolded, and switches
    /// immediately to Lasso Resize mode with the new note selected.
    func placeStickyNote(at location: CGPoint) {
        guard containsPage(location), pageFrame.width > 0, pageFrame.height > 0 else { return }
        let before = page.strokes
        let color = NoteColorDock.colors[noteDock.selectedIndex]
        let screenSide: CGFloat = min(190, max(120, min(canvasRect.width, canvasRect.height) * 0.24))
        let note = StickyNoteGeometry.make(
            at: normalized(location),
            color: color,
            size: CGSize(width: screenSide / pageFrame.width,
                         height: screenSide / pageFrame.height))
        page.strokes.append(note)
        commitSelectionMutation(before)
        select(.lasso)
        selectSingleStroke(note.id)
        performSelectionAction(.resize, feedback: false)
    }

    /// V85 (#14): Geometric shapes owned by an unfolded Sticky Note that extend
    /// outside its border must stay tappable outside the note too.
    func isVisibleForOutsideTap(_ stroke: InkStroke) -> Bool {
        guard let parentID = stroke.noteParent else { return true }
        guard let parent = indexedNote(withID: parentID) else { return false }
        return !parent.noteCollapsed
    }

    func hitImageStroke(at point: CGPoint, among candidates: [InkStroke]) -> UUID? {
        for stroke in candidates.reversed() where stroke.isImage && !stroke.isLocked {
            if SelectionGeometry.contains(point, polygon: ImageGeometry.corners(of: stroke)) {
                return stroke.id
            }
        }
        return nil
    }

    /// Picks the highest-priority target when tapping at a normalized point on
    /// an unfolded note: front objects layered above the note, then tappable
    /// text boxes, editable content, or images inside the note, otherwise the note itself.
    func resolveNoteTapTarget(at point: CGPoint, note: InkStroke,
                                      hitRadiusPoints: CGFloat) -> UUID {
        let radius = hitRadiusPoints / max(1, pageFrame.width)
        if let noteIdx = indexedNoteIndex(withID: note.id) {
            let frontCandidates = page.strokes[(noteIdx + 1)...].filter { stroke in
                !stroke.isNote && stroke.noteParent == nil && stroke.tool != .tape
            }
            if lassoIncludeText, let frontText = hitTextStroke(at: point, among: Array(frontCandidates)) {
                return frontText
            }
            if let frontHit = SelectionGeometry.hitEditableShape(point, strokes: frontCandidates,
                                                                 radius: radius) {
                return frontHit
            }
            if let frontImg = hitImageStroke(at: point, among: Array(frontCandidates)) {
                return frontImg
            }
        }
        let insideAll = nearbyStrokes(at: point, radiusInPoints: hitRadiusPoints).filter {
            $0.noteParent == note.id
        }
        // V93: Search ALL Text Boxes parented to this Sticky Note directly (not just spatial
        // grid subset) so tapping a text box inside a Sticky Note ALWAYS hits it cleanly!
        let noteTextBoxes = page.strokes.filter { $0.noteParent == note.id && $0.isText }
        if lassoIncludeText, let insideText = hitTextStroke(at: point, among: noteTextBoxes) {
            return insideText
        }
        let insideCandidates = insideAll.filter { editablePointShape($0) }
        if let insideHit = SelectionGeometry.hitEditableShape(point, strokes: insideCandidates,
                                                              radius: radius) {
            return insideHit
        }
        if lassoIncludeImages, let insideImg = hitImageStroke(at: point, among: insideAll) {
            return insideImg
        }
        return note.id
    }

    func finishLasso(at point: CGPoint) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        let diagnosticMode = lassoMode
        var diagnosticPolygonPointCount = lassoPoints.count
        var diagnosticCandidateCount = 0
        var diagnosticCandidateSamples = 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.recordLassoFinish(mode: diagnosticMode,
                    polygonPoints: diagnosticPolygonPointCount,
                    candidateStrokes: diagnosticCandidateCount,
                    candidateSamples: diagnosticCandidateSamples,
                    selectedStrokes: selectedIDs.count,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        let end = normalized(point)
        let first = lassoPoints.first ?? end
        var maxDistFromFirst = hypot((end.x - first.x) * pageFrame.width,
                                     (end.y - first.y) * pageFrame.height)
        for samplePoint in lassoPoints {
            let d = hypot((samplePoint.x - first.x) * pageFrame.width,
                          (samplePoint.y - first.y) * pageFrame.height)
            if d > maxDistFromFirst { maxDistFromFirst = d }
        }
        let isTapGesture: Bool
        if lassoMode == .rectangle {
            isTapGesture = hypot((end.x - first.x) * pageFrame.width,
                                 (end.y - first.y) * pageFrame.height) < 10
        } else {
            // Only treat a freehand lasso as a tap if the pointer never moved
            // away from `first` — a quick closed loop returning near `first`
            // must NEVER be misclassified as a tap!
            isTapGesture = maxDistFromFirst < 10
        }
        if isTapGesture {
            // V98 (#3): Always clear any live tap/micro-jitter `lassoPoints` immediately so an
            // accidental click in Lasso mode NEVER leaves a tiny ghost mini-selection on screen.
            lassoPoints.removeAll()
            updateSelectionOverlay()
            if !selectedIDs.isEmpty {
                // V89: Second tap on an already-selected Text Box in Textfeld bearbeiten
                // immediately switches to Text bearbeiten with cursor at the tap point!
                if textSelectionMode == .textBoxEdit, selectedIDs.count == 1,
                   let id = selectedIDs.first, selectionContains(end) {
                    beginEditingTextStroke(withID: id, newlyCreated: false, tapScreenPoint: point)
                    return
                }
                // Strict 3-mode rule: when something is already selected,
                // tapping inside keeps the selection and tapping outside clears it.
                // V92 Red Pin: clearing a `.textBoxEdit` selection that originated from
                // the pinned Text tool returns immediately to `.text` (keeping Pin active).
                if !selectionContains(end) {
                    let returnToText = textSelectionMode == .textBoxEdit &&
                        returnToTextToolWhenCleared && isTextToolPinned
                    clearSelection()
                    if returnToText { returnToTextToolPreservingPin() }
                }
                return
            }
            // V92 Unified Layer Order: check topmost paper object (Text Box / Note / Image / Shape)
            // in reverse `page.strokes` array order so frontmost item wins every tap!
            let topNote = note(at: end)
            let topText = lassoIncludeText ? hitTextStroke(at: end, among: page.strokes.filter { $0.noteParent == nil }) : nil
            let topNoteIdx = topNote.flatMap { indexedNoteIndex(withID: $0.id) } ?? -1
            let topTextIdx = topText.flatMap { indexOfStroke(withID: $0) } ?? -1
            if let textHit = topText, topTextIdx > topNoteIdx {
                enterTextBoxEdit(for: textHit)
                return
            }
            if let sourceNote = topNote {
                if sourceNote.noteCollapsed {
                    toggleNote(sourceNote.id)
                    return
                }
                if handleTapeTap(at: end, pencil: true) { return }
                let targetID = resolveNoteTapTarget(at: end, note: sourceNote, hitRadiusPoints: 10)
                if targetID == sourceNote.id && !lassoIncludeNotes { return }
                if indexedStroke(withID: targetID)?.isText == true {
                    enterTextBoxEdit(for: targetID)
                    return
                }
                selectSingleStroke(targetID)
                // V85 (#11 & #22): Tapping an unfolded Sticky Note or Image enters Resize mode directly!
                if targetID == sourceNote.id || indexedStroke(withID: targetID)?.isImage == true {
                    performSelectionAction(.resize, feedback: false)
                }
                return
            }
            if let textHit = topText {
                enterTextBoxEdit(for: textHit)
                return
            }
            if handleTapeTap(at: end, pencil: true) { return }
            let outsideCandidates = nearbyStrokes(at: end, radiusInPoints: 10)
                .filter { isVisibleForOutsideTap($0) }
            // V93: Protruding Text Boxes attached to unfolded Sticky Notes enter `.textBoxEdit`!
            if lassoIncludeText,
               let protrudingText = hitTextStroke(at: end, among: outsideCandidates) {
                enterTextBoxEdit(for: protrudingText)
                return
            }
            if let hit = SelectionGeometry.hitEditableShape(end,
                strokes: outsideCandidates,
                radius: 10 / max(1, pageFrame.width)) {
                selectSingleStroke(hit)
                return
            }
            if lassoIncludeImages, let imgHit = hitImageStroke(at: end, among: outsideCandidates) {
                selectSingleStroke(imgHit)
                performSelectionAction(.resize, feedback: false)
                return
            }
            // V100 (#12): Tapping a table line in Lasso enters Table Resize mode directly.
            if let tableID = hitTableLine(at: point) {
                selectTable(tableID)
                return
            }
            // V105 (#19): Direct tap on a locked Image or Text Box selects ONLY that locked item
            // (green border, NO handles, wide "Entsperren" button)!
            if let lockedID = hitLockedObject(at: end) {
                selectLockedItem(lockedID)
                return
            }
            return
        }
        if lassoMode == .rectangle {
            lassoPoints = [first, CGPoint(x: end.x, y: first.y), end,
                           CGPoint(x: first.x, y: end.y)]
        } else if let last = lassoPoints.last,
                  hypot((end.x - last.x) * pageFrame.width,
                        (end.y - last.y) * pageFrame.height) > 0.5 {
            lassoPoints.append(end)
        }
        let polygon = lassoPoints
        diagnosticPolygonPointCount = polygon.count
        let xs = polygon.map(\.x), ys = polygon.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0
        let minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        let selectionRect = CGRect(x: minX, y: minY,
                                   width: maxX - minX, height: maxY - minY)
        // V98 (#3): Reject tiny/degenerate micro-drags across ALL polygon counts (2, 3, or 4+)
        // so accidental clicks or tiny jitters never create empty/tiny mini-selections.
        let widthPts = selectionRect.width * pageFrame.width
        let heightPts = selectionRect.height * pageFrame.height
        if polygon.count < 3 || widthPts < 8 || heightPts < 8 || (widthPts * heightPts) < 96 {
            let center = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
            lassoPoints = [center]
            finishLasso(at: CGPoint(x: pageFrame.minX + center.x * pageFrame.width,
                                    y: pageFrame.minY + center.y * pageFrame.height))
            return
        }
        // Guard against any stale or unbuilt spatial index before querying.
        let indexWasMissing = !page.strokes.isEmpty &&
            (spatialGrid.isEmpty || page.strokes.contains(where: { strokeIndicesByID[$0.id] == nil }))
        if indexWasMissing {
            rebuildStrokeIndex()
        }
        let source = note(at: first).flatMap { $0.noteCollapsed ? nil : $0.id }
        // Lasso geometry is exact, but only strokes whose padded bounds touch
        // the lasso's local rectangle can possibly be selected.
        let lassoCandidates = strokes(intersecting: selectionRect)
        diagnosticCandidateCount = lassoCandidates.count
        if diagnosticStart > 0 {
            diagnosticCandidateSamples = lassoCandidates.reduce(0) { $0 + $1.samples.count }
        }
        // V84 Sticky Note Lasso rule:
        // 1. Strictly inside an unfolded note -> select ONLY contents inside that note.
        // 2. Crossing the border of an unfolded note -> select ONLY that note (not its contents).
        let strictlyInsideNote: InkStroke? = source.flatMap { indexedStroke(withID: $0) }.flatMap { sheet in
            polygon.allSatisfy({ StickyNoteGeometry.contains($0, note: sheet) }) ? sheet : nil
        }
        var ids: Set<UUID>
        if let sheet = strictlyInsideNote {
            let internalInk = lassoCandidates.filter { $0.noteParent == sheet.id && filtered($0, lasso: true) }
            ids = SelectionGeometry.selectedIDs(in: internalInk,
                                                polygon: polygon, mode: lassoMode, includePen: true)
        } else {
            // Check if the lasso crosses the border of any unfolded note.
            let crossedNotes = noteIndices.reversed().compactMap { index -> InkStroke? in
                guard page.strokes.indices.contains(index) else { return nil }
                let sheet = page.strokes[index]
                guard sheet.isNote, filtered(sheet, lasso: true),
                      SelectionGeometry.intersectsNoteBorder(polygon, note: sheet) else { return nil }
                return sheet
            }
            let crossedNoteIDs = Set(crossedNotes.map(\.id))
            let paperStrokes = lassoCandidates.filter { stroke -> Bool in
                guard !stroke.isNote, filtered(stroke, lasso: true) else { return false }
                // V101 (#3): Exclude strokes owned by an already-crossed Sticky Note
                // (moving the note moves its own children), while still selecting every
                // other ink/shape/image/text/table stroke enclosed by the same Lasso!
                if let parentID = stroke.noteParent {
                    if crossedNoteIDs.contains(parentID) { return false }
                    // When Sticky Notes are excluded from Lasso filters, allow circling
                    // ink sitting on an unfolded note even if the loop crosses the note rim.
                    if !lassoIncludeNotes,
                       indexedStroke(withID: parentID)?.noteCollapsed == false {
                        return true
                    }
                    return false
                }
                return true
            }
            let otherIDs = SelectionGeometry.selectedIDs(in: paperStrokes,
                                                         polygon: polygon, mode: lassoMode, includePen: true)
            ids = crossedNoteIDs.union(otherIDs)
        }
        if ids.isEmpty { clearSelection(); return }
        // V103 (#1): Strict Table Normal-Lasso Rule:
        // Select a table ONLY when exactly ONE table is circled AND NOTHING ELSE is circled
        // (`enclosedTables.count == 1 && ids.count == 1`). Keep the user's drawn lasso polygon.
        // Whenever ANY other element is also circled, exclude all tables from the selection!
        let enclosedTables = ids.filter { indexedStroke(withID: $0)?.isTable == true }
        if !enclosedTables.isEmpty {
            if enclosedTables.count == 1, ids.count == 1, let singleTableID = enclosedTables.first {
                selectedIDs = [singleTableID]
                selectionDirectShape = nil
                clippedHandleIndices = []
                selectionResize = false
                selectionPath = polygon
                lassoPoints.removeAll()
                updateSelectionOverlay()
                return
            }
            ids.subtract(enclosedTables)
            if ids.isEmpty { clearSelection(); return }
        }
        selectedIDs = ids
        selectionDirectShape = nil
        clippedHandleIndices = []
        selectionResize = false
        selectionPath = polygon // the closing edge is drawn by SelectionOverlay
        lassoPoints.removeAll()
        updateSelectionOverlay()
    }

    func selectionContains(_ point: CGPoint) -> Bool {
        guard !selectedIDs.isEmpty else { return false }
        if let tableStroke = selectedTableStroke, let td = tableStroke.tableData {
            let screenPt = CGPoint(x: pageFrame.minX + point.x * pageFrame.width,
                                   y: pageFrame.minY + point.y * pageFrame.height)
            // V101 (#6c): In BOTH Resize Mode and Normal Lasso Mode, any free area inside
            // the table body (or on any line / control) counts as hitting the table!
            if selectionResize && hitTableResizeControl(at: screenPt, for: td) != nil {
                return true
            }
            let inLassoLoop = !selectionResize && selectionPath.count >= 3 &&
                SelectionGeometry.containsRegion(point, polygon: selectionPath)
            return inLassoLoop || td.bounds.contains(point) ||
                TableGeometry.hitTestLine(screenPoint: screenPt, table: td,
                                          pageFrame: pageFrame, tolerancePt: 14)
        }
        let inside = selectionPath.count >= 3 &&
            SelectionGeometry.containsRegion(point, polygon: selectionPath)
        if selectionResize { return inside }
        if selectionDirectShape == nil { return inside }
        return SelectionGeometry.hitEditableShape(point, strokes: selectedStrokes,
            radius: 10 / max(1, pageFrame.width)) != nil
    }

    func clearLassoTransformPreview() {
        lassoTransformSwapFallbackWork?.cancel()
        lassoTransformSwapFallbackWork = nil
        lassoTransformSnapshotActive = false
        lassoTransformAwaitingSwap = false
        lassoTransformSwapTargetToken = 0
        lassoTransformAwaitingReveal = false
        lassoTransformRevealTargetToken = 0
        lassoTransformPendingTargetTransform = .identity
        lassoTransformStartRefRect = .null
        lassoTransformSnapshotPaperRect = .null
        lassoDirectLiveStrokeID = nil
        lassoLiveSelectionTransform = false
        lassoTransformPreviewView.layer.removeAllAnimations()
        lassoTransformPreviewView.transform = .identity
        lassoTransformPreviewView.image = nil
        lassoTransformPreviewView.isHidden = true
        if isMetalEngineActive {
            metalPageScene.clearSelectionTransform()
        }
    }

    /// V113 Zero-Flicker Safety Timer: Never drops the Lasso transform preview while a tile
    /// bake is still in flight (prevents strokes vanishing for 0.5s and popping back!).
    func scheduleLassoTransformSwapSafetyFallback(deadline: TimeInterval) {
        lassoTransformSwapFallbackWork?.cancel()
        let fallback = DispatchWorkItem { [weak self] in
            guard let self, self.lassoTransformAwaitingSwap else { return }
            if self.pencilKitProjection.hasPendingTileRefresh && CACurrentMediaTime() < deadline {
                self.scheduleLassoTransformSwapSafetyFallback(deadline: deadline)
                return
            }
            self.clearLassoTransformPreview()
        }
        lassoTransformSwapFallbackWork = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: fallback)
    }

    func referenceDirtyRect(for strokes: [InkStroke]) -> CGRect {
        let refFrame = CGRect(origin: .zero, size: pencilKitProjection.instanceReferenceSize)
        var unionRect = CGRect.null
        for stroke in strokes {
            let rect = dirtyRect(for: stroke, frame: refFrame)
            if !rect.isNull && !rect.isEmpty {
                unionRect = unionRect.isNull ? rect : unionRect.union(rect)
            }
        }
        return unionRect.isNull ? .null : unionRect.intersection(refFrame)
    }

    func prepareSelectionTransformRaster() {
        clearLassoTransformPreview()
        // V111: Cache gesture-invariant selection metadata ONCE at drag start (eliminates
        // 8x redundant `selectedStrokes` array allocations & sorts on every 120 Hz touch frame!).
        let gestureSelected = selectedStrokes
        transformSelectionHasNote = gestureSelected.contains(where: { $0.isNote })
        transformSelectionAllNotes = !gestureSelected.isEmpty && gestureSelected.allSatisfy(\.isNote)
        transformSelectionAllTexts = !gestureSelected.isEmpty && gestureSelected.allSatisfy(\.isText)
        transformSelectionAllCanAttach = !gestureSelected.isEmpty &&
            gestureSelected.allSatisfy(StickyNoteGeometry.canAttach)
        let attachOwners = Set(gestureSelected.compactMap(\.noteParent))
        transformSelectionAttachSourceOwner = attachOwners.count == 1 ? attachOwners.first : nil
        lassoTransformDeferredApplier = nil
        lassoTransformDeferredTranslation = nil
        lassoTransformModelSynced = true
        lassoTransformHasMovedOrChanged = false

        var indices = Set<Int>()
        for id in selectedIDs {
            indices.formUnion(strokeIndices(of: id))
            indices.formUnion(strokeIndicesByNoteParent[id] ?? [])
        }
        transformPreviewIndices = indices.sorted()
        transformPreviewIDs = Set(transformPreviewIndices.compactMap { index in
            transformBefore.indices.contains(index) ? transformBefore[index].id : nil
        })
        transformPreviewIndicesByLayer = [[], [], [], []]
        for index in transformPreviewIndices where transformBefore.indices.contains(index) {
            transformPreviewIndicesByLayer[inkLayer(for: transformBefore[index])].append(index)
        }
        let frame = CGRect(origin: .zero, size: pageFrame.size)
        var sourceRect = CGRect.null
        for index in transformPreviewIndices where transformBefore.indices.contains(index) {
            let stroke = transformBefore[index]
            let bounds: CGRect
            if stroke.isNote {
                let note = StickyNoteGeometry.rect(stroke)
                bounds = CGRect(x: note.minX * frame.width, y: note.minY * frame.height,
                                width: note.width * frame.width, height: note.height * frame.height)
            } else if stroke.isImage {
                let corners = ImageGeometry.corners(of: stroke)
                let xs = corners.map(\.x), ys = corners.map(\.y)
                let minX = xs.min() ?? 0, maxX = xs.max() ?? 0
                let minY = ys.min() ?? 0, maxY = ys.max() ?? 0
                bounds = CGRect(x: minX * frame.width, y: minY * frame.height,
                                width: (maxX - minX) * frame.width, height: (maxY - minY) * frame.height)
            } else if let first = stroke.samples.first {
                var minX = CGFloat(first.x), maxX = CGFloat(first.x)
                var minY = CGFloat(first.y), maxY = CGFloat(first.y)
                for sample in stroke.samples.dropFirst() {
                    minX = min(minX, CGFloat(sample.x)); maxX = max(maxX, CGFloat(sample.x))
                    minY = min(minY, CGFloat(sample.y)); maxY = max(maxY, CGFloat(sample.y))
                }
                bounds = CGRect(x: minX * frame.width, y: minY * frame.height,
                                width: (maxX - minX) * frame.width,
                                height: (maxY - minY) * frame.height)
            } else { continue }
            let padding = max(64, inkPadding(for: stroke, frame: frame))
            sourceRect = sourceRect.isNull ? bounds.insetBy(dx: -padding, dy: -padding)
                : sourceRect.union(bounds.insetBy(dx: -padding, dy: -padding))
        }
        transformBackdropLayers = [nil, nil, nil, nil]
        transformBackdropRect = sourceRect.intersection(frame)
        transformBackdropReady = false
        transformDirtyRect = transformBackdropRect.isNull ? .null :
            transformBackdropRect.offsetBy(dx: pageFrame.minX, dy: pageFrame.minY)
        guard !transformBackdropRect.isNull, !transformBackdropRect.isEmpty else { return }
        if pencilKitProjection.superview != nil {
            // PencilKit already displays the live page beneath the selection
            // controls; no custom CGLayer backdrop is needed for transforms.
            transformBackdropReady = true
            let previewStrokes = transformPreviewIndices.compactMap { index -> InkStroke? in
                transformBefore.indices.contains(index) ? transformBefore[index] : nil
            }
            let startRefRect = referenceDirtyRect(for: previewStrokes)
            lassoTransformStartRefRect = startRefRect
            let isDirectHandle = !selectionResize && transformHandle != nil &&
                selectionDirectShape != nil
            let allOrdinaryInk = !previewStrokes.isEmpty && previewStrokes.allSatisfy {
                !$0.isNote && $0.noteParent == nil && !$0.isImage && !$0.isText
            }
            // V89: Never use stretched GPU bitmap snapshots during handle resize/stretch
            // when a Sticky Note or Text Box is selected — Sticky Note children, corner
            // rounding, and corner fold must stay crisp and undistorted, and Text Boxes
            // re-flow / clamp font size live. Translation/rotation drags keep 120fps GPU.
            let isHandleScaleDrag = transformHandle != nil && transformHandle != -1
            let hasNonScalableObject = previewStrokes.contains { $0.isNote || $0.isText }
            let canUseGPUSnapshot = !isDirectHandle && !previewStrokes.isEmpty &&
                dragSourceNoteID == nil && dropTargetNoteID == nil &&
                !(isHandleScaleDrag && hasNonScalableObject)
            if isMetalEngineActive {
                // V114: 0 ms Hardware Metal GPU Lasso Transform — ZERO CPU snapshot bitmap,
                // ZERO tile re-bake, ZERO `lassoTransformAwaitingReveal` freeze, razor-sharp
                // vector geometry at 120 FPS even at 800%+ zoom!
                if isDirectHandle, allOrdinaryInk, let directID = selectionDirectShape,
                   previewStrokes.contains(where: { $0.id == directID }) {
                    lassoDirectLiveStrokeID = directID
                    syncMetalInteractiveStateAndRender()
                } else if canUseGPUSnapshot {
                    var orderedPreviewStrokes: [InkStroke] = []
                    orderedPreviewStrokes.reserveCapacity(transformPreviewIndices.count)
                    for layer in 0...3 {
                        for index in orderedLayerIndices(transformPreviewIndicesByLayer[layer], layer: layer)
                            where transformBefore.indices.contains(index) {
                            orderedPreviewStrokes.append(transformBefore[index])
                        }
                    }
                    metalPageScene.beginSelectionTransform(
                        selectedStrokes: orderedPreviewStrokes,
                        hiddenIDs: transformPreviewIDs,
                        clipNoteID: nil,
                        aspect: page.template.aspectRatio
                    )
                    lassoTransformSnapshotActive = true
                    lassoTransformAwaitingReveal = false
                    lassoTransformAwaitingSwap = false
                    lassoTransformPreviewView.isHidden = true
                    renderMetalCanvases(syncWithTransaction: false)
                } else if !previewStrokes.isEmpty {
                    lassoLiveSelectionTransform = true
                    syncMetalInteractiveStateAndRender()
                }
                return
            }
            if isDirectHandle, allOrdinaryInk, let directID = selectionDirectShape,
               previewStrokes.contains(where: { $0.id == directID }) {
                lassoDirectLiveStrokeID = directID
                let dirtyList = startRefRect.isNull ? nil : [startRefRect]
                syncProjectionHiddenStrokeIDs(dirtyRects: dirtyList, allowsHighResolutionRefresh: true)
                syncActiveLiveOverlayLayers()
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
            } else if canUseGPUSnapshot,
                      pageSize.width > 0, pageSize.height > 0,
                      !startRefRect.isNull, !startRefRect.isEmpty {
                let refSize = pencilKitProjection.instanceReferenceSize
                let paperRect = CGRect(
                    x: startRefRect.minX * pageSize.width / refSize.width,
                    y: startRefRect.minY * pageSize.height / refSize.height,
                    width: startRefRect.width * pageSize.width / refSize.width,
                    height: startRefRect.height * pageSize.height / refSize.height
                ).intersection(CGRect(origin: .zero, size: pageSize))
                if !paperRect.isNull && paperRect.width >= 1 && paperRect.height >= 1 {
                    let screenScale = window?.screen.scale ?? UIScreen.main.scale
                    // V121: render at the REAL zoom, also below 100 % — the old `max(1, zoom)`
                    // always rendered as if zoomed in, so the sheet was over-detailed and the
                    // transform preview disagreed with what was on screen.
                    let targetScale = screenScale * max(0.05, zoom) * 1.15
                    let maxDimScale = 2400 / max(paperRect.width, paperRect.height)
                    let maxPixelScale = sqrt(6_000_000 / max(1, paperRect.width * paperRect.height))
                    let renderScale = max(1, min(targetScale, min(maxDimScale, maxPixelScale)))
                    let clippedRefRect = CGRect(
                        x: paperRect.minX * refSize.width / pageSize.width,
                        y: paperRect.minY * refSize.height / pageSize.height,
                        width: paperRect.width * refSize.width / pageSize.width,
                        height: paperRect.height * refSize.height / pageSize.height)
                    var orderedPreviewStrokes: [InkStroke] = []
                    orderedPreviewStrokes.reserveCapacity(transformPreviewIndices.count)
                    for layer in 0...3 {
                        for index in orderedLayerIndices(transformPreviewIndicesByLayer[layer], layer: layer)
                            where transformBefore.indices.contains(index) {
                            orderedPreviewStrokes.append(transformBefore[index])
                        }
                    }
                    // V111: GPU-batched snapshot via cached `PKStroke`s (1-2 Metal calls instead of
                    // hundreds of per-stroke CPU Fountain/Brush/Crayon renders on Lasso drag start!).
                    let image: UIImage
                    if let gpuImage = pencilKitProjection.renderStrokesSnapshot(
                        orderedPreviewStrokes,
                        inRefRect: clippedRefRect,
                        paperRect: paperRect,
                        paperSize: pageSize,
                        renderScale: renderScale,
                        fallbackDraw: { stroke, ctx, paperFrame in
                            self.renderInk(stroke, in: ctx, frame: paperFrame,
                                           preview: false, stage: .selection)
                        }
                    ) {
                        image = gpuImage
                    } else {
                        let format = UIGraphicsImageRendererFormat()
                        format.scale = renderScale
                        format.opaque = false
                        let paperFrame = CGRect(origin: .zero, size: pageSize)
                        image = UIGraphicsImageRenderer(size: paperRect.size, format: format).image { rendererContext in
                            let ctx = rendererContext.cgContext
                            ctx.translateBy(x: -paperRect.minX, y: -paperRect.minY)
                            for stroke in orderedPreviewStrokes {
                                self.renderInk(stroke, in: ctx, frame: paperFrame,
                                               preview: false, stage: .selection)
                            }
                        }
                    }
                    lassoTransformClipContainer.frame = CGRect(origin: .zero, size: pageSize)
                    lassoTransformPreviewView.layer.removeAllAnimations()
                    lassoTransformPreviewView.transform = .identity
                    lassoTransformPreviewView.frame = paperRect
                    lassoTransformPreviewView.image = image
                    lassoTransformSnapshotPaperRect = paperRect
                    lassoTransformSnapshotActive = true
                    lassoTransformPendingTargetTransform = .identity
                    let dirtyList = [startRefRect]
                    syncProjectionHiddenStrokeIDs(dirtyRects: dirtyList, allowsHighResolutionRefresh: true)
                    // V101 (#11): If high-res tiles are baking to remove the hidden strokes from
                    // the background, keep the GPU preview hidden until the exact atomic swap
                    // frame so highlighter/ink NEVER double-draws for even one 120 Hz frame!
                    if pencilKitProjection.hasPendingTileRefresh {
                        lassoTransformPreviewView.isHidden = true
                        lassoTransformAwaitingReveal = true
                        lassoTransformRevealTargetToken = pencilKitProjection.tileRevisionToken
                    } else {
                        lassoTransformPreviewView.isHidden = false
                        lassoTransformAwaitingReveal = false
                    }
                }
            } else if !previewStrokes.isEmpty {
                // V92: Live Retina vector transform for Sticky Note & Text Box handle resizing
                // and note-child drags in Unified Layer 1 (zero mid-drag tile re-bakes!).
                lassoLiveSelectionTransform = true
                let dirtyList = startRefRect.isNull ? nil : [startRefRect]
                syncProjectionHiddenStrokeIDs(dirtyRects: dirtyList, allowsHighResolutionRefresh: true)
                syncActiveLiveOverlayLayers()
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
            }
            return
        }

        let normalizedBackdrop = CGRect(
            x: transformBackdropRect.minX / frame.width,
            y: transformBackdropRect.minY / frame.height,
            width: transformBackdropRect.width / frame.width,
            height: transformBackdropRect.height / frame.height)
        let backdropStrokes = strokes(intersecting: normalizedBackdrop)
        var candidateIDs = Set(backdropStrokes.map(\.id))
        for stroke in backdropStrokes {
            if let parent = stroke.noteParent { candidateIDs.insert(parent) }
        }
        var candidateIndices: [Int] = []
        for id in candidateIDs { candidateIndices.append(contentsOf: strokeIndicesByID[id] ?? []) }
        candidateIndices = Array(Set(candidateIndices)).sorted()
        var indicesByLayer: [[Int]] = [[], [], [], []]
        for index in candidateIndices where page.strokes.indices.contains(index) {
            let stroke = transformBefore[index]
            guard !transformPreviewIDs.contains(stroke.id),
                  !(stroke.noteParent.map { selectedIDs.contains($0) } ?? false) else { continue }
            indicesByLayer[min(3, max(0, inkLayer(for: stroke)))].append(index)
        }

        let scale = cacheScale(for: transformBackdropRect.size)
        let localFrame = frame
        for layerIndex in 0...3 where !indicesByLayer[layerIndex].isEmpty {
            guard let layer = makeInkLayer(size: transformBackdropRect.size, scale: scale),
                  let bitmap = layer.context else { return }
            prepareInkContext(bitmap)
            bitmap.saveGState()
            bitmap.translateBy(x: -transformBackdropRect.minX,
                               y: -transformBackdropRect.minY)
            bitmap.clip(to: transformBackdropRect)
            for index in orderedLayerIndices(indicesByLayer[layerIndex], layer: layerIndex) {
                guard transformBefore.indices.contains(index) else { continue }
                renderInk(transformBefore[index], in: bitmap, frame: localFrame,
                          preview: false, stage: .selectionBackdrop)
            }
            bitmap.restoreGState()
            transformBackdropLayers[layerIndex] = layer
        }
        transformBackdropReady = true
    }

    /// Resolve an immutable gesture-start stroke by its indexed slot. The page
    /// keeps the same array order/count throughout a transform, so this avoids
    /// rescanning the whole document from the touch-update path.
    func transformSourceStroke(withID id: UUID) -> InkStroke? {
        guard let index = strokeIndex[id], transformBefore.indices.contains(index),
              transformBefore[index].id == id else { return nil }
        return transformBefore[index]
    }

    func startSelectionTransform(_ touch: UITouch, at screenPoint: CGPoint) -> Bool {
        // V105 (#19 & #12): Never drag/resize/rotate locked items or begin transforms during 2-finger zoom!
        guard activePencil == nil || activePencil === touch,
              transformTouch == nil, fingers.isEmpty,
              !fingerScrollView.isZooming,
              !isLockedSelectionActive,
              textSelectionMode != .textEdit, editingTextStrokeID == nil,
              !selectedIDs.isEmpty,
              let bounds = SelectionGeometry.bounds(of: selectedStrokes) else { return false }
        var directHandles: [CGPoint] = []
        if let id = selectionDirectShape, let stroke = indexedStroke(withID: id) {
            let anchors: [CGPoint]
            if let shape = stroke.shape {
                anchors = shape.editHandles()
            } else if stroke.wasPrecisionClipped {
                anchors = clippedHandleIndices.compactMap { index -> CGPoint? in
                    guard stroke.samples.indices.contains(index) else { return nil }
                    return stroke.samples[index].point
                }
            } else {
                anchors = []
            }
            directHandles = anchors.map { anchor in selectionOverlay.screen(anchor) }
        }
        let handles = selectionResize ? selectionOverlay.resizeHandles() : directHandles
        let visibleHandles = selectionResize ? selectionOverlay.visibleResizeHandleIndices() :
            Array(handles.indices)
        let reach: CGFloat = isStylusTouch(touch) ? 17 : 22
        transformHandle = visibleHandles.min { lhs, rhs in
            hypot(handles[lhs].x - screenPoint.x, handles[lhs].y - screenPoint.y) <
                hypot(handles[rhs].x - screenPoint.x, handles[rhs].y - screenPoint.y)
        }
        if let handle = transformHandle,
           hypot(handles[handle].x - screenPoint.x, handles[handle].y - screenPoint.y) > reach {
            transformHandle = nil
        }
        dynamicPointInsertedInGesture = false
        dynamicPreInsertBefore = nil
        // V97 (#15): Dynamic Curve ("+" handle or direct contour drag inserts a new point)
        // and Dynamic Elbow (direct segment drag splits into a new 90° bend).
        if transformHandle == nil, !selectionResize,
           let directID = selectionDirectShape,
           let directIdx = indexOfStroke(withID: directID),
           let directShape = page.strokes[directIdx].shape {
            if directShape.kind == .dynamicCurve {
                let plusList = DynamicCurveGeometry.curvePlusHandles(
                    controlPoints: directShape.vertices, paperRect: pageFrame)
                let plusReach: CGFloat = isStylusTouch(touch) ? 17 : 22
                var hitPlus: (insertIndex: Int, point: CGPoint)?
                var bestPlusDist = plusReach
                for item in plusList {
                    let sPt = selectionOverlay.screen(item.point)
                    let d = hypot(sPt.x - screenPoint.x, sPt.y - screenPoint.y)
                    if d < bestPlusDist {
                        bestPlusDist = d
                        hitPlus = item
                    }
                }
                if let hitPlus {
                    dynamicPreInsertBefore = page.strokes
                    var updated = directShape
                    let insertAt = min(updated.vertices.count, max(1, hitPlus.insertIndex))
                    updated.vertices.insert(hitPlus.point, at: insertAt)
                    updated.start = updated.vertices.first ?? hitPlus.point
                    updated.end = updated.vertices.last ?? hitPlus.point
                    page.strokes[directIdx].setShape(updated)
                    transformHandle = insertAt
                    dynamicPointInsertedInGesture = true
                } else {
                    let ptNorm = normalized(screenPoint)
                    let maxNormDist = (isStylusTouch(touch) ? 13 : 16) / max(1, pageFrame.width)
                    let insertion = DynamicCurveGeometry.nearestCurveInsertionIndex(
                        controlPoints: directShape.vertices, to: ptNorm)
                    if insertion.distance <= maxNormDist {
                        dynamicPreInsertBefore = page.strokes
                        var updated = directShape
                        let insertAt = min(updated.vertices.count, max(1, insertion.insertIndex))
                        updated.vertices.insert(ptNorm, at: insertAt)
                        updated.start = updated.vertices.first ?? ptNorm
                        updated.end = updated.vertices.last ?? ptNorm
                        page.strokes[directIdx].setShape(updated)
                        transformHandle = insertAt
                        dynamicPointInsertedInGesture = true
                    }
                }
            } else if directShape.kind == .dynamicElbow {
                let ptNorm = normalized(screenPoint)
                let maxNormDist = (isStylusTouch(touch) ? 13 : 16) / max(1, pageFrame.width)
                if let split = DynamicCurveGeometry.insertElbowGrip(
                    corners: directShape.vertices,
                    at: ptNorm,
                    maxDistance: maxNormDist) {
                    dynamicPreInsertBefore = page.strokes
                    var updated = directShape
                    updated.vertices = split.corners
                    updated.start = updated.vertices.first ?? updated.start
                    updated.end = updated.vertices.last ?? updated.end
                    page.strokes[directIdx].setShape(updated)
                    transformHandle = split.gripIndex
                    dynamicPointInsertedInGesture = true
                }
            }
        }
        let rotate = selectedStrokes.contains(where: { $0.isNote }) ? nil :
            selectionOverlay.rotationHandle()
        guard canvasRect.contains(screenPoint) || transformHandle != nil ||
              (rotate.map { hypot($0.x - screenPoint.x, $0.y - screenPoint.y) < 25 } ?? false)
        else { return false }
        transformRotation = rotate.map {
            hypot($0.x - screenPoint.x, $0.y - screenPoint.y) < 25
        } ?? false
        let point = normalized(screenPoint)
        let insidePath = selectionPath.count >= 3 &&
            SelectionGeometry.contains(point, polygon: selectionPath)
        let onSelectedInk = SelectionGeometry.hit(point, strokes: selectedStrokes,
            radius: 9 / max(1, pageFrame.width), includePen: true) != nil
        // V85 (#4): Allow grabbing selection handles, rotation knob, or off-paper
        // ink anywhere inside canvasRect (not restricted strictly to paper bounds).
        guard canvasRect.contains(screenPoint) || transformHandle != nil || transformRotation else { return false }
        // V85 (#7): In Edit Points mode, dragging inside a closed shape's
        // interior is ONLY allowed when fill opacity >= 10%; unfilled shapes
        // must be grabbed on their actual painted stroke or a point handle.
        let filledClosed = selectedStrokes.contains {
            $0.appearance.fillOpacity >= 0.1 && SelectionGeometry.isClosedShape($0)
        }
        let canDragInside = selectionResize || selectionDirectShape == nil || filledClosed
        let directInkDrag = selectionDirectShape != nil &&
            SelectionGeometry.hitEditableShape(point, strokes: selectedStrokes,
                radius: 10 / max(1, pageFrame.width)) != nil
        guard transformHandle != nil || transformRotation ||
              (canDragInside && insidePath) || (onSelectedInk && insidePath) || directInkDrag else {
            return false
        }
        // Freeze the page raster for the duration of this live edit; a pending
        // viewport bake must not consume partially transformed model strokes.
        transformTouch = touch
        transformStart = normalized(screenPoint)
        transformStartScreenPoint = screenPoint
        transformLastScreenPoint = screenPoint
        transformHadSignificantMotion = false
        transformBefore = page.strokes
        let primaryIndex = selectedIDs.compactMap { strokeIndex[$0] }
            .filter { transformBefore.indices.contains($0) }
            .min()
        transformPrimarySource = primaryIndex.map { transformBefore[$0] }
        prepareSelectionTransformRaster()
        transformBounds = bounds
        transformPathSnapshot = selectionPath
        lastRotationSnap = nil
        closingFragment = false
        mergingFragment = nil
        lastSnapAnchor = nil
        lastFeedbackSnapAnchor = nil
        barrelRotationActive = false
        lastPencilRoll = nil
        accumulatedRoll = 0
        if touch.type == .pencil, #available(iOS 17.5, *) {
            lastPencilRoll = touch.rollAngle
        }
        UIView.transition(with: selectionOverlay, duration: 0.12,
                          options: [.transitionCrossDissolve, .allowAnimatedContent]) {
            self.selectionOverlay.manipulating = true
            self.selectionOverlay.activeHandle = self.transformRotation ? -1 : self.transformHandle
        }
        setSelectionBarVisible(false)
        return true
    }

    // Shared endpoint hysteresis for shape grips and held-stroke previews.
    func latchedSnap(to point: CGPoint, radius: CGFloat) -> CGPoint? {
        guard let anchor = lastSnapAnchor else { return nil }
        let dx: CGFloat = (point.x - anchor.x) * pageFrame.width
        let dy: CGFloat = (point.y - anchor.y) * pageFrame.height
        return hypot(dx, dy) < radius ? anchor : nil
    }

    // Move the shape-edit branch out of the old ~100-line map closure so its
    // geometry and Pencil feedback are type-checked separately.
    func movedShapeHandle(_ original: InkStroke, shape originalShape: InkShape,
                                  handle: Int, toward point: CGPoint,
                                  touch: UITouch) -> InkStroke {
        var shape = originalShape
        let alignEnabled = (original.tool == .drawShape && penSettings.options(.shape).alignShapes) ||
            (original.tool == .fineliner && penSettings.options(.main).alignShapes)
        let handleCanSnap: Bool
        switch shape.kind {
        case .line: handleCanSnap = handle == 0 || handle == 1
        case .curve: handleCanSnap = handle == 0 || handle == 2
        case .polyline:
            handleCanSnap = !shape.isClosed && (handle == 0 || handle == shape.vertices.count - 1)
        case .dynamicCurve, .dynamicElbow, .rectangle, .circle, .ellipse:
            handleCanSnap = false
        }
        let canSnap = shape.kind.supportsShapeSnapping && alignEnabled && handleCanSnap
        let targetFamily: PenFamily = original.tool == .drawShape ? .shape : .main
        let connectedLineStart: CGPoint? = shape.kind == .line
            ? (handle == 0 ? shape.end : shape.start) : nil
        let twoSegmentOtherEnd: CGPoint? = (shape.kind == .polyline && !shape.isClosed && shape.vertices.count == 3)
            ? (handle == 0 ? shape.vertices[2] : shape.vertices[0]) : nil
        var locked: CGPoint? = canSnap ? latchedSnap(to: point, radius: 22) : nil
        if let candidate = locked {
            if let other = connectedLineStart,
               isAnchorBlockedByConnectedLine(candidate, connectedStart: other,
                                              excludingCurrent: false, excludingIDs: selectedIDs) {
                locked = nil
            } else if let other = twoSegmentOtherEnd,
                      hypot(candidate.x - other.x, (candidate.y - other.y) * InkGeometry.pageAspect) <
                        15 / max(1, pageFrame.width) {
                locked = nil
            }
        }
        let snapped = canSnap ? (locked ?? nearestShapeAnchor(to: point,
            excludingCurrent: false, excludingIDs: selectedIDs, family: targetFamily,
            connectedLineStart: connectedLineStart, excludingAnchor: twoSegmentOtherEnd)) : nil
        reportSnap(snapped, tip: point)
        var target = snapped ?? point
        let aspect = InkGeometry.pageAspect
        switch shape.kind {
        case .line:
            let fixed = handle == 0 ? shape.end : shape.start
            // Existing endpoint anchors win; otherwise ALWAYS snap in 45° steps
            // across Main Pen, Draw Shape, and Highlighter lines.
            if snapped == nil {
                target = snappedLineEnd(from: fixed, toward: target, touch: touch)
            } else { angleSnapDirection = nil }
            if handle == 0 { shape.start = target } else { shape.end = target }
        case .curve:
            if handle == 0 { shape.start = target }
            else if handle == 1 { shape.middle = target }
            else { shape.end = target }
        case .circle, .ellipse:
            guard let corners = shape.frameCorners(), corners.count == 4 else { break }
            let rot = shape.kind == .ellipse ? shape.rotation : 0
            let ux = cos(rot), uy = sin(rot)
            let vx = -uy, vy = ux
            let (oldRx, oldRy) = shape.radialSemiAxes()
            if handle < 4 {
                // V84: Corner handles scale BOTH circles and ovals strictly
                // proportionally about the opposite corner and mirror cleanly.
                let opposite = corners[(handle + 2) % 4]
                let dx = target.x - opposite.x
                let dy = (target.y - opposite.y) * aspect
                let projU = dx * ux + dy * uy
                let projV = dx * vx + dy * vy
                let signU: CGFloat = projU >= 0 ? 1 : -1
                let signV: CGFloat = projV >= 0 ? 1 : -1
                let oldW = max(0.002, oldRx * 2)
                let oldH = max(0.002, oldRy * 2)
                let minScale = 0.004 / min(oldW, oldH)
                let scale = max(minScale,
                                (abs(projU) * oldW + abs(projV) * oldH) / (oldW * oldW + oldH * oldH))
                let newRx = max(0.002, oldRx * scale)
                let newRy = max(0.002, oldRy * scale)
                let cx = opposite.x + ux * (signU * newRx) + vx * (signV * newRy)
                let cy = opposite.y + (uy * (signU * newRx) + vy * (signV * newRy)) / aspect
                shape.start = CGPoint(x: cx, y: cy)
                if shape.kind == .circle {
                    shape.end = CGPoint(x: cx + newRx, y: cy)
                } else {
                    shape.end = CGPoint(x: cx + newRx, y: cy + newRy / aspect)
                }
            } else {
                // Edge midpoints: 4=top(-v), 5=right(+u), 6=bottom(+v), 7=left(-u).
                // V84: Allow unrestricted mirroring/flipping past the opposite side.
                let isHorizontal = (handle == 5 || handle == 7)
                let dirSign: CGFloat = (handle == 5 || handle == 6) ? 1 : -1
                if isHorizontal {
                    let anchorX = shape.start.x - ux * (dirSign * oldRx)
                    let anchorY = shape.start.y - uy * (dirSign * oldRx) / aspect
                    let proj = (target.x - anchorX) * ux + (target.y - anchorY) * aspect * uy
                    let magnitude = max(0.004, abs(proj))
                    let effSign: CGFloat = proj >= 0 ? 1 : -1
                    let newRx = magnitude * 0.5
                    let cx = anchorX + ux * (effSign * newRx)
                    let cy = anchorY + uy * (effSign * newRx) / aspect
                    shape.start = CGPoint(x: cx, y: cy)
                    if shape.kind == .circle {
                        if abs(newRx - oldRy) > 0.002 {
                            shape.kind = .ellipse
                            shape.end = CGPoint(x: cx + newRx, y: cy + oldRy / aspect)
                        } else {
                            shape.end = CGPoint(x: cx + newRx, y: cy)
                        }
                    } else {
                        shape.end = CGPoint(x: cx + newRx, y: cy + oldRy / aspect)
                    }
                } else {
                    let anchorX = shape.start.x - vx * (dirSign * oldRy)
                    let anchorY = shape.start.y - vy * (dirSign * oldRy) / aspect
                    let proj = (target.x - anchorX) * vx + (target.y - anchorY) * aspect * vy
                    let magnitude = max(0.004, abs(proj))
                    let effSign: CGFloat = proj >= 0 ? 1 : -1
                    let newRy = magnitude * 0.5
                    let cx = anchorX + vx * (effSign * newRy)
                    let cy = anchorY + vy * (effSign * newRy) / aspect
                    shape.start = CGPoint(x: cx, y: cy)
                    if shape.kind == .circle {
                        if abs(newRy - oldRx) > 0.002 {
                            shape.kind = .ellipse
                            shape.end = CGPoint(x: cx + oldRx, y: cy + newRy / aspect)
                        } else {
                            shape.end = CGPoint(x: cx + newRy, y: cy)
                        }
                    } else {
                        shape.end = CGPoint(x: cx + oldRx, y: cy + newRy / aspect)
                    }
                }
            }
        case .rectangle:
            let baseCorners = shape.normalizedCorners()
            guard baseCorners.count == 4 else { break }
            shape.corners = baseCorners
            let originalU = CGPoint(x: baseCorners[1].x - baseCorners[0].x,
                                    y: (baseCorners[1].y - baseCorners[0].y) * aspect)
            let lenU = max(0.00001, hypot(originalU.x, originalU.y))
            let ux = originalU.x / lenU, uy = originalU.y / lenU
            let originalV = CGPoint(x: baseCorners[3].x - baseCorners[0].x,
                                    y: (baseCorners[3].y - baseCorners[0].y) * aspect)
            let lenV = max(0.00001, hypot(originalV.x, originalV.y))
            let vx = originalV.x / lenV, vy = originalV.y / lenV
            if handle < 4 {
                let opposite = baseCorners[(handle + 2) % 4]
                let diagonal = CGPoint(x: target.x - opposite.x,
                                       y: (target.y - opposite.y) * aspect)
                let u = diagonal.x * ux + diagonal.y * uy
                let v = diagonal.x * -uy + diagonal.y * ux
                let alongU = CGPoint(x: ux * u, y: uy * u / aspect)
                let alongV = CGPoint(x: -uy * v, y: ux * v / aspect)
                shape.corners[handle] = target
                shape.corners[(handle + 2) % 4] = opposite
                let next = handle.isMultiple(of: 2) ? alongV : alongU
                let previous = handle.isMultiple(of: 2) ? alongU : alongV
                shape.corners[(handle + 1) % 4] = CGPoint(x: opposite.x + next.x,
                                                            y: opposite.y + next.y)
                shape.corners[(handle + 3) % 4] = CGPoint(x: opposite.x + previous.x,
                                                            y: opposite.y + previous.y)
                shape.start = opposite; shape.end = target
            } else {
                // Mid-edge stretch: 4=top(0-1), 5=right(1-2), 6=bottom(2-3), 7=left(3-0).
                let minSpan: CGFloat = 0.004
                switch handle {
                case 4: // top edge moves along -v relative to bottom edge (3, 2)
                    let dx = target.x - baseCorners[3].x, dy = (target.y - baseCorners[3].y) * aspect
                    let span = min(-minSpan, dx * vx + dy * vy)
                    let shift = CGPoint(x: vx * span, y: vy * span / aspect)
                    shape.corners[0] = CGPoint(x: baseCorners[3].x + shift.x, y: baseCorners[3].y + shift.y)
                    shape.corners[1] = CGPoint(x: baseCorners[2].x + shift.x, y: baseCorners[2].y + shift.y)
                case 6: // bottom edge moves along +v relative to top edge (0, 1)
                    let dx = target.x - baseCorners[0].x, dy = (target.y - baseCorners[0].y) * aspect
                    let span = max(minSpan, dx * vx + dy * vy)
                    let shift = CGPoint(x: vx * span, y: vy * span / aspect)
                    shape.corners[3] = CGPoint(x: baseCorners[0].x + shift.x, y: baseCorners[0].y + shift.y)
                    shape.corners[2] = CGPoint(x: baseCorners[1].x + shift.x, y: baseCorners[1].y + shift.y)
                case 5: // right edge moves along +u relative to left edge (0, 3)
                    let dx = target.x - baseCorners[0].x, dy = (target.y - baseCorners[0].y) * aspect
                    let span = max(minSpan, dx * ux + dy * uy)
                    let shift = CGPoint(x: ux * span, y: uy * span / aspect)
                    shape.corners[1] = CGPoint(x: baseCorners[0].x + shift.x, y: baseCorners[0].y + shift.y)
                    shape.corners[2] = CGPoint(x: baseCorners[3].x + shift.x, y: baseCorners[3].y + shift.y)
                default: // 7: left edge moves along -u relative to right edge (1, 2)
                    let dx = target.x - baseCorners[1].x, dy = (target.y - baseCorners[1].y) * aspect
                    let span = min(-minSpan, dx * ux + dy * uy)
                    let shift = CGPoint(x: ux * span, y: uy * span / aspect)
                    shape.corners[0] = CGPoint(x: baseCorners[1].x + shift.x, y: baseCorners[1].y + shift.y)
                    shape.corners[3] = CGPoint(x: baseCorners[2].x + shift.x, y: baseCorners[2].y + shift.y)
                }
                shape.start = shape.corners[0]
                shape.end = shape.corners[2]
            }
        case .polyline:
            if shape.vertices.indices.contains(handle) {
                let last = shape.vertices.count - 1
                let wasClosed = shape.isClosed
                let hasTwoNeighbors = wasClosed || (handle > 0 && handle < last)
                var snappedToClosure = false
                if !wasClosed && (handle == 0 || handle == last) && shape.vertices.count >= 3 {
                    let other = shape.vertices[handle == 0 ? last : 0]
                    let distance = hypot((target.x - other.x) * pageFrame.width,
                                         (target.y - other.y) * pageFrame.height)
                    if distance < 19 {
                        target = other
                        snappedToClosure = true
                        reportSnap(other)
                    }
                }
                // V84: Any vertex connected to two neighbors must NOT angle-snap.
                if !hasTwoNeighbors && snapped == nil && !snappedToClosure && shape.vertices.count >= 2 {
                    let referenceIndex = handle > 0 ? (handle - 1) : 1
                    if shape.vertices.indices.contains(referenceIndex) {
                        target = snappedLineEnd(from: shape.vertices[referenceIndex],
                                                toward: target, touch: touch)
                    }
                } else {
                    angleSnapDirection = nil
                }
                shape.vertices[handle] = target
                if wasClosed && handle == 0 && last > 0 {
                    shape.vertices[last] = target
                }
                shape.start = shape.vertices.first ?? target
                shape.end = shape.vertices.last ?? target
            }
        case .dynamicCurve:
            // V97 (#15): Dynamic Curve vertex drag with silent snapping (NO merge, NO Pencil haptics).
            if shape.vertices.indices.contains(handle) {
                let isEndpoint = (handle == 0 || handle == shape.vertices.count - 1)
                let snapPt: CGPoint? = isEndpoint
                    ? DynamicCurveGeometry.snapEndpoint(
                        for: point, excluding: original.id, in: page.strokes,
                        paperWidth: pageFrame.width, screenTolerance: 14)
                    : nil
                let dest = snapPt ?? point
                shape.vertices[handle] = dest
                shape.start = shape.vertices.first ?? dest
                shape.end = shape.vertices.last ?? dest
            }
        case .dynamicElbow:
            // V97 (#15): Dynamic Elbow handles: [Start, intermediate pill grips..., End].
            // Endpoints snap silently to existing elements/points (NO merge, NO Pencil haptics).
            let grips = DynamicCurveGeometry.elbowEditHandles(corners: shape.vertices)
            if grips.indices.contains(handle) {
                if let segIdx = grips[handle].segmentIndex {
                    let updatedVerts = DynamicCurveGeometry.moveElbowSegmentGrip(
                        corners: shape.vertices, segmentIndex: segIdx, to: point)
                    shape.vertices = updatedVerts
                    shape.start = updatedVerts.first ?? shape.start
                    shape.end = updatedVerts.last ?? shape.end
                } else {
                    let isEnd = (handle == grips.count - 1 && handle > 0)
                    let snapPt = DynamicCurveGeometry.snapEndpoint(
                        for: point, excluding: original.id, in: page.strokes,
                        paperWidth: pageFrame.width, screenTolerance: 14)
                    let dest = snapPt ?? point
                    let updatedVerts = DynamicCurveGeometry.moveElbowEndpoint(
                        corners: shape.vertices, isEnd: isEnd, to: dest)
                    shape.vertices = updatedVerts
                    shape.start = updatedVerts.first ?? dest
                    shape.end = updatedVerts.last ?? dest
                }
            }
        }
        // Note-owned anchors intentionally may leave the sheet; the parent
        // relation stays intact and renderInk clips the geometry to the note.
        var edited = original
        edited.setShape(shape)
        return edited
    }

    func updateSelectionTransform(_ touch: UITouch) {
        guard touch === transformTouch else { return }
        let screenLoc = touch.location(in: self)
        transformLastScreenPoint = screenLoc
        if hypot(screenLoc.x - transformStartScreenPoint.x,
                 screenLoc.y - transformStartScreenPoint.y) >= 7 {
            transformHadSignificantMotion = true
        }
        let point = normalized(screenLoc)
        let delta = CGPoint(x: point.x - transformStart.x, y: point.y - transformStart.y)
        let frame = transformPathSnapshot
        let center = frame.count == 4 ? CGPoint(
            x: (frame[0].x + frame[2].x) / 2,
            y: (frame[0].y + frame[2].y) / 2) :
            CGPoint(x: transformBounds.midX, y: transformBounds.midY)
        var angle: CGFloat = 0
        var rotate = transformRotation
        if touch.type == .pencil, AppSettingsStore.shared.lassoPencilProRotationEnabled,
           !transformSelectionHasNote, transformHandle == nil,
           !transformRotation, let previous = lastPencilRoll, #available(iOS 17.5, *) {
            let now = touch.rollAngle
            accumulatedRoll += atan2(sin(now - previous), cos(now - previous))
            lastPencilRoll = now
            if !barrelRotationActive && abs(accumulatedRoll) >= .pi / 2 {
                barrelRotationActive = true // A deliberate 90° roll arms rotation.
                barrelRotationOriginRoll = accumulatedRoll
                barrelRotationHasMovedOffStart = false
                emitCanvasSnapFeedback(at: touch.location(in: self), pathCompleted: false, isPencil: true)
            }
            if barrelRotationActive {
                // V87 (#4): Flip barrel rotation direction back so rolling Pencil
                // right rotates the selection right, continuous across 0°, and
                // rotate around the exact Apple Pencil touch point.
                let signedBeyond = accumulatedRoll - barrelRotationOriginRoll
                if abs(signedBeyond) > 0.18 { barrelRotationHasMovedOffStart = true }
                rotate = true
                angle = -signedBeyond
            }
        }
        if transformRotation && !barrelRotationActive {
            let physical = InkGeometry.pageAspect
            let before = atan2((transformStart.y - center.y) * physical,
                               transformStart.x - center.x)
            let now = atan2((point.y - center.y) * physical, point.x - center.x)
            angle = now - before
        }
        if rotate && (selectionResize || barrelRotationActive) {
            let step = CGFloat.pi / 4
            let base: CGFloat
            if selectionResize {
                // V84: Resize mode snaps ONLY to the Resize bounding box's own
                // screen-aligned 45° steps, never to the rotated contents inside.
                base = frame.count == 4 ? atan2(
                    (frame[1].y - frame[0].y) * InkGeometry.pageAspect,
                    frame[1].x - frame[0].x) : 0
            } else if let shapeAngle = transformPrimarySource?.shape?.worldRotationAngle() {
                base = shapeAngle
            } else {
                let reference = transformPrimarySource?.shape?.corners
                let axes = reference?.count == 4 ? (reference ?? frame) : frame
                base = axes.count == 4 ? atan2(
                    (axes[1].y - axes[0].y) * InkGeometry.pageAspect,
                    axes[1].x - axes[0].x) : 0
            }
            let sector = Int(((base + angle) / step).rounded())
            let nearest = CGFloat(sector) * step - base
            // Skip snapping only before first leaving the start threshold; once
            // moved off start, returning to 0° snaps normally with haptic click.
            if (!barrelRotationActive || barrelRotationHasMovedOffStart) &&
               abs(angle - nearest) < 0.12 {
                angle = nearest
                if lastRotationSnap != sector {
                    lastRotationSnap = sector
                    emitCanvasSnapFeedback(at: touch.location(in: self),
                                           pathCompleted: false,
                                           isPencil: touch.type == .pencil,
                                           minInterval: 0.32)
                }
            } else { lastRotationSnap = nil }
        }
        // Resize in the frame's LOCAL axes, even after it was rotated.
        var scaleX: CGFloat = 1, scaleY: CGFloat = 1
        var loU: CGFloat = 0, loV: CGFloat = 0
        var hiU: CGFloat = 1, hiV: CGFloat = 1
        var origin = CGPoint.zero, unitU = CGPoint(x: 1, y: 0), unitV = CGPoint(x: 0, y: 1)
        if selectionResize, let handle = transformHandle, frame.count == 4, !rotate {
            let aspect = InkGeometry.pageAspect
            origin = CGPoint(x: frame[0].x, y: frame[0].y * aspect)
            let u = CGPoint(x: frame[1].x - frame[0].x,
                            y: (frame[1].y - frame[0].y) * aspect)
            let v = CGPoint(x: frame[3].x - frame[0].x,
                            y: (frame[3].y - frame[0].y) * aspect)
            let width = max(0.0001, hypot(u.x, u.y))
            let height = max(0.0001, hypot(v.x, v.y))
            unitU = CGPoint(x: u.x / width, y: u.y / width)
            unitV = CGPoint(x: v.x / height, y: v.y / height)
            let movedU = delta.x * unitU.x + delta.y * aspect * unitU.y
            let movedV = delta.x * unitV.x + delta.y * aspect * unitV.y
            loU = 0; hiU = width; loV = 0; hiV = height
            // Side handles 6/7 edit local U; 4/5 edit local V. These axes
            // come from the rotated selection frame, not the page's x/y axes.
            switch handle {
            case 0, 3, 6: loU = movedU
            case 1, 2, 7: hiU = width + movedU
            default: break
            }
            switch handle {
            case 0, 1, 4: loV = movedV
            case 2, 3, 5: hiV = height + movedV
            default: break
            }
            let noteOnlyResize = transformSelectionAllNotes
            let textOnlyResize = transformSelectionAllTexts &&
                textSelectionMode != .textBoxEdit
            if handle < 4 && !noteOnlyResize { // Corners keep aspect ratio about their opposite corner.
                let ux = (hiU - loU) / width
                let vy = (hiV - loV) / height
                // Project the finger delta onto the diagonal. Switching
                // dominant axes mid-drag produces a visible size jump.
                var ratio = max(0.04, (ux * width * width + vy * height * height) /
                    (width * width + height * height))
                // V91 (#36) + V92: Compute 1...100 pt font clamp ratios strictly from
                // immutable `transformBefore` (NEVER from already-mutated `page.strokes`!)
                // so General Resize of Text Boxes NEVER flickers or oscillates mid-drag!
                if textOnlyResize {
                    var minAllowed: CGFloat = 0.04
                    var maxAllowed: CGFloat = 100.0
                    for idx in transformPreviewIndices where transformBefore.indices.contains(idx) {
                        let s = transformBefore[idx]
                        guard selectedIDs.contains(s.id) else { continue }
                        let fs = CGFloat(max(1, s.textData?.formatting.fontSize ?? TextToolPreferences.defaultFontSize))
                        minAllowed = max(minAllowed, CGFloat(TextToolPreferences.minFontSize) / fs)
                        maxAllowed = min(maxAllowed, CGFloat(TextToolPreferences.maxFontSize) / fs)
                    }
                    if minAllowed <= maxAllowed {
                        ratio = max(minAllowed, min(maxAllowed, ratio))
                    }
                }
                if [0, 3].contains(handle) { loU = width * (1 - ratio) }
                else { hiU = width * ratio }
                if [0, 1].contains(handle) { loV = height * (1 - ratio) }
                else { hiV = height * ratio }
            } else if noteOnlyResize {
                // V85 (#15): Enforce the exact same minimum Sticky Note size on
                // BOTH corner handles (0...3) AND edge handles (4...7).
                let minSize: CGFloat = 0.04
                if hiU - loU < minSize {
                    if [0, 3, 6].contains(handle) { loU = hiU - minSize }
                    else if [1, 2, 7].contains(handle) { hiU = loU + minSize }
                }
                if hiV - loV < minSize {
                    if [0, 1, 4].contains(handle) { loV = hiV - minSize }
                    else if [2, 3, 5].contains(handle) { hiV = loV + minSize }
                }
            } else {
                // Prevent mid-edge handles from collapsing or inverting shapes/images.
                let minSpan: CGFloat = 0.015
                if hiU - loU < minSpan {
                    if handle == 6 { loU = hiU - minSpan } else if handle == 7 { hiU = loU + minSpan }
                }
                if hiV - loV < minSpan {
                    if handle == 4 { loV = hiV - minSpan } else if handle == 5 { hiV = loV + minSpan }
                }
            } // Mid-edge grips only stretch the touched axis.
            scaleX = (hiU - loU) / width
            scaleY = (hiV - loV) / height
        }
        func apply(_ p: CGPoint) -> CGPoint {
            if selectionResize && transformHandle != nil && frame.count == 4 && !rotate {
                let aspect = InkGeometry.pageAspect
                let px = p.x - origin.x, py = p.y * aspect - origin.y
                let u = px * unitU.x + py * unitU.y
                let v = px * unitV.x + py * unitV.y
                let newU = loU + u * scaleX, newV = loV + v * scaleY
                return CGPoint(x: origin.x + unitU.x * newU + unitV.x * newV,
                               y: (origin.y + unitU.y * newU + unitV.y * newV) / aspect)
            }
            let moved = CGPoint(x: p.x + (transformRotation ? 0 : delta.x),
                                y: p.y + (transformRotation ? 0 : delta.y))
            if !rotate { return moved }
            // V87 (#4): Apple Pencil barrel rotation pivots around the exact
            // Pencil contact point (`transformStart` -> `point`), whereas the
            // Resize rotation knob pivots around the selection center.
            let rotationPivot = barrelRotationActive ? transformStart : center
            let ox = p.x - rotationPivot.x
            let oy = (p.y - rotationPivot.y) * InkGeometry.pageAspect
            let translationX: CGFloat = transformRotation ? 0 : delta.x
            let translationY: CGFloat = transformRotation ? 0 : delta.y
            let rotatedX: CGFloat = ox * cos(angle) - oy * sin(angle)
            let rotatedY: CGFloat = ox * sin(angle) + oy * cos(angle)
            let x: CGFloat = rotationPivot.x + translationX + rotatedX
            let y: CGFloat = rotationPivot.y + translationY + rotatedY / InkGeometry.pageAspect
            return CGPoint(x: x, y: y)
        }
        let directHandle = !selectionResize && transformHandle != nil && selectionDirectShape != nil
        var closingTarget: CGPoint?
        mergingFragment = nil
        if directHandle, let handle = transformHandle, let id = selectionDirectShape,
           let source = transformSourceStroke(withID: id),
           source.wasShapeFragment && !source.isClosedFragment && source.samples.count >= 4,
           clippedHandleIndices.indices.contains(handle) {
            let vertex = clippedHandleIndices[handle]
            if vertex == 0 || vertex == source.samples.count - 1 {
                let other = source.samples[vertex == 0 ? source.samples.count - 1 : 0].point
                let snapRadius: CGFloat = closingFragment ? 25 : 15
                if hypot((point.x - other.x) * pageFrame.width,
                         (point.y - other.y) * pageFrame.height) < snapRadius {
                    closingTarget = other
                } else {
                    // A second erased contour may contribute either of its
                    // endpoints. Attach the two chains as ONE fragment.
                    let reach: CGFloat = lastSnapAnchor == nil ? 15 : 25
                    for candidate in page.strokes where candidate.id != id &&
                        candidate.wasShapeFragment && !candidate.isClosedFragment {
                        for end in [0, candidate.samples.count - 1] where end >= 0 {
                            let anchor = candidate.samples[end].point
                            if hypot((point.x - anchor.x) * pageFrame.width,
                                     (point.y - anchor.y) * pageFrame.height) < reach {
                                closingTarget = anchor
                                mergingFragment = (candidate.id, end)
                                break
                            }
                        }
                        if closingTarget != nil { break }
                    }
                }
            }
        }
        closingFragment = closingTarget != nil && mergingFragment == nil
        // Do not clear the shape's latched anchor before its 20pt hysteresis
        // check below. Only fragment endpoints use this separate snap path.
        if directHandle, let id = selectionDirectShape,
           transformSourceStroke(withID: id)?.wasShapeFragment == true {
            reportSnap(closingTarget, tip: point)
        }
        func updatedStroke(_ original: InkStroke) -> InkStroke {
            guard selectedIDs.contains(original.id) ||
                (original.noteParent.map { selectedIDs.contains($0) } ?? false) else {
                return original
            }
            // Stretching the note changes only its sheet. Its children retain
            // their original coordinates relative to the note's top left.
            if let parentID = original.noteParent, selectionResize,
               transformHandle != nil, !rotate, selectedIDs.contains(parentID),
               let oldNote = transformSourceStroke(withID: parentID) {
                let old = StickyNoteGeometry.rect(oldNote).origin
                let resizedNote = SelectionGeometry.transformed(oldNote, by: apply,
                    keepShape: true)
                let moved = StickyNoteGeometry.rect(resizedNote).origin
                return SelectionGeometry.translated(original,
                    dx: moved.x - old.x, dy: moved.y - old.y)
            }
            if directHandle, original.wasPrecisionClipped, original.shape == nil,
               let handle = transformHandle {
                guard clippedHandleIndices.indices.contains(handle),
                      original.samples.indices.contains(clippedHandleIndices[handle]) else { return original }
                var edited = original
                let destination = closingTarget ?? point
                edited.samples[clippedHandleIndices[handle]].x = Double(destination.x)
                edited.samples[clippedHandleIndices[handle]].y = Double(destination.y)
                return edited
            }
            if directHandle, let shape = original.shape, let handle = transformHandle {
                return movedShapeHandle(original, shape: shape, handle: handle,
                                        toward: point, touch: touch)
            }
            // V91 (#30): Single-TextBox "Textfeld bearbeiten" left/right width handles [6, 7]:
            // Adjust box width along rotated local X axis, clamp >= square height
            // (so the box can shrink to 1:1 square), keep opposite edge & top edge anchored.
            if textSelectionMode == .textBoxEdit, selectionResize,
               let handle = transformHandle, (handle == 6 || handle == 7), !rotate,
               original.isText, let data = original.textData {
                let refBox = TextBoxGeometry.referenceBox(of: original)
                let aspect = InkGeometry.pageAspect
                let refH = TextBoxGeometry.referenceWidth * aspect
                let deltaRefX = delta.x * TextBoxGeometry.referenceWidth
                let deltaRefY = delta.y * refH
                let ux = cos(refBox.angle), uy = sin(refBox.angle)
                let vx = -uy, vy = ux
                let deltaU = deltaRefX * ux + deltaRefY * uy
                let minW = TextBoxGeometry.minimumSquareWidthRef(for: data)
                let newW: CGFloat
                let shiftCenterU: CGFloat
                if handle == 6 {
                    // Left edge moves; right edge remains anchored.
                    newW = max(minW, refBox.widthRef - deltaU)
                    shiftCenterU = (refBox.widthRef - newW) * 0.5
                } else {
                    // Right edge moves; left edge remains anchored.
                    newW = max(minW, refBox.widthRef + deltaU)
                    shiftCenterU = (newW - refBox.widthRef) * 0.5
                }
                let newH = TextBoxGeometry.measureHeightRef(data: data, widthRef: newW)
                // Keep top edge anchored while height grows/shrinks downward along local +v.
                let shiftCenterV = (newH - refBox.heightRef) * 0.5
                let newCenterRef = CGPoint(
                    x: refBox.centerRef.x + ux * shiftCenterU + vx * shiftCenterV,
                    y: refBox.centerRef.y + uy * shiftCenterU + vy * shiftCenterV)
                let newCenterNorm = CGPoint(x: newCenterRef.x / TextBoxGeometry.referenceWidth,
                                            y: newCenterRef.y / refH)
                return TextBoxGeometry.updatingOrientedBox(
                    centerNormalized: newCenterNorm, widthRef: newW, heightRef: newH,
                    angle: refBox.angle, on: original)
            }
            // V93: General Resize mode with Text Boxes (single, multi-select, or mixed):
            // Measure and anchor against `visualBoundsNormalized(of: original)` — the EXACT
            // same tight glyph bounds that built `frame`! Mapping the visual center inside
            // [loU, hiU] x [loV, hiV] and reconstructing `newBoxCenter = newVisCenter +
            // actualScale * (oldBoxCenter - oldVisCenter)` eliminates all drift/slide!
            if selectionResize, let handle = transformHandle, !rotate,
               original.isText, var data = original.textData {
                let refBox = TextBoxGeometry.referenceBox(of: original)
                let aspect = InkGeometry.pageAspect
                let refH = TextBoxGeometry.referenceWidth * aspect
                let oldCenterNorm = CGPoint(x: refBox.centerRef.x / TextBoxGeometry.referenceWidth,
                                            y: refBox.centerRef.y / refH)
                var newW = refBox.widthRef
                var newH = refBox.heightRef
                var actualScale: CGFloat = 1.0
                if handle < 4 {
                    let ratio = max(0.04, abs(scaleX))
                    let oldFontSize = CGFloat(max(1, data.formatting.fontSize))
                    let clampedInt = max(TextToolPreferences.minFontSize,
                                         min(TextToolPreferences.maxFontSize,
                                             Int((oldFontSize * ratio).rounded())))
                    actualScale = CGFloat(clampedInt) / oldFontSize
                    data.formatting.fontSize = clampedInt
                    let minFloor = max(4, TextBoxGeometry.singleLineBoxHeightRef(for: data.formatting) * 0.5)
                    newW = max(minFloor, refBox.widthRef * actualScale)
                    newH = TextBoxGeometry.measureHeightRef(data: data, widthRef: newW)
                }
                let newCenterNorm: CGPoint
                if frame.count == 4 {
                    let visRect = TextBoxGeometry.visualBoundsNormalized(of: original)
                    let visCorners = [
                        CGPoint(x: visRect.minX, y: visRect.minY),
                        CGPoint(x: visRect.maxX, y: visRect.minY),
                        CGPoint(x: visRect.maxX, y: visRect.maxY),
                        CGPoint(x: visRect.minX, y: visRect.maxY)
                    ]
                    var minOldU = CGFloat.greatestFiniteMagnitude
                    var maxOldU = -CGFloat.greatestFiniteMagnitude
                    var minOldV = CGFloat.greatestFiniteMagnitude
                    var maxOldV = -CGFloat.greatestFiniteMagnitude
                    for c in visCorners {
                        let px = c.x - origin.x
                        let py = c.y * aspect - origin.y
                        let u = px * unitU.x + py * unitU.y
                        let v = px * unitV.x + py * unitV.y
                        minOldU = min(minOldU, u); maxOldU = max(maxOldU, u)
                        minOldV = min(minOldV, v); maxOldV = max(maxOldV, v)
                    }
                    let frameOldW = max(0.0001, hypot(frame[1].x - frame[0].x, (frame[1].y - frame[0].y) * aspect))
                    let frameOldH = max(0.0001, hypot(frame[3].x - frame[0].x, (frame[3].y - frame[0].y) * aspect))
                    let oldSpanU = max(0, maxOldU - minOldU)
                    let oldSpanV = max(0, maxOldV - minOldV)
                    let newSpanU = oldSpanU * actualScale
                    let newSpanV = oldSpanV * actualScale
                    let slackOldU = max(0, frameOldW - oldSpanU)
                    let slackOldV = max(0, frameOldH - oldSpanV)
                    let freeFracU = slackOldU > 1e-5 ? max(0, min(1, minOldU / slackOldU)) : 0.5
                    let freeFracV = slackOldV > 1e-5 ? max(0, min(1, minOldV / slackOldV)) : 0.5
                    let newFrameW = hiU - loU
                    let newFrameH = hiV - loV
                    let newSlackU = newFrameW - newSpanU
                    let newSlackV = newFrameH - newSpanV
                    let newVisU = newSlackU >= 0
                        ? (loU + newSpanU * 0.5 + freeFracU * newSlackU)
                        : (loU + newFrameW * (frameOldW > 1e-5 ? ((minOldU + maxOldU) * 0.5 / frameOldW) : 0.5))
                    let newVisV = newSlackV >= 0
                        ? (loV + newSpanV * 0.5 + freeFracV * newSlackV)
                        : (loV + newFrameH * (frameOldH > 1e-5 ? ((minOldV + maxOldV) * 0.5 / frameOldH) : 0.5))
                    let newVisCenter = CGPoint(
                        x: origin.x + unitU.x * newVisU + unitV.x * newVisV,
                        y: (origin.y + unitU.y * newVisU + unitV.y * newVisV) / aspect)
                    let oldVisCenter = CGPoint(x: visRect.midX, y: visRect.midY)
                    newCenterNorm = CGPoint(
                        x: newVisCenter.x + (oldCenterNorm.x - oldVisCenter.x) * actualScale,
                        y: newVisCenter.y + (oldCenterNorm.y - oldVisCenter.y) * actualScale)
                } else {
                    newCenterNorm = apply(oldCenterNorm)
                }
                var updated = TextBoxGeometry.updatingOrientedBox(
                    centerNormalized: newCenterNorm, widthRef: newW, heightRef: newH,
                    angle: refBox.angle, on: original)
                updated.textData = data
                return updated
            }
            if rotate && (!selectionResize || transformHandle == nil) {
                // Rigid rotation + translation preserves ALL 6 geometric shapes
                // including rotated ellipses (`shape.rotation += angle`).
                // V87 (#4): Pivot barrel-roll around Apple Pencil point, Resize knob around center.
                let tx = transformRotation ? 0 : delta.x
                let ty = transformRotation ? 0 : delta.y
                let moved = SelectionGeometry.translated(original, dx: tx, dy: ty)
                let rotationPivot = barrelRotationActive ? transformStart : center
                let pivot = CGPoint(x: rotationPivot.x + tx, y: rotationPivot.y + ty)
                return SelectionGeometry.rotated(moved, around: pivot, angle: angle)
            }
            // V85 (#5): Always preserve geometric shape parameters during Resize
            // scaling/stretching; SelectionGeometry.transformed analytically
            // solves affine circle/ellipse/rectangle transforms without exploding!
            let keepShape = original.shape != nil
            var transformed = SelectionGeometry.transformed(original, by: apply,
                keepShape: keepShape)
            if selectionResize, let handle = transformHandle, handle < 4, !rotate,
               !original.isNote, !original.isImage {
                transformed.appearance.widthMM = original.appearance.widthMM *
                    Double(max(0.04, abs(scaleX)))
            }
            return transformed
        }
        // V111: Compute Sticky Note attach/detach highlight FIRST using cached gesture metadata
        // (zero `selectedStrokes` allocations per 120 Hz frame!).
        dropTargetNoteID = nil
        dragSourceNoteID = nil
        // V85 (#16): Allow attach & detach transfer highlights in ALL selection
        // modes, including Edit Points when dragging a shape/point out of a Sticky Note!
        if !transformRotation && transformSelectionAllCanAttach {
            let source = transformSelectionAttachSourceOwner
            let target = noteIndices.reversed().first(where: { index in
                page.strokes.indices.contains(index) && page.strokes[index].isNote &&
                    !page.strokes[index].noteCollapsed &&
                    StickyNoteGeometry.contains(point, note: page.strokes[index])
            }).map { page.strokes[$0].id }
            if target != source { dropTargetNoteID = target; dragSourceNoteID = source }
        }
        let clippingToNote = dropTargetNoteID != nil || dragSourceNoteID != nil

        // V111: True 120 Hz GPU-only drag! When the GPU snapshot preview is active and we are NOT
        // clipping into/out of a Sticky Note (or editing a direct handle), skip mutating every sample
        // of every selected stroke in `page.strokes` on every touch frame and apply ONCE on lift!
        let useFastPreview = pencilKitProjection.superview != nil &&
            (lassoTransformSnapshotActive || lassoDirectLiveStrokeID != nil || lassoLiveSelectionTransform)
        let deferModelToDrop = pencilKitProjection.superview != nil &&
            lassoTransformSnapshotActive && !clippingToNote && !directHandle &&
            pageSize.width > 0 && pageSize.height > 0
        if deferModelToDrop {
            lassoTransformDeferredApplier = updatedStroke
            lassoTransformDeferredTranslation = (!rotate && transformHandle == nil && !barrelRotationActive)
                ? delta : nil
            lassoTransformModelSynced = false
            lassoTransformHasMovedOrChanged = true
        } else {
            // Only selected strokes and the children of selected notes can change.
            // Avoid mapping and replacing the whole page on every touch sample.
            // During GPU snapshot or single-stroke direct-handle previews, suppress
            // full PencilKit sync on every touch frame and commit once on lift.
            // V112: Mutate `pages[activeIdx].strokes` directly in-place to avoid O(K * N)
            // copy-on-write full-array copies through computed `page { get; set }`!
            let activeIdx = activePageIndex
            let previousSuppress = suppressPencilKitModelSync
            if useFastPreview { suppressPencilKitModelSync = true }
            for index in transformPreviewIndices where
                transformBefore.indices.contains(index) && pages[activeIdx].strokes.indices.contains(index) {
                pages[activeIdx].strokes[index] = updatedStroke(transformBefore[index])
            }
            pageRevisions[activeIdx] &+= 1
            pencilKitModelRevision &+= 1
            suppressPencilKitModelSync = previousSuppress
            if !suppressPencilKitModelSync { schedulePencilKitProjectionSync() }
            lassoTransformDeferredApplier = nil
            lassoTransformDeferredTranslation = nil
            lassoTransformModelSynced = true
            lassoTransformHasMovedOrChanged = true
        }
        if isMetalEngineActive {
            if lassoTransformSnapshotActive, pageSize.width > 0, pageSize.height > 0 {
                if clippingToNote {
                    metalPageScene.clearSelectionTransform()
                    syncMetalInteractiveStateAndRender()
                } else {
                    if metalPageScene.selectionEntries.isEmpty {
                        var orderedPreviewStrokes: [InkStroke] = []
                        orderedPreviewStrokes.reserveCapacity(transformPreviewIndices.count)
                        for layer in 0...3 {
                            for index in orderedLayerIndices(transformPreviewIndicesByLayer[layer], layer: layer)
                                where transformBefore.indices.contains(index) {
                                orderedPreviewStrokes.append(transformBefore[index])
                            }
                        }
                        metalPageScene.clearLiveOverride()
                        metalPageScene.beginSelectionTransform(
                            selectedStrokes: orderedPreviewStrokes,
                            hiddenIDs: transformPreviewIDs,
                            clipNoteID: nil,
                            aspect: page.template.aspectRatio
                        )
                    }
                    let refSize = metalPageScene.referenceSize
                    let q0 = apply(CGPoint(x: 0, y: 0))
                    let q1 = apply(CGPoint(x: 1, y: 0))
                    let q2 = apply(CGPoint(x: 0, y: 1))
                    let refTransform = CGAffineTransform(
                        a: q1.x - q0.x,
                        b: (q1.y - q0.y) * refSize.height / max(1e-4, refSize.width),
                        c: (q2.x - q0.x) * refSize.width / max(1e-4, refSize.height),
                        d: q2.y - q0.y,
                        tx: q0.x * refSize.width,
                        ty: q0.y * refSize.height
                    )
                    metalPageScene.updateSelectionTransform(refTransform, clipNoteID: nil)
                    renderMetalCanvases(syncWithTransaction: false)
                }
            } else if lassoDirectLiveStrokeID != nil || lassoLiveSelectionTransform {
                syncMetalInteractiveStateAndRender()
            } else {
                metalPageScene.setCommittedStrokes(page.strokes, aspect: page.template.aspectRatio)
                renderMetalCanvases(syncWithTransaction: false)
            }
        } else if lassoTransformSnapshotActive, pageSize.width > 0, pageSize.height > 0 {
            let W = pageSize.width, H = pageSize.height
            let q0 = apply(CGPoint(x: 0, y: 0))
            let q1 = apply(CGPoint(x: 1, y: 0))
            let q2 = apply(CGPoint(x: 0, y: 1))
            let paperTransform = CGAffineTransform(
                a: q1.x - q0.x,
                b: (q1.y - q0.y) * H / W,
                c: (q2.x - q0.x) * W / H,
                d: q2.y - q0.y,
                tx: q0.x * W,
                ty: q0.y * H)
            let cx = lassoTransformSnapshotPaperRect.midX
            let cy = lassoTransformSnapshotPaperRect.midY
            let viewTransform = CGAffineTransform(translationX: cx, y: cy)
                .concatenating(paperTransform)
                .concatenating(CGAffineTransform(translationX: -cx, y: -cy))
            lassoTransformPendingTargetTransform = viewTransform
            if lassoTransformAwaitingReveal {
                // Keep hidden until the start-hide tile bake swaps atomically!
                lassoTransformPreviewView.isHidden = true
            } else {
                lassoTransformPreviewView.isHidden = clippingToNote
                lassoTransformPreviewView.transform = viewTransform
            }
            if clippingToNote {
                syncActiveLiveOverlayLayers()
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
            } else if !deferModelToDrop {
                syncActiveLiveOverlayLayers()
            }
        } else if lassoDirectLiveStrokeID != nil || lassoLiveSelectionTransform {
            syncActiveLiveOverlayLayers()
            updateLiveOverlayTipRectForCurrentState()
            pencilKitProjection.invalidateLiveInk()
        } else if pencilKitProjection.superview != nil {
            pencilKitProjection.refreshCrispObjects()
        }
        selectionPath = transformPathSnapshot.map(apply)
        if deferModelToDrop {
            // V115: Zero-CPU GPU `CAShapeLayer` transform for pure Lasso translation drag —
            // eliminates 120 Hz full-screen Core Graphics `SelectionOverlay.draw(_:)` rasterization!
            let isPureTranslation = (transformHandle == nil && !transformRotation && !barrelRotationActive)
            if isPureTranslation {
                selectionOverlay.paper = pageFrame
                selectionOverlay.transferHighlight = nil
                if !selectionOverlay.isGPUOutlineDragActive {
                    selectionOverlay.selectedPath = transformPathSnapshot
                    selectionOverlay.beginGPUOutlineDrag()
                }
                let originShift = apply(.zero)
                selectionOverlay.updateGPUOutlineDrag(
                    screenTranslation: CGPoint(
                        x: originShift.x * pageFrame.width,
                        y: originShift.y * pageFrame.height
                    )
                )
            } else {
                selectionOverlay.endGPUOutlineDrag()
                selectionOverlay.paper = pageFrame
                selectionOverlay.selectedPath = selectionPath
                selectionOverlay.transferHighlight = nil
            }
            return
        }
        selectionOverlay.endGPUOutlineDrag()
        if selectedIDs.count == 1,
           let id = selectedIDs.first, let stroke = indexedStroke(withID: id), stroke.isText,
           textSelectionMode == .textBoxEdit {
            selectionPath = TextBoxGeometry.corners(of: stroke)
        } else if directHandle, let id = selectionDirectShape, let stroke = indexedStroke(withID: id) {
            selectionPath = stroke.shape?.points() ?? stroke.samples.map(\.point)
        }
        let frameBounds = CGRect(origin: pageFrame.origin, size: pageFrame.size)
        if let currentBounds = SelectionGeometry.bounds(of: selectedStrokes) {
            let expanded = CGRect(x: frameBounds.minX + currentBounds.minX * frameBounds.width,
                                  y: frameBounds.minY + currentBounds.minY * frameBounds.height,
                                  width: currentBounds.width * frameBounds.width,
                                  height: currentBounds.height * frameBounds.height)
                .insetBy(dx: -24, dy: -24)
            transformDirtyRect = transformDirtyRect.isNull ? expanded :
                transformDirtyRect.union(expanded)
        }
        invalidateInk(transformDirtyRect)
        updateSelectionOverlay()
    }

    // A V31 merge originally bundled five optional bindings, an index check,
    // two reversals and a mutation into one `else if` expression. Keep each
    // lookup typed so Playgrounds can type-check this path independently.
    func joinFragmentsIfPossible(_ target: (id: UUID, endpoint: Int)) {
        guard let id = selectionDirectShape, let handle = transformHandle else { return }
        guard clippedHandleIndices.indices.contains(handle) else { return }
        guard let index = indexOfStroke(withID: id) else { return }
        guard let other = indexedStroke(withID: target.id) else { return }
        let vertex: Int = clippedHandleIndices[handle]
        let source: InkStroke = page.strokes[index]
        guard vertex == 0 || vertex == source.samples.count - 1 else { return }
        let leading: [StrokeSample] = vertex == 0 ? Array(source.samples.reversed()) : source.samples
        let trailing: [StrokeSample] = target.endpoint == 0 ? other.samples : Array(other.samples.reversed())
        let joined: [StrokeSample] = leading + Array(trailing.dropFirst())
        page.strokes[index].samples = joined
        page.strokes.removeAll { $0.id == target.id }
        selectedIDs.remove(target.id)
        // The removed target may have been BEFORE the source in the array.
        clippedHandleIndices = Array(joined.indices)
        selectionPath = joined.map(\.point)
    }

    func finishSelectionTransform(cancelled: Bool) {
        selectionOverlay.endGPUOutlineDrag()
        guard transformTouch != nil else { return }
        let tappedTextBoxEditID: UUID? = (!cancelled && textSelectionMode == .textBoxEdit &&
            transformHandle == nil && !transformRotation && !barrelRotationActive &&
            !transformHadSignificantMotion && selectedIDs.count == 1) ? selectedIDs.first : nil
        let tappedTextBoxScreenPoint = transformLastScreenPoint
        // V97 (#15): Detect a clean tap (without drag) on an existing Dynamic Curve point
        // or Dynamic Elbow bend grip so we can prompt "Möchtest du diesen Punkt entfernen?".
        var tappedDynamicDelete: (strokeID: UUID, handleIndex: Int, screenPoint: CGPoint)? = nil
        if !cancelled, !transformHadSignificantMotion, !dynamicPointInsertedInGesture,
           let directID = selectionDirectShape, let handle = transformHandle,
           let stroke = indexedStroke(withID: directID), let shape = stroke.shape {
            if shape.kind == .dynamicCurve && shape.vertices.count >= 3 && shape.vertices.indices.contains(handle) {
                tappedDynamicDelete = (directID, handle, selectionOverlay.screen(shape.vertices[handle]))
            } else if shape.kind == .dynamicElbow {
                let grips = DynamicCurveGeometry.elbowEditHandles(corners: shape.vertices)
                if grips.indices.contains(handle), grips[handle].segmentIndex != nil,
                   shape.vertices.count >= 4 {
                    tappedDynamicDelete = (directID, handle, selectionOverlay.screen(grips[handle].point))
                }
            }
        }
        let before = dynamicPreInsertBefore ?? transformBefore
        dynamicPreInsertBefore = nil
        dynamicPointInsertedInGesture = false
        let usedFastPreview = pencilKitProjection.superview != nil &&
            (lassoTransformSnapshotActive || lassoDirectLiveStrokeID != nil || lassoLiveSelectionTransform)
        let hadGPUTransformSnapshot = lassoTransformSnapshotActive
        let hadLiveSelectionTransform = lassoLiveSelectionTransform
        let startRefRect = lassoTransformStartRefRect
        let deferredApplier = lassoTransformDeferredApplier
        let deferredTranslation = lassoTransformDeferredTranslation
        let wasModelSynced = lassoTransformModelSynced
        let hadAnyTransformChange = lassoTransformHasMovedOrChanged
        let wasStructuralTransform = (mergingFragment != nil) || closingFragment ||
            (dropTargetNoteID != nil || dragSourceNoteID != nil)
        lassoTransformDeferredApplier = nil
        lassoTransformDeferredTranslation = nil
        lassoTransformModelSynced = true
        lassoTransformHasMovedOrChanged = false

        let previousSuppress = suppressPencilKitModelSync
        if usedFastPreview { suppressPencilKitModelSync = true }
        var materializedPureTranslation = false
        if cancelled || tappedTextBoxEditID != nil || tappedDynamicDelete != nil {
            if wasModelSynced {
                page.strokes = before
            }
            selectionPath = transformPathSnapshot
        } else {
            // V111 / V112: Materialize deferred GPU-only transform ONCE on lift in-place on
            // `pages[activeIdx].strokes` (zero O(K * N) CoW array copies!) and seed `PKStroke.transform` cache!
            if !wasModelSynced, let applier = deferredApplier {
                let activeIdx = activePageIndex
                for index in transformPreviewIndices where
                    transformBefore.indices.contains(index) && pages[activeIdx].strokes.indices.contains(index) {
                    pages[activeIdx].strokes[index] = applier(transformBefore[index])
                }
                pageRevisions[activeIdx] &+= 1
                pencilKitModelRevision &+= 1
                if let pureDelta = deferredTranslation,
                   dropTargetNoteID == nil && dragSourceNoteID == nil {
                    var translatedPairs: [(source: InkStroke, copy: InkStroke)] = []
                    translatedPairs.reserveCapacity(transformPreviewIndices.count)
                    for index in transformPreviewIndices where
                        transformBefore.indices.contains(index) && pages[activeIdx].strokes.indices.contains(index) {
                        translatedPairs.append((source: transformBefore[index], copy: pages[activeIdx].strokes[index]))
                    }
                    PencilKitProjectionView.seedTranslatedStrokes(
                        translatedPairs,
                        dx: pureDelta.x, dy: pureDelta.y,
                        aspect: pages[activeIdx].template.aspectRatio)
                    materializedPureTranslation = abs(pureDelta.x) > 1e-9 || abs(pureDelta.y) > 1e-9
                }
                if selectedIDs.count == 1,
                   let id = selectedIDs.first, let stroke = indexedStroke(withID: id), stroke.isText,
                   textSelectionMode == .textBoxEdit {
                    selectionPath = TextBoxGeometry.corners(of: stroke)
                }
            }
        }
        let finalPreviewStrokes = selectedStrokes
        let finalPreviewIDs = transformPreviewIDs
        let finalPreviewIndicesSnapshot = transformPreviewIndices
        if cancelled || tappedTextBoxEditID != nil || tappedDynamicDelete != nil {
            // Already restored above.
        }
        else if let target = mergingFragment { joinFragmentsIfPossible(target) }
        else if closingFragment, let id = selectionDirectShape,
                let handle = transformHandle, clippedHandleIndices.indices.contains(handle),
                let index = indexOfStroke(withID: id) {
            let vertex = clippedHandleIndices[handle]
            if page.strokes[index].samples.indices.contains(vertex) &&
               page.strokes[index].samples.count >= 4 {
                // The two endpoints become ONE real point. The closing edge
                // is implicit; no duplicate or invisible interpolated samples.
                page.strokes[index].samples.remove(at: vertex)
                page.strokes[index].isClosedFragment = true
                clippedHandleIndices = Array(page.strokes[index].samples.indices)
                selectionPath = page.strokes[index].samples.map(\.point)
            }
        }
        // V98 (#10): In Edit Points mode on a Dynamic Elbow Curve, auto-collapse any interior
        // grips/corners that were snapped onto a shared height/column on release (always keeping
        // Start and End endpoints intact).
        if !cancelled, tappedDynamicDelete == nil,
           let directID = selectionDirectShape,
           let idx = indexOfStroke(withID: directID),
           var shape = page.strokes[idx].shape,
           shape.kind == .dynamicElbow {
            let collapsed = DynamicCurveGeometry.collapseRedundantElbowCorners(shape.vertices)
            if collapsed != shape.vertices {
                shape.vertices = collapsed
                shape.start = collapsed.first ?? shape.start
                shape.end = collapsed.last ?? shape.end
                page.strokes[idx].setShape(shape)
            }
        }
        if !cancelled && !transformRotation &&
           !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(StickyNoteGeometry.canAttach),
           (dropTargetNoteID != nil || dragSourceNoteID != nil) {
            if let targetID = dropTargetNoteID {
                var attached: [InkStroke] = []
                var remaining: [InkStroke] = []
                remaining.reserveCapacity(page.strokes.count)
                for stroke in page.strokes {
                    if selectedIDs.contains(stroke.id) {
                        var copy = stroke
                        copy.noteParent = targetID
                        attached.append(copy)
                    } else {
                        remaining.append(stroke)
                    }
                }
                if let noteIdx = remaining.firstIndex(where: { $0.id == targetID }) {
                    var insertAt = noteIdx + 1
                    while insertAt < remaining.count && remaining[insertAt].noteParent == targetID {
                        insertAt += 1
                    }
                    remaining.insert(contentsOf: attached, at: insertAt)
                } else {
                    remaining.append(contentsOf: attached)
                }
                page.strokes = remaining
            } else if let source = dragSourceNoteID,
                      let note = indexedStroke(withID: source), !note.noteCollapsed {
                // V84: Detached contents land directly on the source note's Z-layer + 1.
                var detached: [InkStroke] = []
                var remaining: [InkStroke] = []
                remaining.reserveCapacity(page.strokes.count)
                for stroke in page.strokes {
                    if selectedIDs.contains(stroke.id) {
                        var copy = stroke
                        copy.noteParent = nil
                        detached.append(copy)
                    } else {
                        remaining.append(stroke)
                    }
                }
                if let noteIdx = remaining.firstIndex(where: { $0.id == source }) {
                    var insertAt = noteIdx + 1
                    while insertAt < remaining.count && remaining[insertAt].noteParent == source {
                        insertAt += 1
                    }
                    remaining.insert(contentsOf: detached, at: insertAt)
                } else {
                    remaining.append(contentsOf: detached)
                }
                page.strokes = remaining
            }
        }
        // V87 (#6): When shrinking/resizing an unfolded Sticky Note, silently
        // detach any child objects that no longer even touch the note's edge
        // so they seamlessly become normal paper strokes (no visual effect).
        if !cancelled && selectionResize && transformHandle != nil && !transformRotation {
            let resizedNotes = selectedStrokes.filter { $0.isNote && !$0.noteCollapsed }
            for note in resizedNotes {
                let newRect = StickyNoteGeometry.rect(note)
                guard let oldNote = before.first(where: { $0.id == note.id }) else { continue }
                let oldRect = StickyNoteGeometry.rect(oldNote)
                let shrankOrTrimmed = newRect.width < oldRect.width - 1e-4 ||
                    newRect.height < oldRect.height - 1e-4 ||
                    newRect.minX > oldRect.minX + 1e-4 ||
                    newRect.minY > oldRect.minY + 1e-4 ||
                    newRect.maxX < oldRect.maxX - 1e-4 ||
                    newRect.maxY < oldRect.maxY - 1e-4
                guard shrankOrTrimmed else { continue }
                var detached: [InkStroke] = []
                var remaining: [InkStroke] = []
                remaining.reserveCapacity(page.strokes.count)
                for stroke in page.strokes {
                    if stroke.noteParent == note.id &&
                       !StickyNoteGeometry.touchesOrIntersects(stroke, noteRect: newRect) {
                        var copy = stroke
                        copy.noteParent = nil
                        detached.append(copy)
                    } else {
                        remaining.append(stroke)
                    }
                }
                if !detached.isEmpty {
                    if let noteIdx = remaining.firstIndex(where: { $0.id == note.id }) {
                        var insertAt = noteIdx + 1
                        while insertAt < remaining.count && remaining[insertAt].noteParent == note.id {
                            insertAt += 1
                        }
                        remaining.insert(contentsOf: detached, at: insertAt)
                    } else {
                        remaining.append(contentsOf: detached)
                    }
                    page.strokes = remaining
                }
            }
        }
        suppressPencilKitModelSync = previousSuppress
        dropTargetNoteID = nil
        dragSourceNoteID = nil
        closingFragment = false
        mergingFragment = nil
        transformTouch = nil
        transformBefore.removeAll()
        transformBackdropLayers = [nil, nil, nil, nil]
        transformBackdropRect = .null
        transformBackdropReady = false
        transformDirtyRect = .null
        transformPreviewIndices.removeAll(keepingCapacity: true)
        transformPreviewIndicesByLayer = [[], [], [], []]
        transformPreviewIDs.removeAll(keepingCapacity: true)
        transformPrimarySource = nil
        transformHandle = nil
        transformRotation = false
        if let id = selectionDirectShape, let stroke = indexedStroke(withID: id),
           stroke.shape == nil && !stroke.wasPrecisionClipped {
            selectionDirectShape = nil
            clippedHandleIndices = []
        }
        UIView.transition(with: selectionOverlay, duration: 0.12,
                          options: [.transitionCrossDissolve, .allowAnimatedContent]) {
            self.selectionOverlay.manipulating = false
            self.selectionOverlay.activeHandle = nil
        }
        if usedFastPreview {
            // Capture final transformed/detached strokes (including children of moved notes!)
            // for dirty-rect calculation AND zero-flicker atomic handoff!
            let finalAllStrokes: [InkStroke] = {
                if finalPreviewIndicesSnapshot.count == finalPreviewIDs.count,
                   finalPreviewIndicesSnapshot.allSatisfy({
                       page.strokes.indices.contains($0) && finalPreviewIDs.contains(page.strokes[$0].id)
                   }) {
                    return finalPreviewIndicesSnapshot.map { page.strokes[$0] }
                }
                return page.strokes.filter { finalPreviewIDs.contains($0.id) }
            }()
            let endRefRect = cancelled ? startRefRect : referenceDirtyRect(for: finalAllStrokes.isEmpty ? finalPreviewStrokes : finalAllStrokes)
            var dirtyRects: [CGRect] = []
            if !startRefRect.isNull && !startRefRect.isEmpty { dirtyRects.append(startRefRect) }
            if !endRefRect.isNull && !endRefRect.isEmpty { dirtyRects.append(endRefRect) }
            lassoDirectLiveStrokeID = nil
            lassoLiveSelectionTransform = false
            if isMetalEngineActive {
                metalPageScene.clearSelectionTransform()
                metalPageScene.clearLiveOverride()
            }
            let needsVectorHandoff = !isMetalEngineActive && tappedTextBoxEditID == nil &&
                (!hadGPUTransformSnapshot || hadLiveSelectionTransform)
            let keepGPUUntilSwap = !isMetalEngineActive && hadGPUTransformSnapshot &&
                (!lassoTransformPreviewView.isHidden || lassoTransformAwaitingReveal)
            lassoTransformAwaitingReveal = false
            if !keepGPUUntilSwap {
                clearLassoTransformPreview()
            } else {
                // Keep the crisp GPU preview visible at its final resting transform (or restored
                // `.identity` pose if cancelled!) until the single atomic drop-commit tile bake
                // swaps the destination tiles in atomically — ZERO double-alpha or disappear flash!
                lassoTransformPreviewView.layer.removeAllAnimations()
                lassoTransformPreviewView.isHidden = false
                if cancelled {
                    lassoTransformPreviewView.transform = .identity
                } else {
                    lassoTransformPreviewView.transform = lassoTransformPendingTargetTransform
                }
                lassoTransformSnapshotActive = false
                lassoTransformAwaitingSwap = true
            }
            if !cancelled && tappedTextBoxEditID == nil && tappedDynamicDelete == nil {
                // V113: Strictly O(K) spatial index update on in-place Lasso drops!
                // Falls back to full rebuild ONLY for structural note attach/detach or fragment merge.
                if wasStructuralTransform || !updateStrokeIndexInPlace(forIndices: finalPreviewIndicesSnapshot, oldStrokes: before) {
                    rebuildStrokeIndex()
                }
                commitSelectionMutation(before,
                                        rasterAlreadyUpdated: true,
                                        indexAlreadyUpdated: true,
                                        skipEqualityCheck: materializedPureTranslation || hadAnyTransformChange,
                                        skipOverlayUpdate: true)
            }
            // V92/V101 (#11): Keep final transformed vector strokes visible on the live overlay
            // until `onCommittedTilesSwapped` swaps the freshly baked tiles in atomically!
            if needsVectorHandoff && !finalAllStrokes.isEmpty {
                let targetRev = pencilKitModelRevision
                for stroke in finalAllStrokes {
                    pendingHandoffStrokes.append((stroke: stroke, layer: 3, revision: targetRev))
                }
                if let lastID = finalAllStrokes.last?.id {
                    scheduleLegacyLiveInkHandoff(for: lastID, after: 0.45)
                }
            }
            // V113: Strictly O(K) vector-tile commit on Lasso drop — updates ONLY the K moved/edited
            // strokes & their 2D tile spatial-grid buckets regardless of total page stroke count N!
            let updatedInPlace = !cancelled && !wasStructuralTransform &&
                pencilKitProjection.updateCommittedStrokes(
                    at: finalPreviewIndicesSnapshot,
                    newSource: page.strokes,
                    revision: pencilKitModelRevision,
                    dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                    allowsHighResolutionRefresh: true,
                    clearHiddenStrokeIDs: true,
                    pageCacheKey: activePageProjectionCacheKey()
                )
            if !updatedInPlace {
                pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                    force: true,
                    dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                    preserveUnaffectedTiles: !dirtyRects.isEmpty,
                    allowsHighResolutionRefresh: true,
                    clearHiddenStrokeIDs: true,
                    keepExistingTilesUntilBaked: true,
                    pageCacheKey: activePageProjectionCacheKey())
            }
            pencilKitProjectionRevision = pencilKitModelRevision
            if keepGPUUntilSwap {
                if pencilKitProjection.hasPendingTileRefresh {
                    lassoTransformSwapTargetToken = pencilKitProjection.tileRevisionToken
                    scheduleLassoTransformSwapSafetyFallback(deadline: CACurrentMediaTime() + 2.5)
                } else {
                    // Synchronous canvas update (no pending tile bake): hide preview on THIS same frame!
                    clearLassoTransformPreview()
                }
            }
            syncActiveLiveOverlayLayers()
            if !desiredLiveOverlayLayers().isEmpty {
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
            }
            invalidateInk(bounds)
            if let tapEditID = tappedTextBoxEditID {
                clearLassoTransformPreview()
                beginEditingTextStroke(withID: tapEditID, newlyCreated: false,
                                       tapScreenPoint: tappedTextBoxScreenPoint)
                return
            }
            updateSelectionOverlay()
            if let deleteTarget = tappedDynamicDelete {
                promptDeleteDynamicPoint(strokeID: deleteTarget.strokeID,
                                         handleIndex: deleteTarget.handleIndex,
                                         sourcePoint: deleteTarget.screenPoint)
            }
            return
        }
        if !cancelled && tappedTextBoxEditID == nil && tappedDynamicDelete == nil {
            commitSelectionMutation(before)
        }
        // Cancellation restores the pre-gesture page; retained pixels were
        // never changed during the live selection overlay.
        invalidateInk(bounds)
        if let tapEditID = tappedTextBoxEditID {
            beginEditingTextStroke(withID: tapEditID, newlyCreated: false,
                                   tapScreenPoint: tappedTextBoxScreenPoint)
            return
        }
        updateSelectionOverlay()
        if let deleteTarget = tappedDynamicDelete {
            promptDeleteDynamicPoint(strokeID: deleteTarget.strokeID,
                                     handleIndex: deleteTarget.handleIndex,
                                     sourcePoint: deleteTarget.screenPoint)
        }
    }

    func commitSelectionMutation(_ before: [InkStroke],
                                         rasterAlreadyUpdated: Bool = false,
                                         indexAlreadyUpdated: Bool = false,
                                         knownPureAppend: Bool = false,
                                         skipEqualityCheck: Bool = false,
                                         skipOverlayUpdate: Bool = false) {
        if !skipEqualityCheck {
            guard before != page.strokes else { return }
        }
        if !rasterAlreadyUpdated {
            if !indexAlreadyUpdated {
                rebuildStrokeIndex()
            }
            if !syncPencilKitDiff(from: before, to: page.strokes, knownPureAppend: knownPureAppend) {
                let dirty = changedRegion(before: before, after: page.strokes)
                if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: before.count) {
                    rebuildInkLayers()
                }
            }
        }
        undoStack.append(HistoryEntry(pageIndex: activePageIndex, pageID: page.id, before: before, after: page.strokes))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()
        updateHistoryButtons()
        invalidateInk(bounds)
        if !skipOverlayUpdate {
            updateSelectionOverlay()
        }
        refreshPagesSidebar()
    }

    func selectionActionFeedback(_ source: UIView, pencil: Bool) {
        // Selection controls are not Bar 1/2/3: no Pencil tactile events.
        if !pencil { legacyFeedback.selectionChanged(); legacyFeedback.prepare() }
    }

    func performSelectionAction(_ action: SelectionAction, feedback: Bool = true) {
        guard !selectedIDs.isEmpty || action == .paste else { return }
        let before = page.strokes
        if feedback, let button = selectionBar.buttons.first(where: { $0.0 == action })?.1 {
            selectionActionFeedback(button, pencil: button.wasPressedByPencil)
        }
        let isPopoverSelectionAction = action == .recolor || action == .strokeSettings || action == .menu ||
            action == .lineStartArrow || action == .lineEndArrow ||
            action == .textFontSize || action == .textFontFamily || action == .textBoxStyle ||
            action == .textAlignment || action == .textLineSpacing || action == .textFormat
        if !isPopoverSelectionAction {
            if penSelectionOnly && penPanel != nil { closePenPanel(animated: true) }
            if openPopover != nil { closePopover(animated: true) }
            closeArrowheadBar(animated: true)
        } else if action != .lineStartArrow && action != .lineEndArrow {
            closeArrowheadBar(animated: true)
        }
        switch action {
        case .textFontSize, .textFontFamily, .textBoxStyle,
             .textAlignment, .textLineSpacing, .textFormat:
            handleSelectionTextAction(action)
        case .fold, .unfold:
            let notes = selectedStrokes.filter(\.isNote)
            guard notes.count == 1, let note = notes.first,
                  (action == .fold && !note.noteCollapsed ||
                   action == .unfold && note.noteCollapsed && !selectionResize) else { return }
            toggleNote(note.id)
        case .pointsMode:
            guard let stroke = page.strokes.last(where: {
                selectedIDs.contains($0.id) && editablePointShape($0)
            }) else { return }
            selectSingleStroke(stroke.id)
        case .strokeSettings:
            showSelectionStrokeSettings()
        case .recolor:
            performSelectionRecolor()
        case .lineStartArrow, .lineEndArrow:
            let button = selectionBar.buttons.first { $0.0 == action }?.1 ?? selectionBar
            if arrowheadBarPopover != nil && arrowheadBarAction == action {
                closeArrowheadBar(animated: true)
                return
            }
            if penPanel != nil { closePenPanel(animated: false) }
            if openPopover != nil { closePopover(animated: false) }
            openArrowheadBar(for: action, from: button)
        case .menu:
            performSelectionMenu()
        case .convertMenu:
            break
        case .convertToHandwriting:
            presentConvertToHandwritingNotice()
        case .convertToText:
            presentHandwritingConvertOverlay()
        case .convertToMath:
            presentConvertToMathNotice()
        case .screenshot:
            showSelectionScreenshot()
        case .createObject:
            presentCreateObjectOverlay()
        case .copy, .cut:
            performSelectionCopyOrCut(isCut: action == .cut, before: before)
        case .duplicate, .paste:
            performSelectionDuplicateOrPaste(isPaste: action == .paste, before: before)
        case .delete:
            page.strokes.removeAll { selectedIDs.contains($0.id) ||
                ($0.noteParent.map { selectedIDs.contains($0) } ?? false) }
            clearSelection()
            commitSelectionMutation(before)
        case .front:
            performSelectionBringToFront(before: before)
        case .back:
            performSelectionSendToBack(before: before)
        case .lockImages:
            let targetIDs = Set(selectedStrokes.filter { $0.isImage || $0.isText }.map(\.id))
            guard !targetIDs.isEmpty else { return }
            if editingTextStrokeID != nil {
                commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: false)
            }
            for i in page.strokes.indices where targetIDs.contains(page.strokes[i].id) {
                page.strokes[i].isLocked = true
            }
            clearSelection()
            commitSelectionMutation(before)
        case .unlockSelection:
            guard let target = selectedStrokes.first, target.isLocked,
                  let idx = indexOfStroke(withID: target.id) else { return }
            let targetID = target.id
            let isText = target.isText
            page.strokes[idx].isLocked = false
            commitSelectionMutation(before)
            if isText {
                enterTextBoxEdit(for: targetID)
            } else {
                selectSingleStroke(targetID)
                performSelectionAction(.resize, feedback: false)
            }
        case .convertTableToLines:
            performSelectionConvertTableToLines(before: before)
        case .cropImage:
            let images = selectedStrokes.filter(\.isImage)
            guard images.count == 1, let target = images.first else { return }
            openImageCropWindow(for: target)
        case .resize:
            performSelectionResizeMode()
        }
    }

    private func performSelectionRecolor() {
        guard let button = selectionBar.buttons.first(where: { $0.0 == .recolor })?.1 else { return }
        if penPanel is PenPaletteViewController || penPanel is StickyNoteColorPanel {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        if selectedStrokes.allSatisfy(\.isNote) {
            let panel = StickyNoteColorPanel()
            panel.activeColors = Set(selectedStrokes.filter(\.isNote).map { $0.appearance.color })
            panel.onColor = { [weak self] hex in
                guard let self else { return }
                let before = self.page.strokes
                for i in self.page.strokes.indices where
                    self.selectedIDs.contains(self.page.strokes[i].id) &&
                    self.page.strokes[i].isNote {
                    self.page.strokes[i].appearance.color = hex
                }
                self.commitSelectionMutation(before)
                self.closePenPanel(animated: true)
            }
            showPenPanel(panel, from: button, forSelection: true)
            return
        }
        if selectedStrokes.allSatisfy(\.isText) {
            let currentHex = (editingTextStrokeID != nil)
                ? activeTextFormatting.colorHex
                : (selectedStrokes.first?.textData?.formatting.colorHex ?? activeTextFormatting.colorHex)
            let pal = PenPaletteViewController(
                family: .main, store: penSettings,
                addingFromDock: false,
                initialColorHex: currentHex)
            pal.customTitle = "Farbe"
            pal.hideSettingsButton = true
            pal.singleResetTitle = "Farbe zurücksetzen"
            pal.isSingleResetEnabled = { [weak self] in
                guard let self else { return false }
                let hex = (self.editingTextStrokeID != nil)
                    ? self.activeTextFormatting.colorHex
                    : (self.selectedStrokes.first?.textData?.formatting.colorHex ?? self.activeTextFormatting.colorHex)
                return hex != TextToolPreferences.shared.defaultFormatting.colorHex
            }
            pal.onSingleReset = { [weak self] in
                let def = TextToolPreferences.shared.defaultFormatting.colorHex
                self?.applyTextColorChange(def)
            }
            pal.onInteraction = { [weak self] v, p in self?.interactionFeedback(v, pencil: p) }
            pal.onSelectionColor = { [weak self] hex in
                self?.applyTextColorChange(hex)
            }
            showPenPanel(pal, from: button, forSelection: true)
            return
        }
        showPenPalette(for: selectedStrokes.last.map { stroke in
            PenFamily.allCases.first(where: { $0.drawingTool == stroke.tool }) ?? .main
        } ?? .main, adding: false, from: button, forSelection: true)
    }

    private func performSelectionMenu() {
        if penPanel is SelectionListViewController {
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        if openPopover != nil { closePopover(animated: false) }
        closeArrowheadBar(animated: false)
        let canResize = selectionBar.allowsResize && !selectionResize
        let canPoints = selectionBar.allowsPointsMode
        let canStrokeSettings = selectionBar.allowsStrokeSettings
        let canArrowheads = selectionBar.allowsArrowheadActions
        let canRecolor = selectionBar.allowsRecolor
        let canCropImage = selectionBar.allowsCropImage
        let canTextActions = selectionBar.allowsTextActions
        let canFold = selectionBar.noteAction == .fold
        let canUnfold = selectionBar.noteAction == .unfold
        let hasSelection = !selectedIDs.isEmpty
        let canLockItems = selectedStrokes.contains { $0.isImage || $0.isText }
        let canConvertTableToLines = !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(\.isTable)
        let canRecolorEnabled = hasSelection && canRecolor
        let canPaste = !clipboard.isEmpty
        let canCreateObject = hasSelection &&
            selectionDirectShape == nil &&
            textSelectionMode == .none &&
            !ObjectsLibraryStore.compatibleObjectStrokes(from: selectedStrokes).isEmpty
        let canConvertToText = selectedConvertibleMainPenStrokes().count >= 5
        let canConvertToHandwriting = selectedStrokes.contains(where: \.isText)
        typealias MenuEntry = SelectionListViewController.Entry
        var entries: [MenuEntry] = []
        entries.reserveCapacity(31)
        entries.append(MenuEntry(action: .convertToText, title: "In Text umwandeln", icon: "B02ConvertTextGreen", enabled: canConvertToText))
        entries.append(MenuEntry(action: .convertToHandwriting, title: "In Handschrift umwandeln", icon: "G31ConvertHandwritingGreen", enabled: canConvertToHandwriting))
        entries.append(MenuEntry(action: .createObject, title: "Objekt erstellen", icon: "G11CreateObjectGreen", enabled: canCreateObject))
        entries.append(MenuEntry(action: .convertTableToLines, title: "In Linien umwandeln", icon: "B05BezierPoints", enabled: canConvertTableToLines))
        entries.append(MenuEntry(action: .textFontFamily, title: "Schriftart", icon: "textformat", enabled: canTextActions))
        entries.append(MenuEntry(action: .textFontSize, title: "Schriftgröße", icon: "textformat.size", enabled: canTextActions))
        entries.append(MenuEntry(action: .textFormat, title: "Formatierung", icon: "bold.italic.underline", enabled: canTextActions))
        entries.append(MenuEntry(action: .textAlignment, title: "Ausrichtung", icon: "text.alignleft", enabled: canTextActions))
        entries.append(MenuEntry(action: .textLineSpacing, title: "Zeilenabstand", icon: "arrow.up.and.down.text.horizontal", enabled: canTextActions))
        entries.append(MenuEntry(action: .textBoxStyle, title: "Textfeld-Stil", icon: "B05TextBoxStyleGreen", enabled: canTextActions))
        entries.append(MenuEntry(action: .lineStartArrow, title: "Linienanfang", icon: "B10LineStartGreen", enabled: canArrowheads))
        entries.append(MenuEntry(action: .lineEndArrow, title: "Linienende", icon: "B10LineEndGreen", enabled: canArrowheads))
        entries.append(MenuEntry(action: .fold, title: "Einklappen", icon: "NoteFold", enabled: canFold))
        entries.append(MenuEntry(action: .unfold, title: "Ausklappen", icon: "NoteUnfold", enabled: canUnfold))
        entries.append(MenuEntry(action: .cropImage, title: "Bild zuschneiden", icon: "B06CropImage", enabled: canCropImage))
        entries.append(MenuEntry(action: .lockImages, title: "Sperren", icon: "B01LockGreen", enabled: canLockItems))
        entries.append(MenuEntry(action: .resize, title: "Größe anpassen", icon: "arrow.up.left.and.arrow.down.right", enabled: canResize))
        entries.append(MenuEntry(action: .pointsMode, title: "Punkte verschieben", icon: "circle.dotted", enabled: canPoints))
        entries.append(MenuEntry(action: .recolor, title: "Farbe ändern", icon: "paintpalette", enabled: canRecolorEnabled))
        entries.append(MenuEntry(action: .strokeSettings, title: "Stiftdicke anpassen", icon: "lineweight", enabled: canStrokeSettings))
        entries.append(MenuEntry(action: .cut, title: "Ausschneiden", icon: "scissors", enabled: hasSelection))
        entries.append(MenuEntry(action: .copy, title: "Kopieren", icon: "doc.on.doc", enabled: hasSelection))
        let canDuplicate = hasSelection && selectionBar.allowsDuplicate
        entries.append(MenuEntry(action: .duplicate, title: "Duplizieren", icon: "square.on.square", enabled: canDuplicate))
        entries.append(MenuEntry(action: .paste, title: "Einsetzen", icon: "doc.on.clipboard", enabled: canPaste))
        entries.append(MenuEntry(action: .front, title: "Nach vorne", icon: "square.3.layers.3d.top.filled", enabled: hasSelection))
        entries.append(MenuEntry(action: .back, title: "Nach hinten", icon: "square.3.layers.3d.bottom.filled", enabled: hasSelection))
        entries.append(MenuEntry(action: .screenshot, title: "Bildschirmfoto", icon: "camera.viewfinder", enabled: hasSelection))
        entries.append(MenuEntry(action: .delete, title: "Löschen", icon: "trash", enabled: hasSelection, destructive: true))
        let panel = SelectionListViewController(entries: entries)
        panel.prefersSlideInSubmenu = usesBottomSheetPopovers
        panel.onActivation = { [weak self] button, pencil in
            self?.selectionActionFeedback(button, pencil: pencil)
        }
        panel.onSubmenuOverlayChanged = { [weak self] overlay in
            self?.activeSelectionSubmenuView = overlay
        }
        panel.onChoice = { [weak self] choice in
            guard let self else { return }
            self.activeSelectionSubmenuView = nil
            self.closePenPanel(animated: false)
            if choice == .paste {
                let center = SelectionGeometry.bounds(of: self.selectedStrokes)
                self.pastePoint = CGPoint(x: (center?.midX ?? 0.5) + 18 / max(1, self.pageFrame.width),
                                          y: (center?.midY ?? 0.5) + 18 / max(1, self.pageFrame.height))
            }
            self.performSelectionAction(choice, feedback: false)
        }
        let menuButton = selectionBar.buttons.first { $0.0 == .menu }?.1
        showPenPanel(panel, from: menuButton ?? selectionBar, forSelection: true)
    }

    private func performSelectionCopyOrCut(isCut: Bool, before: [InkStroke]) {
        var copied: [InkStroke] = []
        if let tableStroke = selectedTableStroke, let td = tableStroke.tableData {
            copied.append(tableStroke)
            for s in page.strokes where TableGeometry.isTableCompatible(s, excludingTableID: tableStroke.id) {
                if TableGeometry.ownedCell(of: s, in: td) != nil {
                    copied.append(s)
                }
            }
        } else {
            copied = selectedStrokes + page.strokes.filter { ink in
                ink.noteParent.map { selectedIDs.contains($0) } ?? false
            }
        }
        clipboard = copied
        clipboardSourceWidthMM = max(1, CGFloat(page.template.physicalSizeMM.width))
        clipboardCenter = SelectionGeometry.bounds(of: clipboard).map {
            CGPoint(x: $0.midX, y: $0.midY)
        } ?? .zero
        if isCut {
            let cutIDs = Set(copied.map(\.id))
            page.strokes.removeAll { cutIDs.contains($0.id) ||
                ($0.noteParent.map { cutIDs.contains($0) } ?? false) }
            clearSelection()
            commitSelectionMutation(before)
        } else {
            showCopiedNotice()
        }
    }

    private func performSelectionDuplicateOrPaste(isPaste: Bool, before: [InkStroke]) {
        if !isPaste && !selectionBar.allowsDuplicate { return }
        let originals: [InkStroke]
        if isPaste {
            originals = clipboard
        } else {
            let baseSelected = selectedStrokes
            var childIndices: [Int] = []
            for id in selectedIDs {
                if let children = strokeIndicesByNoteParent[id] {
                    childIndices.append(contentsOf: children)
                }
            }
            if childIndices.isEmpty {
                originals = baseSelected
            } else {
                childIndices.sort()
                var combined = baseSelected
                combined.reserveCapacity(baseSelected.count + childIndices.count)
                for idx in childIndices where page.strokes.indices.contains(idx) {
                    let candidate = page.strokes[idx]
                    if !selectedIDs.contains(candidate.id) {
                        combined.append(candidate)
                    }
                }
                originals = combined
            }
        }
        guard !originals.isEmpty else { return }
        let widthScale: CGFloat = {
            guard isPaste, clipboardSourceWidthMM > 1 else { return 1 }
            let destWidthMM = max(1, CGFloat(page.template.physicalSizeMM.width))
            let k = clipboardSourceWidthMM / destWidthMM
            return (k > 0.02 && k < 50) ? k : 1
        }()
        func physicalCopy(of stroke: InkStroke) -> InkStroke {
            widthScale == 1 ? stroke : SelectionGeometry.scaled(stroke, by: widthScale)
        }
        if isPaste,
           let copiedTable = originals.first(where: \.isTable),
           let td = copiedTable.tableData {
            let scaledTD = widthScale == 1 ? td : SelectionGeometry.scaled(copiedTable, by: widthScale).tableData
            let tBounds = (scaledTD ?? td).bounds
            guard let freeOrigin = TableGeometry.findFreePasteOrigin(
                tableSize: tBounds.size,
                preferredCenter: pastePoint,
                existingStrokes: page.strokes) else {
                showTableBannerMessage("Kein freier Platz für die kopierte Tabelle!")
                return
            }
            let dx = freeOrigin.x - tBounds.minX
            let dy = freeOrigin.y - tBounds.minY
            var pastedTableID = UUID()
            var copies: [InkStroke] = []
            copies.reserveCapacity(originals.count)
            for stroke in originals {
                var copy = SelectionGeometry.translated(physicalCopy(of: stroke), dx: dx, dy: dy)
                copy.id = UUID()
                if stroke.isTable { pastedTableID = copy.id }
                copies.append(copy)
            }
            if widthScale == 1 {
                PencilKitProjectionView.seedTranslatedStrokes(
                    Array(zip(originals, copies)),
                    dx: dx, dy: dy, aspect: page.template.aspectRatio)
            }
            let previousCount = page.strokes.count
            page.strokes.append(contentsOf: copies)
            for offset in 0..<copies.count {
                indexStroke(page.strokes[previousCount + offset], at: previousCount + offset)
            }
            if tool != .lasso || preparedTool != nil { select(.lasso) }
            selectTable(pastedTableID)
            commitSelectionMutation(before,
                                    indexAlreadyUpdated: true,
                                    knownPureAppend: true,
                                    skipEqualityCheck: true)
            pencilKitProjection.invalidateDecorations()
            return
        }
        let rawCenter = isPaste ? clipboardCenter :
            CGPoint(x: SelectionGeometry.bounds(of: originals)?.midX ?? 0,
                    y: SelectionGeometry.bounds(of: originals)?.midY ?? 0)
        let center = widthScale == 1
            ? rawCenter
            : CGPoint(x: rawCenter.x * widthScale, y: rawCenter.y * widthScale)
        let target = isPaste ? pastePoint :
            CGPoint(x: center.x + 18 / max(1, pageFrame.width),
                    y: center.y + 18 / max(1, pageFrame.height))
        let dx = target.x - center.x
        let dy = target.y - center.y
        var copies: [InkStroke] = []
        copies.reserveCapacity(originals.count)
        let noteIDs = Dictionary(uniqueKeysWithValues: originals.filter(\.isNote).map {
            ($0.id, UUID())
        })
        for stroke in originals {
            var copy = SelectionGeometry.translated(physicalCopy(of: stroke), dx: dx, dy: dy)
            copy.id = noteIDs[stroke.id] ?? UUID()
            if let parent = stroke.noteParent {
                copy.noteParent = noteIDs[parent] ?? (isPaste ? nil : parent)
            }
            copies.append(copy)
        }
        if widthScale == 1 {
            PencilKitProjectionView.seedTranslatedStrokes(
                Array(zip(originals, copies)),
                dx: dx, dy: dy, aspect: page.template.aspectRatio)
        }
        let copiedSelection = Set(zip(originals, copies).compactMap { source, copy in
            selectedIDs.contains(source.id) ||
                (isPaste && copy.noteParent == nil)
                ? copy.id : nil
        })
        let previousCount = page.strokes.count
        page.strokes.append(contentsOf: copies)
        for offset in 0..<copies.count {
            indexStroke(page.strokes[previousCount + offset], at: previousCount + offset)
        }
        if isPaste && (tool != .lasso || preparedTool != nil) {
            select(.lasso)
        }
        selectedIDs = copiedSelection
        selectionPath.removeAll()
        selectionDirectShape = nil
        clippedHandleIndices = []
        selectionResize = false
        if selectedIDs.isEmpty { clearSelection() }
        else { performSelectionAction(.resize, feedback: false) }
        commitSelectionMutation(before,
                                indexAlreadyUpdated: true,
                                knownPureAppend: true,
                                skipEqualityCheck: true)
    }

    private func performSelectionBringToFront(before: [InkStroke]) {
        if !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(\.isTable) {
            var movedTables: [InkStroke] = []
            var remaining: [InkStroke] = []
            remaining.reserveCapacity(page.strokes.count)
            for s in page.strokes {
                if selectedIDs.contains(s.id) { movedTables.append(s) }
                else { remaining.append(s) }
            }
            remaining.append(contentsOf: movedTables)
            page.strokes = remaining
            commitSelectionMutation(before)
            pencilKitProjection.invalidateDecorations()
            return
        }
        let selectedNoteIDs = Set(selectedStrokes.filter(\.isNote).map(\.id))
        let unitIDs: Set<UUID> = Set(page.strokes.compactMap { s in
            if selectedIDs.contains(s.id) { return s.id }
            if let p = s.noteParent, selectedNoteIDs.contains(p) { return s.id }
            return nil
        })
        let owners = Set(selectedStrokes.compactMap(\.noteParent))
        let sameNoteOnly = selectedNoteIDs.isEmpty && owners.count == 1 &&
            selectedStrokes.allSatisfy { $0.noteParent == owners.first }
        var moved: [InkStroke] = []
        var remaining: [InkStroke] = []
        remaining.reserveCapacity(page.strokes.count)
        for s in page.strokes {
            if unitIDs.contains(s.id) { moved.append(s) } else { remaining.append(s) }
        }
        if sameNoteOnly, let parentID = owners.first,
           let noteIdx = remaining.firstIndex(where: { $0.id == parentID }) {
            var insertAt = noteIdx + 1
            while insertAt < remaining.count && remaining[insertAt].noteParent == parentID {
                insertAt += 1
            }
            remaining.insert(contentsOf: moved, at: insertAt)
        } else {
            var orderedMoved: [InkStroke] = []
            var emitted = Set<UUID>()
            for s in moved where !emitted.contains(s.id) {
                if let p = s.noteParent, selectedNoteIDs.contains(p) { continue }
                orderedMoved.append(s)
                emitted.insert(s.id)
                if s.isNote {
                    for child in moved where child.noteParent == s.id && !emitted.contains(child.id) {
                        orderedMoved.append(child)
                        emitted.insert(child.id)
                    }
                }
            }
            for s in moved where !emitted.contains(s.id) { orderedMoved.append(s) }
            remaining.append(contentsOf: orderedMoved)
        }
        page.strokes = remaining
        enforceLockedImagesAtBack()
        commitSelectionMutation(before)
    }

    private func performSelectionSendToBack(before: [InkStroke]) {
        if !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(\.isTable) {
            var movedTables: [InkStroke] = []
            var remaining: [InkStroke] = []
            remaining.reserveCapacity(page.strokes.count)
            for s in page.strokes {
                if selectedIDs.contains(s.id) { movedTables.append(s) }
                else { remaining.append(s) }
            }
            page.strokes = movedTables + remaining
            enforceLockedImagesAtBack()
            commitSelectionMutation(before)
            pencilKitProjection.invalidateDecorations()
            return
        }
        let selectedNoteIDs = Set(selectedStrokes.filter(\.isNote).map(\.id))
        let unitIDs: Set<UUID> = Set(page.strokes.compactMap { s in
            if selectedIDs.contains(s.id) { return s.id }
            if let p = s.noteParent, selectedNoteIDs.contains(p) { return s.id }
            return nil
        })
        let owners = Set(selectedStrokes.compactMap(\.noteParent))
        let sameNoteOnly = selectedNoteIDs.isEmpty && owners.count == 1 &&
            selectedStrokes.allSatisfy { $0.noteParent == owners.first }
        var moved: [InkStroke] = []
        var remaining: [InkStroke] = []
        remaining.reserveCapacity(page.strokes.count)
        for s in page.strokes {
            if unitIDs.contains(s.id) { moved.append(s) } else { remaining.append(s) }
        }
        if sameNoteOnly, let parentID = owners.first,
           let noteIdx = remaining.firstIndex(where: { $0.id == parentID }) {
            remaining.insert(contentsOf: moved, at: noteIdx + 1)
        } else {
            var orderedMoved: [InkStroke] = []
            var emitted = Set<UUID>()
            for s in moved where !emitted.contains(s.id) {
                if let p = s.noteParent, selectedNoteIDs.contains(p) { continue }
                orderedMoved.append(s)
                emitted.insert(s.id)
                if s.isNote {
                    for child in moved where child.noteParent == s.id && !emitted.contains(child.id) {
                        orderedMoved.append(child)
                        emitted.insert(child.id)
                    }
                }
            }
            for s in moved where !emitted.contains(s.id) { orderedMoved.append(s) }
            let lockedPrefix = remaining.prefix(while: \.isLocked).count
            remaining.insert(contentsOf: orderedMoved, at: lockedPrefix)
        }
        page.strokes = remaining
        enforceLockedImagesAtBack()
        commitSelectionMutation(before)
    }

    private func performSelectionConvertTableToLines(before: [InkStroke]) {
        let tableIDs = Set(selectedStrokes.filter(\.isTable).map(\.id))
        guard !tableIDs.isEmpty else { return }
        var rebuilt: [InkStroke] = []
        rebuilt.reserveCapacity(page.strokes.count + tableIDs.count * 12)
        var createdIDs: Set<UUID> = []
        for stroke in page.strokes {
            if tableIDs.contains(stroke.id), let td = stroke.tableData {
                let converted = TableGeometry.convertToFinelinerStrokes(
                    table: td, appearance: stroke.appearance)
                for item in converted {
                    rebuilt.append(item)
                    createdIDs.insert(item.id)
                }
            } else {
                rebuilt.append(stroke)
            }
        }
        page.strokes = rebuilt
        rebuildStrokeIndex()
        pencilKitProjection.invalidateDecorations()
        if !createdIDs.isEmpty {
            selectedIDs = createdIDs
            selectionResize = true
            selectionDirectShape = nil
            textSelectionMode = .none
            if let box = SelectionGeometry.bounds(of: selectedStrokes) {
                let padX = 8 / max(1, pageFrame.width)
                let padY = 8 / max(1, pageFrame.height)
                selectionPath = [
                    CGPoint(x: box.minX - padX, y: box.minY - padY),
                    CGPoint(x: box.maxX + padX, y: box.minY - padY),
                    CGPoint(x: box.maxX + padX, y: box.maxY + padY),
                    CGPoint(x: box.minX - padX, y: box.maxY + padY)
                ]
            }
        } else {
            clearSelection()
        }
        commitSelectionMutation(before)
        updateSelectionOverlay()
    }

    private func performSelectionResizeMode() {
        if editingTextStrokeID != nil {
            let editID = editingTextStrokeID
            commitActiveTextEditing(returnIfUnpinned: false)
            if let editID, indexedStroke(withID: editID) != nil {
                enterTextBoxEdit(for: editID)
                return
            }
        }
        selectedIDs.subtract(page.strokes.filter { $0.isNote && $0.noteCollapsed }.map(\.id))
        if selectedIDs.isEmpty { clearSelection(); return }
        if selectedStrokes.count == 1, selectedStrokes[0].isText {
            enterTextBoxEdit(for: selectedStrokes[0].id)
            return
        }
        if selectedStrokes.count == 1, selectedStrokes[0].isTable {
            selectTable(selectedStrokes[0].id)
            return
        }
        textSelectionMode = .none
        selectionResize = true
        selectionDirectShape = nil
        clippedHandleIndices = []
        if selectedStrokes.count == 1, selectedStrokes[0].isImage {
            selectionPath = ImageGeometry.corners(of: selectedStrokes[0])
        } else if let box = SelectionGeometry.bounds(of: selectedStrokes, visualTextBounds: true) {
            let tightFrame = selectedStrokes.allSatisfy { $0.isNote || $0.isImage || $0.isText }
            let padX = (tightFrame ? 0 : 8) / max(1, pageFrame.width)
            let padY = (tightFrame ? 0 : 8) / max(1, pageFrame.height)
            selectionPath = [CGPoint(x: box.minX - padX, y: box.minY - padY),
                             CGPoint(x: box.maxX + padX, y: box.minY - padY),
                             CGPoint(x: box.maxX + padX, y: box.maxY + padY),
                             CGPoint(x: box.minX - padX, y: box.maxY + padY)]
        }
        updateSelectionOverlay()
    }

    func showSelectionStrokeSettings() {
        let eligible = selectedStrokes.filter(eligibleForStrokeSettings)
        guard !eligible.isEmpty, let presenter = window?.rootViewController else { return }
        if let current = penPanel as? SelectionStrokeSettingsViewController {
            current.finishChanges()
            closePenPanel(animated: true)
            return
        }
        if penPanel != nil { closePenPanel(animated: false) }
        if openPopover != nil { closePopover(animated: false) }
        if let presented = presenter.presentedViewController {
            presented.dismiss(animated: false) { [weak self] in self?.showSelectionStrokeSettings() }
            return
        }
        let average = eligible.reduce(0) { $0 + $1.appearance.widthMM } /
            Double(eligible.count)
        // V99 (#10): Tables do NOT support dashed or dotted borders.
        let hasPattern = eligible.contains { $0.tool != .pencil && !$0.isTable }
        // V96 (#10): Show "Abrundung" slider ONLY when at least one selected shape is a
        // rectangle or polyline (closed or open) — never for circles, curves, or freehand.
        let roundable = eligible.filter {
            !$0.isNote && !$0.isImage && !$0.isText && !$0.isTable && ($0.shape?.supportsCornerRounding == true)
        }
        let roundableIDs = Set(roundable.map(\.id))
        let initialCornerRounding: Double? = roundable.isEmpty
            ? nil
            : roundable.reduce(0.0) { $0 + Double($1.shape?.cornerRounding ?? 0) } / Double(roundable.count)
        // V99 (#11): Closed geometric shapes support "Kein Strich" / "Strich aktivieren".
        let closedGeometricShapes = eligible.filter(\.isClosedGeometricShape)
        let closedShapeIDs = Set(closedGeometricShapes.map(\.id))
        let canToggleNoOutline = !closedGeometricShapes.isEmpty && closedGeometricShapes.count == eligible.count
        let initialHideOutline = canToggleNoOutline && closedGeometricShapes.allSatisfy(\.appearance.hideOutline)
        let panel = SelectionStrokeSettingsViewController(
            average: average, pattern: eligible[0].appearance.pattern,
            showPatterns: hasPattern,
            initialCornerRounding: initialCornerRounding,
            canToggleNoOutline: canToggleNoOutline,
            initialHideOutline: initialHideOutline)
        let before = page.strokes
        let ids = Set(eligible.map(\.id))
        let hasTables = eligible.contains(where: \.isTable)
        let startRefRect = referenceDirtyRect(for: eligible)
        panel.onEdit = { [weak self] mm, pattern in
            guard let self else { return }
            let quantized = (mm * 20).rounded() / 20
            var changed = false
            for index in self.page.strokes.indices where ids.contains(self.page.strokes[index].id) {
                if abs(self.page.strokes[index].appearance.widthMM - quantized) > 0.0001 {
                    changed = true; break
                }
                if !self.page.strokes[index].isTable &&
                   self.page.strokes[index].tool != .pencil &&
                   self.page.strokes[index].appearance.pattern != pattern {
                    changed = true; break
                }
            }
            guard changed else { return }
            if hasTables {
                for index in self.page.strokes.indices where ids.contains(self.page.strokes[index].id) && self.page.strokes[index].isTable {
                    self.page.strokes[index].appearance.widthMM = max(TableGeometry.minWidthMM, min(TableGeometry.maxWidthMM, quantized))
                    self.page.strokes[index].appearance.pattern = .solid
                }
                self.pencilKitProjection.setCommitted(self.page.strokes, revision: self.pencilKitModelRevision,
                                                      force: true, allowsHighResolutionRefresh: false)
                self.pencilKitProjection.invalidateDecorations()
                if eligible.allSatisfy(\.isTable) {
                    self.updateSelectionOverlay()
                    return
                }
            }
            if self.pencilKitProjection.superview != nil {
                let nonTableIDs = Set(eligible.filter { !$0.isTable }.map(\.id))
                if self.lassoLiveEditedStrokeIDs.isEmpty && !nonTableIDs.isEmpty {
                    self.lassoLiveEditedStrokeIDs = nonTableIDs
                    let hideRects = startRefRect.isNull ? nil : [startRefRect]
                    self.syncProjectionHiddenStrokeIDs(dirtyRects: hideRects,
                                                       allowsHighResolutionRefresh: true)
                }
                let previousSuppress = self.suppressPencilKitModelSync
                self.suppressPencilKitModelSync = true
                for index in self.page.strokes.indices where nonTableIDs.contains(self.page.strokes[index].id) {
                    self.page.strokes[index].appearance.widthMM = quantized
                    if self.page.strokes[index].tool != .pencil {
                        self.page.strokes[index].appearance.pattern = pattern
                    }
                    // V99 (#6): Editing thickness/pattern on ANY Fountain or Brush stroke (freehand or shape)
                    // converts it cleanly into Fineliner ("ballpoint").
                    if self.page.strokes[index].tool == .fineliner &&
                       self.page.strokes[index].appearance.kind != "ballpoint" {
                        self.page.strokes[index].appearance.kind = "ballpoint"
                    }
                }
                self.suppressPencilKitModelSync = previousSuppress
                self.syncActiveLiveOverlayLayers()
                self.updateLiveOverlayTipRectForCurrentState()
                self.pencilKitProjection.invalidateLiveInk()
                self.updateSelectionOverlay()
                return
            }
            let previous = self.page.strokes
            let previousCount = previous.count
            for index in self.page.strokes.indices where ids.contains(self.page.strokes[index].id) {
                self.page.strokes[index].appearance.widthMM = quantized
                if !self.page.strokes[index].isTable && self.page.strokes[index].tool != .pencil {
                    self.page.strokes[index].appearance.pattern = pattern
                }
                if self.page.strokes[index].tool == .fineliner &&
                   self.page.strokes[index].appearance.kind != "ballpoint" {
                    self.page.strokes[index].appearance.kind = "ballpoint"
                }
            }
            self.rebuildStrokeIndex()
            let dirty = self.changedRegion(before: previous, after: self.page.strokes)
            if dirty.isNull || !self.rebakeInkRegion(dirty, previousStrokeCount: previousCount) {
                self.rebuildInkLayers()
            }
            self.updateSelectionOverlay()
        }
        // V99 (#11): "Kein Strich" / "Strich aktivieren" for closed geometric shapes.
        // Auto-enables 10% fill when turning off outline on an unfilled shape!
        panel.onToggleHideOutline = { [weak self] hide in
            guard let self, !closedShapeIDs.isEmpty else { return }
            for index in self.page.strokes.indices where closedShapeIDs.contains(self.page.strokes[index].id) {
                self.page.strokes[index].appearance.hideOutline = hide
                if hide && self.page.strokes[index].appearance.fillOpacity < 0.001 {
                    self.page.strokes[index].appearance.fillOpacity = 0.1
                }
            }
            if !self.lassoLiveEditedStrokeIDs.isEmpty {
                self.lassoLiveEditedStrokeIDs.removeAll()
                self.syncProjectionHiddenStrokeIDs(allowsHighResolutionRefresh: true)
            }
            self.pencilKitModelRevision &+= 1
            self.pencilKitProjection.setCommitted(self.page.strokes, revision: self.pencilKitModelRevision,
                                                  force: true, allowsHighResolutionRefresh: true)
            self.pencilKitProjectionRevision = self.pencilKitModelRevision
            self.pencilKitProjection.invalidateDecorations()
            self.syncActiveLiveOverlayLayers()
            self.pencilKitProjection.invalidateLiveInk()
            self.invalidateInk(self.bounds)
            self.updateSelectionOverlay()
        }
        panel.onCornerRoundingEdit = { [weak self] rounding in
            guard let self, !roundableIDs.isEmpty else { return }
            let clamped = CGFloat(min(1, max(0, (rounding * 100).rounded() / 100)))
            var changed = false
            for index in self.page.strokes.indices where roundableIDs.contains(self.page.strokes[index].id) {
                if let sh = self.page.strokes[index].shape, abs(sh.cornerRounding - clamped) > 0.0005 {
                    changed = true; break
                }
            }
            guard changed else { return }
            if self.pencilKitProjection.superview != nil {
                if self.lassoLiveEditedStrokeIDs.isEmpty {
                    self.lassoLiveEditedStrokeIDs = ids
                    let hideRects = startRefRect.isNull ? nil : [startRefRect]
                    self.syncProjectionHiddenStrokeIDs(dirtyRects: hideRects,
                                                       allowsHighResolutionRefresh: true)
                }
                let previousSuppress = self.suppressPencilKitModelSync
                self.suppressPencilKitModelSync = true
                var needsFillRefresh = false
                for index in self.page.strokes.indices where roundableIDs.contains(self.page.strokes[index].id) {
                    if var sh = self.page.strokes[index].shape {
                        sh.cornerRounding = clamped
                        self.page.strokes[index].setShape(sh)
                        if self.page.strokes[index].tool == .fineliner &&
                           self.page.strokes[index].appearance.kind != "ballpoint" {
                            self.page.strokes[index].appearance.kind = "ballpoint"
                        }
                        if self.page.strokes[index].appearance.fillOpacity > 0 {
                            needsFillRefresh = true
                        }
                    }
                }
                self.suppressPencilKitModelSync = previousSuppress
                self.syncActiveLiveOverlayLayers()
                self.updateLiveOverlayTipRectForCurrentState()
                self.pencilKitProjection.invalidateLiveInk()
                if needsFillRefresh { self.pencilKitProjection.invalidateDecorations() }
                self.updateSelectionOverlay()
                return
            }
            let previous = self.page.strokes
            let previousCount = previous.count
            for index in self.page.strokes.indices where roundableIDs.contains(self.page.strokes[index].id) {
                if var sh = self.page.strokes[index].shape {
                    sh.cornerRounding = clamped
                    self.page.strokes[index].setShape(sh)
                    if self.page.strokes[index].tool == .fineliner &&
                       self.page.strokes[index].appearance.kind != "ballpoint" {
                        self.page.strokes[index].appearance.kind = "ballpoint"
                    }
                }
            }
            self.rebuildStrokeIndex()
            let dirty = self.changedRegion(before: previous, after: self.page.strokes)
            if dirty.isNull || !self.rebakeInkRegion(dirty, previousStrokeCount: previousCount) {
                self.rebuildInkLayers()
            }
            self.updateSelectionOverlay()
        }
        panel.onFinish = { [weak self] in
            guard let self else { return }
            let hadLiveOverlay = !self.lassoLiveEditedStrokeIDs.isEmpty
            if hadLiveOverlay {
                let endRefRect = self.referenceDirtyRect(
                    for: self.page.strokes.filter { ids.contains($0.id) })
                var dirtyRects: [CGRect] = []
                if !startRefRect.isNull && !startRefRect.isEmpty { dirtyRects.append(startRefRect) }
                if !endRefRect.isNull && !endRefRect.isEmpty { dirtyRects.append(endRefRect) }
                self.lassoLiveEditedStrokeIDs.removeAll()
                self.syncProjectionHiddenStrokeIDs(
                    dirtyRects: dirtyRects.isEmpty ? nil : dirtyRects,
                    allowsHighResolutionRefresh: false)
                self.rebuildStrokeIndex()
                if !self.syncPencilKitDiff(from: before, to: self.page.strokes) {
                    self.syncPencilKitProjection(forceCommitted: true)
                }
                self.syncActiveLiveOverlayLayers()
                self.pencilKitProjection.invalidateLiveInk()
            }
            self.commitSelectionMutation(before, rasterAlreadyUpdated: true)
        }
        let button = selectionBar.buttons.first { $0.0 == .strokeSettings }?.1
        showPenPanel(panel, from: button ?? selectionBar, forSelection: true)
    }

    func showSelectionScreenshot() {
        guard !selectedIDs.isEmpty, pageFrame.width > 0 else { return }
        let points: [CGPoint]
        if selectionPath.isEmpty {
            points = selectedStrokes.flatMap { stroke -> [CGPoint] in
                if let td = stroke.tableData {
                    let b = td.bounds
                    return [CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY)]
                }
                return stroke.samples.map(\.point)
            }
        } else {
            points = selectionPath
        }
        guard let first = points.first else { return }
        let minX = points.map(\.x).min() ?? first.x
        let maxX = points.map(\.x).max() ?? first.x
        let minY = points.map(\.y).min() ?? first.y
        let maxY = points.map(\.y).max() ?? first.y
        let frame = pageFrame
        var capture = CGRect(x: frame.minX + minX * frame.width,
                             y: frame.minY + minY * frame.height,
                             width: (maxX - minX) * frame.width,
                             height: (maxY - minY) * frame.height)
        if selectionDirectShape != nil { capture = capture.insetBy(dx: -8, dy: -8) }
        let area = capture.intersection(frame).intersection(canvasRect)
        guard !area.isNull, area.width >= 2, area.height >= 2 else { return }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = min(window?.screen.scale ?? 2,
                           2048 / max(area.width, area.height))
        let image = UIGraphicsImageRenderer(size: area.size, format: format).image { renderer in
            let ctx = renderer.cgContext
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: area.size))
            ctx.translateBy(x: -area.minX, y: -area.minY)
            self.drawInk(in: ctx, frame: frame, limitedTo: area,
                         diagnosticStage: .export)
        }
        // V85 (#20) & V99 (#7): Custom in-app overlay inserted BELOW hoverOverlay;
        // dismiss squeeze bar/popovers and lock background scrolling while modal is open.
        dismissBar3Windows()
        hideSqueezeRing()
        closeArrowheadBar(animated: false)
        screenshotOverlay?.removeFromSuperview()
        let overlay = ScreenshotOverlayView(image: image)
        overlay.frame = bounds
        overlay.alpha = 0
        overlay.onClose = { [weak self, weak overlay] in
            guard let overlay else { return }
            UIView.animate(withDuration: 0.16, animations: {
                overlay.alpha = 0
            }, completion: { _ in
                overlay.removeFromSuperview()
                if self?.screenshotOverlay === overlay {
                    self?.screenshotOverlay = nil
                    self?.updateFingerScrollViewTouchPolicy()
                    self?.updateHoverCursor()
                }
            })
        }
        overlay.onSavedToPhotos = { [weak self] in
            self?.showNotice("✓  In Fotos gesichert")
        }
        overlay.onShareRequested = { [weak self] img, sourceView in
            guard let self, let root = self.window?.rootViewController else { return }
            let activity = UIActivityViewController(activityItems: [img], applicationActivities: nil)
            activity.popoverPresentationController?.sourceView = sourceView
            activity.popoverPresentationController?.sourceRect = sourceView.bounds
            root.present(activity, animated: true)
        }
        insertSubview(overlay, belowSubview: hoverOverlay)
        bringSubviewToFront(copyNotice)
        bringSubviewToFront(hoverOverlay)
        screenshotOverlay = overlay
        updateFingerScrollViewTouchPolicy()
        updateHoverCursor()
        UIView.animate(withDuration: 0.18) { overlay.alpha = 1 }
    }

    // MARK: - V98 (#13): Create Object Flow & Insert Saved Objects

    /// Computes padded normalized bounds for rendering compatible selected elements onto a
    /// transparent canvas without clipping thick strokes, arrowheads, or shadows.
    func compatibleVisualRenderBounds(for strokes: [InkStroke]) -> CGRect? {
        guard let raw = SelectionGeometry.bounds(of: strokes, visualTextBounds: true) else {
            return nil
        }
        var maxHalfNorm: CGFloat = 0.006
        for stroke in strokes {
            let mm = CGFloat(max(0.2, stroke.appearance.widthMM))
            // V151 (#4): generous padding guarantees zero clipping before tight
            // alpha-trim; the fraction is relative to the ACTIVE page width.
            var half = (mm / max(1.0, InkGeometry.pageWidthMM)) * 1.65
            if stroke.supportsArrowheads { half += 0.028 }
            if stroke.tool == .tape { half += 0.014 }
            if half > maxHalfNorm { maxHalfNorm = half }
        }
        let padX = maxHalfNorm
        let padY = maxHalfNorm / InkGeometry.pageAspect
        let w = max(0.004, raw.width)
        let h = max(0.004, raw.height)
        return CGRect(x: raw.minX - padX, y: raw.minY - padY,
                      width: w + padX * 2, height: h + padY * 2)
    }

    /// Renders ONLY the compatible strokes onto a transparent high-resolution bitmap and trims
    /// spare transparent borders tightly so both preview and saved image fit edge-to-edge.
    func renderCompatibleStrokesTransparentImage(_ strokes: [InkStroke],
                                                         paddedBounds: CGRect,
                                                         maxPixelDimension: CGFloat) -> UIImage? {
        let aspect = InkGeometry.pageAspect
        let physW = max(1e-4, paddedBounds.width)
        let physH = max(1e-4, paddedBounds.height * aspect)
        let scaleFactor = maxPixelDimension / max(physW, physH)
        let pixelW = max(16, min(maxPixelDimension, ceil(physW * scaleFactor)))
        let pixelH = max(16, min(maxPixelDimension, ceil(physH * scaleFactor)))

        // Virtual A5 page frame scaled so `paddedBounds` maps 1:1 onto `[0..pixelW, 0..pixelH]`.
        let virtualPageW = pixelW / physW
        let virtualPageH = virtualPageW * aspect
        let virtualPageFrame = CGRect(
            x: -paddedBounds.minX * virtualPageW,
            y: -paddedBounds.minY * virtualPageH,
            width: virtualPageW,
            height: virtualPageH)

        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let rawRendered = UIGraphicsImageRenderer(
            size: CGSize(width: pixelW, height: pixelH),
            format: format).image { renderer in
            let ctx = renderer.cgContext
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            for layer in 0...3 {
                let inLayer = strokes.filter { min(3, max(0, self.inkLayer(for: $0))) == layer }
                for stroke in self.orderedLayerStrokes(inLayer, layer: layer) {
                    var clean = stroke
                    clean.noteParent = nil
                    clean.tapeRevealed = false
                    self.renderInk(clean, in: ctx, frame: virtualPageFrame,
                                   preview: false, stage: .export)
                }
            }
        }
        return ObjectsLibraryStore.tightTrimmedImage(rawRendered)
    }

}

// MARK: - NotebookView+ZoomView.swift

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
