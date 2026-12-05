import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VisionKit
#if canImport(ImagePlayground)
import ImagePlayground
#endif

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
