import UIKit
import Metal
import QuartzCore
import simd

// MARK: - V187 (#7): Real-Time 120 FPS Metal SDF 3D Liquid Glass Cursive Title ("GoodNotes Advanced")
// Self-contained (`CAMetalLayer` + runtime-compiled MSL shader, zero edits to frozen canvas shaders).
// Includes a matching layered CoreGraphics optical-glass fallback when Metal is unavailable.

final class HomeLiquidGlassTitleView: UIView {

    // MARK: - Packed GPU Types (Exact 16-byte / 4-byte alignment matching MSL structs)

    private struct GlassSegmentGPU {
        var ax: Float
        var ay: Float
        var ar: Float
        var bx: Float
        var by: Float
        var br: Float
        var strokeID: Int32
        var segIndex: Int32
    }

    private struct GlassBinGPU {
        var start: UInt32
        var count: UInt32
    }

    private struct GlassUniformsGPU {
        var viewportSize: SIMD2<Float>
        var worldOrigin: SIMD2<Float>
        var waveOriginPt: SIMD2<Float>
        var invScale: Float
        var pxSize: Float
        var invBackingScale: Float
        var minX: Float
        var invBinWidth: Float
        var binCount: UInt32
        var isDark: UInt32
        var shimmerPhase: Float
        var tipFadeAlpha: Float
        var pad0: Float
    }

    // MARK: - State

    private static let binCount = 64
    private static let totalWriteDuration: CFTimeInterval = 2.25
    private static let postWriteShimmerDuration: CFTimeInterval = 0.65

    private let metalLayer = CAMetalLayer()
    private var device: MTLDevice?
    private var commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?
    private var segmentBuffer: MTLBuffer?
    private var binBuffer: MTLBuffer?
    private var indexBuffer: MTLBuffer?

    private var allSegments: [GlassSegmentGPU]
    private var cumulativeTime: [Float]      // Normalized [0, 1] reveal time per segment (with natural pen-lift beats)
    private var strokePolylines: [[(CGPoint, CGFloat)]]
    private var worldMinX: Float
    private var worldMaxX: Float
    private var worldMinY: Float
    private var worldMaxY: Float

    /// V191 (#12): In narrow multitasking windows, wrap "GoodNotes" and "Advanced" onto 2 separate lines.
    var prefersTwoLines: Bool = false {
        didSet {
            guard prefersTwoLines != oldValue else { return }
            rebuildGeometryForLineMode()
        }
    }

    private var activeSegmentIndices: [UInt32] = []
    private var binsScratch: [GlassBinGPU] = Array(repeating: GlassBinGPU(start: 0, count: 0), count: binCount)

    private var isDarkMode = false
    /// Top-left origin of this view in the parent header band's point coordinate space,
    /// ensuring Snell-refracted ocean waves inside the Liquid Glass align sub-pixel-exact
    /// with `HomeOceanWavesBackdropView` directly underneath.
    var waveOriginInHeader: CGPoint = .zero {
        didSet {
            if abs(oldValue.x - waveOriginInHeader.x) > 0.25 ||
               abs(oldValue.y - waveOriginInHeader.y) > 0.25 {
                renderNow()
            }
        }
    }
    private var progress: Float = 0.0
    private var shimmerPhase: Float = 0.0
    private var isAnimating = false
    private var animationStartTime: CFTimeInterval = 0
    private var displayLink: CADisplayLink?
    private var useCoreGraphicsFallback = false
    private var lastDrawableSize: CGSize = .zero

    // MARK: - Lifecycle

