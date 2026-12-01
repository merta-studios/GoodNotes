import CoreGraphics
import Metal
import simd
import UIKit

// MARK: - Compiled Immutable GPU Stroke Geometry

/// Immutable, thread-safe GPU representation of a single `InkStroke` in canonical reference
/// page coordinates (`720 × 720 * aspect`).
///
/// Used identically for:
/// - Active live writing (+ predicted touches)
/// - Committed strokes on the active page
/// - Live 0 ms Lasso GPU transform
/// - Live 120 FPS Eraser fragments
/// - Zoom View (shared directly!)
/// - GPU offscreen snapshots for passive pages & sidebar thumbnails
///
/// Because live and committed rendering compile through the exact same tessellator and render
/// through the exact same Metal pipelines, lifting the Apple Pencil produces **zero pixel shift**.
final class MetalCompiledStroke: @unchecked Sendable {
    let sourceID: UUID
    /// Semantic layer: `-1` = locked background image, `0` = highlighter, `1` = unified objects & ink.
    let layer: Int
    let noteParent: UUID?
    let isNote: Bool
    let noteCollapsed: Bool
    let isImage: Bool
    let isText: Bool
    let isTable: Bool
    /// Tight AABB in canonical reference coordinates (already includes `translation`).
    let bounds: CGRect
    /// O(1) pure-translation offset in reference units applied without copying vertex arrays.
    let translation: SIMD2<Float>

    // GPU primitives (each empty unless needed by this stroke)
    let fillFanPositions: [SIMD2<Float>]
    let fillBounds: CGRect
    let fillRGBA8: UInt32

    let shadowTriangles: [MetalSolidVertex]
    let solidTriangles: [MetalSolidVertex]
    let stencilTriangles: [MetalSolidVertex]
    let capsules: [MetalCapsuleInstance]
    let crayonVertices: [MetalCrayonVertex]

    /// Convex/star-shaped unfolded sticky-note silhouette fan for Bit-7 GPU stencil clipping.
    let noteClipPositions: [SIMD2<Float>]

    /// Optional image quad (in untranslated local ref coords) + asset metadata.
    let imageQuad: [MetalTexturedVertex]?
    let imageAssetID: UUID?
    let imageCropRect: CGRect?

    /// Optional text-box or collapsed-note rasterized texture descriptor.
    let textSourceStroke: InkStroke?
    let textQuad: [MetalTexturedVertex]?
    let textPixelReferenceSize: CGSize

    /// V115: Classifies strokes that can be packed directly into persistent zero-copy GPU
    /// chunk `MTLBuffer`s (0 bytes CPU upload per frame during scroll, zoom, write, and lasso!).
    enum StaticBatchKind: Equatable {
        case none
        case solid
        case capsules
        case crayon
    }

    var staticBatchKind: StaticBatchKind {
        guard !isNote, !isImage, !isText,
              fillFanPositions.isEmpty, stencilTriangles.isEmpty else {
            return .none
        }
        let hasSolid = !shadowTriangles.isEmpty || !solidTriangles.isEmpty
        let hasCaps = !capsules.isEmpty
        let hasCrayon = !crayonVertices.isEmpty
        if hasSolid && !hasCaps && !hasCrayon { return .solid }
        if hasCaps && !hasSolid && !hasCrayon { return .capsules }
        if hasCrayon && !hasSolid && !hasCaps { return .crayon }
        return .none
    }

    var hasVectorGeometry: Bool {
        !fillFanPositions.isEmpty || !shadowTriangles.isEmpty || !solidTriangles.isEmpty ||
        !stencilTriangles.isEmpty || !capsules.isEmpty || !crayonVertices.isEmpty
    }

    init(
        sourceID: UUID,
        layer: Int,
        noteParent: UUID?,
        isNote: Bool = false,
        noteCollapsed: Bool = false,
        isImage: Bool = false,
        isText: Bool = false,
        isTable: Bool = false,
        bounds: CGRect,
        translation: SIMD2<Float> = .zero,
        fillFanPositions: [SIMD2<Float>] = [],
        fillBounds: CGRect = .null,
        fillRGBA8: UInt32 = 0,
        shadowTriangles: [MetalSolidVertex] = [],
        solidTriangles: [MetalSolidVertex] = [],
        stencilTriangles: [MetalSolidVertex] = [],
        capsules: [MetalCapsuleInstance] = [],
        crayonVertices: [MetalCrayonVertex] = [],
        noteClipPositions: [SIMD2<Float>] = [],
        imageQuad: [MetalTexturedVertex]? = nil,
        imageAssetID: UUID? = nil,
        imageCropRect: CGRect? = nil,
        textSourceStroke: InkStroke? = nil,
        textQuad: [MetalTexturedVertex]? = nil,
        textPixelReferenceSize: CGSize = .zero
    ) {
        self.sourceID = sourceID
        self.layer = layer
        self.noteParent = noteParent
        self.isNote = isNote
        self.noteCollapsed = noteCollapsed
        self.isImage = isImage
        self.isText = isText
        self.isTable = isTable
        self.bounds = bounds
        self.translation = translation
        self.fillFanPositions = fillFanPositions
        self.fillBounds = fillBounds
        self.fillRGBA8 = fillRGBA8
        self.shadowTriangles = shadowTriangles
        self.solidTriangles = solidTriangles
        self.stencilTriangles = stencilTriangles
        self.capsules = capsules
        self.crayonVertices = crayonVertices
        self.noteClipPositions = noteClipPositions
        self.imageQuad = imageQuad
        self.imageAssetID = imageAssetID
        self.imageCropRect = imageCropRect
        self.textSourceStroke = textSourceStroke
        self.textQuad = textQuad
        self.textPixelReferenceSize = textPixelReferenceSize
    }

    /// O(1) pure-translation clone: shares all immutable vertex arrays with zero copies!
    func translated(by delta: SIMD2<Float>, newID: UUID, updatedSource: InkStroke? = nil) -> MetalCompiledStroke {
        let nextTrans = translation + delta
        let nextBounds = bounds.offsetBy(dx: CGFloat(delta.x), dy: CGFloat(delta.y))
        return MetalCompiledStroke(
            sourceID: newID,
            layer: layer,
            noteParent: updatedSource?.noteParent ?? noteParent,
            isNote: isNote,
            noteCollapsed: noteCollapsed,
            isImage: isImage,
            isText: isText,
            isTable: isTable,
            bounds: nextBounds,
            translation: nextTrans,
            fillFanPositions: fillFanPositions,
            fillBounds: fillBounds,
            fillRGBA8: fillRGBA8,
            shadowTriangles: shadowTriangles,
            solidTriangles: solidTriangles,
            stencilTriangles: stencilTriangles,
            capsules: capsules,
            crayonVertices: crayonVertices,
            noteClipPositions: noteClipPositions,
            imageQuad: imageQuad,
            imageAssetID: imageAssetID,
            imageCropRect: imageCropRect,
            textSourceStroke: updatedSource ?? textSourceStroke,
            textQuad: textQuad,
            textPixelReferenceSize: textPixelReferenceSize
        )
    }
}

// MARK: - Thread-Safe 16,000-Entry LRU Geometry Cache

enum MetalStrokeGeometryCache {
    private struct CacheKey: Hashable {
        let id: UUID
        let aspectMilli: Int
    }

    private struct CacheBox {
        let stroke: InkStroke
        let compiled: MetalCompiledStroke
        var lastUse: UInt64
    }

    private static let lock = NSLock()
    private static var entries: [CacheKey: CacheBox] = [:]
    private static var clock: UInt64 = 0
    private static let maxEntries = 16_000
    private static var observerInstalled = false

    private static func installObserverIfNeeded() {
        lock.lock()
        let should = !observerInstalled
        if should { observerInstalled = true }
        lock.unlock()
        guard should else { return }
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { _ in
            clear()
        }
    }

    static func clear() {
        lock.lock()
        entries.removeAll(keepingCapacity: false)
        lock.unlock()
    }

    /// O(1) pure-translation cache seeding (Lasso move, duplicate, paste, page clone).
    static func seedTranslated(
        _ pairs: [(source: InkStroke, copy: InkStroke)],
        dx: CGFloat,
        dy: CGFloat,
        aspect: CGFloat
    ) {
        guard !pairs.isEmpty else { return }
        let aspectMilli = Int((aspect * 1000).rounded())
        let refWidth = PencilKitProjectionView.referenceSize.width
        let delta = SIMD2<Float>(Float(dx * refWidth), Float(dy * refWidth * aspect))

        lock.lock()
        defer { lock.unlock() }
        for (src, dst) in pairs {
            // Re-tessellate text boxes if their rect changed structurally; ink/shapes/images/notes translate in O(1).
            let srcKey = CacheKey(id: src.id, aspectMilli: aspectMilli)
            guard let existing = entries[srcKey], existing.stroke == src else { continue }
            clock &+= 1
            let dstKey = CacheKey(id: dst.id, aspectMilli: aspectMilli)
            let moved = existing.compiled.translated(by: delta, newID: dst.id, updatedSource: dst)
            entries[dstKey] = CacheBox(stroke: dst, compiled: moved, lastUse: clock)
        }
        evictLockedIfNeeded()
    }

    /// Inserts a freshly tessellated stroke directly into the cache (used when lifting a live
    /// stroke so the committed scene reuses it in 0.00 ms with zero re-tessellation!).
    static func store(_ compiled: MetalCompiledStroke, for stroke: InkStroke, aspect: CGFloat) {
        installObserverIfNeeded()
        let key = CacheKey(id: stroke.id, aspectMilli: Int((aspect * 1000).rounded()))
        lock.lock()
        clock &+= 1
        entries[key] = CacheBox(stroke: stroke, compiled: compiled, lastUse: clock)
        evictLockedIfNeeded()
        lock.unlock()
    }

    /// Returns cached or freshly compiled GPU geometry for `stroke`.
    static func compiled(for stroke: InkStroke, aspect: CGFloat) -> MetalCompiledStroke? {
        guard stroke.tool != .eraser, stroke.tool != .lasso else { return nil }
        installObserverIfNeeded()
        let key = CacheKey(id: stroke.id, aspectMilli: Int((aspect * 1000).rounded()))

        lock.lock()
        if var hit = entries[key], hit.stroke == stroke {
            clock &+= 1
            hit.lastUse = clock
            entries[key] = hit
            lock.unlock()
            return hit.compiled
        }
        lock.unlock()

        guard let built = MetalStrokeTessellator.compile(stroke, aspect: aspect) else {
            return nil
        }

        lock.lock()
        clock &+= 1
        entries[key] = CacheBox(stroke: stroke, compiled: built, lastUse: clock)
        evictLockedIfNeeded()
        lock.unlock()
        return built
    }

    private static func evictLockedIfNeeded() {
        guard entries.count > maxEntries else { return }
        let removeCount = max(1, entries.count / 5)
        let oldest = entries.sorted { $0.value.lastUse < $1.value.lastUse }.prefix(removeCount)
        for item in oldest {
            entries.removeValue(forKey: item.key)
        }
    }
}

// MARK: - GPU Texture Cache for Images, Text Boxes & Collapsed Sticky Notes

final class MetalTextureCache {
    static let shared = MetalTextureCache()

    private struct ImageKey: Hashable {
        let assetID: UUID
        let cropX: Int
        let cropY: Int
        let cropW: Int
        let cropH: Int
        let bucket: Int
    }

    private struct TextKey: Hashable {
        let strokeID: UUID
        let bucketScale: Int
    }

    private struct TexEntry {
        let texture: MTLTexture
        let strokeSnapshot: InkStroke?
        let byteSize: Int
        var lastUse: UInt64
    }

    private let lock = NSLock()
    private var imageEntries: [ImageKey: TexEntry] = [:]
    private var textEntries: [TextKey: TexEntry] = [:]
    private var totalBytes: Int = 0
    private let maxBytes: Int = 64 * 1024 * 1024
    private var clock: UInt64 = 0

