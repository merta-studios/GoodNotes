import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

extension NotebookView {
    func handleTouchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.increment(.touchBeganCallbacks)
                performanceDiagnostics.record(.touchBegan,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        stopSpring()
        // V106 (#5) / V112: Atomically retire any active page-switch bridge bitmap and restore
        // `pencilKitProjection.alpha = 1` as soon as the user touches the page.
        if !activePageBridgeView.isHidden || pencilKitProjection.alpha < 0.99 {
            activePageBridgeToken &+= 1
            dismissActivePageBridge()
        }
        // V99 (#7): Completely block all background canvas & tool touches while any large modal window is open.
        if hasActiveModalWindow { return }
        for touch in touches.sorted(by: {
            let lhsStylus = ($0.type == .pencil) || CapacitiveTouchClassifier.isStylusOrPencil(
                $0, allTouches: event?.allTouches, activeStylusTouch: activeCapacitiveStylusTouch)
            let rhsStylus = ($1.type == .pencil) || CapacitiveTouchClassifier.isStylusOrPencil(
                $1, allTouches: event?.allTouches, activeStylusTouch: activeCapacitiveStylusTouch)
            return lhsStylus && !rhsStylus
        }) {
            if draggingFloating { continue }
            let treatedAsStylus = (touch.type == .pencil) || CapacitiveTouchClassifier.isStylusOrPencil(
                touch, allTouches: event?.allTouches, activeStylusTouch: activeCapacitiveStylusTouch)
            if treatedAsStylus {
                if touch.type == .pencil {
                    AppSettingsStore.shared.recordApplePencilInputIfNeeded()
                } else {
                    activeCapacitiveStylusTouch = touch
                }
                if consumedWindowTouches.contains(touch) { continue }
                let location = touch.location(in: self)
                if (containsPage(location) || pageIndex(atScreenPoint: location) != nil) &&
                   (penPanel != nil || openPopover != nil || preparedPanelKind != nil) &&
                   !barContainer.frame.contains(location) &&
                   !(floatingBar.isHidden == false && floatingBar.frame.contains(location)) &&
                   !historyBar.frame.contains(location) &&
                   !(!timerBar.isHidden && timerBar.frame.contains(location)) &&
                   !(selectionBar.isHidden == false && selectionBar.frame.contains(location)) &&
                   !(penPanel != nil && (touch.view?.isDescendant(of: penBubble) == true || penBubble.frame.contains(location))) &&
                   !(openPopover != nil && popover.frame.contains(location)) &&
                   !(preparedPanelKind != nil && preparedPanel.frame.contains(location)) {
                    consumedWindowTouches.insert(touch)
                    closePenPanel(animated: true)
                    closePopover(animated: true)
                    closePreparedPanel(restoreTool: true)
                    suppressHoverUntilLift = true
                    windowDismissalLiftObserved = false
                    dismissedHoverPoint = location
                    hoverExpiry?.invalidate()
                    hoverActive = false
                    suppressWindowHoverImmediately()
                    updateHoverCursor()
                    continue
                }
                // V93: In Read-Only ("Nur lesen") mode, Pencil never draws, erases, or selects
                // — `FingerCanvasScrollView` handles Apple Pencil scrolling natively.
                if isReadOnlyMode || isSqueezeMoveDragging { continue }
                guard activePencil == nil, scrubOriginal == nil else { continue }
                if !squeezeRing.isHidden &&
                   squeezeRing.containsArcPoint(squeezeRing.convert(location, from: self)) {
                    // V88 (#2, #11): Absorb touches landing on the Squeeze radial arc.
                    continue
                }
                if editingTextStrokeID != nil {
                    if isPointInsideTextEditor(location) {
                        continue
                    }
                    let onControls = barContainer.frame.contains(location) ||
                        (!floatingBar.isHidden && floatingBar.frame.contains(location)) ||
                        historyBar.frame.contains(location) ||
                        (!selectionBar.isHidden && selectionBar.frame.contains(location)) ||
                        (penPanel != nil && penBubble.frame.contains(location))
                    if !onControls {
                        // V92 Two-Step Tap-Outside: first tap outside `.textEdit` commits
                        // and transitions smoothly into `.textBoxEdit`!
                        commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: true)
                        continue
                    }
                }
                let stickyBarHit = compactStickyActive && !compactStickyBar3.isHidden &&
                    compactStickyScroll.convert(compactStickyScroll.bounds, to: self).contains(location)
                if barContainer.frame.contains(location) ||
                   stickyBarHit ||
                   (!pagesSidebar.isHidden && pagesSidebar.superview === self && pagesSidebar.frame.contains(location)) ||
                   (!compactStickyActive && !floatingBar.isHidden && floatingBar.frame.contains(location)) ||
                   (!compactStickyActive && historyBar.frame.contains(location)) ||
                   (!timerBar.isHidden && timerBar.frame.contains(location)) ||
                   (!selectionBar.isHidden && selectionBar.frame.contains(location)) {
                    continue
                }
                // V104 (#16): While Zoom View Mode is active, drawing in the upper overview is
                // completely disabled (Apple Pencil pans the overview via fingerScrollView instead).
                if isZoomViewActive && !isZoomAreaDrawing {
                    continue
                }
                // V103 (#16) / V110 (#2) / V111: Immediately focus whichever page the Apple Pencil touches
                // down on WITHOUT mounting an opaque bridge overlay, and dismiss any lingering bridge
                // on the active page so live ink appears immediately on frame 1!
                if !isZoomAreaDrawing && pages.count > 1 && editingTextStrokeID == nil {
                    _ = activatePageIfNeeded(at: location, suppressBridgeOverlay: true)
                }
                if !isZoomAreaDrawing && !activePageBridgeView.isHidden {
                    dismissActivePageBridge()
                }
                if tool != .eraser {
                    hoverRevealWorkItem?.cancel()
                    hoverRevealWorkItem = nil
                    hoverActive = false
                    previewOverlay.layer.removeAllAnimations()
                    previewOverlay.alpha = 0
                    previewTargetVisible = false
                }
                stopSpring()
                fingerHoldTimer?.invalidate()
                if transformTouch != nil { finishSelectionTransform(cancelled: true) }
                fingers.removeAll()
                fingerDown.removeAll()
                // A palm that landed just before the tip must not keep the
                // existing pan/pinch reference alive while Pencil is writing.
                panVelocity = .zero
                gesturePan = pan; gestureZoom = zoom
                gestureHadMultipleFingers = false
                resetPinchReference()
                // Laser can begin in the empty former Bar 3 strip too; a
                // captured Pencil line subsequently crosses Bars 1/2/3.
                // V87 (#2): Lasso gestures and active selection handles/bodies
                // also remain interactive outside the paper edge within canvasRect.
                let allowOffPageLasso = (tool == .lasso || !selectedIDs.isEmpty) &&
                    preparedTool == nil && canvasRect.contains(location)
                if !isZoomAreaDrawing && !containsPage(location) && preparedTool != .laser && !allowOffPageLasso {
                    outsidePencilDown[touch] = location
                    continue
                }
                if preparedTool == .text {
                    let pt = normalized(location)
                    if let existingID = hitTextStroke(at: pt, among: page.strokes) {
                        returnToTextToolWhenCleared = isTextToolPinned
                        beginEditingTextStroke(withID: existingID, newlyCreated: false, tapScreenPoint: location)
                    } else {
                        createAndEditTextBox(at: location)
                    }
                    continue
                }
                if preparedTool == .note {
                    beginStickyNoteDrawTouch(touch, at: location)
                    continue
                }
                if preparedTool == .forms {
                    beginFormsShapeTouch(touch, at: location)
                    continue
                }
                if preparedTool == .table {
                    beginTableDrawTouch(touch, at: location)
                    continue
                }
                if preparedTool == .laser {
                    if laserPointMode {
                        if laserPositionIsAllowed(location) {
                            laserTouch = touch
                            updateGlobalPencilLock()
                            laserOverlay.pointMode = true
                            laserOverlay.contact = location
                            laserOverlay.hover = nil
                            laserOverlay.setNeedsDisplay()
                        }
                    } else if laserTouch == nil {
                        startLaserLine(touch)
                        updateGlobalPencilLock()
                    }
                    continue
                }
                if preparedTool != nil { continue }
                if tool == .lasso {
                    activePencil = touch
                    updateGlobalPencilLock()
                    updateHistoryButtons()
                    let location = touch.location(in: self)
                    pasteMenuVisible = false
                    // V99 (#10): Interactive table grips (resize / tap menu) & table line drag (move without shifting).
                    if beginTableInteraction(touch, at: location) {
                        continue
                    }
                    // Strict 3-mode rule: tapping an unselected note-owned
                    // shape only enters Edit Points when nothing is selected.
                    if selectedIDs.isEmpty,
                       let sheet = note(at: normalized(location)), !sheet.noteCollapsed,
                       let inkID = SelectionGeometry.hit(normalized(location),
                            strokes: nearbyStrokes(at: normalized(location), radiusInPoints: 10)
                                .filter { $0.noteParent == sheet.id && tappableNoteGeometry($0) },
                            radius: 10 / max(1, pageFrame.width), includePen: true) {
                        selectSingleStroke(inkID)
                        activePencil = nil
                        updateHistoryButtons()
                        continue
                    }
                    if startSelectionTransform(touch, at: location) {
                        schedulePasteHold(touch, point: location)
                    } else {
                        // A nearby selected grip must never turn into a fresh
                        // lasso point when the gesture begins at the page edge.
                        let grip = selectionOverlay.shapeHandles.map(selectionOverlay.screen) +
                            selectionOverlay.resizeHandles()
                        let point = normalized(location)
                        let onSelection = selectionContains(point)
                        if !selectedIDs.isEmpty && (onSelection || grip.contains(where: {
                            hypot($0.x - location.x, $0.y - location.y) < 17
                        })) {
                            activePencil = nil
                            updateHistoryButtons()
                            continue
                        }
                        if !selectedIDs.isEmpty { clearSelection() }
                        // One continuous gesture deselects AND draws the new lasso.
                        lassoTouch = touch
                        lassoPoints = [normalized(location)]
                        updateSelectionOverlay()
                        schedulePasteHold(touch, point: location)
                    }
                    continue
                }
                holdTimer?.invalidate()
                holdTimer = nil
                pendingHistoryBefore = page.strokes
                liveRawSamples.removeAll(keepingCapacity: true)
                stabilizedSampleCount = 0
                liveStrokeMaxNormalizedExtent = 0
                liveStrokeFarthestDelta = .zero
                heldShape = nil
                previewShape = nil
                lastShapePreviewTime = 0
                lastSnapAnchor = nil
                lastFeedbackSnapAnchor = nil
                // V95: Never snap normal freehand fineliner touch-downs onto
                // geometric shape endpoints; Draw & Hold aligns only once a
                // geometric shape is actually recognized.
                strokeStartSnap = nil
                // Joining a new stroke at an old endpoint is silent; only
                // dragging an endpoint INTO an anchor gives snap feedback.
                // V101 (#13): Evaluate Lineal (Ruler) edge snap & interior block for affected tools:
                // Hauptstift (.fineliner), Textmarker (.highlighter), Bleistift (.pencil),
                // Tape (.tape), and Radierer (.eraser). Exempt: Draw Shape, Forms, Lasso, Laser, etc.
                activeRulerGuide = nil
                var rulerStartScreenOverride: CGPoint? = nil
                let isRulerAffectedTool = (preparedTool == nil) &&
                    (tool == .fineliner || tool == .highlighter || tool == .pencil ||
                     tool == .tape || tool == .eraser)
                if isRulerVisible && isRulerAffectedTool {
                    let halfRadius = (tool == .eraser) ? eraserRadius : (inkWidth * 0.5)
                    switch rulerOverlay.evaluateStrokeStart(at: location, halfToolRadiusPt: halfRadius) {
                    case .blockedInterior:
                        continue
                    case .snappedEdge(let snappedPt, let session):
                        activeRulerGuide = session
                        rulerStartScreenOverride = snappedPt
                    case .freeSide(let session):
                        activeRulerGuide = session
                    }
                }
                if fingerScrollView.isDecelerating {
                    fingerScrollView.setContentOffset(fingerScrollView.contentOffset,
                                                      animated: false)
                }
                activePencil = touch
                updateGlobalPencilLock()
                if tool != .eraser {
                    previewOverlay.layer.removeAllAnimations()
                    previewOverlay.alpha = 0
                    previewTargetVisible = false
                }
                liveStrokeSpeedPtPerSec = 0
                lastPencilSpeedPoint = rulerStartScreenOverride ?? location
                lastPencilSpeedTime = touch.timestamp
                hoverGrainSequence &+= 1
                updateHistoryButtons()
                strokeStart = touch.timestamp
                angleSnapDirection = nil
                lastEraserPoint = nil
                eraserDirtyRegion = .null
                eraserWorkingStrokes.removeAll(keepingCapacity: true)
                eraserWorkingNormBounds.removeAll(keepingCapacity: true)
                clearPrecisionEraserHandoff()
                if !precisionEraserHiddenIDs.isEmpty {
                    precisionEraserHiddenIDs.removeAll(keepingCapacity: true)
                    precisionEraserActiveLayers.removeAll(keepingCapacity: true)
                    syncProjectionHiddenStrokeIDs(allowsHighResolutionRefresh: false)
                }
                eraserCachedStrokeCount = tool == .eraser ? inkLayerCount : -1
                let effectiveStartLoc = rulerStartScreenOverride ?? location
                eraserNoteID = tool == .eraser ? note(at: normalized(effectiveStartLoc))?.id : nil
                if tool != .eraser {
                    var ink = InkStroke(tool: tool, samples: [],
                        appearance: currentAppearance())
                    let activeIdx = activePageIndex
                    if StickyNoteGeometry.canAttach(ink) {
                        let tip = normalized(effectiveStartLoc)
                        ink.noteParent = noteIndices.reversed().first(where: { index in
                            pages[activeIdx].strokes.indices.contains(index) &&
                                pages[activeIdx].strokes[index].isNote &&
                                !pages[activeIdx].strokes[index].noteCollapsed &&
                                StickyNoteGeometry.contains(tip, note: pages[activeIdx].strokes[index])
                        }).map { pages[activeIdx].strokes[$0].id }
                    }
                    pages[activeIdx].strokes.append(ink)
                    pageRevisions[activeIdx] &+= 1
                    pencilKitModelRevision &+= 1
                }
                // V88 (#9): Paint the very first ink sample BEFORE updating hover
                // cursor and skip synchronous Taptic prepare() on touch-down!
                previewOverlay.location = effectiveStartLoc
                drawPencil(touch, event: event)
                updateHoverCursor()
            } else if touch.type == .direct {
                guard !CapacitiveTouchClassifier.isPalm(
                    touch, allTouches: event?.allTouches, activeStylusTouch: activeCapacitiveStylusTouch) else {
                    continue
                }
                guard activePencil == nil, activeCapacitiveStylusTouch == nil,
                      !isPencilCanvasLocked, scrubOriginal == nil else { continue }
                // A second finger cancels a direct shape drag and takes over
                // navigation rather than getting rejected by transformTouch.
                if let first = transformTouch, first.type == .direct {
                    finishSelectionTransform(cancelled: true)
                    if !selectedIDs.isEmpty { setSelectionHiddenForNavigation(true) }
                    let firstPoint = first.location(in: self)
                    fingers[first] = firstPoint
                    fingerDown[first] = firstPoint
                    gesturePan = pan; gestureZoom = zoom
                    panVelocity = .zero
                }
                let location = touch.location(in: self)
                if isSqueezeMoveDragging { continue }
                if !squeezeRing.isHidden &&
                   squeezeRing.containsArcPoint(squeezeRing.convert(location, from: self)) {
                    continue
                }
                if barContainer.frame.contains(location) ||
                   (!pagesSidebar.isHidden && pagesSidebar.frame.contains(location)) ||
                   (!floatingBar.isHidden && floatingBar.frame.contains(location)) ||
                   historyBar.frame.contains(location) ||
                   (!timerBar.isHidden && timerBar.frame.contains(location)) ||
                   (!selectionBar.isHidden && selectionBar.frame.contains(location)) {
                    continue
                }
                let nearPencil = CACurrentMediaTime() < pencilIntentUntil &&
                    hypot(location.x - pencilPosition.x,
                          location.y - pencilPosition.y) < 140
                // Large contacts and touches around an active/hovering tip
                // are palm contacts; retain normal one-/two-finger navigation
                // when the Pencil is elsewhere or has been put down.
                // UIKit already distinguishes Pencil from direct touches.
                // Reject a broad palm near the hovering tip, not an ordinary
                // second finger trying to pinch while Pencil is nearby.
                guard touch.majorRadius < 42 &&
                    !(nearPencil && touch.majorRadius > 32) else { continue }
                fingerDown[touch] = location
                // V105 (#12): If 2+ direct touches are active (pinch/zoom), NEVER start a
                // Lasso/Table drag — let native 2-finger zoom work smoothly with zero jump!
                let liveDirectTouchCount = event?.allTouches?.filter {
                    $0.type == .direct && $0.phase != .ended && $0.phase != .cancelled
                }.count ?? 1
                let isMultiFingerNav = liveDirectTouchCount >= 2 ||
                    fingerScrollView.isZooming ||
                    !fingers.isEmpty
                if !isMultiFingerNav {
                    if beginTableInteraction(touch, at: location) {
                        continue
                    }
                    if startSelectionTransform(touch, at: location) {
                        schedulePasteHold(touch, point: location)
                        continue
                    }
                } else {
                    if let activeTransform = transformTouch, activeTransform.type == .direct {
                        finishSelectionTransform(cancelled: true)
                        if let downPt = fingerDown[activeTransform] {
                            fingers[activeTransform] = downPt
                        }
                    }
                    if let tableTouch = activeTableTouch, tableTouch.type == .direct {
                        endTableInteraction(tableTouch, cancelled: true)
                    }
                }
                if fingers.isEmpty {
                    gestureHadMultipleFingers = false
                    fingerScrollDidMove = false
                    gesturePan = pan; gestureZoom = zoom
                    panVelocity = .zero; panSampleTime = touch.timestamp
                }
                fingers[touch] = location
                if fingers.count >= 2 || liveDirectTouchCount >= 2 {
                    gestureHadMultipleFingers = true
                    if !selectedIDs.isEmpty { setSelectionHiddenForNavigation(true) }
                }
                if fingers.count == 1 { schedulePasteHold(touch, point: location) }
                else { fingerHoldTimer?.invalidate() } // Pinch is never a long-press menu.
            }
        }
        resetPinchReference()
    }

    func handleTouchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.increment(.touchMovedCallbacks)
                performanceDiagnostics.record(.touchMoved,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        for touch in touches {
            if touch === activeStickyNoteDrawTouch {
                updateStickyNoteDrawTouch(touch)
            } else if touch === activeTableDrawTouch {
                updateTableDrawTouch(touch)
            } else if touch === activeTableTouch {
                updateTableInteraction(touch)
            } else if touch === transformTouch {
                let origin = selectionOverlay.screen(transformStart)
                let position = touch.location(in: self)
                if hypot(position.x - origin.x, position.y - origin.y) > 8 {
                    fingerHoldTimer?.invalidate()
                }
                updateSelectionTransform(touch)
            }
            else if touch === lassoTouch {
                if let first = lassoPoints.first {
                    if lassoMode == .rectangle {
                        let point = normalized(touch.location(in: self))
                        if hypot((point.x - first.x) * pageFrame.width,
                                 (point.y - first.y) * pageFrame.height) > 8 {
                            fingerHoldTimer?.invalidate()
                        }
                        lassoPoints = [first, CGPoint(x: point.x, y: first.y), point,
                                       CGPoint(x: first.x, y: point.y)]
                    } else {
                        let updates = event?.coalescedTouches(for: touch) ?? [touch]
                        for update in updates {
                            let point = normalized(update.location(in: self))
                            if hypot((point.x - first.x) * pageFrame.width,
                                     (point.y - first.y) * pageFrame.height) > 8 {
                                fingerHoldTimer?.invalidate()
                            }
                            if let last = lassoPoints.last,
                               hypot((point.x - last.x) * pageFrame.width,
                                     (point.y - last.y) * pageFrame.height) > 2 {
                                lassoPoints.append(point)
                            }
                        }
                    }
                    updateSelectionOverlay()
                }
            } else if touch === activeFormsTouch {
                updateFormsShapeTouch(touch, event: event)
            } else if touch === laserTouch {
                if laserPointMode {
                    laserOverlay.contact = touch.location(in: self)
                    laserOverlay.setNeedsDisplay()
                } else {
                    let updates = event?.coalescedTouches(for: touch) ?? [touch]
                    for update in updates { appendLaserLine(update) }
                }
            } else if touch === activePencil {
                if tool != .eraser && (previewOverlay.alpha > 0.001 || previewTargetVisible) {
                    previewOverlay.layer.removeAllAnimations()
                    previewOverlay.alpha = 0
                    previewTargetVisible = false
                }
                drawPencil(touch, event: event)
            }
            if let start = fingerDown[touch] {
                let loc = touch.location(in: self)
                if hypot(loc.x - start.x, loc.y - start.y) > 8 { fingerHoldTimer?.invalidate() }
            }
        }
        let oldFingers = fingers
        for touch in touches where fingers[touch] != nil { fingers[touch] = touch.location(in: self) }
        let positions = Array(fingers.values)
        let scrollViewPinchActive = fingerScrollView.superview != nil && (
            ownedNavigationActive || fingerScrollView.isZooming ||
            fingerScrollView.isDragging ||
            fingerScrollView.isDecelerating ||
            fingerScrollView.isTracking ||
            fingerScrollView.pinchGestureRecognizer?.state == .began ||
            fingerScrollView.pinchGestureRecognizer?.state == .changed ||
            fingerScrollView.isScrollEnabled
        )
        if positions.count >= 2 && (canvasPinch?.isEnabled != true) && !recognizerPinching && !scrollViewPinchActive {
            panVelocity = .zero
            let center = CGPoint(x: (positions[0].x + positions[1].x) / 2,
                                 y: (positions[0].y + positions[1].y) / 2)
            let distance = hypot(positions[0].x - positions[1].x, positions[0].y - positions[1].y)
            if pinchStartDistance <= 1 {
                pinchStartDistance = distance
                pinchStartZoom = fingerScrollView.superview != nil ? fingerScrollView.zoomScale : zoom
            }
            if let previous = lastPinchCenter, let previousDistance = lastPinchDistance,
               previousDistance > 1 {
                if fingerScrollView.superview != nil, pageSize.width > 0, pageSize.height > 0 {
                    // V91 (#40) / V108 (#5): Fallback ONLY when `fingerScrollView.isScrollEnabled == false`
                    // (e.g. 2-finger pinch started inside a Lasso selection). Never mutate `contentInset`
                    // mid-pinch so the pinch anchor stays locked to the exact spot under both fingers!
                    let currentZoom = max(0.05, fingerScrollView.zoomScale)
                    let targetZoom = min(effectiveMaximumZoom,
                                         max(0.5,
                                             pinchStartZoom * distance / max(1, pinchStartDistance)))
                    let prevContentX = (previous.x - canvasRect.minX) + fingerScrollView.contentOffset.x
                    let prevContentY = (previous.y - canvasRect.minY) + fingerScrollView.contentOffset.y
                    let pageX = prevContentX / currentZoom
                    let pageY = prevContentY / currentZoom
                    let desiredOffset = CGPoint(
                        x: pageX * targetZoom - (center.x - canvasRect.minX),
                        y: pageY * targetZoom - (center.y - canvasRect.minY))
                    let insets = fingerScrollView.contentInset
                    let clampedOffset = clampedFingerOffset(desiredOffset, for: insets, zoomScale: targetZoom)
                    syncingFingerScrollView = true
                    fingerScrollView.zoomScale = targetZoom
                    fingerScrollView.contentOffset = clampedOffset
                    syncingFingerScrollView = false
                    needsFingerInsetSettle = true
                    adoptFingerScrollViewState(fingerScrollView, allowsHighResolutionRefresh: false)
                } else {
                    gestureZoom = min(effectiveMaximumZoom + 3,
                                      max(0.5,
                                          pinchStartZoom * distance / max(1, pinchStartDistance)))
                    let displayedZoom = rubberBandZoom(gestureZoom)
                    let previousPageX = (previous.x - canvasRect.midX - gesturePan.x) / zoom
                    let previousPageY = (previous.y - canvasRect.midY - gesturePan.y) / zoom
                    gesturePan = CGPoint(x: center.x - canvasRect.midX - previousPageX * displayedZoom,
                                         y: center.y - canvasRect.midY - previousPageY * displayedZoom)
                    zoom = displayedZoom
                    pan = rubberBand(gesturePan)
                    updateLaserVisibleRegion()
                    invalidateInk(bounds)
                    if hoverActive { updateHoverCursor(updateLaser: false) }
                }
            }
            lastPinchCenter = center
            lastPinchDistance = distance
        } else if fingerScrollView.superview == nil, positions.count == 1,
                  !recognizerPinching, let touch = fingers.keys.first,
                  let before = oldFingers[touch], let after = fingers[touch] {
            let dx = after.x - before.x
            let dy = after.y - before.y
            gesturePan.x += dx
            gesturePan.y += dy
            let dt = touch.timestamp - panSampleTime
            if dt > 0.004 && dt < 0.15 {
                let vx = max(-4000, min(4000, dx / dt))
                let vy = max(-4000, min(4000, dy / dt))
                panVelocity = CGPoint(x: panVelocity.x * 0.35 + vx * 0.65,
                                      y: panVelocity.y * 0.35 + vy * 0.65)
            }
            panSampleTime = touch.timestamp
            pan = rubberBand(gesturePan)
            updateLaserVisibleRegion()
            invalidateInk(bounds)
            if hoverActive { updateHoverCursor(updateLaser: false) }
        }
        if !selectedIDs.isEmpty { updateSelectionOverlay() }
    }

    func handleTouchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.increment(.touchEndedCallbacks)
                performanceDiagnostics.record(.touchEnded,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        let endedActivePencil = activePencil.map { touches.contains($0) } ?? false
        let endedTool = tool
        let strokeID = page.strokes.last?.id
        let endedInZoomArea = isZoomAreaDrawing && endedActivePencil
        finishTouches(touches, event: event, cancelled: false)
        if endedActivePencil {
            if endedTool == .eraser {
                let region = eraserDirtyRegion
                let previousStrokeCount = eraserCachedStrokeCount
                eraserDirtyRegion = .null
                eraserCachedStrokeCount = -1
                if !region.isNull {
                    // V112: When PencilKit projection is active, `finishEraserPreview()` already
                    // rebuilt the spatial index inside `finishTouches` — skip the duplicate O(N) rebuild!
                    if pencilKitProjection.superview == nil {
                        rebuildStrokeIndex()
                        if !rebakeInkRegion(region, previousStrokeCount: previousStrokeCount) {
                            rebuildInkLayers()
                        }
                    }
                }
            } else if endedTool != .lasso {
                if let strokeID, let index = page.strokes.indices.last,
                   page.strokes[index].id == strokeID {
                    if !appendStrokeToIndex(page.strokes[index], at: index) {
                        rebuildStrokeIndex()
                    }
                    commitStrokeToCache(page.strokes[index])
                } else {
                    // Shape-chain joins and structural edits change more than
                    // one slot; retain the canonical repair for those cases.
                    rebuildStrokeIndex()
                    rebuildInkLayers()
                    if endedInZoomArea {
                        syncZoomAreaProjection(forceCommitted: true,
                                               allowsHighResolutionRefresh: true)
                    }
                }
            }
            if fingers.isEmpty && !recognizerPinching && endedTool != .lasso {
                updatePencilKitSurfaceGeometry()
            }
        }
        if endedInZoomArea {
            isZoomAreaDrawing = false
            let finishedDocMaxX = zoomLastStrokeDocMaxX
            zoomLastStrokeDocMaxX = nil
            // V158 (P2): bake EVERY page intersecting the zoom box RIGHT NOW,
            // synchronously. Previously the just-finished stroke only reached
            // the slice via the async `scheduleZoomVectorCrispUp`, so for one
            // or more frames the slice fell back to its previous state: one
            // page "blinked empty and came back" and the new line appeared
            // only afterwards ("erst danach sieht man den Strich"). A
            // synchronous bake keeps the old image on screen until the new
            // one is complete — no blank frame, no delayed stroke.
            for idx in zoomIntersectingPageIdxs(docRect: zoomViewState.zoomRectDoc) {
                bakeZoomPageNow(forPage: idx)
            }
            // V154 (P2): EVERY finished stroke refreshes the committed slice —
            // not just eraser/structural edits. On a non-primary page the
            // slice is the ONLY surface showing committed ink (the Metal
            // canvas covers the primary page only), so without this the just
            // written stroke stayed invisible there until the box moved.
            syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
            if isMetalEngineActive { zoomViewPanel.liveOverlay.isHidden = true }
            zoomViewPanel.refreshLiveOverlay()
            // V107 (#4): Track the RIGHTMOST written ink across the current writing line
            // (`zoomLineRightmostDocX`) so dotting an 'i' or crossing a 't' to the left never
            // resets the Blue Auto-Advance Box backward!
            if endedTool != .eraser, let maxDocX = finishedDocMaxX {
                let rightmost = max(zoomLineRightmostDocX ?? maxDocX, maxDocX)
                zoomLineRightmostDocX = rightmost
                let r = zoomViewState.zoomRectDoc
                let edge = min(activeZoomPageDocRect.maxX, zoomViewState.rightMarginXDoc)
                let visible = min(1, max(0, (edge - r.minX) / max(0.00001, r.width)))
                if rightmost > r.minX + r.width * 0.45 * visible {
                    updateZoomAutoAdvanceAfterStroke(writtenDocX: rightmost)
                }
            }
            // V110 (#4b): If the green zoom box is currently outside the visible upper overview
            // when the user finishes writing a stroke, smoothly scroll ONLY as far as needed to
            // bring the green box cleanly back into view!
            ensureZoomBoxVisibleInOverview(animated: true)
        }
    }

    func handleTouchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.increment(.touchEndedCallbacks)
                performanceDiagnostics.record(.touchEnded,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        let cancelledTool = tool
        let cancelledActivePencil = activePencil.map { touches.contains($0) } ?? false
        let cancelledInZoomArea = isZoomAreaDrawing && cancelledActivePencil
        finishTouches(touches, event: event, cancelled: true)
        if cancelledActivePencil {
            previewOverlay.layer.removeAllAnimations()
            previewOverlay.alpha = 0
            previewTargetVisible = false
        }
        if cancelledInZoomArea {
            isZoomAreaDrawing = false
            zoomLastStrokeDocMaxX = nil
            zoomHandoffStrokes.removeAll()
            zoomViewPanel.refreshLiveOverlay()
            syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
            ensureZoomBoxVisibleInOverview(animated: true)
        }
        if cancelledActivePencil {
            syncPencilKitProjection(forceCommitted: true, preserveLiveDuringCommit: false)
        }
        if cancelledTool == .eraser {
            eraserDirtyRegion = .null
            eraserCachedStrokeCount = -1
        }
    }

    func activeTextInputFrames() -> [CGRect] {
        var frames: [CGRect] = []
        func collect(_ view: UIView, visible: Bool) {
            let isVisible = visible && !view.isHidden && view.alpha > 0.01
            guard isVisible else { return }
            if (view is UITextField || view is UITextView),
               !view.bounds.isEmpty {
                frames.append(view.convert(view.bounds, to: self))
            }
            for child in view.subviews { collect(child, visible: isVisible) }
        }
        collect(self, visible: true)
        return frames
    }

    var laserWindowOpen: Bool {
        penPanel != nil || openPopover != nil || preparedPanelKind != nil ||
            !activeTextInputFrames().isEmpty
    }

    func laserOcclusionRects() -> [CGRect] {
        var rects: [CGRect] = []
        if !barContainer.isHidden {
            // barContainer includes the outward corner arcs' 23pt reach so they
            // can render correctly. Laser masking stops at Bar 2's body edge,
            // leaving the page directly below the toolbar drawable.
            let frame = barContainer.frame
            rects.append(CGRect(x: frame.minX, y: frame.minY, width: frame.width,
                                height: max(0, frame.height - barCornerRadius)))
        }
        if !floatingBar.isHidden { rects.append(floatingBar.frame) }
        if !historyBar.isHidden { rects.append(historyBar.frame) }
        if !selectionBar.isHidden { rects.append(selectionBar.frame) }
        if openPopover != nil { rects.append(popover.frame) }
        if penPanel != nil { rects.append(penBubble.frame) }
        if preparedPanelKind != nil { rects.append(preparedPanel.frame) }
        rects += activeTextInputFrames()
        return rects.filter { !$0.isNull && !$0.isEmpty && $0.intersects(bounds) }
    }

    func updateLaserVisibleRegion() {
        // V119: the laser marks live in host coordinates while the paper is animated by Core
        // Animation, so they must follow the PRESENTATION rect (identical to the model when idle).
        let paperRect = presentationAwarePageFrame()
        laserOverlay.paper = paperRect
        laserOverlay.contentRect = paperRect.intersection(canvasRect)
        laserOverlay.exclusionRects = laserOcclusionRects()
    }

    func laserPositionIsAllowed(_ point: CGPoint) -> Bool {
        updateLaserVisibleRegion()
        guard preparedTool == .laser, !draggingFloating, containsPage(point),
              !laserWindowOpen else { return false }
        return !laserOverlay.exclusionRects.contains { $0.contains(point) }
    }

    func startLaserLine(_ touch: UITouch) {
        guard laserTouch == nil else { return }
        let point = touch.location(in: self)
        guard laserPositionIsAllowed(point) else { return }
        laserTouch = touch
        laserLineNeedsBreak = false
        laserOverlay.pointMode = false
        let force = touch.force / max(0.1, touch.maximumPossibleForce)
        laserOverlay.marks.append(LaserMark(points: [point], pointMode: false,
            width: 11 + 5 * min(1, max(0, force))))
        laserExpiry?.invalidate()
        laserFadeLink?.invalidate()
        laserFadeLink = nil
        laserOverlay.marksOpacity = 1
        laserOverlay.hover = nil
        laserOverlay.setNeedsDisplay()
    }

    func appendLaserLine(_ touch: UITouch) {
        guard touch === laserTouch, let index = laserOverlay.marks.indices.last else { return }
        let point = touch.location(in: self)
        // Once started on unobstructed paper, the laser may sweep freely across
        // the entire screen; LaserOverlay sits behind toolbars and popovers.
        if let previous = laserOverlay.marks[index].points.last,
           hypot(point.x - previous.x, point.y - previous.y) < 0.8 { return }
        laserOverlay.marks[index].points.append(point)
        let force = touch.force / max(0.1, touch.maximumPossibleForce)
        laserOverlay.marks[index].width = max(laserOverlay.marks[index].width,
            11 + 5 * min(1, max(0, force)))
        if laserOverlay.marks[index].points.count > 480 {
            let oldPoints = laserOverlay.marks[index].points
            let oldBreaks = laserOverlay.marks[index].pathBreaks
            var kept = Array(stride(from: 0, to: oldPoints.count, by: 2))
            if kept.last != oldPoints.indices.last { kept.append(oldPoints.count - 1) }
            var compressedBreaks: Set<Int> = []
            if kept.count > 1 {
                for newIndex in 1..<kept.count {
                    let lower = kept[newIndex - 1]
                    let upper = kept[newIndex]
                    if oldBreaks.contains(where: { $0 > lower && $0 <= upper }) {
                        compressedBreaks.insert(newIndex)
                    }
                }
            }
            laserOverlay.marks[index].points = kept.map { oldPoints[$0] }
            laserOverlay.marks[index].pathBreaks = compressedBreaks
        }
        laserOverlay.setNeedsDisplay()
    }

    func endLaserLine(_ touch: UITouch) {
        guard touch === laserTouch else { return }
        appendLaserLine(touch)
        laserTouch = nil
        laserLineNeedsBreak = false
        laserOverlay.contact = nil
        if let index = laserOverlay.marks.indices.last {
            laserOverlay.marks[index].pagePoints = laserOverlay.marks[index].points.map(normalized)
        }
        laserOverlay.setNeedsDisplay()
        renewLaserExpiry()
        updateHoverCursor()
    }

    func finishTouches(_ touches: Set<UITouch>, event: UIEvent?, cancelled: Bool) {
        let releasedFinger = touches.contains { fingers[$0] != nil }
        let releasedPencil = touches.contains { $0 === activePencil }
        defer {
            for touch in touches where touch === activeCapacitiveStylusTouch {
                activeCapacitiveStylusTouch = nil
            }
            updateGlobalPencilLock()
        }
        for touch in touches {
            if consumedWindowTouches.remove(touch) != nil {
                // Explicit release is proof of lift; hover can rearm later.
                windowDismissalLiftObserved = true
                hoverActive = false
                updateHoverCursor()
                continue
            }
            if touch === activeStickyNoteDrawTouch {
                endStickyNoteDrawTouch(touch, cancelled: cancelled)
                continue
            }
            if touch === activeTableDrawTouch {
                endTableDrawTouch(touch, cancelled: cancelled)
                continue
            }
            if touch === activeTableTouch {
                endTableInteraction(touch, cancelled: cancelled)
                if touch === activePencil {
                    activePencil = nil
                    updateHistoryButtons()
                    updateHoverCursor()
                }
                fingerDown.removeValue(forKey: touch)
                fingers.removeValue(forKey: touch)
                continue
            }
            if touch === activeFormsTouch {
                endFormsShapeTouch(touch, cancelled: cancelled)
                continue
            }
            if touch === laserTouch {
                if laserPointMode {
                    laserTouch = nil
                    laserOverlay.contact = nil
                    laserOverlay.setNeedsDisplay()
                    updateHoverCursor()
                } else { endLaserLine(touch) }
                continue
            }
            if touch === activePencil && tool == .lasso {
                let stalePrediction = clearPredictedGhost()
                invalidateInk(stalePrediction)
                pencilKitProjection.invalidateLiveInk(stalePrediction)
                fingerHoldTimer?.invalidate()
                if touch === transformTouch {
                    if !cancelled { updateSelectionTransform(touch) }
                    finishSelectionTransform(cancelled: cancelled)
                } else if touch === lassoTouch {
                    if !cancelled { finishLasso(at: touch.location(in: self)) }
                    else { lassoPoints.removeAll(); updateSelectionOverlay() }
                    lassoTouch = nil
                }
                activePencil = nil
                updateHistoryButtons()
                updateHoverCursor()
            } else if touch === activePencil {
                holdTimer?.invalidate()
                holdTimer = nil
                // V106 (#16): Never schedule a new Draw & Hold timer during touchesEnded!
                if !cancelled { drawPencil(touch, event: event, allowShapeHold: false) }
                holdTimer?.invalidate()
                holdTimer = nil
                activeRulerGuide = nil
                let stalePrediction = clearPredictedGhost()
                invalidateInk(stalePrediction)
                pencilKitProjection.invalidateLiveInk(stalePrediction)
                heldShape = nil
                strokeStartSnap = nil
                lastSnapAnchor = nil
                lastFeedbackSnapAnchor = nil
                if tool != .eraser, page.strokes.last?.samples.isEmpty == true { page.strokes.removeLast() }
                if cancelled, let before = pendingHistoryBefore {
                    finishEraserPreview(cancelled: true)
                    page.strokes = before
                    pendingHistoryBefore = nil
                    // Eraser preview was staged only in eraserWorkingStrokes;
                    // the retained page backing still matches this snapshot.
                    invalidateInk(bounds)
                    angleSnapDirection = nil
                } else {
                    if tool == .eraser { finishEraserPreview(cancelled: false) }
                    recordCompletedGesture()
                    angleSnapDirection = nil
                }
                activePencil = nil
                liveStrokeSpeedPtPerSec = 0
                lastPencilSpeedPoint = nil
                lastPencilSpeedTime = 0
                liveRawSamples.removeAll(keepingCapacity: true)
                stabilizedSampleCount = 0
                liveStrokeMaxNormalizedExtent = 0
                liveStrokeFarthestDelta = .zero
                updateHistoryButtons()
                lastEraserPoint = nil
                eraserNoteID = nil
                hoverRevealWorkItem?.cancel()
                hoverRevealWorkItem = nil
                if tool != .eraser {
                    lastNonEraserPencilEndTime = CACurrentMediaTime()
                    previewOverlay.layer.removeAllAnimations()
                    previewOverlay.alpha = 0
                    previewTargetVisible = false
                }
                // Hover recognition may pause briefly during contact. Only keep the brief
                // post-touch pose for the eraser circle; pen/marker hover preview waits for
                // genuine airborne UIHoverGestureRecognizer events so rapid strokes never flash.
                if tool == .eraser && hasSeenPencilHover && !suppressHoverUntilLift {
                    hoverActive = true
                    hoverOverlay.location = touch.location(in: self)
                    hoverExpiry?.invalidate()
                    hoverExpiry = Timer.scheduledTimer(withTimeInterval: 0.14, repeats: false) { [weak self] _ in
                        self?.hoverActive = false
                        self?.updateHoverCursor()
                    }
                }
                updateHoverCursor() // Never fade the shadow between touch and hover.
                if let queued = queuedTool {
                    queuedTool = nil
                    select(queued.tool, pencilGesture: queued.pencil)
                } else if tool == .eraser && autoDeselectEraser && !cancelled {
                    switch previousToolBeforeEraser {
                    case .prepared(let previousPrepared):
                        if let button = preparedButtons.first(where: { $0.0 == previousPrepared })?.1 {
                            selectPrepared(previousPrepared, from: button, userInitiated: false)
                        } else {
                            select(lastNonEraserTool)
                        }
                    case .drawing(let previousDrawing):
                        select(previousDrawing)
                    case nil:
                        select(lastNonEraserTool)
                    }
                }
            }
            if touch === transformTouch {
                if !cancelled { updateSelectionTransform(touch) }
                finishSelectionTransform(cancelled: cancelled)
            } else if let start = fingerDown[touch],
                      touch.type != .direct, // ancestor tap recognizer owns direct taps
                      activePencil == nil && !cancelled && !pasteMenuVisible &&
                      !gestureHadMultipleFingers && !fingerScrollDidMove &&
                      hypot(touch.location(in: self).x - start.x,
                            touch.location(in: self).y - start.y) < 8 {
                if containsPage(start) && selectedIDs.isEmpty,
                   let textHit = hitTextStroke(at: normalized(start), among: page.strokes) {
                    if preparedTool == .text {
                        beginEditingTextStroke(withID: textHit, newlyCreated: false, tapScreenPoint: start)
                    } else {
                        select(.lasso)
                        enterTextBoxEdit(for: textHit)
                    }
                } else if containsPage(start), let found = note(at: normalized(start)) {
                    if found.noteCollapsed { toggleNote(found.id) }
                    else {
                        let targetID = resolveNoteTapTarget(at: normalized(start), note: found,
                                                            hitRadiusPoints: 12)
                        select(.lasso)
                        if indexedStroke(withID: targetID)?.isText == true {
                            enterTextBoxEdit(for: targetID)
                        } else {
                            selectSingleStroke(targetID)
                            // V85 (#11 & #22): Tapping an unfolded Sticky Note or Image enters Resize mode!
                            if targetID == found.id || indexedStroke(withID: targetID)?.isImage == true {
                                performSelectionAction(.resize, feedback: false)
                            }
                        }
                    }
                } else if containsPage(start) {
                    if preparedTool == .note {
                        placeStickyNote(at: start)
                    } else if handleTapeTap(at: normalized(start)) {
                        if !selectedIDs.isEmpty { clearSelection() }
                    } else if !selectedIDs.isEmpty {
                        if textSelectionMode == .textBoxEdit, selectedIDs.count == 1,
                           let id = selectedIDs.first, selectionContains(normalized(start)) {
                            beginEditingTextStroke(withID: id, newlyCreated: false, tapScreenPoint: start)
                        } else if !selectionContains(normalized(start)) {
                            // When something is already selected, tapping outside it
                            // deselects cleanly instead of hijacking into another shape.
                            clearSelection()
                        }
                    } else {
                        // V85 (#14 & #22): Finger tap in ANY tool hits editable
                        // shapes (including protruding shapes of unfolded notes) or Images.
                        let tapNorm = normalized(start)
                        let outsideCandidates = nearbyStrokes(at: tapNorm, radiusInPoints: 12)
                            .filter { isVisibleForOutsideTap($0) }
                        let hit = SelectionGeometry.hitEditableShape(tapNorm,
                            strokes: outsideCandidates,
                            radius: 12 / max(1, pageFrame.width))
                        if let hit, let stroke = indexedStroke(withID: hit) {
                            _ = stroke
                            select(.lasso)
                            selectSingleStroke(hit)
                        } else if let imgHit = hitImageStroke(at: tapNorm, among: outsideCandidates) {
                            select(.lasso)
                            selectSingleStroke(imgHit)
                            performSelectionAction(.resize, feedback: false)
                        } else if let tableID = hitTableLine(at: start) {
                            selectTable(tableID)
                        }
                    }
                } else if !selectedIDs.isEmpty { clearSelection() }
            }
            if let start = outsidePencilDown.removeValue(forKey: touch), !cancelled,
               hypot(touch.location(in: self).x - start.x,
                     touch.location(in: self).y - start.y) < 8, !selectedIDs.isEmpty {
                clearSelection()
            }
            fingerDown.removeValue(forKey: touch)
            fingers.removeValue(forKey: touch)
        }
        fingerHoldTimer?.invalidate()
        resetPinchReference()
        if fingerScrollView.superview != nil && needsFingerInsetSettle && fingers.isEmpty {
            settleFingerScrollViewInsets(animated: true)
        }
        restoreSelectionAfterNavigationIfSettled()
        if (releasedFinger || (releasedPencil && (cancelled || tool == .lasso))) &&
           fingers.isEmpty && !recognizerPinching {
            gesturePan = pan
            gestureZoom = zoom
            startSpring()
            updatePencilKitSurfaceGeometry()
        } else if releasedPencil && fingers.isEmpty && !recognizerPinching {
            gesturePan = pan
            gestureZoom = zoom
            startSpring()
        }
    }

    func resetPinchReference() {
        lastPinchCenter = nil
        lastPinchDistance = nil
        pinchStartDistance = 0
        if fingers.count >= 2 {
            let positions = Array(fingers.values)
            lastPinchCenter = CGPoint(x: (positions[0].x + positions[1].x) / 2,
                                      y: (positions[0].y + positions[1].y) / 2)
            lastPinchDistance = hypot(positions[0].x - positions[1].x,
                                      positions[0].y - positions[1].y)
        }
    }

    func panLimit(_ dimension: CGFloat, viewport: CGFloat) -> CGFloat {
        guard pageSize.width > 0 else { return 0 }
        // Keep the pinch anchor while temporarily rubber-banding below 1x.
        // At rest, a fully visible sheet must return to its original limit.
        // UIScrollView contentOffset stops when the far edge reaches the
        // viewport edge. Rubber-banding above this limit still gives the
        // familiar iOS overscroll bounce.
        return max(0, (dimension * zoom - viewport) / 2)
    }

    func constrained(_ point: CGPoint) -> CGPoint {
        let docSize = documentLayout.contentSize
        return CGPoint(x: min(panLimit(docSize.width, viewport: canvasRect.width),
                              max(-panLimit(docSize.width, viewport: canvasRect.width), point.x)),
                       y: min(panLimit(docSize.height, viewport: canvasRect.height),
                              max(-panLimit(docSize.height, viewport: canvasRect.height), point.y)))
    }

    func rubberBandZoom(_ requested: CGFloat) -> CGFloat {
        if requested > effectiveMaximumZoom {
            let excess = requested - effectiveMaximumZoom
            let resistance = max(0.28, effectiveMaximumZoom * 0.30)
            return effectiveMaximumZoom + resistance * excess / (resistance + excess)
        }
        let minZ = effectiveMinimumZoom
        guard requested < minZ else { return requested }
        // Same diminishing resistance as dragging past a page boundary: the
        // whole sheet can compress a little, but cannot be zoomed out freely.
        let excess = minZ - requested
        let resistance = max(0.08, minZ * 0.28)
        return minZ - resistance * excess / (resistance + excess)
    }

    /// Inverse of rubberBandZoom for grabbing an already-elastic frame. Without
    /// this, starting a new pinch compresses the visible zoom a second time.
    func unRubberBandZoom(_ displayed: CGFloat) -> CGFloat {
        if displayed > effectiveMaximumZoom {
            let resistance = max(0.28, effectiveMaximumZoom * 0.30)
            let excess = min(displayed - effectiveMaximumZoom, resistance * 0.999)
            return effectiveMaximumZoom + resistance * excess / (resistance - excess)
        }
        let minZ = effectiveMinimumZoom
        if displayed < minZ {
            let resistance = max(0.08, minZ * 0.28)
            let excess = min(minZ - displayed, resistance * 0.999)
            return minZ - resistance * excess / (resistance - excess)
        }
        return displayed
    }

    func rubberBand(_ point: CGPoint) -> CGPoint {
        let docSize = documentLayout.contentSize
        func softened(_ value: CGFloat, limit: CGFloat) -> CGFloat {
            guard abs(value) > limit else { return value }
            let excess = abs(value) - limit
            let resistance: CGFloat = 52
            return (value < 0 ? -1 : 1) * (limit + resistance * excess / (resistance + excess))
        }
        return CGPoint(x: softened(point.x, limit: panLimit(docSize.width, viewport: canvasRect.width)),
                       y: softened(point.y, limit: panLimit(docSize.height, viewport: canvasRect.height)))
    }

    func restingPanTarget(at settledZoom: CGFloat) -> CGPoint {
        let docSize = documentLayout.contentSize
        // The release destination is independent of transient pinch and of
        // the zoom's intermediate animation frames at the fit threshold.
        if docSize.width * settledZoom <= canvasRect.width &&
           docSize.height * settledZoom <= canvasRect.height { return .zero }
        let x = docSize.width * settledZoom / 2
        let y = docSize.height * settledZoom / 2
        return CGPoint(x: min(x, max(-x, pan.x)), y: min(y, max(-y, pan.y)))
    }

    func anchoredPan(at settledZoom: CGFloat) -> CGPoint? {
        guard let screen = springAnchorScreen, let page = springAnchorPage else { return nil }
        let desired = CGPoint(x: screen.x - canvasRect.midX - page.x * settledZoom,
                              y: screen.y - canvasRect.midY - page.y * settledZoom)
        // V106 (#14): Clamp pan against full multi-page document width across mixed page sizes!
        let docSize = documentLayout.contentSize
        let limitX = panLimit(docSize.width, viewport: canvasRect.width)
        let limitY = panLimit(pageSize.height, viewport: canvasRect.height)
        return CGPoint(x: min(limitX, max(-limitX, desired.x)),
                       y: min(limitY, max(-limitY, desired.y)))
    }

    func startSpring() {
        guard fingerScrollView.superview == nil else { return }
        let targetZoom = min(effectiveMaximumZoom, max(effectiveMinimumZoom, zoom))
        springFreezePanTarget = abs(targetZoom - zoom) > 0.0003
        if springFreezePanTarget {
            // Keep the point under the fingers fixed while the zoom settles.
            // UIScrollView does the same; using the old pan as the target made
            // the sheet jump to an unrelated place on release.
            let center = recognizerPinching ? recognizerPinchCenter :
                (lastPinchCenter ?? CGPoint(x: canvasRect.midX, y: canvasRect.midY))
            springAnchorScreen = center
            springAnchorPage = CGPoint(x: (center.x - canvasRect.midX - pan.x) / zoom,
                                       y: (center.y - canvasRect.midY - pan.y) / zoom)
            springPanTarget = anchoredPan(at: targetZoom) ?? restingPanTarget(at: targetZoom)
        } else {
            springAnchorScreen = nil
            springAnchorPage = nil
            springPanTarget = restingPanTarget(at: targetZoom)
        }
        let target = springPanTarget
        guard abs(targetZoom - zoom) > 0.0003 ||
              hypot(target.x - pan.x, target.y - pan.y) > 0.25 ||
              hypot(panVelocity.x, panVelocity.y) > 35 else {
            zoom = targetZoom
            pan = target
            rebuildInkLayersIfNeeded(includeStrokeCount: false)
            updateLaserVisibleRegion()
            invalidateInk(bounds)
            return
        }
        spring?.invalidate()
        springLastTimestamp = 0
        spring = CADisplayLink(target: self, selector: #selector(springStep))
        spring?.preferredFramesPerSecond = 60
        spring?.add(to: .main, forMode: .common)
    }

    func stopSpring() {
        spring?.invalidate()
        spring = nil
        panVelocity = .zero
        cancelInkTileBake()
    }

    @objc func springStep() {
        guard fingerScrollView.superview == nil else { stopSpring(); return }
        // UIScrollView's normal deceleration is a per-millisecond exponential
        // decay (about 0.998/ms). Integrate it with the real frame delta so
        // inertia feels the same at 60 and 120 Hz instead of stopping early.
        let now = spring?.timestamp ?? CACurrentMediaTime()
        let dt: CFTimeInterval
        if springLastTimestamp == 0 {
            dt = 1.0 / 60.0
        } else {
            let elapsed = now - springLastTimestamp
            dt = min(1.0 / 30.0, max(1.0 / 240.0, elapsed))
        }
        springLastTimestamp = now
        let targetZoom = min(effectiveMaximumZoom, max(effectiveMinimumZoom, zoom))
        zoom += (targetZoom - zoom) * 0.12
        let target: CGPoint
        if springFreezePanTarget, let anchored = anchoredPan(at: zoom) {
            // Follow the pinch anchor during the zoom animation instead of
            // interpolating two unrelated offsets. No visible position jump.
            springPanTarget = anchored
            panVelocity = .zero
            pan.x += (anchored.x - pan.x) * 0.35
            pan.y += (anchored.y - pan.y) * 0.35
            target = anchored
        } else {
            if hypot(panVelocity.x, panVelocity.y) > 8 {
                pan = rubberBand(CGPoint(x: pan.x + panVelocity.x * CGFloat(dt),
                                         y: pan.y + panVelocity.y * CGFloat(dt)))
                let decay = CGFloat(pow(0.998, dt * 1000))
                panVelocity.x *= decay
                panVelocity.y *= decay
            } else { panVelocity = .zero }
            springPanTarget = restingPanTarget(at: targetZoom)
            pan.x += (springPanTarget.x - pan.x) * 0.12
            pan.y += (springPanTarget.y - pan.y) * 0.12
            target = springPanTarget
        }
        if abs(targetZoom - zoom) < 0.0003 &&
           hypot(target.x - pan.x, target.y - pan.y) < 0.25 &&
           hypot(panVelocity.x, panVelocity.y) < 8 {
            zoom = targetZoom
            pan = target
            stopSpring()
            rebuildInkLayersIfNeeded(includeStrokeCount: false)
            updatePencilKitSurfaceGeometry()
        }
        updateLaserVisibleRegion()
        invalidateInk(bounds)
        if hoverActive { updateHoverCursor(updateLaser: false) }
        updateSelectionOverlay()
    }

    @objc func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        hoverExpiry?.invalidate()
        switch recognizer.state {
        case .began, .changed:
            // Fresh airborne tracking recovers even if UIKit never forwarded
            // touchesEnded for a window-dismissal tap. Contact never revives it.
            guard recognizer.altitudeAngle > 0 else { return }
            AppSettingsStore.shared.recordApplePencilInputIfNeeded()
            guard activePencil == nil,
                  activeFormsTouch == nil,
                  activeTableDrawTouch == nil,
                  activeStickyNoteDrawTouch == nil,
                  lassoTouch == nil,
                  transformTouch == nil,
                  laserTouch == nil else { return }
            if suppressHoverUntilLift {
                // A fresh .changed is only valid AFTER a real Pencil lift,
                // never while the dismissal tap is still held down.
                let airborne = recognizer.location(in: self)
                let movedAway = hypot(airborne.x - dismissedHoverPoint.x,
                                      airborne.y - dismissedHoverPoint.y) > 20
                guard windowDismissalLiftObserved && !shadowContact && movedAway else { return }
                consumedWindowTouches.removeAll()
                suppressHoverUntilLift = false
                windowDismissalLiftObserved = false
            }
            if !shadowContact { pencilOnAccessory = false }
            if !hoverActive { hoverGrainSequence &+= 1 }
            hasSeenPencilHover = true
            suppressHoverUntilLift = false
            let hoverLoc = recognizer.location(in: self)
            let now = CACurrentMediaTime()
            if let prevPt = lastAirborneHoverPoint, lastAirborneHoverTime > 0 {
                let dt = now - lastAirborneHoverTime
                if dt > 0.001 && dt < 0.25 {
                    let instantSpeed = hypot(hoverLoc.x - prevPt.x, hoverLoc.y - prevPt.y) / CGFloat(dt)
                    airborneHoverSpeedPtPerSec = airborneHoverSpeedPtPerSec * 0.45 + instantSpeed * 0.55
                } else if dt >= 0.25 {
                    airborneHoverSpeedPtPerSec = 0
                }
            } else {
                airborneHoverSpeedPtPerSec = 0
            }
            lastAirborneHoverPoint = hoverLoc
            lastAirborneHoverTime = now
            pencilPosition = hoverLoc
            pencilIntentUntil = now + 0.7
            hoverActive = true
            // V110 (#1): Proactively focus whichever page the Apple Pencil hovers over so the
            // page is already live & ready before the tip even touches the glass!
            if pages.count > 1,
               !isZoomViewActive,
               !isReadOnlyMode,
               !hasActiveModalWindow,
               activePencil == nil,
               editingTextStrokeID == nil,
               selectedIDs.isEmpty,
               !ownedNavigationActive && !fingerScrollView.isDragging,
               !fingerScrollView.isDecelerating,
               !fingerScrollView.isZooming {
                _ = activatePageIfNeeded(at: pencilPosition, suppressBridgeOverlay: false)
            }
            hoverOverlay.location = hoverLoc
            hoverOverlay.azimuth = recognizer.azimuthAngle(in: self)
            hoverOverlay.altitude = recognizer.altitudeAngle
            // The contextual quarter-ring is fixed where Squeeze opened it.
            if #available(iOS 17.5, *) {
                currentNibRoll = recognizer.rollAngle
                if abs(recognizer.rollAngle) > 0.001 { observedPencilRoll = true }
            }
            updateHoverCursor()
        case .ended, .cancelled, .failed:
            hoverRevealWorkItem?.cancel()
            hoverRevealWorkItem = nil
            lastAirborneHoverPoint = nil
            lastAirborneHoverTime = 0
            airborneHoverSpeedPtPerSec = 0
            hoverActive = false
            pencilOnAccessory = false
            // A contact ending is not a fresh airborne hover pose. The next
            // .began/.changed hover event explicitly clears suppression.
            updateHoverCursor()
        default: break
        }
    }

    func suppressWindowHoverImmediately() {
        hoverOverlay.layer.removeAllAnimations()
        hoverOverlay.alpha = 0
        hoverOverlay.showShadow = false
        shadowTargetVisible = false
        previewOverlay.layer.removeAllAnimations()
        previewOverlay.alpha = 0
        previewTargetVisible = false
        laserOverlay.hover = nil
        laserOverlay.setNeedsDisplay()
        // V97 (#16): Clear selection handle hover enlargement immediately when Pencil leaves.
        if selectionOverlay.hoveredHandleIndex != nil ||
           selectionOverlay.hoveredPlusIndex != nil ||
           selectionOverlay.hoveredRotationHandle {
            selectionOverlay.hoveredHandleIndex = nil
            selectionOverlay.hoveredPlusIndex = nil
            selectionOverlay.hoveredRotationHandle = false
            selectionOverlay.setNeedsDisplay()
        }
        // Keep the last real Pencil pose. Never teleport its shadow to .zero.
    }

    func updateHoverCursor(updateLaser: Bool = true) {
        let position = hoverOverlay.location
        let previewPosition = activePencil != nil && tool == .eraser
            ? previewOverlay.location : position
        let overSqueezeBar = !squeezeRing.isHidden && squeezeRing.alpha > 0.01 &&
            squeezeRing.containsArcPoint(squeezeRing.convert(position, from: self), tolerance: 8)
        let overArrowheadBar = arrowheadBarPopover.map { !$0.isHidden && $0.frame.contains(position) } ?? false
        let overTimerBar = !timerBar.isHidden && timerBar.frame.contains(position)
        let overControls = (preparedPanelKind != nil && preparedPanel.frame.contains(position)) ||
            barContainer.frame.contains(position) ||
            (!floatingBar.isHidden && floatingBar.frame.contains(position)) ||
            historyBar.frame.contains(position) ||
            overTimerBar ||
            (openPopover != nil && popover.frame.contains(position)) ||
            (penPanel != nil && penBubble.frame.contains(position)) ||
            overArrowheadBar ||
            overSqueezeBar
        let modalOpen = hasActiveModalWindow
        let anyWindowOpen = modalOpen || penPanel != nil || openPopover != nil || preparedPanelKind != nil ||
            arrowheadBarPopover != nil
        let suppressPreview = isReadOnlyMode || isSqueezeMoveDragging || suppressHoverUntilLift || anyWindowOpen || draggingFloating ||
            pencilOnAccessory || overControls || (shadowContact && activePencil == nil)
        // V97 (#16) & V100 (#12): Instant non-animated hover enlargement of Resize, Edit Points, "+", Rotation, and Table Resize controls.
        var newHoveredHandle: Int? = nil
        var newHoveredPlus: Int? = nil
        var newHoveredRotate = false
        var newHoveredTableBoxHandle: Int? = nil
        var newHoveredTableDot: Int? = nil
        var newHoveredTableAddCol = false
        var newHoveredTableAddRow = false
        if hoverActive && activePencil == nil && !overControls && !anyWindowOpen &&
           !selectedIDs.isEmpty && !selectionOverlay.isHidden && !selectionOverlay.manipulating {
            if selectionOverlay.tableMode, let tableStroke = selectedTableStroke, let td = tableStroke.tableData {
                switch hitTableResizeControl(at: position, for: td, reach: 17) {
                case .addColumn: newHoveredTableAddCol = true
                case .addRow: newHoveredTableAddRow = true
                case .dividerDot(let dotIdx): newHoveredTableDot = dotIdx
                case .boxHandle(let handleIdx): newHoveredTableBoxHandle = handleIdx
                case .none: break
                }
            } else if let rotPt = selectionOverlay.rotationHandle(),
               hypot(rotPt.x - position.x, rotPt.y - position.y) < 22 {
                newHoveredRotate = true
            } else {
                let handles: [CGPoint]
                let visibleIndices: [Int]
                if selectionResize {
                    handles = selectionOverlay.resizeHandles()
                    visibleIndices = selectionOverlay.visibleResizeHandleIndices()
                } else {
                    handles = selectionOverlay.shapeHandles.map { selectionOverlay.screen($0) }
                    visibleIndices = Array(handles.indices)
                }
                var bestDist: CGFloat = 18
                for idx in visibleIndices where handles.indices.contains(idx) {
                    let d = hypot(handles[idx].x - position.x, handles[idx].y - position.y)
                    if d < bestDist {
                        bestDist = d
                        newHoveredHandle = idx
                    }
                }
                if newHoveredHandle == nil && selectionOverlay.dynamicCurveMode {
                    var bestPlusDist: CGFloat = 16
                    for (k, ptNorm) in selectionOverlay.dynamicPlusHandles.enumerated() {
                        let sPt = selectionOverlay.screen(ptNorm)
                        let d = hypot(sPt.x - position.x, sPt.y - position.y)
                        if d < bestPlusDist {
                            bestPlusDist = d
                            newHoveredPlus = k
                        }
                    }
                }
            }
        }
        if selectionOverlay.hoveredHandleIndex != newHoveredHandle ||
           selectionOverlay.hoveredPlusIndex != newHoveredPlus ||
           selectionOverlay.hoveredRotationHandle != newHoveredRotate ||
           selectionOverlay.hoveredTableBoxHandleIndex != newHoveredTableBoxHandle ||
           selectionOverlay.hoveredTableDotIndex != newHoveredTableDot ||
           selectionOverlay.hoveredTableAddColumn != newHoveredTableAddCol ||
           selectionOverlay.hoveredTableAddRow != newHoveredTableAddRow {
            selectionOverlay.hoveredHandleIndex = newHoveredHandle
            selectionOverlay.hoveredPlusIndex = newHoveredPlus
            selectionOverlay.hoveredRotationHandle = newHoveredRotate
            selectionOverlay.hoveredTableBoxHandleIndex = newHoveredTableBoxHandle
            selectionOverlay.hoveredTableDotIndex = newHoveredTableDot
            selectionOverlay.hoveredTableAddColumn = newHoveredTableAddCol
            selectionOverlay.hoveredTableAddRow = newHoveredTableAddRow
            selectionOverlay.setNeedsDisplay()
        }
        laserOverlay.pointMode = laserPointMode
        if updateLaser { updateLaserVisibleRegion() }
        let laserBlocked = isReadOnlyMode || isSqueezeMoveDragging || suppressHoverUntilLift || anyWindowOpen || draggingFloating ||
            pencilOnAccessory || overSqueezeBar || !laserPositionIsAllowed(position)
        let newLaserHover: CGPoint? = !laserBlocked && preparedTool == .laser &&
            hoverActive && laserTouch == nil ? position : nil
        let laserNeedsRedraw = laserOverlay.hover != newLaserHover ||
            !laserOverlay.marks.isEmpty || laserOverlay.contact != nil
        laserOverlay.hover = newLaserHover
        // The mark opacity is independent of the live cursor and shadow.
        if laserNeedsRedraw { laserOverlay.setNeedsDisplay() }
        // V100 (#2): Show ballpoint-style hover dot in Forms tool for "Beides" (.mixed),
        // "Runde Linien" (.roundLines), and "Eckige Linien" (.angularLines)!
        let formsPrefs = FormsToolPreferences.shared
        let formsHoverDot = preparedTool == .forms &&
            (formsPrefs.selectedSubTool == .mixed ||
             formsPrefs.selectedSubTool == .roundLines ||
             formsPrefs.selectedSubTool == .angularLines)
        // V105 (#10a) / V107 (#4): While Zoom View Mode is active, Apple Pencil tool hover MUST
        // appear STRICTLY inside the lower writable Zoom Area — NEVER on the upper overview,
        // upper bar, lower bar, or palm rest!
        let zoomAreaRectInSelf: CGRect = isZoomViewActive && !zoomViewPanel.isHidden
            ? zoomViewPanel.zoomArea.convert(zoomViewPanel.zoomArea.bounds, to: self)
            : .null
        let inZoomArea = isZoomViewActive && !zoomAreaRectInSelf.isNull &&
            zoomAreaRectInSelf.contains(previewPosition) && tool != .drawShape
        let allowedPreviewSurface = isZoomViewActive
            ? (inZoomArea && !formsHoverDot)
            : containsPage(previewPosition)
        let fastStrokeElapsed = CACurrentMediaTime() - lastNonEraserPencilEndTime
        let fastAirborneMove = fastStrokeElapsed < 0.85 && airborneHoverSpeedPtPerSec > 90
        let inFastStrokeCooldown = (fastStrokeElapsed < 0.48 || fastAirborneMove) &&
            preparedTool == nil && tool != .lasso && tool != .eraser
        let anyCanvasDrawTouch = activePencil != nil || activeFormsTouch != nil ||
            activeTableDrawTouch != nil || activeStickyNoteDrawTouch != nil ||
            lassoTouch != nil || transformTouch != nil
        let showPreview = ((preparedTool == nil && tool != .lasso) || formsHoverDot) &&
            !suppressPreview && !inFastStrokeCooldown && allowedPreviewSurface &&
            (activePencil != nil && tool == .eraser || (hoverActive && !anyCanvasDrawTouch))
        if inFastStrokeCooldown && hoverActive && !suppressPreview && !anyCanvasDrawTouch && allowedPreviewSurface {
            if hoverRevealWorkItem == nil {
                let delay = max(0.05, 0.50 - fastStrokeElapsed)
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.hoverRevealWorkItem = nil
                    self.airborneHoverSpeedPtPerSec = 0
                    self.updateHoverCursor()
                }
                hoverRevealWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        } else if !inFastStrokeCooldown {
            hoverRevealWorkItem?.cancel()
            hoverRevealWorkItem = nil
        }
        if showPreview {
            previewOverlay.location = previewPosition
            // V119: the hover ring belongs to the sheet, so it uses the same presentation rect as
            // ink and Lasso (identical to the model values while nothing is animating).
            let hoverPaper = presentationAwarePageFrame()
            if inZoomArea {
                previewOverlay.paper = zoomAreaRectInSelf
                previewOverlay.fullPage = zoomAreaRectInSelf
            } else {
                previewOverlay.paper = hoverPaper.intersection(canvasRect)
                previewOverlay.fullPage = hoverPaper
            }
            if formsHoverDot {
                previewOverlay.tool = .fineliner
                previewOverlay.fountainNib = false
                previewOverlay.brushNib = false
                previewOverlay.markerRectangular = false
                previewOverlay.inkDiameter = max(1.0, hoverPaper.width * CGFloat(formsPrefs.widthMM) / max(1.0, InkGeometry.pageWidthMM))
                previewOverlay.inkColor = PenPalette.color(formsPrefs.colorHex)
                previewOverlay.eraserOverdrawTables = []
                previewOverlay.isTouching = false
            } else {
                previewOverlay.tool = tool
                if inZoomArea {
                    let zoomFactor = zoomAreaEffectivePageWidth / max(1, pageFrame.width)
                    previewOverlay.inkDiameter = max(1.0, inkWidth * zoomFactor)
                } else {
                    previewOverlay.inkDiameter = inkWidth
                }
                let mainOptions = penSettings.options(.main)
                // V99 (#6): Dashed/dotted Fountain & Brush behave as Fineliner (round hover dot).
                let mainIsDashedOrDotted = mainOptions.patterns[mainOptions.activeSize] != .solid
                previewOverlay.fountainNib = tool == .fineliner && mainOptions.activeKind == "fountain" && !mainIsDashedOrDotted
                previewOverlay.brushNib = tool == .fineliner && mainOptions.activeKind == "brush" && !mainIsDashedOrDotted
                previewOverlay.brushPressure = mainOptions.subtype.pressure
                previewOverlay.brushForce = brushHoverForce
                previewOverlay.fountainRounding = mainOptions.subtype.rounding
                previewOverlay.fountainPressure = mainOptions.subtype.pressure
                previewOverlay.fountainForce = fountainHoverForce
                previewOverlay.fountainRoll = mainOptions.subtype.fountainRotation ? -currentNibRoll : 0
                previewOverlay.fountainSharpness = mainOptions.subtype.sharpness
                previewOverlay.pencilAltitude = hoverOverlay.altitude
                previewOverlay.pencilAzimuth = hoverOverlay.azimuth
                let pencilOptions = penSettings.options(.pencil)
                previewOverlay.pencilPressureEnabled = pencilOptions.pencilPressure
                previewOverlay.pencilTiltEnabled = pencilOptions.pencilTilt
                previewOverlay.grainSeed = UInt64(bitPattern: Int64(hoverGrainSequence))
                previewOverlay.grainZoom = zoom
                previewOverlay.markerRectangular = tool == .highlighter &&
                    penSettings.options(.marker).activeKind == "rounded"
                let rotationFamily: PenFamily = tool == .tape ? .tape : .marker
                let rotateNib: Bool = penSettings.options(rotationFamily).reactToRotation
                let baseRoll: CGFloat = previewOverlay.markerRectangular ? .pi / 2 : 0
                previewOverlay.nibRoll = (rotateNib ? -currentNibRoll : 0) + baseRoll
                let palette = penSettings.options(activePenFamily)
                let selectedHex = palette.colors[palette.activeColor]
                previewOverlay.inkColor = PenPalette.color(selectedHex)
                previewOverlay.eraserDiameter = 2 * eraserRadius
                // V85 (#17): Never visually clip or occlude the eraser around Sticky
                // Note edges; eraseAtPoints still preserves strict note/paper scoping!
                previewOverlay.eraserNoteClip = nil
                previewOverlay.eraserOcclusions = []
                // V101 (#6g): Eraser circle ALWAYS renders cleanly OVER table lines!
                previewOverlay.eraserOverdrawTables = []
                previewOverlay.isTouching = activePencil != nil && tool == .eraser
            }
            previewOverlay.setNeedsDisplay()
        }
        // Keep the last drawn preview in place while fading OUT, EXCEPT when actively
        // drawing/suppressing or during rapid consecutive strokes where any fade-out leaks!
        if ((suppressPreview || inFastStrokeCooldown || (isZoomViewActive && !inZoomArea) || anyCanvasDrawTouch) && !showPreview) {
            previewOverlay.layer.removeAllAnimations()
            previewOverlay.alpha = 0
            previewTargetVisible = false
        } else if previewTargetVisible != showPreview {
            previewTargetVisible = showPreview
            UIView.animate(withDuration: showPreview ? 0.28 : 0.40,
                           delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.previewOverlay.alpha = showPreview ? 1 : 0
            }
        }

        let toolbarPoint = bar2ScrollView.convert(position, from: self)
        let inBar2Viewport = !isBar2CompactScroll || bar2ScrollView.bounds.contains(toolbarPoint)
        let allowBarHover = hoverActive && activePencil == nil && !modalOpen && inBar2Viewport
        let lassoHovered = allowBarHover && lassoButton.frame.contains(toolbarPoint)
        let penHovered = allowBarHover && penButton.frame.contains(toolbarPoint)
        let eraserHovered = allowBarHover && eraserButton.frame.contains(toolbarPoint)
        let enteringTool = lassoHovered && !lassoButton.isPencilHovered ||
                           penHovered && !penButton.isPencilHovered ||
                           eraserHovered && !eraserButton.isPencilHovered
        lassoButton.isPencilHovered = lassoHovered
        for (_, button) in preparedButtons {
            button.isPencilHovered = allowBarHover &&
                button.convert(button.bounds, to: self).contains(position)
        }
        for (kind, button) in bar2UtilityButtons {
            let isActiveWhiteTile = (kind == .timer && isTimerBarVisible) ||
                (kind == .ruler && isRulerVisible) ||
                (kind == .zoomView && isZoomViewActive)
            // V101 (#8 & #13) & V105 (#4): Suppress gray hover highlight on active white Bar 2
            // utility tiles, and NEVER emit hover haptics on Bar 2 buttons!
            let nowHovered = allowBarHover && !isActiveWhiteTile &&
                button.convert(button.bounds, to: self).contains(position)
            button.isPencilHovered = nowHovered
        }
        penButton.isPencilHovered = penHovered
        eraserButton.isPencilHovered = eraserHovered
        let historyPoint = historyBar.convert(position, from: self)
        undoButton.isPencilHovered = activePencil == nil && hoverActive && !shadowContact &&
            undoButton.frame.contains(historyPoint)
        redoButton.isPencilHovered = activePencil == nil && hoverActive && !shadowContact &&
            redoButton.frame.contains(historyPoint)
        let accessoryPoint = floatingBar.convert(position, from: self)
        modeButton.isPencilHovered = hoverActive && !shadowContact &&
            !modeButton.isHidden && modeButton.frame.contains(accessoryPoint)
        controlsButton.isPencilHovered = hoverActive && !shadowContact &&
            !controlsButton.isHidden && controlsButton.frame.contains(accessoryPoint)
        for button in sizeButtons {
            button.isPencilHovered = hoverActive && !shadowContact &&
                !button.isHidden && button.frame.contains(accessoryPoint)
        }
        for choice in modeChoices {
            let choicePoint = choice.convert(position, from: self)
            choice.isPencilHovered = openPopover == .modes && hoverActive && !shadowContact &&
                choice.bounds.contains(choicePoint)
        }
        for choice in lassoModeChoices {
            let choicePoint = choice.convert(position, from: self)
            choice.isPencilHovered = openPopover == .lasso && hoverActive && !shadowContact &&
                choice.bounds.contains(choicePoint)
        }
        let extraRows: [(UIView, PopoverKind)] = extraEraserRows.map { ($0, .controls) } +
            extraLassoRows.map { ($0, .lasso) }
        for (row, kind) in [(filterHoverRow, PopoverKind.controls),
                            (autoHoverRow, .controls),
                            (lassoFilterHoverRow, .lasso),
                            (noteLassoRow, .lasso),
                            (imageLassoRow, .lasso),
                            (textLassoRow, .lasso)] + extraRows {
            let point = row.convert(position, from: self)
            let hovered = openPopover == kind && hoverActive && !shadowContact &&
                row.bounds.contains(point)
            let alpha: CGFloat = hovered ? 1 : 0
            if row.alpha != alpha {
                UIView.animate(withDuration: 0.12, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    row.alpha = alpha
                }
            }
        }
        for (button, kind) in [(clearPageButton, PopoverKind.controls),
                               (resetEraserButton, .controls),
                               (lassoResetButton, .lasso)] {
            let point = button.convert(position, from: self)
            button.isPencilHovered = openPopover == kind && hoverActive && !shadowContact &&
                button.bounds.contains(point)
        }
        let toolbarHoverAllowed = hoverActive && !shadowContact && !isAnyToolbarScrolling
        for button in bar2Left + bar2Right + [homeButton] {
            let point = button.convert(position, from: self)
            button.isPencilHovered = toolbarHoverAllowed && button.bounds.contains(point)
        }
        penDock.hover(at: penDock.convert(position, from: self),
                      active: toolbarHoverAllowed && !penDock.isHidden)
        noteDock.hover(at: noteDock.convert(position, from: self),
                       active: hoverActive && !shadowContact && !noteDock.isHidden)
        textDock.hover(at: textDock.convert(position, from: self),
                       active: hoverActive && !shadowContact && !textDock.isHidden)
        formsDock.hover(at: formsDock.convert(position, from: self),
                        active: hoverActive && !shadowContact && !formsDock.isHidden)
        if !squeezeRing.isHidden && !isSqueezeMoveDragging {
            squeezeRing.updateHover(at: squeezeRing.convert(position, from: self),
                                    active: hoverActive && !shadowContact)
        }
        for button in selectionBar.buttons.map({ $0.1 }) {
            let point = button.convert(position, from: self)
            button.isPencilHovered = hoverActive && !button.isHidden &&
                !selectionBar.isHidden && button.bounds.contains(point)
        }
        if enteringTool, #available(iOS 17.5, *) { canvasFeedback.prepare() }

        // Do not gate the shadow on a NONZERO roll: a perfectly upright
        // Pencil Pro reports zero roll and otherwise loses its shadow forever.
        let showShadow = !suppressHoverUntilLift &&
            (hoverActive || activePencil != nil || shadowContact)
        if showShadow {
            hoverOverlay.showShadow = true
            hoverOverlay.setNeedsDisplay()
        }
        if shadowTargetVisible != showShadow {
            shadowTargetVisible = showShadow
            UIView.animate(withDuration: showShadow ? 0.32 : 0.46,
                           delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.hoverOverlay.alpha = showShadow ? 1 : 0
            } completion: { finished in
                if finished && !showShadow && !self.shadowTargetVisible {
                    self.hoverOverlay.showShadow = false
                    self.hoverOverlay.setNeedsDisplay()
                }
            }
        }
    }
}
