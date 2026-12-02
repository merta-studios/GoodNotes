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
    // V132 — PLAIN layer, not CAMetalLayer.
    //
    // The whole point of V132 is that the finished frame is handed to `CALayer.contents`, because
    // a `contents` change commits together with the layer geometry while a presented
    // `CAMetalDrawable` lands one refresh later. `contents` is only meaningful on a plain layer:
    // a `CAMetalLayer` owns its content through drawables, and assigning `contents` on one is
    // undefined — it crashed the app on launch ("Unknown Crash", no build failure).
    //
    // The Metal layer therefore lives as a SUBLAYER used only by the drawable fallback path. In
    // the normal path it stays hidden and the plain layer shows the IOSurface.
    override class var layerClass: AnyClass { CALayer.self }

    private let metalSubLayer = CAMetalLayer()
    /// The layer whose `contents` receives finished surfaces (the view's own backing layer).
    var contentLayer: CALayer { layer }
    /// Kept for the drawable fallback path and for `.drawableSize` bookkeeping.
    var metalLayer: CAMetalLayer { metalSubLayer }

    private let ctx: MetalInkContext? = MetalInkContext.shared
    private let inFlightSemaphore = DispatchSemaphore(value: 3)
    /// V132: renders into IOSurfaces and hands the finished one to `layer.contents`.
    private lazy var surfaceRing: MetalSurfaceRing? = ctx.map { MetalSurfaceRing(device: $0.device) }
    /// Fallback flag: if surfaces cannot be created we keep presenting drawables (old behaviour).
    private var surfaceRingUnavailable = false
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

    /// Optional extra clip rect in this view's point space (e.g. Zoom View aperture).
    var extraClipRect: CGRect? = nil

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

        // V132: the view's own (plain) layer carries the finished IOSurface as `contents`.
        layer.contentsScale = scale
        layer.isOpaque = false
        layer.masksToBounds = true

        // The Metal sublayer is only used by the drawable fallback path.
        metalSubLayer.contentsScale = scale
        metalSubLayer.pixelFormat = .bgra8Unorm
        metalSubLayer.isOpaque = false
        metalSubLayer.framebufferOnly = true
        metalSubLayer.maximumDrawableCount = 3
        metalSubLayer.presentsWithTransaction = false
        metalSubLayer.isHidden = true
        metalSubLayer.frame = bounds
        if metalSubLayer.superlayer == nil {
            layer.addSublayer(metalSubLayer)
        }

        if let ctx {
            metalSubLayer.device = ctx.device
            // V115: Committed & selected geometry live in persistent GPU chunks, so dynamic streaming
            // arenas stay lightweight (256 KB per triple-buffer slot) for live/stencil/note work only.
            arenas = (0..<3).map { _ in MetalDynamicArena(device: ctx.device, initialBytes: 256 * 1024) }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The fallback sublayer and the backing layer must always cover the same area.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if metalSubLayer.frame != bounds { metalSubLayer.frame = bounds }
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if let screen = window?.screen {
            let scale = screen.scale
            if abs(contentScaleFactor - scale) > 1e-3 {
                contentScaleFactor = scale
                layer.contentsScale = scale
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
        if changed {
            backdropValid = false
        }
        if syncWithTransaction {
            renderNow(syncWithTransaction: true)
        } else if changed {
            requestRender(syncWithTransaction: false)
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

        // V132 — RENDER INTO AN IOSURFACE, PRESENT IT AS `layer.contents`.
        //
        // See `MetalSurfaceRing` for the full reasoning. In short: a CAMetalDrawable reaches the
        // screen one refresh AFTER the layer geometry committed in the same transaction, while a
        // plain `contents` change commits WITH it. The paper is on the second route, the ink used
        // to be on the first — that is the entire, constant, content-independent delay.
        //
        // If the surfaces cannot be created on this device we fall back to the old drawable path
        // instead of showing nothing.
        var surfaceIndex: Int?
        var drawable: CAMetalDrawable?
        var targetTexture: MTLTexture?

        if !surfaceRingUnavailable, let ring = surfaceRing,
           ring.prepare(width: drawW, height: drawH),
           let claimed = ring.acquireForRender() {
            surfaceIndex = claimed.index
            targetTexture = claimed.texture
        } else {
            // Fallback path (unchanged from V131).
            if syncWithTransaction {
                guard inFlightSemaphore.wait(timeout: .now()) == .success else {
                    pendingDisplayLinkRender = true
                    ensureDisplayLinkRunning()
                    return
                }
            } else {
                guard inFlightSemaphore.wait(timeout: .now()) == .success else {
                    pendingDisplayLinkRender = true
                    ensureDisplayLinkRunning()
                    return
                }
            }
            metalLayer.presentsWithTransaction = syncWithTransaction
            guard let d = metalLayer.nextDrawable() else {
                inFlightSemaphore.signal()
                return
            }
            drawable = d
            targetTexture = d.texture
        }

        // Every slot still on screen: skip this frame, exactly like the old drawable guard.
        guard let renderTarget = targetTexture else {
            pendingDisplayLinkRender = true
            ensureDisplayLinkRunning()
            return
        }

        let slot = arenaSlot
        arenaSlot = (arenaSlot + 1) % arenas.count
        let arena = arenas[slot]
        arena.reset()

        guard let cmdBuf = ctx.commandQueue.makeCommandBuffer() else {
            // Only signal when this frame actually took the semaphore (drawable fallback path).
            if surfaceIndex == nil { inFlightSemaphore.signal() }
            return
        }
        // The drawable fallback path relies on completion to recycle its buffer; the surface path
        // recycles through the ring instead, so it must not touch this semaphore.
        if surfaceIndex == nil {
            let sem = inFlightSemaphore
            cmdBuf.addCompletedHandler { _ in
                sem.signal()
            }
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
            // Clear the target to fully transparent so the paper template shows cleanly.
            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = renderTarget
            rpd.colorAttachments[0].loadAction = .clear
            rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            rpd.colorAttachments[0].storeAction = .store
            if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rpd) {
                enc.endEncoding()
            }
            presentFrame(cmdBuf: cmdBuf, drawable: drawable,
                         surfaceIndex: surfaceIndex, syncWithTransaction: syncWithTransaction)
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
            rpd.colorAttachments[0].resolveTexture = renderTarget
            rpd.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            rpd.colorAttachments[0].texture = renderTarget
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

        presentFrame(cmdBuf: cmdBuf, drawable: drawable,
                     surfaceIndex: surfaceIndex, syncWithTransaction: syncWithTransaction)
    }

    /// V132: finishes a frame.
    ///
    /// Surface path: commit, then set the surface as `layer.contents` — a layer property, so it
    /// commits together with the paper's geometry in the same `CATransaction`.
    /// Fallback path: unchanged drawable presentation.
    private func presentFrame(cmdBuf: MTLCommandBuffer,
                              drawable: CAMetalDrawable?,
                              surfaceIndex: Int?,
                              syncWithTransaction: Bool) {
        if let index = surfaceIndex, let ring = surfaceRing {
            // V132: the finished surface becomes `contents` of the view's PLAIN backing layer.
            // `contents` is a layer property, so this commits in the same CATransaction as the
            // paper's position — which is the entire fix.
            //
            // `waitUntilScheduled` (not `waitUntilCompleted`): it orders our GPU writes before the
            // compositor reads the surface without stalling the main thread for the render.
            cmdBuf.commit()
            cmdBuf.waitUntilScheduled()
            if !metalSubLayer.isHidden { metalSubLayer.isHidden = true }
            ring.present(index: index, on: contentLayer) {}
            return
        }
        // Drawable fallback: the Metal sublayer has to be visible again.
        if metalSubLayer.isHidden { metalSubLayer.isHidden = false }
        guard let drawable else {
            cmdBuf.commit()
            return
        }
        if syncWithTransaction {
            cmdBuf.commit()
            cmdBuf.waitUntilScheduled()
            drawable.present()
        } else {
            cmdBuf.present(drawable)
            cmdBuf.commit()
        }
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
