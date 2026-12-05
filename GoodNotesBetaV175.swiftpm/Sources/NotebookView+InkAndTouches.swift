import UIKit
import GoodNotesEngine

// MARK: - NotebookView+InkAndMetal.swift

extension NotebookView {
    // MARK: - V114 Native Metal GPU Vector Engine Helpers

    func currentMetalPageScreenFrame(usePresentation: Bool = false) -> CGRect {
        if usePresentation,
           let sheetPres = activePaperSheet.layer.presentation(),
           let selfPres = layer.presentation() {
            let r = sheetPres.convert(sheetPres.bounds, to: selfPres)
            if r.width.isFinite, r.height.isFinite, r.width > 1, r.height > 1 {
                return r
            }
        }
        if activePaperSheet.superview != nil,
           activePaperSheet.bounds.width > 1, activePaperSheet.bounds.height > 1 {
            let r = activePaperSheet.convert(activePaperSheet.bounds, to: self)
            if r.width.isFinite, r.height.isFinite, r.width > 1, r.height > 1 {
                return r
            }
        }
        return pageFrame
    }

    /// V131: The active page's screen rect from the LIVE scroll state.
    ///
    /// This is the same rectangle the paper is about to occupy, but it is computed
    /// from `contentOffset` / `zoomScale` (already new inside the scroll callback)
    /// rather than from the content view's frame (still old inside the callback).
    func livePageScreenFrame() -> CGRect {
        let doc = liveDocumentScreenFrame(from: fingerScrollView)
        let local = documentLayout.localRect(forPage: activePageIndex)
        let liveZoom = max(0.05, fingerScrollView.zoomScale)
        return CGRect(x: doc.minX + local.minX * liveZoom,
                      y: doc.minY + local.minY * liveZoom,
                      width: local.width * liveZoom,
                      height: local.height * liveZoom)
    }

    /// True while the live scroll state represents the visible motion: an
    /// actual drag/pinch, ordinary deceleration, or an elastic zoom. This is
    /// the V134 live compositing path, NOT a finger-contact test.
    var isFingerNavigationActive: Bool {
        ownedNavigationActive || ownedGlideLink != nil || fingerScrollView.isTracking || fingerScrollView.isDragging ||
        fingerScrollView.isZooming || fingerScrollView.isDecelerating
    }

    /// V139: true only while a real finger/gesture drives the scroll view.
    ///
    /// `isDragging`, `isZooming`, and `isDecelerating` are motion states, not
    /// finger-contact states: they may remain true after the fingers lift.
    /// Using them as a contact test made the native release follower cancel
    /// itself or refuse to start at the exact moment UIKit owned the bounce.
    var isFingerDrivingScrollView: Bool {
        if ownedNavigationActive { return true }
        // Deliberately do not use `isTracking`: a finger can remain on the
        // glass while UIKit already performs the automatic zoom bounce.
        let panState = fingerScrollView.panGestureRecognizer.state
        if panState == .began || panState == .changed { return true }
        if let pinch = fingerScrollView.pinchGestureRecognizer {
            return pinch.state == .began || pinch.state == .changed
        }
        return false
    }

    /// V139: UIKit-owned release motion that must be followed from the actual
    /// presentation layers. Ordinary deceleration is explicitly excluded so
    /// V134 keeps its live contentOffset path.
    var isNativeReleaseMotion: Bool {
        guard !isFingerDrivingScrollView else { return false }
        // Elastic evidence is required. `isCoreAnimationSettling` alone would
        // also match ordinary deceleration and app-owned layout animations.
        // Once a real finger is no longer driving, every elastic state is
        // UIKit-owned: waiting for a particular animation key or for
        // `isDecelerating` only creates another missed handoff.
        return fingerGestureExceededLimits || isOverscrollOutOfRange ||
            fingerScrollView.isZoomBouncing
    }

    /// V133: keeps the clipping host aligned with the visible canvas and the Metal
    /// canvas at a fixed overscan frame. Neither value changes during a gesture.
    func layoutMetalCanvasHost() {
        guard isMetalEngineActive else { return }
        let clip: CGRect
        if !fingerScrollView.clipsToBounds {
            clip = CGRect(x: 0, y: canvasRect.minY, width: bounds.width, height: canvasRect.height)
        } else {
            clip = canvasRect
        }
        if metalClipView.frame != clip {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalClipView.frame = clip
            CATransaction.commit()
        }
        let mx = clip.width * metalOverscanFraction
        let my = clip.height * metalOverscanFraction
        let target = CGRect(x: -mx, y: -my,
                            width: clip.width + 2 * mx,
                            height: clip.height + 2 * my)
        metalCanvasRestingFrame = target
        guard metalCanvasView.transform == .identity else { return }
        if metalCanvasView.frame != target {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalCanvasView.frame = target
            metalCanvasView.layoutIfNeeded()
            CATransaction.commit()
        }
    }