    private init() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clear()
        }
    }

    func clear() {
        lock.lock()
        imageEntries.removeAll(keepingCapacity: false)
        textEntries.removeAll(keepingCapacity: false)
        totalBytes = 0
        lock.unlock()
    }

    /// Uploads a CGImage as a premultiplied BGRA8 `MTLTexture` (exact match with `texturedQuadPipeline`).
    private func makeTexture(from cgImage: CGImage, device: MTLDevice,
                             mipmapped: Bool = false) -> (MTLTexture, Int)? {
        let w = max(1, min(4096, cgImage.width))
        let h = max(1, min(4096, cgImage.height))
        let bytesPerRow = w * 4
        var raw = [UInt8](repeating: 0, count: h * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let drawn: Bool = raw.withUnsafeMutableBytes { buf in
            guard let ptr = buf.baseAddress,
                  let ctx = CGContext(
                    data: ptr,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                  ) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: w,
            height: h,
            mipmapped: mipmapped
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        raw.withUnsafeBytes { buf in
            guard let ptr = buf.baseAddress else { return }
            tex.replace(
                region: MTLRegionMake2D(0, 0, w, h),
                mipmapLevel: 0,
                withBytes: ptr,
                bytesPerRow: bytesPerRow
            )
        }
        if mipmapped, let ctx = MetalInkContext.shared,
           let cmd = ctx.commandQueue.makeCommandBuffer(),
           let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cmd.commit()
        }
        return (tex, h * bytesPerRow)
    }

    func imageTexture(for assetID: UUID, cropRect: CGRect?,
                      targetPixelEdge: CGFloat, device: MTLDevice) -> MTLTexture? {
        let bucket: Int
        if targetPixelEdge <= 512 { bucket = 512 }
        else if targetPixelEdge <= 1024 { bucket = 1024 }
        else if targetPixelEdge <= 2048 { bucket = 2048 }
        else { bucket = 3072 }

        let cr = cropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let key = ImageKey(
            assetID: assetID,
            cropX: Int((cr.minX * 1000).rounded()),
            cropY: Int((cr.minY * 1000).rounded()),
            cropW: Int((cr.width * 1000).rounded()),
            cropH: Int((cr.height * 1000).rounded()),
            bucket: bucket
        )

        lock.lock()
        if var hit = imageEntries[key] {
            clock &+= 1
            hit.lastUse = clock
            imageEntries[key] = hit
            lock.unlock()
            return hit.texture
        }
        lock.unlock()

        guard let cgImg = ImageAssetStore.shared.scaledDisplayCGImage(
            for: assetID, cropRect: cropRect, targetPixelEdge: CGFloat(bucket)
        ), let (tex, bytes) = makeTexture(from: cgImg, device: device, mipmapped: true) else {
            return nil
        }

        lock.lock()
        clock &+= 1
        imageEntries[key] = TexEntry(texture: tex, strokeSnapshot: nil, byteSize: bytes, lastUse: clock)
        totalBytes += bytes
        evictLockedIfNeeded()
        lock.unlock()
        return tex
    }

    /// Renders a text box at crisp retina resolution matched to current zoom bucket.
    func textBoxTexture(for stroke: InkStroke, aspect: CGFloat,
                        pixelsPerRefUnit: CGFloat, device: MTLDevice) -> MTLTexture? {
        guard stroke.isText else { return nil }
        let refSize = CGSize(width: PencilKitProjectionView.referenceSize.width,
                             height: PencilKitProjectionView.referenceSize.width * aspect)
        let refFrame = CGRect(origin: .zero, size: refSize)
        let boxT = TextBoxGeometry.boxTransform(of: stroke, in: refFrame)
        guard boxT.width > 0.5, boxT.height > 0.5 else { return nil }
        let pad: CGFloat = 14
        let paddedW = boxT.width + pad * 2
        let paddedH = boxT.height + pad * 2
        guard paddedW > 1, paddedH > 1 else { return nil }

        // Bucket render scale so zooming smoothly upgrades text sharpness without thrashing every frame.
        let desiredScale = max(1.5, min(6.0, pixelsPerRefUnit * 1.1))
        let bucketScale: Int
        if desiredScale <= 2.0 { bucketScale = 2 }
        else if desiredScale <= 3.5 { bucketScale = 4 }
        else { bucketScale = 6 }

        let key = TextKey(strokeID: stroke.id, bucketScale: bucketScale)
        lock.lock()
        if var hit = textEntries[key], hit.strokeSnapshot == stroke {
            clock &+= 1
            hit.lastUse = clock
            textEntries[key] = hit
            lock.unlock()
            return hit.texture
        }
        lock.unlock()

        let maxDim: CGFloat = 2048
        let cappedScale = min(CGFloat(bucketScale), maxDim / max(paddedW, paddedH))
        let finalScale = max(1.0, cappedScale)
        let pixW = max(2, Int((paddedW * finalScale).rounded(.up)))
        let pixH = max(2, Int((paddedH * finalScale).rounded(.up)))
        let bytesPerRow = pixW * 4
        var raw = [UInt8](repeating: 0, count: pixH * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        // Render upright with UIKit coordinates (`TextBoxGeometry.draw` expects top-left Y-down).
        // Canceling `boxT.angle` around `boxT.center` paints the text box strictly upright inside
        // the tight local texture; GPU quad vertices re-apply `boxT.angle` cleanly at any zoom.
        let drawn: Bool = raw.withUnsafeMutableBytes { buf in
            guard let ptr = buf.baseAddress,
                  let ctx = CGContext(
                    data: ptr, width: pixW, height: pixH, bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo
                  ) else { return false }
            ctx.translateBy(x: 0, y: CGFloat(pixH))
            ctx.scaleBy(x: finalScale, y: -finalScale)
            ctx.translateBy(x: paddedW * 0.5, y: paddedH * 0.5)
            ctx.rotate(by: -boxT.angle)
            ctx.translateBy(x: -boxT.center.x, y: -boxT.center.y)
            UIGraphicsPushContext(ctx)
            TextBoxGeometry.draw(stroke, in: ctx, frame: refFrame)
            UIGraphicsPopContext()
            return true
        }
        guard drawn else { return nil }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: pixW, height: pixH, mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        raw.withUnsafeBytes { buf in
            guard let ptr = buf.baseAddress else { return }
            tex.replace(region: MTLRegionMake2D(0, 0, pixW, pixH),
                        mipmapLevel: 0, withBytes: ptr, bytesPerRow: bytesPerRow)
        }

        let bytes = pixH * bytesPerRow
        lock.lock()
        // Drop older bucket/content entries for the same stroke ID so editing text frees old RAM immediately.
        for (oldKey, oldVal) in textEntries where oldKey.strokeID == stroke.id {
            totalBytes -= oldVal.byteSize
            textEntries.removeValue(forKey: oldKey)
        }
        clock &+= 1
        textEntries[key] = TexEntry(texture: tex, strokeSnapshot: stroke, byteSize: bytes, lastUse: clock)
        totalBytes += bytes
        evictLockedIfNeeded()
        lock.unlock()
        return tex
    }

    private func evictLockedIfNeeded() {
        while totalBytes > maxBytes {
            let oldestImg = imageEntries.min { $0.value.lastUse < $1.value.lastUse }
            let oldestTxt = textEntries.min { $0.value.lastUse < $1.value.lastUse }
            switch (oldestImg, oldestTxt) {
            case let (i?, t?):
                if i.value.lastUse <= t.value.lastUse {
                    totalBytes -= i.value.byteSize
                    imageEntries.removeValue(forKey: i.key)
                } else {
                    totalBytes -= t.value.byteSize
                    textEntries.removeValue(forKey: t.key)
                }
            case let (i?, nil):
                totalBytes -= i.value.byteSize
                imageEntries.removeValue(forKey: i.key)
            case let (nil, t?):
                totalBytes -= t.value.byteSize
                textEntries.removeValue(forKey: t.key)
            case (nil, nil):
                totalBytes = 0
                return
            }
        }
    }
}

// MARK: - Canonical GPU Stroke Tessellator (1:1 Parity Across Live & Committed)

enum MetalStrokeTessellator {
    /// Compiles any `InkStroke` (ink, shape, table, sticky note, image, text box) into immutable
    /// Metal GPU primitives in canonical reference coordinates (`720 × 720 * aspect`).
    static func compile(_ stroke: InkStroke, aspect: CGFloat, isLive: Bool = false) -> MetalCompiledStroke? {
        guard stroke.tool != .eraser, stroke.tool != .lasso else { return nil }
        let refWidth = PencilKitProjectionView.referenceSize.width
        let refHeight = refWidth * aspect
        let refSize = CGSize(width: refWidth, height: refHeight)

        // 1. Table (`TableData`) -> Razor-crisp SDF capsules (outer rounded border + inner grid lines).
        if stroke.isTable, let td = stroke.tableData {
            return compileTable(stroke, table: td, refSize: refSize)
        }

        // 2. Image -> Textured quad (Layer -1 if locked, Layer 1 if unlocked).
        if stroke.isImage {
            return compileImage(stroke, refSize: refSize)
        }

        // 3. Text Box -> Textured quad descriptor (rendered at zoom-adapted retina scale).
        if stroke.isText {
            return compileTextBox(stroke, refSize: refSize)
        }

        // 4. Sticky Note -> GPU vector paper silhouette + fold triangle + drop shadow + clip mask!
        if stroke.isNote {
            return compileStickyNote(stroke, refSize: refSize)
        }

        // 5. Ink Strokes (Ballpoint, Fountain, Brush, Highlighter, Tape, Crayon, Shapes, Closed Fragments)
        guard !stroke.samples.isEmpty else { return nil }
        return compileInkStroke(stroke, aspect: aspect, refSize: refSize, isLive: isLive)
    }

    // MARK: - Table Compilation

    private static func compileTable(_ stroke: InkStroke, table: TableData,
                                     refSize: CGSize) -> MetalCompiledStroke? {
        guard table.rowCount >= 1, table.columnCount >= 1,
              let xMinN = table.columnPositions.first, let xMaxN = table.columnPositions.last,
              let yMinN = table.rowPositions.first, let yMaxN = table.rowPositions.last else {
            return nil
        }
        let xMin = xMinN * refSize.width
        let xMax = xMaxN * refSize.width
        let yMin = yMinN * refSize.height
        let yMax = yMaxN * refSize.height
        let width = max(0.5, refSize.width * CGFloat(max(TableGeometry.minWidthMM, stroke.appearance.widthMM)) / 148.0)
        let radius = Float(width * 0.5)
        let rgba8 = MetalColorPack.packRGBA8(PenPalette.color(stroke.appearance.color))
        let outerRect = CGRect(x: xMin, y: yMin, width: xMax - xMin, height: yMax - yMin)
        guard outerRect.width > 0.2, outerRect.height > 0.2 else { return nil }
        let cornerR = TableGeometry.outerCornerRadius(for: table, in: CGRect(origin: .zero, size: refSize))

        var capsules: [MetalCapsuleInstance] = []
        capsules.reserveCapacity((table.rowCount + table.columnCount + 2) + 32)

        @inline(__always) func addSeg(_ a: CGPoint, _ b: CGPoint) {
            capsules.append(MetalCapsuleInstance(
                p0: SIMD2<Float>(Float(a.x), Float(a.y)),
                p1: SIMD2<Float>(Float(b.x), Float(b.y)),
                r0: radius, r1: radius,
                arcStart: 0, arcEnd: 0, dashPeriod: 0, dashOn: 0, rgba8: rgba8
            ))
        }

        // Outer rounded rectangle border
        if cornerR > 0.2 {
            let r = cornerR
            addSeg(CGPoint(x: xMin + r, y: yMin), CGPoint(x: xMax - r, y: yMin))
            addSeg(CGPoint(x: xMax, y: yMin + r), CGPoint(x: xMax, y: yMax - r))
            addSeg(CGPoint(x: xMax - r, y: yMax), CGPoint(x: xMin + r, y: yMax))
            addSeg(CGPoint(x: xMin, y: yMax - r), CGPoint(x: xMin, y: yMin + r))
            let corners: [(CGPoint, CGFloat, CGFloat)] = [
                (CGPoint(x: xMax - r, y: yMin + r), -.pi / 2, 0),
                (CGPoint(x: xMax - r, y: yMax - r), 0, .pi / 2),
                (CGPoint(x: xMin + r, y: yMax - r), .pi / 2, .pi),
                (CGPoint(x: xMin + r, y: yMin + r), .pi, 1.5 * .pi)
            ]
            let steps = 6
            for (center, startA, endA) in corners {
                var prev = CGPoint(x: center.x + r * cos(startA), y: center.y + r * sin(startA))
                for s in 1...steps {
                    let a = startA + (endA - startA) * CGFloat(s) / CGFloat(steps)
                    let next = CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
                    addSeg(prev, next)
                    prev = next
                }
            }
        } else {
            addSeg(CGPoint(x: xMin, y: yMin), CGPoint(x: xMax, y: yMin))
            addSeg(CGPoint(x: xMax, y: yMin), CGPoint(x: xMax, y: yMax))
            addSeg(CGPoint(x: xMax, y: yMax), CGPoint(x: xMin, y: yMax))
            addSeg(CGPoint(x: xMin, y: yMax), CGPoint(x: xMin, y: yMin))
        }

        // Interior horizontal & vertical grid lines
        if table.rowCount > 1 {
            for r in 1..<table.rowCount {
                let y = table.rowPositions[r] * refSize.height
                addSeg(CGPoint(x: xMin, y: y), CGPoint(x: xMax, y: y))
            }
        }
        if table.columnCount > 1 {
            for c in 1..<table.columnCount {
                let x = table.columnPositions[c] * refSize.width
                addSeg(CGPoint(x: x, y: yMin), CGPoint(x: x, y: yMax))
            }
        }

        let pad = width + 2
        return MetalCompiledStroke(
            sourceID: stroke.id,
            layer: 1,
            noteParent: stroke.noteParent,
            isTable: true,
            bounds: outerRect.insetBy(dx: -pad, dy: -pad),
            capsules: capsules
        )
    }

    // MARK: - Image Compilation

    private static func compileImage(_ stroke: InkStroke, refSize: CGSize) -> MetalCompiledStroke? {
        guard let assetID = stroke.imageAssetID else { return nil }
        let normCorners = ImageGeometry.corners(of: stroke)
        guard normCorners.count == 4 else { return nil }
        let c = normCorners.map {
            SIMD2<Float>(Float($0.x * refSize.width), Float($0.y * refSize.height))
        }
        // corners order: [TL, TR, BR, BL]
        let tl = c[0], tr = c[1], br = c[2], bl = c[3]
        // Note: CGContext draws image with Y flipped -> UV (0,0) is top-left, (1,1) is bottom-right!
        let quad: [MetalTexturedVertex] = [
            MetalTexturedVertex(position: tl, uv: SIMD2<Float>(0, 0)),
            MetalTexturedVertex(position: tr, uv: SIMD2<Float>(1, 0)),
            MetalTexturedVertex(position: bl, uv: SIMD2<Float>(0, 1)),
            MetalTexturedVertex(position: bl, uv: SIMD2<Float>(0, 1)),
            MetalTexturedVertex(position: tr, uv: SIMD2<Float>(1, 0)),
            MetalTexturedVertex(position: br, uv: SIMD2<Float>(1, 1))
        ]
        var minX = Float.greatestFiniteMagnitude, maxX = -Float.greatestFiniteMagnitude
        var minY = Float.greatestFiniteMagnitude, maxY = -Float.greatestFiniteMagnitude
        for pt in c {
            minX = min(minX, pt.x); maxX = max(maxX, pt.x)
            minY = min(minY, pt.y); maxY = max(maxY, pt.y)
        }
        let bounds = CGRect(x: CGFloat(minX), y: CGFloat(minY),
                            width: CGFloat(maxX - minX), height: CGFloat(maxY - minY))
        return MetalCompiledStroke(
            sourceID: stroke.id,
            layer: stroke.isLocked ? -1 : 1,
            noteParent: stroke.noteParent,
            isImage: true,
            bounds: bounds.insetBy(dx: -2, dy: -2),
            imageQuad: quad,
            imageAssetID: assetID,
            imageCropRect: stroke.imageCropRect
        )
    }

    // MARK: - Text Box Compilation

    private static func compileTextBox(_ stroke: InkStroke, refSize: CGSize) -> MetalCompiledStroke? {
        let refFrame = CGRect(origin: .zero, size: refSize)
        let boxT = TextBoxGeometry.boxTransform(of: stroke, in: refFrame)
        guard boxT.width > 0.5, boxT.height > 0.5 else { return nil }
        let pad: CGFloat = 14
        let halfW = boxT.width * 0.5 + pad
        let halfH = boxT.height * 0.5 + pad
        let cx = boxT.center.x
        let cy = boxT.center.y
        let cosR = cos(boxT.angle)
        let sinR = sin(boxT.angle)

        func rotLocal(_ dx: CGFloat, _ dy: CGFloat) -> SIMD2<Float> {
            return SIMD2<Float>(Float(cx + dx * cosR - dy * sinR),
                                Float(cy + dx * sinR + dy * cosR))
        }

        let tl = rotLocal(-halfW, -halfH)
        let tr = rotLocal(halfW, -halfH)
        let br = rotLocal(halfW, halfH)
        let bl = rotLocal(-halfW, halfH)
        let quad: [MetalTexturedVertex] = [
            MetalTexturedVertex(position: tl, uv: SIMD2<Float>(0, 0)),
            MetalTexturedVertex(position: tr, uv: SIMD2<Float>(1, 0)),
            MetalTexturedVertex(position: bl, uv: SIMD2<Float>(0, 1)),
            MetalTexturedVertex(position: bl, uv: SIMD2<Float>(0, 1)),
            MetalTexturedVertex(position: tr, uv: SIMD2<Float>(1, 0)),
            MetalTexturedVertex(position: br, uv: SIMD2<Float>(1, 1))
        ]
        var minX = Float.greatestFiniteMagnitude, maxX = -Float.greatestFiniteMagnitude
        var minY = Float.greatestFiniteMagnitude, maxY = -Float.greatestFiniteMagnitude
        for p in [tl, tr, br, bl] {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let bounds = CGRect(x: CGFloat(minX), y: CGFloat(minY),
                            width: CGFloat(maxX - minX), height: CGFloat(maxY - minY))
        return MetalCompiledStroke(
            sourceID: stroke.id,
            layer: 1,
            noteParent: stroke.noteParent,
            isText: true,
            bounds: bounds,
            textSourceStroke: stroke,
            textQuad: quad,
            textPixelReferenceSize: CGSize(width: halfW * 2, height: halfH * 2)
        )
    }

    // MARK: - Sticky Note Compilation (100% Parity with Design/Notizzettel-Regeln.md)

    private static func compileStickyNote(_ stroke: InkStroke, refSize: CGSize) -> MetalCompiledStroke? {
        let normRect = StickyNoteGeometry.rect(stroke)
        guard normRect.width > 1e-5, normRect.height > 1e-5 else { return nil }
        let rect = CGRect(x: normRect.minX * refSize.width, y: normRect.minY * refSize.height,
                          width: normRect.width * refSize.width, height: normRect.height * refSize.height)
        let baseColor = PenPalette.color(stroke.appearance.color)
        let collapsed = stroke.noteCollapsed
        let r = StickyNoteGeometry.cornerRadius(in: rect, collapsed: collapsed, frameWidth: refSize.width)
        let fold = StickyNoteGeometry.foldSize(in: rect, collapsed: collapsed, frameWidth: refSize.width)

        // Build unfolded/collapsed note body polygon (continuous paper sheet with rounded corners,
        // matching V52 rule: full bottom-right sheet with dark fold triangle overlay + soft shadow).
        let outline = roundedRectPolygon(in: rect, cornerRadius: r)
        guard outline.count >= 3 else { return nil }

        // Darker shade for the bottom-right fold triangle & collapsed border
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alp: CGFloat = 1
        let foldColor: UIColor
        if baseColor.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alp) {
            foldColor = UIColor(hue: hue, saturation: min(1, sat * 1.18),
                                brightness: max(0, bri * 0.80), alpha: 1.0)
        } else {
            foldColor = UIColor(white: 0.72, alpha: 1.0)
        }

        let bodyRGBA = MetalColorPack.packRGBA8(baseColor, alphaMultiplier: 1.0)
        let foldRGBA = MetalColorPack.packRGBA8(foldColor, alphaMultiplier: 1.0)
        let shadowRGBA = MetalColorPack.packRGBA8(r: 0, g: 0, b: 0, a: 0.14)
        let foldShadowRGBA = MetalColorPack.packRGBA8(r: 0, g: 0, b: 0, a: 0.18)

        var shadowTris: [MetalSolidVertex] = []
        let shadowOffset = SIMD2<Float>(0, collapsed ? 1.4 : 2.2)
        appendConvexFan(outline, rgba8: shadowRGBA, offset: shadowOffset, to: &shadowTris)

        var solidTris: [MetalSolidVertex] = []
        appendConvexFan(outline, rgba8: bodyRGBA, to: &solidTris)

        // Subtle fold shadow & darker inward fold triangle (V51/V52 orientation)
        let triPts = StickyNoteGeometry.foldTriangle(in: rect, size: fold)
        if triPts.count == 3 {
            let sOff = SIMD2<Float>(-0.9, 1.1)
            for p in triPts {
                solidTris.append(MetalSolidVertex(
                    position: SIMD2<Float>(Float(p.x), Float(p.y)) + sOff,
                    rgba8: foldShadowRGBA
                ))
            }
            for p in triPts {
                solidTris.append(MetalSolidVertex(
                    position: SIMD2<Float>(Float(p.x), Float(p.y)),
                    rgba8: foldRGBA
                ))
            }
        }

        // Border stroke: subtle on unfolded note, bolder on collapsed icon (sparing the fold triangle)
        var capsules: [MetalCapsuleInstance] = []
        let borderW: Float = collapsed ? 1.55 : 0.75
        let borderRGBA = collapsed
            ? MetalColorPack.packRGBA8(foldColor, alphaMultiplier: 0.92)
            : MetalColorPack.packRGBA8(foldColor, alphaMultiplier: 0.45)
        for i in outline.indices {
            let a = outline[i]
            let b = outline[(i + 1) % outline.count]
            capsules.append(MetalCapsuleInstance(
                p0: SIMD2<Float>(Float(a.x), Float(a.y)),
                p1: SIMD2<Float>(Float(b.x), Float(b.y)),
                r0: borderW * 0.5, r1: borderW * 0.5,
                arcStart: 0, arcEnd: 0, dashPeriod: 0, dashOn: 0,
                rgba8: borderRGBA
            ))
        }

        // Clip mask positions (triangle fan for Bit-7 GPU stencil clipping of note children)
        var clipPositions: [SIMD2<Float>] = []
        if !collapsed {
            let center = SIMD2<Float>(Float(rect.midX), Float(rect.midY))
            clipPositions.reserveCapacity(outline.count * 3)
            for i in outline.indices {
                let a = outline[i]
                let b = outline[(i + 1) % outline.count]
                clipPositions.append(center)
                clipPositions.append(SIMD2<Float>(Float(a.x), Float(a.y)))
                clipPositions.append(SIMD2<Float>(Float(b.x), Float(b.y)))
            }
        }

        return MetalCompiledStroke(
            sourceID: stroke.id,
            layer: 1,
            noteParent: nil,
            isNote: true,
            noteCollapsed: collapsed,
            bounds: rect.insetBy(dx: -6, dy: -6),
            shadowTriangles: shadowTris,
            solidTriangles: solidTris,
            capsules: capsules,
            noteClipPositions: clipPositions
        )
    }

    // MARK: - Ink Stroke Compilation (All Pens, Highlighter, Tape, Crayon, Shapes, Arrows)

    private static func compileInkStroke(
        _ stroke: InkStroke,
        aspect: CGFloat,
        refSize: CGSize,
        isLive: Bool
    ) -> MetalCompiledStroke? {
        let appearance = stroke.appearance
        let color = PenPalette.color(appearance.color)
        let layer = stroke.tool == .highlighter ? 0 : 1
        let mm = max(0.1, appearance.widthMM)
        let width = max(0.05, CGFloat(mm / 148.0) * refSize.width)
        let alpha: CGFloat = stroke.tool == .highlighter ? CGFloat(appearance.markerOpacity) : 1.0
        let isHighlighter = stroke.tool == .highlighter

        // Sample selection matching `NotebookView.renderInk` & `VectorStrokeCache` at 100% quality.
        let step = max(1, stroke.samples.count / 700)
        var sourceIndices = Array(stride(from: 0, to: stroke.samples.count, by: step))
        if let last = stroke.samples.indices.last, sourceIndices.last != last {
            sourceIndices.append(last)
        }
        var rawPoints = sourceIndices.map { index -> CGPoint in
            let s = stroke.samples[index]
            return CGPoint(x: CGFloat(s.x) * refSize.width, y: CGFloat(s.y) * refSize.height)
        }

        // Straight tape tail stabilization
        if stroke.tool == .tape && appearance.straightTape && rawPoints.count > 4 {
            let count = min(9, rawPoints.count - 1)
            let tail = rawPoints.suffix(count)
            let avgX = tail.reduce(CGFloat(0)) { $0 + $1.x } / CGFloat(count)
            let avgY = tail.reduce(CGFloat(0)) { $0 + $1.y } / CGFloat(count)
            rawPoints[rawPoints.count - 1] = CGPoint(x: avgX, y: avgY)
        }

        let points: [CGPoint]
        if appearance.straightTape && stroke.tool == .tape && rawPoints.count > 1 {
            points = [rawPoints[0], rawPoints[rawPoints.count - 1]]
        } else if stroke.shape == nil && !stroke.wasPrecisionClipped &&
                    stroke.tool != .highlighter && stroke.tool != .tape &&
                    stroke.tool != .pencil {
            points = smoothReferencePoints(rawPoints)
        } else {
            points = rawPoints
        }
        guard let first = points.first else { return nil }

        // A. Option-A Metal GPU Vector Crayon (`.pencil`)
        if stroke.tool == .pencil && !stroke.isClosedFragment {
            return compileCrayon(
                stroke: stroke, points: points, sourceIndices: sourceIndices,
                baseWidth: width, color: color
            )
        }

        // B. Single-point tap marks
        if points.count == 1 {
            return compileSinglePoint(
                stroke: stroke, first: first, width: width, color: color,
                alpha: alpha, layer: layer, isHighlighter: isHighlighter
            )
        }

        // C. Tape ribbon (opaque with soft drop shadow, OR stencil-protected translucent when revealed)
        if stroke.tool == .tape {
            let rolls: [CGFloat] = sourceIndices.map { source in
                appearance.reactToRotation ? -CGFloat(stroke.samples[source].roll) : 0
            }
            let tapePoints = appearance.straightTape && rawPoints.count > 1
                ? [rawPoints[0], rawPoints[rawPoints.count - 1]]
                : rawPoints
            let tapeRolls: [CGFloat]
            if appearance.straightTape && tapePoints.count > 1 {
                let angle = atan2(tapePoints[1].y - tapePoints[0].y, tapePoints[1].x - tapePoints[0].x)
                tapeRolls = [angle, angle]
            } else {
                tapeRolls = TapeNib.stabilizedRolls(rolls)
            }
            let polygons = TapeNib.sweptPolygons(points: tapePoints, height: max(8, width), rolls: tapeRolls)
            var shadowTris: [MetalSolidVertex] = []
            var solidTris: [MetalSolidVertex] = []
            var stencilTris: [MetalSolidVertex] = []
            if stroke.tapeRevealed {
                let rgba = MetalColorPack.packRGBA8(color, alphaMultiplier: 0.38)
                for poly in polygons { appendConvexFan(poly, rgba8: rgba, to: &stencilTris) }
            } else {
                let shadowRGBA = MetalColorPack.packRGBA8(r: 0.5, g: 0.5, b: 0.5, a: 0.22)
                let fillRGBA = MetalColorPack.packRGBA8(color, alphaMultiplier: 1.0)
                let shadowOff = SIMD2<Float>(0, 1.5)
                // V116: Shadow as ONE non-overlapping ribbon (quad strip + end caps)
                // so overlapping translucent hull fans no longer show oval steps.
                // Fill stays opaque hull fans (overlap invisible at alpha 1).
                appendTapeRibbonTriangles(outlines: polygons, offset: shadowOff,
                                          rgba8: shadowRGBA, to: &shadowTris)
                for poly in polygons {
                    appendConvexFan(poly, rgba8: fillRGBA, to: &solidTris)
                }
            }
            let bounds = polygonsBounds(polygons).insetBy(dx: -4, dy: -4)
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: layer, noteParent: stroke.noteParent,
                bounds: bounds, shadowTriangles: shadowTris,
                solidTriangles: solidTris, stencilTriangles: stencilTris
            )
        }

        // D. Closed precision-erased fragment (fill + outline)
        if stroke.isClosedFragment {
            let (fillFan, fillBounds, fillRGBA) = buildPolygonFillFan(
                points: points, color: color, fillOpacity: appearance.fillOpacity
            )
            var capsules: [MetalCapsuleInstance] = []
            let shouldOutline = !(appearance.hideOutline && appearance.fillOpacity > 0.001)
            if shouldOutline {
                let rgba = MetalColorPack.packRGBA8(color, alphaMultiplier: alpha)
                let r = Float(width * 0.5)
                var closed = points
                if let f = points.first, let l = points.last, hypot(l.x - f.x, l.y - f.y) > 0.1 {
                    closed.append(f)
                }
                appendPolylineCapsules(closed, radius: r, dashPeriod: 0, dashOn: 0, rgba8: rgba, to: &capsules)
            }
            let pad = max(2.5, width * 0.65 + 1.5)
            let baseBounds = pointsBounds(points).insetBy(dx: -pad, dy: -pad)
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: layer, noteParent: stroke.noteParent,
                bounds: baseBounds, fillFanPositions: fillFan, fillBounds: fillBounds,
                fillRGBA8: fillRGBA, capsules: capsules
            )
        }

        // E. Rounded Highlighter (`MarkerNib` swept convex hulls -> 4x MSAA Stencil-Protected!)
        if isHighlighter && appearance.kind == "rounded" {
            let rolls: [CGFloat]
            if stroke.shape?.kind == .line, let last = points.last {
                let direction = atan2(last.y - first.y, last.x - first.x)
                rolls = Array(repeating: direction + .pi / 2, count: points.count)
            } else {
                rolls = sourceIndices.map { index in
                    (appearance.reactToRotation ? -CGFloat(stroke.samples[index].roll) : 0) + .pi / 2
                }
            }
            let polygons = MarkerNib.sweptPolygons(points: points, inkWidth: width, rolls: rolls)
            let rgba = MetalColorPack.packRGBA8(color, alphaMultiplier: alpha)
            var stencilTris: [MetalSolidVertex] = []
            for poly in polygons { appendConvexFan(poly, rgba8: rgba, to: &stencilTris) }
            let bounds = polygonsBounds(polygons).insetBy(dx: -3, dy: -3)
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: layer, noteParent: stroke.noteParent,
                bounds: bounds, stencilTriangles: stencilTris
            )
        }

        // F. Fountain Pen (V115: Analytical calligraphic ellipse-support ribbon — ~8x fewer vertices,
        //    zero self-overlap overdraw, mathematically smoother than 24-gon hulls, 100% live/commit parity!)
        // V116: Densified with Catmull-Rom so ribbons follow curves without 0.5 mm gaps.
        let hideOutline = appearance.hideOutline && appearance.fillOpacity > 0.001 && stroke.isClosedGeometricShape
        if stroke.tool == .fineliner && appearance.kind == "fountain" && !hideOutline {
            let mappedSamples = sourceIndices.map { stroke.samples[$0] }
            let forces = FountainNib.resolvedForces(
                samples: mappedSamples,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect
            )
            let rolls = mappedSamples.map { -CGFloat($0.roll) }
            let dense = densifyNibPoints(points, forces: forces, rolls: rolls)
            let rgba = MetalColorPack.packRGBA8(color, alphaMultiplier: 1.0)
            let (solidTris, ribbonBounds) = buildFountainRibbon(
                points: dense.points, forces: dense.forces, rolls: dense.rolls, baseWidth: width,
                pressure: appearance.pressure, rounding: appearance.rounding,
                sharpness: appearance.sharpness, rotates: appearance.fountainRotation,
                taperStart: true, taperEnd: true, rgba8: rgba
            )
            let (fillFan, fillBounds, fillRGBA) = buildOptionalShapeFillFan(
                stroke: stroke, points: points, color: color
            )
            var bounds = ribbonBounds.isNull ? pointsBounds(points).insetBy(dx: -width, dy: -width) : ribbonBounds.insetBy(dx: -2, dy: -2)
            if !fillBounds.isNull { bounds = bounds.union(fillBounds) }
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: layer, noteParent: stroke.noteParent,
                bounds: bounds, fillFanPositions: fillFan, fillBounds: fillBounds,
                fillRGBA8: fillRGBA, solidTriangles: solidTris
            )
        }

        // G. Brush Pen (V115: Exact outer circle-tangent ribbon — ~8x fewer vertices & 0 overdraw!)
        // V116: Densified + tapered start/end so the first sample never pops thick.
        if stroke.tool == .fineliner && appearance.kind == "brush" && !hideOutline {
            let brushSamples = sourceIndices.map { stroke.samples[$0] }
            let widths = BrushNib.strokeWidths(
                points: points, samples: brushSamples, baseWidth: width,
                pageWidth: refSize.width, sensitivity: appearance.pressure,
                initialForce: 0,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect
            )
            let denseW = densifyNibWidths(points, widths: widths)
            let rgba = MetalColorPack.packRGBA8(color, alphaMultiplier: 1.0)
            let (solidTris, ribbonBounds) = buildBrushRibbon(
                points: denseW.points, widths: denseW.widths, rgba8: rgba
            )
            let (fillFan, fillBounds, fillRGBA) = buildOptionalShapeFillFan(
                stroke: stroke, points: points, color: color
            )
            var bounds = ribbonBounds.isNull ? pointsBounds(points).insetBy(dx: -width, dy: -width) : ribbonBounds.insetBy(dx: -2, dy: -2)
            if !fillBounds.isNull { bounds = bounds.union(fillBounds) }
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: layer, noteParent: stroke.noteParent,
                bounds: bounds, fillFanPositions: fillFan, fillBounds: fillBounds,
                fillRGBA8: fillRGBA, solidTriangles: solidTris
            )
        }

        // H. Ballpoint, Round Highlighter, Geometric Shapes, Dashed/Dotted, and Hidden-Outline Fills
        var curvePoints: [CGPoint] = [first]
        curvePoints.reserveCapacity(points.count)
        for point in points.dropFirst().dropLast() {
            if let prev = curvePoints.last, hypot(point.x - prev.x, point.y - prev.y) >= 0.15 {
                curvePoints.append(point)
            }
        }
        if let last = points.last {
            if let prev = curvePoints.last, hypot(last.x - prev.x, last.y - prev.y) >= 0.15 {
                curvePoints.append(last)
            } else if curvePoints.count > 1 {
                curvePoints[curvePoints.count - 1] = last
            }
        }

        if curvePoints.count == 1 {
            return compileSinglePoint(
                stroke: stroke, first: curvePoints[0], width: width, color: color,
                alpha: alpha, layer: layer, isHighlighter: isHighlighter
            )
        }

        // Subdivide Catmull-Rom spline with backward-hairpin cusp guard for freehand strokes
        // so curved letters stay silky smooth even at 1000% zoom!
        let densePoints: [CGPoint]
        if let shape = stroke.shape, shape.hasArrowheads,
           (shape.startArrowhead == .filled || shape.endArrowhead == .filled) {
            let trimmed = DynamicCurveGeometry.trimmedStrokePoints(
                curvePoints, lineWidth: width,
                startStyle: shape.startArrowhead, endStyle: shape.endArrowhead
            )
            densePoints = trimmed.count >= 2 ? trimmed : curvePoints
        } else if stroke.shape != nil || stroke.wasShapeFragment {
            densePoints = curvePoints
        } else {
            densePoints = subdivideCatmullRom(curvePoints)
        }

        let (fillFan, fillBounds, fillRGBA) = buildOptionalShapeFillFan(
            stroke: stroke, points: curvePoints, color: color
        )

        var capsules: [MetalCapsuleInstance] = []
        var stencilTris: [MetalSolidVertex] = []
        var solidTris: [MetalSolidVertex] = []

        let shouldDrawOutline = !(appearance.hideOutline && stroke.isClosedGeometricShape)
        if shouldDrawOutline {
            let rgba = MetalColorPack.packRGBA8(color, alphaMultiplier: alpha)
            if isHighlighter {
                // Round Highlighter -> 4x MSAA Stencil-Protected round-capped segments
                // (zero double-alpha seam at joins or self-crossings!).
                appendRoundStencilStroke(densePoints, radius: width * 0.5, rgba8: rgba, to: &stencilTris)
            } else if stroke.shape != nil && appearance.pattern == .solid {
                // V116: Solid Draw-Shape outlines via stencil (no double-alpha
                // circles at joints during translucent 0.25/0.50 live preview).
                appendRoundStencilStroke(densePoints, radius: width * 0.5, rgba8: rgba, to: &stencilTris)
            } else {
                // Ballpoint / Shapes / Dashed / Dotted -> Analytical SDF Capsules!
                let dashPeriod: Float
                let dashOn: Float
                if appearance.pattern == .dashed {
                    dashOn = Float(width * 3.0)
                    dashPeriod = Float(width * 5.0)
                } else if appearance.pattern == .dotted {
                    dashOn = 0.001
                    dashPeriod = Float(width * 2.4)
                } else {
                    dashPeriod = 0
                    dashOn = 0
                }
                appendPolylineCapsules(
                    densePoints,
                    radius: Float(width * 0.5),
                    dashPeriod: dashPeriod,
                    dashOn: dashOn,
                    rgba8: rgba,
                    to: &capsules
                )
            }
        }

        // Arrowheads (100% parity with `DynamicCurveGeometry.drawArrowheads`)
        let hasArrows = (stroke.shape?.hasArrowheads == true) && curvePoints.count >= 2
        if hasArrows, let shape = stroke.shape {
            appendArrowheads(
                points: curvePoints,
                lineWidth: width,
                rgba8: MetalColorPack.packRGBA8(color, alphaMultiplier: alpha),
                startStyle: shape.startArrowhead,
                endStyle: shape.endArrowhead,
                capsules: &capsules,
                triangles: &solidTris
            )
        }

        let pad = max(2.5, width * 0.65 + (hasArrows ? max(16.0, width * 5.0) : 1.5))
        var bounds = pointsBounds(densePoints).insetBy(dx: -pad, dy: -pad)
        if !fillBounds.isNull {
            bounds = bounds.isNull ? fillBounds : bounds.union(fillBounds)
        }
        guard !bounds.isNull else { return nil }

        return MetalCompiledStroke(
            sourceID: stroke.id,
            layer: layer,
            noteParent: stroke.noteParent,
            bounds: bounds,
            fillFanPositions: fillFan,
            fillBounds: fillBounds,
            fillRGBA8: fillRGBA,
            solidTriangles: solidTris,
            stencilTriangles: stencilTris,
            capsules: capsules
        )
    }

    // MARK: - Option-A Metal GPU Vector Crayon Tessellation

    private static func compileCrayon(
        stroke: InkStroke,
        points: [CGPoint],
        sourceIndices: [Int],
        baseWidth: CGFloat,
        color: UIColor
    ) -> MetalCompiledStroke? {
        let appearance = stroke.appearance
        let rgba8 = MetalColorPack.packRGBA8(color, alphaMultiplier: 1.0)
        // Deterministic per-stroke grain phase derived from stroke UUID so identical strokes
        // always render with the exact same wax grain pattern.
        let uuidBytes = stroke.id.uuid
        let seedInt = UInt32(uuidBytes.0) ^ (UInt32(uuidBytes.1) << 8) ^ (UInt32(uuidBytes.2) << 16)
        let strokeSeed = Float(seedInt % 1024) / 64.0

        func sampleMetrics(at idx: Int) -> (radius: CGFloat, strength: Float, tilt: Float) {
            let srcIdx = sourceIndices.indices.contains(idx) ? sourceIndices[idx] : 0
            let s = stroke.samples[min(max(0, srcIdx), stroke.samples.count - 1)]
            let rawForce = CGFloat(s.force)
            let effForce = appearance.pencilPressure
                ? (rawForce > 0.0001 ? rawForce : 0.24)
                : 0.60
            let strength = PencilGrain.pressureStrength(
                force: effForce, pressureEnabled: appearance.pencilPressure
            )
            let rawAlt = max(0.18, min(.pi / 2, CGFloat(s.altitude)))
            let alt = appearance.pencilTilt ? rawAlt : (.pi / 2)
            let tilt = PencilGrain.tiltAmount(altitude: alt, tiltEnabled: appearance.pencilTilt)
            // V117 (#9): slightly tighter spread — the wax body stays on the stroke instead of
            // spraying particles a further millimetre outward on every tilt.
            let widthMul = (0.90 + 0.28 * sqrt(strength)) * (1.0 + tilt * 1.12)
            let radius = max(0.75, baseWidth * 0.5 * widthMul)
            return (radius, Float(strength), Float(tilt))
        }

        var verts: [MetalCrayonVertex] = []
        var maxR: CGFloat = 1

        if points.count == 1 {
            let m = sampleMetrics(at: 0)
            maxR = m.radius
            let cx = Float(points[0].x)
            let cy = Float(points[0].y)
            let r = Float(m.radius)
            let center = MetalCrayonVertex(
                position: SIMD2<Float>(cx, cy), across: 0,
                strength: m.strength, tilt: m.tilt, seed: strokeSeed, rgba8: rgba8
            )
            let segs = 16
            verts.reserveCapacity(segs * 3)
            for i in 0..<segs {
                let a0 = Float(i) * (2.0 * .pi / Float(segs))
                let a1 = Float(i + 1) * (2.0 * .pi / Float(segs))
                verts.append(center)
                verts.append(MetalCrayonVertex(
                    position: SIMD2<Float>(cx + cos(a0) * r, cy + sin(a0) * r),
                    across: 1.0, strength: m.strength, tilt: m.tilt, seed: strokeSeed, rgba8: rgba8
                ))
                verts.append(MetalCrayonVertex(
                    position: SIMD2<Float>(cx + cos(a1) * r, cy + sin(a1) * r),
                    across: 1.0, strength: m.strength, tilt: m.tilt, seed: strokeSeed, rgba8: rgba8
                ))
            }
            let pad = maxR + 2
            let bounds = CGRect(x: points[0].x - pad, y: points[0].y - pad,
                                width: pad * 2, height: pad * 2)
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: 1, noteParent: stroke.noteParent,
                bounds: bounds, crayonVertices: verts
            )
        }

        // Compute smoothed per-point tangents and ribbon edges
        let n = points.count
        var radii = [CGFloat](repeating: 1, count: n)
        var strengths = [Float](repeating: 0.5, count: n)
        var tilts = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let m = sampleMetrics(at: i)
            radii[i] = m.radius
            strengths[i] = m.strength
            tilts[i] = m.tilt
            if m.radius > maxR { maxR = m.radius }
        }

        var leftPts = [SIMD2<Float>](repeating: .zero, count: n)
        var rightPts = [SIMD2<Float>](repeating: .zero, count: n)
        var normals = [SIMD2<Float>](repeating: SIMD2<Float>(0, 1), count: n)

        for i in 0..<n {
            let prev = points[max(0, i - 1)]
            let next = points[min(n - 1, i + 1)]
            let dx = Float(next.x - prev.x)
            let dy = Float(next.y - prev.y)
            let len = hypot(dx, dy)
            let nx: Float
            let ny: Float
            if len > 1e-4 {
                nx = -dy / len
                ny = dx / len
            } else if i > 0 {
                nx = normals[i - 1].x
                ny = normals[i - 1].y
            } else {
                nx = 0; ny = 1
            }
            normals[i] = SIMD2<Float>(nx, ny)
            let p = SIMD2<Float>(Float(points[i].x), Float(points[i].y))
            let r = Float(radii[i])
            leftPts[i] = p + SIMD2<Float>(nx * r, ny * r)
            rightPts[i] = p - SIMD2<Float>(nx * r, ny * r)
        }

        verts.reserveCapacity(max(32, (n - 1) * 12 + 48))

        // Build centerline-split ribbon (left edge -> center -> right edge) so `abs(across)`
        // interpolates linearly from 1 -> 0 -> 1 without canceling out across the quad!
        for i in 0..<(n - 1) {
            let c0 = MetalCrayonVertex(
                position: SIMD2<Float>(Float(points[i].x), Float(points[i].y)),
                across: 0, strength: strengths[i], tilt: tilts[i], seed: strokeSeed, rgba8: rgba8
            )
            let c1 = MetalCrayonVertex(
                position: SIMD2<Float>(Float(points[i + 1].x), Float(points[i + 1].y)),
                across: 0, strength: strengths[i + 1], tilt: tilts[i + 1], seed: strokeSeed, rgba8: rgba8
            )
            let l0 = MetalCrayonVertex(
                position: leftPts[i], across: 1.0,
                strength: strengths[i], tilt: tilts[i], seed: strokeSeed, rgba8: rgba8
            )
            let l1 = MetalCrayonVertex(
                position: leftPts[i + 1], across: 1.0,
                strength: strengths[i + 1], tilt: tilts[i + 1], seed: strokeSeed, rgba8: rgba8
            )
            let r0 = MetalCrayonVertex(
                position: rightPts[i], across: -1.0,
                strength: strengths[i], tilt: tilts[i], seed: strokeSeed, rgba8: rgba8
            )
            let r1 = MetalCrayonVertex(
                position: rightPts[i + 1], across: -1.0,
                strength: strengths[i + 1], tilt: tilts[i + 1], seed: strokeSeed, rgba8: rgba8
            )
            // Left half quad
            verts.append(c0); verts.append(l0); verts.append(c1)
            verts.append(c1); verts.append(l0); verts.append(l1)
            // Right half quad
            verts.append(c0); verts.append(c1); verts.append(r0)
            verts.append(c1); verts.append(r1); verts.append(r0)
        }

        // Semicircular start & end caps
        // V117 (#9): A crayon tip is slightly WIDER than the wax ribbon (the lead spreads a
        // little at touch-down / lift-off) and its rim must not sit exactly on `across == 1`
        // (that value is discarded by the shader, which is why the ends looked cut off).
        func appendCap(at index: Int, outwardDir: SIMD2<Float>) {
            let p = SIMD2<Float>(Float(points[index].x), Float(points[index].y))
            let r = Float(radii[index]) * 1.06
            let rimAcross: Float = 0.90
            let baseAngle = atan2(outwardDir.y, outwardDir.x) - Float.pi * 0.5
            let center = MetalCrayonVertex(
                position: p, across: 0,
                strength: strengths[index], tilt: tilts[index], seed: strokeSeed, rgba8: rgba8
            )
            let capSteps = 8
            for s in 0..<capSteps {
                let a0 = baseAngle + Float(s) * Float.pi / Float(capSteps)
                let a1 = baseAngle + Float(s + 1) * Float.pi / Float(capSteps)
                verts.append(center)
                verts.append(MetalCrayonVertex(
                    position: p + SIMD2<Float>(cos(a0) * r, sin(a0) * r),
                    across: rimAcross, strength: strengths[index], tilt: tilts[index], seed: strokeSeed, rgba8: rgba8
                ))
                verts.append(MetalCrayonVertex(
                    position: p + SIMD2<Float>(cos(a1) * r, sin(a1) * r),
                    across: rimAcross, strength: strengths[index], tilt: tilts[index], seed: strokeSeed, rgba8: rgba8
                ))
            }
        }
        let dStart = SIMD2<Float>(Float(points[0].x - points[1].x), Float(points[0].y - points[1].y))
        if simd_length(dStart) > 1e-4 { appendCap(at: 0, outwardDir: simd_normalize(dStart)) }
        let dEnd = SIMD2<Float>(Float(points[n - 1].x - points[n - 2].x), Float(points[n - 1].y - points[n - 2].y))
        if simd_length(dEnd) > 1e-4 { appendCap(at: n - 1, outwardDir: simd_normalize(dEnd)) }

        let bounds = pointsBounds(points).insetBy(dx: -(maxR + 3), dy: -(maxR + 3))
        return MetalCompiledStroke(
            sourceID: stroke.id, layer: 1, noteParent: stroke.noteParent,
            bounds: bounds, crayonVertices: verts
        )
    }

    // MARK: - Single-Point Tap Compilation

    private static func compileSinglePoint(
        stroke: InkStroke,
        first: CGPoint,
        width: CGFloat,
        color: UIColor,
        alpha: CGFloat,
        layer: Int,
        isHighlighter: Bool
    ) -> MetalCompiledStroke {
        let appearance = stroke.appearance
        let diameter: CGFloat
        if stroke.tool == .tape {
            diameter = max(7, width)
        } else if stroke.tool == .fineliner && appearance.kind == "brush" {
            diameter = max(0.7, width * BrushNib.widthFactor(
                pressure: CGFloat(stroke.samples[0].force), sensitivity: appearance.pressure
            ))
        } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
            let force = appearance.speedPressure ? CGFloat(0.28) :
                max(0.05, min(1, CGFloat(stroke.samples[0].force)))
            diameter = max(0.7, width * FountainNib.widthFactor(
                force: force, sensitivity: appearance.pressure
            ))
        } else {
            diameter = width
        }

        if isHighlighter && appearance.kind == "rounded" {
            let roll = (appearance.reactToRotation ? -CGFloat(stroke.samples[0].roll) : 0) + .pi / 2
            let poly = MarkerNib.outline(at: first, inkWidth: diameter, roll: roll)
            let rgba = MetalColorPack.packRGBA8(color, alphaMultiplier: alpha)
            var tris: [MetalSolidVertex] = []
            appendConvexFan(poly, rgba8: rgba, to: &tris)
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: layer, noteParent: stroke.noteParent,
                bounds: pointsBounds(poly).insetBy(dx: -3, dy: -3), stencilTriangles: tris
            )
        }

        if stroke.tool == .tape {
            let roll = appearance.reactToRotation ? -CGFloat(stroke.samples[0].roll) : 0
            let poly = TapeNib.outline(at: first, height: max(8, diameter), roll: roll)
            var shadowTris: [MetalSolidVertex] = []
            var solidTris: [MetalSolidVertex] = []
            var stencilTris: [MetalSolidVertex] = []
            if stroke.tapeRevealed {
                appendConvexFan(poly, rgba8: MetalColorPack.packRGBA8(color, alphaMultiplier: 0.38), to: &stencilTris)
            } else {
                appendConvexFan(poly, rgba8: MetalColorPack.packRGBA8(r: 0.5, g: 0.5, b: 0.5, a: 0.22),
                                offset: SIMD2<Float>(0, 1.5), to: &shadowTris)
                appendConvexFan(poly, rgba8: MetalColorPack.packRGBA8(color, alphaMultiplier: 1.0), to: &solidTris)
            }
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: layer, noteParent: stroke.noteParent,
                bounds: pointsBounds(poly).insetBy(dx: -4, dy: -4),
                shadowTriangles: shadowTris, solidTriangles: solidTris, stencilTriangles: stencilTris
            )
        }

        if stroke.tool == .fineliner && appearance.kind == "fountain" {
            let force = appearance.speedPressure ? CGFloat(0.28) :
                max(0.05, min(1, CGFloat(stroke.samples[0].force)))
            let polygons = FountainNib.sweptPolygons(
                points: [first], forces: [force], rolls: [-CGFloat(stroke.samples[0].roll)],
                baseWidth: width, pressure: appearance.pressure,
                rounding: appearance.rounding, sharpness: appearance.sharpness,
                rotates: appearance.fountainRotation
            )
            var tris: [MetalSolidVertex] = []
            let rgba = MetalColorPack.packRGBA8(color, alphaMultiplier: 1.0)
            for poly in polygons { appendConvexFan(poly, rgba8: rgba, to: &tris) }
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: layer, noteParent: stroke.noteParent,
                bounds: polygonsBounds(polygons).insetBy(dx: -3, dy: -3), solidTriangles: tris
            )
        }

        let r = Float(diameter * 0.5)
        let p = SIMD2<Float>(Float(first.x), Float(first.y))
        let rgba = MetalColorPack.packRGBA8(color, alphaMultiplier: alpha)
        let pad = CGFloat(r) + 2
        let bounds = CGRect(x: first.x - pad, y: first.y - pad, width: pad * 2, height: pad * 2)
        if isHighlighter {
            var tris: [MetalSolidVertex] = []
            appendCircleFan(center: first, radius: diameter * 0.5, segments: 24, rgba8: rgba, to: &tris)
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: layer, noteParent: stroke.noteParent,
                bounds: bounds, stencilTriangles: tris
            )
        }
        let cap = MetalCapsuleInstance(
            p0: p, p1: p, r0: r, r1: r,
            arcStart: 0, arcEnd: 0, dashPeriod: 0, dashOn: 0, rgba8: rgba
        )
        return MetalCompiledStroke(
            sourceID: stroke.id, layer: layer, noteParent: stroke.noteParent,
            bounds: bounds, capsules: [cap]
        )
    }

    // MARK: - Geometry Helpers (Catmull-Rom, Convex Fans, Stencil Fill Fans, Arrowheads)

    private static func smoothReferencePoints(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 4 else { return points }
        var result = points
        for _ in 0..<2 {
            var next = result
            for i in 1..<(points.count - 1) {
                let a = result[max(0, i - 2)]
                let b = result[i - 1]
                let c = result[i]
                let d = result[i + 1]
                let e = result[min(result.count - 1, i + 2)]
                let avgX = (a.x + 4 * b.x + 6 * c.x + 4 * d.x + e.x) / 16
                let avgY = (a.y + 4 * b.y + 6 * c.y + 4 * d.y + e.y) / 16
                let dx = avgX - c.x
                let dy = avgY - c.y
                let dist = hypot(dx, dy)
                let w = min(1, 1.8 / max(0.0001, dist))
                next[i] = CGPoint(x: c.x + dx * w, y: c.y + dy * w)
            }
            result = next
        }
        return result
    }

    /// Adaptive Catmull-Rom subdivision with backward hairpin cusp guard matching `renderInk`.
    /// Produces ultra-smooth sub-segments so curves stay razor smooth even at 1000% zoom.
    private static func subdivideCatmullRom(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 2 else { return points }
        var out: [CGPoint] = [points[0]]
        out.reserveCapacity(points.count * 3)
        for i in 0..<(points.count - 1) {
            let a = points[max(0, i - 1)]
            let b = points[i]
            let c = points[i + 1]
            let d = points[min(points.count - 1, i + 2)]
            let segX = c.x - b.x
            let segY = c.y - b.y
            let segLen = hypot(segX, segY)
            guard segLen > 0.0001 else { continue }
            var t1x = (c.x - a.x) / 6
            var t1y = (c.y - a.y) / 6
            var t2x = (d.x - b.x) / 6
            var t2y = (d.y - b.y) / 6
            if (t1x * segX + t1y * segY) < 0 { t1x = segX / 3; t1y = segY / 3 }
            if (t2x * segX + t2y * segY) < 0 { t2x = segX / 3; t2y = segY / 3 }
            let maxHandle = segLen * 0.45
            let l1 = hypot(t1x, t1y)
            if l1 > maxHandle { let s = maxHandle / l1; t1x *= s; t1y *= s }
            let l2 = hypot(t2x, t2y)
            if l2 > maxHandle { let s = maxHandle / l2; t2x *= s; t2y *= s }
            let p1 = CGPoint(x: b.x + t1x, y: b.y + t1y)
            let p2 = CGPoint(x: c.x - t2x, y: c.y - t2y)

            // V115: Balanced Catmull-Rom tolerance (0.14 ref-pt sagitta -> ~3x fewer GPU capsules
            // while remaining subpixel-smooth even at 800%+ zoom with 4x MSAA).
            let midX = 0.125 * b.x + 0.375 * p1.x + 0.375 * p2.x + 0.125 * c.x
            let midY = 0.125 * b.y + 0.375 * p1.y + 0.375 * p2.y + 0.125 * c.y
            let chordMidX = 0.5 * (b.x + c.x)
            let chordMidY = 0.5 * (b.y + c.y)
            let sagitta = hypot(midX - chordMidX, midY - chordMidY)
            let steps: Int
            if sagitta < 0.14 {
                steps = 1
            } else {
                steps = min(5, max(2, Int(ceil(sqrt(sagitta / 0.16)))))
            }
            if steps == 1 {
                out.append(c)
            } else {
                for s in 1...steps {
                    let t = CGFloat(s) / CGFloat(steps)
                    let u = 1 - t
                    let u2 = u * u, t2 = t * t
                    let x = u2 * u * b.x + 3 * u2 * t * p1.x + 3 * u * t2 * p2.x + t2 * t * c.x
                    let y = u2 * u * b.y + 3 * u2 * t * p1.y + 3 * u * t2 * p2.y + t2 * t * c.y
                    out.append(CGPoint(x: x, y: y))
                }
            }
        }
        return out
    }

    private static func appendPolylineCapsules(
        _ points: [CGPoint],
        radius: Float,
        dashPeriod: Float,
        dashOn: Float,
        rgba8: UInt32,
        to out: inout [MetalCapsuleInstance]
    ) {
        guard points.count >= 2 else { return }
        out.reserveCapacity(out.count + points.count - 1)
        var arc: Float = 0
        for i in 0..<(points.count - 1) {
            let p0 = SIMD2<Float>(Float(points[i].x), Float(points[i].y))
            let p1 = SIMD2<Float>(Float(points[i + 1].x), Float(points[i + 1].y))
            let len = simd_length(p1 - p0)
            let nextArc = arc + len
            out.append(MetalCapsuleInstance(
                p0: p0, p1: p1, r0: radius, r1: radius,
                arcStart: arc, arcEnd: nextArc,
                dashPeriod: dashPeriod, dashOn: dashOn, rgba8: rgba8
            ))
            arc = nextArc
        }
    }

    /// Round Highlighter geometry rendered via 4x MSAA Hardware Stencil Test so joins &
    /// self-crossings NEVER double-blend alpha while staying 4x-MSAA smooth at every zoom.
    private static func appendRoundStencilStroke(
        _ points: [CGPoint],
        radius: CGFloat,
        rgba8: UInt32,
        to out: inout [MetalSolidVertex]
    ) {
        guard points.count >= 2 else { return }
        let r = Float(max(0.25, radius))
        let capSteps = 16
        out.reserveCapacity(out.count + points.count * (6 + capSteps * 3))
        for i in 0..<(points.count - 1) {
            let a = points[i]
            let b = points[i + 1]
            let dx = Float(b.x - a.x)
            let dy = Float(b.y - a.y)
            let len = hypot(dx, dy)
            if len > 1e-4 {
                let nx = -dy / len * r
                let ny = dx / len * r
                let p0 = SIMD2<Float>(Float(a.x), Float(a.y))
                let p1 = SIMD2<Float>(Float(b.x), Float(b.y))
                let nVec = SIMD2<Float>(nx, ny)
                let v0 = MetalSolidVertex(position: p0 + nVec, rgba8: rgba8)
                let v1 = MetalSolidVertex(position: p0 - nVec, rgba8: rgba8)
                let v2 = MetalSolidVertex(position: p1 + nVec, rgba8: rgba8)
                let v3 = MetalSolidVertex(position: p1 - nVec, rgba8: rgba8)
                out.append(v0); out.append(v1); out.append(v2)
                out.append(v2); out.append(v1); out.append(v3)
            }
            // Round join / cap disc at `a` (stencil eliminates all double-alpha overlap!)
            appendCircleFan(center: a, radius: CGFloat(r), segments: capSteps, rgba8: rgba8, to: &out)
        }
        if let last = points.last {
            appendCircleFan(center: last, radius: CGFloat(r), segments: capSteps, rgba8: rgba8, to: &out)
        }
    }

    private static func appendCircleFan(
        center: CGPoint,
        radius: CGFloat,
        segments: Int,
        rgba8: UInt32,
        to out: inout [MetalSolidVertex]
    ) {
        let cx = Float(center.x)
        let cy = Float(center.y)
        let r = Float(max(0.2, radius))
        let c = MetalSolidVertex(position: SIMD2<Float>(cx, cy), rgba8: rgba8)
        let step = 2.0 * Float.pi / Float(segments)
        for s in 0..<segments {
            let a0 = Float(s) * step
            let a1 = Float(s + 1) * step
            out.append(c)
            out.append(MetalSolidVertex(position: SIMD2<Float>(cx + cos(a0) * r, cy + sin(a0) * r), rgba8: rgba8))
            out.append(MetalSolidVertex(position: SIMD2<Float>(cx + cos(a1) * r, cy + sin(a1) * r), rgba8: rgba8))
        }
    }

    private static func appendConvexFan(
        _ polygon: [CGPoint],
        rgba8: UInt32,
        offset: SIMD2<Float> = .zero,
        to out: inout [MetalSolidVertex]
    ) {
        guard polygon.count >= 3 else { return }
        out.reserveCapacity(out.count + (polygon.count - 2) * 3)
        let v0 = MetalSolidVertex(
            position: SIMD2<Float>(Float(polygon[0].x), Float(polygon[0].y)) + offset,
            rgba8: rgba8
        )
        for i in 1..<(polygon.count - 1) {
            out.append(v0)
            out.append(MetalSolidVertex(
                position: SIMD2<Float>(Float(polygon[i].x), Float(polygon[i].y)) + offset,
                rgba8: rgba8
            ))
            out.append(MetalSolidVertex(
                position: SIMD2<Float>(Float(polygon[i + 1].x), Float(polygon[i + 1].y)) + offset,
                rgba8: rgba8
            ))
        }
    }

    /// V117: Non-overlapping tape ribbon (quad strip between consecutive 24-gon outlines
    /// with MITERED end caps) so the translucent shadow never double-blends.
    ///
    /// The ribbon is angle-walked: every outline edge is assigned a contiguous angle so the
    /// matching edges of two neighbouring sections share the same direction. Straight
    /// sections therefore strip cleanly across the tape width instead of fanning from the
    /// centre ring vertex — the old fans left translucent triangles at the start and end
    /// point that read as a shadow "connection" between both tape ends.
    private static func appendTapeRibbonTriangles(
        outlines: [[CGPoint]],
        offset: SIMD2<Float>,
        rgba8: UInt32,
        to out: inout [MetalSolidVertex]
    ) {
        guard let firstOutline = outlines.first else { return }
        guard outlines.count > 1, firstOutline.count >= 3 else {
            for poly in outlines { appendConvexFan(poly, rgba8: rgba8, offset: offset, to: &out) }
            return
        }
        func vert(_ p: CGPoint) -> MetalSolidVertex {
            MetalSolidVertex(position: SIMD2<Float>(Float(p.x), Float(p.y)) + offset, rgba8: rgba8)
        }
        let ringCount = firstOutline.count
        var quads: [MetalSolidVertex] = []
        quads.reserveCapacity(outlines.count * ringCount * 6)
        for s in 0..<(outlines.count - 1) {
            let a = outlines[s], b = outlines[s + 1]
            guard a.count == ringCount, b.count == ringCount else { continue }
            let centre = centroid(a)
            let centreB = centroid(b)
            for k in 0..<ringCount {
                let k2 = (k + 1) % ringCount
                let a0 = a[k], a1 = a[k2], b0 = b[k], b1 = b[k2]
                // Skip degenerate (zero-length) quads on either section.
                if hypot(a1.x - a0.x, a1.y - a0.y) < 0.01 { continue }
                if hypot(b1.x - b0.x, b1.y - b0.y) < 0.01 { continue }
                let a0v = vert(a0), a1v = vert(a1), b0v = vert(b0), b1v = vert(b1)
                quads.append(a0v); quads.append(b0v); quads.append(a1v)
                quads.append(a1v); quads.append(b0v); quads.append(b1v)
                _ = centre; _ = centreB
            }
        }
        out.append(contentsOf: quads)
        // Mitered end caps: fill ONLY the end cross-section of the tape (between the ring
        // outline and the straight line connecting both flat sides) — no full-disc fan, so the
        // translucent shadow cannot accumulate into a dark oval at the tape's ends.
        for (outline, neighbour, atStart) in [(outlines[0], outlines[1], true),
                                              (outlines[outlines.count - 1],
                                               outlines[outlines.count - 2], false)] {
            guard outline.count == ringCount, neighbour.count == ringCount else { continue }
            let dir = tapeAxisDirection(from: atStart ? outline : neighbour,
                                        to: atStart ? neighbour : outline)
            guard abs(dir.x) > 0.0001 || abs(dir.y) > 0.0001 else { continue }
            let widthAxis = CGPoint(x: -dir.y, y: dir.x)
            var minProj = CGFloat.greatestFiniteMagnitude
            var maxProj = -CGFloat.greatestFiniteMagnitude
            for p in outline {
                let proj = p.x * widthAxis.x + p.y * widthAxis.y
                minProj = min(minProj, proj)
                maxProj = max(maxProj, proj)
            }
            guard maxProj - minProj > 0.5 else { continue }
            // Two flat corner points of the end cross-section, projected back onto the exact
            // outline vertices so the cap meets the strip seams without a gap.
            let lo = outline.min(by: { ($0.x * widthAxis.x + $0.y * widthAxis.y) <
                                       ($1.x * widthAxis.x + $1.y * widthAxis.y) })!
            let hi = outline.max(by: { ($0.x * widthAxis.x + $0.y * widthAxis.y) <
                                       ($1.x * widthAxis.x + $1.y * widthAxis.y) })!
            var cap: [MetalSolidVertex] = []
            let loV = vert(lo), hiV = vert(hi)
            // Ring vertices lying on the flat side (between lo and hi across the width) are
            // included so the cap follows the true polygon end instead of a straight rectangle.
            for k in 0..<ringCount {
                let p = outline[k]
                let proj = p.x * widthAxis.x + p.y * widthAxis.y
                if proj <= minProj + 0.5 || proj >= maxProj - 0.5 { cap.append(vert(p)) }
            }
            if cap.count >= 3 {
                let capCentre = centroid(outline.filter { p in
                    let proj = p.x * widthAxis.x + p.y * widthAxis.y
                    return proj <= minProj + 0.5 || proj >= maxProj - 0.5
                })
                let cv = vert(capCentre)
                for i in cap.indices {
                    out.append(cv)
                    out.append(cap[i])
                    out.append(cap[(i + 1) % cap.count])
                }
            } else {
                out.append(loV); out.append(hiV); out.append(vert(centroid(outline)))
            }
        }
    }

    private static func centroid(_ points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        var sx: CGFloat = 0, sy: CGFloat = 0
        for p in points { sx += p.x; sy += p.y }
        return CGPoint(x: sx / CGFloat(points.count), y: sy / CGFloat(points.count))
    }

    /// Dominant travel direction between two consecutive tape sections (start→end).
    private static func tapeAxisDirection(from a: [CGPoint], to b: [CGPoint]) -> CGPoint {
        guard !a.isEmpty, !b.isEmpty else { return .zero }
        let ca = centroid(a), cb = centroid(b)
        let dx = cb.x - ca.x, dy = cb.y - ca.y
        let len = hypot(dx, dy)
        guard len > 0.0001 else { return .zero }
        return CGPoint(x: dx / len, y: dy / len)
    }

    private static func buildOptionalShapeFillFan(
        stroke: InkStroke,
        points: [CGPoint],
        color: UIColor
    ) -> ([SIMD2<Float>], CGRect, UInt32) {
        guard let shape = stroke.shape,
              stroke.appearance.fillOpacity > 0.001,
              [.circle, .ellipse, .rectangle, .polyline].contains(shape.kind),
              let first = points.first, let last = points.last,
              shape.kind != .polyline || hypot(first.x - last.x, first.y - last.y) < 12 else {
            return ([], .null, 0)
        }
        return buildPolygonFillFan(points: points, color: color, fillOpacity: stroke.appearance.fillOpacity)
    }

    /// Builds an O(n) triangle fan from `points[0]` for Evan-Wallace / Figma GPU Stencil-and-Cover
    /// Non-Zero winding fill (works identically for convex, concave, and precision-erased polygons!).
    private static func buildPolygonFillFan(
        points: [CGPoint],
        color: UIColor,
        fillOpacity: Double
    ) -> ([SIMD2<Float>], CGRect, UInt32) {
        guard fillOpacity > 0.001, points.count >= 3 else { return ([], .null, 0) }
        var fan: [SIMD2<Float>] = []
        fan.reserveCapacity((points.count - 2) * 3)
        let p0 = SIMD2<Float>(Float(points[0].x), Float(points[0].y))
        var minX = p0.x, maxX = p0.x, minY = p0.y, maxY = p0.y
        for i in 1..<(points.count - 1) {
            let a = SIMD2<Float>(Float(points[i].x), Float(points[i].y))
            let b = SIMD2<Float>(Float(points[i + 1].x), Float(points[i + 1].y))
            fan.append(p0)
            fan.append(a)
            fan.append(b)
            minX = min(minX, min(a.x, b.x)); maxX = max(maxX, max(a.x, b.x))
            minY = min(minY, min(a.y, b.y)); maxY = max(maxY, max(a.y, b.y))
        }
        let bounds = CGRect(x: CGFloat(minX) - 2, y: CGFloat(minY) - 2,
                            width: CGFloat(maxX - minX) + 4, height: CGFloat(maxY - minY) + 4)
        let rgba8 = MetalColorPack.packRGBA8(color, alphaMultiplier: CGFloat(fillOpacity))
        return (fan, bounds, rgba8)
    }

    private static func appendArrowheads(
        points: [CGPoint],
        lineWidth: CGFloat,
        rgba8: UInt32,
        startStyle: FormsArrowheadStyle,
        endStyle: FormsArrowheadStyle,
        capsules: inout [MetalCapsuleInstance],
        triangles: inout [MetalSolidVertex]
    ) {
        guard points.count >= 2, startStyle != .none || endStyle != .none else { return }
        let headLen = max(9.0, lineWidth * 3.8)
        let headHalfW = max(5.2, lineWidth * 2.2)

        func tipDirection(fromEnd: Bool) -> (tip: CGPoint, dir: CGPoint)? {
            let tip = fromEnd ? points[points.count - 1] : points[0]
            let lookback = max(6.0, headLen * 0.75)
            var ref = fromEnd ? points[points.count - 2] : points[1]
            var acc: CGFloat = 0
            if fromEnd {
                for i in stride(from: points.count - 1, through: 1, by: -1) {
                    acc += hypot(points[i - 1].x - points[i].x, points[i - 1].y - points[i].y)
                    ref = points[i - 1]
                    if acc >= lookback { break }
                }
            } else {
                for i in 0..<(points.count - 1) {
                    acc += hypot(points[i + 1].x - points[i].x, points[i + 1].y - points[i].y)
                    ref = points[i + 1]
                    if acc >= lookback { break }
                }
            }
            let vx = tip.x - ref.x
            let vy = tip.y - ref.y
            let len = hypot(vx, vy)
            guard len > 1e-4 else { return nil }
            return (tip, CGPoint(x: vx / len, y: vy / len))
        }

        func emit(tip: CGPoint, dir: CGPoint, style: FormsArrowheadStyle) {
            let bx = tip.x - dir.x * headLen
            let by = tip.y - dir.y * headLen
            let px = -dir.y, py = dir.x
            let w1 = SIMD2<Float>(Float(bx + px * headHalfW), Float(by + py * headHalfW))
            let w2 = SIMD2<Float>(Float(bx - px * headHalfW), Float(by - py * headHalfW))
            let t = SIMD2<Float>(Float(tip.x), Float(tip.y))
            switch style {
            case .none:
                break
            case .open:
                let r = Float(max(1.2, lineWidth) * 0.5)
                capsules.append(MetalCapsuleInstance(
                    p0: w1, p1: t, r0: r, r1: r, arcStart: 0, arcEnd: 0, dashPeriod: 0, dashOn: 0, rgba8: rgba8
                ))
                capsules.append(MetalCapsuleInstance(
                    p0: t, p1: w2, r0: r, r1: r, arcStart: 0, arcEnd: 0, dashPeriod: 0, dashOn: 0, rgba8: rgba8
                ))
            case .filled:
                triangles.append(MetalSolidVertex(position: t, rgba8: rgba8))
                triangles.append(MetalSolidVertex(position: w1, rgba8: rgba8))
                triangles.append(MetalSolidVertex(position: w2, rgba8: rgba8))
                // Match `drawPath(using: .fillStroke)` slight rounded corner softening
                let r = Float(max(1.0, lineWidth * 0.45) * 0.5)
                capsules.append(MetalCapsuleInstance(p0: t, p1: w1, r0: r, r1: r, arcStart: 0, arcEnd: 0, dashPeriod: 0, dashOn: 0, rgba8: rgba8))
                capsules.append(MetalCapsuleInstance(p0: w1, p1: w2, r0: r, r1: r, arcStart: 0, arcEnd: 0, dashPeriod: 0, dashOn: 0, rgba8: rgba8))
                capsules.append(MetalCapsuleInstance(p0: w2, p1: t, r0: r, r1: r, arcStart: 0, arcEnd: 0, dashPeriod: 0, dashOn: 0, rgba8: rgba8))
            }
        }

        if startStyle != .none, let info = tipDirection(fromEnd: false) {
            emit(tip: info.tip, dir: info.dir, style: startStyle)
        }
        if endStyle != .none, let info = tipDirection(fromEnd: true) {
            emit(tip: info.tip, dir: info.dir, style: endStyle)
        }
    }

    private static func roundedRectPolygon(in rect: CGRect, cornerRadius r: CGFloat) -> [CGPoint] {
        let cr = max(0, min(r, min(rect.width, rect.height) * 0.5))
        if cr < 0.2 {
            return [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY)
            ]
        }
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.maxX - cr, y: rect.minY + cr), -.pi / 2, 0),
            (CGPoint(x: rect.maxX - cr, y: rect.maxY - cr), 0, .pi / 2),
            (CGPoint(x: rect.minX + cr, y: rect.maxY - cr), .pi / 2, .pi),
            (CGPoint(x: rect.minX + cr, y: rect.minY + cr), .pi, 1.5 * .pi)
        ]
        var pts: [CGPoint] = []
        pts.reserveCapacity(24)
        let steps = 5
        for (c, sA, eA) in corners {
            for s in 0...steps {
                let a = sA + (eA - sA) * CGFloat(s) / CGFloat(steps)
                pts.append(CGPoint(x: c.x + cr * cos(a), y: c.y + cr * sin(a)))
            }
        }
        return pts
    }

    private static func pointsBounds(_ pts: [CGPoint]) -> CGRect {
        guard !pts.isEmpty else { return .null }
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        for p in pts {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        return CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
    }

    private static func polygonsBounds(_ polys: [[CGPoint]]) -> CGRect {
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        var any = false
        for poly in polys {
            for p in poly {
                any = true
                if p.x < minX { minX = p.x }
                if p.x > maxX { maxX = p.x }
                if p.y < minY { minY = p.y }
                if p.y > maxY { maxY = p.y }
            }
        }
        guard any else { return .null }
        return CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
    }

    // MARK: - V115 Compact Analytical Ribbons (Fountain Pen & Brush Pen — ~8x Fewer Vertices, 0 Overdraw)

    @inline(__always)
    private static func ellipseSupportOffset(
        normal: CGPoint, major: CGFloat, minor: CGFloat, cosA: CGFloat, sinA: CGFloat
    ) -> CGPoint {
        // Transform unit normal into ellipse-local coordinates (rotate by -angle).
        let nx = normal.x * cosA + normal.y * sinA
        let ny = -normal.x * sinA + normal.y * cosA
        let denom = max(1e-5, hypot(major * nx, minor * ny))
        let lx = (major * major * nx) / denom
        let ly = (minor * minor * ny) / denom
        // Rotate contact point back into world coordinates (+angle).
        return CGPoint(x: lx * cosA - ly * sinA, y: lx * sinA + ly * cosA)
    }

    private static func appendEllipseCap(
        center: CGPoint, major: CGFloat, minor: CGFloat, cosA: CGFloat, sinA: CGFloat,
        steps: Int, rgba8: UInt32, to out: inout [MetalSolidVertex]
    ) {
        let cPos = SIMD2<Float>(Float(center.x), Float(center.y))
        let cVert = MetalSolidVertex(position: cPos, rgba8: rgba8)
        let n = max(8, steps)
        let stepAngle = (2.0 * CGFloat.pi) / CGFloat(n)
        var prev = SIMD2<Float>(
            Float(center.x + major * cosA),
            Float(center.y + major * sinA)
        )
        for s in 1...n {
            let phase = CGFloat(s) * stepAngle
            let lx = major * cos(phase)
            let ly = minor * sin(phase)
            let curr = SIMD2<Float>(
                Float(center.x + lx * cosA - ly * sinA),
                Float(center.y + lx * sinA + ly * cosA)
            )
            out.append(cVert)
            out.append(MetalSolidVertex(position: prev, rgba8: rgba8))
            out.append(MetalSolidVertex(position: curr, rgba8: rgba8))
            prev = curr
        }
    }

    /// Fills the outer wedge between two adjacent ribbon boundary offsets on an ellipse (or circle),
    /// eliminating any gap or miter spike at sharp bends using only 1–3 triangles.
    private static func appendEllipseWedgeJoin(
        center: CGPoint, fromNormal: CGPoint, toNormal: CGPoint,
        major: CGFloat, minor: CGFloat, cosA: CGFloat, sinA: CGFloat,
        rgba8: UInt32, to out: inout [MetalSolidVertex]
    ) {
        let dot = max(-1.0, min(1.0, fromNormal.x * toNormal.x + fromNormal.y * toNormal.y))
        if dot > 0.996 { return }
        let angle = acos(dot)
        let cross = fromNormal.x * toNormal.y - fromNormal.y * toNormal.x
        let signedAngle = cross >= 0 ? angle : -angle
        let steps = max(1, min(4, Int(ceil(angle / 0.55))))
        let a0 = atan2(fromNormal.y, fromNormal.x)
        let cVert = MetalSolidVertex(position: SIMD2<Float>(Float(center.x), Float(center.y)), rgba8: rgba8)
        let firstOff = ellipseSupportOffset(normal: fromNormal, major: major, minor: minor, cosA: cosA, sinA: sinA)
        var prevPos = SIMD2<Float>(Float(center.x + firstOff.x), Float(center.y + firstOff.y))
        for s in 1...steps {
            let a = a0 + signedAngle * (CGFloat(s) / CGFloat(steps))
            let n = CGPoint(x: cos(a), y: sin(a))
            let off = ellipseSupportOffset(normal: n, major: major, minor: minor, cosA: cosA, sinA: sinA)
            let currPos = SIMD2<Float>(Float(center.x + off.x), Float(center.y + off.y))
            out.append(cVert)
            out.append(MetalSolidVertex(position: prevPos, rgba8: rgba8))
            out.append(MetalSolidVertex(position: currPos, rgba8: rgba8))
            prevPos = currPos
        }
    }

    /// V116: Densifies nib centerlines with Catmull-Rom so analytical ribbons follow
    /// curves without 0.5 mm gaps. Forces/rolls/widths are linearly interpolated
    /// by arc-length (nearest-segment walk) to stay 100% live/commit consistent.
    private static func insertMidPoint(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count == 2 else { return points }
        return [points[0],
                CGPoint(x: (points[0].x + points[1].x) * 0.5,
                        y: (points[0].y + points[1].y) * 0.5),
                points[1]]
    }

    private static func insertMidValue(_ values: [CGFloat]) -> [CGFloat] {
        guard values.count == 2 else { return values }
        return [values[0], (values[0] + values[1]) * 0.5, values[1]]
    }

    private static func densifyNibPoints(_ points: [CGPoint], forces: [CGFloat], rolls: [CGFloat])
        -> (points: [CGPoint], forces: [CGFloat], rolls: [CGFloat]) {
        // V117 (#5): A 2-point stroke (e.g. a very short brush/fountain flick) still needs a
        // dense ribbon — Catmull-Rom needs three points, so reserve a mid point first.
        let seededPoints = points.count == 2 ? insertMidPoint(points) : points
        let seededForces = forces.count == 2 ? insertMidValue(forces) : forces
        let seededRolls = rolls.count == 2 ? insertMidValue(rolls) : rolls
        guard seededPoints.count >= 3,
              seededPoints.count == seededForces.count,
              seededPoints.count == seededRolls.count else {
            return (points, forces, rolls)
        }
        let points = seededPoints, forces = seededForces, rolls = seededRolls
        // V117 (#5): cap the densified count so a full-width page stroke stays far below the
        // 4000-sample bail-out — before, long brush/fountain strokes silently fell back to the
        // coarse input samples, which is what produced the visible half-millimetre gaps.
        let dense = subdivideCatmullRom(points)
        guard dense.count > points.count, dense.count < 9000 else { return (points, forces, rolls) }
        var dForces: [CGFloat] = []
        var dRolls: [CGFloat] = []
        dForces.reserveCapacity(dense.count)
        dRolls.reserveCapacity(dense.count)
        var seg = 0
        for dp in dense {
            while seg < points.count - 2 {
                let a = points[seg], b = points[seg + 1]
                let dA = hypot(dp.x - a.x, dp.y - a.y)
                let dB = hypot(dp.x - b.x, dp.y - b.y)
                let dNext = hypot(dp.x - points[seg + 2].x, dp.y - points[seg + 2].y)
                if dB <= dA && dB <= dNext { break }
                seg += 1
            }
            let a = points[seg], b = points[min(points.count - 1, seg + 1)]
            let segLen = max(0.0001, hypot(b.x - a.x, b.y - a.y))
            let t = max(0, min(1, hypot(dp.x - a.x, dp.y - a.y) / segLen))
            dForces.append(forces[seg] + (forces[min(forces.count - 1, seg + 1)] - forces[seg]) * t)
            let r0 = rolls[seg], r1 = rolls[min(rolls.count - 1, seg + 1)]
            let dr = atan2(sin(r1 - r0), cos(r1 - r0))
            dRolls.append(r0 + dr * t)
        }
        return (dense, dForces, dRolls)
    }

    private static func densifyNibWidths(_ points: [CGPoint], widths: [CGFloat])
        -> (points: [CGPoint], widths: [CGFloat]) {
        let seededPoints = points.count == 2 ? insertMidPoint(points) : points
        let seededWidths = widths.count == 2 ? insertMidValue(widths) : widths
        guard seededPoints.count >= 3, seededPoints.count == seededWidths.count else {
            return (points, widths)
        }
        let points = seededPoints, widths = seededWidths
        let dense = subdivideCatmullRom(points)
        guard dense.count > points.count, dense.count < 9000 else { return (points, widths) }
        var dWidths: [CGFloat] = []
        dWidths.reserveCapacity(dense.count)
        var seg = 0
        for dp in dense {
            while seg < points.count - 2 {
                let a = points[seg], b = points[seg + 1]
                let dA = hypot(dp.x - a.x, dp.y - a.y)
                let dB = hypot(dp.x - b.x, dp.y - b.y)
                let dNext = hypot(dp.x - points[seg + 2].x, dp.y - points[seg + 2].y)
                if dB <= dA && dB <= dNext { break }
                seg += 1
            }
            let a = points[seg], b = points[min(points.count - 1, seg + 1)]
            let segLen = max(0.0001, hypot(b.x - a.x, b.y - a.y))
            let t = max(0, min(1, hypot(dp.x - a.x, dp.y - a.y) / segLen))
            dWidths.append(widths[seg] + (widths[min(widths.count - 1, seg + 1)] - widths[seg]) * t)
        }
        return (dense, dWidths)
    }

    /// V115: Analytical calligraphic ellipse-support ribbon matching `FountainNib.sweptPolygons`
    /// width/pressure/taper physics 1:1 while emitting ~8x fewer triangles and zero self-overlap overdraw.
    private static func buildFountainRibbon(
        points: [CGPoint], forces: [CGFloat], rolls: [CGFloat],
        baseWidth: CGFloat, pressure: Int, rounding: Int,
        sharpness: Int, rotates: Bool, taperStart: Bool, taperEnd: Bool,
        rgba8: UInt32
    ) -> ([MetalSolidVertex], CGRect) {
        guard !points.isEmpty, points.count == forces.count, points.count == rolls.count else {
            return ([], .null)
        }
        let oval = CGFloat(max(0, min(3, rounding))) / 3
        let tip = CGFloat(max(0, min(100, sharpness))) / 100
        let minorRatio: CGFloat = 1 - 0.62 * oval
        // V116 (#6): Matches `FountainNib` exactly (shallower/longer-lost tip taper).
        let minEndTaper: CGFloat = max(0.52, 1.0 - tip * 0.42)

        var tris: [MetalSolidVertex] = []
        if points.count == 1 {
            let initialTaper: CGFloat = taperStart ? minEndTaper : 1.0
            let diameter = baseWidth * FountainNib.widthFactor(force: forces[0], sensitivity: pressure)
                * initialTaper * FountainNib.inkFlowFactor(force: forces[0])
            let major = max(0.35, diameter) * 0.5
            let minor = major * minorRatio
            let angle = FountainNib.nibAngle(rotates: rotates, roll: rolls[0])
            tris.reserveCapacity(16 * 3)
            appendEllipseCap(
                center: points[0], major: major, minor: minor,
                cosA: cos(angle), sinA: sin(angle), steps: 16, rgba8: rgba8, to: &tris
            )
            let b = CGRect(x: points[0].x - major, y: points[0].y - major, width: major * 2, height: major * 2)
            return (tris, b)
        }

        // Exact arc-length, eased pressure, and start/end taper matching `FountainNib.sweptPolygons`.
        var length: [CGFloat] = [0]
        length.reserveCapacity(points.count)
        for i in 1..<points.count {
            length.append(length[i - 1] + hypot(points[i].x - points[i - 1].x,
                                                 points[i].y - points[i - 1].y))
        }
        let total = length[length.count - 1]
        let nominalCapLength = max(1.6, baseWidth * (0.40 + tip * 0.85))
        let effectiveCapLength = taperEnd
            ? min(nominalCapLength, max(1.5, total * 0.35))
            : nominalCapLength

        var majors = [CGFloat](repeating: 0.35, count: points.count)
        var minors = [CGFloat](repeating: 0.35, count: points.count)
        var cosAngles = [CGFloat](repeating: 1, count: points.count)
        var sinAngles = [CGFloat](repeating: 0, count: points.count)

        var easedForce = max(0, min(1, forces[0]))
        var previousDiameter = baseWidth * FountainNib.widthFactor(force: easedForce, sensitivity: pressure)
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude

        for i in points.indices {
            easedForce += (max(0, min(1, forces[i])) - easedForce) * 0.45
            let desired = baseWidth * FountainNib.widthFactor(force: easedForce, sensitivity: pressure)
            let travel = i == 0 ? 0 : hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
            let pressureStep = max(0.85, travel * 0.95)
            let diameter = i == 0 ? desired :
                max(previousDiameter - pressureStep, min(previousDiameter + pressureStep, desired))
            previousDiameter = diameter

            var factor: CGFloat = 1.0
            if taperStart {
                let p = max(0, min(1, length[i] / max(0.5, effectiveCapLength)))
                factor = min(factor, minEndTaper + (1.0 - minEndTaper) * pow(p, 0.75))
            }
            if taperEnd {
                let p = max(0, min(1, (total - length[i]) / max(0.5, effectiveCapLength)))
                factor = min(factor, minEndTaper + (1.0 - minEndTaper) * pow(p, 0.75))
            }
            let maj = max(0.35, diameter * factor * FountainNib.inkFlowFactor(force: forces[i])) * 0.5
            majors[i] = maj
            minors[i] = maj * minorRatio
            let angle = FountainNib.nibAngle(rotates: rotates, roll: rolls[i])
            cosAngles[i] = cos(angle)
            sinAngles[i] = sin(angle)

            let pt = points[i]
            if pt.x - maj < minX { minX = pt.x - maj }
            if pt.x + maj > maxX { maxX = pt.x + maj }
            if pt.y - maj < minY { minY = pt.y - maj }
            if pt.y + maj > maxY { maxY = pt.y + maj }
        }

        tris.reserveCapacity(points.count * 10 + 96)
        appendEllipseCap(
            center: points[0], major: majors[0], minor: minors[0],
            cosA: cosAngles[0], sinA: sinAngles[0], steps: 14, rgba8: rgba8, to: &tris
        )

        var prevNormal: CGPoint? = nil
        var prevIdx = 0
        for i in 1..<points.count {
            let p0 = points[prevIdx]
            let p1 = points[i]
            let dx = p1.x - p0.x
            let dy = p1.y - p0.y
            let dist = hypot(dx, dy)
            guard dist > 1e-4 else { continue }
            let n = CGPoint(x: -dy / dist, y: dx / dist)

            if let pn = prevNormal {
                appendEllipseWedgeJoin(
                    center: p0, fromNormal: pn, toNormal: n,
                    major: majors[prevIdx], minor: minors[prevIdx],
                    cosA: cosAngles[prevIdx], sinA: sinAngles[prevIdx],
                    rgba8: rgba8, to: &tris
                )
                let invPrev = CGPoint(x: -pn.x, y: -pn.y)
                let invCurr = CGPoint(x: -n.x, y: -n.y)
                appendEllipseWedgeJoin(
                    center: p0, fromNormal: invPrev, toNormal: invCurr,
                    major: majors[prevIdx], minor: minors[prevIdx],
                    cosA: cosAngles[prevIdx], sinA: sinAngles[prevIdx],
                    rgba8: rgba8, to: &tris
                )
                // V116: Sharp hairpin (e.g. "h" downstroke) gets a full round cap
                // so the turn never looks angular/cut off.
                let turnDot = pn.x * n.x + pn.y * n.y
                if turnDot < 0.88 {
                    appendEllipseCap(
                        center: p0, major: majors[prevIdx], minor: minors[prevIdx],
                        cosA: cosAngles[prevIdx], sinA: sinAngles[prevIdx],
                        steps: 14, rgba8: rgba8, to: &tris
                    )
                }
            }

            let off0 = ellipseSupportOffset(
                normal: n, major: majors[prevIdx], minor: minors[prevIdx],
                cosA: cosAngles[prevIdx], sinA: sinAngles[prevIdx]
            )
            let off1 = ellipseSupportOffset(
                normal: n, major: majors[i], minor: minors[i],
                cosA: cosAngles[i], sinA: sinAngles[i]
            )
            let l0 = MetalSolidVertex(position: SIMD2<Float>(Float(p0.x + off0.x), Float(p0.y + off0.y)), rgba8: rgba8)
            let r0 = MetalSolidVertex(position: SIMD2<Float>(Float(p0.x - off0.x), Float(p0.y - off0.y)), rgba8: rgba8)
            let l1 = MetalSolidVertex(position: SIMD2<Float>(Float(p1.x + off1.x), Float(p1.y + off1.y)), rgba8: rgba8)
            let r1 = MetalSolidVertex(position: SIMD2<Float>(Float(p1.x - off1.x), Float(p1.y - off1.y)), rgba8: rgba8)
            tris.append(l0); tris.append(r0); tris.append(l1)
            tris.append(l1); tris.append(r0); tris.append(r1)

            prevNormal = n
            prevIdx = i
        }

        let last = points.count - 1
        appendEllipseCap(
            center: points[last], major: majors[last], minor: minors[last],
            cosA: cosAngles[last], sinA: sinAngles[last], steps: 14, rgba8: rgba8, to: &tris
        )
        let bounds = CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
        return (tris, bounds)
    }

    /// V115: Exact outer circle-tangent ribbon for `BrushNib` — ~8x fewer triangles & 0 overdraw
    /// compared to swept 24-gon convex hulls, with perfectly smooth tapered joins and end caps.
    private static func buildBrushRibbon(
        points: [CGPoint], widths: [CGFloat], rgba8: UInt32
    ) -> ([MetalSolidVertex], CGRect) {
        guard !points.isEmpty, points.count == widths.count else { return ([], .null) }
        var tris: [MetalSolidVertex] = []
        if points.count == 1 {
            let r = max(0.35, widths[0]) * 0.5
            tris.reserveCapacity(16 * 3)
            appendEllipseCap(
                center: points[0], major: r, minor: r, cosA: 1, sinA: 0,
                steps: 16, rgba8: rgba8, to: &tris
            )
            return (tris, CGRect(x: points[0].x - r, y: points[0].y - r, width: r * 2, height: r * 2))
        }

        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        // V116: The hover-anchored start ramp & end taper already live inside
        // `BrushNib.strokeWidths` (single source of truth), so radii map 1:1.
        var radii = [CGFloat](repeating: 0.35, count: points.count)
        for i in points.indices {
            let r = max(0.35, widths[i]) * 0.5
            radii[i] = r
            let p = points[i]
            if p.x - r < minX { minX = p.x - r }
            if p.x + r > maxX { maxX = p.x + r }
            if p.y - r < minY { minY = p.y - r }
            if p.y + r > maxY { maxY = p.y + r }
        }

        tris.reserveCapacity(points.count * 12 + 128)
        appendEllipseCap(
            center: points[0], major: radii[0], minor: radii[0], cosA: 1, sinA: 0,
            steps: 16, rgba8: rgba8, to: &tris
        )

        var prevNL: CGPoint? = nil
        var prevNR: CGPoint? = nil
        var prevIdx = 0
        for i in 1..<points.count {
            let p0 = points[prevIdx]
            let p1 = points[i]
            let r0 = radii[prevIdx]
            let r1 = radii[i]
            let dx = p1.x - p0.x
            let dy = p1.y - p0.y
            let dist = hypot(dx, dy)
            guard dist > 1e-4 else { continue }

            // If one circle fully contains the other, emit a quick cap for the larger and move on.
            if dist <= abs(r0 - r1) + 1e-4 {
                if r1 > r0 {
                    appendEllipseCap(
                        center: p1, major: r1, minor: r1, cosA: 1, sinA: 0,
                        steps: 12, rgba8: rgba8, to: &tris
                    )
                    prevIdx = i
                    prevNL = nil; prevNR = nil
                }
                continue
            }

            let dirX = dx / dist
            let dirY = dy / dist
            let sinPhi = max(-0.98, min(0.98, (r0 - r1) / dist))
            let cosPhi = sqrt(max(0.0, 1.0 - sinPhi * sinPhi))
            // Exact outer common tangent normals for two circles of radii r0, r1.
            let nL = CGPoint(x: dirX * sinPhi - dirY * cosPhi, y: dirY * sinPhi + dirX * cosPhi)
            let nR = CGPoint(x: dirX * sinPhi + dirY * cosPhi, y: dirY * sinPhi - dirX * cosPhi)

            if let pNL = prevNL, let pNR = prevNR {
                appendEllipseWedgeJoin(
                    center: p0, fromNormal: pNL, toNormal: nL,
                    major: r0, minor: r0, cosA: 1, sinA: 0, rgba8: rgba8, to: &tris
                )
                appendEllipseWedgeJoin(
                    center: p0, fromNormal: pNR, toNormal: nR,
                    major: r0, minor: r0, cosA: 1, sinA: 0, rgba8: rgba8, to: &tris
                )
                // V117 (#5): Sharp hairpins get a full round disc instead of only the two
                // thin wedges — the wedges alone left gaps at the outer arc of tight turns
                // (the "ribbon with gaps every half millimetre" look).
                let turnDot = pNL.x * nL.x + pNL.y * nL.y
                if turnDot < 0.995 {
                    appendEllipseCap(
                        center: p0, major: r0, minor: r0, cosA: 1, sinA: 0,
                        steps: 16, rgba8: rgba8, to: &tris
                    )
                }
            }

            let l0 = MetalSolidVertex(position: SIMD2<Float>(Float(p0.x + nL.x * r0), Float(p0.y + nL.y * r0)), rgba8: rgba8)
            let r0v = MetalSolidVertex(position: SIMD2<Float>(Float(p0.x + nR.x * r0), Float(p0.y + nR.y * r0)), rgba8: rgba8)
            let l1 = MetalSolidVertex(position: SIMD2<Float>(Float(p1.x + nL.x * r1), Float(p1.y + nL.y * r1)), rgba8: rgba8)
            let r1v = MetalSolidVertex(position: SIMD2<Float>(Float(p1.x + nR.x * r1), Float(p1.y + nR.y * r1)), rgba8: rgba8)
            tris.append(l0); tris.append(r0v); tris.append(l1)
            tris.append(l1); tris.append(r0v); tris.append(r1v)

            prevNL = nL
            prevNR = nR
            prevIdx = i
        }

        let last = points.count - 1
        appendEllipseCap(
            center: points[last], major: radii[last], minor: radii[last], cosA: 1, sinA: 0,
            steps: 14, rgba8: rgba8, to: &tris
        )
        let bounds = CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
        return (tris, bounds)
    }
}

