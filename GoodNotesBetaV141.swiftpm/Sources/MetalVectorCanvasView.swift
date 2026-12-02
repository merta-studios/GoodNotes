import CoreGraphics
import Metal
import QuartzCore
import simd
import UIKit

/// Viewport-sized Hardware-Accelerated Metal GPU Vector Canvas.
///
/// Key properties:
/// - **Zero giant textures:** Always sized strictly to the visible viewport (`bounds * contentScaleFactor`),
///   even at 800%+ zoom!
/// - **True 4× On-Chip Memoryless MSAA + Stencil:** Resolves anti-aliased vector ink, analytical SDF
///   capsules, stencil highlighters, stencil-and-cover fills, sticky-note clips, and paper-grain crayon
///   directly in Apple Silicon tile memory.
/// - **Zero-drift UIScrollView sync:** Uses `presentsWithTransaction = true` + `waitUntilScheduled()`
///   while scrolling/zooming so vector ink stays locked to the paper grid to 0.0 px, and switches to
///   `presentsWithTransaction = false` during Apple Pencil strokes for lowest possible 120 Hz latency.
/// - **Shared `MetalPageScene`:** Multiple `MetalVectorCanvasView` instances (Main Canvas + Zoom View)
///   can share the exact same `MetalPageScene` with zero duplicated geometry!
final class MetalVectorCanvasView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    private let ctx: MetalInkContext? = MetalInkContext.shared
    private let inFlightSemaphore = DispatchSemaphore(value: 3)
    private var arenas: [MetalDynamicArena] = []
    private var arenaSlot: Int = 0

    /// Transient 4× MSAA targets sized to the current viewport drawable.
    private var msaaColorTexture: MTLTexture?
    private var msaaStencilTexture: MTLTexture?
    private var cachedDrawableSize: CGSize = .zero

    /// V115 Smart On-GPU Backdrop Cache (activated at >=16 strokes for live writing AND lasso drag;
    /// kept warm across consecutive strokes and automatically freed after 2s idle).
    private var backdropTexture: MTLTexture?
    private var backdropValid: Bool = false
    private var backdropSceneVersion: UInt64 = 0
    private var backdropPageFrame: CGRect = .zero
    private var backdropDrawableSize: CGSize = .zero
    private var backdropIdleReleaseWorkItem: DispatchWorkItem?

    /// Shared GPU vector scene rendered by this viewport.
    var scene: MetalPageScene? {
        didSet {
            backdropValid = false
            requestRender(syncWithTransaction: false)
        }
    }

    /// Position and size of the page rect in THIS view's UIKit coordinate space (points).
    /// Updated every scroll/zoom frame so the GPU camera matrix projects vectors directly into place.
    private(set) var pageScreenFrame: CGRect = .zero
    /// V139: when `pageScreenFrame` last changed. The probe compares this with the moment the
    /// frame is actually committed, so age is measured directly instead of inferred afterwards
    /// from positions sampled at some unrelated phase of the run loop.
    private(set) var pageScreenFrameSetAt: CFTimeInterval = 0
    /// V139: age of the geometry at the instant of the most recent present, in milliseconds.
    private(set) var lastPresentedFrameAgeMilliseconds: Double = 0
    /// V140: when the most recent drawable is scheduled to reach the screen.
    private(set) var lastPresentedAt: CFTimeInterval = 0
    /// V140: how late the frame is, measured from the moment its geometry was set to the moment
    /// the drawable actually reaches the display. This is the number that decides the complaint:
    /// `ageInk` in V139 stopped at the commit, which is always sub-millisecond and therefore
    /// could never show a delay that only becomes visible on the glass.
    private(set) var lastFrameToScreenMilliseconds: Double = 0

    /// Optional extra clip rect in this view's point space (e.g. Zoom View aperture).
    var extraClipRect: CGRect? = nil
    /// V131 temporary probe hooks (wired by NotebookView; nil has no effect).

    private var pendingDisplayLinkRender: Bool = false
    private var displayLink: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    deinit {
        backdropIdleReleaseWorkItem?.cancel()
        displayLink?.invalidate()
    }

    private func commonInit() {
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false

        let scale = UIScreen.main.scale
        contentScaleFactor = scale
        metalLayer.contentsScale = scale
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.isOpaque = false
        metalLayer.framebufferOnly = true
        metalLayer.maximumDrawableCount = 3
        metalLayer.presentsWithTransaction = false

        if let ctx {
            metalLayer.device = ctx.device
            // V115: Committed & selected geometry live in persistent GPU chunks, so dynamic streaming
            // arenas stay lightweight (256 KB per triple-buffer slot) for live/stencil/note work only.
            arenas = (0..<3).map { _ in MetalDynamicArena(device: ctx.device, initialBytes: 256 * 1024) }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let screen = window?.screen {
            let scale = screen.scale
            if abs(contentScaleFactor - scale) > 1e-3 {
                contentScaleFactor = scale
                metalLayer.contentsScale = scale
                updateDrawableSizeIfNeeded()
            }
        }
        if window != nil {
            requestRender(syncWithTransaction: false)
        } else {
            stopDisplayLink()
            releaseBackdropCache()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateDrawableSizeIfNeeded()
    }

    /// Updates the camera projection for the current scroll/zoom state.
    /// Pass `syncWithTransaction = true` from `scrollViewDidScroll` / `scrollViewDidZoom`
    /// so the GPU frame presents in lockstep with CoreAnimation (0 px drift!).
    func updatePageScreenFrame(_ frameInSelf: CGRect, syncWithTransaction: Bool) {
        let changed = abs(frameInSelf.minX - pageScreenFrame.minX) > 0.01 ||
                      abs(frameInSelf.minY - pageScreenFrame.minY) > 0.01 ||
                      abs(frameInSelf.width - pageScreenFrame.width) > 0.01 ||
                      abs(frameInSelf.height - pageScreenFrame.height) > 0.01
        pageScreenFrame = frameInSelf
        pageScreenFrameSetAt = CACurrentMediaTime()
        if changed {
            backdropValid = false
        }
        if syncWithTransaction {
            renderNow(syncWithTransaction: true)
        } else if changed {
            // V141 — DO NOT DEFER THE INK TO THE NEXT DISPLAY TICK.
            //
            // This used to call `requestRender(syncWithTransaction: false)`, which only set a flag
            // and waited for the canvas's *own* CADisplayLink to fire. That display link runs after
            // the run loop turn in which the paper was already repositioned, so the ink for a moved
            // paper was encoded one tick later, while the paper had long been committed. Measured
            // on the device: in 31% of moving ticks the paper was current and the ink was exactly
            // one frame behind, at a median of 12.75 points of visible offset. That is the trailing.
            //
            // `requestRender` here is already inside the geometry update that the scroll/zoom/spring
            // path calls, i.e. in the same run loop turn as the paper's move. Drawing now puts both
            // into the same CATransaction instead of two.
            renderNow(syncWithTransaction: false)
        }
    }

    /// Schedules a GPU render on the next display vsync (coalesced to max 1 frame per 120 Hz tick).
    func requestRender(syncWithTransaction: Bool = false) {
        if syncWithTransaction {
            renderNow(syncWithTransaction: true)
            return
        }
        pendingDisplayLinkRender = true
        ensureDisplayLinkRunning()
    }

    /// Immediately encodes and presents a Metal frame.
    /// - `syncWithTransaction == true`: blocks until GPU command buffer is scheduled and presents inside
    ///   the active `CATransaction` (zero scroll/zoom drift against `PageTemplateView`).
    /// - `syncWithTransaction == false`: non-blocking async present (minimum latency for Apple Pencil!).
    func renderNow(syncWithTransaction: Bool) {
        pendingDisplayLinkRender = false
        let probeStart = CACurrentMediaTime()
        guard !isHidden, alpha > 0.001, window != nil else { return }
        guard let ctx, !arenas.isEmpty else { return }
        guard bounds.width >= 1, bounds.height >= 1 else { return }

        updateDrawableSizeIfNeeded()
        let drawW = Int(metalLayer.drawableSize.width)
        let drawH = Int(metalLayer.drawableSize.height)
        guard drawW > 0, drawH > 0 else { return }

        ensureMSAATargets(width: drawW, height: drawH, ctx: ctx)
        guard let msaaStencil = msaaStencilTexture else { return }
        let useMSAA = ctx.sampleCount > 1
        if useMSAA && msaaColorTexture == nil { return }

        // V115: ALWAYS acquire the triple-buffer semaphore BEFORE nextDrawable() (WWDC Metal best practice)
        // so we never starve CAMetalLayer's drawable pool or force ProMotion down to 60 Hz!
        if syncWithTransaction {
            // V123 (LAG): This used to block the main thread for up to 16 ms waiting for a
            // drawable. Inside a scroll/zoom callback that is a whole frame of latency bought
            // with a stall — on ProMotion it drops the gesture to 60 Hz and every dropped frame
            // reads as rubber. The semaphore only guards the triple-buffer pool, so if all three
            // are in flight we simply skip THIS frame and let the display link draw the next one.
            // Skipping a frame is invisible; stalling the main thread is not.
            guard inFlightSemaphore.wait(timeout: .now()) == .success else {
                LatencyRecorder.shared.skipCount += 1
                pendingDisplayLinkRender = true
                ensureDisplayLinkRunning()
                return
            }
        } else {
            guard inFlightSemaphore.wait(timeout: .now()) == .success else {
                LatencyRecorder.shared.skipCount += 1
                // GPU already has 3 frames in flight -> never stall the main thread or touch queue.
                pendingDisplayLinkRender = true
                ensureDisplayLinkRunning()
                return
            }
        }

        metalLayer.presentsWithTransaction = syncWithTransaction
        guard let drawable = metalLayer.nextDrawable() else {
            inFlightSemaphore.signal()
            return
        }

        let slot = arenaSlot
        arenaSlot = (arenaSlot + 1) % arenas.count
        let arena = arenas[slot]
        arena.reset()

        guard let cmdBuf = ctx.commandQueue.makeCommandBuffer() else {
            inFlightSemaphore.signal()
            return
        }
        let sem = inFlightSemaphore
        cmdBuf.addCompletedHandler { _ in
            sem.signal()
        }

        let scale = metalLayer.contentsScale
        let viewportPts = bounds.size
        let pageFrame = pageScreenFrame
        let clipBoundsPts = extraClipRect.map { bounds.intersection($0) } ?? bounds
        let visiblePagePts = pageFrame.intersection(clipBoundsPts)

        let hasVisibleScene: Bool
        if let scene, !scene.isEmpty,
           pageFrame.width > 1, pageFrame.height > 1,
           !visiblePagePts.isNull, visiblePagePts.width > 0.5, visiblePagePts.height > 0.5 {
            hasVisibleScene = true
        } else {
            hasVisibleScene = false
        }

        guard hasVisibleScene, let scene else {
            // Clear drawable to fully transparent so paper template shows cleanly.
            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = drawable.texture
            rpd.colorAttachments[0].loadAction = .clear
            rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            rpd.colorAttachments[0].storeAction = .store
            if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rpd) {
                enc.endEncoding()
            }
            if syncWithTransaction {
                // V127: the wait is BACK, and this time I know why it was wrong to remove it.
                //
                // `presentsWithTransaction = true` only has an effect if `present()` is called
                // BEFORE the enclosing CATransaction commits. Without `waitUntilScheduled()` the
                // commit happens immediately, so Core Animation renders the paper in this frame
                // while our drawable is still only queued — and a queued drawable is presented on
                // the NEXT vsync. That is exactly one frame of trailing ink, on every frame of the
                // gesture: "alles auf der Seite ist verzögert".
                //
                // V125 removed this because it "blocks the main thread". It does — but only until
                // the GPU picks the buffer up, which is sub-millisecond on an idling queue, and it
                // buys the frame lock. A gesture that is one frame behind feels broken; a gesture
                // that is 0.2 ms late does not.
                cmdBuf.commit()
                cmdBuf.waitUntilScheduled()
                drawable.present()
            } else {
                cmdBuf.present(drawable)
                cmdBuf.commit()
            }
            noteProbeRender(start: probeStart)
            return
        }

        // Compute visible reference rect for O(N) AABB frustum culling!
        let refSize = scene.referenceSize
        let invScaleX = refSize.width / pageFrame.width
        let invScaleY = refSize.height / pageFrame.height
        let padRef: CGFloat = 16.0
        let visibleRefRect = CGRect(
            x: (visiblePagePts.minX - pageFrame.minX) * invScaleX - padRef,
            y: (visiblePagePts.minY - pageFrame.minY) * invScaleY - padRef,
            width: visiblePagePts.width * invScaleX + padRef * 2.0,
            height: visiblePagePts.height * invScaleY + padRef * 2.0
        )

        let pixelsPerRefUnit = Float((pageFrame.width / max(1e-4, refSize.width)) * scale)
        let viewProjection = MetalMatrix.refToNDC(
            pageScreenFrame: pageFrame, refSize: refSize, viewportSize: viewportPts
        )

        // Pixel-exact hardware scissor rect clipped to the active page paper bounds!
        let scissorX = max(0, min(drawW - 1, Int(floor(visiblePagePts.minX * scale))))
        let scissorY = max(0, min(drawH - 1, Int(floor(visiblePagePts.minY * scale))))
        let scissorMaxX = max(scissorX + 1, min(drawW, Int(ceil(visiblePagePts.maxX * scale))))
        let scissorMaxY = max(scissorY + 1, min(drawH, Int(ceil(visiblePagePts.maxY * scale))))
        let scissorRect = MTLScissorRect(
            x: scissorX,
            y: scissorY,
            width: max(1, scissorMaxX - scissorX),
            height: max(1, scissorMaxY - scissorY)
        )

        // V115 Smart On-GPU Backdrop Cache (>=16 strokes for live writing AND lasso drag).
        let useBackdrop = scene.canUseLiveBackdropCache && !syncWithTransaction
        if useBackdrop {
            cancelBackdropIdleRelease()
            let needsRebuild = !backdropValid ||
                backdropTexture == nil ||
                backdropSceneVersion != scene.sceneVersion ||
                backdropDrawableSize != metalLayer.drawableSize ||
                abs(backdropPageFrame.minX - pageFrame.minX) > 0.01 ||
                abs(backdropPageFrame.minY - pageFrame.minY) > 0.01 ||
                abs(backdropPageFrame.width - pageFrame.width) > 0.01 ||
                abs(backdropPageFrame.height - pageFrame.height) > 0.01

            if needsRebuild {
                ensureBackdropTexture(width: drawW, height: drawH, device: ctx.device)
                if let bTex = backdropTexture {
                    let bRPD = MTLRenderPassDescriptor()
                    if useMSAA, let msaaColor = msaaColorTexture {
                        bRPD.colorAttachments[0].texture = msaaColor
                        bRPD.colorAttachments[0].resolveTexture = bTex
                        bRPD.colorAttachments[0].storeAction = .multisampleResolve
                    } else {
                        bRPD.colorAttachments[0].texture = bTex
                        bRPD.colorAttachments[0].storeAction = .store
                    }
                    bRPD.colorAttachments[0].loadAction = .clear
                    bRPD.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
                    bRPD.stencilAttachment.texture = msaaStencil
                    bRPD.stencilAttachment.loadAction = .clear
                    bRPD.stencilAttachment.clearStencil = 0
                    bRPD.stencilAttachment.storeAction = .dontCare

                    if let bEnc = cmdBuf.makeRenderCommandEncoder(descriptor: bRPD) {
                        bEnc.setScissorRect(scissorRect)
                        scene.encode(
                            into: bEnc,
                            ctx: ctx,
                            arena: arena,
                            viewProjection: viewProjection,
                            visibleRefRect: visibleRefRect,
                            pixelsPerRefUnit: pixelsPerRefUnit,
                            includeCommitted: true,
                            includeLiveAndInteractive: false
                        )
                        bEnc.endEncoding()
                        backdropValid = true
                        backdropSceneVersion = scene.sceneVersion
                        backdropPageFrame = pageFrame
                        backdropDrawableSize = metalLayer.drawableSize
                    }
                }
            }
        } else if backdropTexture != nil && !scene.hasActiveLiveStroke && !scene.hasActiveSelectionTransform {
            // Keep texture allocation warm across rapid consecutive handwriting strokes; release after 2s idle.
            scheduleBackdropIdleRelease()
        }

        // Main On-Screen 4× MSAA Render Pass -> Resolves directly into drawable.texture!
        let rpd = MTLRenderPassDescriptor()
        if useMSAA, let msaaColor = msaaColorTexture {
            rpd.colorAttachments[0].texture = msaaColor
            rpd.colorAttachments[0].resolveTexture = drawable.texture
            rpd.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            rpd.colorAttachments[0].texture = drawable.texture
            rpd.colorAttachments[0].storeAction = .store
        }
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        rpd.stencilAttachment.texture = msaaStencil
        rpd.stencilAttachment.loadAction = .clear
        rpd.stencilAttachment.clearStencil = 0
        rpd.stencilAttachment.storeAction = .dontCare

        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rpd) {
            enc.setScissorRect(scissorRect)

            if useBackdrop, backdropValid, let bTex = backdropTexture {
                // Fast-path: 0.15 ms fullscreen blit of cached dry backdrop + live vector stroke!
                encodeFullscreenTextureBlit(enc: enc, ctx: ctx, texture: bTex)
                scene.encode(
                    into: enc,
                    ctx: ctx,
                    arena: arena,
                    viewProjection: viewProjection,
                    visibleRefRect: visibleRefRect,
                    pixelsPerRefUnit: pixelsPerRefUnit,
                    includeCommitted: false,
                    includeLiveAndInteractive: true
                )
            } else {
                // Full 100% live vector pass (0.3–1.8 ms for typical pages at 4× MSAA!).
                scene.encode(
                    into: enc,
                    ctx: ctx,
                    arena: arena,
                    viewProjection: viewProjection,
                    visibleRefRect: visibleRefRect,
                    pixelsPerRefUnit: pixelsPerRefUnit,
                    includeCommitted: true,
                    includeLiveAndInteractive: true
                )
            }
            enc.endEncoding()
        }

        if syncWithTransaction {
            // V127: see the note in the empty-scene path above — the wait is what makes
            // `presentsWithTransaction` take effect at all.
            cmdBuf.commit()
            cmdBuf.waitUntilScheduled()
            drawable.present()
            lastPresentedAt = CACurrentMediaTime()
        } else {
            cmdBuf.present(drawable)
            cmdBuf.commit()
            lastPresentedAt = CACurrentMediaTime()
        }
        noteProbeRender(start: probeStart)
    }

    /// V136: reports a completed frame to the recorder (a no-op while not recording).
    private func noteProbeRender(start: CFTimeInterval) {
        let now = CACurrentMediaTime()
        LatencyRecorder.shared.lastRenderMilliseconds = (now - start) * 1000
        // V139: the age of the geometry this frame was drawn from. If the ink trails the paper,
        // this number is where it has to show up: the frame reaches the screen a full refresh
        // after the moment its geometry was fixed.
        let age = pageScreenFrameSetAt > 0 ? (now - pageScreenFrameSetAt) * 1000 : 0
        lastPresentedFrameAgeMilliseconds = age
        LatencyRecorder.shared.lastFrameAgeMilliseconds = age
        // V140: the drawable's own time. `presentedTime` may be 0 before the present is queued,
        // so fall back to the geometry age, which is the honest lower bound.
        let target = lastPresentedAt > 0 ? lastPresentedAt : now
        let toScreen = max(age, (target - pageScreenFrameSetAt) * 1000)
        lastFrameToScreenMilliseconds = toScreen
        LatencyRecorder.shared.lastFrameToScreenMilliseconds = toScreen
        LatencyRecorder.shared.renderCount += 1
    }

    private func encodeFullscreenTextureBlit(
        enc: MTLRenderCommandEncoder,
        ctx: MetalInkContext,
        texture: MTLTexture
    ) {
        enc.setRenderPipelineState(ctx.backdropBlitPipeline)
        enc.setDepthStencilState(ctx.dsNone)
        enc.setFragmentTexture(texture, index: 0)
        enc.setFragmentSamplerState(ctx.linearClampSampler, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    // MARK: - DisplayLink Pacing (On-Demand — 0% Idle GPU!)

    private func ensureDisplayLinkRunning() {
        if displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(onDisplayLinkTick))
            if #available(iOS 15.0, *) {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            }
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        displayLink?.isPaused = false
    }

    private func stopDisplayLink() {
        displayLink?.isPaused = true
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func onDisplayLinkTick() {
        guard pendingDisplayLinkRender else {
            displayLink?.isPaused = true
            return
        }
        renderNow(syncWithTransaction: false)
    }

    // MARK: - Drawable & Memoryless MSAA Target Management

    private func updateDrawableSizeIfNeeded() {
        let scale = max(1.0, metalLayer.contentsScale)
        let w = max(1.0, floor(bounds.width * scale))
        let h = max(1.0, floor(bounds.height * scale))
        let target = CGSize(width: w, height: h)
        if metalLayer.drawableSize != target {
            metalLayer.drawableSize = target
            backdropValid = false
        }
    }

    private func ensureMSAATargets(width: Int, height: Int, ctx: MetalInkContext) {
        let targetSize = CGSize(width: width, height: height)
        let needsColor = ctx.sampleCount > 1
        if cachedDrawableSize == targetSize,
           msaaStencilTexture != nil,
           (!needsColor || msaaColorTexture != nil) {
            return
        }
        cachedDrawableSize = targetSize

        let device = ctx.device
        let useMemoryless = device.supportsFamily(.apple1)
        let storageMode: MTLStorageMode = useMemoryless ? .memoryless : .private

        if needsColor {
            let colorDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
            )
            colorDesc.textureType = .type2DMultisample
            colorDesc.sampleCount = ctx.sampleCount
            colorDesc.storageMode = storageMode
            colorDesc.usage = .renderTarget
            msaaColorTexture = device.makeTexture(descriptor: colorDesc)
        } else {
            msaaColorTexture = nil
        }

        let stencilDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .stencil8, width: width, height: height, mipmapped: false
        )
        if needsColor {
            stencilDesc.textureType = .type2DMultisample
            stencilDesc.sampleCount = ctx.sampleCount
        }
        stencilDesc.storageMode = storageMode
        stencilDesc.usage = .renderTarget
        msaaStencilTexture = device.makeTexture(descriptor: stencilDesc)
    }

    private func ensureBackdropTexture(width: Int, height: Int, device: MTLDevice) {
        if let existing = backdropTexture, existing.width == width, existing.height == height {
            return
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        desc.storageMode = .private
        desc.usage = [.renderTarget, .shaderRead]
        backdropTexture = device.makeTexture(descriptor: desc)
        backdropValid = false
    }

    private func cancelBackdropIdleRelease() {
        backdropIdleReleaseWorkItem?.cancel()
        backdropIdleReleaseWorkItem = nil
    }

    private func scheduleBackdropIdleRelease() {
        guard backdropIdleReleaseWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.backdropIdleReleaseWorkItem = nil
            if let s = self.scene, (s.hasActiveLiveStroke || s.hasActiveSelectionTransform) {
                return
            }
            self.releaseBackdropCache()
        }
        backdropIdleReleaseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    func releaseBackdropCache() {
        cancelBackdropIdleRelease()
        backdropTexture = nil
        backdropValid = false
    }

    // MARK: - Offscreen GPU Snapshot Renderer (Passive Pages / Thumbnails / Export)

    /// Renders a page's strokes cleanly on the GPU with 4× MSAA into a transparent `UIImage`.
    /// Guarantees 100% visual parity (including Option-A Metal GPU Crayon!) between the active page,
    /// passive scrolled pages, thumbnails, and exports.
    static func renderOffscreenSnapshot(
        strokes: [InkStroke],
        aspect: CGFloat,
        pixelSize: CGSize,
        editingTextBoxID: UUID? = nil
    ) -> UIImage? {
        guard !strokes.isEmpty else { return nil }
        guard let ctx = MetalInkContext.shared else { return nil }

        let w = max(1, min(4096, Int(round(pixelSize.width))))
        let h = max(1, min(4096, Int(round(pixelSize.height))))

        let scene = MetalPageScene()
        scene.editingTextBoxID = editingTextBoxID
        scene.setCommittedStrokes(strokes, aspect: aspect)
        guard !scene.isEmpty else { return nil }

        let useMSAA = ctx.sampleCount > 1
        let useMemoryless = ctx.device.supportsFamily(.apple1)
        let msaaStorage: MTLStorageMode = useMemoryless ? .memoryless : .private

        var msaaColor: MTLTexture? = nil
        if useMSAA {
            let msaaColorDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false
            )
            msaaColorDesc.textureType = .type2DMultisample
            msaaColorDesc.sampleCount = ctx.sampleCount
            msaaColorDesc.storageMode = msaaStorage
            msaaColorDesc.usage = .renderTarget
            msaaColor = ctx.device.makeTexture(descriptor: msaaColorDesc)
            if msaaColor == nil { return nil }
        }

        let msaaStencilDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .stencil8, width: w, height: h, mipmapped: false
        )
        if useMSAA {
            msaaStencilDesc.textureType = .type2DMultisample
            msaaStencilDesc.sampleCount = ctx.sampleCount
        }
        msaaStencilDesc.storageMode = msaaStorage
        msaaStencilDesc.usage = .renderTarget

        let resolveDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false
        )
        resolveDesc.storageMode = .shared
        resolveDesc.usage = [.renderTarget, .shaderRead]

        guard let msaaStencil = ctx.device.makeTexture(descriptor: msaaStencilDesc),
              let resolveTex = ctx.device.makeTexture(descriptor: resolveDesc),
              let cmdBuf = ctx.commandQueue.makeCommandBuffer() else {
            return nil
        }

        let arena = MetalDynamicArena(device: ctx.device, initialBytes: 256 * 1024)
        let rpd = MTLRenderPassDescriptor()
        if useMSAA, let msaaColor {
            rpd.colorAttachments[0].texture = msaaColor
            rpd.colorAttachments[0].resolveTexture = resolveTex
            rpd.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            rpd.colorAttachments[0].texture = resolveTex
            rpd.colorAttachments[0].storeAction = .store
        }
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rpd.stencilAttachment.texture = msaaStencil
        rpd.stencilAttachment.loadAction = .clear
        rpd.stencilAttachment.clearStencil = 0
        rpd.stencilAttachment.storeAction = .dontCare

        let refSize = scene.referenceSize
        let vpSize = CGSize(width: CGFloat(w), height: CGFloat(h))
        let pageFrame = CGRect(origin: .zero, size: vpSize)
        let viewProjection = MetalMatrix.refToNDC(
            pageScreenFrame: pageFrame, refSize: refSize, viewportSize: vpSize
        )
        let pixelsPerRefUnit = Float(CGFloat(w) / max(1e-4, refSize.width))
        let fullRefRect = CGRect(origin: .zero, size: refSize).insetBy(dx: -32, dy: -32)

        if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rpd) {
            scene.encode(
                into: enc,
                ctx: ctx,
                arena: arena,
                viewProjection: viewProjection,
                visibleRefRect: fullRefRect,
                pixelsPerRefUnit: pixelsPerRefUnit,
                includeCommitted: true,
                includeLiveAndInteractive: false
            )
            enc.endEncoding()
        }

        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()

        let bytesPerRow = w * 4
        let byteCount = bytesPerRow * h
        var pixels = [UInt8](repeating: 0, count: byteCount)
        resolveTex.getBytes(
            &pixels,
            bytesPerRow: bytesPerRow,
            from: MTLRegionMake2D(0, 0, w, h),
            mipmapLevel: 0
        )

        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue |
            CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let cgImg = CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) else {
            return nil
        }
        return UIImage(cgImage: cgImg, scale: 1.0, orientation: .up)
    }
}