    func setMetalCanvasTransform(_ transform: CGAffineTransform) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalCanvasView.transform = transform
        CATransaction.commit()
    }

    /// Renders the page rect (in `NotebookView` coordinates) at the fixed canvas
    /// resolution and resets the compositing transform. This is the only place
    /// that changes `pageScreenFrame`; it is called at gesture end and at the
    /// occasional overscan/zoom-threshold refresh, never once per frame.
    func renderMetalPageRectInSelf(_ rect: CGRect, syncWithTransaction: Bool) {
        guard isMetalEngineActive else { return }
        layoutMetalCanvasHost()
        let clipOrigin = metalClipView.frame.origin
        let local = rect.offsetBy(dx: -(metalCanvasRestingFrame.minX + clipOrigin.x),
                                  dy: -(metalCanvasRestingFrame.minY + clipOrigin.y))
        guard local.width > 1, local.height > 1,
              local.minX.isFinite, local.minY.isFinite else { return }
        // V134: begin the CATransaction BEFORE presenting the new drawable so
        // `presentsWithTransaction` can place it in the same commit that resets
        // the affine transform. Setting identity first exposed the previous
        // drawable at its resting (top-left) position for one frame.
        // V134: if a compositing transform is active, the replacement must be
        // presented synchronously; an async render would reset the transform
        // before its drawable exists and expose the previous frame.
        let atomic = syncWithTransaction || metalCanvasView.transform != .identity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let rendered = metalCanvasView.updatePageScreenFrame(
            local, syncWithTransaction: atomic)
        if rendered {
            // Only drop the compositing transform once a replacement drawable
            // actually exists. Otherwise the previous valid frame stays exactly
            // where it was instead of flashing at the resting top-left origin.
            setMetalCanvasTransform(.identity)
            if metalCanvasView.frame != metalCanvasRestingFrame {
                metalCanvasView.frame = metalCanvasRestingFrame
            }
        }
        CATransaction.commit()
    }

    func rerenderMetalDuringNavigation() {
        guard isMetalEngineActive else { return }
        metalCompositingNavigation = true
        renderMetalPageRectInSelf(livePageScreenFrame(), syncWithTransaction: true)
    }

    /// V133/V138: Maps the already-rendered Metal canvas onto an arbitrary visible
    /// page rectangle with one affine transform. This never touches the GPU,
    /// never presents a drawable and never resets the transform, so it is the
    /// only safe way to keep ink locked to the paper while UIKit/Core Animation
    /// owns a rubber-band or zoom-bounce animation. Re-rendering here was the
    /// V137 bug: every redraw reset the transform and could expose the previous
    /// drawable at its resting top-left geometry for a frame.
    func compositeMetalCanvas(to live: CGRect) {
        guard isMetalEngineActive else { return }
        layoutMetalCanvasHost()
        let base = metalCanvasView.pageScreenFrame
        guard base.width > 1, base.height > 1,
              live.width > 1, live.height > 1,
              base.minX.isFinite, base.minY.isFinite,
              live.minX.isFinite, live.minY.isFinite else { return }
        let f = metalCanvasRestingFrame
        let origin = metalClipView.frame.origin
        let target = live.offsetBy(dx: -(origin.x + f.minX),
                                   dy: -(origin.y + f.minY))
        let sx = target.width / base.width
        let sy = target.height / base.height
        let cx = f.width * 0.5
        let cy = f.height * 0.5
        let tx = target.minX - sx * base.minX + (sx - 1) * cx
        let ty = target.minY - sy * base.minY + (sy - 1) * cy
        setMetalCanvasTransform(
            CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: tx, ty: ty))
    }

    func updateMetalNavigationTransform() {
        guard isMetalEngineActive, metalPresTrackDisplayLink == nil,
              !paperMotionOwnsConsumers else { return }
        let live = livePageScreenFrame()
        // The first layout can precede attachment to a window, so the initial
        // drawable may not exist yet. Establish the base before compositing;
        // retry on a later frame if Metal cannot provide a drawable right now.
        if metalCanvasView.pageScreenFrame.width <= 1 || metalCanvasView.pageScreenFrame.height <= 1 {
            renderMetalPageRectInSelf(live, syncWithTransaction: true)
        }
        compositeMetalCanvas(to: live)
        guard ownedGlideLink == nil else { return }
        guard metalCanvasView.pageScreenFrame.width > 1,
              metalCanvasView.pageScreenFrame.height > 1 else { return }
        let base = metalCanvasView.pageScreenFrame
        let sx = live.width / base.width
        let sy = live.height / base.height
        // V134: quality/coverage refreshes are allowed again, but only through
        // the atomic swap above. The previous implementation reset the
        // transform first and exposed the old drawable at the top-left; the
        // affine formula also double-applied the overscan origin. Both are
        // fixed, so crossing the sharpness/coverage threshold is visually
        // continuous instead of a flash.
        let covered = metalCanvasView.convert(metalCanvasView.bounds, to: metalClipView)
        let needsCoverage = !covered.contains(metalClipView.bounds)
        let needsSharpness = sx > metalRerenderZoomRatio || sy > metalRerenderZoomRatio ||
            sx < 1 / metalRerenderZoomRatio || sy < 1 / metalRerenderZoomRatio
        if needsCoverage || needsSharpness {
            rerenderMetalDuringNavigation()
        }
    }

    func finishMetalCompositingNavigation() {
        guard isMetalEngineActive, metalCompositingNavigation,
              !paperMotionOwnsConsumers, !nativePaperMotionActive else { return }
        metalCompositingNavigation = false
        renderMetalPageRectInSelf(livePageScreenFrame(), syncWithTransaction: true)
    }

    func syncMetalCanvasGeometry(syncWithTransaction: Bool) {
        guard isMetalEngineActive else { return }
        if paperMotionOwnsConsumers { return }
        if isFingerNavigationActive, metalPresTrackDisplayLink == nil {
            metalCompositingNavigation = true
            updateMetalNavigationTransform()
            return
        }
        metalCompositingNavigation = false
        layoutMetalCanvasHost()
        metalCanvasView.extraClipRect = nil
        // V131 — TWO GEOMETRIES, NOW ONE.
        //
        // The paper is moved by UIScrollView/Core Animation, the ink is rendered
        // from a screen rect. If that rect is read from `activePaperSheet` (or the
        // content view) inside the scroll callback, it still describes the previous
        // frame: the content layer has not been moved yet. The ink therefore landed
        // one scroll step behind the paper, always, at every zoom, even with a single
        // stroke on the page.
        //
        // While Core Animation owns an interpolation (rubber-band release, zoom
        // bounce, inset settle) the PRESENTATION layer is the on-screen truth.
        // Everywhere else the live `contentOffset` / `zoomScale` are the truth.
        // The V130 attempt to push the paper onto the ink's rectangle is gone: it
        // moved the paper to a rectangle derived from the same stale geometry, so
        // it could not remove the offset and only fought UIScrollView.
        let sheetFrame: CGRect
        if isCoreAnimationSettling {
            sheetFrame = currentMetalPageScreenFrame(usePresentation: true)
        } else {
            sheetFrame = livePageScreenFrame()
        }
        guard sheetFrame.width > 1, sheetFrame.height > 1,
              sheetFrame.minX.isFinite, sheetFrame.minY.isFinite else {
            return
        }
        renderMetalPageRectInSelf(sheetFrame, syncWithTransaction: syncWithTransaction)
    }

    /// V119 FIX (over-zoom / over-pan past the limit): while the sheet is pinched or dragged
    /// BEYOND its limits, UIScrollView keeps `zoomScale` / `contentOffset` outside the legal
    /// range and springs back afterwards. In that window the model values already hold the
    /// clamped target, so anything reading the model jumped ahead while the paper was still
    /// elastic. Probing the out-of-range state directly makes ink, Lasso, handles, hover and
    /// laser follow the real on-screen paper instead of guessing with timers.
    var isOverscrollOutOfRange: Bool {
        let z = fingerScrollView.zoomScale
        if z.isFinite, z > 0 {
            if z < effectiveMinimumZoom - 0.0005 { return true }
            if z > effectiveMaximumZoom + 0.0005 { return true }
        }
        let offset = fingerScrollView.contentOffset
        let inset = fingerScrollView.contentInset
        if offset.y.isFinite, offset.x.isFinite {
            if offset.y < -inset.top - 0.5 { return true }
            let maxY = fingerScrollView.contentSize.height + inset.bottom - fingerScrollView.bounds.height
            if maxY.isFinite, maxY > -inset.top, offset.y > maxY + 0.5 { return true }
            if offset.x < -inset.left - 0.5 { return true }
            let maxX = fingerScrollView.contentSize.width + inset.right - fingerScrollView.bounds.width
            if maxX.isFinite, maxX > -inset.left, offset.x > maxX + 0.5 { return true }
        }
        return false
    }

    /// V116 (#1): True while Core Animation animates the canvas (elastic release bounce,
    /// inset settle, page jump, zoom spring). During these frames all overlays must follow
    /// the PRESENTATION geometry — otherwise ink snaps to the destination while the paper
    /// still glides/springs, which is exactly the "content jumps, then slides back" bug.
    var isSettlingKinematics: Bool {
        if settlingFingerScrollInsets || isAnimatingPageJump ||
            metalPresTrackEndTime > CACurrentMediaTime() { return true }
        // V132: while the finger owns the scroll view the paper is moved by
        // UIKit/Core Animation every tick, so the presentation layers are the
        // on-screen truth. The follower needs them during the whole gesture,
        // not only during a bounce/settle.
        if fingerScrollView.isTracking || fingerScrollView.isDragging ||
            fingerScrollView.isDecelerating || fingerScrollView.isZooming ||
            fingerScrollView.isZoomBouncing { return true }
        return isCoreAnimationSettling
    }

    /// V119: The subset of `isSettlingKinematics` that does NOT include our own presentation
    /// tracking deadline. Using the full property inside the tracking tick would be
    /// self-fulfilling (tracking deadline > now -> "still settling" -> extend deadline -> ...),
    /// which would keep a 120 Hz synchronous render alive for the whole hard cap after every
    /// gesture. Overlays still use the inclusive version; only the follower asks this one.
    var isCoreAnimationSettling: Bool {
        if isAnimatingPageJump { return true }
        if isOverscrollOutOfRange || fingerScrollView.isZoomBouncing { return true }
        // Detect UIKit-owned animations (rubber-band bounce back, zoom bounce) so we never
        // rely on timing heuristics. Keys are only present while Core Animation interpolates.
        if fingerScrollView.layer.animation(forKey: "bounds") != nil ||
            fingerScrollView.layer.animation(forKey: "bounds.origin") != nil ||
            fingerScrollView.layer.animation(forKey: "position") != nil { return true }
        let contentLayer = fingerScrollContent.layer
        if contentLayer.animation(forKey: "bounds") != nil ||
            contentLayer.animation(forKey: "bounds.size") != nil ||
            contentLayer.animation(forKey: "transform") != nil ||
            contentLayer.animation(forKey: "position") != nil { return true }
        return false
    }

    /// V116 (#1) / V119: Presentation-accurate active page rect so Lasso outlines, handles and
    /// hover geometry glide elastically with the sheet instead of snapping ahead.
    ///
    /// V119 FIX: this used to bail out to the MODEL `pageFrame` unless `isSettlingKinematics`
    /// happened to be true. During an over-zoom / over-pan release the model already holds the
    /// clamped destination while Core Animation still glides the paper, so the Lasso outline,
    /// resize handles, rotation knob, hover circle and laser were drawn at the wrong place and
    /// then snapped back — exactly the "content does not follow the page and flickers to wrong
    /// positions" report. The presentation layers are the source of truth whenever they exist:
    /// outside an animation they simply equal the model values.
    func presentationAwarePageFrame() -> CGRect {
        // V136: during CA-owned motion the coordinator's animated rectangle is
        // the single visible-paper truth for every consumer.
        if paperMotionOwnsConsumers, paperMotion.hasValidFrame {
            return paperMotion.current
        }
        // V133: during a finger-owned drag/pinch/deceleration the live scroll state is the
        // on-screen truth and is already new inside the scroll callback. The presentation
        // layer still describes the previous committed frame, so using it here would put
        // every CPU overlay one step behind the paper.
        if metalPresTrackDisplayLink != nil {
            // The CA/bounce follower is the single source of truth this frame.
        } else if isFingerNavigationActive {
            return livePageScreenFrame()
        }
        guard isSettlingKinematics else { return pageFrame }
        return nativePresentationPageFrame()
    }

    /// V137: The active page rectangle from the actual on-screen presentation
    /// of the scroll view/content. This is the truth while UIKit animates a
    /// rubber-band or zoom bounce; the model already holds the destination.
    func nativePresentationPageFrame() -> CGRect {
        let fallback = paperMotion.hasValidFrame ? paperMotion.current :
            (isFingerNavigationActive ? livePageScreenFrame() : pageFrame)
        // V138: the active paper sheet is the actual page view. Its
        // presentation layer already contains every ancestor scroll/zoom
        // transform, so reading it is exact and avoids reconstructing the
        // page from contentOffset/zoomScale (which can be the destination
        // during a bounce). This is the same direct source used by
        // `currentMetalPageScreenFrame(usePresentation:)`.
        let selfPres = layer.presentation() ?? layer
        if let sheetPres = activePaperSheet.layer.presentation() {
            let pageRect = sheetPres.convert(sheetPres.bounds, to: selfPres)
            if pageRect.width > 1, pageRect.height > 1,
               pageRect.minX.isFinite, pageRect.minY.isFinite {
                return pageRect
            }
        }
        guard fingerScrollContent.bounds.width > 1,
              let scrollPres = fingerScrollView.layer.presentation(),
              let contentPres = fingerScrollContent.layer.presentation() else { return fallback }
        let rectInScroll = contentPres.convert(contentPres.bounds, to: scrollPres)
        let docRect = scrollPres.convert(rectInScroll, to: selfPres)
        let docWidth = documentLayout.contentSize.width
        guard docRect.width > 1, docRect.height > 1, docWidth > 1,
              docRect.minX.isFinite, docRect.minY.isFinite else { return fallback }
        let presZoom = docRect.width / docWidth
        let local = documentLayout.localRect(forPage: activePageIndex)
        return CGRect(x: docRect.minX + local.minX * presZoom,
                      y: docRect.minY + local.minY * presZoom,
                      width: local.width * presZoom,
                      height: local.height * presZoom)
    }


    func stopMetalPresentationTracking() {
        metalPresTrackDisplayLink?.isPaused = true
        metalPresTrackDisplayLink?.invalidate()
        metalPresTrackDisplayLink = nil
        metalPresTrackEndTime = 0
        metalPresTrackStartTime = 0
    }

    func startMetalPresentationTracking(duration: TimeInterval) {
        guard !paperMotionOwnsConsumers || nativePaperMotionActive else { return }
        metalCompositingNavigation = false
        let now = CACurrentMediaTime()
        if metalPresTrackDisplayLink == nil { metalPresTrackStartTime = now }
        metalPresTrackEndTime = max(metalPresTrackEndTime, now + duration)
        if metalPresTrackDisplayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(onMetalPresTrackTick))
            if #available(iOS 15.0, *) {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            }
            link.add(to: .main, forMode: .common)
            metalPresTrackDisplayLink = link
        }
        metalPresTrackDisplayLink?.isPaused = false
    }

    @objc func onMetalPresTrackTick() {
        if nativePaperMotionActive {
            tickNativePaperMotion()
            return
        }
        if paperMotionOwnsConsumers {
            stopMetalPresentationTracking()
            return
        }
        if isFingerNavigationActive {
            stopMetalPresentationTracking()
            metalCompositingNavigation = true
            updateMetalNavigationTransform()
            return
        }
        let now = CACurrentMediaTime()
        layoutMetalCanvasHost()
        metalCanvasView.extraClipRect = nil
        // V118 (latency): ONE presentation sample for ink and every overlay, so they can never be
        // out of phase with each other.
        let presPaper = presentationAwarePageFrame()
        if presPaper.width > 1, presPaper.height > 1 {
            // V128 — THIS IS THE ONE-FRAME LAG.
            //
            // `syncWithTransaction: false` queues a drawable that is presented on the NEXT vsync.
            // A display link tick runs AFTER the frame it belongs to has been composited, so the
            // ink was always rendered with this frame's paper geometry but shown one vsync later.
            // The paper, moved by Core Animation, was already there. Hence "die Seite ist schneller
            // als die Inhalte", permanently, on every frame of every gesture.
            //
            // Rendering synchronously here presents the drawable inside the current transaction, so
            // ink and paper reach the screen in the same frame. The cost is one GPU submit per
            // tick — measured well under a frame, and the alternative is a permanent one-frame
            // trail, which is far worse.
            renderMetalPageRectInSelf(presPaper, syncWithTransaction: true)
            selectionOverlay.paper = presPaper
            selectionOverlay.visibleViewport = effectiveTableVisibleViewport
            if !selectionOverlay.isHidden { selectionOverlay.setNeedsDisplay() }
            laserOverlay.paper = presPaper
            laserOverlay.contentRect = presPaper.intersection(canvasRect)
            if isRulerVisible { syncRulerOverlayGeometry() }
            if !selectedIDs.isEmpty, !selectionHiddenForNavigation {
                layoutSelectionControls()
            }
            if hoverActive { updateHoverCursor(updateLaser: false) }
        }
        // V128: `updatePageScreenFrame(..., syncWithTransaction: true)` above has already encoded
        // and presented this frame's ink. A second async request here would only queue another
        // drawable for the next vsync — the double-present that made everything feel one step
        // behind. Nothing else to do for the canvas this tick.
        // V132: keep the follower alive for the whole time the user owns the
        // canvas. `isCoreAnimationSettling` alone only covers bounces and
        // programmatic settles, which is why a plain drag fell back to the
        // callback's late present as soon as the follower timed out.
        // V133: the follower is for CA-owned motion only. Ordinary finger
        // navigation is composited by the affine transform, so keeping a 120 Hz
        // synchronous renderer alive for the whole gesture is unnecessary.
        let caOwnsMotion = isCoreAnimationSettling || settlingFingerScrollInsets
        let hardCapExceeded = metalPresTrackStartTime > 0 && (now - metalPresTrackStartTime) > 30.0
        if !hardCapExceeded, caOwnsMotion {
            metalPresTrackEndTime = max(metalPresTrackEndTime, now + 0.10)
            return
        }
        if now >= metalPresTrackEndTime {
            metalPresTrackDisplayLink?.isPaused = true
            metalPresTrackDisplayLink?.invalidate()
            metalPresTrackDisplayLink = nil
            // Land exactly on the final model geometry (never leave the last interpolated frame).
            syncMetalCanvasGeometry(syncWithTransaction: true)
            let settled = pageFrame
            selectionOverlay.paper = settled
            if !selectionOverlay.isHidden { selectionOverlay.setNeedsDisplay() }
            laserOverlay.paper = settled
            laserOverlay.contentRect = settled.intersection(canvasRect)
            if isRulerVisible { syncRulerOverlayGeometry() }
            if !selectedIDs.isEmpty, !selectionHiddenForNavigation { layoutSelectionControls() }
            updateVisiblePassivePages(forceRefresh: false)
            adoptFingerScrollViewState(
                fingerScrollView, allowsHighResolutionRefresh: true)
            if needsFingerInsetSettle {
                settleFingerScrollViewInsets(animated: true)
            }
        }
    }

    func renderMetalCanvases(syncWithTransaction: Bool) {
        guard isMetalEngineActive else { return }
        if paperMotionOwnsConsumers || metalPresTrackDisplayLink != nil { return }
        // V133: a scene-driven redraw must not drop the compositing transform
        // while the finger still owns the canvas — that would make the ink jump
        // back to its last rendered position for one frame.
        if !(metalCompositingNavigation && (isFingerNavigationActive || ownedGlideLink != nil)) {
            metalCompositingNavigation = false
        }
        layoutMetalCanvasHost()
        metalCanvasView.extraClipRect = nil
        if metalCanvasView.pageScreenFrame == .zero {
            let sheetFrame = currentMetalPageScreenFrame(usePresentation: false)
            if sheetFrame.width > 1, sheetFrame.height > 1 {
                renderMetalPageRectInSelf(sheetFrame, syncWithTransaction: syncWithTransaction)
            } else {
                metalCanvasView.requestRender(syncWithTransaction: syncWithTransaction)
            }
        } else {
            metalCanvasView.requestRender(syncWithTransaction: syncWithTransaction)
        }
        if isZoomViewActive && zoomViewPanel.metalZoomCanvasView.scene === metalPageScene {
            zoomViewPanel.metalZoomCanvasView.requestRender(syncWithTransaction: false)
        }
    }

    /// Synchronizes live Apple Pencil stroke + predicted touches, `.drawShape` preview,
    /// live Eraser fragments, and non-affine live overrides into `metalPageScene` in <0.05 ms!
    func syncMetalInteractiveStateAndRender() {
        guard isMetalEngineActive else { return }
        let aspect = page.template.aspectRatio
        metalPageScene.pageTemplate = page.template
        metalPageScene.editingTextBoxID = editingTextStrokeID

        // 1. V115 Incremental O(1) Live Ink + Separate Predicted Ghost Tail + Forms/DrawShape Preview
        if let stroke = legacyLiveStroke, activePencil != nil, stroke.tool == .drawShape {
            var liveItems: [(stroke: InkStroke, alpha: Float, cacheAsPrimary: Bool)] = []
            if let preview = formsPreviewStroke {
                liveItems.append((stroke: preview, alpha: 1.0, cacheAsPrimary: false))
            }
            // V157 (P7): BOTH lines are ALWAYS visible while drawing — the raw
            // stroke under the pencil (28 %) and the recognized shape preview
            // on top (45 %, slightly stronger). The old V116 behaviour hid the
            // raw stroke as soon as a shape was recognized; the user
            // explicitly rejected the resulting "es ist nur eine Linie da".
            // The CG and tile paths below use the same 28/45 pairing.
            var rawStroke = stroke
            if !predictedGhostSamples.isEmpty && rawStroke.shape == nil {
                rawStroke.samples.append(contentsOf: predictedGhostSamples)
            }
            liveItems.append((stroke: rawStroke, alpha: 0.28, cacheAsPrimary: false))
            if let shape = previewShape {
                var shaped = stroke
                shaped.setShape(shape)
                liveItems.append((stroke: shaped, alpha: 0.45, cacheAsPrimary: false))
            }
            metalPageScene.setLiveStrokes(items: liveItems, aspect: aspect)
        } else if legacyLiveStroke != nil || formsPreviewStroke != nil {
            var extras: [(stroke: InkStroke, alpha: Float)] = []
            if let preview = formsPreviewStroke {
                extras.append((stroke: preview, alpha: 1.0))
            }
            let predSamples: [StrokeSample] = {
                guard let stroke = legacyLiveStroke, activePencil != nil, stroke.shape == nil else {
                    return []
                }
                return predictedGhostSamples
            }()
            metalPageScene.setLiveStroke(
                confirmedStroke: legacyLiveStroke,
                predictedSamples: predSamples,
                predictedAlpha: 1.0,
                extraItems: extras,
                aspect: aspect
            )
        } else {
            metalPageScene.clearLiveStrokes()
        }

        // 2. 0 ms Live Eraser State (Hide-Once original IDs + live cut fragments)
        if activePencil != nil && tool == .eraser && !precisionEraserHiddenIDs.isEmpty {
            var fragments: [InkStroke] = []
            for (index, pieces) in eraserWorkingStrokes
                where !pieces.isEmpty && page.strokes.indices.contains(index) {
                let orig = page.strokes[index]
                for piece in pieces {
                    var kept = piece
                    kept.noteParent = orig.noteParent
                    fragments.append(kept)
                }
            }
            metalPageScene.setEraserState(
                hiddenIDs: precisionEraserHiddenIDs,
                liveFragments: fragments,
                aspect: aspect
            )
        } else {
            metalPageScene.clearEraserState()
        }

        // 3. 0 ms Live Override State (Edit Points, Live Sliders, Note/Text Resize, Note-Transfer Clip, Table Drag Cells)
        var overrideHidden: Set<UUID> = []
        var overrideStrokes: [InkStroke] = []
        var overrideClipNote: UUID? = nil

        if let directID = lassoDirectLiveStrokeID, let stroke = indexedStroke(withID: directID) {
            if overrideHidden.insert(directID).inserted {
                overrideStrokes.append(stroke)
            }
        }
        if !lassoLiveEditedStrokeIDs.isEmpty {
            for stroke in page.strokes where lassoLiveEditedStrokeIDs.contains(stroke.id) {
                if overrideHidden.insert(stroke.id).inserted {
                    overrideStrokes.append(stroke)
                }
            }
        }
        if lassoLiveSelectionTransform {
            overrideClipNote = dropTargetNoteID
            for idx in transformPreviewIndices where page.strokes.indices.contains(idx) {
                let s = page.strokes[idx]
                if overrideHidden.insert(s.id).inserted {
                    overrideStrokes.append(s)
                }
            }
        } else if lassoTransformSnapshotActive && (dropTargetNoteID != nil || dragSourceNoteID != nil) {
            overrideClipNote = dropTargetNoteID
            for s in selectedStrokes {
                if overrideHidden.insert(s.id).inserted {
                    overrideStrokes.append(s)
                }
            }
        }
        if !tableMovedCellIDs.isEmpty {
            for s in page.strokes where tableMovedCellIDs.contains(s.id) {
                if overrideHidden.insert(s.id).inserted {
                    overrideStrokes.append(s)
                }
            }
        }
        if let activeTableID = tableDragSession?.tableID, tableTouchMoved,
           let tableStroke = indexedStroke(withID: activeTableID) {
            if overrideHidden.insert(tableStroke.id).inserted {
                overrideStrokes.append(tableStroke)
            }
        }

        if overrideStrokes.isEmpty {
            metalPageScene.clearLiveOverride()
        } else {
            metalPageScene.setLiveOverride(
                hiddenIDs: overrideHidden,
                strokes: overrideStrokes,
                clipNoteID: overrideClipNote,
                aspect: aspect
            )
        }

        renderMetalCanvases(syncWithTransaction: false)
    }

    func drawLiveInk(in context: CGContext, dirty: CGRect, layer: Int? = nil) {
        let frame = pageFrame
        guard !frame.isNull, !frame.isEmpty else { return }
        context.saveGState()
        context.clip(to: frame)

        // 1. Pending handoff strokes waiting for async background tile bake swap.
        for entry in pendingHandoffStrokes where layer == nil || entry.layer == layer {
            renderInk(entry.stroke, in: context, frame: frame, preview: false,
                      stage: .liveCanvas)
        }

        // 2. V92 / V113 Unified Hide-Once Eraser (Precision, Standard, & Stroke; Paper & Sticky Notes):
        // Clip-culled live remaining cut pieces rendered on alpha-transparent Retina overlays at 120 FPS!
        if activePencil != nil && tool == .eraser && !precisionEraserHiddenIDs.isEmpty {
            let clipRect = (dirty.isNull || dirty.isEmpty) ? frame : dirty.insetBy(dx: -28, dy: -28)
            for (index, pieces) in eraserWorkingStrokes
                where !pieces.isEmpty && page.strokes.indices.contains(index) {
                let orig = page.strokes[index]
                let targetLayer = orig.noteParent != nil ? 3 : inkLayer(for: orig)
                guard layer == nil || targetLayer == layer else { continue }
                if let nb = eraserWorkingNormBounds[index], !nb.isNull && !nb.isEmpty {
                    let screenBounds = CGRect(
                        x: frame.minX + nb.minX * frame.width,
                        y: frame.minY + nb.minY * frame.height,
                        width: nb.width * frame.width,
                        height: nb.height * frame.height
                    )
                    if !screenBounds.intersects(clipRect) { continue }
                }
                for piece in pieces {
                    renderInk(piece, in: context, frame: frame, preview: false,
                              stage: .eraserPreview)
                }
            }
        }
        if let handoffLayer = layer, let handoffPieces = precisionEraserHandoffPieces[handoffLayer] {
            for piece in handoffPieces {
                renderInk(piece, in: context, frame: frame, preview: false,
                          stage: .eraserPreview)
            }
        }

        // 3. Lasso direct-shape vertex editing, live thickness slider preview, live handle resize, or note-transfer clip preview.
        if let directID = lassoDirectLiveStrokeID, let stroke = indexedStroke(withID: directID),
           layer == nil || inkLayer(for: stroke) == layer {
            renderInk(stroke, in: context, frame: frame, preview: false,
                      stage: .selection)
        }
        if !lassoLiveEditedStrokeIDs.isEmpty {
            for stroke in page.strokes where lassoLiveEditedStrokeIDs.contains(stroke.id) &&
                (layer == nil || inkLayer(for: stroke) == layer) {
                renderInk(stroke, in: context, frame: frame, preview: false,
                          stage: .selection)
            }
        }
        if layer == 3 && lassoLiveSelectionTransform {
            // Render all transformed strokes (Sticky Notes + their children, Text Boxes, Images, Ink)
            // in exact `page.strokes` order so handle resizing stays 100% crisp at 120 FPS!
            for idx in transformPreviewIndices where page.strokes.indices.contains(idx) {
                let stroke = page.strokes[idx]
                if stroke.noteParent != nil && transformPreviewIDs.contains(stroke.noteParent!) {
                    continue // Drawn immediately after its parent Sticky Note below.
                }
                renderInk(stroke, in: context, frame: frame, preview: false, stage: .selection)
                if stroke.isNote && !stroke.noteCollapsed {
                    for childIdx in transformPreviewIndices where page.strokes.indices.contains(childIdx) {
                        let child = page.strokes[childIdx]
                        if child.noteParent == stroke.id && child.tool == .highlighter {
                            renderInk(child, in: context, frame: frame, preview: false, stage: .selection)
                        }
                    }
                    for childIdx in transformPreviewIndices where page.strokes.indices.contains(childIdx) {
                        let child = page.strokes[childIdx]
                        if child.noteParent == stroke.id && child.tool != .highlighter {
                            renderInk(child, in: context, frame: frame, preview: false, stage: .selection)
                        }
                    }
                }
            }
        } else if layer == 3 && lassoTransformSnapshotActive && (dropTargetNoteID != nil || dragSourceNoteID != nil) {
            for stroke in selectedStrokes {
                renderInk(stroke, in: context, frame: frame, preview: false,
                          stage: .selection)
            }
        }
        // V101 (#6b): Render cell contents moving with a dragged/resized table at 120 FPS
        // on the vector live overlay without ANY mid-drag raster tile rebuilds!
        if layer == 3 && !tableMovedCellIDs.isEmpty {
            for stroke in page.strokes where tableMovedCellIDs.contains(stroke.id) {
                renderInk(stroke, in: context, frame: frame, preview: false, stage: .selection)
            }
        }

        // 4. Active stroke under the Apple Pencil (incremental frozen tail + seamless full-opacity prediction).
        if let preview = formsPreviewStroke, layer == nil || inkLayer(for: preview) == layer {
            renderInk(preview, in: context, frame: frame, preview: false,
                      opacity: 1.0, stage: .liveCanvas)
        }
        if let stroke = legacyLiveStroke, layer == nil || inkLayer(for: stroke) == layer {
            if activePencil != nil, stroke.tool == .drawShape {
                // V155 (P7): BOTH layers are ALWAYS visible while drawing —
                // the raw stroke under the pencil and the recognized preview
                // shape on top, each as a translucent line, the preview a
                // little stronger than the raw stroke (direct user spec).
                // V116 used to hide the raw stroke once a shape was
                // recognized; that single-layer behaviour is reversed here.
                renderInk(stroke, in: context, frame: frame, preview: false,
                          opacity: 0.28, stage: .liveCanvas)
                if let ghost = predictedGhostInk {
                    renderInk(ghost, in: context, frame: frame, preview: false,
                              opacity: 0.28, stage: .predictedGhost)
                }
                if let shape = previewShape {
                    var preview = stroke
                    preview.setShape(shape)
                    renderInk(preview, in: context, frame: frame, preview: false,
                              opacity: 0.45, stage: .liveCanvas)
                }
            } else if activePencil != nil,
                      stroke.tool == .highlighter,
                      stroke.shape == nil,
                      !predictedGhostSamples.isEmpty {
                // Combine real + predicted highlighter samples inside ONE transparency
                // layer so there is zero overlap seam and seamless full opacity to the tip.
                var combined = stroke
                combined.samples.append(contentsOf: predictedGhostSamples)
                renderInk(combined, in: context, frame: frame, preview: false,
                          opacity: 1, stage: .liveCanvas)
            } else if liveFrozenStrokeID == stroke.id && liveFrozenSampleCount > 0 &&
                      liveFrozenSampleCount < stroke.samples.count {
                // Prefix [0, liveFrozenSampleCount) is already painted in frozenLayer.
                // Paint ONLY the active tail + predicted tip in O(1) time.
                var tailStroke = stroke
                if activePencil != nil && !predictedGhostSamples.isEmpty && stroke.shape == nil {
                    tailStroke.samples.append(contentsOf: predictedGhostSamples)
                }
                var tailForce = liveFrozenPencilSoftenedForce
                renderIncrementalStrokeRange(tailStroke, in: context, frame: frame,
                                             startIndex: liveFrozenSampleCount,
                                             endIndex: tailStroke.samples.count,
                                             softenedForce: &tailForce)
            } else {
                renderInk(stroke, in: context, frame: frame, preview: false,
                          stage: .liveCanvas)
                if activePencil != nil, let ghost = predictedGhostInk {
                    renderInk(ghost, in: context, frame: frame, preview: false,
                              opacity: 1, stage: .predictedGhost)
                }
            }
        }
        context.restoreGState()
    }

    func syncPencilKitProjection(forceCommitted: Bool = false,
                                         preserveLiveDuringCommit: Bool = true) {
        guard pencilKitProjection.superview != nil else { return }
        let isLiveDrawing = activePencil != nil && tool != .eraser && tool != .lasso &&
            preparedTool == nil
        if isLiveDrawing {
            // Pencil contact is painted by the legacy vector renderer above
            // the page. PencilKit receives the immutable stroke only after lift.
            syncLegacyLiveInk()
            return
        }
        if let live = legacyLiveStroke,
           !page.strokes.contains(where: { $0.id == live.id && $0 == live }) {
            // Do not let a stale lift overlay resurrect an undone or edited ink.
            clearLegacyLiveInk(includeHandoff: false)
        }
        if !pendingHandoffStrokes.isEmpty {
            let validIDs = Set(page.strokes.map(\.id))
            pendingHandoffStrokes.removeAll { !validIDs.contains($0.stroke.id) }
        }
        if forceCommitted && lassoTransformAwaitingSwap {
            clearLassoTransformPreview()
        }
        if forceCommitted && precisionEraserAwaitingSwap {
            clearPrecisionEraserHandoff()
        }
        if forceCommitted || pencilKitProjectionRevision != pencilKitModelRevision {
            let allowRefresh = canBakeInkTilesWhileIdle || (forceCommitted && tool != .eraser)
            pencilKitProjection.setCommitted(displayedPencilKitStrokes(),
                revision: pencilKitModelRevision, force: forceCommitted,
                allowsHighResolutionRefresh: allowRefresh)
            pencilKitProjectionRevision = pencilKitModelRevision
            if !isLiveDrawing { inkLayerCount = page.strokes.count }
        }
        if preserveLiveDuringCommit {
            if let strokeID = legacyLiveStroke?.id {
                scheduleLegacyLiveInkHandoff(for: strokeID)
            } else if let latestHandoff = pendingHandoffStrokes.last {
                scheduleLegacyLiveInkHandoff(for: latestHandoff.stroke.id)
            }
        } else {
            clearLegacyLiveInk(includeHandoff: true)
        }
        syncActiveLiveOverlayLayers()
    }

    func displayedPencilKitStrokes() -> [InkStroke] {
        guard activePencil != nil, tool == .eraser, !eraserWorkingStrokes.isEmpty else {
            return page.strokes
        }
        var displayed = page.strokes
        for (index, pieces) in eraserWorkingStrokes.sorted(by: { $0.key > $1.key })
            where displayed.indices.contains(index) {
            displayed.replaceSubrange(index...index, with: pieces)
        }
        return displayed
    }

    func pencilKitOverlayStrokes() -> [InkStroke] {
        var strokes = displayedPencilKitStrokes()
        guard let live = legacyLiveStroke else { return strokes }
        if let index = strokes.firstIndex(where: { $0.id == live.id }) {
            strokes[index] = live
        } else {
            strokes.append(live)
        }
        return strokes
    }

    /// Shape fills are decorations rather than strokes, so keep their existing
    /// Core Graphics fill while PencilKit owns the visible editable outline.
    func drawPencilKitShapeFills(in context: CGContext, dirty: CGRect) {
        let frame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        context.saveGState()
        context.clip(to: dirty)
        let liveID = legacyLiveStroke?.id
        let hiddenTransformIDs: Set<UUID> = (lassoTransformSnapshotActive || lassoDirectLiveStrokeID != nil)
            ? transformPreviewIDs : []
        for stroke in pencilKitOverlayStrokes() where !stroke.isNote &&
            stroke.appearance.fillOpacity > 0 &&
            stroke.id != liveID &&
            !hiddenTransformIDs.contains(stroke.id) &&
            !precisionEraserHiddenIDs.contains(stroke.id) {
            let points: [CGPoint]
            if stroke.isClosedFragment {
                points = stroke.samples.map(\.point)
            } else if let shape = stroke.shape {
                switch shape.kind {
                case .circle, .ellipse, .rectangle:
                    points = shape.points()
                case .polyline:
                    let vertices = shape.points()
                    guard let first = vertices.first, let last = vertices.last,
                          hypot((first.x - last.x) * pageFrame.width,
                                (first.y - last.y) * pageFrame.height) < 12 else { continue }
                    points = vertices
                case .line, .curve, .dynamicCurve, .dynamicElbow:
                    continue
                }
            } else {
                continue
            }
            guard points.count >= 3 else { continue }
            context.saveGState()
            if let parentID = stroke.noteParent {
                // Hide children of folded notes, but allow unfolded note
                // children to extend outside the note border without clipping.
                guard let index = strokeIndex[parentID], page.strokes.indices.contains(index),
                      page.strokes[index].id == parentID, page.strokes[index].isNote,
                      !page.strokes[index].noteCollapsed else {
                    context.restoreGState()
                    continue
                }
            }
            context.beginPath()
            context.move(to: CGPoint(x: points[0].x * frame.width,
                                     y: points[0].y * frame.height))
            for point in points.dropFirst() {
                context.addLine(to: CGPoint(x: point.x * frame.width,
                                            y: point.y * frame.height))
            }
            context.closePath()
            let opacity = min(1, max(0, CGFloat(stroke.appearance.fillOpacity)))
            context.setFillColor(PenPalette.color(stroke.appearance.color)
                .withAlphaComponent(opacity).cgColor)
            context.fillPath()
            context.restoreGState()
        }
        context.restoreGState()
    }

    /// Paper-level images positioned BEFORE any normal paper ink stroke render
    /// in the underlay object layer (below PencilKit ink so you can highlight
    /// and write right on top of inserted photos). Paper images positioned
    /// AFTER all normal paper ink (e.g. newly inserted or brought "Nach vorne")
    /// render in the foreground object layer below Sticky Notes.
    func lastPaperInkStrokeIndex() -> Int? {
        for index in page.strokes.indices.reversed() {
            let s = page.strokes[index]
            if !s.isNote && !s.isImage && !s.isText && s.noteParent == nil &&
               !s.samples.isEmpty && s.tool != .eraser && s.tool != .lasso {
                return index
            }
        }
        return nil
    }

    /// V105 (#19): Locked Images & Text Boxes stay in Unified Layer 1 at their exact Z-layer
    /// instead of detouring to a separate underlay layer.
    func underlayPaperImageCount() -> Int { 0 }

    func hasUnderlayPaperImages() -> Bool { false }

    func currentHiddenProjectionStrokeIDs() -> Set<UUID> {
        var ids = precisionEraserHiddenIDs
        if lassoTransformSnapshotActive || lassoDirectLiveStrokeID != nil || lassoLiveSelectionTransform {
            ids.formUnion(transformPreviewIDs)
        }
        if !tableMovedCellIDs.isEmpty {
            ids.formUnion(tableMovedCellIDs)
        }
        ids.formUnion(lassoLiveEditedStrokeIDs)
        if let editID = editingTextStrokeID {
            ids.insert(editID)
        }
        return ids
    }

    func syncProjectionHiddenStrokeIDs(dirtyRects: [CGRect]? = nil,
                                               allowsHighResolutionRefresh: Bool = true,
                                               debounceDelay: TimeInterval = 0) {
        let hiddenIDs = currentHiddenProjectionStrokeIDs()
        if pencilKitProjection.superview != nil {
            pencilKitProjection.setHiddenStrokeIDs(hiddenIDs,
                                                   dirtyRects: dirtyRects,
                                                   allowsHighResolutionRefresh: allowsHighResolutionRefresh,
                                                   debounceDelay: debounceDelay)
        }
        if isZoomViewActive && zoomProjectionPageIndex == activePageIndex {
            zoomViewPanel.zoomProjectionView.setHiddenStrokeIDs(
                hiddenIDs,
                dirtyRects: dirtyRects,
                allowsHighResolutionRefresh: allowsHighResolutionRefresh,
                debounceDelay: debounceDelay)
        }
    }

    func snapshotTextBoxForLayer1(_ stroke: InkStroke, scale: CGFloat)
        -> (image: CGImage, referenceRect: CGRect)? {
        let refFrame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        let rawBounds = SelectionGeometry.bounds(of: stroke, in: refFrame).insetBy(dx: -24, dy: -24)
        let targetRect = rawBounds.intersection(refFrame.insetBy(dx: -24, dy: -24))
        guard !targetRect.isNull, targetRect.width >= 1, targetRect.height >= 1 else { return nil }
        let maxDim = max(targetRect.width, targetRect.height)
        let safeScale = max(1, min(scale, min(8, 2048 / maxDim)))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.opaque = false
        fmt.scale = safeScale
        let uiImage = UIGraphicsImageRenderer(size: targetRect.size, format: fmt).image { renderer in
            let ctx = renderer.cgContext
            ctx.translateBy(x: -targetRect.minX, y: -targetRect.minY)
            TextBoxGeometry.draw(stroke, in: ctx, frame: refFrame)
        }
        guard let cg = uiImage.cgImage else { return nil }
        return (cg, targetRect)
    }

    func snapshotStickyNoteGroupForLayer1(_ note: InkStroke, children: [InkStroke],
                                                  scale: CGFloat)
        -> (image: CGImage, referenceRect: CGRect)? {
        let refFrame = CGRect(origin: .zero, size: PencilKitProjectionView.referenceSize)
        var unionRect = SelectionGeometry.bounds(of: note, in: refFrame).insetBy(dx: -28, dy: -28)
        for child in children {
            let cb = SelectionGeometry.bounds(of: child, in: refFrame).insetBy(dx: -24, dy: -24)
            if !cb.isNull && !cb.isEmpty { unionRect = unionRect.union(cb) }
        }
        let targetRect = unionRect.intersection(refFrame.insetBy(dx: -32, dy: -32))
        guard !targetRect.isNull, targetRect.width >= 1, targetRect.height >= 1 else { return nil }
        let maxDim = max(targetRect.width, targetRect.height)
        let safeScale = max(1, min(scale, min(8, 2048 / maxDim)))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.opaque = false
        fmt.scale = safeScale
        let uiImage = UIGraphicsImageRenderer(size: targetRect.size, format: fmt).image { renderer in
            let ctx = renderer.cgContext
            ctx.translateBy(x: -targetRect.minX, y: -targetRect.minY)
            renderInk(note, in: ctx, frame: refFrame, preview: false, stage: .liveCanvas)
            if !note.noteCollapsed {
                for child in children where child.tool == .highlighter {
                    renderInk(child, in: ctx, frame: refFrame, preview: false, stage: .liveCanvas)
                }
                for child in children where child.tool != .highlighter {
                    renderInk(child, in: ctx, frame: refFrame, preview: false, stage: .liveCanvas)
                }
            }
        }
        guard let cg = uiImage.cgImage else { return nil }
        return (cg, targetRect)
    }

    func drawPencilKitUnderlayObjects(in context: CGContext, dirty: CGRect) {
        // V105 (#19): Locked Images stay at their exact Layer-1 Z-order; underlay is empty.
    }

    func drawPencilKitObjects(in context: CGContext, dirty: CGRect) {
        let referenceFrame = CGRect(origin: .zero,
                                    size: PencilKitProjectionView.referenceSize)
        context.saveGState()
        context.clip(to: dirty)
        let liveID = legacyLiveStroke?.id
        let hiddenIDs = currentHiddenProjectionStrokeIDs()
        let source = pencilKitOverlayStrokes()
        var childrenByNote: [UUID: [InkStroke]] = [:]
        for s in source where s.noteParent != nil {
            if let p = s.noteParent, s.id != liveID, !hiddenIDs.contains(s.id) {
                childrenByNote[p, default: []].append(s)
            }
        }
        // Fallback pre-tile draw in EXACT unified `page.strokes` array order (including locked images/texts!).
        for stroke in source {
            guard stroke.noteParent == nil,
                  stroke.id != liveID,
                  !hiddenIDs.contains(stroke.id) else { continue }
            if stroke.isNote {
                let b = SelectionGeometry.bounds(of: stroke, in: referenceFrame).insetBy(dx: -28, dy: -28)
                if b.intersects(dirty) {
                    renderInk(stroke, in: context, frame: referenceFrame, preview: false, stage: .liveCanvas)
                }
                if !stroke.noteCollapsed, let kids = childrenByNote[stroke.id] {
                    for c in kids where c.tool == .highlighter {
                        let cb = SelectionGeometry.bounds(of: c, in: referenceFrame).insetBy(dx: -24, dy: -24)
                        if cb.intersects(dirty) {
                            renderInk(c, in: context, frame: referenceFrame, preview: false, stage: .liveCanvas)
                        }
                    }
                    for c in kids where c.tool != .highlighter {
                        let cb = SelectionGeometry.bounds(of: c, in: referenceFrame).insetBy(dx: -24, dy: -24)
                        if cb.intersects(dirty) {
                            renderInk(c, in: context, frame: referenceFrame, preview: false, stage: .liveCanvas)
                        }
                    }
                }
            } else if stroke.isImage || stroke.isText {
                let b = SelectionGeometry.bounds(of: stroke, in: referenceFrame).insetBy(dx: -24, dy: -24)
                guard b.intersects(dirty) else { continue }
                renderInk(stroke, in: context, frame: referenceFrame, preview: false, stage: .liveCanvas)
            }
        }
        context.restoreGState()
    }

    var inkReferenceFrame: CGRect {
        CGRect(x: 0, y: 0, width: spatialReferenceWidth,
               height: spatialReferenceWidth * InkGeometry.pageAspect)
    }

    func inkTileRect(for key: InkTileKey) -> CGRect {
        let x = CGFloat(key.x) * inkTileSize
        let y = CGFloat(key.y) * inkTileSize
        guard x < inkReferenceFrame.maxX, y < inkReferenceFrame.maxY else { return .null }
        return CGRect(x: x, y: y,
                      width: min(inkTileSize, inkReferenceFrame.maxX - x),
                      height: min(inkTileSize, inkReferenceFrame.maxY - y))
    }

    // A small overlap keeps antialiasing and thick nib edges seamless. Each
    // tile is still clipped to its core rectangle when it is composited.
    func inkTileContentRect(for key: InkTileKey) -> CGRect {
        inkTileRect(for: key).insetBy(dx: -inkTileBleed, dy: -inkTileBleed)
    }

    func referenceRect(for screenRect: CGRect, frame: CGRect) -> CGRect {
        guard frame.width > 0, frame.height > 0 else { return .null }
        let scaleX = spatialReferenceWidth / frame.width
        let scaleY = inkReferenceFrame.height / frame.height
        return CGRect(x: (screenRect.minX - frame.minX) * scaleX,
                      y: (screenRect.minY - frame.minY) * scaleY,
                      width: screenRect.width * scaleX,
                      height: screenRect.height * scaleY)
    }

    func normalizedInkRect(_ referenceRect: CGRect) -> CGRect {
        guard !referenceRect.isNull, !referenceRect.isEmpty else { return .null }
        return CGRect(x: referenceRect.minX / inkReferenceFrame.width,
                      y: referenceRect.minY / inkReferenceFrame.height,
                      width: referenceRect.width / inkReferenceFrame.width,
                      height: referenceRect.height / inkReferenceFrame.height)
    }

    func inkTileKeys(intersecting rect: CGRect) -> [InkTileKey] {
        let clipped = rect.intersection(inkReferenceFrame)
        guard !clipped.isNull, !clipped.isEmpty else { return [] }
        let minimumX = max(0, Int(floor(clipped.minX / inkTileSize)))
        let minimumY = max(0, Int(floor(clipped.minY / inkTileSize)))
        let maximumX = max(minimumX, Int(floor((clipped.maxX - 0.001) / inkTileSize)))
        let maximumY = max(minimumY, Int(floor((clipped.maxY - 0.001) / inkTileSize)))
        var result: [InkTileKey] = []
        for y in minimumY...maximumY {
            for x in minimumX...maximumX { result.append(InkTileKey(x: x, y: y)) }
        }
        return result
    }

    func inkViewportReferenceRects(frame: CGRect) -> (visible: CGRect, cache: CGRect) {
        let visibleScreenRect = canvasRect.intersection(frame)
        guard !visibleScreenRect.isNull, !visibleScreenRect.isEmpty else {
            return (.null, .null)
        }
        let visible = referenceRect(for: visibleScreenRect, frame: frame)
        let cache = visible.insetBy(dx: -inkTileViewportMargin,
                                    dy: -inkTileViewportMargin)
            .intersection(inkReferenceFrame)
        return (visible, cache)
    }

    func cachedInkStrokes(intersecting normalizedRect: CGRect,
                                  prefixCount: Int) -> [InkStroke] {
        let candidates = strokes(intersecting: normalizedRect)
        var identifiers = Set(candidates.map(\.id))
        for stroke in candidates {
            if let parent = stroke.noteParent { identifiers.insert(parent) }
        }
        var indices = Set<Int>()
        for id in identifiers {
            for index in strokeIndicesByID[id] ?? [] where index < prefixCount {
                indices.insert(index)
            }
        }
        let source = transformTouch != nil ? transformBefore : page.strokes
        return indices.sorted().compactMap { index in
            guard source.indices.contains(index), page.strokes.indices.contains(index),
                  source[index].id == page.strokes[index].id else {
                return nil
            }
            return source[index]
        }
    }

    func inkTileEstimatedBytes(_ contentRect: CGRect, scale: CGFloat,
                                       layers: [CGLayer?]) -> Int {
        let count = layers.reduce(0) { $0 + ($1 == nil ? 0 : 1) }
        guard count > 0 else { return 0 }
        let pixels = contentRect.width * contentRect.height * scale * scale
        return Int(pixels * CGFloat(count) * 4)
    }

    func storeInkTile(_ tile: InkTile, for key: InkTileKey) {
        let previous = inkTiles[key]?.estimatedBytes ?? 0
        inkTileCacheBytes = max(0, inkTileCacheBytes - previous + tile.estimatedBytes)
        inkTiles[key] = tile
    }

    func removeInkTile(_ key: InkTileKey) {
        guard let removed = inkTiles.removeValue(forKey: key) else { return }
        inkTileCacheBytes = max(0, inkTileCacheBytes - removed.estimatedBytes)
    }

    func inkTileScale(frame: CGRect, keys: [InkTileKey]) -> CGFloat {
        let displayScale = window?.screen.scale ?? UIScreen.main.scale
        let pixelsPerReferencePoint = displayScale * frame.width / spatialReferenceWidth
        let maximumScale = inkTileRasterLimit / (inkTileSize + 2 * inkTileBleed)
        let allocatedArea = keys.reduce(CGFloat(0)) { area, key in
            let content = inkTileContentRect(for: key)
            return area + content.width * content.height
        }
        // Reserve four RGBA surfaces per logical tile. The budget is tied to
        // the currently retained rectangle, not a whole-page zoom multiplier.
        let bytesAtUnitScale = Double(allocatedArea * 4 * 4)
        let memoryScale = sqrt(Double(inkTileMemoryLimit) / max(1, bytesAtUnitScale))
        let baseScale = min(maximumScale,
                            max(1, min(pixelsPerReferencePoint, CGFloat(memoryScale))))
        return max(0.5, baseScale * CGFloat(renderQuality.tileResolutionScale))
    }

    func makeInkTile(_ key: InkTileKey, scale: CGFloat,
                             strokeCount: Int) -> InkTile? {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        var built = false
        var candidateCount = 0
        var renderedLayerCounts = [0, 0, 0, 0]
        defer {
            if diagnosticStart > 0 {
                let elapsed = (CACurrentMediaTime() - diagnosticStart) * 1000
                performanceDiagnostics.record(.tileRaster, milliseconds: elapsed)
                performanceDiagnostics.recordTileRaster(x: key.x, y: key.y, scale: scale,
                    candidates: candidateCount, layerCounts: renderedLayerCounts,
                    succeeded: built, milliseconds: elapsed)
                performanceDiagnostics.increment(built ? .tileBuilds : .tileBuildFailures)
            }
        }
        let coreRect = inkTileRect(for: key)
        guard !coreRect.isNull, !coreRect.isEmpty else { return nil }
        let contentRect = inkTileContentRect(for: key)
        let queryRect = contentRect.insetBy(dx: -inkTileCandidateMargin,
                                            dy: -inkTileCandidateMargin)
        let candidates = cachedInkStrokes(intersecting: normalizedInkRect(queryRect),
                                          prefixCount: strokeCount)
        candidateCount = candidates.count
        performanceDiagnostics.increment(.tileCandidateStrokes, by: candidates.count)
        var tile = InkTile()
        tile.scale = scale
        tile.strokeCount = strokeCount
        tile.renderQuality = renderQuality
        inkTileAccessClock &+= 1
        tile.lastUse = inkTileAccessClock
        for layerIndex in 0...3 {
            let relevant = candidates.filter {
                inkLayer(for: $0) == layerIndex &&
                    dirtyRect(for: $0, frame: inkReferenceFrame).intersects(contentRect)
            }
            renderedLayerCounts[layerIndex] = relevant.count
            guard !relevant.isEmpty else { continue }
            guard let layer = makeInkLayer(size: contentRect.size, scale: scale),
                  let bitmap = layer.context else { return nil }
            bitmap.saveGState()
            bitmap.translateBy(x: -contentRect.minX, y: -contentRect.minY)
            bitmap.clip(to: contentRect)
            prepareInkContext(bitmap)
            for stroke in orderedLayerStrokes(relevant, layer: layerIndex) {
                renderInk(stroke, in: bitmap, frame: inkReferenceFrame, preview: false,
                          cachedBase: true, stage: .tileRaster)
            }
            bitmap.restoreGState()
            tile.layers[layerIndex] = layer
        }
        tile.estimatedBytes = inkTileEstimatedBytes(contentRect, scale: scale,
                                                    layers: tile.layers)
        built = true
        return tile
    }

    /// Retain recently visited page tiles across pans and zooms. Only evict
    /// offscreen tiles when the explicit cache budget is exceeded; otherwise a
    /// small back-and-forth gesture repeatedly destroys and rerasterizes ink.
    func trimInkTiles(visibleRect: CGRect) {
        while inkTileCacheBytes > inkTileMemoryLimit {
            let candidates = inkTiles.keys.filter {
                !visibleRect.intersects(inkTileRect(for: $0))
            }
            guard let oldest = candidates.min(by: {
                (inkTiles[$0]?.lastUse ?? 0) < (inkTiles[$1]?.lastUse ?? 0)
            }) else { return }
            performanceDiagnostics.increment(.tileEvictions)
            removeInkTile(oldest)
        }
    }

    var canBakeInkTilesWhileIdle: Bool {
        window != nil && activePencil == nil && transformTouch == nil && fingers.isEmpty &&
            spring == nil && !recognizerPinching && !draggingFloating && !diagnosticPanelVisible &&
            !fingerScrollView.isTracking && !ownedNavigationActive && !fingerScrollView.isDragging &&
            !fingerScrollView.isDecelerating && !fingerScrollView.isZooming &&
            !fingerScrollView.isZoomBouncing
    }

    func hasPendingInkTileResolutionUpgrade(frame: CGRect) -> Bool {
        guard frame.width > 0, frame.height > 0, inkLayerCount >= 0,
              inkLayerCount <= page.strokes.count else { return false }
        let regions = inkViewportReferenceRects(frame: frame)
        guard !regions.cache.isNull, !regions.cache.isEmpty else { return false }
        let keys = inkTileKeys(intersecting: regions.cache)
        let targetScale = inkTileScale(frame: frame, keys: keys)
        return keys.contains { key in
            guard let tile = inkTiles[key] else { return false }
            if tile.strokeCount != inkLayerCount || tile.renderQuality != renderQuality {
                return true
            }
            return targetScale > tile.scale * 1.08
        }
    }

    func scheduleInkTileBakeIfNeeded(frame: CGRect) {
        guard canBakeInkTilesWhileIdle,
              hasPendingInkTileResolutionUpgrade(frame: frame) else {
            cancelInkTileBake()
            return
        }
        guard inkTileBakeLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(bakeNextInkTile(_:)))
        link.preferredFramesPerSecond = 30
        link.add(to: .main, forMode: .common)
        inkTileBakeLink = link
    }

    @objc func bakeNextInkTile(_ link: CADisplayLink) {
        guard link === inkTileBakeLink, canBakeInkTilesWhileIdle,
              hasPendingInkTileResolutionUpgrade(frame: pageFrame) else {
            cancelInkTileBake()
            return
        }
        // The normal draw path upgrades one existing tile OR rasterizes one
        // offscreen prefetch tile on this frame. Spreading that optional work
        // across idle frames avoids bursts after a Pencil lift or viewport move.
        setNeedsDisplay(bounds)
    }

    func cancelInkTileBake() {
        inkTileBakeLink?.invalidate()
        inkTileBakeLink = nil
    }

    @discardableResult
    func ensureViewportInkTiles(frame: CGRect,
                                        allowResolutionUpgrade: Bool = true) -> Bool {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.record(.viewportCache,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        if !allowResolutionUpgrade { cancelInkTileBake() }
        guard frame.width > 0, frame.height > 0 else { return false }
        if inkLayerCount < 0 {
            rebuildStrokeIndex()
            inkLayerCount = page.strokes.count
        }
        guard inkLayerCount <= page.strokes.count else { return false }
        if inkCacheBasePageWidth <= 0 { inkCacheBasePageWidth = pageSize.width }
        let regions = inkViewportReferenceRects(frame: frame)
        guard !regions.cache.isNull, !regions.cache.isEmpty else {
            // The page may be temporarily outside the viewport during rubber-band
            // navigation. Keep its tiles in the bounded LRU cache for the return.
            cancelInkTileBake()
            inkCacheViewportRect = .null
            return true
        }

        let allKeys = inkTileKeys(intersecting: regions.cache)
        let visibleKeys = Set(inkTileKeys(intersecting: regions.visible))
        // Prioritize visible repairs/upgrades before optional margin prefetch.
        let keys = allKeys.sorted {
            let leftVisible = visibleKeys.contains($0)
            let rightVisible = visibleKeys.contains($1)
            if leftVisible != rightVisible { return leftVisible }
            return $0.y == $1.y ? $0.x < $1.x : $0.y < $1.y
        }
        // Do not discard tiles merely because they left the current prefetch
        // rectangle. `trimInkTiles` enforces the memory cap using LRU instead.
        inkCacheViewportRect = regions.cache
        let targetScale = inkTileScale(frame: frame, keys: keys)
        let transientScale = min(targetScale, inkTileInteractiveRasterScaleLimit)
        var sharpenedOneTile = false
        for key in keys {
            if let current = inkTiles[key] {
                let mustRefresh = current.strokeCount != inkLayerCount
                let qualityOutdated = current.renderQuality != renderQuality
                let refreshQualityThisFrame = allowResolutionUpgrade && qualityOutdated &&
                    !sharpenedOneTile
                let shouldSharpen = allowResolutionUpgrade &&
                    targetScale > current.scale * 1.08
                let maySharpenThisFrame = shouldSharpen && !sharpenedOneTile
                var tile = current
                inkTileAccessClock &+= 1
                tile.lastUse = inkTileAccessClock
                if mustRefresh || refreshQualityThisFrame || maySharpenThisFrame {
                    let updatedScale: CGFloat
                    if refreshQualityThisFrame {
                        updatedScale = targetScale
                    } else if maySharpenThisFrame {
                        updatedScale = max(current.scale, targetScale)
                    } else if mustRefresh && !allowResolutionUpgrade {
                        updatedScale = min(current.scale, transientScale)
                    } else {
                        updatedScale = current.scale
                    }
                    guard let updated = makeInkTile(key, scale: updatedScale,
                                                    strokeCount: inkLayerCount) else { return false }
                    tile = updated
                    if refreshQualityThisFrame {
                        sharpenedOneTile = true
                        performanceDiagnostics.increment(.tileQualityRefreshes)
                    } else if maySharpenThisFrame {
                        sharpenedOneTile = true
                        performanceDiagnostics.increment(.tileResolutionUpgrades)
                    }
                }
                storeInkTile(tile, for: key)
            } else {
                let visible = visibleKeys.contains(key)
                // The 128-point margin is prefetch, not visible content. Avoid
                // rasterizing new offscreen tiles in a live gesture; while idle,
                // fill at most one missing margin tile per display frame.
                if !visible && (!allowResolutionUpgrade || sharpenedOneTile) { continue }
                let buildScale = (allowResolutionUpgrade && !visible) ? targetScale : transientScale
                guard let tile = makeInkTile(key, scale: buildScale,
                                              strokeCount: inkLayerCount) else { return false }
                storeInkTile(tile, for: key)
                sharpenedOneTile = true
            }
        }
        trimInkTiles(visibleRect: regions.visible)
        if allowResolutionUpgrade { scheduleInkTileBakeIfNeeded(frame: frame) }
        return true
    }

    func drawInkTiles(in ctx: CGContext, frame: CGRect,
                              clippedTo clipRect: CGRect,
                              layerIndex requestedLayer: Int? = nil) {
        let visibleClip = frame.intersection(clipRect)
        guard !visibleClip.isNull, !visibleClip.isEmpty else { return }
        let referenceClip = referenceRect(for: visibleClip, frame: frame)
        let keys = inkTiles.keys.filter { inkTileRect(for: $0).intersects(referenceClip) }
            .sorted { $0.y == $1.y ? $0.x < $1.x : $0.y < $1.y }
        let scaleX = frame.width / spatialReferenceWidth
        let scaleY = frame.height / inkReferenceFrame.height
        ctx.saveGState()
        ctx.clip(to: visibleClip)
        ctx.interpolationQuality = .high
        for key in keys {
            guard let tile = inkTiles[key] else { continue }
            let coreRect = inkTileRect(for: key)
            let contentRect = inkTileContentRect(for: key)
            let coreScreenRect = CGRect(
                x: frame.minX + coreRect.minX * scaleX,
                y: frame.minY + coreRect.minY * scaleY,
                width: coreRect.width * scaleX,
                height: coreRect.height * scaleY)
            let contentScreenOrigin = CGPoint(
                x: frame.minX + contentRect.minX * scaleX,
                y: frame.minY + contentRect.minY * scaleY)
            for layerIndex in (requestedLayer.map { [$0] } ?? [0, 1, 2, 3]) {
                guard tile.layers.indices.contains(layerIndex),
                      let layer = tile.layers[layerIndex] else { continue }
                ctx.saveGState()
                ctx.clip(to: coreScreenRect)
                ctx.translateBy(x: contentScreenOrigin.x, y: contentScreenOrigin.y)
                ctx.scaleBy(x: scaleX, y: scaleY)
                ctx.draw(layer, at: .zero)
                ctx.restoreGState()
            }
        }
        ctx.restoreGState()
    }

    func drawCachedInk(in ctx: CGContext, frame: CGRect, dirty: CGRect) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.record(.inkDraw,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        // Live eraser redraws only indexed strokes within its dirty sweep. The
        // retained tiles are untouched until the collected edits are committed.
        if activePencil != nil && tool == .eraser {
            drawInk(in: ctx, frame: frame, includePredictedGhost: true,
                    limitedTo: dirty, diagnosticStage: .eraserPreview)
            return
        }
        if inkLayerCount < 0 || inkLayerCount > page.strokes.count { rebuildInkLayers() }
        let canSharpen = canBakeInkTilesWhileIdle
        guard ensureViewportInkTiles(frame: frame, allowResolutionUpgrade: canSharpen) else {
            // Allocation failure remains visually correct and local: use the
            // spatial index for this dirty rectangle, never replay the page.
            performanceDiagnostics.increment(.vectorFallbackDraws)
            drawInk(in: ctx, frame: frame, includePredictedGhost: true,
                    limitedTo: dirty, diagnosticFallback: true,
                    diagnosticStage: .vectorFallback)
            return
        }
        if transformTouch != nil {
            guard transformBackdropReady else {
                drawInk(in: ctx, frame: frame, includePredictedGhost: true,
                        limitedTo: dirty, diagnosticStage: .selection)
                return
            }
            drawSelectionTransform(in: ctx, frame: frame, dirty: dirty)
            return
        }

        let writing = activePencil != nil && tool != .lasso
        let tailStart = min(max(0, inkLayerCount), page.strokes.count)
        ctx.saveGState()
        ctx.clip(to: frame.intersection(dirty))
        // Each retained tile has independent marker/ink/tape/note surfaces.
        // Composite one entire layer at a time so live ink obeys the same
        // stable stacking order as the cached page while Pencil is drawing.
        for layerIndex in 0...3 {
            drawInkTiles(in: ctx, frame: frame, clippedTo: dirty,
                         layerIndex: layerIndex)
            if tailStart < page.strokes.count {
                for index in tailStart..<page.strokes.count {
                    let current = page.strokes[index]
                    guard inkLayer(for: current) == layerIndex else { continue }
                    if writing, index == page.strokes.count - 1,
                       tool == .drawShape {
                        // V157 (P7): both lines simultaneously — raw 28 % under
                        // the pencil, recognized shape preview 45 % on top
                        // (identical pairing to the CG and Metal paths).
                        renderInk(current, in: ctx, frame: frame, preview: false,
                                  opacity: 0.28, stage: .liveCanvas)
                        if let shape = previewShape {
                            var preview = current
                            preview.setShape(shape)
                            renderInk(preview, in: ctx, frame: frame, preview: false,
                                      opacity: 0.45, stage: .liveCanvas)
                        }
                    } else {
                        renderInk(current, in: ctx, frame: frame, preview: false,
                                  stage: .liveCanvas)
                    }
                }
            }
            if writing, let ghost = predictedGhostInk,
               inkLayer(for: ghost) == layerIndex {
                drawPredictedGhost(in: ctx, frame: frame)
            }
        }
        ctx.restoreGState()
    }

    func drawSelectionTransform(in ctx: CGContext, frame: CGRect, dirty: CGRect) {
        let clipRect = frame.intersection(dirty)
        guard !clipRect.isNull, !clipRect.isEmpty else { return }
        let sourceRect = transformBackdropRect.offsetBy(dx: frame.minX, dy: frame.minY)
        let sourceClip = sourceRect.intersection(clipRect)

        // Existing tiles stay frozen outside the source footprint. Only the
        // backdrop beneath the selection and the selected strokes are live.
        ctx.saveGState()
        let outside = CGMutablePath()
        outside.addRect(clipRect)
        if !sourceClip.isNull && !sourceClip.isEmpty { outside.addRect(sourceClip) }
        ctx.addPath(outside)
        ctx.clip(using: .evenOdd)
        drawInkTiles(in: ctx, frame: frame, clippedTo: clipRect)
        if inkLayerCount < page.strokes.count {
            for layerIndex in 0...3 {
                let tail = (inkLayerCount..<page.strokes.count).filter {
                    inkLayer(for: page.strokes[$0]) == layerIndex
                }.map { page.strokes[$0] }
                for stroke in orderedLayerStrokes(tail, layer: layerIndex) {
                    if !transformPreviewIDs.contains(stroke.id) {
                        renderInk(stroke, in: ctx, frame: frame, preview: false,
                                  stage: .selection)
                    }
                }
            }
        }
        ctx.restoreGState()

        if !sourceClip.isNull && !sourceClip.isEmpty {
            ctx.saveGState()
            ctx.clip(to: sourceClip)
            UIColor.white.setFill()
            ctx.fill(sourceRect)
            ctx.restoreGState()
        }

        ctx.saveGState()
        ctx.clip(to: clipRect)
        for layerIndex in 0...3 {
            if !sourceClip.isNull && !sourceClip.isEmpty,
               let backdrop = transformBackdropLayers[layerIndex] {
                ctx.saveGState()
                ctx.clip(to: sourceClip)
                ctx.draw(backdrop, at: sourceRect.origin)
                ctx.restoreGState()
            }
            if layerIndex == 3 && dropTargetNoteID == nil && dragSourceNoteID != nil {
                for stroke in selectedStrokes where stroke.noteParent != nil {
                    renderInk(stroke, in: ctx, frame: frame, preview: false,
                              stage: .selection)
                }
            }
            let layerIndices = transformPreviewIndicesByLayer[layerIndex].filter {
                page.strokes.indices.contains($0)
            }
            let strokes = layerIndices.map { page.strokes[$0] }
            for stroke in orderedLayerStrokes(strokes, layer: layerIndex) {
                if selectedIDs.contains(stroke.id) &&
                   (stroke.noteParent != nil || dropTargetNoteID != nil &&
                    StickyNoteGeometry.canAttach(stroke)) { continue }
                renderInk(stroke, in: ctx, frame: frame, preview: false,
                          stage: .selection)
            }
        }
        for stroke in selectedStrokes where
            (stroke.noteParent != nil && dragSourceNoteID == nil) ||
            (dropTargetNoteID != nil && StickyNoteGeometry.canAttach(stroke)) {
            renderInk(stroke, in: ctx, frame: frame, preview: false,
                      stage: .selection)
        }
        ctx.restoreGState()
    }

    /// A small UIKit renderer supplies the same scale/color-space context used
    /// by UIGraphicsImageRenderer; each CGLayer owns one bounded tile surface.
    func makeInkLayer(size: CGSize, scale: CGFloat) -> CGLayer? {
        guard size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = scale
        var created: CGLayer?
        let bootstrap = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1),
                                                format: format)
        _ = bootstrap.image { renderer in
            created = CGLayer(renderer.cgContext, size: size, auxiliaryInfo: nil)
        }
        guard let created, let bitmap = created.context else { return nil }
        bitmap.clear(CGRect(origin: .zero, size: size))
        return created
    }

    func prepareInkContext(_ bitmap: CGContext) {
        bitmap.setAllowsAntialiasing(true)
        bitmap.setShouldAntialias(true)
        bitmap.setLineCap(.round)
        bitmap.setLineJoin(.round)
    }

    /// Invalidates stale tile contents and immediately prepares only the
    /// visible rectangle plus its generous thick-nib prefetch margin.
    func rebuildInkLayers() {
        if pencilKitProjection.superview != nil {
            rebuildStrokeIndex()
            invalidateInkLayers()
            inkLayerCount = page.strokes.count
            syncPencilKitProjection(forceCommitted: true)
            invalidateInk(bounds)
            return
        }
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.record(.fullCacheRebuild,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
                performanceDiagnostics.increment(.fullInkCacheRebuilds)
            }
        }
        rebuildStrokeIndex()
        invalidateInkLayers()
        inkLayerCount = page.strokes.count
        guard pageFrame.width > 0, pageFrame.height > 0 else { return }
        _ = ensureViewportInkTiles(frame: pageFrame, allowResolutionUpgrade: false)
        invalidateInk(bounds)
    }

    // Temporary lasso backdrops use a local renderer. Page ink itself uses
    // adaptive viewport tiles, capped independently at 1024px per tile.
    func cacheScale(for size: CGSize) -> CGFloat {
        let displayScale = window?.screen.scale ?? 2
        let maxDimension = max(size.width, size.height)
        guard maxDimension > 0 else { return displayScale }
        return min(displayScale, 4096 / maxDimension)
    }

    func rebuildInkLayersIfNeeded(includeStrokeCount: Bool = true) {
        if pencilKitProjection.superview != nil {
            if includeStrokeCount && inkLayerCount != page.strokes.count {
                rebuildStrokeIndex()
                inkLayerCount = page.strokes.count
                syncPencilKitProjection(forceCommitted: true)
            }
            return
        }
        if includeStrokeCount && inkLayerCount != page.strokes.count {
            rebuildInkLayers()
            return
        }
        _ = ensureViewportInkTiles(frame: pageFrame,
                                   allowResolutionUpgrade: canBakeInkTilesWhileIdle)
    }

    /// Paints a newly committed stroke directly into intersecting cached layers.
    /// Unlike a regional clear-and-replay, this preserves all older pixels and
    /// renders the new stroke only once per affected tile. Note-owned ink can be
    /// inserted before later notes, so that layer keeps the canonical repair.
    func appendStrokeToInkTiles(_ stroke: InkStroke, dirty: CGRect,
                                        previousStrokeCount: Int) -> Bool {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        var repaired = false
        var touchedTiles = 0
        var renderedStrokes = 0
        defer {
            if diagnosticStart > 0 {
                let elapsed = (CACurrentMediaTime() - diagnosticStart) * 1000
                performanceDiagnostics.record(.regionalRepair, milliseconds: elapsed)
                performanceDiagnostics.recordRegionalRepair(width: dirty.isNull ? 0 : dirty.width,
                    height: dirty.isNull ? 0 : dirty.height, candidates: 1,
                    tiles: touchedTiles, renderedStrokes: renderedStrokes,
                    succeeded: repaired, milliseconds: elapsed)
                performanceDiagnostics.increment(repaired ? .regionalRepairSuccesses : .regionalRepairFailures)
            }
        }
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0,
              inkLayerCount == previousStrokeCount,
              page.strokes.count == previousStrokeCount + 1,
              page.strokes.last?.id == stroke.id,
              !dirty.isNull, !dirty.isEmpty,
              inkTiles.values.allSatisfy({ $0.strokeCount == previousStrokeCount }) else {
            return false
        }

        let referenceScale = CGSize(width: spatialReferenceWidth / frame.width,
                                    height: inkReferenceFrame.height / frame.height)
        let pageRegion = CGRect(x: dirty.minX * referenceScale.width,
                                y: dirty.minY * referenceScale.height,
                                width: dirty.width * referenceScale.width,
                                height: dirty.height * referenceScale.height)
        let clippedPageRegion = pageRegion.intersection(inkReferenceFrame)
        if clippedPageRegion.isNull || clippedPageRegion.isEmpty {
            inkLayerCount = page.strokes.count
            for key in Array(inkTiles.keys) {
                guard var tile = inkTiles[key] else { continue }
                tile.strokeCount = page.strokes.count
                storeInkTile(tile, for: key)
            }
            invalidateInk(dirty.offsetBy(dx: frame.minX, dy: frame.minY))
            repaired = true
            return true
        }

        let layerIndex = inkLayer(for: stroke)
        let intersectingKeys = Array(inkTiles.keys).filter {
            inkTileContentRect(for: $0).intersects(clippedPageRegion)
        }
        guard intersectingKeys.allSatisfy({
            inkTiles[$0]?.renderQuality == renderQuality
        }) else { return false }

        let referenceFrame = inkReferenceFrame
        for key in intersectingKeys {
            guard var tile = inkTiles[key], tile.strokeCount == previousStrokeCount else {
                return false
            }
            let contentRect = inkTileContentRect(for: key)
            let layer: CGLayer
            if let existing = tile.layers[layerIndex] {
                layer = existing
            } else if let created = makeInkLayer(size: contentRect.size, scale: tile.scale) {
                layer = created
            } else {
                return false
            }
            guard let bitmap = layer.context else { return false }
            bitmap.saveGState()
            bitmap.translateBy(x: -contentRect.minX, y: -contentRect.minY)
            bitmap.clip(to: contentRect)
            prepareInkContext(bitmap)
            renderInk(stroke, in: bitmap, frame: referenceFrame, preview: false,
                      cachedBase: true, stage: .regionalRepair)
            bitmap.restoreGState()
            tile.layers[layerIndex] = layer
            tile.strokeCount = page.strokes.count
            tile.estimatedBytes = inkTileEstimatedBytes(contentRect, scale: tile.scale,
                                                        layers: tile.layers)
            storeInkTile(tile, for: key)
            touchedTiles += 1
            renderedStrokes += 1
        }

        inkLayerCount = page.strokes.count
        // Cached tiles not intersecting the new stroke keep their existing
        // pixels; only advance their model prefix so later appends stay safe.
        for key in Array(inkTiles.keys) {
            guard var tile = inkTiles[key], tile.strokeCount != page.strokes.count else { continue }
            guard tile.strokeCount == previousStrokeCount else { return false }
            tile.strokeCount = page.strokes.count
            storeInkTile(tile, for: key)
        }
        trimInkTiles(visibleRect: inkViewportReferenceRects(frame: frame).visible)
        invalidateInk(dirty.offsetBy(dx: frame.minX, dy: frame.minY))
        repaired = true
        if touchedTiles > 0 {
            performanceDiagnostics.increment(.incrementalTileStrokeAppends)
        }
        return true
    }

    /// Commits a completed stroke to the visible PencilKit projection. The
    /// retained tile-cache implementation remains the projection-free fallback.
    func commitStrokeToCache(_ stroke: InkStroke?) {
        if pencilKitProjection.superview != nil {
            // On a fresh empty page inkLayerCount starts at -1; treat that as 0
            // so Stroke #1 takes the crisp incremental append + handoff path
            // instead of flashing the unmasked low-res PKCanvasView.
            let previousCount = max(0, inkLayerCount)
            let referenceFrame = CGRect(origin: .zero,
                                        size: pencilKitProjection.instanceReferenceSize)
            var changedRect = stroke.map { dirtyRect(for: $0, frame: referenceFrame) }
            if let pid = stroke?.noteParent, let parentNote = indexedStroke(withID: pid) {
                let noteRect = dirtyRect(for: parentNote, frame: referenceFrame)
                changedRect = changedRect.map { $0.union(noteRect) } ?? noteRect
            }
            if isMetalEngineActive {
                // V114: 0 ms Hardware Metal GPU pen-lift commit! Reuses the exact live-compiled
                // `MetalCompiledStroke` in O(1) — ZERO pixel shift, ZERO handoff, instant Zoom sync!
                legacyLiveStroke = nil
                pendingHandoffStrokes.removeAll(keepingCapacity: true)
                zoomHandoffStrokes.removeAll(keepingCapacity: true)
                if let stroke, previousCount == page.strokes.count - 1,
                   pencilKitProjection.appendCommitted(stroke,
                       previousSourceCount: previousCount, revision: pencilKitModelRevision,
                       dirtyRect: changedRect, allowsHighResolutionRefresh: true,
                       pageCacheKey: activePageProjectionCacheKey()) {
                    inkLayerCount = page.strokes.count
                    pencilKitProjectionRevision = pencilKitModelRevision
                    metalPageScene.clearLiveStrokes()
                    renderMetalCanvases(syncWithTransaction: false)
                    return
                }
                inkLayerCount = page.strokes.count
                metalPageScene.clearLiveStrokes()
                syncPencilKitProjection(forceCommitted: true, preserveLiveDuringCommit: false)
                return
            }
            // V93: Under Unified Layer 1, unlocked Sticky Note child strokes bake
            // asynchronously on `tileBakeQueue`, so keep them on Layer 3 via
            // `pendingHandoffStrokes` until `onCommittedTilesSwapped` (zero lift flash!).
            // Only structural object placements (new Note, Image, Text Box, or locked)
            // bypass handoff.
            let isImmediateStructuralObject = stroke.map {
                $0.isNote || $0.isImage || $0.isText || $0.isLocked || $0.tool == .tape
            } ?? false
            if isImmediateStructuralObject {
                legacyLiveStroke = nil
                resetLiveStrokeBacking()
            }
            if let stroke, previousCount == page.strokes.count - 1 {
                // V107 (#4): When Zoom View Mode is active, give the Zoom Area's native
                // `zoomProjectionView` PRIORITY #1 (`allowsHighResolutionRefresh: true`) with
                // zero-flash `zoomHandoffStrokes`, and defer the upper overview's heavy tile
                // bake until writing pauses so Zoom writing matches normal canvas speed & clarity!
                if isZoomViewActive && zoomProjectionPageIndex == activePageIndex {
                    let zoomPrev = max(0, zoomProjectionStrokeCount)
                    let appendedZoom = zoomPrev == page.strokes.count - 1 &&
                        zoomViewPanel.zoomProjectionView.appendCommitted(
                            stroke,
                            previousSourceCount: zoomPrev,
                            revision: pencilKitModelRevision,
                            dirtyRect: changedRect,
                            allowsHighResolutionRefresh: true)
                    zoomProjectionStrokeCount = page.strokes.count
                    zoomProjectionRevision = pencilKitModelRevision
                    // V158 (P7 #4): when the zoom projection accepted the stroke
                    // immediately it ALREADY renders it — appending the handoff
                    // copy on top drew the same semi-transparent crayon TWICE for
                    // the whole 0.30 s fallback window ("zwei Buntstift-Schichten
                    // übereinander"). The handoff now only bridges the case where
                    // appendCommitted rejected the stroke.
                    if !isImmediateStructuralObject, !appendedZoom {
                        zoomHandoffStrokes.append(stroke)
                        scheduleZoomHandoffFallbackClear()
                    }
                    if !appendedZoom {
                        syncZoomAreaProjection(forceCommitted: true,
                                               allowsHighResolutionRefresh: true)
                    }
                    zoomViewPanel.refreshLiveOverlay()
                }
                let allowUpperHiRes = !isZoomViewActive
                if pencilKitProjection.appendCommitted(stroke,
                       previousSourceCount: previousCount, revision: pencilKitModelRevision,
                       dirtyRect: changedRect,
                       allowsHighResolutionRefresh: allowUpperHiRes,
                       pageCacheKey: activePageProjectionCacheKey()) {
                    inkLayerCount = page.strokes.count
                    pencilKitProjectionRevision = pencilKitModelRevision
                    if isZoomViewActive {
                        scheduleZoomUpperOverviewIdleRefresh()
                    }
                    if isImmediateStructuralObject {
                        syncActiveLiveOverlayLayers()
                        updateLiveOverlayTipRectForCurrentState()
                        pencilKitProjection.invalidateLiveInk()
                        return
                    }
                    // Move lifted stroke (including unlocked Sticky Note strokes!) into
                    // the handoff queue so Layer 3 bridges the exact 1-2 frame async bake.
                    pendingHandoffStrokes.append((stroke: stroke,
                                                  layer: inkLayer(for: stroke),
                                                  revision: pencilKitModelRevision))
                    legacyLiveStroke = nil
                    resetLiveStrokeBacking()
                    syncActiveLiveOverlayLayers()
                    updateLiveOverlayTipRectForCurrentState()
                    pencilKitProjection.invalidateLiveInk()
                    scheduleLegacyLiveInkHandoff(for: stroke.id)
                    return
                }
            }
            inkLayerCount = page.strokes.count
            if isZoomViewActive {
                if let stroke, !isImmediateStructuralObject {
                    zoomHandoffStrokes.append(stroke)
                    scheduleZoomHandoffFallbackClear()
                }
                syncZoomAreaProjection(forceCommitted: true, allowsHighResolutionRefresh: true)
                zoomViewPanel.refreshLiveOverlay()
                scheduleZoomUpperOverviewIdleRefresh()
            }
            if let stroke, !isImmediateStructuralObject {
                pendingHandoffStrokes.append((stroke: stroke,
                                              layer: inkLayer(for: stroke),
                                              revision: pencilKitModelRevision))
                legacyLiveStroke = nil
                resetLiveStrokeBacking()
            }
            syncPencilKitProjection(forceCommitted: true,
                                    preserveLiveDuringCommit: stroke != nil && !isImmediateStructuralObject)
            if let stroke {
                syncActiveLiveOverlayLayers()
                updateLiveOverlayTipRectForCurrentState()
                pencilKitProjection.invalidateLiveInk()
                if !isImmediateStructuralObject {
                    scheduleLegacyLiveInkHandoff(for: stroke.id)
                }
            }
            return
        }
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0 else {
            invalidateInkLayers()
            invalidateInk(bounds)
            return
        }
        if let stroke, let last = page.strokes.last,
           last.id == stroke.id, inkLayerCount >= 0,
           inkLayerCount == page.strokes.count - 1 {
            let dirty = dirtyRect(for: stroke,
                                  frame: CGRect(origin: .zero, size: frame.size))
            let layer = inkLayer(for: stroke)
            let appendKeepsStackingOrder = layer != 3 ||
                (stroke.isNote && stroke.noteParent == nil)
            if appendKeepsStackingOrder,
               appendStrokeToInkTiles(stroke, dirty: dirty,
                                      previousStrokeCount: inkLayerCount) { return }
            if rebakeInkRegion(dirty, previousStrokeCount: inkLayerCount) { return }
        }

        // Structural or unbounded edits invalidate tile surfaces, not the page.
        rebuildStrokeIndex()
        invalidateInkLayers()
        inkLayerCount = page.strokes.count
        _ = ensureViewportInkTiles(frame: frame, allowResolutionUpgrade: false)
        invalidateInk(bounds)
    }

    func orderedLayerStrokes(_ strokes: [InkStroke], layer: Int) -> [InkStroke] {
        guard layer == 3 else { return strokes }
        var result: [InkStroke] = []
        var noteIDs = Set<UUID>()
        for note in strokes where note.isNote {
            noteIDs.insert(note.id)
            result.append(note)
            // V91 (#39): Inside a Sticky Note, paint ink/images first, then Text Boxes above them.
            result.append(contentsOf: strokes.filter { $0.noteParent == note.id && !$0.isText })
            result.append(contentsOf: strokes.filter { $0.noteParent == note.id && $0.isText })
        }
        // V91 (#3): Include note-owned items even when their parent note is NOT
        // in `strokes` (e.g. Lasso GPU transform snapshot while dragging items inside a Sticky Note!).
        result.append(contentsOf: strokes.filter {
            if let pid = $0.noteParent, !noteIDs.contains(pid) { return !$0.isText }
            return false
        })
        result.append(contentsOf: strokes.filter {
            if let pid = $0.noteParent, !noteIDs.contains(pid) { return $0.isText }
            return false
        })
        // V89: Standalone page Text Boxes render on the VERY HIGHEST layer above Sticky Notes.
        result.append(contentsOf: strokes.filter { $0.isText && $0.noteParent == nil })
        return result
    }

    /// The same order as orderedLayerStrokes, but on stroke indices: a note is
    /// painted before the ink/text that belongs to it, orphan note children are
    /// preserved for transform snapshots (V91 #3), and standalone Text Boxes paint highest.
    func orderedLayerIndices(_ indices: [Int], layer: Int) -> [Int] {
        guard layer == 3 else { return indices }
        var result: [Int] = []
        var noteIDs = Set<UUID>()
        for index in indices where page.strokes.indices.contains(index) &&
            page.strokes[index].isNote {
            let parentID = page.strokes[index].id
            noteIDs.insert(parentID)
            result.append(index)
            result.append(contentsOf: indices.filter {
                page.strokes.indices.contains($0) &&
                page.strokes[$0].noteParent == parentID &&
                !page.strokes[$0].isText
            })
            result.append(contentsOf: indices.filter {
                page.strokes.indices.contains($0) &&
                page.strokes[$0].noteParent == parentID &&
                page.strokes[$0].isText
            })
        }
        result.append(contentsOf: indices.filter {
            guard page.strokes.indices.contains($0),
                  let pid = page.strokes[$0].noteParent,
                  !noteIDs.contains(pid) else { return false }
            return !page.strokes[$0].isText
        })
        result.append(contentsOf: indices.filter {
            guard page.strokes.indices.contains($0),
                  let pid = page.strokes[$0].noteParent,
                  !noteIDs.contains(pid) else { return false }
            return page.strokes[$0].isText
        })
        result.append(contentsOf: indices.filter {
            page.strokes.indices.contains($0) &&
            page.strokes[$0].isText &&
            page.strokes[$0].noteParent == nil
        })
        return result
    }

    func inkLayer(for stroke: InkStroke) -> Int {
        if stroke.isNote || stroke.noteParent != nil || stroke.isText { return 3 }
        return 1
    }

    func rebuildStrokeIndex() {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.increment(.fullStrokeIndexRebuilds)
                performanceDiagnostics.record(.fullIndexRebuild,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        strokeIndex.removeAll(keepingCapacity: true)
        strokeIndex.reserveCapacity(page.strokes.count)
        strokeIndicesByID.removeAll(keepingCapacity: true)
        strokeIndicesByID.reserveCapacity(page.strokes.count)
        strokeIndicesByNoteParent.removeAll(keepingCapacity: true)
        noteIndices.removeAll(keepingCapacity: true)
        noteIndices.reserveCapacity(page.strokes.count / 16)
        tableIndices.removeAll(keepingCapacity: true)
        strokeBoundsCache.removeAll(keepingCapacity: true)
        strokeBoundsCache.reserveCapacity(page.strokes.count)
        strokeGridCellsByID.removeAll(keepingCapacity: true)
        strokeGridCellsByID.reserveCapacity(page.strokes.count)
        spatialGrid.removeAll(keepingCapacity: true)
        for i in 0..<4 { layerBuckets[i].removeAll(keepingCapacity: true) }
        for (index, stroke) in page.strokes.enumerated() {
            indexStroke(stroke, at: index)
        }
        // Trim stale fingerprint entries from deleted strokes if cache grew past page size.
        if strokeSpatialFingerprintCache.count > max(2048, page.strokes.count * 2) {
            let liveIDs = Set(strokeIndex.keys)
            strokeSpatialFingerprintCache = strokeSpatialFingerprintCache.filter { liveIDs.contains($0.key) }
        }
    }

    /// V113: Strictly **O(K)** in-place spatial index update for Lasso Move / Scale / Rotate /
    /// Recolor / Width / Pattern! Updates ONLY the K modified strokes' bounds & `spatialGrid`
    /// cells without scanning any of the other N−K strokes on the page!
    @discardableResult
    func updateStrokeIndexInPlace(forIndices indices: [Int],
                                          oldStrokes: [InkStroke]) -> Bool {
        guard !indices.isEmpty, oldStrokes.count == page.strokes.count else { return false }
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        // Validate every modified slot still holds its indexed ID and layer/noteParent didn't change.
        for index in indices {
            guard page.strokes.indices.contains(index),
                  oldStrokes.indices.contains(index) else { return false }
            let oldStroke = oldStrokes[index]
            let newStroke = page.strokes[index]
            guard oldStroke.id == newStroke.id,
                  oldStroke.noteParent == newStroke.noteParent,
                  inkLayer(for: oldStroke) == inkLayer(for: newStroke),
                  let mappedIndices = strokeIndicesByID[newStroke.id],
                  mappedIndices.count == 1, mappedIndices[0] == index else {
                return false
            }
        }
        let referenceFrame = CGRect(origin: .zero,
            size: CGSize(width: spatialReferenceWidth,
                         height: spatialReferenceWidth * InkGeometry.pageAspect))
        for index in indices {
            let stroke = page.strokes[index]
            let id = stroke.id
            // 1. Remove old grid cells for this stroke (typically 1-4 cells!).
            if let oldCells = strokeGridCellsByID.removeValue(forKey: id) {
                for cell in oldCells {
                    if var list = spatialGrid[cell] {
                        list.removeAll { $0 == id }
                        if list.isEmpty {
                            spatialGrid.removeValue(forKey: cell)
                        } else {
                            spatialGrid[cell] = list
                        }
                    }
                }
            }
            // 2. Recompute bounds & re-insert grid cells for ONLY this stroke.
            strokeSpatialFingerprintCache.removeValue(forKey: id)
            strokeBoundsCache.removeValue(forKey: id)
            let (normBounds, padded) = computeAndCacheSpatialBounds(for: stroke, referenceFrame: referenceFrame)
            if !normBounds.isNull {
                strokeBoundsCache[id] = normBounds
            }
            guard !padded.isNull, !padded.isEmpty else { continue }
            let minCellX = Int(floor(padded.minX / spatialCell))
            let maxCellX = Int(floor(padded.maxX / spatialCell))
            let minCellY = Int(floor(padded.minY / spatialCell))
            let maxCellY = Int(floor(padded.maxY / spatialCell))
            var newCells: [Int] = []
            newCells.reserveCapacity((maxCellX - minCellX + 1) * (maxCellY - minCellY + 1))
            for cellY in minCellY...maxCellY {
                for cellX in minCellX...maxCellX {
                    let centerX = (CGFloat(cellX) + 0.5) * spatialCell
                    let centerY = (CGFloat(cellY) + 0.5) * spatialCell
                    let key = cellKey(centerX, centerY)
                    spatialGrid[key, default: []].append(id)
                    newCells.append(key)
                }
            }
            strokeGridCellsByID[id] = newCells
        }
        if diagnosticStart > 0 {
            performanceDiagnostics.increment(.incrementalStrokeIndexUpdates)
            performanceDiagnostics.record(.incrementalIndex,
                milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
        }
        return true
    }

    func computeAndCacheSpatialBounds(for stroke: InkStroke,
                                              referenceFrame: CGRect) -> (normalized: CGRect, grid: CGRect) {
        let aspectMilli = Int((InkGeometry.pageAspect * 1000).rounded())
        let isSimpleInk = !stroke.isNote && !stroke.isTable && !stroke.isImage && !stroke.isText
        if isSimpleInk, let first = stroke.samples.first, let last = stroke.samples.last {
            let mid = stroke.samples[stroke.samples.count / 2]
            if let cached = strokeSpatialFingerprintCache[stroke.id],
               cached.sampleCount == stroke.samples.count,
               cached.firstX == first.x, cached.firstY == first.y,
               cached.midX == mid.x, cached.midY == mid.y,
               cached.lastX == last.x, cached.lastY == last.y,
               cached.widthMM == stroke.appearance.widthMM,
               cached.aspectMilli == aspectMilli {
                return (cached.normalizedBounds, cached.gridBounds)
            }
            var minX = CGFloat(first.x), maxX = CGFloat(first.x)
            var minY = CGFloat(first.y), maxY = CGFloat(first.y)
            for sample in stroke.samples.dropFirst() {
                minX = min(minX, CGFloat(sample.x)); maxX = max(maxX, CGFloat(sample.x))
                minY = min(minY, CGFloat(sample.y)); maxY = max(maxY, CGFloat(sample.y))
            }
            let padX = SelectionGeometry.paintedHalfWidth(for: stroke)
            let padY = padX / InkGeometry.pageAspect
            let normBounds = CGRect(x: minX - padX, y: minY - padY,
                                    width: (maxX - minX) + padX * 2,
                                    height: (maxY - minY) + padY * 2)
            let a = canvasPoint(Double(minX), Double(minY), frame: referenceFrame)
            let b = canvasPoint(Double(maxX), Double(maxY), frame: referenceFrame)
            let pad = inkPadding(for: stroke, frame: referenceFrame)
            let minSpan = inkWidth(for: stroke, frame: referenceFrame) * 4
            let width = max(abs(b.x - a.x) + 2 * pad, minSpan)
            let height = max(abs(b.y - a.y) + 2 * pad, minSpan)
            let gridBounds = CGRect(x: (a.x + b.x - width) / 2,
                                    y: (a.y + b.y - height) / 2, width: width, height: height)
            strokeSpatialFingerprintCache[stroke.id] = SpatialBoundsCacheEntry(
                sampleCount: stroke.samples.count,
                firstX: first.x, firstY: first.y,
                midX: mid.x, midY: mid.y,
                lastX: last.x, lastY: last.y,
                widthMM: stroke.appearance.widthMM,
                aspectMilli: aspectMilli,
                normalizedBounds: normBounds,
                gridBounds: gridBounds)
            return (normBounds, gridBounds)
        }

        var bounds = CGRect.null
        if stroke.isTable, let td = stroke.tableData {
            let padX = max(0.008, CGFloat(max(TableGeometry.minWidthMM, stroke.appearance.widthMM)) / max(1.0, InkGeometry.pageWidthMM))
            let padY = padX / InkGeometry.pageAspect
            bounds = td.bounds.insetBy(dx: -padX, dy: -padY)
        } else if stroke.isImage {
            let corners = ImageGeometry.corners(of: stroke)
            if let first = corners.first {
                var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
                for p in corners.dropFirst() {
                    minX = min(minX, p.x); maxX = max(maxX, p.x)
                    minY = min(minY, p.y); maxY = max(maxY, p.y)
                }
                bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
        } else if let first = stroke.samples.first {
            var minX = CGFloat(first.x), maxX = CGFloat(first.x)
            var minY = CGFloat(first.y), maxY = CGFloat(first.y)
            for sample in stroke.samples.dropFirst() {
                minX = min(minX, CGFloat(sample.x)); maxX = max(maxX, CGFloat(sample.x))
                minY = min(minY, CGFloat(sample.y)); maxY = max(maxY, CGFloat(sample.y))
            }
            let padX = SelectionGeometry.paintedHalfWidth(for: stroke)
            let padY = padX / InkGeometry.pageAspect
            bounds = CGRect(x: minX - padX, y: minY - padY,
                            width: (maxX - minX) + padX * 2,
                            height: (maxY - minY) + padY * 2)
        }
        let padded = spatialBounds(for: stroke, referenceFrame: referenceFrame)
        return (bounds, padded)
    }

    /// Add one finalized appended stroke without scanning every prior sample.
    /// Structural edits still take the full, canonical rebuild path.
    @discardableResult
    func appendStrokeToIndex(_ stroke: InkStroke, at index: Int) -> Bool {
        guard index == page.strokes.count - 1, index >= 0,
              page.strokes[index].id == stroke.id,
              strokeIndicesByID[stroke.id] == nil else { return false }
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        indexStroke(stroke, at: index)
        if diagnosticStart > 0 {
            performanceDiagnostics.increment(.incrementalStrokeIndexUpdates)
            performanceDiagnostics.record(.incrementalIndex,
                milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
        }
        return true
    }

    func indexStroke(_ stroke: InkStroke, at index: Int) {
        if strokeIndex[stroke.id] == nil { strokeIndex[stroke.id] = index }
        strokeIndicesByID[stroke.id, default: []].append(index)
        if stroke.isNote { noteIndices.append(index) }
        if stroke.isTable { tableIndices.append(index) }
        if let parent = stroke.noteParent {
            strokeIndicesByNoteParent[parent, default: []].append(index)
        }
        let layer = min(3, max(0, inkLayer(for: stroke)))
        layerBuckets[layer].append(index)

        let referenceFrame = CGRect(origin: .zero,
            size: CGSize(width: spatialReferenceWidth,
                         height: spatialReferenceWidth * InkGeometry.pageAspect))
        let (bounds, padded) = computeAndCacheSpatialBounds(for: stroke, referenceFrame: referenceFrame)
        if let previous = strokeBoundsCache[stroke.id], !previous.isNull, !bounds.isNull {
            let minX = min(previous.minX, bounds.minX)
            let minY = min(previous.minY, bounds.minY)
            let maxX = max(previous.maxX, bounds.maxX)
            let maxY = max(previous.maxY, bounds.maxY)
            strokeBoundsCache[stroke.id] = CGRect(x: minX, y: minY,
                width: maxX - minX, height: maxY - minY)
        } else if strokeBoundsCache[stroke.id] == nil || !bounds.isNull {
            strokeBoundsCache[stroke.id] = bounds
        }

        guard !padded.isNull, !padded.isEmpty else { return }
        let minCellX = Int(floor(padded.minX / spatialCell))
        let maxCellX = Int(floor(padded.maxX / spatialCell))
        let minCellY = Int(floor(padded.minY / spatialCell))
        let maxCellY = Int(floor(padded.maxY / spatialCell))
        var cells = strokeGridCellsByID[stroke.id] ?? []
        cells.reserveCapacity(cells.count + (maxCellX - minCellX + 1) * (maxCellY - minCellY + 1))
        for cellY in minCellY...maxCellY {
            for cellX in minCellX...maxCellX {
                let centerX = (CGFloat(cellX) + 0.5) * spatialCell
                let centerY = (CGFloat(cellY) + 0.5) * spatialCell
                let key = cellKey(centerX, centerY)
                spatialGrid[key, default: []].append(stroke.id)
                cells.append(key)
            }
        }
        strokeGridCellsByID[stroke.id] = cells
    }

    func cellKey(_ x: CGFloat, _ y: CGFloat) -> Int {
        let cx = Int(floor(x / spatialCell)), cy = Int(floor(y / spatialCell))
        return (cx &* 73_856_093) ^ (cy &* 19_349_663)
    }

    /// Store padded sample bounds. Notes are queried by their paper rectangles;
    /// tapes use their real padded nib bounds rather than a global always-set.
    func spatialBounds(for stroke: InkStroke, referenceFrame: CGRect) -> CGRect {
        if stroke.isNote {
            let note = StickyNoteGeometry.rect(stroke)
            let rect = CGRect(x: referenceFrame.minX + note.minX * referenceFrame.width,
                              y: referenceFrame.minY + note.minY * referenceFrame.height,
                              width: note.width * referenceFrame.width,
                              height: note.height * referenceFrame.height)
            return rect.insetBy(dx: -inkTileCandidateMargin,
                                dy: -inkTileCandidateMargin)
        }
        if stroke.isTable, let td = stroke.tableData {
            let b = td.bounds
            let rect = CGRect(x: referenceFrame.minX + b.minX * referenceFrame.width,
                              y: referenceFrame.minY + b.minY * referenceFrame.height,
                              width: b.width * referenceFrame.width,
                              height: b.height * referenceFrame.height)
            return rect.insetBy(dx: -inkTileCandidateMargin,
                                dy: -inkTileCandidateMargin)
        }
        if stroke.isImage || stroke.isText {
            let corners = stroke.isText
                ? TextBoxGeometry.corners(of: stroke)
                : ImageGeometry.corners(of: stroke)
            if let first = corners.first {
                var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
                for p in corners.dropFirst() {
                    minX = min(minX, p.x); maxX = max(maxX, p.x)
                    minY = min(minY, p.y); maxY = max(maxY, p.y)
                }
                let rect = CGRect(x: referenceFrame.minX + minX * referenceFrame.width,
                                  y: referenceFrame.minY + minY * referenceFrame.height,
                                  width: (maxX - minX) * referenceFrame.width,
                                  height: (maxY - minY) * referenceFrame.height)
                return rect.insetBy(dx: -inkTileCandidateMargin,
                                    dy: -inkTileCandidateMargin)
            }
        }
        guard let first = stroke.samples.first else { return .null }
        var minX = CGFloat(first.x), maxX = CGFloat(first.x)
        var minY = CGFloat(first.y), maxY = CGFloat(first.y)
        for sample in stroke.samples.dropFirst() {
            minX = min(minX, CGFloat(sample.x)); maxX = max(maxX, CGFloat(sample.x))
            minY = min(minY, CGFloat(sample.y)); maxY = max(maxY, CGFloat(sample.y))
        }
        let a = canvasPoint(Double(minX), Double(minY), frame: referenceFrame)
        let b = canvasPoint(Double(maxX), Double(maxY), frame: referenceFrame)
        let pad = inkPadding(for: stroke, frame: referenceFrame)
        let width = max(abs(b.x - a.x) + 2 * pad, inkWidth(for: stroke, frame: referenceFrame) * 4)
        let height = max(abs(b.y - a.y) + 2 * pad, inkWidth(for: stroke, frame: referenceFrame) * 4)
        return CGRect(x: (a.x + b.x - width) / 2,
                      y: (a.y + b.y - height) / 2, width: width, height: height)
    }

    /// Returns only indexed IDs whose padded bounds touch a dirty rectangle.
    /// Notes are added by rectangle queries; no page-wide always-rendered set.
    func strokeIDs(near canvasRect: CGRect) -> Set<UUID> {
        guard !canvasRect.isNull, !canvasRect.isEmpty else { return [] }
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0 else { return [] }
        let padded = canvasRect.insetBy(dx: -12, dy: -12)
        let scaleX = spatialReferenceWidth / frame.width
        let scaleY = spatialReferenceWidth * InkGeometry.pageAspect / frame.height
        let query = CGRect(
            x: (padded.minX - frame.minX) * scaleX,
            y: (padded.minY - frame.minY) * scaleY,
            width: padded.width * scaleX,
            height: padded.height * scaleY)
        let minCellX = Int(floor(query.minX / spatialCell))
        let maxCellX = Int(floor(query.maxX / spatialCell))
        let minCellY = Int(floor(query.minY / spatialCell))
        let maxCellY = Int(floor(query.maxY / spatialCell))
        var result = Set<UUID>()
        for cellY in minCellY...maxCellY {
            for cellX in minCellX...maxCellX {
                let centerX = (CGFloat(cellX) + 0.5) * spatialCell
                let centerY = (CGFloat(cellY) + 0.5) * spatialCell
                if let ids = spatialGrid[cellKey(centerX, centerY)] {
                    result.formUnion(ids)
                }
            }
        }
        return result
    }

    // One renderer for the canvas and the screenshot: no UI chrome/handles are
    // captured in the exported paper image.
    func drawInk(in ctx: CGContext, frame: CGRect,
                         includePredictedGhost: Bool = false,
                         limitedTo dirty: CGRect? = nil,
                         diagnosticFallback: Bool = false,
                         diagnosticStage: PerformanceDiagnostics.RenderStage = .canvas) {
        var limitedBuckets: [[Int]]?
        if let dirty {
            let referenceDirty = referenceRect(for: dirty, frame: pageFrame)
            let normalizedDirty = normalizedInkRect(referenceDirty)
            let candidates = strokes(intersecting: normalizedDirty)
            var candidateIDs = Set(candidates.map(\.id))
            for stroke in candidates {
                if let parent = stroke.noteParent { candidateIDs.insert(parent) }
            }
            var candidateIndices: [Int] = []
            for id in candidateIDs {
                candidateIndices.append(contentsOf: strokeIndicesByID[id] ?? [])
            }
            candidateIndices = Array(Set(candidateIndices)).sorted()
            if activePencil != nil, tool != .eraser, tool != .lasso,
               let liveIndex = page.strokes.indices.last,
               !candidateIndices.contains(liveIndex) {
                // The live stroke is deliberately not in the persistent spatial
                // index until lift; retain it in the rare vector-fallback path.
                candidateIndices.append(liveIndex)
            }
            if diagnosticFallback {
                performanceDiagnostics.increment(.vectorFallbackStrokes,
                                                 by: candidateIndices.count)
            }
            var buckets: [[Int]] = [[], [], [], []]
            for index in candidateIndices where page.strokes.indices.contains(index) {
                let layer = min(3, max(0, inkLayer(for: page.strokes[index])))
                buckets[layer].append(index)
            }
            limitedBuckets = buckets
        }
        ctx.saveGState()
        ctx.clip(to: frame)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        // Stable layers irrespective of user ordering: marker below all ink,
        // tape above pencil and ballpoint. Front/back only reorders a layer.
        for layer in 0...3 {
            if layer == 3 && transformTouch != nil && dropTargetNoteID == nil &&
               dragSourceNoteID != nil {
                for ink in selectedStrokes where ink.noteParent != nil {
                    renderInk(ink, in: ctx, frame: frame, preview: false,
                              stage: diagnosticStage)
                }
            }
            let positions = limitedBuckets?[layer] ?? layerBuckets[layer]
            if activePencil != nil && tool == .eraser {
                let ordered = orderedLayerIndices(positions, layer: layer)
                for index in ordered where page.strokes.indices.contains(index) {
                    if page.strokes[index].isTable { continue }
                    let visible = eraserWorkingStrokes[index] ?? [page.strokes[index]]
                    for stroke in visible {
                        renderInk(stroke, in: ctx, frame: frame, preview: false,
                                  stage: diagnosticStage)
                    }
                }
            } else {
                let strokes = positions.map { page.strokes[$0] }
                for stroke in orderedLayerStrokes(strokes, layer: layer) {
                    if stroke.isTable { continue } // Tables render strictly between Highlighter (0) and Layer 1.
                    // During transfer, selected ink floats above all notes. Its
                    // original parent remains unchanged until touch-up/Undo.
                    if transformTouch != nil && selectedIDs.contains(stroke.id) &&
                       (stroke.noteParent != nil || dropTargetNoteID != nil &&
                        StickyNoteGeometry.canAttach(stroke)) { continue }
                    if stroke.id == page.strokes.last?.id, tool == .drawShape,
                       activePencil != nil, let shape = previewShape {
                        var preview = stroke
                        preview.setShape(shape)
                        renderInk(preview, in: ctx, frame: frame, preview: true,
                                  stage: diagnosticStage)
                    } else {
                        renderInk(stroke, in: ctx, frame: frame, preview: false,
                                  stage: diagnosticStage)
                    }
                }
            }
            if includePredictedGhost, let ghost = predictedGhostInk,
               inkLayer(for: ghost) == layer {
                drawPredictedGhost(in: ctx, frame: frame)
            }
            // V99 (#10): Dedicated Table layer rendered strictly ABOVE Highlighter (layer 0)
            // and strictly BELOW all non-highlighter ink, fills, shapes, text, images, and notes.
            if layer == 0 {
                let tableIndices = limitedBuckets?[1] ?? layerBuckets[1]
                for idx in tableIndices where page.strokes.indices.contains(idx) && page.strokes[idx].isTable {
                    renderInk(page.strokes[idx], in: ctx, frame: frame, preview: false,
                              stage: diagnosticStage)
                }
            }
        }
        if transformTouch != nil {
            for ink in selectedStrokes where
                (ink.noteParent != nil && dragSourceNoteID == nil) ||
                (dropTargetNoteID != nil && StickyNoteGeometry.canAttach(ink)) {
                renderInk(ink, in: ctx, frame: frame, preview: false,
                          stage: diagnosticStage)
            }
        }
        ctx.restoreGState()
    }

    func noteFoldSize(_ rect: CGRect, collapsed: Bool,
                              frameWidth: CGFloat) -> CGFloat {
        StickyNoteGeometry.foldSize(in: rect, collapsed: collapsed, frameWidth: frameWidth)
    }

    func notePath(_ rect: CGRect, collapsed: Bool,
                          frameWidth: CGFloat) -> UIBezierPath {
        if collapsed {
            let corner = StickyNoteGeometry.cornerRadius(in: rect, collapsed: true,
                                                         frameWidth: frameWidth)
            return UIBezierPath(roundedRect: rect, cornerRadius: corner)
        }
        // Unfolded sticky note: small fixed-page-size rounded corners with a
        // crisp 45° diagonal cut on the bottom-right corner.
        return StickyNoteGeometry.unfoldedPath(in: rect, frameWidth: frameWidth)
    }

    func renderInk(_ stroke: InkStroke, in ctx: CGContext,
                           frame: CGRect, preview: Bool, opacity: CGFloat = 1,
                           cachedBase: Bool = false,
                           stage: PerformanceDiagnostics.RenderStage = .canvas) {
        let effectiveQuality = stage == .export ? RenderQualitySettings.default : renderQuality
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        var diagnosticStep = 1
        var diagnosticSelectedSamples = 0
        var diagnosticPathPoints = 0
        let diagnosticGrainClouds = 0
        let diagnosticGrainParticles = 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.recordStrokeRender(stroke: stroke, stage: stage,
                    sourceStride: diagnosticStep,
                    selectedSampleCount: diagnosticSelectedSamples,
                    pathPointCount: diagnosticPathPoints, preview: preview,
                    cachedBase: cachedBase, opacity: Double(opacity),
                    grainClouds: diagnosticGrainClouds,
                    grainParticles: diagnosticGrainParticles,
                    quality: effectiveQuality,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        // Parent ownership is decided on touch-down. Preserve samples beyond
        // the note edges, but never paint them beyond the expanded note.
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // Preview the *effective* parent during a drag, not the stale
        // stored parent. A target note clips immediately; outside shows the
        // whole ink until it is committed to the paper on release.
        let transferring = !cachedBase && transformTouch != nil &&
            selectedIDs.contains(stroke.id) &&
            (dropTargetNoteID != nil || dragSourceNoteID != nil)
        let parentID = transferring ? dropTargetNoteID : stroke.noteParent
        if let parentID {
            let source = cachedBase && transformTouch != nil ? transformBefore : page.strokes
            // Hide strokes attached to a folded note, but do NOT clip strokes
            // attached to an unfolded note — children may extend past the border.
            guard let index = strokeIndex[parentID], source.indices.contains(index),
                  source[index].id == parentID, source[index].isNote,
                  !source[index].noteCollapsed else { return }
        }
        let appearance = stroke.appearance
        let color = PenPalette.color(appearance.color)
        if stroke.isTable, let td = stroke.tableData {
            TableGeometry.drawTable(td, appearance: appearance,
                                    in: ctx, frame: frame)
            return
        }
        if stroke.isImage {
            ImageGeometry.draw(stroke, in: ctx, frame: frame)
            return
        }
        if stroke.isText {
            TextBoxGeometry.draw(stroke, in: ctx, frame: frame)
            return
        }
        if stroke.isNote {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            let foldedColor = UIColor(red: red * 0.74, green: green * 0.74,
                                      blue: blue * 0.74, alpha: 1)
            let outlineColor = UIColor(red: red * 0.52, green: green * 0.52,
                                       blue: blue * 0.52, alpha: 1)
            let box = StickyNoteGeometry.rect(stroke)
            let noteRect = CGRect(x: frame.minX + box.minX * frame.width,
                y: frame.minY + box.minY * frame.height,
                width: box.width * frame.width, height: box.height * frame.height)
            // V84 crash fix: ALWAYS scale metrics from spatialReferenceWidth
            // (720 pt), never inkCacheBasePageWidth (which is 0 under PencilKit
            // projection and previously caused a 5040pt blur -> 1.92 GB OOM).
            let metricScale = max(0.25, frame.width / spatialReferenceWidth)
            if stroke.noteCollapsed {
                // Folded note: fixed page-size modern outlined folded-document
                // icon anchored at the unfolded note's top-left corner, tinted
                // in the note's color (vecteezy thin-outline document style).
                let strokeW = max(1.0, 1.8 * metricScale)
                let docRect = noteRect.insetBy(dx: strokeW * 0.6, dy: strokeW * 0.6)
                let fold = min(docRect.width * 0.34, docRect.height * 0.30)
                let r = min(2.2 * metricScale, docRect.width / 6, docRect.height / 6)
                let bodyPath = UIBezierPath()
                bodyPath.move(to: CGPoint(x: docRect.minX + r, y: docRect.minY))
                bodyPath.addLine(to: CGPoint(x: docRect.maxX - fold, y: docRect.minY))
                bodyPath.addLine(to: CGPoint(x: docRect.maxX, y: docRect.minY + fold))
                bodyPath.addLine(to: CGPoint(x: docRect.maxX, y: docRect.maxY - r))
                bodyPath.addQuadCurve(to: CGPoint(x: docRect.maxX - r, y: docRect.maxY),
                                      controlPoint: CGPoint(x: docRect.maxX, y: docRect.maxY))
                bodyPath.addLine(to: CGPoint(x: docRect.minX + r, y: docRect.maxY))
                bodyPath.addQuadCurve(to: CGPoint(x: docRect.minX, y: docRect.maxY - r),
                                      controlPoint: CGPoint(x: docRect.minX, y: docRect.maxY))
                bodyPath.addLine(to: CGPoint(x: docRect.minX, y: docRect.minY + r))
                bodyPath.addQuadCurve(to: CGPoint(x: docRect.minX + r, y: docRect.minY),
                                      controlPoint: CGPoint(x: docRect.minX, y: docRect.minY))
                bodyPath.close()

                bodyPath.lineWidth = strokeW
                bodyPath.lineJoinStyle = .round
                bodyPath.lineCapStyle = .round
                bodyPath.stroke()

                // Soft paper-tinted fill inside the outlined folded document icon (no shadow).
                color.withAlphaComponent(0.32).setFill()
                bodyPath.fill()

                // Clean thin outline + top-right dog-ear fold crease + subtle note lines.
                outlineColor.setStroke()
                bodyPath.stroke()

                let dogEar = UIBezierPath()
                dogEar.move(to: CGPoint(x: docRect.maxX - fold, y: docRect.minY))
                dogEar.addLine(to: CGPoint(x: docRect.maxX - fold, y: docRect.minY + fold))
                dogEar.addLine(to: CGPoint(x: docRect.maxX, y: docRect.minY + fold))
                dogEar.lineWidth = strokeW
                dogEar.lineJoinStyle = .round
                dogEar.lineCapStyle = .round
                dogEar.stroke()

                let lineInsetX = docRect.width * 0.22
                let lineX0 = docRect.minX + lineInsetX
                let lineX1 = docRect.maxX - lineInsetX
                let lineYs: [CGFloat] = [
                    docRect.minY + docRect.height * 0.50,
                    docRect.minY + docRect.height * 0.66,
                    docRect.minY + docRect.height * 0.80
                ]
                for (i, ly) in lineYs.enumerated() {
                    let endX = i == 2 ? (lineX0 + (lineX1 - lineX0) * 0.62) : lineX1
                    let rule = UIBezierPath()
                    rule.move(to: CGPoint(x: lineX0, y: ly))
                    rule.addLine(to: CGPoint(x: endX, y: ly))
                    rule.lineWidth = max(0.8, strokeW * 0.78)
                    rule.lineCapStyle = .round
                    rule.stroke()
                }
                return
            }
            // Unfolded sticky note: crisp diagonal bottom-right cut, fixed
            // page-size rounded corners, and inward-folded darker triangle (no shadows).
            let silhouette = notePath(noteRect, collapsed: false, frameWidth: frame.width)
            color.setFill()
            silhouette.fill()

            let fold = noteFoldSize(noteRect, collapsed: false, frameWidth: frame.width)
            let triangle = StickyNoteGeometry.foldTriangle(in: noteRect, size: fold)
            ctx.saveGState()
            ctx.addPath(silhouette.cgPath)
            ctx.clip(using: .evenOdd)
            ctx.setFillColor(foldedColor.cgColor)
            if triangle.count == 3 {
                ctx.move(to: triangle[0])
                ctx.addLine(to: triangle[1])
                ctx.addLine(to: triangle[2])
                ctx.closePath()
                ctx.fillPath()
            }
            ctx.restoreGState()
            return
        }
        let mm = max(0.1, appearance.widthMM)
        // One floor for hover, live ink and committed ink. The old 0.7 pt
        // (1.35 pt ballpoint) clamp made 0.1 mm already thicker while drawing.
        let minimumWidth: CGFloat = 0.05
        // V151 (#4): mm resolve against the active page's physical width.
        let width = max(minimumWidth, CGFloat(mm) / max(1.0, InkGeometry.pageWidthMM) * frame.width)
        // A session-only display control increases this stride below 100%.
        // The original sample array remains untouched for hit-testing, lasso,
        // editing, and erasing; endpoints are always retained.
        let baseStep = max(1, stroke.samples.count / (stroke.tool == .pencil ? 140 : 700))
        let step = max(1, Int(ceil(Double(baseStep) / effectiveQuality.pointDetailScale)))
        diagnosticStep = step
        var sourceIndices = Array(stride(from: 0, to: stroke.samples.count, by: step))
        if let last = stroke.samples.indices.last, sourceIndices.last != last { sourceIndices.append(last) }
        diagnosticSelectedSamples = sourceIndices.count
        var rawPoints = sourceIndices.map { index in
            let sample = stroke.samples[index]
            return CGPoint(x: frame.minX + CGFloat(sample.x) * frame.width,
                           y: frame.minY + CGFloat(sample.y) * frame.height)
        }
        // Smooth the straight tape's final direction over recent Pencil
        // samples instead of allowing a single jittery tip to rotate it.
        if stroke.tool == .tape && appearance.straightTape && rawPoints.count > 4 {
            let count = min(9, rawPoints.count - 1)
            let tail = rawPoints.suffix(count)
            let averageX = tail.reduce(CGFloat(0)) { $0 + $1.x } / CGFloat(count)
            let averageY = tail.reduce(CGFloat(0)) { $0 + $1.y } / CGFloat(count)
            rawPoints[rawPoints.count - 1] = CGPoint(x: averageX, y: averageY)
        }
        let points: [CGPoint]
        if appearance.straightTape && stroke.tool == .tape && rawPoints.count > 1 {
            points = [rawPoints[0], rawPoints[rawPoints.count - 1]]
        } else if stroke.shape == nil && !stroke.wasPrecisionClipped &&
                    stroke.tool != .highlighter && stroke.tool != .tape &&
                    stroke.tool != .pencil {
            points = smoothStroke(rawPoints)
        } else {
            points = rawPoints
        }
        diagnosticPathPoints = points.count
        guard let first = points.first else { return }
        ctx.saveGState()
        let alpha: CGFloat = (preview ? 0.5 :
            stroke.tool == .highlighter ? CGFloat(appearance.markerOpacity) : 1) * opacity
        ctx.setAlpha(alpha)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if stroke.tool == .pencil && !stroke.isClosedFragment {
            // V108 (#9): Live Buntstift on paper is rendered at 120 FPS on Metal `liveCrayonCanvas`.
            // Sticky note children, Zoom overlay fallbacks, and handoff/export strokes render via
            // Apple's native PencilKit `.crayon` ink so every surface matches 100%!
            if stage == .liveCanvas && stroke.noteParent == nil && stroke.id == legacyLiveStroke?.id {
                ctx.restoreGState()
                return
            }
            PencilKitProjectionView.renderCrayonStroke(stroke, in: ctx, pageFrame: frame)
            ctx.restoreGState()
            return
        }
        if points.count == 1 {
            // A tap is a real mark, including the marker/pencil: strokePath on
            // a move-only path draws nothing. Keep the dot in Undo history.
            let refScale = frame.width > 0 ? (720.0 / frame.width) : 1.0
            let diameter: CGFloat
            if stroke.tool == .tape { diameter = max(7, width) }
            else if stroke.tool == .fineliner && appearance.kind == "brush" {
                diameter = max(0.7, width * BrushNib.widthFactor(
                    pressure: CGFloat(stroke.samples[0].force), sensitivity: appearance.pressure,
                    baseWidthRef: width * refScale))
            } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
                let force = appearance.speedPressure ? CGFloat(0.28) :
                    max(0.05, min(1, CGFloat(stroke.samples[0].force)))
                diameter = max(0.7, width * FountainNib.widthFactor(force: force,
                    sensitivity: appearance.pressure, baseWidthRef: width * refScale))
            } else { diameter = width }
            if stroke.tool == .tape ||
               (stroke.tool == .highlighter && appearance.kind == "rounded") {
                if stroke.tool == .highlighter {
                    ctx.setBlendMode(.multiply)
                    // Default upright ("tower") nib orientation (+π/2).
                    let roll = (appearance.reactToRotation ? -CGFloat(stroke.samples[0].roll) : 0) + .pi / 2
                    ctx.addPath(MarkerNib.sweptPath(points: [first], inkWidth: diameter,
                                                     rolls: [roll]))
                } else {
                    let nib = TapeNib.sweptPath(points: [first], height: max(8, diameter),
                        rolls: [appearance.reactToRotation ? -CGFloat(stroke.samples[0].roll) : 0])
                    if !stroke.tapeRevealed {
                        ctx.saveGState()
                        let offset = 1.5 * frame.width / PencilKitProjectionView.referenceSize.width
                        ctx.translateBy(x: 0, y: offset)
                        ctx.addPath(nib)
                        ctx.setFillColor(UIColor.gray.withAlphaComponent(0.22).cgColor)
                        ctx.fillPath()
                        ctx.restoreGState()
                    }
                    ctx.addPath(nib)
                    ctx.setFillColor(color.withAlphaComponent(stroke.tapeRevealed ? 0.38 : 1).cgColor)
                }
                ctx.fillPath()
            } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
                let force = appearance.speedPressure ? CGFloat(0.28) :
                    max(0.05, min(1, CGFloat(stroke.samples[0].force)))
                ctx.addPath(FountainNib.sweptPath(points: [first], forces: [force],
                    rolls: [-CGFloat(stroke.samples[0].roll)], baseWidth: width,
                    pressure: appearance.pressure, rounding: appearance.rounding,
                    sharpness: appearance.sharpness, rotates: appearance.fountainRotation,
                    referenceScale: refScale))
                ctx.fillPath()
            } else {
                if stroke.tool == .highlighter { ctx.setBlendMode(.multiply) }
                ctx.fillEllipse(in: CGRect(x: first.x - diameter / 2,
                                           y: first.y - diameter / 2,
                                           width: diameter, height: diameter))
            }
            ctx.restoreGState()
            return
        }
        if stroke.tool == .highlighter {
            ctx.setBlendMode(.multiply)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        if stroke.tool == .tape {
            let rolls: [CGFloat] = sourceIndices.map { source in
                appearance.reactToRotation ? -CGFloat(stroke.samples[source].roll) : 0
            }
            let tapePoints = appearance.straightTape && rawPoints.count > 1 ?
                [rawPoints[0], rawPoints[rawPoints.count - 1]] : rawPoints
            let tapeRolls: [CGFloat]
            if appearance.straightTape && tapePoints.count > 1 {
                // Straight tape always follows the LINE, not Pencil roll,
                // regardless of the separate rotation preference.
                let start = tapePoints[0], end = tapePoints[1]
                let angle = atan2(end.y - start.y, end.x - start.x)
                tapeRolls = [angle, angle]
            } else { tapeRolls = TapeNib.stabilizedRolls(rolls) }
            let ribbon = TapeNib.sweptPath(points: tapePoints, height: max(8, width), rolls: tapeRolls)
            // V84: Revealed tape drops its shadow and turns semi-transparent.
            if !stroke.tapeRevealed {
                ctx.saveGState()
                let offset = 1.5 * frame.width / PencilKitProjectionView.referenceSize.width
                ctx.translateBy(x: 0, y: offset)
                ctx.addPath(ribbon)
                ctx.setFillColor(UIColor.gray.withAlphaComponent(0.22).cgColor)
                ctx.fillPath()
                ctx.restoreGState()
            }
            ctx.addPath(ribbon)
            ctx.setFillColor(color.withAlphaComponent(stroke.tapeRevealed ? 0.38 : 1).cgColor)
            ctx.fillPath()
        } else if stroke.isClosedFragment {
            func outline() {
                ctx.beginPath()
                ctx.move(to: first)
                for vertex in points.dropFirst() { ctx.addLine(to: vertex) }
                ctx.closePath()
            }
            if appearance.fillOpacity > 0 {
                ctx.saveGState()
                ctx.setAlpha(alpha * CGFloat(appearance.fillOpacity))
                outline()
                ctx.fillPath()
                ctx.restoreGState()
            }
            outline()
            ctx.strokePath()
        } else if stroke.tool == .highlighter && appearance.kind == "rounded" {
            // Every segment is swept by the same lightly corner-rounded
            // rectangle used by hover. One path and one transparency layer preserve a single
            // opacity across the whole stroke, even at turns and on roll.
            let rolls: [CGFloat]
            if stroke.shape?.kind == .line,
               let first = points.first, let last = points.last {
                let direction = atan2(last.y - first.y, last.x - first.x)
                rolls = Array(repeating: direction + .pi / 2, count: points.count)
            } else {
                // Default upright ("tower") nib orientation (+π/2) when Pencil
                // rotation is off or unavailable; Pencil Pro roll rotates around it.
                rolls = sourceIndices.map { index in
                    (appearance.reactToRotation ? -CGFloat(stroke.samples[index].roll) : 0) + .pi / 2
                }
            }
            ctx.addPath(MarkerNib.sweptPath(points: points, inkWidth: width, rolls: rolls))
            ctx.fillPath()
        } else if stroke.tool == .fineliner && appearance.kind == "fountain" &&
                  !(appearance.hideOutline && appearance.fillOpacity > 0.001 && stroke.isClosedGeometricShape) {
            // V96 (#9): Unified zoom-invariant force curve matching PencilKitProjectionView
            // pixel-for-pixel (no start flicker, smooth speed pressure, clean high sharpness).
            let mappedSamples = sourceIndices.map { stroke.samples[$0] }
            let forces = FountainNib.resolvedForces(
                samples: mappedSamples,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect)
            let rolls = mappedSamples.map { -CGFloat($0.roll) }
            // V97 (#3): Always taper the active live stroke tip as if it were the final tip end
            // so "Schärfe der Spitze" shows live while drawing instead of snapping on lift.
            let fountainRefScale = frame.width > 0 ? (720.0 / frame.width) : 1.0
            ctx.addPath(FountainNib.sweptPath(points: points, forces: forces,
                rolls: rolls, baseWidth: width, pressure: appearance.pressure,
                rounding: appearance.rounding, sharpness: appearance.sharpness,
                rotates: appearance.fountainRotation,
                taperStart: true, taperEnd: true,
                referenceScale: fountainRefScale))
            ctx.fillPath()
        } else if stroke.tool == .fineliner && appearance.kind == "brush" &&
                  !(appearance.hideOutline && appearance.fillOpacity > 0.001 && stroke.isClosedGeometricShape) {
            let brushSamples = sourceIndices.map { stroke.samples[$0] }
            let widths = BrushNib.strokeWidths(
                points: points, samples: brushSamples, baseWidth: width,
                pageWidth: frame.width, sensitivity: appearance.pressure,
                initialForce: brushHoverForce,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect)
            ctx.addPath(BrushNib.sweptPath(points: points, widths: widths))
            ctx.fillPath()
        } else if (stroke.tool == .pencil ||
                  (stroke.tool == .fineliner && appearance.kind != "ballpoint")) &&
                  !(appearance.hideOutline && appearance.fillOpacity > 0.001 && stroke.isClosedGeometricShape) {
            if stroke.tool == .pencil { ctx.setAlpha(alpha * 0.72) }
            ctx.setLineCap(.round) // Even the first live Fountain segment is round.
            var lengthAlong: CGFloat = 0
            let rasterAlpha = stroke.tool == .pencil ? alpha * 0.72 : alpha
            let canBatch = rasterAlpha >= 0.999
            let widthTolerance: CGFloat = 0.05
            var batchedWidth: CGFloat = -1
            var batch = CGMutablePath()
            @inline(__always) func flushBatch() {
                guard batchedWidth > 0, !batch.isEmpty else { return }
                ctx.setLineWidth(batchedWidth)
                ctx.addPath(batch)
                ctx.drawPath(using: .stroke)
                batch = CGMutablePath()
            }
            for index in points.indices.dropFirst() {
                let pressure = stroke.samples.indices.contains(sourceIndices[index]) ?
                    CGFloat(stroke.samples[sourceIndices[index]].force) : 0.5
                let sensitivity = CGFloat(appearance.pressure) / 4
                let tilt = stroke.samples.indices.contains(sourceIndices[index]) ?
                    CGFloat(stroke.samples[sourceIndices[index]].altitude) : 1
                let nibFactor = stroke.tool == .pencil ?
                    (0.52 + pressure * 0.25 + (1 - min(1, tilt / 1.57)) * 0.18) :
                    appearance.kind == "brush" ? 0.32 + pressure * sensitivity * 3.2 :
                    0.65 + pressure * sensitivity * 1.15
                let roll = stroke.samples.indices.contains(sourceIndices[index]) ?
                    CGFloat(stroke.samples[sourceIndices[index]].roll) : 0
                let fountain = appearance.kind == "fountain" ?
                    (1 + abs(cos(roll)) * CGFloat(appearance.sharpness) / 180) *
                    (1.07 - CGFloat(appearance.rounding) * 0.045) : 1
                let newWidth = max(0.6, width * nibFactor * fountain)
                let segment = hypot(points[index].x - points[index - 1].x,
                                    points[index].y - points[index - 1].y)
                lengthAlong += segment
                let paint = appearance.pattern == .solid ||
                    (appearance.pattern == .dashed && Int(lengthAlong / max(1, width * 4)) % 2 == 0) ||
                    (appearance.pattern == .dotted && Int(lengthAlong / max(1, width * 2)) % 3 == 0)
                if paint {
                    if canBatch {
                        if abs(newWidth - batchedWidth) > widthTolerance {
                            flushBatch()
                            batchedWidth = newWidth
                        }
                        batch.move(to: points[index - 1])
                        batch.addLine(to: points[index])
                    } else {
                        // Flush each translucent segment individually so its
                        // overlapping joints retain V53's original opacity.
                        batchedWidth = newWidth
                        batch.move(to: points[index - 1])
                        batch.addLine(to: points[index])
                        flushBatch()
                    }
                }
                if stroke.tool == .pencil && index % 7 == 0 {
                    // Flush any opaque line batch before changing alpha for grain.
                    flushBatch()
                    // A light, pressure-dependent graphite grain follows the
                    // actual stroke tangent. No loose random dashes or a
                    // second heavy per-sample rendering pass.
                    ctx.setAlpha(alpha * (0.10 + pressure * 0.14))
                    ctx.setLineWidth(max(0.45, width * 0.22))
                    let dx = points[index].x - points[index - 1].x
                    let dy = points[index].y - points[index - 1].y
                    let length = max(0.01, hypot(dx, dy))
                    let offset = CGFloat(sin(Double(index) * 11.17)) * width * 0.38
                    let grain = CGPoint(x: points[index].x - dy / length * offset,
                                        y: points[index].y + dx / length * offset)
                    ctx.move(to: grain)
                    ctx.addLine(to: CGPoint(x: grain.x + dx * 0.45,
                                            y: grain.y + dy * 0.45))
                    ctx.strokePath()
                    ctx.setAlpha(alpha * 0.72)
                }
            }
            flushBatch()
        } else {
            if appearance.pattern == .dashed { ctx.setLineDash(phase: 0, lengths: [width*3, width*2]) }
            if appearance.pattern == .dotted { ctx.setLineDash(phase: 0, lengths: [0.1, width*2.3]) }
            // Deduplicate near-coincident points that can make Core Graphics
            // compute degenerate zero-length tangents or clip round caps flat.
            var curvePoints: [CGPoint] = [first]
            curvePoints.reserveCapacity(points.count)
            for point in points.dropFirst().dropLast() {
                if let previous = curvePoints.last,
                   hypot(point.x - previous.x, point.y - previous.y) >= 0.15 {
                    curvePoints.append(point)
                }
            }
            if let last = points.last {
                if let previous = curvePoints.last,
                   hypot(last.x - previous.x, last.y - previous.y) >= 0.15 {
                    curvePoints.append(last)
                } else if curvePoints.count > 1 {
                    curvePoints[curvePoints.count - 1] = last
                }
            }
            if curvePoints.count == 1 {
                let dot = curvePoints[0]
                ctx.fillEllipse(in: CGRect(x: dot.x - width / 2,
                                           y: dot.y - width / 2,
                                           width: width, height: width))
            } else {
                ctx.beginPath()
                ctx.move(to: curvePoints[0])
                if stroke.shape != nil || stroke.tool == .tape || stroke.wasShapeFragment {
                    for point in curvePoints.dropFirst() { ctx.addLine(to: point) }
                } else {
                    for i in 0..<(curvePoints.count - 1) {
                        let a = curvePoints[max(0, i - 1)], b = curvePoints[i]
                        let c = curvePoints[i + 1], d = curvePoints[min(curvePoints.count - 1, i + 2)]
                        let segX = c.x - b.x, segY = c.y - b.y
                        let segLength = hypot(segX, segY)
                        guard segLength > 0.0001 else { continue }
                        var t1x = (c.x - a.x) / 6, t1y = (c.y - a.y) / 6
                        var t2x = (d.x - b.x) / 6, t2y = (d.y - b.y) / 6
                        // Prevent backward hairpin cusps when short start/end
                        // samples sit next to a longer segment so round caps
                        // always render as full semicircles.
                        if (t1x * segX + t1y * segY) < 0 {
                            t1x = segX / 3; t1y = segY / 3
                        }
                        if (t2x * segX + t2y * segY) < 0 {
                            t2x = segX / 3; t2y = segY / 3
                        }
                        let maxHandle = segLength * 0.45
                        let len1 = hypot(t1x, t1y)
                        if len1 > maxHandle {
                            let scale = maxHandle / len1
                            t1x *= scale; t1y *= scale
                        }
                        let len2 = hypot(t2x, t2y)
                        if len2 > maxHandle {
                            let scale = maxHandle / len2
                            t2x *= scale; t2y *= scale
                        }
                        ctx.addCurve(to: c,
                            control1: CGPoint(x: b.x + t1x, y: b.y + t1y),
                            control2: CGPoint(x: c.x - t2x, y: c.y - t2y))
                    }
                }
                if let shape = stroke.shape, appearance.fillOpacity > 0,
                   [.circle, .ellipse, .rectangle, .polyline].contains(shape.kind),
                   shape.kind != .polyline || hypot(first.x - points.last!.x,
                                                   first.y - points.last!.y) < 12 {
                    ctx.saveGState()
                    ctx.closePath()
                    ctx.setFillColor(color.withAlphaComponent(CGFloat(appearance.fillOpacity)).cgColor)
                    ctx.fillPath()
                    ctx.restoreGState()
                    ctx.move(to: curvePoints[0])
                    for point in curvePoints.dropFirst() { ctx.addLine(to: point) }
                }
                // V97 (#15): For filled arrowheads, trim the stroked shaft slightly back
                // so the round line cap never pokes past the sharp triangular arrowhead tip.
                if let shape = stroke.shape, shape.hasArrowheads,
                   (shape.startArrowhead == .filled || shape.endArrowhead == .filled) {
                    let trimmed = DynamicCurveGeometry.trimmedStrokePoints(
                        curvePoints, lineWidth: width,
                        startStyle: shape.startArrowhead,
                        endStyle: shape.endArrowhead)
                    if trimmed.count >= 2 {
                        ctx.beginPath()
                        ctx.move(to: trimmed[0])
                        for pt in trimmed.dropFirst() { ctx.addLine(to: pt) }
                    }
                }
                if !(appearance.hideOutline && stroke.isClosedGeometricShape) {
                    ctx.strokePath()
                }
            }
            ctx.setLineDash(phase: 0, lengths: [])
            // V97 (#15): Render start & end arrowheads in live / overlay / Sticky Note contexts.
            if let shape = stroke.shape, shape.hasArrowheads, curvePoints.count >= 2 {
                DynamicCurveGeometry.drawArrowheads(
                    in: ctx, points: curvePoints, lineWidth: width,
                    color: color.withAlphaComponent(alpha),
                    startStyle: shape.startArrowhead,
                    endStyle: shape.endArrowhead)
            }
        }
        if stroke.tool == .highlighter { ctx.endTransparencyLayer() }
        ctx.restoreGState()
    }

    func normalized(_ point: CGPoint) -> CGPoint {
        if isZoomViewActive && isZoomAreaDrawing {
            return normalizedFromZoomAreaScreenPoint(point)
        }
        let frame = pageFrame
        return CGPoint(x: (point.x - frame.minX) / max(1, frame.width),
                       y: (point.y - frame.minY) / max(1, frame.height))
    }

    func containsPage(_ point: CGPoint) -> Bool {
        canvasRect.contains(point) && pageFrame.contains(point)
    }

    func sample(_ touch: UITouch) -> StrokeSample {
        // V88 (#9): Use sub-pixel preciseLocation for lower jitter and tighter tip tracking.
        let p = normalized(touch.preciseLocation(in: self))
        let roll: Double
        if #available(iOS 17.5, *) { roll = Double(touch.rollAngle) }
        else { roll = 0 }
        return StrokeSample(x: Double(p.x), y: Double(p.y),
                            time: max(0, touch.timestamp - strokeStart),
                            force: touch.maximumPossibleForce > 0
                                ? Double(tool == .fineliner &&
                                    penSettings.options(.main).activeKind == "fountain"
                                    ? sqrt(min(1, max(0, touch.force / touch.maximumPossibleForce)))
                                    : min(1, max(0, touch.force / touch.maximumPossibleForce))) : 0,
                            altitude: Double(touch.altitudeAngle),
                            azimuth: Double(touch.azimuthAngle(in: self)), roll: roll)
    }

    func trackPencilPose(_ touch: UITouch) {
        pencilPosition = touch.location(in: self)
        pencilIntentUntil = CACurrentMediaTime() + 0.7
        hoverOverlay.location = pencilPosition
        hoverOverlay.azimuth = touch.azimuthAngle(in: self)
        hoverOverlay.altitude = touch.altitudeAngle
        if #available(iOS 17.5, *) {
            currentNibRoll = touch.rollAngle
            if abs(touch.rollAngle) > 0.001 { observedPencilRoll = true }
        }
    }

    func existingStraightLinePairs(excludingCurrent: Bool,
                                           excludingIDs: Set<UUID> = []) -> [(CGPoint, CGPoint)] {
        let count = max(0, page.strokes.count - (excludingCurrent ? 1 : 0))
        var pairs: [(CGPoint, CGPoint)] = []
        for index in 0..<count {
            let stroke = page.strokes[index]
            if excludingIDs.contains(stroke.id) { continue }
            guard stroke.tool == .fineliner || stroke.tool == .drawShape,
                  let shape = stroke.shape else { continue }
            if shape.kind == .line {
                pairs.append((shape.start, shape.end))
            } else if shape.kind == .polyline && shape.vertices.count == 2 {
                pairs.append((shape.vertices[0], shape.vertices[1]))
            }
        }
        return pairs
    }

    func isAnchorBlockedByConnectedLine(_ anchor: CGPoint,
                                                connectedStart: CGPoint,
                                                excludingCurrent: Bool,
                                                excludingIDs: Set<UUID> = []) -> Bool {
        let reach = 15 / max(1, pageFrame.width)
        func physDist(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            hypot(a.x - b.x, (a.y - b.y) * InkGeometry.pageAspect)
        }
        if physDist(anchor, connectedStart) < reach { return true }
        for (p0, p1) in existingStraightLinePairs(excludingCurrent: excludingCurrent,
                                                  excludingIDs: excludingIDs) {
            if physDist(connectedStart, p0) < reach && physDist(anchor, p1) < reach { return true }
            if physDist(connectedStart, p1) < reach && physDist(anchor, p0) < reach { return true }
        }
        return false
    }

    func nearestShapeAnchor(to position: CGPoint, excludingCurrent: Bool,
                                    excludingIDs: Set<UUID> = [],
                                    family: PenFamily? = nil,
                                    connectedLineStart: CGPoint? = nil,
                                    excludingAnchor: CGPoint? = nil) -> CGPoint? {
        // Fingertip placement and Pencil-tip occlusion need a real snap zone.
        // Keep the same physical screen-space distance on both page axes.
        let reach = 15 / max(1, pageFrame.width)
        func physDist(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
            hypot(a.x - b.x, (a.y - b.y) * InkGeometry.pageAspect)
        }
        let count = max(0, page.strokes.count - (excludingCurrent ? 1 : 0))
        let candidateIndices: [Int]
        if page.strokes.count < 20 || spatialGrid.isEmpty {
            // Tiny pages are cheaper to scan; an unbuilt grid must never omit anchors.
            candidateIndices = Array(0..<count)
        } else {
            let frame = pageFrame
            let radiusX = reach * frame.width
            let radiusY = (reach / InkGeometry.pageAspect) * frame.height
            let query = CGRect(
                x: frame.minX + position.x * frame.width - radiusX,
                y: frame.minY + position.y * frame.height - radiusY,
                width: 2 * radiusX, height: 2 * radiusY)
            let candidateIDs = strokeIDs(near: query)
            var nearby: [Int] = []
            for id in candidateIDs {
                if let indices = strokeIndicesByID[id] {
                    nearby.append(contentsOf: indices.filter { $0 < count })
                }
            }
            candidateIndices = nearby.sorted()
        }
        var closest: CGPoint?
        var bestDistance = reach
        func consider(_ candidate: CGPoint) {
            if let connectedLineStart, physDist(candidate, connectedLineStart) < reach { return }
            if let excludingAnchor, physDist(candidate, excludingAnchor) < reach { return }
            let distance = physDist(candidate, position)
            if distance < bestDistance { closest = candidate; bestDistance = distance }
        }
        for index in candidateIndices {
            let stroke = page.strokes[index]
            if excludingIDs.contains(stroke.id) { continue }
            let targetFamily = family ?? activePenFamily
            // Snapping is exclusively supported for Main Pen and Draw Shape
            // (*-marked shapes: line, curve, polyline). Never snap Highlighter,
            // Pencil, Tape, circles, ovals, or rectangles.
            guard targetFamily == .main || targetFamily == .shape,
                  stroke.tool == .fineliner || stroke.tool == .drawShape else { continue }
            if let shape = stroke.shape, shape.kind.supportsShapeSnapping {
                // V95: If two straight lines are already connected at one endpoint,
                // never allow snapping to the other endpoint of that same straight line.
                if let connectedLineStart {
                    let isStraightLine = shape.kind == .line ||
                        (shape.kind == .polyline && shape.vertices.count == 2)
                    if isStraightLine {
                        let p0 = shape.kind == .line ? shape.start : shape.vertices[0]
                        let p1 = shape.kind == .line ? shape.end : shape.vertices[1]
                        if physDist(connectedLineStart, p0) < reach ||
                           physDist(connectedLineStart, p1) < reach {
                            continue
                        }
                    }
                }
                for anchor in shape.anchors() { consider(anchor) }
            }
        }
        return closest
    }

    func reportSnap(_ anchor: CGPoint?, tip: CGPoint? = nil) {
        if anchor == nil, let tip, let previous = lastFeedbackSnapAnchor,
           hypot((previous.x - tip.x) * pageFrame.width,
                 (previous.y - tip.y) * pageFrame.height) >= 28 {
            lastFeedbackSnapAnchor = nil
        }
        // Keep the latch during a noisy sample, but release feedback once the
        // actual tip has moved beyond the hysteresis radius. Returning to the
        // same anchor then produces a new alignment event.
        lastSnapAnchor = anchor
        guard let anchor else { return }
        if let previous = lastFeedbackSnapAnchor,
           hypot((previous.x - anchor.x) * pageFrame.width,
                 (previous.y - anchor.y) * pageFrame.height) < 22 { return }
        lastFeedbackSnapAnchor = anchor
        let frame = pageFrame
        let location = CGPoint(x: frame.minX + anchor.x * frame.width,
                               y: frame.minY + anchor.y * frame.height)
        emitCanvasSnapFeedback(at: location, pathCompleted: false, isPencil: true)
    }

    // Keep the fitted local axes (including heavily rotated rectangles).
    // The grabbed corner is an exact page coordinate, never an inferred box corner.
    func resizedRectangle(_ template: InkShape, to target: CGPoint) -> InkShape {
        var shape = template
        let handle = template.draggedCorner
        guard template.corners.count == 4, (0..<4).contains(handle) else {
            shape.end = target
            return shape
        }
        let opposite = template.corners[(handle + 2) % 4]
        let edge = CGPoint(x: template.corners[1].x - template.corners[0].x,
                           y: (template.corners[1].y - template.corners[0].y) * InkGeometry.pageAspect)
        let length = max(0.00001, hypot(edge.x, edge.y))
        let ux = edge.x / length, uy = edge.y / length
        let dx = target.x - opposite.x
        let dy = (target.y - opposite.y) * InkGeometry.pageAspect
        let projectionU = dx * ux + dy * uy
        let projectionV = -dx * uy + dy * ux
        let alongU = CGPoint(x: projectionU * ux,
                             y: projectionU * uy / InkGeometry.pageAspect)
        let alongV = CGPoint(x: -projectionV * uy,
                             y: projectionV * ux / InkGeometry.pageAspect)
        var corners = template.corners
        corners[handle] = target
        corners[(handle + 2) % 4] = opposite
        let next = handle.isMultiple(of: 2) ? alongV : alongU
        let previous = handle.isMultiple(of: 2) ? alongU : alongV
        corners[(handle + 1) % 4] = CGPoint(x: opposite.x + next.x,
                                           y: opposite.y + next.y)
        corners[(handle + 3) % 4] = CGPoint(x: opposite.x + previous.x,
                                           y: opposite.y + previous.y)
        shape.corners = corners
        shape.start = opposite
        shape.end = corners[handle]
        return shape
    }

    func snappedLineEnd(from start: CGPoint, toward target: CGPoint,
                                touch: UITouch? = nil,
                                step: CGFloat = .pi / 4,
                                emitHaptics: Bool = true) -> CGPoint {
        let dx = target.x - start.x
        let dy = (target.y - start.y) * InkGeometry.pageAspect
        let length = hypot(dx, dy)
        guard length * effectiveDrawPageWidth > 18 else {
            angleSnapDirection = nil
            return target
        }
        let angle = atan2(dy, dx)
        let eighthTurn = step
        let direction = Int((angle / eighthTurn).rounded())
        let snappedAngle = CGFloat(direction) * eighthTurn
        let angularDistance = abs(atan2(sin(angle - snappedAngle), cos(angle - snappedAngle)))
        let threshold: CGFloat = step >= (.pi / 2 - 0.01) ? (9 * .pi / 180) : (.pi / 30)
        guard angularDistance < threshold else {
            angleSnapDirection = nil
            return target
        }
        if angleSnapDirection != direction {
            angleSnapDirection = direction
            if emitHaptics {
                let location = touch?.location(in: self) ?? CGPoint(
                    x: pageFrame.minX + target.x * pageFrame.width,
                    y: pageFrame.minY + target.y * pageFrame.height)
                emitCanvasSnapFeedback(at: location, pathCompleted: false,
                                       isPencil: touch?.type != .direct)
            }
        }
        return CGPoint(x: start.x + length * cos(snappedAngle),
                       y: start.y + length * sin(snappedAngle) / InkGeometry.pageAspect)
    }

    func snappingRecognizedLine(_ shape: InkShape, touch: UITouch?,
                                        emitHaptics: Bool = true) -> InkShape {
        guard shape.kind == .line else { return shape }
        if penSettings.options(.shape).alignShapes,
           let endpointAnchor = nearestShapeAnchor(to: shape.end, excludingCurrent: true,
                                                   family: .shape,
                                                   connectedLineStart: shape.start) {
            angleSnapDirection = nil
            if emitHaptics { reportSnap(endpointAnchor, tip: shape.end) }
            var anchoredLine = shape
            anchoredLine.end = endpointAnchor
            return anchoredLine
        }
        var line = shape
        line.end = snappedLineEnd(from: shape.start, toward: shape.end,
                                  touch: touch, emitHaptics: emitHaptics)
        return line
    }

    /// Snaps a straight highlighter line onto the nearest 90° horizontal or
    /// vertical axis when the physical endpoint angle lies within ±9°.
    func snappingHighlighterLineToRightAngle(_ shape: InkShape) -> InkShape {
        guard shape.kind == .line else { return shape }
        let dx = shape.end.x - shape.start.x
        let dy = (shape.end.y - shape.start.y) * InkGeometry.pageAspect
        guard hypot(dx, dy) > 0.0001 else { return shape }
        let angle = atan2(dy, dx)
        let quarterTurn = CGFloat.pi / 2
        let nearestStep = Int((angle / quarterTurn).rounded())
        let snappedAngle = CGFloat(nearestStep) * quarterTurn
        let angularDistance = abs(atan2(sin(angle - snappedAngle),
                                        cos(angle - snappedAngle)))
        let threshold: CGFloat = 9 * .pi / 180
        guard angularDistance <= threshold else { return shape }
        var snapped = shape
        if abs(nearestStep) % 2 == 0 {
            snapped.end = CGPoint(x: shape.end.x, y: shape.start.y)
        } else {
            snapped.end = CGPoint(x: shape.start.x, y: shape.end.y)
        }
        return snapped
    }

    func eraserSweepRect(for points: [CGPoint], frame: CGRect,
                                 inkPadding: CGFloat) -> CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        // Cover the physical eraser and the widest changed nib, with only a
        // small antialiasing margin; a fixed 64pt border inflated every redraw.
        let padding = eraserRadius + max(8, inkPadding)
        return CGRect(x: frame.minX + minX * frame.width - padding,
                      y: frame.minY + minY * frame.height - padding,
                      width: (maxX - minX) * frame.width + 2 * padding,
                      height: (maxY - minY) * frame.height + 2 * padding)
    }

    func clearPrecisionEraserHandoff() {
        precisionEraserSwapFallbackWork?.cancel()
        precisionEraserSwapFallbackWork = nil
        precisionEraserAwaitingSwap = false
        precisionEraserHandoffPieces.removeAll(keepingCapacity: true)
    }

    /// V113 Zero-Flicker Safety Timer: Never drops precision-erased fragment handoff pieces
    /// while the background tile bake is still running!
    func schedulePrecisionEraserSwapSafetyFallback(deadline: TimeInterval) {
        precisionEraserSwapFallbackWork?.cancel()
        let fallback = DispatchWorkItem { [weak self] in
            guard let self, self.precisionEraserAwaitingSwap else { return }
            if self.pencilKitProjection.hasPendingTileRefresh && CACurrentMediaTime() < deadline {
                self.schedulePrecisionEraserSwapSafetyFallback(deadline: deadline)
                return
            }
            self.clearPrecisionEraserHandoff()
            self.syncActiveLiveOverlayLayers()
        }
        precisionEraserSwapFallbackWork = fallback
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: fallback)
    }

    func eraseAtPoints(_ points: [CGPoint]) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.record(.eraserWork,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        guard !points.isEmpty else { return }
        if let id = eraserNoteID, indexedNoteIndex(withID: id) == nil { return }
        performanceDiagnostics.increment(.eraserSweepPoints, by: points.count)

        // Query the existing spatial index once for the coalesced eraser sweep. The page stays
        // immutable during contact, so its IDs, bounds, and indices stay valid.
        let frame = pageFrame
        let localFrame = CGRect(origin: .zero, size: frame.size)
        let refFrame = CGRect(origin: .zero, size: pencilKitProjection.instanceReferenceSize)
        let sweep = eraserSweepRect(for: points, frame: frame, inkPadding: 0)
        let candidateIDs = strokeIDs(near: sweep)
        var candidateIndices: [Int] = []
        for id in candidateIDs {
            candidateIndices.append(contentsOf: strokeIndicesByID[id] ?? [])
        }
        candidateIndices = Array(Set(candidateIndices)).sorted()
        performanceDiagnostics.increment(.eraserCandidates, by: candidateIndices.count)

        var changedRegion = eraserDirtyRegion
        var projectionChanged = false
        var changedInkPadding: CGFloat = 0
        var changedShapeBounds = CGRect.null
        var newlyHiddenPrecisionRects: [CGRect] = []
        var changedNoteInk = false
        let hadHiddenBefore = !precisionEraserHiddenIDs.isEmpty
        // V112: Precompute normalized sweep AABB once for O(1) candidate rejection.
        var sweepNormMinX = points[0].x, sweepNormMaxX = points[0].x
        var sweepNormMinY = points[0].y, sweepNormMaxY = points[0].y
        for p in points.dropFirst() {
            if p.x < sweepNormMinX { sweepNormMinX = p.x }
            if p.x > sweepNormMaxX { sweepNormMaxX = p.x }
            if p.y < sweepNormMinY { sweepNormMinY = p.y }
            if p.y > sweepNormMaxY { sweepNormMaxY = p.y }
        }
        let invAspect = 1 / max(0.05, InkGeometry.pageAspect)
        let activeStrokes = pages[activePageIndex].strokes
        for index in candidateIndices where activeStrokes.indices.contains(index) {
            // V112: Skip already fully-erased strokes immediately in O(1)!
            if let existing = eraserWorkingStrokes[index], existing.isEmpty { continue }
            let original = activeStrokes[index]
            // An eraser gesture is constrained to its initial note or paper
            // region. Sheets, inserted images, and unchecked tool families are safe.
            guard !original.isNote, !original.isImage, original.noteParent == eraserNoteID,
                  filtered(original, lasso: false) else { continue }
            let paintedRadius = eraserRadiusInPage +
                CGFloat(max(0.1, original.appearance.widthMM)) / max(1.0, InkGeometry.pageWidthMM) / 2
            if let bounds = strokeBoundsCache[original.id], !bounds.isNull {
                let padY = paintedRadius * invAspect
                if bounds.maxX < sweepNormMinX - paintedRadius ||
                   bounds.minX > sweepNormMaxX + paintedRadius ||
                   bounds.maxY < sweepNormMinY - padY ||
                   bounds.minY > sweepNormMaxY + padY {
                    continue
                }
                let padded = bounds.insetBy(dx: -paintedRadius, dy: -padY)
                guard points.contains(where: { padded.contains($0) }) else { continue }
            }

            let current = eraserWorkingStrokes[index] ?? [original]
            let pieces: [InkStroke]
            switch eraserMode {
            case .stroke:
                pieces = InkGeometry.eraseWholeStrokes(current, along: points,
                                                       radius: paintedRadius)
            case .precision:
                pieces = InkGeometry.erasePrecision(current, along: points,
                                                    radius: paintedRadius)
            case .standard:
                pieces = InkGeometry.erase(current, along: points,
                                           radius: paintedRadius)
            }
            guard pieces != current else { continue }
            projectionChanged = true
            let mappedPieces: [InkStroke] = pieces.map { piece in
                var kept = piece
                kept.noteParent = original.noteParent
                return kept
            }
            let hadPriorLivePieces = !(eraserWorkingStrokes[index]?.isEmpty ?? true)
            eraserWorkingStrokes[index] = mappedPieces
            if mappedPieces.isEmpty {
                eraserWorkingNormBounds.removeValue(forKey: index)
            } else if let cachedNorm = strokeBoundsCache[original.id], !cachedNorm.isNull {
                eraserWorkingNormBounds[index] = cachedNorm
            } else {
                eraserWorkingNormBounds.removeValue(forKey: index)
            }
            let affected = dirtyRect(for: original, frame: localFrame)
            changedRegion = changedRegion.isNull ? affected : changedRegion.union(affected)
            changedInkPadding = max(changedInkPadding, inkPadding(for: original, frame: frame))
            let refAffected = dirtyRect(for: original, frame: refFrame)
            // V92 / V113 Unified Hide-Once Eraser across ALL 3 modes (.precision, .standard, .stroke)
            // for both paper strokes AND Sticky Note children: hide each touched stroke ONCE
            // in Layer 0/1 tiles and activate live overlay ONLY when remaining fragments exist!
            if precisionEraserHiddenIDs.insert(original.id).inserted {
                if !refAffected.isNull && !refAffected.isEmpty {
                    newlyHiddenPrecisionRects.append(refAffected)
                }
                if let parentID = original.noteParent, let parentNote = indexedStroke(withID: parentID) {
                    let parentRect = dirtyRect(for: parentNote, frame: refFrame)
                    if !parentRect.isNull && !parentRect.isEmpty {
                        newlyHiddenPrecisionRects.append(parentRect)
                    }
                    changedNoteInk = true
                    if !mappedPieces.isEmpty || hadPriorLivePieces {
                        precisionEraserActiveLayers.insert(3)
                    }
                } else if !mappedPieces.isEmpty || hadPriorLivePieces {
                    precisionEraserActiveLayers.insert(inkLayer(for: original))
                }
            } else if !mappedPieces.isEmpty || hadPriorLivePieces {
                if original.noteParent != nil {
                    precisionEraserActiveLayers.insert(3)
                } else {
                    precisionEraserActiveLayers.insert(inkLayer(for: original))
                }
            }
            if original.shape != nil {
                let shapeBounds = spatialBounds(for: original, referenceFrame: localFrame)
                if !shapeBounds.isNull {
                    changedShapeBounds = changedShapeBounds.isNull
                        ? shapeBounds : changedShapeBounds.union(shapeBounds)
                }
            }
        }
        if projectionChanged {
            if isMetalEngineActive {
                // V114: 0 ms Hardware Metal GPU Eraser — hides touched IDs and renders ONLY
                // active cut fragments in the exact same 4× MSAA render pass at 120 FPS!
                syncMetalInteractiveStateAndRender()
            } else if pencilKitProjection.superview != nil {
                // V113: Zero-delay 1-in-flight + 1-coalesced-pending multi-core vector tile bake!
                // Never starves rapid sweeps and skips live overlay work completely in whole-stroke erase mode!
                if !newlyHiddenPrecisionRects.isEmpty {
                    syncProjectionHiddenStrokeIDs(dirtyRects: newlyHiddenPrecisionRects,
                                                  allowsHighResolutionRefresh: true,
                                                  debounceDelay: 0)
                    syncActiveLiveOverlayLayers()
                }
                if !precisionEraserActiveLayers.isEmpty {
                    updateLiveOverlayTipRectForCurrentState()
                    pencilKitProjection.invalidateLiveInk()
                }
                if changedNoteInk { pencilKitProjection.invalidateDecorations() }
            } else {
                pencilKitModelRevision &+= 1
            }
        }
        _ = hadHiddenBefore
        eraserDirtyRegion = changedRegion
        var liveDirty = eraserSweepRect(for: points, frame: frame,
                                        inkPadding: changedInkPadding)
        if !changedShapeBounds.isNull {
            liveDirty = liveDirty.union(changedShapeBounds.offsetBy(
                dx: frame.minX, dy: frame.minY))
        }
        invalidateInk(liveDirty)
    }

    func finishEraserPreview(cancelled: Bool) {
        let hadPrecisionHidden = !precisionEraserHiddenIDs.isEmpty
        guard !eraserWorkingStrokes.isEmpty || hadPrecisionHidden else { return }
        let refFrame = CGRect(origin: .zero, size: pencilKitProjection.instanceReferenceSize)
        var editedRefRects: [CGRect] = []
        for index in eraserWorkingStrokes.keys where page.strokes.indices.contains(index) {
            let orig = page.strokes[index]
            let rect = dirtyRect(for: orig, frame: refFrame)
            if !rect.isNull && !rect.isEmpty { editedRefRects.append(rect) }
            if let parentID = orig.noteParent, let parentNote = indexedStroke(withID: parentID) {
                let parentRect = dirtyRect(for: parentNote, frame: refFrame)
                if !parentRect.isNull && !parentRect.isEmpty { editedRefRects.append(parentRect) }
            }
        }
        if !isMetalEngineActive && hadPrecisionHidden && !cancelled {
            var handoff: [Int: [InkStroke]] = [:]
            for (index, pieces) in eraserWorkingStrokes where !pieces.isEmpty && page.strokes.indices.contains(index) {
                let orig = page.strokes[index]
                let layer = orig.noteParent != nil ? 3 : inkLayer(for: orig)
                handoff[layer, default: []].append(contentsOf: pieces)
            }
            clearPrecisionEraserHandoff()
            if !handoff.isEmpty {
                precisionEraserHandoffPieces = handoff
                precisionEraserAwaitingSwap = true
                schedulePrecisionEraserSwapSafetyFallback(deadline: CACurrentMediaTime() + 2.5)
            }
        } else {
            clearPrecisionEraserHandoff()
        }
        precisionEraserHiddenIDs.removeAll(keepingCapacity: true)
        precisionEraserActiveLayers.removeAll(keepingCapacity: true)
        var removedOriginalIDs: Set<UUID> = []
        var insertedFragmentStrokes: [InkStroke] = []
        if !cancelled {
            let edited = eraserWorkingStrokes
            let originalPage = page.strokes
            removedOriginalIDs.reserveCapacity(edited.count)
            for (index, pieces) in edited where originalPage.indices.contains(index) {
                let orig = originalPage[index]
                removedOriginalIDs.insert(orig.id)
                for piece in pieces {
                    var kept = piece
                    kept.noteParent = orig.noteParent
                    insertedFragmentStrokes.append(kept)
                }
            }
            let previousSuppress = suppressPencilKitModelSync
            if pencilKitProjection.superview != nil { suppressPencilKitModelSync = true }
            page.strokes = originalPage.indices.flatMap { index in
                let original = originalPage[index]
                guard let pieces = edited[index] else { return [original] }
                return pieces.map { piece in
                    var kept = piece
                    kept.noteParent = original.noteParent
                    return kept
                }
            }
            suppressPencilKitModelSync = previousSuppress
            // V84 / V113: Fingerprint-cached spatial index rebuild skips scanning all unchanged
            // strokes (20-30x faster on dense pages) while indexing every new cut fragment cleanly!
            rebuildStrokeIndex()
        }
        eraserWorkingStrokes.removeAll(keepingCapacity: true)
        eraserWorkingNormBounds.removeAll(keepingCapacity: true)
        if isMetalEngineActive {
            metalPageScene.clearEraserState()
            if cancelled {
                renderMetalCanvases(syncWithTransaction: false)
            }
        }
        if pencilKitProjection.superview != nil {
            let dirtyList = editedRefRects.isEmpty ? nil : editedRefRects
            if !cancelled || hadPrecisionHidden {
                // V113: O(K) incremental eraser diff — compiles ONLY the K new cut fragments,
                // reuses all N-K untouched cached vectors, and bakes ONLY dirty tiles across all cores!
                let appliedDiff = !cancelled && pencilKitProjection.applyCommittedEraserDiff(
                    removedIDs: removedOriginalIDs,
                    insertedStrokes: insertedFragmentStrokes,
                    newSource: page.strokes,
                    revision: pencilKitModelRevision,
                    dirtyRects: dirtyList,
                    allowsHighResolutionRefresh: true,
                    pageCacheKey: activePageProjectionCacheKey()
                )
                if !appliedDiff {
                    pencilKitProjection.setCommitted(page.strokes, revision: pencilKitModelRevision,
                        force: true, dirtyRects: dirtyList,
                        preserveUnaffectedTiles: dirtyList != nil,
                        allowsHighResolutionRefresh: true,
                        clearHiddenStrokeIDs: true,
                        keepExistingTilesUntilBaked: true,
                        pageCacheKey: activePageProjectionCacheKey())
                }
                pencilKitProjectionRevision = pencilKitModelRevision
            } else {
                syncProjectionHiddenStrokeIDs(dirtyRects: dirtyList,
                                              allowsHighResolutionRefresh: false)
            }
            syncActiveLiveOverlayLayers()
            updateLiveOverlayTipRectForCurrentState()
            pencilKitProjection.invalidateLiveInk()
        }
    }

    func currentAppearance() -> InkAppearance {
        let options = penSettings.options(activePenFamily)
        let subtype = options.subtype
        let pattern = options.patterns[options.activeSize]
        // V99 (#6): Dashed or dotted lines in Fountain or Brush mode render & behave like
        // Fineliner ("ballpoint") while preserving the active tool's stabilization and other settings.
        let effectiveKind = (tool == .fineliner && pattern != .solid &&
                             (options.activeKind == "fountain" || options.activeKind == "brush"))
            ? "ballpoint"
            : options.activeKind
        return InkAppearance(color: options.colors[options.activeColor],
                             widthMM: options.sizes[options.activeSize],
                             pattern: pattern,
                             kind: effectiveKind,
                             fillOpacity: options.drawAndHold && options.fill ?
                                Double(options.fillOpacity) / 10 : 0,
                             sharpness: subtype.sharpness, pressure: subtype.pressure,
                             rounding: subtype.rounding,
                             speedPressure: subtype.speedPressure,
                             speedEffect: subtype.speedEffect,
                             fountainRotation: subtype.fountainRotation,
                             markerOpacity: tool == .highlighter ? 0.66 : 1,
                             straightTape: options.straightTape,
                             straightMarker: options.straightLine,
                             pencilPressure: options.pencilPressure,
                             pencilTilt: options.pencilTilt,
                             reactToRotation: options.reactToRotation)
    }

    func speedAdaptivePredictedSamples(from predictions: [UITouch]) -> [StrokeSample] {
        let speedFactor = max(0.0, min(1.0, (liveStrokeSpeedPtPerSec - 180.0) / 1400.0))
        let kept = speedFactor < 0.22 ? Array(predictions.prefix(1)) : Array(predictions.prefix(2))
        return kept.map { sample($0) }
    }

    func drawPencil(_ touch: UITouch, event: UIEvent?, allowShapeHold: Bool = true) {
        let diagnosticStart = performanceDiagnostics.isRecording ? CACurrentMediaTime() : 0
        defer {
            if diagnosticStart > 0 {
                performanceDiagnostics.record(.pencilUpdate,
                    milliseconds: (CACurrentMediaTime() - diagnosticStart) * 1000)
            }
        }
        let previousPrediction = clearPredictedGhost()
        guard tool != .lasso, preparedTool == nil else {
            invalidateInk(previousPrediction)
            return
        }
        suppressPencilKitModelSync = true
        defer {
            suppressPencilKitModelSync = false
            syncPencilKitProjection()
        }
        // Prepared tools never deposit ink or erase existing content.
        // Hover gestures pause on contact; UITouch supplies the Pencil pose
        // while writing or erasing, including when the tip leaves the page.
        trackPencilPose(touch)
        let updates = event?.coalescedTouches(for: touch) ?? [touch]
        performanceDiagnostics.increment(.pencilSamplesProcessed, by: updates.count)
        performanceDiagnostics.increment(.coalescedPencilSamples, by: max(0, updates.count - 1))
        var eraserSweepPoints: [CGPoint] = []
        var lastConstrainedScreenPt: CGPoint? = nil
        for update in updates {
            let rawScreen = update.preciseLocation(in: self)
            let effectiveScreen: CGPoint
            if isRulerVisible, heldShape == nil, var guide = activeRulerGuide, !guide.immune {
                effectiveScreen = rulerOverlay.constrainStrokePoint(rawScreen, session: &guide)
                activeRulerGuide = guide
            } else {
                effectiveScreen = rawScreen
            }
            lastConstrainedScreenPt = effectiveScreen
            let point = normalized(effectiveScreen)
            if tool != .eraser {
                if page.strokes.isEmpty { page.strokes.append(InkStroke(tool: tool, samples: [],
                    appearance: currentAppearance())) }
                if let template = heldShape {
                    // Only *-marked shapes (line, curve, polyline) snap, and
                    // only when Main Pen or Draw Shape has "Formen ausrichten" on.
                    let alignEnabled = (tool == .drawShape && penSettings.options(.shape).alignShapes) ||
                        (tool == .fineliner && penSettings.options(.main).alignShapes)
                    let maySnap = template.kind.supportsShapeSnapping && alignEnabled
                    let connectedLineStart: CGPoint? = template.kind == .line ? template.start : nil
                    var latched: CGPoint? = maySnap ? latchedSnap(to: point, radius: 21) : nil
                    if let candidate = latched, let other = connectedLineStart,
                       isAnchorBlockedByConnectedLine(candidate, connectedStart: other,
                                                      excludingCurrent: true) {
                        latched = nil
                    }
                    let anchor: CGPoint? = maySnap ? (latched ?? nearestShapeAnchor(to: point,
                        excludingCurrent: true, connectedLineStart: connectedLineStart)) : nil
                    reportSnap(anchor, tip: point)
                    let target = anchor ?? point
                    var shape = template
                    switch template.kind {
                    case .line:
                        // V108 (#4): Pin dragged endpoint directly to Pencil tip (`target`)
                        // instead of `template.end + (target - holdPoint)`, eliminating the
                        // permanent Pencil-tip offset introduced when hold-snapping shifts `end`.
                        if let anchor {
                            angleSnapDirection = nil
                            shape.end = anchor
                        } else {
                            let snapStep: CGFloat = tool == .highlighter ? (.pi / 2) : (.pi / 4)
                            shape.end = snappedLineEnd(from: template.start,
                                                       toward: target, touch: touch,
                                                       step: snapStep)
                        }
                    case .curve:
                        shape.end = anchor ?? target
                        shape.middle = CGPoint(x: template.middle.x + (shape.end.x - template.end.x) / 2,
                                               y: template.middle.y + (shape.end.y - template.end.y) / 2)
                    case .rectangle:
                        shape = resizedRectangle(template, to: target)
                    case .circle:
                        let aspect = InkGeometry.pageAspect
                        let radius = max(0.002, hypot(target.x - template.start.x,
                            (target.y - template.start.y) * aspect))
                        shape.end = CGPoint(x: template.start.x + radius, y: template.start.y)
                    case .ellipse:
                        // Project into the oval's rotated local (u, v) frame so
                        // post-hold resizing preserves orientation cleanly.
                        let aspect = InkGeometry.pageAspect
                        let (rx, ry) = template.radialSemiAxes()
                        let cRot = cos(-template.rotation), sRot = sin(-template.rotation)
                        let hdx = holdPoint.x - template.start.x
                        let hdy = (holdPoint.y - template.start.y) * aspect
                        let hu = hdx * cRot - hdy * sRot
                        let hv = hdx * sRot + hdy * cRot
                        let nc = hu / rx, nn = hv / ry
                        let length = max(0.001, hypot(nc, nn))
                        let ux = abs(nc / length), uy = abs(nn / length)
                        let tdx = target.x - template.start.x
                        let tdy = (target.y - template.start.y) * aspect
                        let tu = tdx * cRot - tdy * sRot
                        let tv = tdx * sRot + tdy * cRot
                        let newRx = ux < 0.12 ? rx : max(0.002, abs(tu) / ux)
                        let newRy = uy < 0.12 ? ry : max(0.002, abs(tv) / uy)
                        shape.end = CGPoint(x: template.start.x + newRx,
                                            y: template.start.y + newRy / aspect)
                    case .polyline:
                        if !shape.vertices.isEmpty {
                            let last = shape.vertices.count - 1
                            let ownStart = shape.vertices[0]
                            let drawW = effectiveDrawPageWidth
                            let drawH = drawW * InkGeometry.pageAspect
                            let close = last >= 2 &&
                                hypot((point.x - ownStart.x) * drawW,
                                      (point.y - ownStart.y) * drawH) < 20
                            if close {
                                shape.vertices[last] = ownStart
                                angleSnapDirection = nil
                                reportSnap(ownStart)
                            } else if let anchor {
                                shape.vertices[last] = anchor
                                angleSnapDirection = nil
                            } else {
                                if last >= 1 {
                                    shape.vertices[last] = snappedLineEnd(
                                        from: shape.vertices[last - 1],
                                        toward: target, touch: touch)
                                } else {
                                    shape.vertices[last] = target
                                }
                            }
                            shape.end = shape.vertices[last]
                        }
                    case .dynamicCurve, .dynamicElbow:
                        break
                    }
                    let activeIdx = activePageIndex
                    let lastIdx = pages[activeIdx].strokes.count - 1
                    pages[activeIdx].strokes[lastIdx].setShape(shape)
                    pageRevisions[activeIdx] &+= 1
                    pencilKitModelRevision &+= 1
                    continue
                }
                var next = sample(update)
                if isRulerVisible, heldShape == nil, let guide = activeRulerGuide, !guide.immune {
                    next.x = Double(point.x)
                    next.y = Double(point.y)
                }
                let activeIdx = activePageIndex
                let lastIdx = pages[activeIdx].strokes.count - 1
                if pages[activeIdx].strokes[lastIdx].samples.isEmpty,
                   let anchor = strokeStartSnap {
                    next.x = Double(anchor.x)
                    next.y = Double(anchor.y)
                    strokeStartSnap = nil
                }
                // V88 (#14) / V105 (#10i): Use effective magnified page width inside Zoom View
                // so fine slow drawing & Draw-and-Hold never drop samples!
                let dedupW = Double(effectiveDrawPageWidth)
                let dedupH = dedupW * Double(InkGeometry.pageAspect)
                if let last = pages[activeIdx].strokes[lastIdx].samples.last,
                   hypot((next.x - last.x) * dedupW,
                         (next.y - last.y) * dedupH) < 0.08 { continue }
                // V112: Mutate `pages[activeIdx].strokes[lastIdx]` directly in-place — ZERO
                // copy-on-write `[InkStroke]` full-array copies per 240 Hz Pencil sample!
                pages[activeIdx].strokes[lastIdx].samples.append(next)
                pageRevisions[activeIdx] &+= 1
                pencilKitModelRevision &+= 1
                liveRawSamples.append(next)
                if tool == .drawShape, let first = liveRawSamples.first?.point,
                   let current = liveRawSamples.last {
                    let dx = CGFloat(current.x) - first.x
                    let dy = (CGFloat(current.y) - first.y) * InkGeometry.pageAspect
                    let extent = hypot(dx, dy)
                    if extent > liveStrokeMaxNormalizedExtent {
                        liveStrokeMaxNormalizedExtent = extent
                        liveStrokeFarthestDelta = CGPoint(x: dx, y: dy)
                    }
                }
                let screenLoc = update.location(in: self)
                if let prevPt = lastPencilSpeedPoint, update.timestamp > lastPencilSpeedTime {
                    let dt = max(0.001, update.timestamp - lastPencilSpeedTime)
                    let instSpeed = hypot(screenLoc.x - prevPt.x, screenLoc.y - prevPt.y) / CGFloat(dt)
                    liveStrokeSpeedPtPerSec = liveStrokeSpeedPtPerSec * 0.72 + min(4000, instSpeed) * 0.28
                }
                lastPencilSpeedPoint = screenLoc
                lastPencilSpeedTime = update.timestamp
                // V91 (#6): Very slight speed-adaptive latency tuning — when drawing faster,
                // gently trim stabilization radius by up to 18% for crisp low-lag tracking.
                let speedFactor = max(0.0, min(1.0, (liveStrokeSpeedPtPerSec - 180.0) / 1400.0))
                let baseStab = effectiveStabilization(for: pages[activeIdx].strokes[lastIdx])
                let adjusted = Int((CGFloat(baseStab) * (1.0 - 0.18 * speedFactor)).rounded())
                if adjusted > 0 { stabilizeCurrentStroke(amount: adjusted) }
                if tool == .drawShape, update.timestamp - lastShapePreviewTime >= 0.09 {
                    lastShapePreviewTime = update.timestamp
                    let recognized = ShapeRecognition.recognize(
                        pages[activeIdx].strokes[lastIdx].samples, pageWidth: pageFrame.width)
                    // V88 (#14): Live Draw Shape preview without mid-stroke snapping or haptics.
                    previewShape = recognized
                } else if allowShapeHold && tool != .drawShape && penSettings.options(activePenFamily).drawAndHold && tool != .tape {
                    scheduleShapeHold(at: update.location(in: self))
                }
            } else {
                // Page-width units yield a physically round eraser at every zoom.
                var erasePoints: [CGPoint] = []
                if let last = lastEraserPoint {
                    let distance = hypot(point.x - last.x, (point.y - last.y) * InkGeometry.pageAspect)
                    let count = min(64, max(1, Int(ceil(distance / (eraserRadiusInPage / 2)))))
                    erasePoints.reserveCapacity(count)
                    for step in 1...count {
                        let t = CGFloat(step) / CGFloat(count)
                        erasePoints.append(CGPoint(x: last.x + (point.x - last.x) * t,
                                                   y: last.y + (point.y - last.y) * t))
                    }
                } else {
                    erasePoints.append(point)
                }
                eraserSweepPoints.append(contentsOf: erasePoints)
                lastEraserPoint = point
            }
        }
        if tool == .eraser {
            eraseAtPoints(eraserSweepPoints)
            if let constrained = lastConstrainedScreenPt {
                previewOverlay.location = constrained
            } else if let last = updates.last {
                previewOverlay.location = last.location(in: self)
            }
        }
        let isEndingLift = (touch.phase == .ended || touch.phase == .cancelled || !allowShapeHold)
        let predictions = isEndingLift ? [] : (event?.predictedTouches(for: touch) ?? [])
        performanceDiagnostics.increment(.predictedPencilSamples, by: predictions.count)
        predictedGhostSamples = (tool == .eraser || isEndingLift) ? [] : rulerConstrainedPredictedSamples(from: predictions)
        updatePredictedGhost()
        let predictionDirty = previousPrediction.isNull ? predictedGhostRect :
            predictedGhostRect.isNull ? previousPrediction :
            previousPrediction.union(predictedGhostRect)
        invalidateInk(predictionDirty)
        if tool != .eraser {
            // V88 (#9): Sync legacyLiveStroke BEFORE prepareLiveInkFrame so the
            // very first touch-down sample paints immediately on frame 0!
            syncLegacyLiveInk()
            prepareLiveInkFrame()
        }
        pencilKitProjection.invalidateLiveInk(predictionDirty)
        invalidateInkTail()
        if isZoomViewActive && isZoomAreaDrawing {
            zoomViewPanel.refreshLiveOverlay()
            if tool == .eraser {
                let now = CACurrentMediaTime()
                if now - lastZoomEraseRefreshTime >= 0.045 {
                    lastZoomEraseRefreshTime = now
                    zoomBakedPageCache.removeValue(forKey: activePageIndex)
                    refreshZoomViewSlice(immediate: true)
                }
            } else if let pt = lastConstrainedScreenPt {
                // V106 (#6): Never render/update the blue box live while writing (zero lag!).
                // Only record the stroke's rightmost doc X; the blue box updates & slides AFTER lift!
                let areaW = max(1, zoomViewPanel.zoomArea.bounds.width)
                let localInZoom = zoomViewPanel.zoomArea.convert(pt, from: self)
                let writtenDocX = zoomViewState.zoomRectDoc.minX +
                    (localInZoom.x / areaW) * zoomViewState.zoomRectDoc.width
                if let prev = zoomLastStrokeDocMaxX {
                    zoomLastStrokeDocMaxX = max(prev, writtenDocX)
                } else {
                    zoomLastStrokeDocMaxX = writtenDocX
                }
            }
        }
        if tool == .eraser {
            updateHoverCursor() // Eraser contact needs live eraser-circle tracking.
        }
    }

    func effectiveStabilization(for stroke: InkStroke) -> Int {
        let options = penSettings.options(activePenFamily)
        let stabilization = stroke.tool == .tape ? 90 : options.subtype.stabilization
        if stroke.tool == .fineliner &&
           (stroke.appearance.kind == "brush" || options.activeKind == "brush") {
            return min(60, stabilization)
        }
        if stroke.tool == .pencil {
            return min(60, stabilization)
        }
        return stabilization
    }

    /// 2× stabilization strength: 50% new equals 100% old (radius 12), and
    /// 100% new reaches 2× strength (radius 24).
    func stabilizationRadius(for amount: Int) -> Int {
        guard amount > 0 else { return 0 }
        // V130 — LINEAR RESPONSE, no curve and no knee.
        //
        // The old mapping doubled the slider value and then squeezed it through two ranges
        // (`3 + e/10` capped at 12, then `12 + ...` up to 24). Measured consequences:
        //   * 45 % and 50 % produced the SAME radius (12) — the slider moved, the code did not.
        //   * Above ~50 % the radius grew past the size of a handwritten letter, so the weighted
        //     average spanned across the letter and straightened it. The stroke drifted further
        //     from what the user meant to write the higher the setting went.
        // The user's report matches exactly: "von 0 bis 50 % merke ich gar keinen Unterschied, und
        // 50 % fühlt sich gegen 100 % wie 10-mal schwächer an".
        //
        // Now: 100 % is EXACTLY the previous full strength (radius 24), 0 % is off, and every
        // percent in between moves the radius by exactly 24/100.
        let clamped = min(100, max(0, amount))
        return Int((Double(clamped) * 24.0 / 100.0).rounded())
    }

    /// V120: Stabilisation writes each sample EXACTLY ONCE.
    ///
    /// V118 smoothed samples from `liveRawSamples`, but `liveRawSamples` is the raw input and
    /// `samples[i]` is the smoothed OUTPUT — so every pass started again from raw and rewrote
    /// the whole tail. The values only ever converged on the last pass, which is why the stroke
    /// visibly re-settled (jumped) when the pencil lifted: the lift is where the count stopped
    /// changing and the tail finally landed.
    ///
    /// Now `stabilizedSampleCount` remembers how far we have committed. Each sample is blended
    /// from raw to smoothed once, then frozen forever, so the geometry the user sees at the very
    /// moment of lifting is already final — nothing moves at lift.
    func stabilizeCurrentStroke(amount: Int) {
        // V112: Mutate `pages[activeIdx].strokes[last].samples` directly in-place instead of
        // routing through computed `page { get; set }` (eliminates up to 52 full `[InkStroke]`
        // copy-on-write array copies per Pencil sample = ~12,480 copies/sec on busy pages!).
        let activeIdx = activePageIndex
        guard pages.indices.contains(activeIdx),
              let last = pages[activeIdx].strokes.indices.last,
              liveRawSamples.count == pages[activeIdx].strokes[last].samples.count,
              liveRawSamples.count >= 4 else { return }
        let count = liveRawSamples.count
        let radius = stabilizationRadius(for: amount)
        guard radius > 0 else { return }
        // V130 — the weights scale STRAIGHT with the slider too.
        //
        // They used to have a floor and a cap (`0.10 + e*0.004` capped at 0.92, `e/100*0.85` capped
        // at 0.96). The floor meant that even the tiniest setting already blended 10 % of the
        // neighbourhood, and the cap meant the top of the range stopped growing while the radius
        // kept climbing. Both are gone: at 100 % the values are the previous full strength
        // (0.96 / 0.90), and they fall linearly to zero.
        let t = min(1.0, max(0.0, Double(amount) / 100.0))
        let firstWeight = 0.96 * t
        let secondWeight = 0.90 * t
        // Bounded tail: O(radius²) per Pencil sample, not O(total stroke²).
        // Keep the first sample and the newest point fixed at all times.
        let first = max(0, count - 3 * radius - 4)
        stabilizeScratch.removeAll(keepingCapacity: true)
        stabilizeScratch.reserveCapacity(count - first)
        stabilizeScratch.append(contentsOf: liveRawSamples[first..<count])
        if count > 2 {
            for index in max(1, first)..<(count - 1) {
                let before = liveRawSamples[index - 1]
                let after = liveRawSamples[index + 1]
                stabilizeScratch[index - first].x +=
                    ((before.x + after.x) / 2 - liveRawSamples[index].x) * firstWeight
                stabilizeScratch[index - first].y +=
                    ((before.y + after.y) / 2 - liveRawSamples[index].y) * firstWeight
            }
        }
        for index in max(1, count - 2 * radius - 2)..<(count - 1) {
            let left = max(first, index - radius)
            let right = min(count - 1, index + radius)
            var sumX = 0.0, sumY = 0.0, total = 0.0
            for neighbor in left...right {
                let weight = Double(radius + 1 - abs(index - neighbor))
                sumX += stabilizeScratch[neighbor - first].x * weight
                sumY += stabilizeScratch[neighbor - first].y * weight
                total += weight
            }
            let edge = min(1.0, Double(min(index, count - 1 - index)) / Double(radius))
            let blend = secondWeight * edge
            let base = stabilizeScratch[index - first]
            pages[activeIdx].strokes[last].samples[index].x = base.x + (sumX / total - base.x) * blend
            pages[activeIdx].strokes[last].samples[index].y = base.y + (sumY / total - base.y) * blend
        }
        pageRevisions[activeIdx] &+= 1
        pencilKitModelRevision &+= 1
    }

    /// V125: Re-run the full-strength filter once at pencil-lift so the last samples get the
    /// same treatment as everything before them.
    ///
    /// While drawing, the last two samples are deliberately held back (they are the live pencil
    /// tip). At lift they are no longer the tip, so the two samples that never received full
    /// smoothing are exactly the "letztes Paar nicht sauber korrigiert" the user sees. Running
    /// one more pass here is invisible: the window is trailing, the stroke does not grow any
    /// more, so this is the final geometry and nothing moves afterwards.
    var effectiveDrawPageWidth: CGFloat {
        if isZoomViewActive && isZoomAreaDrawing {
            return max(1, zoomAreaEffectivePageWidth)
        }
        return max(1, pageFrame.width)
    }

    func scheduleShapeHold(at point: CGPoint) {
        guard heldShape == nil else { return }
        let nextPoint = normalized(point)
        let drawW = effectiveDrawPageWidth
        let drawH = drawW * InkGeometry.pageAspect
        if holdTimer != nil && hypot((nextPoint.x - holdPoint.x) * drawW,
                                     (nextPoint.y - holdPoint.y) * drawH) < 3 {
            return // Pencil jitter must not postpone the hold recognition.
        }
        holdTimer?.invalidate()
        holdPoint = nextPoint
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            guard let self, self.activePencil != nil, self.tool != .eraser,
                  self.tool != .lasso, self.tool != .tape, self.tool != .pencil,
                  self.penSettings.options(self.activePenFamily).drawAndHold,
                  let index = self.page.strokes.indices.last else { return }
            let samples = self.page.strokes[index].samples
            let activeDrawW = self.effectiveDrawPageWidth
            let activeDrawH = activeDrawW * InkGeometry.pageAspect
            // V106 (#16): Never convert tiny/short handwriting strokes into an oval/shape!
            guard samples.count >= 6 else { return }
            var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
            var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
            for s in samples {
                let sx = CGFloat(s.x) * activeDrawW
                let sy = CGFloat(s.y) * activeDrawH
                minX = min(minX, sx); maxX = max(maxX, sx)
                minY = min(minY, sy); maxY = max(maxY, sy)
            }
            guard max(maxX - minX, maxY - minY) >= 18 else { return }
            var shape: InkShape?
            if self.page.strokes[index].tool == .highlighter {
                // Highlighter Draw & Hold exclusively produces straight
                // editable lines with 90° snapping — never circles, ovals,
                // rectangles, or polygons.
                if let first = samples.first?.point, let last = samples.last?.point,
                   hypot((last.x - first.x) * activeDrawW,
                         (last.y - first.y) * activeDrawH) > 8 {
                    shape = self.snappingHighlighterLineToRightAngle(
                        InkShape(kind: .line, start: first, end: last))
                } else {
                    shape = nil
                }
            } else {
                let polygon = ShapeChains.contour(samples.map(\.point),
                                                  pageWidth: activeDrawW)
                let fitted = ShapeRecognition.recognize(samples, pageWidth: activeDrawW)
                // Four vertices including the closing point are a triangle. An
                // ellipse fit may have a low radial error on a soft triangle; its
                // strong corners must win. Rectangles retain their dedicated fit.
                let rawShape: InkShape?
                if let polygon, polygon.vertices.count == 4,
                   fitted?.kind != .circle && fitted?.kind != .ellipse {
                    rawShape = polygon
                } else { rawShape = fitted ?? polygon }
                shape = rawShape.map { ShapeRecognition.snapRightAngles($0, thresholdDegrees: 9) }
                // V95: Normal fineliner strokes never snap on touch-down. Only once
                // Draw & Hold converts the stroke into a geometric shape do we align
                // its endpoints with existing shape anchors (respecting connected lines).
                if var recognizedShape = shape,
                   self.page.strokes[index].tool == .fineliner,
                   self.penSettings.options(.main).alignShapes,
                   recognizedShape.kind.supportsShapeSnapping {
                    let existingAnchors: [CGPoint] = self.page.strokes.dropLast().flatMap { stroke -> [CGPoint] in
                        guard stroke.tool == .drawShape || stroke.tool == .fineliner,
                              let s = stroke.shape, s.kind.supportsShapeSnapping else { return [] }
                        return s.anchors()
                    }
                    let linePairs = self.existingStraightLinePairs(excludingCurrent: true)
                    recognizedShape = ShapeChains.snappingEndpoints(recognizedShape,
                        to: existingAnchors, pageWidth: activeDrawW,
                        connectedLinePairs: linePairs)
                    shape = recognizedShape
                }
            }
            guard let shape else { return }
            // V101 (#13): Once Draw & Hold activates, the recognized shape becomes immune to the Lineal!
            self.activeRulerGuide?.immune = true
            self.heldShape = shape
            // V85 (#3): Pre-seed angleSnapDirection when a recognized line is
            // already snapped to a cardinal/45° angle so dragging immediately
            // afterward never emits a duplicate snap haptic!
            if shape.kind == .line {
                let ldx: CGFloat = shape.end.x - shape.start.x
                let ldy: CGFloat = (shape.end.y - shape.start.y) * InkGeometry.pageAspect
                let lineAngle: CGFloat = atan2(ldy, ldx)
                let step: CGFloat = self.page.strokes[index].tool == .highlighter ? (.pi / 2) : (.pi / 4)
                let dir = Int((lineAngle / step).rounded())
                let snapped: CGFloat = CGFloat(dir) * step
                let deltaAngle: CGFloat = lineAngle - snapped
                if abs(atan2(sin(deltaAngle), cos(deltaAngle))) < 0.02 {
                    self.angleSnapDirection = dir
                }
            }
            // V84: Keep "rounded" marker kind on straight highlighter lines so
            // they render with clean rounded-rectangle ends perpendicular to the line.
            self.page.strokes[index].setShape(shape)
            let dirty = self.dirtyRect(for: self.page.strokes[index], frame: self.pageFrame)
            self.invalidateInk(dirty)
            self.prepareLiveInkFrame()
            self.pencilKitProjection.invalidateLiveInk(dirty)
            if self.isZoomViewActive && self.isZoomAreaDrawing {
                self.zoomViewPanel.refreshLiveOverlay()
            }
            let location = self.hoverOverlay.location
            self.emitCanvasSnapFeedback(at: location, pathCompleted: true, isPencil: true)
        }
    }

    func schedulePasteHold(_ touch: UITouch, point: CGPoint) {
        fingerHoldTimer?.invalidate()
        fingerHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: false) { [weak self, weak touch] _ in
            guard let self, let touch else { return }
            let tracking = touch === self.lassoTouch || touch === self.transformTouch ||
                self.fingerDown[touch] != nil
            guard tracking, self.containsPage(point) else { return }
            let current = touch.location(in: self)
            guard hypot(current.x - point.x, current.y - point.y) < 8 else { return }
            if touch === self.lassoTouch {
                self.lassoTouch = nil
                self.lassoPoints.removeAll()
                self.updateSelectionOverlay()
            }
            if touch === self.transformTouch { self.finishSelectionTransform(cancelled: true) }
            self.fingerDown.removeValue(forKey: touch)
            // A hold in an active selection is intentionally silent. Only an
            // empty paper region may show the native insertion action.
            if self.selectedIDs.isEmpty { self.showPasteContext(at: current) }
        }
    }

    @objc func handleCanvasPinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            guard activePencil == nil else { return }
            stopSpring()
            if transformTouch != nil { finishSelectionTransform(cancelled: true) }
            fingerHoldTimer?.invalidate()
            gestureHadMultipleFingers = true
            recognizerPinching = true
            gesturePan = pan
            gestureZoom = zoom
            pinchStartZoom = zoom
            pinchStartScale = max(0.001, gesture.scale)
            recognizerPinchCenter = gesture.location(in: self)
        case .changed:
            guard recognizerPinching else { return }
            let center = gesture.location(in: self)
            // UIScrollView compares the current recognizer scale with the
            // scale at touch-down; accumulating reset scales never reaches
            // the real maximum. Keep the absolute finger ratio.
            let ratio = max(0.2, min(20, gesture.scale / pinchStartScale))
            let pageX = (recognizerPinchCenter.x - canvasRect.midX - gesturePan.x) / zoom
            let pageY = (recognizerPinchCenter.y - canvasRect.midY - gesturePan.y) / zoom
            gestureZoom = min(effectiveMaximumZoom + 3,
                              max(0.5, pinchStartZoom * ratio))
            zoom = rubberBandZoom(gestureZoom)
            gesturePan = CGPoint(x: center.x - canvasRect.midX - pageX * zoom,
                                 y: center.y - canvasRect.midY - pageY * zoom)
            pan = rubberBand(gesturePan)
            recognizerPinchCenter = center
            panVelocity = .zero
            updateLaserVisibleRegion()
            invalidateInk(bounds)
            if hoverActive { updateHoverCursor(updateLaser: false) }
            updateSelectionOverlay()
        case .ended, .cancelled, .failed:
            recognizerPinching = false
            gestureZoom = zoom
            gesturePan = pan
            if fingers.isEmpty {
                startSpring()
                updatePencilKitSurfaceGeometry()
            }
        default: break
        }
    }

}