// MARK: - V115 Incremental O(1) Live Stroke Compiler

/// Avoids O(N^2) re-tessellation while writing long cursive words at 120–240 Hz.
/// - Skips recompilation completely when the confirmed stroke snapshot hasn't changed.
/// - For long freehand Ballpoint / Crayon strokes (>36 samples), freezes the stable prefix
///   (`0..<frozenSampleCount`) and only re-tessellates the trailing ~10 samples per touch event!
final class MetalLiveStrokeCompiler {
    private var cachedStrokeID: UUID?
    private var cachedAspect: CGFloat = 0
    private var cachedStroke: InkStroke?
    private var cachedCompiled: MetalCompiledStroke?

    // Incremental prefix cache for long freehand ballpoint strokes.
    private var prefixStrokeID: UUID?
    private var prefixAspect: CGFloat = 0
    private var prefixSampleCount: Int = 0
    private var prefixCapsules: [MetalCapsuleInstance] = []
    private var prefixBounds: CGRect = .null

    func reset() {
        cachedStrokeID = nil
        cachedStroke = nil
        cachedCompiled = nil
        clearPrefix()
    }

    private func clearPrefix() {
        prefixStrokeID = nil
        prefixSampleCount = 0
        prefixCapsules.removeAll(keepingCapacity: true)
        prefixBounds = .null
    }

