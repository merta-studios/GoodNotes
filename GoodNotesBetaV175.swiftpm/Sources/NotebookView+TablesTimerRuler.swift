import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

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