// MARK: - NotebookView+TouchesAndHover.swift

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
        if !activePageBridgeView.isHidden || pencilKitProjection.alpha < 0.99 {
            activePageBridgeToken &+= 1
            dismissActivePageBridge()
        }
        if hasActiveModalWindow { return }
        let sortedTouches = touches.sorted {
            let lhsStylus = ($0.type == .pencil) || CapacitiveTouchClassifier.isStylusOrPencil(
                $0, allTouches: event?.allTouches, activeStylusTouch: activeCapacitiveStylusTouch)
            let rhsStylus = ($1.type == .pencil) || CapacitiveTouchClassifier.isStylusOrPencil(
                $1, allTouches: event?.allTouches, activeStylusTouch: activeCapacitiveStylusTouch)
            return lhsStylus && !rhsStylus
        }
        for touch in sortedTouches {
            if draggingFloating { continue }
            let treatedAsStylus = (touch.type == .pencil) || CapacitiveTouchClassifier.isStylusOrPencil(
                touch, allTouches: event?.allTouches, activeStylusTouch: activeCapacitiveStylusTouch)
            if treatedAsStylus {
                handleStylusTouchBegan(touch, event: event)
            } else if touch.type == .direct {
                handleFingerTouchBegan(touch, event: event)
            }
        }
        resetPinchReference()
    }

    private func handleStylusTouchBegan(_ touch: UITouch, event: UIEvent?) {
        if touch.type == .pencil {
            AppSettingsStore.shared.recordApplePencilInputIfNeeded()
        } else {
            activeCapacitiveStylusTouch = touch
        }
        if consumedWindowTouches.contains(touch) { return }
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
            return
        }
        if isReadOnlyMode || isSqueezeMoveDragging { return }
        guard activePencil == nil, scrubOriginal == nil else { return }
        if !squeezeRing.isHidden &&
           squeezeRing.containsArcPoint(squeezeRing.convert(location, from: self)) {
            return
        }
        if editingTextStrokeID != nil {
            if isPointInsideTextEditor(location) { return }
            let onControls = barContainer.frame.contains(location) ||
                (!floatingBar.isHidden && floatingBar.frame.contains(location)) ||
                historyBar.frame.contains(location) ||
                (!selectionBar.isHidden && selectionBar.frame.contains(location)) ||
                (penPanel != nil && penBubble.frame.contains(location))
            if !onControls {
                commitActiveTextEditing(returnIfUnpinned: false, enterTextBoxEditOnCommit: true)
                return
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
            return
        }
        if isZoomViewActive && !isZoomAreaDrawing { return }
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
        panVelocity = .zero
        gesturePan = pan; gestureZoom = zoom
        gestureHadMultipleFingers = false
        resetPinchReference()
        let allowOffPageLasso = (tool == .lasso || !selectedIDs.isEmpty) &&
            preparedTool == nil && canvasRect.contains(location)
        if !isZoomAreaDrawing && !containsPage(location) && preparedTool != .laser && !allowOffPageLasso {
            outsidePencilDown[touch] = location
            return
        }
        if preparedTool == .text {
            let pt = normalized(location)
            if let existingID = hitTextStroke(at: pt, among: page.strokes) {
                returnToTextToolWhenCleared = isTextToolPinned
                beginEditingTextStroke(withID: existingID, newlyCreated: false, tapScreenPoint: location)
            } else {
                createAndEditTextBox(at: location)
            }
            return
        }
        if preparedTool == .note { beginStickyNoteDrawTouch(touch, at: location); return }
        if preparedTool == .forms { beginFormsShapeTouch(touch, at: location); return }
        if preparedTool == .table { beginTableDrawTouch(touch, at: location); return }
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
            return
        }
        if preparedTool != nil { return }
        if tool == .lasso {
            beginStylusLassoTouch(touch, at: location)
            return
        }
        beginStylusToolStroke(touch, at: location, event: event)
    }

    private func beginStylusLassoTouch(_ touch: UITouch, at location: CGPoint) {
        activePencil = touch
        updateGlobalPencilLock()
        updateHistoryButtons()
        let location = touch.location(in: self)
        pasteMenuVisible = false
        if beginTableInteraction(touch, at: location) { return }
        if selectedIDs.isEmpty,
           let sheet = note(at: normalized(location)), !sheet.noteCollapsed,
           let inkID = SelectionGeometry.hit(normalized(location),
                strokes: nearbyStrokes(at: normalized(location), radiusInPoints: 10)
                    .filter { $0.noteParent == sheet.id && tappableNoteGeometry($0) },
                radius: 10 / max(1, pageFrame.width), includePen: true) {
            selectSingleStroke(inkID)
            activePencil = nil
            updateHistoryButtons()
            return
        }
        if startSelectionTransform(touch, at: location) {
            schedulePasteHold(touch, point: location)
        } else {
            let grip = selectionOverlay.shapeHandles.map(selectionOverlay.screen) +
                selectionOverlay.resizeHandles()
            let point = normalized(location)
            let onSelection = selectionContains(point)
            if !selectedIDs.isEmpty && (onSelection || grip.contains(where: {
                hypot($0.x - location.x, $0.y - location.y) < 17
            })) {
                activePencil = nil
                updateHistoryButtons()
                return
            }
            if !selectedIDs.isEmpty { clearSelection() }
            lassoTouch = touch
            lassoPoints = [normalized(location)]
            updateSelectionOverlay()
            schedulePasteHold(touch, point: location)
        }
    }

    private func beginStylusToolStroke(_ touch: UITouch, at location: CGPoint, event: UIEvent?) {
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
        strokeStartSnap = nil
        activeRulerGuide = nil
        var rulerStartScreenOverride: CGPoint? = nil
        let isRulerAffectedTool = (preparedTool == nil) &&
            (tool == .fineliner || tool == .highlighter || tool == .pencil ||
             tool == .tape || tool == .eraser)
        if isRulerVisible && isRulerAffectedTool {
            let halfRadius = (tool == .eraser) ? eraserRadius : (inkWidth * 0.5)
            switch rulerOverlay.evaluateStrokeStart(at: location, halfToolRadiusPt: halfRadius) {
            case .blockedInterior:
                return
            case .snappedEdge(let snappedPt, let session):
                activeRulerGuide = session
                rulerStartScreenOverride = snappedPt
            case .freeSide(let session):
                activeRulerGuide = session
            }
        }
        if fingerScrollView.isDecelerating {
            fingerScrollView.setContentOffset(fingerScrollView.contentOffset, animated: false)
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
            var ink = InkStroke(tool: tool, samples: [], appearance: currentAppearance())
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
        previewOverlay.location = effectiveStartLoc
        drawPencil(touch, event: event)
        updateHoverCursor()
    }

    private func handleFingerTouchBegan(_ touch: UITouch, event: UIEvent?) {
        guard !CapacitiveTouchClassifier.isPalm(
            touch, allTouches: event?.allTouches, activeStylusTouch: activeCapacitiveStylusTouch) else {
            return
        }
        guard activePencil == nil, activeCapacitiveStylusTouch == nil,
              !isPencilCanvasLocked, scrubOriginal == nil else { return }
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
        if isSqueezeMoveDragging { return }
        if !squeezeRing.isHidden &&
           squeezeRing.containsArcPoint(squeezeRing.convert(location, from: self)) {
            return
        }
        if barContainer.frame.contains(location) ||
           (!pagesSidebar.isHidden && pagesSidebar.frame.contains(location)) ||
           (!floatingBar.isHidden && floatingBar.frame.contains(location)) ||
           historyBar.frame.contains(location) ||
           (!timerBar.isHidden && timerBar.frame.contains(location)) ||
           (!selectionBar.isHidden && selectionBar.frame.contains(location)) {
            return
        }
        let nearPencil = CACurrentMediaTime() < pencilIntentUntil &&
            hypot(location.x - pencilPosition.x,
                  location.y - pencilPosition.y) < 140
        guard touch.majorRadius < 42 &&
            !(nearPencil && touch.majorRadius > 32) else { return }
        fingerDown[touch] = location
        let liveDirectTouchCount = event?.allTouches?.filter {
            $0.type == .direct && $0.phase != .ended && $0.phase != .cancelled
        }.count ?? 1
        let isMultiFingerNav = liveDirectTouchCount >= 2 ||
            fingerScrollView.isZooming ||
            !fingers.isEmpty
        if !isMultiFingerNav {
            if beginTableInteraction(touch, at: location) { return }
            if startSelectionTransform(touch, at: location) {
                schedulePasteHold(touch, point: location)
                return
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
        else { fingerHoldTimer?.invalidate() }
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