    func compileLive(_ stroke: InkStroke, aspect: CGFloat) -> MetalCompiledStroke? {
        if let prev = cachedStroke, let comp = cachedCompiled,
           cachedStrokeID == stroke.id, abs(cachedAspect - aspect) < 1e-4,
           prev == stroke {
            return comp
        }

        // Incremental O(1) tail fast-path for long freehand Ballpoint strokes (>36 samples).
        let isIncrementalBallpoint = stroke.tool == .fineliner &&
            stroke.appearance.kind == "ballpoint" &&
            stroke.appearance.pattern == .solid &&
            stroke.shape == nil &&
            !stroke.isNote && !stroke.isImage && !stroke.isText && !stroke.isTable &&
            !stroke.isClosedFragment && !stroke.wasShapeFragment &&
            stroke.samples.count > 36

        if isIncrementalBallpoint {
            if let inc = compileIncrementalBallpoint(stroke, aspect: aspect) {
                cachedStrokeID = stroke.id
                cachedAspect = aspect
                cachedStroke = stroke
                cachedCompiled = inc
                return inc
            }
        } else {
            if prefixStrokeID != nil { clearPrefix() }
        }

        let compiled = MetalStrokeTessellator.compile(stroke, aspect: aspect, isLive: true)
        cachedStrokeID = stroke.id
        cachedAspect = aspect
        cachedStroke = stroke
        cachedCompiled = compiled
        return compiled
    }