    override init(frame: CGRect) {
        let built = Self.buildCursiveGeometry(twoLines: false)
        self.allSegments = built.segments
        self.cumulativeTime = built.revealTimes
        self.strokePolylines = built.polylines
        self.worldMinX = built.minX
        self.worldMaxX = built.maxX
        self.worldMinY = built.minY
        self.worldMaxY = built.maxY

        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "GoodNotes Advanced"
        accessibilityTraits = .header

        setupMetal()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    deinit {
        displayLink?.invalidate()
        displayLink = nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopDisplayLink()
        } else {
            let scale = min(3.0, max(1.0, window?.screen.scale ?? UIScreen.main.scale))
            metalLayer.contentsScale = scale
            if isAnimating {
                startDisplayLink()
            } else {
                renderNow()
            }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = min(3.0, max(1.0, window?.screen.scale ?? UIScreen.main.scale))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = bounds
        metalLayer.contentsScale = scale
        CATransaction.commit()

        let targetPx = CGSize(
            width: max(1, floor(bounds.width * scale)),
            height: max(1, floor(bounds.height * scale))
        )
        if targetPx != lastDrawableSize {
            lastDrawableSize = targetPx
            if !useCoreGraphicsFallback {
                metalLayer.drawableSize = targetPx
            }
            renderNow()
        }
    }

    // MARK: - Public API (Drop-In for HomeScreenView)

    func updateTheme(isDark: Bool) {
        guard isDarkMode != isDark else { return }
        isDarkMode = isDark
        renderNow()
    }

    func prepareBlankForAnimation() {
        stopDisplayLink()
        isAnimating = false
        progress = 0.0
        shimmerPhase = 0.0
        renderNow()
    }

    func replayWriteAnimation() {
        stopDisplayLink()
        if UIAccessibility.isReduceMotionEnabled {
            isAnimating = false
            progress = 1.0
            shimmerPhase = 1.0
            renderNow()
            return
        }
        progress = 0.0
        shimmerPhase = 0.0
        isAnimating = true
        animationStartTime = CACurrentMediaTime()
        renderNow()
        startDisplayLink()
    }

    // MARK: - Display Link (120 FPS ProMotion Write-On, Auto-Idles When Settled)

    private func startDisplayLink() {
        guard displayLink == nil, window != nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(stepAnimation(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func stepAnimation(_ link: CADisplayLink) {
        let elapsed = max(0, CACurrentMediaTime() - animationStartTime)
        let writeT = min(1.0, elapsed / Self.totalWriteDuration)
        // Smooth organic calligraphy pacing: crisp entry, fluid middle flow, graceful finish.
        let eased = Float(writeT * writeT * (3.0 - 2.0 * writeT))
        let blended = Float(writeT) * 0.28 + eased * 0.72
        progress = max(0, min(1, blended))

        let shimmerElapsed = max(0, elapsed - Self.totalWriteDuration * 0.45)
        let shimmerTotal = Self.totalWriteDuration * 0.55 + Self.postWriteShimmerDuration
        shimmerPhase = Float(min(1.0, shimmerElapsed / max(0.1, shimmerTotal)))

        renderNow()

        if elapsed >= Self.totalWriteDuration + Self.postWriteShimmerDuration {
            progress = 1.0
            shimmerPhase = 1.0
            isAnimating = false
            stopDisplayLink()
            renderNow()
        }
    }

    // MARK: - Metal Setup

    private func setupMetal() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue() else {
            useCoreGraphicsFallback = true
            return
        }
        do {
            let library = try dev.makeLibrary(source: Self.metalShaderSource, options: nil)
            guard let vf = library.makeFunction(name: "glassTitleVertex"),
                  let ff = library.makeFunction(name: "glassTitleFragment") else {
                useCoreGraphicsFallback = true
                return
            }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vf
            desc.fragmentFunction = ff
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            desc.colorAttachments[0].isBlendingEnabled = false

            let pipe = try dev.makeRenderPipelineState(descriptor: desc)
            guard !allSegments.isEmpty,
                  let segBuf = dev.makeBuffer(
                    bytes: allSegments,
                    length: MemoryLayout<GlassSegmentGPU>.stride * allSegments.count,
                    options: .storageModeShared
                  ),
                  let binBuf = dev.makeBuffer(
                    length: MemoryLayout<GlassBinGPU>.stride * Self.binCount,
                    options: .storageModeShared
                  ) else {
                useCoreGraphicsFallback = true
                return
            }

            self.device = dev
            self.commandQueue = queue
            self.pipelineState = pipe
            self.segmentBuffer = segBuf
            self.binBuffer = binBuf

            metalLayer.device = dev
            metalLayer.pixelFormat = .bgra8Unorm
            metalLayer.framebufferOnly = true
            metalLayer.isOpaque = false
            metalLayer.backgroundColor = UIColor.clear.cgColor
            metalLayer.presentsWithTransaction = false
            layer.addSublayer(metalLayer)
            useCoreGraphicsFallback = false
        } catch {
            useCoreGraphicsFallback = true
        }
    }

    // MARK: - X-Binning & Rendering

    private func renderNow() {
        guard bounds.width > 4, bounds.height > 4 else { return }
        if useCoreGraphicsFallback {
            setNeedsDisplay()
            return
        }
        guard let dev = device,
              let queue = commandQueue,
              let pipe = pipelineState,
              let segBuf = segmentBuffer,
              let binBuf = binBuffer else {
            return
        }
        let scale = min(3.0, max(1.0, window?.screen.scale ?? UIScreen.main.scale))
        let pxW = max(1, floor(bounds.width * scale))
        let pxH = max(1, floor(bounds.height * scale))
        if metalLayer.drawableSize.width != pxW || metalLayer.drawableSize.height != pxH {
            metalLayer.drawableSize = CGSize(width: pxW, height: pxH)
        }
        guard let drawable = metalLayer.nextDrawable(),
              let cmd = queue.makeCommandBuffer() else {
            return
        }

        // Determine active prefix of segments revealed at `progress`, plus smoothly interpolating tip.
        let p = progress
        var visibleCount = 0
        if p >= 0.9999 {
            visibleCount = allSegments.count
        } else if p > 0.0001 {
            // Binary search on monotonically increasing `cumulativeTime`
            var lo = 0
            var hi = cumulativeTime.count
            while lo < hi {
                let mid = (lo + hi) >> 1
                if cumulativeTime[mid] <= p {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            visibleCount = lo
        }

        // Build exact 64-column X-bin spatial index on CPU (< 0.05 ms for ~611 segments).
        let spanX = max(1e-3, worldMaxX - worldMinX)
        let invBinW = Float(Self.binCount) / spanX
        let margin: Float = 0.42
        var counts = [Int](repeating: 0, count: Self.binCount)
        var totalEntries = 0

        if visibleCount > 0 {
            for i in 0..<visibleCount {
                let s = allSegments[i]
                let pad = max(s.ar, s.br) + margin
                let b0 = max(0, min(Self.binCount - 1, Int(floor((min(s.ax, s.bx) - pad - worldMinX) * invBinW))))
                let b1 = max(0, min(Self.binCount - 1, Int(floor((max(s.ax, s.bx) + pad - worldMinX) * invBinW))))
                for b in b0...b1 {
                    counts[b] += 1
                    totalEntries += 1
                }
            }
        }

        var cursor: UInt32 = 0
        var writePos = [Int](repeating: 0, count: Self.binCount)
        for b in 0..<Self.binCount {
            let c = counts[b]
            binsScratch[b] = GlassBinGPU(start: cursor, count: UInt32(c))
            writePos[b] = Int(cursor)
            cursor += UInt32(c)
        }

        let neededIndices = max(1, totalEntries)
        if activeSegmentIndices.count < neededIndices {
            activeSegmentIndices = [UInt32](repeating: 0, count: max(neededIndices, 2048))
        }
        if visibleCount > 0 {
            for i in 0..<visibleCount {
                let s = allSegments[i]
                let pad = max(s.ar, s.br) + margin
                let b0 = max(0, min(Self.binCount - 1, Int(floor((min(s.ax, s.bx) - pad - worldMinX) * invBinW))))
                let b1 = max(0, min(Self.binCount - 1, Int(floor((max(s.ax, s.bx) + pad - worldMinX) * invBinW))))
                let uIdx = UInt32(i)
                for b in b0...b1 {
                    let wp = writePos[b]
                    activeSegmentIndices[wp] = uIdx
                    writePos[b] = wp + 1
                }
            }
        }

        let idxByteLen = neededIndices * MemoryLayout<UInt32>.stride
        if indexBuffer == nil || (indexBuffer?.length ?? 0) < idxByteLen {
            let allocBytes = max(idxByteLen, 4096 * MemoryLayout<UInt32>.stride)
            indexBuffer = dev.makeBuffer(length: allocBytes, options: .storageModeShared)
        }
        guard let idxBuf = indexBuffer else { return }

        binBuf.contents().copyMemory(
            from: binsScratch,
            byteCount: Self.binCount * MemoryLayout<GlassBinGPU>.stride
        )
        if totalEntries > 0 {
            activeSegmentIndices.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    idxBuf.contents().copyMemory(from: base, byteCount: idxByteLen)
                }
            }
        }

        let fW = Float(pxW)
        let fH = Float(pxH)
        let fitScale = min(fW / spanX, fH / max(1e-3, worldMaxY - worldMinY))
        let originX = (worldMinX + worldMaxX) * 0.5 - (fW * 0.5) / fitScale
        let originY = (worldMinY + worldMaxY) * 0.5 + (fH * 0.5) / fitScale

        var uniforms = GlassUniformsGPU(
            viewportSize: SIMD2<Float>(fW, fH),
            worldOrigin: SIMD2<Float>(originX, originY),
            waveOriginPt: SIMD2<Float>(Float(waveOriginInHeader.x), Float(waveOriginInHeader.y)),
            invScale: 1.0 / max(1e-4, fitScale),
            pxSize: 1.0 / max(1e-4, fitScale),
            invBackingScale: Float(1.0 / max(1.0, scale)),
            minX: worldMinX,
            invBinWidth: invBinW,
            binCount: UInt32(Self.binCount),
            isDark: isDarkMode ? 1 : 0,
            shimmerPhase: shimmerPhase,
            tipFadeAlpha: p <= 0.0001 ? 0.0 : 1.0,
            pad0: 0
        )

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)

        guard let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }
        if visibleCount > 0 {
            enc.setRenderPipelineState(pipe)
            enc.setFragmentBytes(&uniforms, length: MemoryLayout<GlassUniformsGPU>.stride, index: 0)
            enc.setFragmentBuffer(segBuf, offset: 0, index: 1)
            enc.setFragmentBuffer(binBuf, offset: 0, index: 2)
            enc.setFragmentBuffer(idxBuf, offset: 0, index: 3)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }

    // MARK: - CoreGraphics Fallback (When Metal Is Unavailable)

    override func draw(_ rect: CGRect) {
        guard useCoreGraphicsFallback, progress > 0.001,
              let ctx = UIGraphicsGetCurrentContext() else { return }

        let spanX = CGFloat(max(1e-3, worldMaxX - worldMinX))
        let spanY = CGFloat(max(1e-3, worldMaxY - worldMinY))
        let fitScale = min(bounds.width / spanX, bounds.height / spanY)
        let originX = CGFloat(worldMinX + worldMaxX) * 0.5 - (bounds.width * 0.5) / fitScale
        let originY = CGFloat(worldMinY + worldMaxY) * 0.5 + (bounds.height * 0.5) / fitScale

        func toView(_ pt: CGPoint) -> CGPoint {
            CGPoint(x: (pt.x - originX) * fitScale, y: (originY - pt.y) * fitScale)
        }

        let visibleTotal = Int(Float(allSegments.count) * progress)
        var built = 0
        let path = CGMutablePath()
        for poly in strokePolylines {
            guard poly.count >= 2, built < visibleTotal else { continue }
            let segsInPoly = poly.count - 1
            let drawSegs = min(segsInPoly, visibleTotal - built)
            built += segsInPoly
            guard drawSegs >= 1 else { continue }
            path.move(to: toView(poly[0].0))
            for i in 1...drawSegs {
                path.addLine(to: toView(poly[i].0))
            }
        }

        let baseW = max(2.2, 0.228 * fitScale)
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        // 1. Soft grounded neutral drop shadow (zero color tint)
        ctx.saveGState()
        ctx.translateBy(x: 0.022 * fitScale, y: 0.088 * fitScale)
        ctx.setStrokeColor((isDarkMode
            ? UIColor.black.withAlphaComponent(0.42)
            : UIColor.black.withAlphaComponent(0.11)).cgColor)
        ctx.setLineWidth(baseW * 1.14)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()

        // 2. Neutral refractive bevel outer contour (pure monochrome liquid glass)
        ctx.setStrokeColor((isDarkMode
            ? UIColor.white.withAlphaComponent(0.54)
            : UIColor.black.withAlphaComponent(0.24)).cgColor)
        ctx.setLineWidth(baseW)
        ctx.addPath(path)
        ctx.strokePath()

        // 3. Crystal-clear translucent glass body
        ctx.setStrokeColor((isDarkMode
            ? UIColor.white.withAlphaComponent(0.16)
            : UIColor.white.withAlphaComponent(0.62)).cgColor)
        ctx.setLineWidth(baseW * 0.80)
        ctx.addPath(path)
        ctx.strokePath()

        // 4. Crisp upper-left pure-white specular highlight ribbon
        ctx.saveGState()
        ctx.translateBy(x: -0.024 * fitScale, y: -0.028 * fitScale)
        ctx.setStrokeColor(UIColor.white.withAlphaComponent(isDarkMode ? 0.78 : 0.94).cgColor)
        ctx.setLineWidth(baseW * 0.24)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()

        ctx.restoreGState()
    }

    // MARK: - Handcrafted Continuous Cursive Calligraphy ("GoodNotes Advanced")

    private struct BuiltGeometry {
        let segments: [GlassSegmentGPU]
        let revealTimes: [Float]
        let polylines: [[(CGPoint, CGFloat)]]
        let minX: Float
        let maxX: Float
        let minY: Float
        let maxY: Float
    }

    private typealias CtrlPt = (Double, Double, Double)

    private static func evalCatmullRom(_ pts: [CtrlPt], samplesPerSeg: Int = 8) -> [CtrlPt] {
        guard pts.count >= 2 else { return pts }
        let p0: CtrlPt = (2 * pts[0].0 - pts[1].0, 2 * pts[0].1 - pts[1].1, pts[0].2)
        let pn: CtrlPt = (
            2 * pts[pts.count - 1].0 - pts[pts.count - 2].0,
            2 * pts[pts.count - 1].1 - pts[pts.count - 2].1,
            pts[pts.count - 1].2
        )
        var ext: [CtrlPt] = []
        ext.reserveCapacity(pts.count + 2)
        ext.append(p0)
        ext.append(contentsOf: pts)
        ext.append(pn)

        var out: [CtrlPt] = []
        out.reserveCapacity((ext.count - 3) * samplesPerSeg + 1)

        func tj(_ ti: Double, _ u: CtrlPt, _ v: CtrlPt) -> Double {
            ti + pow(max(1e-4, hypot(v.0 - u.0, v.1 - u.1)), 0.5)
        }
        func lerp3(_ p: CtrlPt, _ q: CtrlPt, _ s: Double) -> CtrlPt {
            (p.0 + (q.0 - p.0) * s, p.1 + (q.1 - p.1) * s, p.2 + (q.2 - p.2) * s)
        }

        for i in 1..<(ext.count - 2) {
            let a = ext[i - 1], b = ext[i], c = ext[i + 1], d = ext[i + 2]
            let t0 = 0.0
            let t1 = tj(t0, a, b)
            let t2 = tj(t1, b, c)
            let t3 = tj(t2, c, d)
            let steps = (i < ext.count - 3) ? samplesPerSeg : (samplesPerSeg + 1)
            for k in 0..<steps {
                let t = t1 + (t2 - t1) * (Double(k) / Double(samplesPerSeg))
                let a1 = lerp3(a, b, (t - t0) / max(1e-5, t1 - t0))
                let a2 = lerp3(b, c, (t - t1) / max(1e-5, t2 - t1))
                let a3 = lerp3(c, d, (t - t2) / max(1e-5, t3 - t2))
                let b1 = lerp3(a1, a2, (t - t0) / max(1e-5, t2 - t0))
                let b2 = lerp3(a2, a3, (t - t1) / max(1e-5, t3 - t1))
                out.append(lerp3(b1, b2, (t - t1) / max(1e-5, t2 - t1)))
            }
        }
        return out
    }

    private static func resampleUniform(_ pts: [CtrlPt], step: Double = 0.145) -> [CtrlPt] {
        guard pts.count >= 2 else { return pts }
        var arc = [Double](repeating: 0, count: pts.count)
        for i in 1..<pts.count {
            arc[i] = arc[i - 1] + hypot(pts[i].0 - pts[i - 1].0, pts[i].1 - pts[i - 1].1)
        }
        let total = arc[pts.count - 1]
        guard total > 1e-4 else { return pts }
        let count = max(2, Int((total / step).rounded()))
        var out: [CtrlPt] = []
        out.reserveCapacity(count + 1)
        var j = 0
        for k in 0...count {
            let target = total * Double(k) / Double(count)
            while j < pts.count - 2 && arc[j + 1] < target { j += 1 }
            let span = max(1e-6, arc[j + 1] - arc[j])
            let u = (target - arc[j]) / span
            let a = pts[j], b = pts[j + 1]
            out.append((a.0 + (b.0 - a.0) * u, a.1 + (b.1 - a.1) * u, a.2 + (b.2 - a.2) * u))
        }
        return out
    }

    /// V190 (#2): Gentle endpoint-anchored Laplacian smoothing that turns slightly tight
    /// script transitions into effortlessly fluid, evenly rounded "Hello" arcs.
    private static func smoothHelloPolyline(_ pts: [CtrlPt], passes: Int) -> [CtrlPt] {
        guard pts.count >= 4, passes > 0 else { return pts }
        var cur = pts
        var next = pts
        for _ in 0..<passes {
            next[0] = cur[0]
            next[cur.count - 1] = cur[cur.count - 1]
            for i in 1..<(cur.count - 1) {
                let a = cur[i - 1], b = cur[i], c = cur[i + 1]
                // Weight 0.24 / 0.52 / 0.24 keeps letter proportions crisp while rounding turns.
                next[i] = (
                    a.0 * 0.24 + b.0 * 0.52 + c.0 * 0.24,
                    a.1 * 0.24 + b.1 * 0.52 + c.1 * 0.24,
                    b.2
                )
            }
            cur = next
        }
        return cur
    }

    /// V188 (#2): Apple iPhone first-setup "Hello" script style — completely uniform
    /// rounded monoline stroke thickness everywhere (no thick-thin calligraphy modulation
    /// and no pointed tapering at stroke caps; every endpoint terminates as a clean dome).
    private static func applyMonolineHelloWeight(_ dense: [CtrlPt],
                                                 radius: Double = 0.118) -> [CtrlPt] {
        dense.map { ($0.0, $0.1, radius) }
    }

    private static func letterO(_ ox: Double, leadIn: Bool = true, highExit: Bool = true) -> [CtrlPt] {
        var pts: [CtrlPt] = []
        if leadIn {
            pts.append(contentsOf: [(ox + 0.06, 0.44, 0.80), (ox + 0.42, 0.94, 0.88)])
        }
        pts.append(contentsOf: [
            (ox + 0.78, 0.96, 0.88),
            (ox + 0.52, 1.01, 0.94),
            (ox + 0.16, 0.76, 1.02),
            (ox + 0.11, 0.30, 1.04),
            (ox + 0.44, 0.02, 0.98),
            (ox + 0.86, 0.22, 0.94),
            (ox + 0.93, 0.68, 0.90),
            (ox + 0.77, 0.93, 0.82),
        ])
        if highExit {
            pts.append(contentsOf: [(ox + 0.97, 0.76, 0.76), (ox + 1.24, 0.81, 0.76)])
        }
        return pts
    }

    private static func letterD(_ ox: Double, fromHigh: Bool = false, tailFlourish: Bool = false) -> [CtrlPt] {
        var pts: [CtrlPt] = fromHigh ? [] : [(ox + 0.12, 0.56, 0.80)]
        pts.append(contentsOf: [
            (ox + 0.64, 0.99, 0.90),
            (ox + 0.85, 0.87, 0.82),
            (ox + 0.52, 0.99, 0.94),
            (ox + 0.15, 0.72, 1.04),
            (ox + 0.11, 0.26, 1.04),
            (ox + 0.44, 0.02, 0.98),
            (ox + 0.82, 0.36, 0.90),
            (ox + 0.96, 1.20, 0.86),
            (ox + 1.06, 1.98, 0.86),
            (ox + 0.94, 2.04, 0.80),
            (ox + 0.86, 1.38, 1.00),
            (ox + 0.88, 0.40, 1.02),
            (ox + 0.98, 0.04, 0.92),
        ])
        if tailFlourish {
            pts.append(contentsOf: [(ox + 1.26, 0.12, 0.82), (ox + 1.66, 0.42, 0.62)])
        } else {
            pts.append((ox + 1.22, 0.18, 0.78))
        }
        return pts
    }

    private static func letterA(_ ox: Double, fromHigh: Bool = false) -> [CtrlPt] {
        var pts: [CtrlPt] = fromHigh ? [] : [(ox + 0.12, 0.56, 0.80)]
        pts.append(contentsOf: [
            (ox + 0.62, 0.99, 0.90),
            (ox + 0.84, 0.87, 0.82),
            (ox + 0.50, 0.99, 0.94),
            (ox + 0.13, 0.72, 1.04),
            (ox + 0.10, 0.26, 1.04),
            (ox + 0.42, 0.02, 0.98),
            (ox + 0.80, 0.36, 0.90),
            (ox + 0.90, 0.95, 0.84),
            (ox + 0.86, 0.42, 1.02),
            (ox + 0.96, 0.04, 0.92),
            (ox + 1.20, 0.24, 0.78),
        ])
        return pts
    }

    private static func letterT(_ ox: Double, fromHigh: Bool = false) -> [CtrlPt] {
        var pts: [CtrlPt] = [fromHigh ? (ox + 0.20, 1.18, 0.80) : (ox + 0.14, 0.62, 0.80)]
        pts.append(contentsOf: [
            (ox + 0.36, 1.90, 0.84),
            (ox + 0.31, 1.28, 1.00),
            (ox + 0.30, 0.42, 1.02),
            (ox + 0.42, 0.04, 0.92),
            (ox + 0.72, 0.20, 0.78),
        ])
        return pts
    }

    private static func letterE(_ ox: Double) -> [CtrlPt] {
        [
            (ox + 0.24, 0.44, 0.82),
            (ox + 0.70, 0.74, 0.86),
            (ox + 0.64, 1.01, 0.88),
            (ox + 0.32, 0.99, 0.94),
            (ox + 0.13, 0.60, 1.02),
            (ox + 0.16, 0.20, 1.02),
            (ox + 0.48, 0.02, 0.96),
            (ox + 0.86, 0.22, 0.80),
        ]
    }

    private static func letterS(_ ox: Double) -> [CtrlPt] {
        [
            (ox + 0.22, 0.64, 0.80),
            (ox + 0.42, 1.04, 0.86),
            (ox + 0.66, 0.74, 0.96),
            (ox + 0.80, 0.36, 1.02),
            (ox + 0.64, 0.05, 0.96),
            (ox + 0.26, 0.03, 0.92),
            (ox + 0.12, 0.22, 0.84),
            (ox + 0.38, 0.05, 0.82),
            (ox + 0.84, 0.16, 0.76),
            (ox + 1.10, 0.34, 0.62),
        ]
    }

    private static func letterV(_ ox: Double) -> [CtrlPt] {
        [
            (ox + 0.14, 0.80, 0.84),
            (ox + 0.24, 0.97, 0.88),
            (ox + 0.34, 0.46, 1.04),
            (ox + 0.48, 0.03, 0.98),
            (ox + 0.75, 0.26, 0.90),
            (ox + 0.93, 0.89, 0.84),
            (ox + 0.85, 0.89, 0.78),
            (ox + 1.06, 0.79, 0.76),
            (ox + 1.28, 0.81, 0.76),
        ]
    }

    private static func letterN(_ ox: Double) -> [CtrlPt] {
        [
            (ox + 0.12, 0.74, 0.84),
            (ox + 0.20, 0.97, 0.88),
            (ox + 0.18, 0.42, 1.02),
            (ox + 0.16, 0.05, 0.96),
            (ox + 0.28, 0.58, 0.82),
            (ox + 0.55, 0.99, 0.90),
            (ox + 0.79, 0.89, 0.94),
            (ox + 0.85, 0.44, 1.02),
            (ox + 0.91, 0.04, 0.94),
            (ox + 1.18, 0.22, 0.78),
        ]
    }

    private static func letterC(_ ox: Double) -> [CtrlPt] {
        [
            (ox + 0.22, 0.60, 0.82),
            (ox + 0.62, 1.00, 0.90),
            (ox + 0.84, 0.87, 0.84),
            (ox + 0.52, 0.99, 0.94),
            (ox + 0.15, 0.70, 1.04),
            (ox + 0.13, 0.24, 1.04),
            (ox + 0.48, 0.02, 0.98),
            (ox + 0.88, 0.22, 0.80),
        ]
    }

    private func rebuildGeometryForLineMode() {
        let built = Self.buildCursiveGeometry(twoLines: prefersTwoLines)
        allSegments = built.segments
        cumulativeTime = built.revealTimes
        strokePolylines = built.polylines
        worldMinX = built.minX
        worldMaxX = built.maxX
        worldMinY = built.minY
        worldMaxY = built.maxY
        if let dev = device, !allSegments.isEmpty {
            segmentBuffer = dev.makeBuffer(
                bytes: allSegments,
                length: allSegments.count * MemoryLayout<GlassSegmentGPU>.stride,
                options: .storageModeShared
            )
            indexBuffer = nil
        }
        renderNow()
        if useCoreGraphicsFallback {
            setNeedsDisplay()
        }
    }

    private static func buildCursiveGeometry(twoLines: Bool = false) -> BuiltGeometry {
        let strokeG: [CtrlPt] = [
            (1.48, 1.66, 0.86),
            (1.24, 2.02, 0.96),
            (0.76, 2.08, 1.04),
            (0.24, 1.72, 1.10),
            (0.02, 1.04, 1.15),
            (0.10, 0.36, 1.12),
            (0.56, 0.02, 1.04),
            (1.14, 0.08, 0.98),
            (1.48, 0.44, 0.96),
            (1.50, 0.86, 0.92),
            (1.00, 0.88, 0.84),
        ]
        let strokeGTail: [CtrlPt] = [
            (1.00, 0.88, 0.84),
            (1.52, 0.86, 0.90),
            (1.48, 0.32, 0.98),
            (1.66, 0.06, 0.86),
            (1.94, 0.24, 0.78),
        ]
        let nd = 0.20
        let strokeCapN: [CtrlPt] = [
            (5.58 + nd, 0.26, 0.80),
            (5.74 + nd, 0.06, 0.92),
            (5.96 + nd, 0.76, 0.88),
            (6.18 + nd, 1.70, 0.92),
            (6.28 + nd, 2.04, 0.96),
            (6.48 + nd, 1.38, 1.08),
            (6.78 + nd, 0.50, 1.12),
            (6.98 + nd, 0.04, 1.00),
            (7.20 + nd, 0.74, 0.88),
            (7.40 + nd, 1.68, 0.86),
            (7.54 + nd, 2.06, 0.86),
            (7.76 + nd, 1.96, 0.72),
        ]
        let strokeTBar: [CtrlPt] = [
            (8.56 + nd, 1.40, 0.74),
            (8.94 + nd, 1.45, 0.80),
            (9.34 + nd, 1.49, 0.70),
        ]
        let ad = -0.05
        let strokeCapA: [CtrlPt] = [
            (12.06 + ad, 0.16, 0.80),
            (12.28 + ad, 0.04, 0.92),
            (12.66 + ad, 0.82, 0.88),
            (13.02 + ad, 1.72, 0.94),
            (13.20 + ad, 2.06, 0.96),
            (13.30 + ad, 1.38, 1.08),
            (13.40 + ad, 0.52, 1.12),
            (13.54 + ad, 0.04, 0.98),
            (13.80 + ad, 0.24, 0.78),
        ]
        let strokeABar: [CtrlPt] = [
            (12.48 + ad, 0.72, 0.72),
            (13.12 + ad, 0.78, 0.80),
            (13.70 + ad, 0.82, 0.70),
        ]

        // Natural continuous handwriting strokes + brief pause weight before each stroke
        let strokesWithPause: [([CtrlPt], Double)] = [
            (strokeG, 0.0),
            (strokeGTail + letterO(1.94, leadIn: true, highExit: true)
                + letterO(3.08, leadIn: false, highExit: true)
                + letterD(4.22, fromHigh: true, tailFlourish: false), 0.10),
            (strokeCapN, 0.55),
            (letterO(7.50 + nd, leadIn: true, highExit: true)
                + letterT(8.62 + nd, fromHigh: true)
                + letterE(9.26 + nd)
                + letterS(10.06 + nd), 0.35),
            (strokeTBar, 0.45),
            (strokeCapA, 1.15),
            (strokeABar, 0.35),
            (letterD(13.80 + ad, fromHigh: false)
                + letterV(14.96 + ad)
                + letterA(16.12 + ad, fromHigh: true)
                + letterN(17.28 + ad)
                + letterC(18.38 + ad)
                + letterE(19.20 + ad)
                + letterD(20.00 + ad, fromHigh: false, tailFlourish: true), 0.28),
        ]

        let shear = 0.16
        // V191 (#12): Split last 3 strokes ("Advanced": strokeCapA, strokeABar, dvanced) onto line 2 when narrow.
        let secondLineStartIndex = max(0, strokesWithPause.count - 3)
        var line1MinX = Double.greatestFiniteMagnitude, line1MaxX = -Double.greatestFiniteMagnitude
        var line2MinX = Double.greatestFiniteMagnitude, line2MaxX = -Double.greatestFiniteMagnitude
        if twoLines {
            for (sid, entry) in strokesWithPause.enumerated() {
                for pt in entry.0 {
                    let sx = pt.0 + pt.1 * shear
                    if sid < secondLineStartIndex {
                        line1MinX = min(line1MinX, sx); line1MaxX = max(line1MaxX, sx)
                    } else {
                        line2MinX = min(line2MinX, sx); line2MaxX = max(line2MaxX, sx)
                    }
                }
            }
        }
        let line1MidX = (line1MinX + line1MaxX) * 0.5
        let line2MidX = (line2MinX + line2MaxX) * 0.5
        let line2DX = twoLines ? (line1MidX - line2MidX) : 0.0
        let line2DY = twoLines ? -2.72 : 0.0

        var segments: [GlassSegmentGPU] = []
        var rawTimes: [Double] = []
        var polylines: [[(CGPoint, CGFloat)]] = []
        var clock = 0.0
        var minX = Float.greatestFiniteMagnitude
        var maxX = -Float.greatestFiniteMagnitude
        var minY = Float.greatestFiniteMagnitude
        var maxY = -Float.greatestFiniteMagnitude

        for (sid, entry) in strokesWithPause.enumerated() {
            clock += entry.1
            let isSecondLine = twoLines && sid >= secondLineStartIndex
            let slanted = entry.0.map {
                ($0.0 + $0.1 * shear + (isSecondLine ? line2DX : 0.0),
                 $0.1 + (isSecondLine ? line2DY : 0.0),
                 $0.2)
            }
            // V190 (#2): Extra-smooth, softly rounded Apple "Hello" curves — dense Catmull-Rom
            // followed by endpoint-anchored corner smoothing passes to remove any tight kinks.
            let catmull = resampleUniform(evalCatmullRom(slanted, samplesPerSeg: 10), step: 0.105)
            let smoothed = smoothHelloPolyline(catmull, passes: 3)
            let dense = applyMonolineHelloWeight(
                resampleUniform(smoothed, step: 0.108),
                radius: 0.123
            )
            var poly: [(CGPoint, CGFloat)] = []
            poly.reserveCapacity(dense.count)
            for p in dense {
                poly.append((CGPoint(x: p.0, y: p.1), CGFloat(p.2)))
                minX = min(minX, Float(p.0))
                maxX = max(maxX, Float(p.0))
                minY = min(minY, Float(p.1))
                maxY = max(maxY, Float(p.1))
            }
            polylines.append(poly)

            for i in 0..<(dense.count - 1) {
                let a = dense[i], b = dense[i + 1]
                let len = hypot(b.0 - a.0, b.1 - a.1)
                guard len > 1e-4 else { continue }
                clock += len
                segments.append(GlassSegmentGPU(
                    ax: Float(a.0), ay: Float(a.1), ar: Float(a.2),
                    bx: Float(b.0), by: Float(b.1), br: Float(b.2),
                    strokeID: Int32(sid), segIndex: Int32(i)
                ))
                rawTimes.append(clock)
            }
        }

        let totalClock = max(1e-4, clock)
        let revealTimes = rawTimes.map { Float($0 / totalClock) }

        return BuiltGeometry(
            segments: segments,
            revealTimes: revealTimes,
            polylines: polylines,
            minX: minX - 0.52,
            maxX: maxX + 0.52,
            minY: minY - 0.42,
            maxY: maxY + 0.40
        )
    }

    // MARK: - Embedded Metal Shading Language (V189 #2: True Optical Monochrome Liquid Glass)
    // Physically-inspired iOS 26 Liquid Glass over exact aerial monochrome ocean waves:
    // convex squircle bevel (no medial-axis spine seam), Snell's law refraction (IOR = 1.52)
    // with inward convex-lens displacement, subtle 5-tap optical frost, TIR luminous focal bead,
    // Schlick Fresnel outline, dual radial studio specular arcs, and focused shadow caustic.
    // Strictly monochrome R == G == B (zero rainbow glow, zero blue/green tint).

    fileprivate static let sharedOceanWaveMSL = """
    static inline float oceanHash21(float2 p) {
        float h = sin(dot(p, float2(127.1, 311.7))) * 43758.5453123;
        return h - floor(h);
    }

    static inline float oceanVNoise(float2 p) {
        float2 i = floor(p);
        float2 f = p - i;
        float2 u = f * f * (3.0 - 2.0 * f);
        return mix(
            mix(oceanHash21(i), oceanHash21(i + float2(1.0, 0.0)), u.x),
            mix(oceanHash21(i + float2(0.0, 1.0)), oceanHash21(i + float2(1.0, 1.0)), u.x),
            u.y
        );
    }

    static inline float oceanFBM(float2 p, int oct) {
        float v = 0.0;
        float amp = 0.5;
        for (int i = 0; i < oct; i++) {
            v += amp * oceanVNoise(p);
            p = float2(0.80 * p.x - 0.60 * p.y + 17.3,
                       0.60 * p.x + 0.80 * p.y + 9.1) * 2.04;
            amp *= 0.5;
        }
        return v;
    }

    // V190 (#2): Heavily blurred, non-realistic subtle gray-and-white rolling wave tones.
    // Smooth low-frequency undulations only (no sharp crests, wind ripples, or sea-foam noise),
    // keeping just enough gentle luminance contrast for real Liquid Glass Snell refraction.
    static inline float evalOceanWavePt(float2 pt, bool dark) {
        const float ca = 0.9855848; // cos(-0.17)
        const float sa = -0.1691823; // sin(-0.17)
        float u = (pt.x * ca - pt.y * sa) * 0.0046;
        float v = (pt.x * sa + pt.y * ca) * 0.0046;

        float warp = sin(u * 0.85 + 0.4) * 0.42
                   + sin(u * 1.62 - 1.1) * 0.16
                   + (oceanFBM(float2(u * 0.65 + 1.4, v * 0.65 + 3.2), 2) - 0.5) * 0.72;
        float vw = v + warp;

        float w1 = 0.5 + 0.5 * sin(vw * 4.4);
        float s1 = smoothstep(0.10, 0.92, w1);
        float w2 = 0.5 + 0.5 * sin((vw * 0.78 + u * 0.24) * 6.4 + 1.3);
        float s2 = smoothstep(0.14, 0.88, w2);
        float cloud = oceanFBM(float2(u * 0.95 + 5.1, vw * 1.10 - 2.3), 2);
        float val = clamp(0.50 * s1 + 0.30 * s2 + 0.20 * smoothstep(0.20, 0.80, cloud), 0.0, 1.0);

        if (dark) {
            return mix(0.115, 0.245, val);
        } else {
            return mix(0.790, 0.968, val);
        }
    }
    """

    private static let metalShaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct GlassSegment {
        float ax, ay, ar;
        float bx, by, br;
        int strokeID;
        int segIndex;
    };

    struct GlassBin {
        uint start;
        uint count;
    };

    struct GlassUniforms {
        float2 viewportSize;
        float2 worldOrigin;
        float2 waveOriginPt;
        float invScale;
        float pxSize;
        float invBackingScale;
        float minX;
        float invBinWidth;
        uint binCount;
        uint isDark;
        float shimmerPhase;
        float tipFadeAlpha;
        float pad0;
    };

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex VertexOut glassTitleVertex(uint vid [[vertex_id]]) {
        float2 pos[3] = {
            float2(-1.0, -1.0),
            float2( 3.0, -1.0),
            float2(-1.0,  3.0)
        };
        VertexOut out;
        out.position = float4(pos[vid], 0.0, 1.0);
        out.uv = float2((pos[vid].x + 1.0) * 0.5, (1.0 - pos[vid].y) * 0.5);
        return out;
    }

    static inline float sminPoly(float a, float b, float k) {
        float h = max(k - abs(a - b), 0.0) / k;
        return min(a, b) - h * h * k * 0.25;
    }

    \(sharedOceanWaveMSL)

    static inline float evalSDF(float2 p,
                                constant GlassUniforms &u,
                                constant GlassSegment *segs,
                                constant GlassBin *bins,
                                constant uint *indices) {
        int b = int(floor((p.x - u.minX) * u.invBinWidth));
        if (b < 0 || b >= int(u.binCount)) return 10.0;
        GlassBin bin = bins[b];
        if (bin.count == 0) return 10.0;

        float dBest = 10.0;
        int bestSid = -1;
        int bestIdx = -999;
        const float kBlend = 0.052;

        for (uint i = 0; i < bin.count; i++) {
            GlassSegment g = segs[indices[bin.start + i]];
            float2 pa = p - float2(g.ax, g.ay);
            float2 ba = float2(g.bx - g.ax, g.by - g.ay);
            float inv = 1.0 / max(1e-6, dot(ba, ba));
            float h = clamp(dot(pa, ba) * inv, 0.0, 1.0);
            float d = length(pa - ba * h) - mix(g.ar, g.br, h);

            bool sameLocal = (bestSid == g.strokeID) && (abs(bestIdx - g.segIndex) <= 4);
            if (sameLocal) {
                if (d < dBest) {
                    dBest = d;
                    bestSid = g.strokeID;
                    bestIdx = g.segIndex;
                }
            } else {
                float m = sminPoly(dBest, d, kBlend);
                if (d < dBest) {
                    bestSid = g.strokeID;
                    bestIdx = g.segIndex;
                }
                dBest = m;
            }
        }
        return dBest;
    }

    fragment float4 glassTitleFragment(VertexOut in [[stage_in]],
                                       constant GlassUniforms &u [[buffer(0)]],
                                       constant GlassSegment *segs [[buffer(1)]],
                                       constant GlassBin *bins [[buffer(2)]],
                                       constant uint *indices [[buffer(3)]]) {
        float2 px = in.position.xy;
        float2 wPos = float2(u.worldOrigin.x + px.x * u.invScale,
                             u.worldOrigin.y - px.y * u.invScale);
        bool dark = (u.isDark != 0);

        float d = evalSDF(wPos, u, segs, bins, indices);
        if (d > 0.42) {
            return float4(0.0);
        }

        // Grounded soft neutral drop shadow + bright focused transmitted caustic underneath the glass tube.
        float2 shadowPos = float2(wPos.x - 0.022, wPos.y + 0.088);
        float ds = evalSDF(shadowPos, u, segs, bins, indices);
        float shDist = max(0.0, ds + 0.022);
        float shAlpha = exp(-(shDist * shDist) / (0.115 * 0.115)) * (dark ? 0.56 : 0.26);
        float shCaustic = exp(-((ds + 0.046) * (ds + 0.046)) / (0.036 * 0.036))
                        * (1.0 - smoothstep(0.0, 0.08, ds))
                        * (dark ? 0.14 : 0.22);

        float shLuma = dark ? 0.0 : 0.04;
        float outAlpha = clamp(shAlpha + shCaustic * 0.35, 0.0, 1.0);
        float3 outPremul = float3(shLuma * shAlpha + (dark ? 0.88 : 1.0) * shCaustic * 0.35);

        float aa = clamp(0.5 - d / (u.pxSize * 1.15), 0.0, 1.0);
        if (aa > 0.001) {
            float eps = max(0.0022, u.pxSize * 0.85);
            float gx = (evalSDF(wPos + float2(eps, 0.0), u, segs, bins, indices)
                      - evalSDF(wPos - float2(eps, 0.0), u, segs, bins, indices));
            float gy = (evalSDF(wPos + float2(0.0, eps), u, segs, bins, indices)
                      - evalSDF(wPos - float2(0.0, eps), u, segs, bins, indices));
            float2 n2 = float2(gx, gy) / max(1e-5, length(float2(gx, gy)));

            // Convex squircle / meniscus bevel restricted to the rim band (no medial-axis spine seam!).
            const float bevelW = 0.098;
            float s = clamp(-d / bevelW, 0.0, 1.0);
            float oneMinusS = 1.0 - s;
            float hVal = pow(max(1e-5, 1.0 - pow(oneMinusS, 3.6)), 1.0 / 3.6);
            float dhds = pow(oneMinusS, 2.6) / max(0.08, pow(hVal, 2.6));
            float slope = clamp(dhds * 1.25, 0.0, 4.2);
            float invLen = rsqrt(slope * slope + 1.0);
            float3 N = float3(n2.x * slope * invLen, n2.y * slope * invLen, invLen);

            // Real Snell's law refraction (crown glass IOR = 1.52) with negative inward lens deflection.
            const float eta = 1.0 / 1.52;
            float cosI = clamp(N.z, 0.0, 1.0);
            float cosT = sqrt(max(0.0, 1.0 - eta * eta * (1.0 - cosI * cosI)));
            float defl = eta * cosI - cosT; // negative -> bends outer ocean waves inward!
            float2 pt = u.waveOriginPt + px * u.invBackingScale;
            float tubeRadiusPt = (0.118 / max(1e-4, u.invScale)) * u.invBackingScale;
            float thicknessPt = clamp(tubeRadiusPt * 1.95, 8.0, 34.0) * (0.45 + 0.55 * hVal);
            float2 rPt = pt + float2(defl * N.x, -defl * N.y) * (thicknessPt * 2.25);

            // 5-tap micro-frosted optical sampling (sharp rim compression, subtly cushioned clear crown).
            float blurR = mix(0.65, 2.15, s);
            float refr = evalOceanWavePt(rPt, dark) * 0.40
                       + evalOceanWavePt(rPt + float2( blurR, 0.0), dark) * 0.15
                       + evalOceanWavePt(rPt + float2(-blurR, 0.0), dark) * 0.15
                       + evalOceanWavePt(rPt + float2(0.0,  blurR), dark) * 0.15
                       + evalOceanWavePt(rPt + float2(0.0, -blurR), dark) * 0.15;
            refr = clamp(dark ? mix(refr, refr * 1.24 + 0.04, 0.65)
                              : mix(refr, (refr - 0.55) * 1.20 + 0.61, 0.55), 0.0, 1.0);

            // Schlick Fresnel (R0 = 0.04) + TIR luminous focal bead along the bevel shoulder.
            float rimFactor = 1.0 - N.z;
            float fres = 0.04 + 0.96 * pow(clamp(rimFactor, 0.0, 1.0), 3.0);
            float tirBand = exp(-pow((s - 0.16) / 0.12, 2.0)) * pow(rimFactor, 0.85);

            // Dual radial studio specular arcs + traveling pure-white write-on sheen.
            float3 l1 = normalize(float3(-0.34, 0.84, 0.42));
            float3 h1 = normalize(l1 + float3(0.0, 0.0, 1.0));
            float spec1 = pow(max(0.0, dot(N, h1)), 96.0);
            float spec1Soft = pow(max(0.0, dot(N, h1)), 14.0);

            float3 l2 = normalize(float3(0.36, -0.78, 0.51));
            float3 h2 = normalize(l2 + float3(0.0, 0.0, 1.0));
            float spec2 = pow(max(0.0, dot(N, h2)), 26.0);

            float2 uv = px / max(float2(1.0), u.viewportSize);
            float sweepX = mix(-0.18, 1.22, u.shimmerPhase);
            float sweepEnv = (u.shimmerPhase > 0.001 && u.shimmerPhase < 0.999)
                ? exp(-((uv.x - sweepX) * (uv.x - sweepX)) / 0.014) * sin(u.shimmerPhase * 3.14159265) * 0.30
                : 0.0;

            // Crisp hairline refractive perimeter contour.
            float erDist = (d + u.pxSize * 0.95) / (u.pxSize * 1.45);
            float er = exp(-(erDist * erDist));
            float topLit = smoothstep(-0.35, 0.72, N.y * 0.88 - N.x * 0.32);
            float botDark = smoothstep(0.15, -0.82, N.y);

            float glass;
            if (dark) {
                glass = refr * (0.84 + 0.30 * s) + 0.08 * s
                      + fres * mix(0.28, 0.92, topLit)
                      + tirBand * mix(0.18, 0.42, 1.0 - topLit)
                      + spec1 * 1.25 + spec1Soft * 0.24 + spec2 * 0.38
                      + sweepEnv * (0.55 + fres * 0.55)
                      + er * mix(0.20, 0.92, topLit);
            } else {
                float rimDark = botDark * pow(rimFactor, 0.80) * 0.56
                              + (1.0 - topLit) * pow(rimFactor, 1.15) * 0.22;
                glass = refr * (1.0 - rimDark) + 0.055 * (1.0 - rimFactor)
                      + tirBand * mix(0.22, 0.44, 1.0 - topLit)
                      + fres * mix(-0.18, 0.48, topLit)
                      + spec1 * 0.98 + spec1Soft * 0.16 + spec2 * 0.28
                      + sweepEnv * (0.42 + spec1Soft);
                glass = mix(glass, mix(0.18, 1.0, topLit), er * 0.68);
            }
            glass = clamp(glass, 0.0, 1.0);
            // Glass interior already contains the exact refracted ocean waves, so composite cleanly with `aa`.
            outPremul = float3(glass) * aa + outPremul * (1.0 - aa);
            outAlpha = aa + outAlpha * (1.0 - aa);
        }

        outPremul *= u.tipFadeAlpha;
        outAlpha *= u.tipFadeAlpha;
        return float4(outPremul, outAlpha);
    }
    """
}

// MARK: - V189 (#2): Aerial Monochrome Ocean Waves Header Backdrop (GPU Metal + CPU Fallback)

final class HomeOceanWavesBackdropView: UIView {
    private struct WaveUniformsGPU {
        var originPt: SIMD2<Float>
        var invBackingScale: Float
        var isDark: UInt32
    }

    private let metalLayer = CAMetalLayer()
    private var commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?
    private var useCPUFallback = false
    private var isDarkMode = false
    private var lastDrawableSize: CGSize = .zero

    /// Point-space offset matching `HomeLiquidGlassTitleView.waveOriginInHeader` so
    /// pull-down overscroll extensions continue the exact same waves seamlessly.
    var waveOriginPt: CGPoint = .zero {
        didSet {
            if abs(oldValue.x - waveOriginPt.x) > 0.25 ||
               abs(oldValue.y - waveOriginPt.y) > 0.25 {
                renderNow()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        isUserInteractionEnabled = false
        setupMetal()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func updateTheme(isDark: Bool) {
        guard isDarkMode != isDark else { return }
        isDarkMode = isDark
        renderNow()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { renderNow() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = min(2.0, max(1.0, window?.screen.scale ?? UIScreen.main.scale))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = bounds
        metalLayer.contentsScale = scale
        CATransaction.commit()
        let px = CGSize(width: max(1, floor(bounds.width * scale)),
                        height: max(1, floor(bounds.height * scale)))
        if px != lastDrawableSize {
            lastDrawableSize = px
            if !useCPUFallback { metalLayer.drawableSize = px }
            renderNow()
        }
    }

    private func setupMetal() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue() else {
            useCPUFallback = true
            return
        }
        let source = """
        #include <metal_stdlib>
        using namespace metal;
        struct WaveUniforms {
            float2 originPt;
            float invBackingScale;
            uint isDark;
        };
        struct VOut { float4 pos [[position]]; };
        vertex VOut waveVert(uint vid [[vertex_id]]) {
            float2 p[3] = { float2(-1,-1), float2(3,-1), float2(-1,3) };
            VOut o; o.pos = float4(p[vid], 0, 1); return o;
        }
        \(HomeLiquidGlassTitleView.sharedOceanWaveMSL)
        fragment float4 waveFrag(VOut in [[stage_in]], constant WaveUniforms &u [[buffer(0)]]) {
            float2 pt = u.originPt + in.pos.xy * u.invBackingScale;
            float l = evalOceanWavePt(pt, u.isDark != 0);
            // V191 (#7): Soft, fresh light-green wave/fog tint so the Home backdrop feels bright & colorful.
            if (u.isDark != 0) {
                return float4(l * 0.78, min(1.0, l * 1.12 + 0.018), l * 0.84, 1.0);
            } else {
                return float4(l * 0.875, min(1.0, l * 0.992 + 0.022), l * 0.892, 1.0);
            }
        }
        """
        do {
            let lib = try dev.makeLibrary(source: source, options: nil)
            guard let vf = lib.makeFunction(name: "waveVert"),
                  let ff = lib.makeFunction(name: "waveFrag") else {
                useCPUFallback = true
                return
            }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vf
            desc.fragmentFunction = ff
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipelineState = try dev.makeRenderPipelineState(descriptor: desc)
            commandQueue = queue
            metalLayer.device = dev
            metalLayer.pixelFormat = .bgra8Unorm
            metalLayer.framebufferOnly = true
            metalLayer.isOpaque = true
            metalLayer.presentsWithTransaction = false
            layer.addSublayer(metalLayer)
        } catch {
            useCPUFallback = true
        }
    }

    func renderNow() {
        guard bounds.width > 2, bounds.height > 2 else { return }
        if useCPUFallback {
            backgroundColor = isDarkMode
                ? UIColor(red: 0.11, green: 0.17, blue: 0.125, alpha: 1)
                : UIColor(red: 0.78, green: 0.89, blue: 0.80, alpha: 1)
            setNeedsDisplay()
            return
        }
        guard let queue = commandQueue, let pipe = pipelineState else { return }
        let scale = min(2.0, max(1.0, window?.screen.scale ?? UIScreen.main.scale))
        let pxW = max(1, floor(bounds.width * scale))
        let pxH = max(1, floor(bounds.height * scale))
        if metalLayer.drawableSize.width != pxW || metalLayer.drawableSize.height != pxH {
            metalLayer.drawableSize = CGSize(width: pxW, height: pxH)
        }
        guard let drawable = metalLayer.nextDrawable(),
              let cmd = queue.makeCommandBuffer() else { return }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = drawable.texture
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        var u = WaveUniformsGPU(
            originPt: SIMD2<Float>(Float(waveOriginPt.x), Float(waveOriginPt.y)),
            invBackingScale: Float(1.0 / max(1.0, scale)),
            isDark: isDarkMode ? 1 : 0
        )
        enc.setRenderPipelineState(pipe)
        enc.setFragmentBytes(&u, length: MemoryLayout<WaveUniformsGPU>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

// MARK: - V189 (#2): Murky Sage-Green to Gray Organic Slime-Drip Lower Backdrop

final class HomeSlimeBackdropView: UIView {
    private let imageView = UIImageView()
    private let wavePhaseA: Float
    private let wavePhaseB: Float
    private var isDarkMode = false
    private var cachedKey: String = ""

    /// Height (pt) of the top region where the extremely blurred murky green wave fades into gray.
    static let transitionHeightPt: CGFloat = 390

    override init(frame: CGRect) {
        var rng = SystemRandomNumberGenerator()
        self.wavePhaseA = Float.random(in: 0...(2 * .pi), using: &rng)
        self.wavePhaseB = Float.random(in: 0...(2 * .pi), using: &rng)

        super.init(frame: frame)
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
        imageView.contentMode = .scaleToFill
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func updateTheme(isDark: Bool) {
        guard isDarkMode != isDark else { return }
        isDarkMode = isDark
        rebuildBitmapIfNeeded()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = min(bounds.height, Self.transitionHeightPt)
        imageView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: h)
        rebuildBitmapIfNeeded()
    }

    private func rebuildBitmapIfNeeded() {
        let wPt = bounds.width
        let hPt = min(bounds.height, Self.transitionHeightPt)
        guard wPt > 8, hPt > 8 else { return }
        // V190 (#2): Non-realistic, extremely blurred murky sage-green band with softly
        // varying depth across X (replaces bulbous drips / detached drops).
        let bmpW = max(96, min(320, Int(round(wPt * 0.28))))
        let bmpH = max(72, min(160, Int(round(hPt * 0.34))))
        let key = "\(bmpW)x\(bmpH)_\(isDarkMode ? 1 : 0)"
        guard key != cachedKey else { return }
        cachedKey = key

        var alphaField = [Float](repeating: 0, count: bmpW * bmpH)
        let fH = Float(hPt)
        let invBmpW = 1.0 / Float(max(1, bmpW - 1))
        let invBmpH = 1.0 / Float(max(1, bmpH - 1))
        let dark = isDarkMode
        let pA = wavePhaseA
        let pB = wavePhaseB
        let pC = wavePhaseA * 1.73 + wavePhaseB * 0.61
        let pD = wavePhaseB * 1.41 - wavePhaseA * 0.83

        @inline(__always) func clampF(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
            x < lo ? lo : (x > hi ? hi : x)
        }
        @inline(__always) func smoothF(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
            let t = clampF((x - e0) / (e1 - e0), 0, 1)
            return t * t * (3 - 2 * t)
        }

        // Smoothly uneven height profile along X (no realistic drip bulbs or detached drops)
        var depths = [Float](repeating: 112.0, count: bmpW)
        for x in 0..<bmpW {
            let u = Float(x) * invBmpW
            let h = 110.0
                + 44.0 * sin(u * 6.28318 * 1.05 + pA)
                + 38.0 * sin(u * 6.28318 * 2.15 + pB)
                + 26.0 * sin(u * 6.28318 * 3.35 + pC)
                + 14.0 * cos(u * 6.28318 * 4.70 + pD)
            depths[x] = clampF(h, 42.0, fH * 0.64)
        }

        for y in 0..<bmpH {
            let dy = Float(y) * invBmpH * fH
            let edgeOut = 1.0 - smoothF(fH * 0.68, fH, dy)
            let row = y * bmpW
            for x in 0..<bmpW {
                let d = dy - depths[x]
                let m1 = 1.0 - smoothF(-92.0, 132.0, d)
                let m2 = 1.0 - smoothF(-56.0, 190.0, d + depths[x] * 0.14)
                alphaField[row + x] = clampF((m1 * 0.68 + m2 * 0.32) * edgeOut, 0, 0.86)
            }
        }

        // Two separable box-blur passes approximate a very wide soft Gaussian blur in both X & Y.
        var scratch = [Float](repeating: 0, count: bmpW * bmpH)
        let rx = max(6, bmpW / 22)
        let ry = max(5, bmpH / 16)
        for _ in 0..<2 {
            // Horizontal pass (clamp edges)
            let invKX = 1.0 / Float(rx * 2 + 1)
            for y in 0..<bmpH {
                let row = y * bmpW
                var sum: Float = alphaField[row] * Float(rx + 1)
                for k in 1...rx { sum += alphaField[row + min(bmpW - 1, k)] }
                for x in 0..<bmpW {
                    scratch[row + x] = sum * invKX
                    let rem = max(0, x - rx)
                    let add = min(bmpW - 1, x + rx + 1)
                    sum += alphaField[row + add] - alphaField[row + rem]
                }
            }
            // Vertical pass (pin top edge opaque-ish, bottom edge zero)
            let invKY = 1.0 / Float(ry * 2 + 1)
            for x in 0..<bmpW {
                var sum: Float = scratch[x] * Float(ry + 1)
                for k in 1...ry { sum += scratch[min(bmpH - 1, k) * bmpW + x] }
                for y in 0..<bmpH {
                    let topFade = y == 0 ? scratch[x] : sum * invKY
                    alphaField[y * bmpW + x] = topFade
                    let rem = max(0, y - ry)
                    let add = min(bmpH - 1, y + ry + 1)
                    let addVal: Float = (y + ry + 1 >= bmpH) ? 0.0 : scratch[add * bmpW + x]
                    sum += addVal - scratch[rem * bmpW + x]
                }
            }
        }

        // V191 (#7): Fresh soft sage-green upper fog tint (brighter, friendlier, never gloomy).
        let baseR: Float = dark ? 0.145 : 0.495
        let baseG: Float = dark ? 0.275 : 0.695
        let baseB: Float = dark ? 0.175 : 0.525

        var pixels = [UInt8](repeating: 0, count: bmpW * bmpH * 4)
        for y in 0..<bmpH {
            let dy = Float(y) * invBmpH * fH
            let tailFade = 1.0 - smoothF(fH - 28.0, fH, dy)
            let row = y * bmpW
            let rowOff = row * 4
            for x in 0..<bmpW {
                let alpha = clampF(alphaField[row + x] * tailFade, 0, 0.88)
                if alpha < 0.002 { continue }
                let o = rowOff + x * 4
                pixels[o + 0] = UInt8(baseR * alpha * 255.0 + 0.5)
                pixels[o + 1] = UInt8(baseG * alpha * 255.0 + 0.5)
                pixels[o + 2] = UInt8(baseB * alpha * 255.0 + 0.5)
                pixels[o + 3] = UInt8(alpha * 255.0 + 0.5)
            }
        }

        let cs = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        let rendered: UIImage? = pixels.withUnsafeMutableBytes { buf in
            guard let ptr = buf.baseAddress,
                  let ctx = CGContext(data: ptr, width: bmpW, height: bmpH,
                                      bitsPerComponent: 8, bytesPerRow: bmpW * 4,
                                      space: cs, bitmapInfo: info.rawValue),
                  let cg = ctx.makeImage() else { return nil }
            return UIImage(cgImage: cg)
        }
        imageView.image = rendered
    }
}
