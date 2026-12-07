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
        var invScale: Float
        var pxSize: Float
        var minX: Float
        var invBinWidth: Float
        var binCount: UInt32
        var isDark: UInt32
        var shimmerPhase: Float
        var tipFadeAlpha: Float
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

    private let allSegments: [GlassSegmentGPU]
    private let cumulativeTime: [Float]      // Normalized [0, 1] reveal time per segment (with natural pen-lift beats)
    private let strokePolylines: [[(CGPoint, CGFloat)]]
    private let worldMinX: Float
    private let worldMaxX: Float
    private let worldMinY: Float
    private let worldMaxY: Float

    private var activeSegmentIndices: [UInt32] = []
    private var binsScratch: [GlassBinGPU] = Array(repeating: GlassBinGPU(start: 0, count: 0), count: binCount)

    private var isDarkMode = false
    private var progress: Float = 0.0
    private var shimmerPhase: Float = 0.0
    private var isAnimating = false
    private var animationStartTime: CFTimeInterval = 0
    private var displayLink: CADisplayLink?
    private var useCoreGraphicsFallback = false
    private var lastDrawableSize: CGSize = .zero

    // MARK: - Lifecycle

    override init(frame: CGRect) {
        let built = Self.buildCursiveGeometry()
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
            invScale: 1.0 / max(1e-4, fitScale),
            pxSize: 1.0 / max(1e-4, fitScale),
            minX: worldMinX,
            invBinWidth: invBinW,
            binCount: UInt32(Self.binCount),
            isDark: isDarkMode ? 1 : 0,
            shimmerPhase: shimmerPhase,
            tipFadeAlpha: p <= 0.0001 ? 0.0 : 1.0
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

        // 1. Soft grounded drop shadow
        ctx.saveGState()
        ctx.translateBy(x: 0.025 * fitScale, y: 0.095 * fitScale)
        ctx.setStrokeColor((isDarkMode
            ? UIColor.black.withAlphaComponent(0.45)
            : UIColor(red: 0.16, green: 0.24, blue: 0.22, alpha: 0.18)).cgColor)
        ctx.setLineWidth(baseW * 1.18)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()

        // 2. Refractive bevel outer contour
        ctx.setStrokeColor((isDarkMode
            ? UIColor(red: 0.72, green: 0.94, blue: 0.88, alpha: 0.60)
            : UIColor(red: 0.30, green: 0.44, blue: 0.41, alpha: 0.36)).cgColor)
        ctx.setLineWidth(baseW)
        ctx.addPath(path)
        ctx.strokePath()

        // 3. Translucent blown-glass core
        ctx.setStrokeColor((isDarkMode
            ? UIColor(red: 0.48, green: 0.74, blue: 0.68, alpha: 0.46)
            : UIColor(red: 0.93, green: 0.98, blue: 0.97, alpha: 0.82)).cgColor)
        ctx.setLineWidth(baseW * 0.78)
        ctx.addPath(path)
        ctx.strokePath()

        // 4. Crisp upper-left white specular highlight ribbon
        ctx.saveGState()
        ctx.translateBy(x: -0.026 * fitScale, y: -0.032 * fitScale)
        ctx.setStrokeColor(UIColor.white.withAlphaComponent(isDarkMode ? 0.76 : 0.92).cgColor)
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

    private typealias CtrlPt = (x: Double, y: Double, w: Double)

    private static func evalCatmullRom(_ pts: [CtrlPt], samplesPerSeg: Int = 8) -> [CtrlPt] {
        guard pts.count >= 2 else { return pts }
        let p0: CtrlPt = (2 * pts[0].x - pts[1].x, 2 * pts[0].y - pts[1].y, pts[0].w)
        let pn: CtrlPt = (
            2 * pts[pts.count - 1].x - pts[pts.count - 2].x,
            2 * pts[pts.count - 1].y - pts[pts.count - 2].y,
            pts[pts.count - 1].w
        )
        var ext: [CtrlPt] = []
        ext.reserveCapacity(pts.count + 2)
        ext.append(p0)
        ext.append(contentsOf: pts)
        ext.append(pn)

        var out: [CtrlPt] = []
        out.reserveCapacity((ext.count - 3) * samplesPerSeg + 1)

        func tj(_ ti: Double, _ u: CtrlPt, _ v: CtrlPt) -> Double {
            ti + pow(max(1e-4, hypot(v.x - u.x, v.y - u.y)), 0.5)
        }
        func lerp3(_ p: CtrlPt, _ q: CtrlPt, _ s: Double) -> CtrlPt {
            (p.x + (q.x - p.x) * s, p.y + (q.y - p.y) * s, p.w + (q.w - p.w) * s)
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
            arc[i] = arc[i - 1] + hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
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
            out.append((a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u, a.w + (b.w - a.w) * u))
        }
        return out
    }

    private static func applyCalligraphicWeight(_ dense: [CtrlPt],
                                                baseR: Double = 0.114,
                                                downBoost: Double = 1.22,
                                                upThin: Double = 0.78) -> [CtrlPt] {
        let n = dense.count
        guard n >= 2 else { return dense }
        var arc = [Double](repeating: 0, count: n)
        for i in 1..<n {
            arc[i] = arc[i - 1] + hypot(dense[i].x - dense[i - 1].x, dense[i].y - dense[i - 1].y)
        }
        let total = max(1e-4, arc[n - 1])
        var raw = [Double](repeating: baseR, count: n)
        for i in 0..<n {
            let im = max(0, i - 2), ip = min(n - 1, i + 2)
            let dx = dense[ip].x - dense[im].x
            let dy = dense[ip].y - dense[im].y
            let ln = max(1e-4, hypot(dx, dy))
            let down = -dy / ln
            let dirW = upThin + (downBoost - upThin) * (0.5 + 0.5 * down)
            let s0 = min(1.0, arc[i] / min(0.42, total * 0.20))
            let s1 = min(1.0, (total - arc[i]) / min(0.42, total * 0.20))
            let st0 = 0.58 + 0.42 * (s0 * s0 * (3 - 2 * s0))
            let st1 = 0.54 + 0.46 * (s1 * s1 * (3 - 2 * s1))
            raw[i] = baseR * dense[i].w * dirW * st0 * st1
        }
        // Smooth radius to preserve mirror-smooth 3D optical normals along every stroke.
        var out: [CtrlPt] = []
        out.reserveCapacity(n)
        for i in 0..<n {
            var acc = 0.0
            for d in -2...2 {
                acc += raw[max(0, min(n - 1, i + d))]
            }
            out.append((dense[i].x, dense[i].y, acc / 5.0))
        }
        return out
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

    private static func buildCursiveGeometry() -> BuiltGeometry {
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

        let shear = 0.19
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
            let slanted = entry.0.map { ($0.x + $0.y * shear, $0.y, $0.w) }
            let dense = applyCalligraphicWeight(
                resampleUniform(evalCatmullRom(slanted, samplesPerSeg: 8), step: 0.145),
                baseR: 0.114
            )
            var poly: [(CGPoint, CGFloat)] = []
            poly.reserveCapacity(dense.count)
            for p in dense {
                poly.append((CGPoint(x: p.x, y: p.y), CGFloat(p.w)))
                minX = min(minX, Float(p.x))
                maxX = max(maxX, Float(p.x))
                minY = min(minY, Float(p.y))
                maxY = max(maxY, Float(p.y))
            }
            polylines.append(poly)

            for i in 0..<(dense.count - 1) {
                let a = dense[i], b = dense[i + 1]
                let len = hypot(b.x - a.x, b.y - a.y)
                guard len > 1e-4 else { continue }
                clock += len
                segments.append(GlassSegmentGPU(
                    ax: Float(a.x), ay: Float(a.y), ar: Float(a.w),
                    bx: Float(b.x), by: Float(b.y), br: Float(b.w),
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

    // MARK: - Embedded Metal Shading Language (3D smin SDF Liquid Glass + Snell RGB Dispersion)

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
        float invScale;
        float pxSize;
        float minX;
        float invBinWidth;
        uint binCount;
        uint isDark;
        float shimmerPhase;
        float tipFadeAlpha;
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
        const float kBlend = 0.058;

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

    static inline float3 sampleAmbientEnv(float2 uv, bool dark) {
        float ux = clamp(uv.x, 0.0, 1.0);
        float uy = clamp(uv.y, 0.0, 1.0);
        float g1 = exp(-((ux - 0.23) * (ux - 0.23) / 0.052 + (uy - 0.48) * (uy - 0.48) / 0.26));
        float g2 = exp(-((ux - 0.52) * (ux - 0.52) / 0.062 + (uy - 0.52) * (uy - 0.52) / 0.28));
        float g3 = exp(-((ux - 0.79) * (ux - 0.79) / 0.052 + (uy - 0.44) * (uy - 0.44) / 0.25));
        if (dark) {
            float3 base = float3(0.118, 0.140, 0.132) + float3(0.028, 0.032, 0.024) * (1.0 - ux);
            return clamp(base
                + g1 * float3(0.16, 0.36, 0.24)
                + g2 * float3(0.20, 0.32, 0.38)
                + g3 * float3(0.25, 0.37, 0.28), 0.0, 1.0);
        } else {
            float3 col = float3(0.992 - 0.012 * uy, 0.996 - 0.008 * uy, 0.994 - 0.010 * uy);
            col = mix(col, float3(0.30, 0.72, 0.50), 0.24 * g1);
            col = mix(col, float3(0.34, 0.66, 0.88), 0.22 * g2);
            col = mix(col, float3(0.40, 0.76, 0.56), 0.22 * g3);
            return clamp(col, 0.0, 1.0);
        }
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
        // Fast reject pixels completely outside both glass stroke and drop shadow reach.
        if (d > 0.42) {
            return float4(0.0);
        }

        // Soft grounded drop shadow + translucent caustic gleam right below tube
        float2 shadowPos = float2(wPos.x - 0.025, wPos.y + 0.095);
        float ds = evalSDF(shadowPos, u, segs, bins, indices);
        float shDist = max(0.0, ds + 0.025);
        float shAlpha = exp(-(shDist * shDist) / (0.125 * 0.125)) * (dark ? 0.46 : 0.19);
        float caustic = exp(-((ds + 0.048) * (ds + 0.048)) / (0.036 * 0.036)) * (dark ? 0.07 : 0.09);

        float3 shColor = dark
            ? float3(0.02, 0.04, 0.035) * shAlpha + float3(0.38, 0.74, 0.62) * caustic
            : float3(0.11, 0.19, 0.17) * shAlpha;
        float outAlpha = clamp(shAlpha + caustic * 0.35, 0.0, 1.0);
        float3 outPremul = shColor;

        float aa = clamp(0.5 - d / (u.pxSize * 1.30), 0.0, 1.0);
        if (aa > 0.001) {
            // Exact symmetric 4-tap analytical SDF gradient -> mirror-smooth normals!
            float eps = max(0.0025, u.pxSize * 0.85);
            float gx = (evalSDF(wPos + float2(eps, 0.0), u, segs, bins, indices)
                      - evalSDF(wPos - float2(eps, 0.0), u, segs, bins, indices));
            float gy = (evalSDF(wPos + float2(0.0, eps), u, segs, bins, indices)
                      - evalSDF(wPos - float2(0.0, eps), u, segs, bins, indices));
            float2 n2 = float2(gx, gy) / max(1e-5, length(float2(gx, gy)));

            // Smooth optical dome curvature (crystal-clear flatter center, steep refractive bevel rim)
            float depth = clamp(-d / 0.118, 0.0, 1.0);
            float uRad = 1.0 - depth;
            float uBevel = pow(uRad, 1.35);
            float nz = sqrt(max(0.015, 1.0 - uBevel * uBevel * 0.95));
            float3 N = normalize(float3(n2.x * uBevel * 0.975, n2.y * uBevel * 0.975, nz));

            // Snell RGB chromatic dispersion refraction
            float2 uv = px / max(float2(1.0), u.viewportSize);
            float disp = 0.068;
            float rCh = sampleAmbientEnv(uv + float2(-N.x, N.y) * (disp * 0.82), dark).r;
            float gCh = sampleAmbientEnv(uv + float2(-N.x, N.y) * (disp * 1.00), dark).g;
            float bCh = sampleAmbientEnv(uv + float2(-N.x, N.y) * (disp * 1.22), dark).b;
            float3 refr = float3(rCh, gCh, bCh);

            // Schlick Fresnel + delicate iridescent spectral prism along grazing rim
            float fres = 0.05 + 0.95 * pow(clamp(1.0 - N.z, 0.0, 1.0), 2.2);
            float ang = atan2(N.y, N.x);
            float3 prism = float3(
                0.62 + 0.38 * cos(ang),
                0.66 + 0.34 * cos(ang - 2.05),
                0.68 + 0.32 * cos(ang + 2.05)
            );

            // Dual studio specular highlights + subtle traveling write-on light sweep
            float3 l1 = normalize(float3(-0.34, 0.80, 0.49));
            float3 h1 = normalize(l1 + float3(0.0, 0.0, 1.0));
            float s1 = pow(max(0.0, dot(N, h1)), 64.0);
            float s1Soft = pow(max(0.0, dot(N, h1)), 12.0);

            float3 l2 = normalize(float3(0.44, -0.68, 0.58));
            float3 h2 = normalize(l2 + float3(0.0, 0.0, 1.0));
            float s2 = pow(max(0.0, dot(N, h2)), 18.0);

            float sweepX = mix(-0.18, 1.22, u.shimmerPhase);
            float sweepEnv = (u.shimmerPhase > 0.001 && u.shimmerPhase < 0.999)
                ? exp(-((uv.x - sweepX) * (uv.x - sweepX)) / 0.014) * sin(u.shimmerPhase * 3.14159265) * 0.22
                : 0.0;

            float eg = clamp(N.y * 0.5 + 0.5, 0.0, 1.0);
            float3 glass;
            if (dark) {
                glass = refr * float3(0.84, 0.92, 0.90)
                      + (1.0 - eg) * float3(0.03, 0.07, 0.08)
                      + eg * float3(0.18, 0.21, 0.22)
                      + fres * (float3(0.58, 0.62, 0.64) + 0.24 * prism)
                      + (s1 * 1.25 + sweepEnv * (0.45 + fres))
                      + s1Soft * float3(0.14, 0.16, 0.16)
                      + s2 * float3(0.26, 0.36, 0.34);
            } else {
                float lowerRefract = pow(uRad, 1.85) * clamp(-N.y * 0.55 + 0.65, 0.16, 1.0);
                float darkLens = 1.0 - 0.34 * lowerRefract;
                glass = refr * float3(0.93, 0.97, 0.96) * darkLens
                      + eg * float3(0.15, 0.15, 0.16)
                      - (1.0 - eg) * float3(0.11, 0.08, 0.07);
                float pf = 0.20 * fres;
                glass = mix(glass, float3(0.55, 0.58, 0.60) + float3(0.45, 0.42, 0.40) * prism, pf);
                glass += (s1 * 0.98 + sweepEnv * (0.38 + s1Soft))
                       + s1Soft * float3(0.14, 0.15, 0.15)
                       + s2 * float3(0.16, 0.22, 0.24);
                float erDist = (d + u.pxSize * 0.85) / (u.pxSize * 1.60);
                float er = exp(-(erDist * erDist));
                float rimT = clamp(N.y * 0.55 + 0.45, 0.0, 1.0);
                float3 rimCol = mix(float3(0.26, 0.36, 0.35), float3(1.0), rimT);
                glass = mix(glass, rimCol, 0.42 * er);
            }
            glass = clamp(glass, 0.0, 1.0);

            // Standard premultiplied Porter-Duff source-over: glass over grounded drop shadow.
            outPremul = glass * aa + outPremul * (1.0 - aa);
            outAlpha = aa + outAlpha * (1.0 - aa);
        }

        outPremul *= u.tipFadeAlpha;
        outAlpha *= u.tipFadeAlpha;
        return float4(outPremul, outAlpha);
    }
    """
}