    private func compileIncrementalBallpoint(_ stroke: InkStroke, aspect: CGFloat) -> MetalCompiledStroke? {
        let count = stroke.samples.count
        let safetyTail = 10
        let targetFreeze = max(0, count - safetyTail)

        // Reset or advance the frozen prefix in chunks of 24 samples so smoothing & Catmull-Rom
        // tangents stay 100% identical to full compilation while keeping per-touch cost O(1).
        let canReusePrefix = prefixStrokeID == stroke.id &&
            abs(prefixAspect - aspect) < 1e-4 &&
            prefixSampleCount > 0 &&
            prefixSampleCount <= targetFreeze &&
            (targetFreeze - prefixSampleCount) < 28

        if !canReusePrefix {
            // Build fresh full compile once per 28 new samples and snapshot its prefix.
            guard let full = MetalStrokeTessellator.compile(stroke, aspect: aspect, isLive: true) else {
                return nil
            }
            if targetFreeze >= 16 {
                var prefixStroke = stroke
                prefixStroke.samples = Array(stroke.samples.prefix(targetFreeze))
                if let pComp = MetalStrokeTessellator.compile(prefixStroke, aspect: aspect, isLive: true),
                   !pComp.capsules.isEmpty {
                    // Drop the final 2 capsules of the prefix so the overlap splice stays seamless.
                    let keepCount = max(0, pComp.capsules.count - 2)
                    prefixStrokeID = stroke.id
                    prefixAspect = aspect
                    prefixSampleCount = targetFreeze
                    prefixCapsules = Array(pComp.capsules.prefix(keepCount))
                    prefixBounds = pComp.bounds
                }
            }
            return full
        }

        // Compile ONLY the short trailing slice (~12–34 samples) and splice onto the frozen prefix!
        let overlapStart = max(0, prefixSampleCount - 6)
        var tailStroke = stroke
        tailStroke.samples = Array(stroke.samples[overlapStart..<count])
        guard let tailComp = MetalStrokeTessellator.compile(tailStroke, aspect: aspect, isLive: true) else {
            return MetalStrokeTessellator.compile(stroke, aspect: aspect, isLive: true)
        }

        // Find the splice point in `tailComp.capsules` closest to the end of `prefixCapsules`.
        var merged = prefixCapsules
        merged.reserveCapacity(prefixCapsules.count + tailComp.capsules.count)
        if let anchor = prefixCapsules.last?.p1 {
            var bestIdx = 0
            var bestDist = Float.greatestFiniteMagnitude
            let searchLimit = min(tailComp.capsules.count, 16)
            for i in 0..<searchLimit {
                let d = simd_length_squared(tailComp.capsules[i].p0 - anchor)
                if d < bestDist {
                    bestDist = d
                    bestIdx = i
                }
            }
            if bestIdx < tailComp.capsules.count {
                // Bridge any micro-gap cleanly so the stroke has zero seam.
                var firstTail = tailComp.capsules[bestIdx]
                if simd_length_squared(firstTail.p0 - anchor) > 1e-4 {
                    firstTail.p0 = anchor
                }
                merged.append(firstTail)
                if bestIdx + 1 < tailComp.capsules.count {
                    merged.append(contentsOf: tailComp.capsules[(bestIdx + 1)...])
                }
            }
        } else {
            merged.append(contentsOf: tailComp.capsules)
        }

        let bounds = prefixBounds.isNull ? tailComp.bounds : prefixBounds.union(tailComp.bounds)
        return MetalCompiledStroke(
            sourceID: stroke.id,
            layer: tailComp.layer,
            noteParent: stroke.noteParent,
            bounds: bounds,
            capsules: merged
        )
    }

    /// Compiles a tiny 2–5 sample predicted ghost tail starting from the last confirmed sample
    /// so predicted touches NEVER force recompilation of the full confirmed stroke!
    static func compilePredictedTail(
        from stroke: InkStroke,
        predictedSamples: [StrokeSample],
        aspect: CGFloat
    ) -> MetalCompiledStroke? {
        guard !predictedSamples.isEmpty, !stroke.samples.isEmpty else { return nil }
        guard stroke.shape == nil, !stroke.isNote, !stroke.isImage, !stroke.isText, !stroke.isTable else {
            return nil
        }
        // Carry up to 3 confirmed trailing samples so nib direction/force/width transitions seamlessly.
        let tailAnchorCount = min(stroke.samples.count, (stroke.appearance.kind == "ballpoint") ? 2 : 3)
        var tail = stroke
        tail.samples = Array(stroke.samples.suffix(tailAnchorCount)) + predictedSamples
        return MetalStrokeTessellator.compile(tail, aspect: aspect, isLive: true)
    }
}
