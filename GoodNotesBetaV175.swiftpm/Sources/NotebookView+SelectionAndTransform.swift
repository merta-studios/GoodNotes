import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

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
            return
        case .fold, .unfold:
            let notes = selectedStrokes.filter(\.isNote)
            guard notes.count == 1, let note = notes.first,
                  (action == .fold && !note.noteCollapsed ||
                   action == .unfold && note.noteCollapsed && !selectionResize) else { return }
            toggleNote(note.id)
        case .pointsMode:
            // A group is reduced to exactly the foremost editable shape.
            guard let stroke = page.strokes.last(where: {
                selectedIDs.contains($0.id) && editablePointShape($0)
            }) else { return }
            selectSingleStroke(stroke.id)
        case .strokeSettings:
            showSelectionStrokeSettings()
        case .recolor:
            if let button = selectionBar.buttons.first(where: { $0.0 == .recolor })?.1 {
                if penPanel is PenPaletteViewController ||
                   penPanel is StickyNoteColorPanel {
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
            // V105 (#19): "Sperren" is enabled whenever selection contains ≥1 Image OR Text Box!
            let canLockItems = selectedStrokes.contains { $0.isImage || $0.isText }
            // V105 (#21): "In Linien umwandeln" is ALWAYS shown with Edit-Points icon, enabled ONLY for Tables!
            let canConvertTableToLines = !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(\.isTable)
            let canRecolorEnabled = hasSelection && canRecolor
            let canPaste = !clipboard.isEmpty
            // V98 (#13): "Objekt erstellen" is ALWAYS shown in the Lasso `…` menu, enabled only
            // in Normal Lasso or Resize selection mode with at least one compatible element.
            let canCreateObject = hasSelection &&
                selectionDirectShape == nil &&
                textSelectionMode == .none &&
                !ObjectsLibraryStore.compatibleObjectStrokes(from: selectedStrokes).isEmpty
            let canConvertToText = selectedConvertibleMainPenStrokes().count >= 5
            let canConvertToHandwriting = selectedStrokes.contains(where: \.isText)
            typealias MenuEntry = SelectionListViewController.Entry
            var entries: [MenuEntry] = []
            entries.reserveCapacity(31)
            entries.append(MenuEntry(
                action: .convertToText,
                title: "In Text umwandeln",
                icon: "B02ConvertTextGreen",
                enabled: canConvertToText
            ))
            entries.append(MenuEntry(
                action: .convertToHandwriting,
                title: "In Handschrift umwandeln",
                icon: "G31ConvertHandwritingGreen",
                enabled: canConvertToHandwriting
            ))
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
            // V105 (#7): In bottom-sheet presentation, "Umwandeln" slides right-to-left to a dedicated
            // subpage with a Liquid Glass back button instead of expanding inline!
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
            var copied: [InkStroke] = []
            if let tableStroke = selectedTableStroke, let td = tableStroke.tableData {
                // V100 (#12): Copying/cutting a table includes its cell contents cleanly!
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
            // V153 (P4 fix): Remember the source format so paste can preserve
            // physical size on pages with a different width.
            clipboardSourceWidthMM = max(1, CGFloat(page.template.physicalSizeMM.width))
            clipboardCenter = SelectionGeometry.bounds(of: clipboard).map {
                CGPoint(x: $0.midX, y: $0.midY)
            } ?? .zero
            if action == .cut {
                let cutIDs = Set(copied.map(\.id))
                page.strokes.removeAll { cutIDs.contains($0.id) ||
                    ($0.noteParent.map { cutIDs.contains($0) } ?? false) }
                clearSelection()
                commitSelectionMutation(before)
            } else { showCopiedNotice() }
        case .duplicate, .paste:
            if action == .duplicate && !selectionBar.allowsDuplicate { return }
            let originals: [InkStroke]
            if action == .paste {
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
            // V153 (P4 fix): Strokes live in page-WIDTH-normalized coordinates,
            // so pasting content copied on one format onto a page with another
            // used to resize everything physically (a 5 cm box copied from
            // 148 mm to 210 mm pages grew ~1.4×) while pen thickness (mm) stayed
            // put. Scaling every coordinate by sourceWidth/destWidth preserves
            // the exact physical size AND position. Duplicate stays on the same
            // page → scale 1 → untouched.
            let widthScale: CGFloat = {
                guard action == .paste, clipboardSourceWidthMM > 1 else { return 1 }
                let destWidthMM = max(1, CGFloat(page.template.physicalSizeMM.width))
                let k = clipboardSourceWidthMM / destWidthMM
                return (k > 0.02 && k < 50) ? k : 1
            }()
            func physicalCopy(of stroke: InkStroke) -> InkStroke {
                widthScale == 1 ? stroke : SelectionGeometry.scaled(stroke, by: widthScale)
            }
            // V100 (#12): Smart non-colliding Table Paste with nearest-free-spot search!
            if action == .paste,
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
            let rawCenter = action == .paste ? clipboardCenter :
                CGPoint(x: SelectionGeometry.bounds(of: originals)?.midX ?? 0,
                        y: SelectionGeometry.bounds(of: originals)?.midY ?? 0)
            // V153 (P4 fix): With physical scaling the content's center scales too.
            let center = widthScale == 1
                ? rawCenter
                : CGPoint(x: rawCenter.x * widthScale, y: rawCenter.y * widthScale)
            let target = action == .paste ? pastePoint :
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
                    copy.noteParent = noteIDs[parent] ?? (action == .paste ? nil : parent)
                }
                copies.append(copy)
            }
            // V111: O(1) per-stroke PKStroke.transform reuse before appending copies so
            // Duplicate & Paste skip 100% of FountainNib/BrushNib/Crayon rebuilding!
            // V153: With physical scaling the pairs are no longer pure translations —
            // the projection rebuilds from the stroke model instead (still async).
            if widthScale == 1 {
                PencilKitProjectionView.seedTranslatedStrokes(
                    Array(zip(originals, copies)),
                    dx: dx, dy: dy, aspect: page.template.aspectRatio)
            }
            // Select only objects that were explicitly selected before the
            // duplicate. Children copied with their note remain grouped, while
            // independently selected inner strokes remain movable afterward.
            let copiedSelection = Set(zip(originals, copies).compactMap { source, copy in
                selectedIDs.contains(source.id) ||
                    (action == .paste && copy.noteParent == nil)
                    ? copy.id : nil
            })
            let previousCount = page.strokes.count
            page.strokes.append(contentsOf: copies)
            // V111: Index ONLY the K appended copies in O(K) instead of running two full O(N) rebuilds!
            for offset in 0..<copies.count {
                indexStroke(page.strokes[previousCount + offset], at: previousCount + offset)
            }
            if action == .paste && (tool != .lasso || preparedTool != nil) {
                select(.lasso)
            }
            selectedIDs = copiedSelection
            // Build the controls from COPIES; never leave the stale old
            // contour between the copy commit and the new resize handles.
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
        case .delete:
            page.strokes.removeAll { selectedIDs.contains($0.id) ||
                ($0.noteParent.map { selectedIDs.contains($0) } ?? false) }
            clearSelection()
            commitSelectionMutation(before)
        case .front:
            // V99 (#10): Tables live in their own isolated layer group (above Highlighter, below everything else).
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
            // V92 Unified Single Layer Group: move selected items (and any children of
            // selected Sticky Notes, kept grouped right after their parent!) to the front
            // of `page.strokes` (or front of parent Sticky Note's child block if note-scoped).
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
                // Keep Sticky Note children directly adjacent to their parent note.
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
        case .back:
            // V99 (#10): Tables reorder only among other tables inside their dedicated layer group.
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
        case .lockImages:
            // V105 (#19): Lock ONLY Images & Text Boxes inside the current selection while
            // preserving their exact Z-layer in `page.strokes` (never pushed to the back!).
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
            // V105 (#19): Unlock the selected locked Image or Text Box and IMMEDIATELY keep it
            // selected in Resize Mode (Image) or Text Box Edit Mode (Text Box)!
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
            // V105 (#21): Convert selected Table(s) into pure Fineliner straight lines (.line)
            // and 4 quadratic Bézier rounded corner curves (.curve)!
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
        case .cropImage:
            // V100 (#4): Allow cropping whenever exactly 1 image is selected, even with other items.
            let images = selectedStrokes.filter(\.isImage)
            guard images.count == 1, let target = images.first else { return }
            openImageCropWindow(for: target)
        case .resize:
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
            // V91 (#29): Selecting a SINGLE Text Box and tapping Resize directly enters
            // Text Box Edit Mode (width handles [6, 7] + top rotation + 6 text options).
            if selectedStrokes.count == 1, selectedStrokes[0].isText {
                enterTextBoxEdit(for: selectedStrokes[0].id)
                return
            }
            // V99 (#10): Selecting a single Table enters custom cell-edge-grip Table Resize mode.
            if selectedStrokes.count == 1, selectedStrokes[0].isTable {
                selectTable(selectedStrokes[0].id)
                return
            }
            // General Resize mode for multi/mixed selections (V91 #37: measure
            // style-less text boxes by actual visual text ink extent, not empty container!).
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
