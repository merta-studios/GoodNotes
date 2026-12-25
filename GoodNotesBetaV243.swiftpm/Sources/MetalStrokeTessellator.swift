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
    /// Semantic layer: `-1` = locked background image, `1` = unified objects, highlighters & ink.
    let layer: Int
    let noteParent: UUID?
    let isNote: Bool
    let noteCollapsed: Bool
    let isImage: Bool
    let isText: Bool
    let isTable: Bool
    let isHighlighter: Bool
    /// True for the small predicted-ghost tail compiled on top of the confirmed live stroke.
    /// The scene shares the confirmed stroke's highlighter stencil reference with it so the
    /// overlap region is painted exactly once (no double alpha at the pen tip).
    let isPredictedTail: Bool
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

    /// Convex sticky-note silhouette fan for Bit-7 GPU stencil clipping.
    /// Open and collapsed notes share the same continuous-sheet geometry.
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
        isHighlighter: Bool = false,
        isPredictedTail: Bool = false,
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
        self.isHighlighter = isHighlighter
        self.isPredictedTail = isPredictedTail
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
            isHighlighter: isHighlighter,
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
        /// V151 (#4): the compiled reference-space widths depend on the page's
        /// physical millimeter width, so mixed-format documents can never share
        /// a stale entry between e.g. A5 (148 mm) and A4 (210 mm) pages.
        let widthMilli: Int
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
        let widthMilli = Int((max(1.0, InkGeometry.pageWidthMM) * 100).rounded())
        let refWidth = PencilKitProjectionView.referenceSize.width
        let delta = SIMD2<Float>(Float(dx * refWidth), Float(dy * refWidth * aspect))

        lock.lock()
        defer { lock.unlock() }
        for (src, dst) in pairs {
            // Re-tessellate text boxes if their rect changed structurally; ink/shapes/images/notes translate in O(1).
            let srcKey = CacheKey(id: src.id, aspectMilli: aspectMilli, widthMilli: widthMilli)
            guard let existing = entries[srcKey], existing.stroke == src else { continue }
            clock &+= 1
            let dstKey = CacheKey(id: dst.id, aspectMilli: aspectMilli, widthMilli: widthMilli)
            let moved = existing.compiled.translated(by: delta, newID: dst.id, updatedSource: dst)
            entries[dstKey] = CacheBox(stroke: dst, compiled: moved, lastUse: clock)
        }
        evictLockedIfNeeded()
    }

    /// Inserts a freshly tessellated stroke directly into the cache (used when lifting a live
    /// stroke so the committed scene reuses it in 0.00 ms with zero re-tessellation!).
    static func store(_ compiled: MetalCompiledStroke, for stroke: InkStroke, aspect: CGFloat,
                      widthMM: CGFloat = InkGeometry.pageWidthMM) {
        installObserverIfNeeded()
        let key = CacheKey(id: stroke.id, aspectMilli: Int((aspect * 1000).rounded()),
                           widthMilli: Int((max(1.0, widthMM) * 100).rounded()))
        lock.lock()
        clock &+= 1
        entries[key] = CacheBox(stroke: stroke, compiled: compiled, lastUse: clock)
        evictLockedIfNeeded()
        lock.unlock()
    }

    /// Returns cached or freshly compiled GPU geometry for `stroke`.
    static func compiled(for stroke: InkStroke, aspect: CGFloat,
                         widthMM: CGFloat = InkGeometry.pageWidthMM) -> MetalCompiledStroke? {
        guard stroke.tool != .eraser, stroke.tool != .lasso else { return nil }
        installObserverIfNeeded()
        let key = CacheKey(id: stroke.id, aspectMilli: Int((aspect * 1000).rounded()),
                           widthMilli: Int((max(1.0, widthMM) * 100).rounded()))

        lock.lock()
        if var hit = entries[key], hit.stroke == stroke {
            clock &+= 1
            hit.lastUse = clock
            entries[key] = hit
            lock.unlock()
            return hit.compiled
        }
        lock.unlock()

        guard let built = MetalStrokeTessellator.compile(stroke, aspect: aspect, widthMM: widthMM) else {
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
        /// V151 (#4): baked text textures carry the page's physical-width
        /// correction, so a format change can never reuse a stale-scale texture.
        let widthBucket: Int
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
    private var templateEntries: [PageTemplateDescriptor: TexEntry] = [:]
    private var totalBytes: Int = 0
    private let maxBytes: Int = 64 * 1024 * 1024
    private var clock: UInt64 = 0
    // V227 (#6): Asynchrone Bild-Texture-Builds (Ruckel-Fix). Exakte Stufen werden
    // nie mehr synchron im Render-Frame aus dem (bis 8192 px großen) Original
    // aufgebaut; stattdessen Fallback auf die nächstniedrigere gecachte Stufe +
    // Hintergrund-Build. Verhindert Frame-Hitches beim Blättern zwischen Seiten
    // mit eigenen Bildern (Vorlagen waren schon immer auf 2048 px gekappt).
    private var imageBuildInFlight: Set<ImageKey> = []
    private let imageBuildQueue = DispatchQueue(
        label: "de.mertastudios.goodnotes.metalImageTextureBuild", qos: .utility)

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
        templateEntries.removeAll(keepingCapacity: false)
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

    /// V227 (#6): Bildstufen wie bei den Seitenhintergrund-Vorlagen hart auf
    /// 2048 px lange Kante gekappt (vorher 3072er Stufe + Original-Fallback bis
    /// 4096 px in `makeTexture`). Kleinere sichtbare Kanten nutzen die kleineren
    /// Stufen; die GPU skaliert die 2048er-Textur bei Bedarf sauber herunter.
    private static func imageBucket(for targetPixelEdge: CGFloat) -> Int {
        if targetPixelEdge <= 512 { return 512 }
        if targetPixelEdge <= 1024 { return 1024 }
        return 2048
    }

    private static func imageKey(for assetID: UUID, cropRect: CGRect?, bucket: Int) -> ImageKey {
        let cr = cropRect ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        return ImageKey(
            assetID: assetID,
            cropX: Int((cr.minX * 1000).rounded()),
            cropY: Int((cr.minY * 1000).rounded()),
            cropW: Int((cr.width * 1000).rounded()),
            cropH: Int((cr.height * 1000).rounded()),
            bucket: bucket
        )
    }

    /// Passt ein anderes Bild-Schlüssel-Feld (gleiches Asset + gleicher Crop)?
    private func sameImageSlot(_ a: ImageKey, _ b: ImageKey) -> Bool {
        a.assetID == b.assetID && a.cropX == b.cropX && a.cropY == b.cropY
            && a.cropW == b.cropW && a.cropH == b.cropH
    }

    /// Baut eine Bild-Textur (blockierend — nur aus dem Hintergrund oder für die
    /// kleine 512er-Vorschau). Ersetzt niedrigere Stufen desselben Slots, stuft
    /// eine bereits vorhandene höhere Stufe niemals herab.
    private func buildImageTexture(key: ImageKey, assetID: UUID, cropRect: CGRect?,
                                   device: MTLDevice) -> MTLTexture? {
        lock.lock()
        if imageEntries[key] != nil {
            imageBuildInFlight.remove(key)
            let tex = imageEntries[key]?.texture
            lock.unlock()
            return tex
        }
        lock.unlock()

        let built: (MTLTexture, Int)?
        if let cgImg = ImageAssetStore.shared.scaledDisplayCGImage(
            for: assetID, cropRect: cropRect, targetPixelEdge: CGFloat(key.bucket)) {
            built = makeTexture(from: cgImg, device: device, mipmapped: true)
        } else {
            built = nil
        }

        lock.lock()
        defer {
            imageBuildInFlight.remove(key)
            lock.unlock()
        }
        guard let (tex, bytes) = built else { return nil }
        if let existing = imageEntries[key] {
            return existing.texture
        }
        // Höhere Stufe desselben Bildes nie durch eine niedrigere ersetzen.
        let sameSlot = imageEntries.keys.filter { sameImageSlot($0, key) }
        if let higher = sameSlot.filter({ $0.bucket > key.bucket }).max(by: { $0.bucket < $1.bucket }),
           let higherEntry = imageEntries[higher] {
            return higherEntry.texture
        }
        // Niedrigere Stufen desselben Bildes sind durch diese Textur ersetzt.
        for old in sameSlot where old.bucket < key.bucket {
            if let oldEntry = imageEntries[old] {
                totalBytes -= oldEntry.byteSize
                imageEntries.removeValue(forKey: old)
            }
        }
        clock &+= 1
        imageEntries[key] = TexEntry(texture: tex, strokeSnapshot: nil, byteSize: bytes, lastUse: clock)
        totalBytes += bytes
        evictLockedIfNeeded()
        return tex
    }

    /// Startet den Hintergrund-Build genau einmal pro Schlüssel.
    private func scheduleImageTextureBuild(key: ImageKey, assetID: UUID, cropRect: CGRect?,
                                           device: MTLDevice) {
        lock.lock()
        if imageEntries[key] != nil || imageBuildInFlight.contains(key) {
            lock.unlock()
            return
        }
        imageBuildInFlight.insert(key)
        lock.unlock()
        imageBuildQueue.async { [weak self] in
            _ = self?.buildImageTexture(key: key, assetID: assetID,
                                        cropRect: cropRect, device: device)
        }
    }

    /// V227 (#6): Warmt die Bild-Texturen einer Seite im Hintergrund vor
    /// (512er-Vorschau sofort nutzbar, 2048er-Endstufe für scharfe Darstellung).
    /// Wird bei jedem `setCommitted` aufgerufen — Dedup macht es nahezu kostenlos.
    func prewarmImageTextures(for strokes: [InkStroke]) {
        guard let device = MetalInkContext.shared?.device else { return }
        for stroke in strokes where stroke.isImage {
            guard let assetID = stroke.imageAssetID else { continue }
            scheduleImageTextureBuild(
                key: Self.imageKey(for: assetID, cropRect: stroke.imageCropRect, bucket: 512),
                assetID: assetID, cropRect: stroke.imageCropRect, device: device)
            scheduleImageTextureBuild(
                key: Self.imageKey(for: assetID, cropRect: stroke.imageCropRect, bucket: 2048),
                assetID: assetID, cropRect: stroke.imageCropRect, device: device)
        }
    }

    func imageTexture(for assetID: UUID, cropRect: CGRect?,
                      targetPixelEdge: CGFloat, device: MTLDevice) -> MTLTexture? {
        let bucket = Self.imageBucket(for: targetPixelEdge)
        let key = Self.imageKey(for: assetID, cropRect: cropRect, bucket: bucket)

        lock.lock()
        if var hit = imageEntries[key] {
            clock &+= 1
            hit.lastUse = clock
            imageEntries[key] = hit
            lock.unlock()
            return hit.texture
        }
        // Fallback: nächstniedrigere (oder kleinste höhere) gecachte Stufe desselben
        // Bildes sofort nutzen, exakte Stufe im Hintergrund bauen — der Render-
        // Frame wartet nie auf einen Multi-Megapixel-Decode + Upload.
        let sameSlot = imageEntries.keys.filter { sameImageSlot($0, key) }
        let fallbackKey: ImageKey? = sameSlot.filter { $0.bucket < bucket }.max(by: { $0.bucket < $1.bucket })
            ?? sameSlot.min(by: { $0.bucket < $1.bucket })
        if let fallbackKey, var hit = imageEntries[fallbackKey] {
            clock &+= 1
            hit.lastUse = clock
            imageEntries[fallbackKey] = hit
            let tex = hit.texture
            lock.unlock()
            scheduleImageTextureBuild(key: key, assetID: assetID,
                                      cropRect: cropRect, device: device)
            return tex
        }
        lock.unlock()

        if bucket == 512 {
            // Kleinste Stufe: begrenzt (~1 MB) einmal synchron bauen, damit das
            // Bild nie leer flackert; alles Größere kommt aus dem Hintergrund.
            lock.lock()
            imageBuildInFlight.insert(key)
            lock.unlock()
            return buildImageTexture(key: key, assetID: assetID,
                                     cropRect: cropRect, device: device)
        }
        // Gar keine Stufe vorhanden: exakte Stufe asynchron bauen und die kleine
        // 512er-Vorschau synchron (begrenzt) bereitstellen.
        scheduleImageTextureBuild(key: key, assetID: assetID,
                                  cropRect: cropRect, device: device)
        let previewKey = Self.imageKey(for: assetID, cropRect: cropRect, bucket: 512)
        scheduleImageTextureBuild(key: previewKey, assetID: assetID,
                                  cropRect: cropRect, device: device)
        lock.lock()
        if var hit = imageEntries[previewKey] {
            clock &+= 1
            hit.lastUse = clock
            imageEntries[previewKey] = hit
            let tex = hit.texture
            lock.unlock()
            return tex
        }
        imageBuildInFlight.insert(previewKey)
        lock.unlock()
        return buildImageTexture(key: previewKey, assetID: assetID,
                                 cropRect: cropRect, device: device)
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

        let key = TextKey(strokeID: stroke.id, bucketScale: bucketScale,
                          widthBucket: Int((max(1.0, InkGeometry.pageWidthMM) * 100).rounded()))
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

    /// V173: Lazily rasterizes & caches the underlying paper template or imported PDF page as a
    /// BGRA8 `MTLTexture` so `highlighter_multiply_fragment` performs true Multiply against paper/PDF.
    func templateTexture(for template: PageTemplateDescriptor, device: MTLDevice) -> MTLTexture? {
        lock.lock()
        if var hit = templateEntries[template] {
            clock &+= 1
            hit.lastUse = clock
            templateEntries[template] = hit
            lock.unlock()
            return hit.texture
        }
        lock.unlock()

        let aspect = max(0.2, template.aspectRatio)
        let maxEdge: CGFloat = template.importedImageID != nil ? 2048 : 1440
        let pixW: Int
        let pixH: Int
        if aspect >= 1.0 {
            pixH = max(2, Int(maxEdge.rounded()))
            pixW = max(2, Int((maxEdge / aspect).rounded()))
        } else {
            pixW = max(2, Int(maxEdge.rounded()))
            pixH = max(2, Int((maxEdge * aspect).rounded()))
        }

        let bytesPerRow = pixW * 4
        var raw = [UInt8](repeating: 255, count: pixH * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

        let drawn: Bool = raw.withUnsafeMutableBytes { buf in
            guard let ptr = buf.baseAddress,
                  let ctx = CGContext(
                    data: ptr, width: pixW, height: pixH, bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow, space: colorSpace, bitmapInfo: bitmapInfo
                  ) else { return false }
            ctx.translateBy(x: 0, y: CGFloat(pixH))
            ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            PageTemplateRenderer.draw(
                template: template,
                in: ctx,
                frame: CGRect(x: 0, y: 0, width: pixW, height: pixH)
            )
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
        clock &+= 1
        templateEntries[template] = TexEntry(texture: tex, strokeSnapshot: nil, byteSize: bytes, lastUse: clock)
        totalBytes += bytes
        evictLockedIfNeeded()
        lock.unlock()
        return tex
    }

    private func evictLockedIfNeeded() {
        while totalBytes > maxBytes {
            let oldestImg = imageEntries.min { $0.value.lastUse < $1.value.lastUse }
            let oldestTxt = textEntries.min { $0.value.lastUse < $1.value.lastUse }
            let oldestTpl = templateEntries.min { $0.value.lastUse < $1.value.lastUse }
            enum Victim { case img(ImageKey), txt(TextKey), tpl(PageTemplateDescriptor) }
            var best: (Victim, UInt64, Int)?
            if let i = oldestImg {
                best = (.img(i.key), i.value.lastUse, i.value.byteSize)
            }
            if let t = oldestTxt, best == nil || t.value.lastUse < best!.1 {
                best = (.txt(t.key), t.value.lastUse, t.value.byteSize)
            }
            if let p = oldestTpl, best == nil || p.value.lastUse < best!.1 {
                best = (.tpl(p.key), p.value.lastUse, p.value.byteSize)
            }
            guard let (victim, _, byteSize) = best else {
                totalBytes = 0
                return
            }
            totalBytes -= byteSize
            switch victim {
            case .img(let k): imageEntries.removeValue(forKey: k)
            case .txt(let k): textEntries.removeValue(forKey: k)
            case .tpl(let k): templateEntries.removeValue(forKey: k)
            }
        }
    }
}

// MARK: - Canonical GPU Stroke Tessellator (1:1 Parity Across Live & Committed)

enum MetalStrokeTessellator {
    /// Compiles any `InkStroke` (ink, shape, table, sticky note, image, text box) into immutable
    /// Metal GPU primitives in canonical reference coordinates (`720 × 720 * aspect`).
    static func compile(_ stroke: InkStroke, aspect: CGFloat,
                        widthMM: CGFloat = InkGeometry.pageWidthMM,
                        isLive: Bool = false,
                        isPredictedTail: Bool = false) -> MetalCompiledStroke? {
        guard stroke.tool != .eraser, stroke.tool != .lasso else { return nil }
        let refWidth = PencilKitProjectionView.referenceSize.width
        let refHeight = refWidth * aspect
        let refSize = CGSize(width: refWidth, height: refHeight)

        // 1. Table (`TableData`) -> Razor-crisp SDF capsules (outer rounded border + inner grid lines).
        if stroke.isTable, let td = stroke.tableData {
            return compileTable(stroke, table: td, refSize: refSize, widthMM: widthMM)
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
        return compileInkStroke(stroke, aspect: aspect, refSize: refSize, isLive: isLive,
                                widthMM: widthMM, isPredictedTail: isPredictedTail)
    }

    // MARK: - Table Compilation

    private static func compileTable(_ stroke: InkStroke, table: TableData,
                                     refSize: CGSize,
                                     widthMM: CGFloat = InkGeometry.pageWidthMM) -> MetalCompiledStroke? {
        guard table.rowCount >= 1, table.columnCount >= 1,
              let xMinN = table.columnPositions.first, let xMaxN = table.columnPositions.last,
              let yMinN = table.rowPositions.first, let yMaxN = table.rowPositions.last else {
            return nil
        }
        let xMin = xMinN * refSize.width
        let xMax = xMaxN * refSize.width
        let yMin = yMinN * refSize.height
        let yMax = yMaxN * refSize.height
        // V151 (#4): table line width in reference space follows the page's physical width.
        let width = max(0.5, refSize.width * CGFloat(max(TableGeometry.minWidthMM, stroke.appearance.widthMM)) / max(1.0, widthMM))
        let radius = Float(width * 0.5)
        let baseColor = PenPalette.color(stroke.appearance.color)
        let rgba8 = MetalColorPack.packRGBA8(baseColor)
        let dimRgba8 = MetalColorPack.packRGBA8(baseColor, alphaMultiplier: 0.28)
        let outerRect = CGRect(x: xMin, y: yMin, width: xMax - xMin, height: yMax - yMin)
        guard outerRect.width > 0.2, outerRect.height > 0.2 else { return nil }
        let cornerR = TableGeometry.outerCornerRadius(for: table, in: CGRect(origin: .zero, size: refSize))

        var capsules: [MetalCapsuleInstance] = []
        capsules.reserveCapacity((table.rowCount + table.columnCount + 2) + 32)
        // V233 (#1): Gedimmte Kopf-Vorschau läuft über den Stencil-Pass (ein
        // Zug) statt über SDF-Kapseln — sonst überlappen die runden Kapsel-
        // Enden der Bogen-Segmente und die Alpha-Addition (0.28) zeigt
        // sichtbare Punkte an der Ecke.
        var stencilTris: [MetalSolidVertex] = []

        @inline(__always) func addDimmedHeader(points: [CGPoint]) {
            appendRoundStencilStroke(points, radius: CGFloat(radius), rgba8: dimRgba8, to: &stencilTris)
        }

        /// Polylinienzug der gedimmten Kopf-Linien (links hoch, Viertel-
        /// bogen um die Ecke, oben weiter) für die Vorschau-Zweige.
        @inline(__always) func dimHeaderPoints(from start: CGPoint,
                                               arcCenter: CGPoint, arcR: CGFloat,
                                               to end: CGPoint) -> [CGPoint] {
            var pts = [start]
            let steps = 6
            for s in 0...steps {
                let a = CGFloat.pi + (CGFloat.pi / 2) * CGFloat(s) / CGFloat(steps)
                pts.append(CGPoint(x: arcCenter.x + arcR * cos(a), y: arcCenter.y + arcR * sin(a)))
            }
            pts.append(end)
            return pts
        }

        @inline(__always) func addSeg(_ a: CGPoint, _ b: CGPoint, colorPacked: UInt32 = rgba8) {
            capsules.append(MetalCapsuleInstance(
                p0: SIMD2<Float>(Float(a.x), Float(a.y)),
                p1: SIMD2<Float>(Float(b.x), Float(b.y)),
                r0: radius, r1: radius,
                arcStart: 0, arcEnd: 0, dashPeriod: 0, dashOn: 0, rgba8: colorPacked
            ))
        }

        // V228 (#3a/#3b): Tabellenkopf — ist der Kopf entfernt (oder wird die
        // Vorschau gedimmt gezeigt), läuft die Außenborder als Schleife um die
        // Aussparung des ersten Feldes (oben + links fehlen, die beiden neuen
        // Innenecken abgerundet) — exakt wie `TableGeometry.gridPath`. Vorher
        // ignorierte der Tessellator `headerRemoved`/`dimmedHeaderLines`
        // komplett: Die Kopf-Linien wurden beim Anklicken nicht gedimmt
        // (#3a) und blieben nach „Ja" sichtbar + bildeten eine unsichtbare
        // Tap-Mauer über dem ersten Feld (#3b).
        // V231 (#4): Die Aussparungs-Schleife gilt NUR für den wirklich
        // entfernten Kopf (wie `gridPath`). Die Vorschau (dimmedHeaderLines)
        // behält die normale abgerundete Border und zeichnet die Kopf-Linien
        // gedimmt darüber — vorher „verrutschte" die Abrundung oben links
        // schon beim Anklicken (Renderer waren sich uneinig).
        let headerGap = table.isHeaderRemoved
            && table.rowCount >= 2 && table.columnCount >= 2
        let headX1 = table.columnCount >= 2 ? table.columnPositions[1] * refSize.width : xMax
        let headY1 = table.rowCount >= 2 ? table.rowPositions[1] * refSize.height : yMax

        @inline(__always) func addArc(_ center: CGPoint, _ r: CGFloat, _ startA: CGFloat, _ endA: CGFloat,
                                      colorPacked: UInt32 = rgba8) {
            guard r > 0.2 else { return }
            let steps = 6
            var prev = CGPoint(x: center.x + r * cos(startA), y: center.y + r * sin(startA))
            for s in 1...steps {
                let a = startA + (endA - startA) * CGFloat(s) / CGFloat(steps)
                let next = CGPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
                addSeg(prev, next, colorPacked: colorPacked)
                prev = next
            }
        }

        if headerGap {
            let r = max(0, cornerR)
            // Äußere Schleife um die Kopf-Aussparung (wie gridPath).
            addSeg(CGPoint(x: headX1 + r, y: yMin), CGPoint(x: xMax - r, y: yMin))
            addArc(CGPoint(x: xMax - r, y: yMin + r), r, -.pi / 2, 0)
            addSeg(CGPoint(x: xMax, y: yMin + r), CGPoint(x: xMax, y: yMax - r))
            addArc(CGPoint(x: xMax - r, y: yMax - r), r, 0, .pi / 2)
            addSeg(CGPoint(x: xMax - r, y: yMax), CGPoint(x: xMin + r, y: yMax))
            addArc(CGPoint(x: xMin + r, y: yMax - r), r, .pi / 2, .pi)
            addSeg(CGPoint(x: xMin, y: yMax - r), CGPoint(x: xMin, y: headY1 + r))
            addArc(CGPoint(x: xMin + r, y: headY1 + r), r, .pi, 1.5 * .pi)
            // V234 (#1): Innere Ecke (headX1, headY1) unten rechts des früheren
            // Kopf-Feldes ECKIG (wie `gridPath`) — keine Arc-Rundung.
            addSeg(CGPoint(x: xMin + r, y: headY1), CGPoint(x: headX1, y: headY1))
            addSeg(CGPoint(x: headX1, y: headY1), CGPoint(x: headX1, y: yMin + r))
            addArc(CGPoint(x: headX1 + r, y: yMin + r), r, .pi, 1.5 * .pi)
            // V232 (#2): Wiederherstellen-Vorschau — die zurückkehrenden
            // Kopf-Linien (oben/links inkl. Ecke) gedimmt einblenden.
            // V233 (#1): als ein Stencil-Zug (keine Doppel-Alpha-Punkte an der Ecke).
            if table.dimmedHeaderLines {
                addDimmedHeader(points: dimHeaderPoints(
                    from: CGPoint(x: xMin, y: headY1),
                    arcCenter: CGPoint(x: xMin + r, y: yMin + r), arcR: r,
                    to: CGPoint(x: headX1, y: yMin)))
            }
        } else if cornerR > 0.2 {
            let r = cornerR
            // V232 (#2): In der Entfernen-Vorschau fehlen die Kopf-Linien in
            // der Haupt-Border (sie werden unten gedimmt gezeichnet) — sonst
            // lägen sie deckend unter der Dimmschicht.
            let headerPreview = table.dimmedHeaderLines && !table.isHeaderRemoved
                && table.rowCount >= 2 && table.columnCount >= 2
            addSeg(CGPoint(x: headerPreview ? headX1 : xMin + r, y: yMin), CGPoint(x: xMax - r, y: yMin))
            addArc(CGPoint(x: xMax - r, y: yMin + r), r, -.pi / 2, 0)
            addSeg(CGPoint(x: xMax, y: yMin + r), CGPoint(x: xMax, y: yMax - r))
            addArc(CGPoint(x: xMax - r, y: yMax - r), r, 0, .pi / 2)
            addSeg(CGPoint(x: xMax - r, y: yMax), CGPoint(x: xMin + r, y: yMax))
            addArc(CGPoint(x: xMin + r, y: yMax - r), r, .pi / 2, .pi)
            addSeg(CGPoint(x: xMin, y: yMax - r), CGPoint(x: xMin, y: headerPreview ? headY1 : yMin + r))
            if !headerPreview {
                addArc(CGPoint(x: xMin + r, y: yMin + r), r, .pi, 1.5 * .pi)
            }
            // V231 (#4): Vorschau beim Entfernen-Bestätigungsfenster — normale
            // Border, die beiden Kopf-Linien gedimmt darüber.
            // V232 (#2): Linien um die Eckenrundung gekürzt + Bogen wie die
            // Border — vorher trafen zwei Volllinien eckig im Rundungsbereich.
            // V233 (#1): als ein Stencil-Zug (keine Doppel-Alpha-Punkte an der Ecke).
            if table.dimmedHeaderLines && !table.isHeaderRemoved,
               table.rowCount >= 2, table.columnCount >= 2 {
                addDimmedHeader(points: dimHeaderPoints(
                    from: CGPoint(x: xMin, y: headY1),
                    arcCenter: CGPoint(x: xMin + r, y: yMin + r), arcR: r,
                    to: CGPoint(x: headX1, y: yMin)))
            }
        } else {
            // V232 (#2): Vorschau-Auslassung wie im gerundeten Zweig.
            let headerPreview = table.dimmedHeaderLines && !table.isHeaderRemoved
                && table.rowCount >= 2 && table.columnCount >= 2
            addSeg(CGPoint(x: headerPreview ? headX1 : xMin, y: yMin), CGPoint(x: xMax, y: yMin))
            addSeg(CGPoint(x: xMax, y: yMin), CGPoint(x: xMax, y: yMax))
            addSeg(CGPoint(x: xMax, y: yMax), CGPoint(x: xMin, y: yMax))
            addSeg(CGPoint(x: xMin, y: yMax), CGPoint(x: xMin, y: headerPreview ? headY1 : yMin))
            // V231 (#4): s. o. — Vorschau mit gedimmten Kopf-Linien.
            // V233 (#1): Eckpunkt als ein Stencil-Zug → keine Doppel-Alpha-Punkte.
            if table.dimmedHeaderLines && !table.isHeaderRemoved,
               table.rowCount >= 2, table.columnCount >= 2 {
                addDimmedHeader(points: [
                    CGPoint(x: headX1, y: yMin),
                    CGPoint(x: xMin, y: yMin),
                    CGPoint(x: xMin, y: headY1)
                ])
            }
        }

        // Interior horizontal & vertical grid lines (skipping removed dividers, dimming preview divider)
        if table.rowCount > 1 {
            for r in 1..<table.rowCount {
                let y = table.rowPositions[r] * refSize.height
                var cStart: Int? = nil
                for c in 0..<table.columnCount {
                    let seg = TableRemovedDivider(axis: .horizontal, lineIndex: r, spanIndex: c)
                    // V232 (#2): Segment unter (0,0) gehört bei entferntem Kopf
                    // zur Aussparungs-Border — als Volllinie überspringen.
                    let isRemoved = table.isDividerRemoved(seg)
                        || (headerGap && r == 1 && c == 0)
                    let isDimmed = (table.dimmedDivider == seg)
                    if !isRemoved && !isDimmed {
                        if cStart == nil { cStart = c }
                    } else {
                        if let s = cStart {
                            addSeg(CGPoint(x: table.columnPositions[s] * refSize.width, y: y),
                                   CGPoint(x: table.columnPositions[c] * refSize.width, y: y))
                            cStart = nil
                        }
                        if isDimmed {
                            addSeg(CGPoint(x: table.columnPositions[c] * refSize.width, y: y),
                                   CGPoint(x: table.columnPositions[c + 1] * refSize.width, y: y),
                                   colorPacked: dimRgba8)
                        }
                    }
                }
                if let s = cStart {
                    addSeg(CGPoint(x: table.columnPositions[s] * refSize.width, y: y),
                           CGPoint(x: xMax, y: y))
                }
            }
        }
        if table.columnCount > 1 {
            for c in 1..<table.columnCount {
                let x = table.columnPositions[c] * refSize.width
                var rStart: Int? = nil
                for r in 0..<table.rowCount {
                    let seg = TableRemovedDivider(axis: .vertical, lineIndex: c, spanIndex: r)
                    // V232 (#2): s. o. — Segment rechts von (0,0) überspringen.
                    let isRemoved = table.isDividerRemoved(seg)
                        || (headerGap && c == 1 && r == 0)
                    let isDimmed = (table.dimmedDivider == seg)
                    if !isRemoved && !isDimmed {
                        if rStart == nil { rStart = r }
                    } else {
                        if let s = rStart {
                            addSeg(CGPoint(x: x, y: table.rowPositions[s] * refSize.height),
                                   CGPoint(x: x, y: table.rowPositions[r] * refSize.height))
                            rStart = nil
                        }
                        if isDimmed {
                            addSeg(CGPoint(x: x, y: table.rowPositions[r] * refSize.height),
                                   CGPoint(x: x, y: table.rowPositions[r + 1] * refSize.height),
                                   colorPacked: dimRgba8)
                        }
                    }
                }
                if let s = rStart {
                    addSeg(CGPoint(x: x, y: table.rowPositions[s] * refSize.height),
                           CGPoint(x: x, y: yMax))
                }
            }
        }

        let pad = width + 2
        return MetalCompiledStroke(
            sourceID: stroke.id,
            layer: 1,
            noteParent: stroke.noteParent,
            isTable: true,
            bounds: outerRect.insetBy(dx: -pad, dy: -pad),
            stencilTriangles: stencilTris,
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

    // MARK: - Sticky Note Compilation (Pre-Metal Design Parity)

    /// A convex, consistently oriented rounded-rectangle polygon in canonical
    /// reference coordinates.  Both note states use this continuous sheet;
    /// the fold is painted separately and never cuts the body or its clip mask.
    private static func roundedRectPolygon(_ rect: CGRect, radius: CGFloat,
                                           steps: Int = 5) -> [CGPoint] {
        guard rect.width > 0, rect.height > 0 else { return [] }
        let r = max(0, min(radius, min(rect.width, rect.height) * 0.5))
        if r < 0.2 {
            return [
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.minY)
            ]
        }
        let arcSteps = max(1, steps)
        var points: [CGPoint] = []
        points.reserveCapacity((arcSteps + 1) * 4)
        func append(_ point: CGPoint) {
            if let last = points.last,
               hypot(last.x - point.x, last.y - point.y) < 0.0001 { return }
            points.append(point)
        }
        func arc(center: CGPoint, start: CGFloat, end: CGFloat) {
            for step in 0...arcSteps {
                let angle = start + (end - start) * CGFloat(step) / CGFloat(arcSteps)
                append(CGPoint(x: center.x + r * cos(angle),
                               y: center.y + r * sin(angle)))
            }
        }
        // Top-right -> bottom-right -> bottom-left -> top-left.  Keeping one
        // orientation makes the polygon suitable for convex clipping as well
        // as for the triangle fan used by the note stencil.
        arc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
            start: -.pi / 2, end: 0)
        arc(center: CGPoint(x: rect.maxX - r, y: rect.maxY - r),
            start: 0, end: .pi / 2)
        arc(center: CGPoint(x: rect.minX + r, y: rect.maxY - r),
            start: .pi / 2, end: .pi)
        arc(center: CGPoint(x: rect.minX + r, y: rect.minY + r),
            start: .pi, end: 1.5 * .pi)
        if points.count > 1,
           hypot(points[0].x - points[points.count - 1].x,
                 points[0].y - points[points.count - 1].y) < 0.0001 {
            points.removeLast()
        }
        return points
    }

    /// Sutherland–Hodgman clipping for the convex note sheet.  It keeps the
    /// fold's shadow inside the continuous paper instead of painting a dark
    /// triangle outside the note at the lower-right edge.
    private static func clipConvexPolygon(_ subject: [CGPoint],
                                          to clip: [CGPoint]) -> [CGPoint] {
        guard subject.count >= 3, clip.count >= 3 else { return [] }
        var clipPolygon = clip
        var area: CGFloat = 0
        for index in clip.indices {
            let a = clip[index]
            let b = clip[(index + 1) % clip.count]
            area += a.x * b.y - b.x * a.y
        }
        if area < 0 { clipPolygon.reverse() }

        var output = subject
        for index in clipPolygon.indices {
            let a = clipPolygon[index]
            let b = clipPolygon[(index + 1) % clipPolygon.count]
            let input = output
            output.removeAll()
            guard !input.isEmpty else { break }
            func distance(_ point: CGPoint) -> CGFloat {
                (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
            }
            var previous = input[input.count - 1]
            var previousDistance = distance(previous)
            var previousInside = previousDistance >= -0.0001
            for current in input {
                let currentDistance = distance(current)
                let currentInside = currentDistance >= -0.0001
                if currentInside != previousInside {
                    let denominator = previousDistance - currentDistance
                    if abs(denominator) > 0.000001 {
                        let t = previousDistance / denominator
                        output.append(CGPoint(
                            x: previous.x + (current.x - previous.x) * t,
                            y: previous.y + (current.y - previous.y) * t))
                    }
                }
                if currentInside { output.append(current) }
                previous = current
                previousDistance = currentDistance
                previousInside = currentInside
            }
        }
        return output.count >= 3 ? output : []
    }

    private static func expandedTriangle(_ triangle: [CGPoint], by amount: CGFloat) -> [CGPoint] {
        guard triangle.count == 3 else { return [] }
        let center = CGPoint(
            x: (triangle[0].x + triangle[1].x + triangle[2].x) / 3,
            y: (triangle[0].y + triangle[1].y + triangle[2].y) / 3)
        return triangle.map { point in
            let dx = point.x - center.x
            let dy = point.y - center.y
            let length = hypot(dx, dy)
            guard length > 0.0001 else { return point }
            return CGPoint(x: point.x + dx / length * amount,
                           y: point.y + dy / length * amount)
        }
    }

    private static func compileStickyNote(_ stroke: InkStroke, refSize: CGSize) -> MetalCompiledStroke? {
        let normRect = StickyNoteGeometry.rect(stroke)
        guard normRect.width > 1e-5, normRect.height > 1e-5 else { return nil }
        let rect = CGRect(x: normRect.minX * refSize.width, y: normRect.minY * refSize.height,
                          width: normRect.width * refSize.width, height: normRect.height * refSize.height)
        let baseColor = PenPalette.color(stroke.appearance.color)
        let collapsed = stroke.noteCollapsed
        let metricScale = max(0.25, refSize.width / 720)

        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        if !baseColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            var white: CGFloat = 0.8
            baseColor.getWhite(&white, alpha: &alpha)
            red = white; green = white; blue = white
        }
        let foldedColor = UIColor(red: red * 0.74, green: green * 0.74, blue: blue * 0.74, alpha: 1.0)
        let outlineColor = UIColor(red: red * 0.52, green: green * 0.52, blue: blue * 0.52, alpha: 1.0)
        let radius = StickyNoteGeometry.cornerRadius(
            in: rect, collapsed: collapsed, frameWidth: refSize.width)
        let body = roundedRectPolygon(rect, radius: radius)
        guard body.count >= 3 else { return nil }

        // A small stack of convex silhouettes approximates the Core Graphics
        // blur without translucent fan overlaps within any one shadow layer.
        // The body is painted afterwards, so only the exterior remains visible.
        var shadowTris: [MetalSolidVertex] = []
        let shadowLayers: [(expand: CGFloat, alpha: CGFloat)] = [
            (6, 0.04), (3, 0.05), (0, 0.08)
        ]
        for layer in shadowLayers {
            let expand = layer.expand * metricScale
            let shadowRect = rect.insetBy(dx: -expand, dy: -expand)
            let polygon = roundedRectPolygon(shadowRect, radius: radius + expand)
            let rgba = MetalColorPack.packRGBA8(r: 0, g: 0, b: 0, a: layer.alpha)
            appendConvexFan(polygon, rgba8: rgba,
                            offset: SIMD2<Float>(0, Float(3 * metricScale)), to: &shadowTris)
        }

        var solidTris: [MetalSolidVertex] = []
        appendConvexFan(body, rgba8: MetalColorPack.packRGBA8(baseColor), to: &solidTris)

        if collapsed {
            // V50/V52: the heavier inset outline is painted first and the dark
            // flap covers it naturally; never route the outline over the flap.
            let inset = 1.5 * metricScale
            let outlineRect = rect.insetBy(dx: inset, dy: inset)
            if outlineRect.width > 0.5, outlineRect.height > 0.5 {
                let outlineRadius = min(3 * metricScale,
                                        outlineRect.width / 5, outlineRect.height / 5)
                let outline = roundedRectPolygon(outlineRect, radius: outlineRadius)
                let outlineWidth = max(1.0, 2.4 * metricScale)
                // The outline is opaque, so overlapping round joins have the
                // same colour and do not create a translucent double-blend.
                // Close the loop explicitly; the fold is appended afterwards.
                appendRoundStencilStroke(
                    outline + [outline[0]], radius: outlineWidth * 0.5,
                    rgba8: MetalColorPack.packRGBA8(outlineColor), to: &solidTris)
            }
        }

        let fold = StickyNoteGeometry.foldSize(
            in: rect, collapsed: collapsed, frameWidth: refSize.width)
        let triangle = StickyNoteGeometry.foldTriangle(in: rect, size: fold)
        if triangle.count == 3 {
            // The CPU renderer clips the flap shadow to the sheet.  Clip both
            // shadow layers here too, then paint the sharp dark flap last.
            let offset = SIMD2<Float>(Float(metricScale), Float(2 * metricScale))
            let wide = expandedTriangle(triangle, by: 4 * metricScale).map {
                CGPoint(x: $0.x + CGFloat(offset.x), y: $0.y + CGFloat(offset.y))
            }
            appendConvexFan(clipConvexPolygon(wide, to: body),
                            rgba8: MetalColorPack.packRGBA8(r: 0, g: 0, b: 0, a: 0.10),
                            to: &solidTris)
            let shifted = triangle.map {
                CGPoint(x: $0.x + CGFloat(offset.x), y: $0.y + CGFloat(offset.y))
            }
            appendConvexFan(clipConvexPolygon(shifted, to: body),
                            rgba8: MetalColorPack.packRGBA8(r: 0, g: 0, b: 0, a: 0.18),
                            to: &solidTris)
            let foldRGBA = MetalColorPack.packRGBA8(foldedColor)
            // Like the CPU/export paths, clip the visible flap itself to the
            // rounded sheet; otherwise its right/bottom edges can leak through
            // the rounded corner even though the shadow was clipped.
            appendConvexFan(clipConvexPolygon(triangle, to: body),
                            rgba8: foldRGBA, to: &solidTris)
        }

        // Bit-7 clipping uses the same continuous silhouette as the painted
        // body.  Collapsed notes do not render children, but retaining the mask
        // keeps selection/live override paths consistent if their state changes.
        var clipPositions: [SIMD2<Float>] = []
        let center = SIMD2<Float>(Float(rect.midX), Float(rect.midY))
        clipPositions.reserveCapacity(body.count * 3)
        for index in body.indices {
            let a = body[index]
            let b = body[(index + 1) % body.count]
            clipPositions.append(center)
            clipPositions.append(SIMD2<Float>(Float(a.x), Float(a.y)))
            clipPositions.append(SIMD2<Float>(Float(b.x), Float(b.y)))
        }

        let shadowBounds = 20 * metricScale + 4
        return MetalCompiledStroke(
            sourceID: stroke.id,
            layer: 1,
            noteParent: nil,
            isNote: true,
            noteCollapsed: collapsed,
            bounds: rect.insetBy(dx: -shadowBounds, dy: -shadowBounds),
            shadowTriangles: shadowTris,
            solidTriangles: solidTris,
            noteClipPositions: clipPositions
        )
    }

    // MARK: - Ink Stroke Compilation (All Pens, Highlighter, Tape, Crayon, Shapes, Arrows)

    private static func compileInkStroke(
        _ stroke: InkStroke,
        aspect: CGFloat,
        refSize: CGSize,
        isLive: Bool,
        widthMM: CGFloat = InkGeometry.pageWidthMM,
        isPredictedTail: Bool = false
    ) -> MetalCompiledStroke? {
        let appearance = stroke.appearance
        let color = PenPalette.color(appearance.color)
        let layer = 1
        let mm = max(0.1, appearance.widthMM)
        // V151 (#4): mm resolve against the page's physical width (A5 = 148 stays exact).
        let width = max(0.05, CGFloat(mm) / max(1.0, widthMM) * refSize.width)
        let alpha: CGFloat = stroke.tool == .highlighter
            ? min(0.78, max(0.58, CGFloat(appearance.markerOpacity) * 1.28))
            : 1.0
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

        var points: [CGPoint]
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
            // Merge stationary micro-jitter samples while preserving exact per-sample
            // indices into `stroke.samples` and retaining full curve/hatch detail.
            let mergeDist: CGFloat = 0.35
            var mergedPts: [CGPoint] = []
            var mergedSrc: [Int] = []
            mergedPts.reserveCapacity(points.count)
            mergedSrc.reserveCapacity(points.count)
            var runLast = 0
            var lastKept = points[0]
            for i in 1..<points.count {
                if hypot(points[i].x - lastKept.x, points[i].y - lastKept.y) >= mergeDist {
                    mergedPts.append(lastKept)
                    mergedSrc.append(sourceIndices.indices.contains(runLast) ? sourceIndices[runLast] : 0)
                    lastKept = points[i]
                    runLast = i
                }
            }
            mergedPts.append(lastKept)
            mergedSrc.append(sourceIndices.last ?? 0)
            return compileCrayon(
                stroke: stroke, points: mergedPts, sourceIndices: mergedSrc,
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
                // V155 (P7 tape): the shadow alpha is HALVED (0.22 -> 0.12).
                // Drawing a second tape stroke over the same spot used to
                // visibly double the shadow, because every stroke carries its
                // own translucent shadow ribbon and the renderer's blend/stencil
                // states are frozen (AgentHistory "nicht anfassen"). At 0.12 the
                // doubled overlap stays at or below the old single-shadow level,
                // so repeat passes no longer darken "an einigen Stellen".
                let shadowRGBA = MetalColorPack.packRGBA8(r: 0.5, g: 0.5, b: 0.5, a: 0.12)
                let fillRGBA = MetalColorPack.packRGBA8(color, alphaMultiplier: 1.0)
                let shadowOff = SIMD2<Float>(0, 1.5)
                // V116: Shadow as ONE ribbon (quad strip + end caps) so
                // overlapping translucent fans no longer show oval steps.
                // V154 (P7): the ribbon is now built from the RAW footprint
                // rings, not the hull polygons — hulls double-covered every
                // joint (uneven, patchy transparency) and their "caps" made
                // the shadow look detached at the line's start and end. The
                // ring ribbon connects cleanly from the first to the last
                // point with one uniform alpha. Fill stays opaque hull fans.
                let shadowRings = TapeNib.outlineRings(points: tapePoints,
                                                       height: max(8, width),
                                                       rolls: tapeRolls)
                appendTapeRibbonTriangles(outlines: shadowRings.isEmpty ? polygons : shadowRings,
                                          offset: shadowOff,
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
                points: points, color: appearance.interiorColor(color), fillOpacity: appearance.fillOpacity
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
        // V189 (#3): Geometric shapes other than straight `.line` automatically switch to the
        // smooth round highlighter tip.
        if MarkerNib.usesRoundedNib(for: stroke) {
            let rolls: [CGFloat]
            if stroke.shape?.kind == .line, let last = points.last {
                let direction = atan2(last.y - first.y, last.x - first.x)
                let snappedRoll = MarkerNib.straightLineRoll(
                    direction: direction,
                    samples: stroke.samples,
                    reactToRotation: appearance.reactToRotation,
                    lockedThinEdge: stroke.shape?.markerThinEdge)
                rolls = Array(repeating: snappedRoll, count: points.count)
            } else {
                rolls = sourceIndices.map { index in
                    (appearance.reactToRotation ? -CGFloat(stroke.samples[index].roll) : 0) + .pi / 2
                }
            }
            let polygons = MarkerNib.sweptPolygons(points: points, inkWidth: width, rolls: rolls)
            let rgba = MetalColorPack.packRGBA8(color, alphaMultiplier: alpha)
            var stencilTris: [MetalSolidVertex] = []
            for poly in polygons { appendConvexFan(poly, rgba8: rgba, to: &stencilTris) }
            // V188 (#4): Route highlighter closed-shape fill through the SAME stencil-protected
            // True Multiply pass AFTER the outline so border pixels (already stamped with `ref`)
            // NEVER double-blend with the interior fill and every interior pixel is 100% uniform!
            let fillBounds = appendHighlighterShapeFillTriangles(
                stroke: stroke, points: points, color: color,
                outlineAlpha: alpha, to: &stencilTris
            )
            var bounds = polygonsBounds(polygons).insetBy(dx: -3, dy: -3)
            if !fillBounds.isNull { bounds = bounds.union(fillBounds) }
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: layer, noteParent: stroke.noteParent,
                isHighlighter: true,
                isPredictedTail: isPredictedTail,
                bounds: bounds,
                stencilTriangles: stencilTris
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
            var cleanPts: [CGPoint] = [points[0]]
            var cleanForces: [CGFloat] = [forces[0]]
            var cleanRolls: [CGFloat] = [rolls[0]]
            for i in 1..<points.count {
                let prev = cleanPts[cleanPts.count - 1]
                if hypot(points[i].x - prev.x, points[i].y - prev.y) >= 0.12 {
                    cleanPts.append(points[i])
                    cleanForces.append(forces[i])
                    cleanRolls.append(rolls[i])
                } else if i == points.count - 1 {
                    cleanForces[cleanForces.count - 1] = forces[i]
                    cleanRolls[cleanRolls.count - 1] = rolls[i]
                }
            }
            let dense = densifyNibPoints(cleanPts, forces: cleanForces, rolls: cleanRolls)
            let rgba = MetalColorPack.packRGBA8(color, alphaMultiplier: 1.0)
            let refScale = 720.0 / max(1.0, refSize.width)
            let (solidTris, ribbonBounds) = buildFountainRibbon(
                points: dense.points, forces: dense.forces, rolls: dense.rolls, baseWidth: width,
                pressure: appearance.pressure, rounding: appearance.rounding,
                sharpness: appearance.sharpness, rotates: appearance.fountainRotation,
                taperStart: !isPredictedTail, taperEnd: true, rgba8: rgba, referenceScale: refScale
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
                initialForce: isPredictedTail ? nil : 0,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect,
                applyHoverStartRamp: !isPredictedTail
            )
            var cleanPts: [CGPoint] = [points[0]]
            var cleanWidths: [CGFloat] = [widths[0]]
            for i in 1..<points.count {
                let prev = cleanPts[cleanPts.count - 1]
                if hypot(points[i].x - prev.x, points[i].y - prev.y) >= 0.12 {
                    cleanPts.append(points[i])
                    cleanWidths.append(widths[i])
                } else if i == points.count - 1 {
                    cleanWidths[cleanWidths.count - 1] = widths[i]
                }
            }
            let denseW = densifyNibWidths(cleanPts, widths: cleanWidths)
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
                alpha: alpha, layer: layer, isHighlighter: isHighlighter,
                isPredictedTail: isPredictedTail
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

        let (fillFan, baseFillBounds, fillRGBA): ([SIMD2<Float>], CGRect, UInt32) = isHighlighter
            ? ([], .null, 0)
            : buildOptionalShapeFillFan(stroke: stroke, points: curvePoints, color: color)
        var fillBounds = baseFillBounds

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
        // V188 (#4): Append ear-clipped interior fill AFTER the round highlighter outline inside
        // the SAME stencil-protected True Multiply pass so outline + interior never double-blend!
        if isHighlighter {
            let hlFillBounds = appendHighlighterShapeFillTriangles(
                stroke: stroke, points: curvePoints, color: color,
                outlineAlpha: alpha, to: &stencilTris
            )
            if !hlFillBounds.isNull {
                fillBounds = fillBounds.isNull ? hlFillBounds : fillBounds.union(hlFillBounds)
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
            isHighlighter: isHighlighter,
            isPredictedTail: isPredictedTail,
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
        // Deterministic per-stroke grain phase derived from stroke UUID so identical strokes
        // always render with the exact same wax grain pattern.
        let uuidBytes = stroke.id.uuid
        let seedInt = UInt32(uuidBytes.0) ^ (UInt32(uuidBytes.1) << 8) ^ (UInt32(uuidBytes.2) << 16)
        let strokeSeed = Float(seedInt % 1024) / 64.0

        // V158 (P7 #2/#3): one sample record now carries the FULL contact oval
        // (major/minor + azimuth) plus a per-sample pigment alpha.
        // #2 — the ribbon used to sweep a single `majorRadius` along the path
        // normal: a plain CIRCLE that merely grew wider while tilting instead
        // of stretching into the ELLIPSE the hover preview stamps ("sich zu
        // einem größeren Kreis statt einer Ellipse"). The oval below is the
        // exact ellipse `PencilGrain.draw` dabs (major axis along the
        // azimuth), so preview and rendered stroke finally share one shape.
        // #3 — the fragment shader's waxFill floor (0.52) ignored the gated
        // strength attribute, so feather-light touches stayed just as dense
        // as firm presses ("zu stark ohne Druck"). The shared visibility gate
        // now ALSO scales the per-vertex pigment alpha: the 0.30 floor keeps
        // a resting touch faint-but-visible, a real press stays 100% intact.
        struct CrayonSample {
            var major: CGFloat
            var minor: CGFloat
            var phi: CGFloat
            var strength: Float
            var tilt: Float
            var alphaScale: CGFloat
            var alpha8: UInt32
        }

        // V189 (#5): Only substitute a 0.30 fallback force when the ENTIRE stroke lacks pressure
        // data (e.g. finger/capacitive stylus). On Apple Pencil strokes that DO carry pressure,
        // a trailing `force == 0` sample on lift MUST stay light instead of spiking UP to 0.30
        // and darkening the end of the line!
        let strokeHasPressure = stroke.samples.contains { $0.force > 0.0001 }

        func sampleAt(_ idx: Int) -> CrayonSample {
            let srcIdx = sourceIndices.indices.contains(idx) ? sourceIndices[idx] : 0
            let clampedSrc = min(max(0, srcIdx), stroke.samples.count - 1)
            let s = stroke.samples[clampedSrc]
            let rawForce = CGFloat(s.force)
            let effForce: CGFloat
            if !appearance.pencilPressure {
                effForce = 0.68
            } else if strokeHasPressure {
                effForce = max(0, min(1, rawForce))
            } else {
                effForce = 0.30
            }
            let metrics = PencilGrain.stampMetrics(
                diameter: baseWidth,
                altitude: max(0.18, min(.pi / 2, CGFloat(s.altitude))),
                force: effForce,
                pressureEnabled: appearance.pencilPressure,
                tiltEnabled: appearance.pencilTilt)
            let gate = PencilGrain.pressureVisibilityGate(metrics.strength)
            // V189 (#5): Pressing harder adds moderately more wax visibility & grain particles
            // without overdoing light/resting strokes.
            let firmPress = pow(max(0, min(1, (metrics.strength - 0.30) / 0.70)), 1.25)
            let boostedStrength = min(1.0, metrics.strength * 0.86 + 0.14 + firmPress * 0.14)
            let gatedStrength = min(1.0, boostedStrength * (0.62 + 0.38 * gate) + firmPress * 0.06)
            let alphaScale = min(1.0, 0.70 + 0.30 * gate + firmPress * 0.06)
            return CrayonSample(
                major: max(0.75, metrics.majorRadius),
                minor: max(0.75, metrics.minorRadius),
                phi: appearance.pencilTilt ? CGFloat(s.azimuth) : 0,
                strength: Float(gatedStrength),
                tilt: Float(metrics.tilt),
                alphaScale: alphaScale,
                alpha8: MetalColorPack.packRGBA8(color, alphaMultiplier: alphaScale)
            )
        }

        /// True ellipse boundary offset for outward normal (dx, dy): guaranteed to lie
        /// strictly on the exact tilted oval `(major, minor, phi)`, eliminating the
        /// pinched two-blob hippopede artifact on wide tilted hatching strokes.
        func ellipseOffset(_ m: CrayonSample, _ dx: CGFloat, _ dy: CGFloat) -> SIMD2<Float> {
            let off = ellipseSupportOffset(
                normal: CGPoint(x: dx, y: dy),
                major: max(0.75, m.major),
                minor: max(0.75, m.minor),
                cosA: cos(m.phi),
                sinA: sin(m.phi)
            )
            return SIMD2<Float>(Float(off.x), Float(off.y))
        }

        /// Scalar support projection along unit direction (dx, dy), used strictly for
        /// bisector miter-length clamping on inside turns.
        func support(_ m: CrayonSample, _ dx: CGFloat, _ dy: CGFloat) -> CGFloat {
            let ux = cos(m.phi), uy = sin(m.phi)
            let vx = -uy, vy = ux
            let un = ux * dx + uy * dy
            let vn = vx * dx + vy * dy
            return max(0.75, sqrt(m.major * m.major * un * un + m.minor * m.minor * vn * vn))
        }

        func appendOvalDot(at p: SIMD2<Float>, sample m: CrayonSample) {
            let packedW = MetalCrayonVertex.packLeadWidth(baseWidth)
            let center = MetalCrayonVertex(
                position: p, across: 0,
                strength: m.strength, tilt: m.tilt, seed: strokeSeed, rgba8: m.alpha8,
                leadWidthPacked: packedW)
            let segs = 24
            verts.reserveCapacity(segs * 3)
            for i in 0..<segs {
                let a0 = Float(i) * (2.0 * .pi / Float(segs))
                let a1 = Float(i + 1) * (2.0 * .pi / Float(segs))
                let o0 = ellipseOffset(m, CGFloat(cos(a0)), CGFloat(sin(a0)))
                let o1 = ellipseOffset(m, CGFloat(cos(a1)), CGFloat(sin(a1)))
                verts.append(center)
                verts.append(MetalCrayonVertex(
                    position: p + o0, across: 0.995, strength: m.strength, tilt: m.tilt,
                    seed: strokeSeed, rgba8: m.alpha8, leadWidthPacked: packedW))
                verts.append(MetalCrayonVertex(
                    position: p + o1, across: 0.995, strength: m.strength, tilt: m.tilt,
                    seed: strokeSeed, rgba8: m.alpha8, leadWidthPacked: packedW))
            }
        }

        var verts: [MetalCrayonVertex] = []
        var maxR: CGFloat = 1

        if points.count == 1 {
            let m = sampleAt(0)
            maxR = m.major
            appendOvalDot(at: SIMD2<Float>(Float(points[0].x), Float(points[0].y)), sample: m)
            let pad = maxR + max(6.0, maxR * 0.25)
            let bounds = CGRect(x: points[0].x - pad, y: points[0].y - pad,
                                width: pad * 2, height: pad * 2)
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: 1, noteParent: stroke.noteParent,
                bounds: bounds, crayonVertices: verts
            )
        }

        // Compute and bidirectionally smooth per-sample oval pose & pressure so
        // touch-down never lags as a round dot and sudden force changes never
        // draw hard transverse lines across the ribbon.
        let n = points.count
        var crayonSamples = [CrayonSample]()
        crayonSamples.reserveCapacity(n)
        for i in 0..<n { crayonSamples.append(sampleAt(i)) }
        if n > 1 {
            // Forward + backward pass for strength, alpha, tilt, major, minor, and circular azimuth.
            var cosPhi = crayonSamples.map { cos($0.phi) }
            var sinPhi = crayonSamples.map { sin($0.phi) }
            let alphaPass: CGFloat = 0.48
            for i in 1..<n {
                crayonSamples[i].strength += (crayonSamples[i - 1].strength - crayonSamples[i].strength) * Float(alphaPass)
                crayonSamples[i].tilt += (crayonSamples[i - 1].tilt - crayonSamples[i].tilt) * Float(alphaPass)
                crayonSamples[i].alphaScale += (crayonSamples[i - 1].alphaScale - crayonSamples[i].alphaScale) * alphaPass
                crayonSamples[i].major += (crayonSamples[i - 1].major - crayonSamples[i].major) * 0.35
                crayonSamples[i].minor += (crayonSamples[i - 1].minor - crayonSamples[i].minor) * 0.35
                cosPhi[i] += (cosPhi[i - 1] - cosPhi[i]) * 0.35
                sinPhi[i] += (sinPhi[i - 1] - sinPhi[i]) * 0.35
            }
            for i in stride(from: n - 2, through: 0, by: -1) {
                crayonSamples[i].strength += (crayonSamples[i + 1].strength - crayonSamples[i].strength) * Float(alphaPass)
                crayonSamples[i].tilt += (crayonSamples[i + 1].tilt - crayonSamples[i].tilt) * Float(alphaPass)
                crayonSamples[i].alphaScale += (crayonSamples[i + 1].alphaScale - crayonSamples[i].alphaScale) * alphaPass
                crayonSamples[i].major += (crayonSamples[i + 1].major - crayonSamples[i].major) * 0.35
                crayonSamples[i].minor += (crayonSamples[i + 1].minor - crayonSamples[i].minor) * 0.35
                cosPhi[i] += (cosPhi[i + 1] - cosPhi[i]) * 0.35
                sinPhi[i] += (sinPhi[i + 1] - sinPhi[i]) * 0.35
            }
            for i in 0..<n {
                crayonSamples[i].phi = atan2(sinPhi[i], cosPhi[i])
                crayonSamples[i].alpha8 = MetalColorPack.packRGBA8(color, alphaMultiplier: crayonSamples[i].alphaScale)
            }
        }
        for i in 0..<n {
            if crayonSamples[i].major > maxR { maxR = crayonSamples[i].major }
        }

        // Filter consecutive near-identical points with width-proportional spacing
        // so micro-jitter inside wide tilted hatching strokes never twists or notches quads.
        let mergeDist = max(0.45, min(3.4, maxR * 0.16))
        var cleanPts: [CGPoint] = [points[0]]
        var cleanSamples: [CrayonSample] = [crayonSamples[0]]
        cleanPts.reserveCapacity(n)
        cleanSamples.reserveCapacity(n)
        for i in 1..<n {
            let prev = cleanPts[cleanPts.count - 1]
            let d = hypot(points[i].x - prev.x, points[i].y - prev.y)
            // V189 (#5): Reject sub-pixel terminal lift jitter (< 0.45 * mergeDist) so the
            // end segment never whips backwards and double-blends its end-cap over the tail!
            let isFinalEndpoint = (i == n - 1 && d > max(0.38, mergeDist * 0.48))
            if d > mergeDist || isFinalEndpoint {
                var smp = crayonSamples[i]
                // Prevent a transient lift spike on the very last short segment from darkening the end.
                if i == n - 1 && cleanSamples.count >= 1 && d < max(2.0, mergeDist * 1.8) {
                    let prevSmp = cleanSamples[cleanSamples.count - 1]
                    smp.strength = min(smp.strength, prevSmp.strength)
                    smp.alphaScale = min(smp.alphaScale, prevSmp.alphaScale)
                    smp.alpha8 = MetalColorPack.packRGBA8(color, alphaMultiplier: smp.alphaScale)
                }
                cleanPts.append(points[i])
                cleanSamples.append(smp)
            } else if i == n - 1 && cleanPts.count == 1 {
                appendOvalDot(at: SIMD2<Float>(Float(points[0].x), Float(points[0].y)), sample: crayonSamples[0])
                let pad = maxR + 2
                return MetalCompiledStroke(
                    sourceID: stroke.id, layer: 1, noteParent: stroke.noteParent,
                    bounds: CGRect(x: points[0].x - pad, y: points[0].y - pad, width: pad * 2, height: pad * 2),
                    crayonVertices: verts
                )
            }
        }
        if cleanPts.count == 1 {
            appendOvalDot(at: SIMD2<Float>(Float(cleanPts[0].x), Float(cleanPts[0].y)), sample: cleanSamples[0])
            let pad = maxR + 2
            return MetalCompiledStroke(
                sourceID: stroke.id, layer: 1, noteParent: stroke.noteParent,
                bounds: CGRect(x: cleanPts[0].x - pad, y: cleanPts[0].y - pad, width: pad * 2, height: pad * 2),
                crayonVertices: verts
            )
        }

        let mCount = cleanPts.count
        let segCount = mCount - 1
        var segTangents = [SIMD2<Float>](repeating: SIMD2<Float>(1, 0), count: segCount)
        var segNormals = [SIMD2<Float>](repeating: SIMD2<Float>(0, 1), count: segCount)
        var segLengths = [Float](repeating: 0, count: segCount)
        for i in 0..<segCount {
            let dx = Float(cleanPts[i + 1].x - cleanPts[i].x)
            let dy = Float(cleanPts[i + 1].y - cleanPts[i].y)
            let len = max(1e-4, hypot(dx, dy))
            let tx = dx / len
            let ty = dy / len
            segTangents[i] = SIMD2<Float>(tx, ty)
            segNormals[i] = SIMD2<Float>(-ty, tx)
            segLengths[i] = len
        }

        let packedW = MetalCrayonVertex.packLeadWidth(baseWidth)
        @inline(__always)
        func makeVertex(_ pos: SIMD2<Float>, across: Float, sample: CrayonSample) -> MetalCrayonVertex {
            MetalCrayonVertex(
                position: pos, across: across,
                strength: sample.strength, tilt: sample.tilt,
                seed: strokeSeed, rgba8: sample.alpha8,
                leadWidthPacked: packedW)
        }

        func appendFan(center p: SIMD2<Float>, sample: CrayonSample,
                       fromDir: SIMD2<Float>, toDir: SIMD2<Float>,
                       acrossRim: Float, clockwise: Bool) {
            let aStart = atan2(fromDir.y, fromDir.x)
            let rawEnd = atan2(toDir.y, toDir.x)
            var delta = rawEnd - aStart
            while delta > .pi { delta -= 2.0 * .pi }
            while delta < -.pi { delta += 2.0 * .pi }
            if clockwise && delta > 0 { delta -= 2.0 * .pi }
            if !clockwise && delta < 0 { delta += 2.0 * .pi }
            let sweep = abs(delta)
            guard sweep > 0.015 && sweep < .pi * 1.995 else { return }
            let aEnd = aStart + delta
            let steps = max(2, min(14, Int(ceil(sweep / 0.24))))
            let centerV = makeVertex(p, across: 0, sample: sample)
            for s in 0..<steps {
                let a0 = aStart + (aEnd - aStart) * (Float(s) / Float(steps))
                let a1 = aStart + (aEnd - aStart) * (Float(s + 1) / Float(steps))
                let o0 = ellipseOffset(sample, CGFloat(cos(a0)), CGFloat(sin(a0)))
                let o1 = ellipseOffset(sample, CGFloat(cos(a1)), CGFloat(sin(a1)))
                verts.append(centerV)
                verts.append(makeVertex(p + o0, across: acrossRim, sample: sample))
                verts.append(makeVertex(p + o1, across: acrossRim, sample: sample))
            }
        }

        // Per-segment start/end edge points and across values (zero folding or double-blend overlaps).
        var segStartLeft = [SIMD2<Float>](repeating: .zero, count: segCount)
        var segStartRight = [SIMD2<Float>](repeating: .zero, count: segCount)
        var segEndLeft = [SIMD2<Float>](repeating: .zero, count: segCount)
        var segEndRight = [SIMD2<Float>](repeating: .zero, count: segCount)
        var segStartLeftAcross = [Float](repeating: 1.0, count: segCount)
        var segStartRightAcross = [Float](repeating: -1.0, count: segCount)
        var segEndLeftAcross = [Float](repeating: 1.0, count: segCount)
        var segEndRightAcross = [Float](repeating: -1.0, count: segCount)

        for i in 0..<segCount {
            let p0 = SIMD2<Float>(Float(cleanPts[i].x), Float(cleanPts[i].y))
            let p1 = SIMD2<Float>(Float(cleanPts[i + 1].x), Float(cleanPts[i + 1].y))
            let nSeg = segNormals[i]
            let o0 = ellipseOffset(cleanSamples[i], CGFloat(nSeg.x), CGFloat(nSeg.y))
            let o1 = ellipseOffset(cleanSamples[i + 1], CGFloat(nSeg.x), CGFloat(nSeg.y))
            segStartLeft[i] = p0 + o0
            segStartRight[i] = p0 - o0
            segEndLeft[i] = p1 + o1
            segEndRight[i] = p1 - o1
        }

        verts.reserveCapacity(max(32, segCount * 18 + 64))

        // Resolve interior joints cleanly:
        // - Outside of turn gets an exact non-overlapping elliptical wedge fan.
        // - Inside of turn shares a bisector point clamped to never cross adjacent segments,
        //   with proportional `across` so tight curves never pinch or darken.
        // - Sharp hatch reversals (> ~81 deg) emit one clean turnaround cap instead of twisting.
        var hairpinJoints = [Bool](repeating: false, count: mCount)
        for k in 1..<(mCount - 1) {
            let prevSeg = k - 1
            let nextSeg = k
            let p = SIMD2<Float>(Float(cleanPts[k].x), Float(cleanPts[k].y))
            let m = cleanSamples[k]
            let tPrev = segTangents[prevSeg]
            let tNext = segTangents[nextSeg]
            let nPrev = segNormals[prevSeg]
            let nNext = segNormals[nextSeg]
            let dotT = simd_dot(tPrev, tNext)
            let crossZ = tPrev.x * tNext.y - tPrev.y * tNext.x

            if dotT <= -0.55 {
                // True hairpin reversal (> ~123 deg): bridge the exact outer sector cleanly
                // from prevSeg's outer edge to nextSeg's outer edge without overlap gaps,
                // and cap the turning vertex so wide/tilted strokes never clip at the corner.
                hairpinJoints[k] = true
                if crossZ > 1e-4 {
                    appendFan(center: p, sample: m, fromDir: -nPrev, toDir: -nNext, acrossRim: -0.995, clockwise: false)
                } else if crossZ < -1e-4 {
                    appendFan(center: p, sample: m, fromDir: nPrev, toDir: nNext, acrossRim: 0.995, clockwise: true)
                } else {
                    appendFan(center: p, sample: m, fromDir: -nPrev, toDir: nPrev, acrossRim: 0.995, clockwise: false)
                }
                continue
            }

            let sumN = nPrev + nNext
            let sumLen = simd_length(sumN)
            guard sumLen > 1e-4 else { continue }
            let bisector = sumN / sumLen
            let halfCos = max(0.35, simd_dot(bisector, nPrev))
            let sinHalf = sqrt(max(0.0, 1.0 - min(1.0, halfCos * halfCos)))

            if crossZ > 1e-4 {
                // Turning LEFT: LEFT side is INSIDE, RIGHT side is OUTSIDE.
                let rSup = Float(support(m, CGFloat(bisector.x), CGFloat(bisector.y)))
                let rIdeal = rSup / halfCos
                let maxNonOverlap = min(segLengths[prevSeg], segLengths[nextSeg]) * 0.48 / max(1e-4, sinHalf)
                let rClamped = min(rIdeal, max(rSup * 0.25, maxNonOverlap))
                let innerPos = p + bisector * rClamped
                let innerAcross = Float(min(1.0, max(0.0, rClamped / max(0.5, rSup))))
                segEndLeft[prevSeg] = innerPos
                segStartLeft[nextSeg] = innerPos
                segEndLeftAcross[prevSeg] = innerAcross
                segStartLeftAcross[nextSeg] = innerAcross
                // Outside (right): wedge fan from -nPrev to -nNext
                appendFan(center: p, sample: m, fromDir: -nPrev, toDir: -nNext, acrossRim: -0.995, clockwise: false)
            } else if crossZ < -1e-4 {
                // Turning RIGHT: RIGHT side is INSIDE, LEFT side is OUTSIDE.
                let innerDir = -bisector
                let rSup = Float(support(m, CGFloat(innerDir.x), CGFloat(innerDir.y)))
                let rIdeal = rSup / halfCos
                let maxNonOverlap = min(segLengths[prevSeg], segLengths[nextSeg]) * 0.48 / max(1e-4, sinHalf)
                let rClamped = min(rIdeal, max(rSup * 0.25, maxNonOverlap))
                let innerPos = p + innerDir * rClamped
                let innerAcross = -Float(min(1.0, max(0.0, rClamped / max(0.5, rSup))))
                segEndRight[prevSeg] = innerPos
                segStartRight[nextSeg] = innerPos
                segEndRightAcross[prevSeg] = innerAcross
                segStartRightAcross[nextSeg] = innerAcross
                // Outside (left): wedge fan from +nPrev to +nNext
                appendFan(center: p, sample: m, fromDir: nPrev, toDir: nNext, acrossRim: 0.995, clockwise: true)
            }
        }

        // Prevent bow-tie crossing on tight short inside turns, and seal any split joint seam.
        var bowTieLeft = [Bool](repeating: false, count: segCount)
        var bowTieRight = [Bool](repeating: false, count: segCount)
        for i in 0..<segCount {
            let tSeg = segTangents[i]
            let p0 = SIMD2<Float>(Float(cleanPts[i].x), Float(cleanPts[i].y))
            let p1 = SIMD2<Float>(Float(cleanPts[i + 1].x), Float(cleanPts[i + 1].y))
            let nSeg = segNormals[i]
            if simd_dot(segEndLeft[i] - segStartLeft[i], tSeg) < 0 {
                let o0 = ellipseOffset(cleanSamples[i], CGFloat(nSeg.x), CGFloat(nSeg.y))
                let o1 = ellipseOffset(cleanSamples[i + 1], CGFloat(nSeg.x), CGFloat(nSeg.y))
                segStartLeft[i] = p0 + o0
                segEndLeft[i] = p1 + o1
                segStartLeftAcross[i] = 1.0
                segEndLeftAcross[i] = 1.0
                bowTieLeft[i] = true
            }
            if simd_dot(segEndRight[i] - segStartRight[i], tSeg) < 0 {
                let o0 = ellipseOffset(cleanSamples[i], CGFloat(nSeg.x), CGFloat(nSeg.y))
                let o1 = ellipseOffset(cleanSamples[i + 1], CGFloat(nSeg.x), CGFloat(nSeg.y))
                segStartRight[i] = p0 - o0
                segEndRight[i] = p1 - o1
                segStartRightAcross[i] = -1.0
                segEndRightAcross[i] = -1.0
                bowTieRight[i] = true
            }
        }
        for k in 1..<(mCount - 1) where !hairpinJoints[k] {
            let p = SIMD2<Float>(Float(cleanPts[k].x), Float(cleanPts[k].y))
            let m = cleanSamples[k]
            let cV = makeVertex(p, across: 0, sample: m)
            if (bowTieLeft[k - 1] || bowTieLeft[k]),
               simd_length(segEndLeft[k - 1] - segStartLeft[k]) > 0.02 {
                verts.append(cV)
                verts.append(makeVertex(segEndLeft[k - 1], across: segEndLeftAcross[k - 1], sample: m))
                verts.append(makeVertex(segStartLeft[k], across: segStartLeftAcross[k], sample: m))
            }
            if (bowTieRight[k - 1] || bowTieRight[k]),
               simd_length(segEndRight[k - 1] - segStartRight[k]) > 0.02 {
                verts.append(cV)
                verts.append(makeVertex(segEndRight[k - 1], across: segEndRightAcross[k - 1], sample: m))
                verts.append(makeVertex(segStartRight[k], across: segStartRightAcross[k], sample: m))
            }
        }

        // Emit each segment's non-overlapping centerline-split ribbon
        for i in 0..<segCount {
            let s0 = cleanSamples[i]
            let s1 = cleanSamples[i + 1]
            let c0 = makeVertex(SIMD2<Float>(Float(cleanPts[i].x), Float(cleanPts[i].y)), across: 0, sample: s0)
            let c1 = makeVertex(SIMD2<Float>(Float(cleanPts[i + 1].x), Float(cleanPts[i + 1].y)), across: 0, sample: s1)
            let l0 = makeVertex(segStartLeft[i], across: segStartLeftAcross[i], sample: s0)
            let l1 = makeVertex(segEndLeft[i], across: segEndLeftAcross[i], sample: s1)
            let r0 = makeVertex(segStartRight[i], across: segStartRightAcross[i], sample: s0)
            let r1 = makeVertex(segEndRight[i], across: segEndRightAcross[i], sample: s1)
            // Left half quad
            verts.append(c0); verts.append(l0); verts.append(c1)
            verts.append(c1); verts.append(l0); verts.append(l1)
            // Right half quad
            verts.append(c0); verts.append(c1); verts.append(r0)
            verts.append(c1); verts.append(r1); verts.append(r0)
        }

        // Oval start & end caps
        func appendCap(at index: Int, outwardDir: SIMD2<Float>) {
            let p = SIMD2<Float>(Float(cleanPts[index].x), Float(cleanPts[index].y))
            let m = cleanSamples[index]
            let baseAngle = atan2(outwardDir.y, outwardDir.x) - Float.pi * 0.5
            let center = makeVertex(p, across: 0, sample: m)
            let capSteps = 16
            for s in 0..<capSteps {
                let a0 = baseAngle + Float(s) * Float.pi / Float(capSteps)
                let a1 = baseAngle + Float(s + 1) * Float.pi / Float(capSteps)
                let o0 = ellipseOffset(m, CGFloat(cos(a0)), CGFloat(sin(a0)))
                let o1 = ellipseOffset(m, CGFloat(cos(a1)), CGFloat(sin(a1)))
                verts.append(center)
                verts.append(makeVertex(p + o0, across: 0.995, sample: m))
                verts.append(makeVertex(p + o1, across: 0.995, sample: m))
            }
        }
        appendCap(at: 0, outwardDir: -segTangents[0])
        appendCap(at: mCount - 1, outwardDir: segTangents[segCount - 1])

        let pad = maxR + max(6.0, maxR * 0.25)
        let bounds = pointsBounds(points).union(pointsBounds(cleanPts)).insetBy(dx: -pad, dy: -pad)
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
        isHighlighter: Bool,
        isPredictedTail: Bool = false
    ) -> MetalCompiledStroke {
        let appearance = stroke.appearance
        let diameter: CGFloat
        if stroke.tool == .tape {
            diameter = max(7, width)
        } else if stroke.tool == .fineliner && appearance.kind == "brush" {
            diameter = max(0.7, width * BrushNib.widthFactor(
                pressure: CGFloat(stroke.samples[0].force), sensitivity: appearance.pressure,
                baseWidthRef: width
            ))
        } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
            let force = appearance.speedPressure ? CGFloat(0.28) :
                max(0.05, min(1, CGFloat(stroke.samples[0].force)))
            diameter = max(0.7, width * FountainNib.widthFactor(
                force: force, sensitivity: appearance.pressure, baseWidthRef: width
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
                isHighlighter: true,
                isPredictedTail: isPredictedTail,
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
                isHighlighter: true,
                isPredictedTail: isPredictedTail,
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
    private static func subdivideCatmullRomIndexed(_ points: [CGPoint]) -> [(point: CGPoint, seg: Int, t: CGFloat)] {
        guard points.count >= 2 else {
            return points.map { ($0, 0, 0) }
        }
        var out: [(point: CGPoint, seg: Int, t: CGFloat)] = [(points[0], 0, 0)]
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

            let midX = 0.125 * b.x + 0.375 * p1.x + 0.375 * p2.x + 0.125 * c.x
            let midY = 0.125 * b.y + 0.375 * p1.y + 0.375 * p2.y + 0.125 * c.y
            let chordMidX = 0.5 * (b.x + c.x)
            let chordMidY = 0.5 * (b.y + c.y)
            let sagitta = hypot(midX - chordMidX, midY - chordMidY)
            let sagittaSteps = sagitta < 0.08 ? 1 : Int(ceil(sqrt(sagitta / 0.12)))
            let chordSteps = segLen > 3.5 ? Int(ceil(segLen / 3.5)) : 1
            let steps = min(20, max(1, max(sagittaSteps, chordSteps)))
            if steps == 1 {
                out.append((c, i, 1))
            } else {
                for s in 1...steps {
                    let t = CGFloat(s) / CGFloat(steps)
                    let u = 1 - t
                    let u2 = u * u, t2 = t * t
                    let x = u2 * u * b.x + 3 * u2 * t * p1.x + 3 * u * t2 * p2.x + t2 * t * c.x
                    let y = u2 * u * b.y + 3 * u2 * t * p1.y + 3 * u * t2 * p2.y + t2 * t * c.y
                    out.append((CGPoint(x: x, y: y), i, t))
                }
            }
        }
        return out
    }

    private static func subdivideCatmullRom(_ points: [CGPoint]) -> [CGPoint] {
        subdivideCatmullRomIndexed(points).map(\.point)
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

    /// V116: Non-overlapping tape ribbon (quad strip between consecutive 24-gon
    /// outlines + end caps) so translucent shadows never double-blend into ovals.
    private static func appendTapeRibbonTriangles(
        outlines: [[CGPoint]],
        offset: SIMD2<Float>,
        rgba8: UInt32,
        to out: inout [MetalSolidVertex]
    ) {
        guard !outlines.isEmpty else { return }
        func v(_ p: CGPoint) -> MetalSolidVertex {
            MetalSolidVertex(position: SIMD2<Float>(Float(p.x), Float(p.y)) + offset, rgba8: rgba8)
        }
        if outlines.count == 1 {
            appendConvexFan(outlines[0], rgba8: rgba8, offset: offset, to: &out)
            return
        }
        // End caps (single fans, no overlap with strip interior).
        appendConvexFan(outlines.first!, rgba8: rgba8, offset: offset, to: &out)
        appendConvexFan(outlines.last!, rgba8: rgba8, offset: offset, to: &out)
        for s in 0..<(outlines.count - 1) {
            let a = outlines[s], b = outlines[s + 1]
            guard a.count >= 3, b.count == a.count else { continue }
            let n = a.count
            out.reserveCapacity(out.count + n * 6)
            for k in 0..<n {
                let k2 = (k + 1) % n
                let a0 = v(a[k]), a1 = v(a[k2]), b0 = v(b[k]), b1 = v(b[k2])
                out.append(a0); out.append(b0); out.append(a1)
                out.append(a1); out.append(b0); out.append(b1)
            }
        }
    }

    /// V188 (#4): Uniform ear-clipped interior fill for closed Highlighter shapes appended
    /// directly into the stroke's stencil-protected True Multiply pass AFTER the outline.
    /// Guarantees zero double-alpha border seams, zero concave fan overlap, and 100% uniform
    /// color density across the entire filled region.
    private static func appendHighlighterShapeFillTriangles(
        stroke: InkStroke,
        points: [CGPoint],
        color: UIColor,
        outlineAlpha: CGFloat,
        to out: inout [MetalSolidVertex]
    ) -> CGRect {
        // V197 (#1): Fill only on a genuinely merged closed form (see `isSnappedClosedForm`).
        guard stroke.tool == .highlighter,
              stroke.isSnappedClosedForm,
              stroke.appearance.fillOpacity > 0.001 else {
            return .null
        }
        // Build deduplicated simple ring (drop closing duplicate & collinear micro-steps).
        var ring: [CGPoint] = []
        ring.reserveCapacity(points.count)
        for p in points {
            if let prev = ring.last, hypot(p.x - prev.x, p.y - prev.y) < 0.08 { continue }
            ring.append(p)
        }
        if ring.count >= 2, hypot(ring[0].x - ring[ring.count - 1].x, ring[0].y - ring[ring.count - 1].y) < 0.15 {
            ring.removeLast()
        }
        guard ring.count >= 3 else { return .null }

        // Ensure counter-clockwise orientation (`area > 0` in Y-down space).
        var twiceArea: CGFloat = 0
        for i in 0..<ring.count {
            let a = ring[i], b = ring[(i + 1) % ring.count]
            twiceArea += (a.x * b.y - b.x * a.y)
        }
        if abs(twiceArea) < 1e-4 { return .null }
        if twiceArea < 0 { ring.reverse() }

        // V189 (#3): Match interior fill alpha 1:1 with the highlighter outline alpha inside
        // the same stencil-protected True Multiply pass so fill and border have identical density!
        let fillAlpha = outlineAlpha
        let fillRGBA = MetalColorPack.packRGBA8(color, alphaMultiplier: fillAlpha)

        var minX = ring[0].x, maxX = ring[0].x, minY = ring[0].y, maxY = ring[0].y
        for p in ring {
            if p.x < minX { minX = p.x }; if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }; if p.y > maxY { maxY = p.y }
        }
        let bounds = CGRect(x: minX - 2, y: minY - 2, width: (maxX - minX) + 4, height: (maxY - minY) + 4)

        @inline(__always)
        func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        @inline(__always)
        func pointInTri(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Bool {
            let c1 = cross(a, b, p), c2 = cross(b, c, p), c3 = cross(c, a, p)
            return c1 >= -1e-5 && c2 >= -1e-5 && c3 >= -1e-5
        }
        @inline(__always)
        func emit(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) {
            out.append(MetalSolidVertex(position: SIMD2<Float>(Float(a.x), Float(a.y)), rgba8: fillRGBA))
            out.append(MetalSolidVertex(position: SIMD2<Float>(Float(b.x), Float(b.y)), rgba8: fillRGBA))
            out.append(MetalSolidVertex(position: SIMD2<Float>(Float(c.x), Float(c.y)), rgba8: fillRGBA))
        }

        // Fast path for circles/ellipses/rectangles/convex polygons.
        var isConvex = true
        for i in 0..<ring.count {
            let a = ring[i], b = ring[(i + 1) % ring.count], c = ring[(i + 2) % ring.count]
            if cross(a, b, c) < -1e-4 { isConvex = false; break }
        }
        if isConvex {
            let p0 = ring[0]
            for i in 1..<(ring.count - 1) { emit(p0, ring[i], ring[i + 1]) }
            return bounds
        }

        // Ear-clipping triangulation for arbitrary concave closed highlighter shapes.
        var idx = Array(0..<ring.count)
        var guardBudget = idx.count * idx.count + 8
        var cursor = 0
        while idx.count > 3 && guardBudget > 0 {
            guardBudget -= 1
            let n = idx.count
            let prev = ring[idx[(cursor + n - 1) % n]]
            let curr = ring[idx[cursor % n]]
            let next = ring[idx[(cursor + 1) % n]]
            if cross(prev, curr, next) > 1e-5 {
                var containsOther = false
                for k in 0..<n {
                    let ki = idx[k]
                    if ki == idx[(cursor + n - 1) % n] || ki == idx[cursor % n] || ki == idx[(cursor + 1) % n] { continue }
                    if pointInTri(ring[ki], prev, curr, next) { containsOther = true; break }
                }
                if !containsOther {
                    emit(prev, curr, next)
                    idx.remove(at: cursor % n)
                    cursor = cursor % max(1, idx.count)
                    continue
                }
            }
            cursor = (cursor + 1) % n
        }
        if idx.count >= 3 {
            let p0 = ring[idx[0]]
            for i in 1..<(idx.count - 1) { emit(p0, ring[idx[i]], ring[idx[i + 1]]) }
        }
        return bounds
    }

    private static func buildOptionalShapeFillFan(
        stroke: InkStroke,
        points: [CGPoint],
        color: UIColor
    ) -> ([SIMD2<Float>], CGRect, UInt32) {
        // V197 (#1): Fill only on a genuinely merged closed form (see `isSnappedClosedForm`).
        guard stroke.isSnappedClosedForm,
              stroke.appearance.fillOpacity > 0.001 else {
            return ([], .null, 0)
        }
        // V187 (#8): Highlighter closed-shape fill always uses subtle translucent marker alpha
        // rather than opaque ink so underlying notes stay crisply readable.
        let effectiveFillOpacity: Double = stroke.tool == .highlighter
            ? Double(min(0.78, max(0.58, CGFloat(stroke.appearance.markerOpacity) * 1.28)))
            : stroke.appearance.fillOpacity
        return buildPolygonFillFan(points: points,
                                   color: stroke.appearance.interiorColor(color),
                                   fillOpacity: effectiveFillOpacity)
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
        // V187 (#22): Slightly smaller arrowheads overall and NO 9.0 pt floor so
        // arrowheads keep scaling proportionally below 0.25 mm on curves & elbows.
        let headLen = max(1.6, lineWidth * 3.15)
        let headHalfW = max(0.95, lineWidth * 1.78)

        func tipDirection(fromEnd: Bool) -> (tip: CGPoint, dir: CGPoint)? {
            let tip = fromEnd ? points[points.count - 1] : points[0]
            let lookback = max(1.2, headLen * 0.75)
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
                let r = Float(max(0.35, lineWidth) * 0.5)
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
                let r = Float(max(0.25, lineWidth * 0.40) * 0.5)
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
        if dot > 0.9999 { return }
        if dot < -0.94 {
            appendEllipseCap(
                center: center, major: major, minor: minor,
                cosA: cosA, sinA: sinA, steps: 20, rgba8: rgba8, to: &out
            )
            return
        }
        let angle = acos(dot)
        let cross = fromNormal.x * toNormal.y - fromNormal.y * toNormal.x
        let signedAngle = cross >= 0 ? angle : -angle
        let steps = max(1, min(12, Int(ceil(angle / 0.24))))
        let a0 = atan2(fromNormal.y, fromNormal.x)
        let cVert = MetalSolidVertex(position: SIMD2<Float>(Float(center.x), Float(center.y)), rgba8: rgba8)
        let firstOff = ellipseSupportOffset(normal: fromNormal, major: major, minor: minor, cosA: cosA, sinA: sinA)
        var prevPos = SIMD2<Float>(Float(center.x + firstOff.x), Float(center.y + firstOff.y))
        for s in 1...steps {
            let a = a0 + signedAngle * (CGFloat(s) / CGFloat(steps))
            let n = (s == steps) ? toNormal : CGPoint(x: cos(a), y: sin(a))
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
    private static func densifyNibPoints(_ points: [CGPoint], forces: [CGFloat], rolls: [CGFloat])
        -> (points: [CGPoint], forces: [CGFloat], rolls: [CGFloat]) {
        guard points.count >= 3, points.count == forces.count, points.count == rolls.count else {
            return (points, forces, rolls)
        }
        let indexed = subdivideCatmullRomIndexed(points)
        guard indexed.count > points.count, indexed.count < 48000 else { return (points, forces, rolls) }
        var dPoints: [CGPoint] = []
        var dForces: [CGFloat] = []
        var dRolls: [CGFloat] = []
        dPoints.reserveCapacity(indexed.count)
        dForces.reserveCapacity(indexed.count)
        dRolls.reserveCapacity(indexed.count)
        for item in indexed {
            let seg = min(points.count - 2, max(0, item.seg))
            let nextIdx = seg + 1
            let t = max(0, min(1, item.t))
            dPoints.append(item.point)
            dForces.append(forces[seg] + (forces[nextIdx] - forces[seg]) * t)
            let r0 = rolls[seg], r1 = rolls[nextIdx]
            let dr = atan2(sin(r1 - r0), cos(r1 - r0))
            dRolls.append(r0 + dr * t)
        }
        return (dPoints, dForces, dRolls)
    }

    private static func densifyNibWidths(_ points: [CGPoint], widths: [CGFloat])
        -> (points: [CGPoint], widths: [CGFloat]) {
        guard points.count >= 3, points.count == widths.count else { return (points, widths) }
        let indexed = subdivideCatmullRomIndexed(points)
        guard indexed.count > points.count, indexed.count < 48000 else { return (points, widths) }
        var dPoints: [CGPoint] = []
        var dWidths: [CGFloat] = []
        dPoints.reserveCapacity(indexed.count)
        dWidths.reserveCapacity(indexed.count)
        for item in indexed {
            let seg = min(points.count - 2, max(0, item.seg))
            let nextIdx = seg + 1
            let t = max(0, min(1, item.t))
            dPoints.append(item.point)
            dWidths.append(widths[seg] + (widths[nextIdx] - widths[seg]) * t)
        }
        return (dPoints, dWidths)
    }

    /// Solves the exact outer common tangent outward unit normal for two oriented ellipses
    /// on the specified side (`sideSign`: `+1` left, `-1` right) via support-function duality.
    /// Returns `nil` when one ellipse encloses the other along that side.
    @inline(__always)
    private static func ellipseOuterTangentNormal(
        dx: CGFloat, dy: CGFloat,
        maj0: CGFloat, min0: CGFloat, c0: CGFloat, s0: CGFloat,
        maj1: CGFloat, min1: CGFloat, c1: CGFloat, s1: CGFloat,
        sideSign: CGFloat
    ) -> CGPoint? {
        let theta0 = atan2(dy, dx) + sideSign * (.pi * 0.5)
        let maxDelta: CGFloat = 1.42
        var theta = theta0
        for _ in 0..<7 {
            let ux = cos(theta), uy = sin(theta)
            let u = CGPoint(x: ux, y: uy)
            let off0 = ellipseSupportOffset(normal: u, major: maj0, minor: min0, cosA: c0, sinA: s0)
            let off1 = ellipseSupportOffset(normal: u, major: maj1, minor: min1, cosA: c1, sinA: s1)
            let dOffX = off1.x - off0.x
            let dOffY = off1.y - off0.y
            let f = dx * ux + dy * uy + ux * dOffX + uy * dOffY
            if abs(f) < 1e-4 {
                return u
            }
            let tx = -uy, ty = ux
            let fp = dx * tx + dy * ty + tx * dOffX + ty * dOffY
            guard abs(fp) > 1e-5 else { return nil }
            let step = max(-0.55, min(0.55, f / fp))
            theta = max(theta0 - maxDelta, min(theta0 + maxDelta, theta - step))
        }
        let ux = cos(theta), uy = sin(theta)
        let u = CGPoint(x: ux, y: uy)
        let off0 = ellipseSupportOffset(normal: u, major: maj0, minor: min0, cosA: c0, sinA: s0)
        let off1 = ellipseSupportOffset(normal: u, major: maj1, minor: min1, cosA: c1, sinA: s1)
        let fEnd = dx * ux + dy * uy + ux * (off1.x - off0.x) + uy * (off1.y - off0.y)
        let tol = max(0.08, min(maj0, maj1) * 0.03)
        guard abs(fEnd) <= tol else { return nil }
        return u
    }

    /// Fast reusable-buffer Andrew's monotone chain convex hull + triangle fan emitter for
    /// two convex nib polygons `prevPoly` and `currPoly` (`Hull(prevPoly ∪ currPoly)`).
    /// Mathematically guarantees 0% gaps, V-notches, or holes at any bend, hairpin, cusp,
    /// reversal, or pressure spike.
    private static func appendConvexHullFan(
        _ prevPoly: [CGPoint], _ currPoly: [CGPoint],
        rgba8: UInt32,
        combinedScratch: inout [CGPoint],
        hullScratch: inout [CGPoint],
        to tris: inout [MetalSolidVertex]
    ) {
        combinedScratch.removeAll(keepingCapacity: true)
        combinedScratch.append(contentsOf: prevPoly)
        combinedScratch.append(contentsOf: currPoly)
        guard combinedScratch.count >= 3 else { return }

        combinedScratch.sort { a, b in
            a.x == b.x ? a.y < b.y : a.x < b.x
        }
        var uniqueCount = 0
        for pt in combinedScratch {
            if uniqueCount == 0 ||
               abs(pt.x - combinedScratch[uniqueCount - 1].x) > 1e-5 ||
               abs(pt.y - combinedScratch[uniqueCount - 1].y) > 1e-5 {
                combinedScratch[uniqueCount] = pt
                uniqueCount += 1
            }
        }
        guard uniqueCount >= 3 else { return }

        hullScratch.removeAll(keepingCapacity: true)
        @inline(__always)
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        for i in 0..<uniqueCount {
            let p = combinedScratch[i]
            while hullScratch.count >= 2 &&
                  cross(hullScratch[hullScratch.count - 2], hullScratch[hullScratch.count - 1], p) <= 0 {
                hullScratch.removeLast()
            }
            hullScratch.append(p)
        }
        let lowerCount = hullScratch.count
        for i in stride(from: uniqueCount - 2, through: 0, by: -1) {
            let p = combinedScratch[i]
            while hullScratch.count > lowerCount &&
                  cross(hullScratch[hullScratch.count - 2], hullScratch[hullScratch.count - 1], p) <= 0 {
                hullScratch.removeLast()
            }
            hullScratch.append(p)
        }
        if hullScratch.count > 1 { hullScratch.removeLast() }
        guard hullScratch.count >= 3 else { return }

        let v0 = MetalSolidVertex(
            position: SIMD2<Float>(Float(hullScratch[0].x), Float(hullScratch[0].y)),
            rgba8: rgba8
        )
        for k in 1..<(hullScratch.count - 1) {
            let v1 = MetalSolidVertex(
                position: SIMD2<Float>(Float(hullScratch[k].x), Float(hullScratch[k].y)),
                rgba8: rgba8
            )
            let v2 = MetalSolidVertex(
                position: SIMD2<Float>(Float(hullScratch[k + 1].x), Float(hullScratch[k + 1].y)),
                rgba8: rgba8
            )
            tris.append(v0); tris.append(v1); tris.append(v2)
        }
    }

    /// V173: Exact swept convex-hull ribbon for `FountainNib` matching `FountainNib.sweptPolygons`
    /// 1:1 — zero geometric gaps or V-notches on any curve, cusp, reversal, or nib roll.
    private static func buildFountainRibbon(
        points: [CGPoint], forces: [CGFloat], rolls: [CGFloat],
        baseWidth: CGFloat, pressure: Int, rounding: Int,
        sharpness: Int, rotates: Bool, taperStart: Bool, taperEnd: Bool,
        rgba8: UInt32, referenceScale: CGFloat = 1.0
    ) -> ([MetalSolidVertex], CGRect) {
        guard !points.isEmpty, points.count == forces.count, points.count == rolls.count else {
            return ([], .null)
        }
        let oval = CGFloat(max(0, min(3, rounding))) / 3
        let tip = CGFloat(max(0, min(100, sharpness))) / 100
        let minorRatio: CGFloat = 1 - 0.68 * oval
        let minEndTaper: CGFloat = max(0.04, 1.0 - tip * 0.96)

        var tris: [MetalSolidVertex] = []
        if points.count == 1 {
            let initialTaper: CGFloat = taperStart ? minEndTaper : 1.0
            let diameter = baseWidth * FountainNib.widthFactor(
                force: forces[0], sensitivity: pressure, baseWidthRef: baseWidth * referenceScale
            ) * initialTaper
            let major = max(0.35, diameter) * 0.5
            let minor = major * minorRatio
            let angle = FountainNib.resolvedAngle(rotates: rotates, roll: rolls[0])
            tris.reserveCapacity(24 * 3)
            appendEllipseCap(
                center: points[0], major: major, minor: minor,
                cosA: cos(angle), sinA: sin(angle), steps: 24, rgba8: rgba8, to: &tris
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
        let nominalCapLength = max(2.2, baseWidth * (0.55 + tip * 1.45))
        let effectiveCapLength = taperEnd
            ? min(nominalCapLength, max(1.5, total * 0.35))
            : nominalCapLength

        let diameters = FountainNib.smoothedDiameters(
            points: points, forces: forces, baseWidth: baseWidth,
            pressure: pressure, referenceScale: referenceScale
        )
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude

        let nibSteps = 18
        var unitCos = [CGFloat](repeating: 0, count: nibSteps)
        var unitSin = [CGFloat](repeating: 0, count: nibSteps)
        for s in 0..<nibSteps {
            let ph = CGFloat(s) * (2.0 * .pi / CGFloat(nibSteps))
            unitCos[s] = cos(ph)
            unitSin[s] = sin(ph)
        }

        var prevPoly = [CGPoint](repeating: .zero, count: nibSteps)
        var currPoly = [CGPoint](repeating: .zero, count: nibSteps)
        var combinedScratch: [CGPoint] = []
        combinedScratch.reserveCapacity(nibSteps * 2)
        var hullScratch: [CGPoint] = []
        hullScratch.reserveCapacity(nibSteps * 2 + 2)

        tris.reserveCapacity(points.count * nibSteps * 3)
        var lastBuiltIndex = -1

        for i in points.indices {
            if lastBuiltIndex >= 0 && i < points.count - 1 {
                let dPrev = hypot(points[i].x - points[lastBuiltIndex].x,
                                  points[i].y - points[lastBuiltIndex].y)
                let dDiam = abs(diameters[i] - diameters[lastBuiltIndex])
                if dPrev < max(0.35, diameters[i] * 0.14) && dDiam < 0.08 {
                    continue
                }
            }

            let diameter = diameters[i]
            var factor: CGFloat = 1.0
            if taperStart {
                let p = max(0, min(1, length[i] / max(0.5, effectiveCapLength)))
                factor = min(factor, minEndTaper + (1.0 - minEndTaper) * pow(p, 0.72))
            }
            if taperEnd {
                let p = max(0, min(1, (total - length[i]) / max(0.5, effectiveCapLength)))
                factor = min(factor, minEndTaper + (1.0 - minEndTaper) * pow(p, 0.72))
            }
            let maj = max(0.35, diameter * factor) * 0.5
            let minR = maj * minorRatio
            let angle = FountainNib.resolvedAngle(rotates: rotates, roll: rolls[i])
            let cosA = cos(angle), sinA = sin(angle)
            let pt = points[i]

            if pt.x - maj < minX { minX = pt.x - maj }
            if pt.x + maj > maxX { maxX = pt.x + maj }
            if pt.y - maj < minY { minY = pt.y - maj }
            if pt.y + maj > maxY { maxY = pt.y + maj }

            for s in 0..<nibSteps {
                let lx = maj * unitCos[s]
                let ly = minR * unitSin[s]
                currPoly[s] = CGPoint(x: pt.x + lx * cosA - ly * sinA,
                                      y: pt.y + lx * sinA + ly * cosA)
            }

            if lastBuiltIndex < 0 {
                appendEllipseCap(
                    center: pt, major: maj, minor: minR,
                    cosA: cosA, sinA: sinA, steps: nibSteps, rgba8: rgba8, to: &tris
                )
            } else {
                appendConvexHullFan(
                    prevPoly, currPoly, rgba8: rgba8,
                    combinedScratch: &combinedScratch,
                    hullScratch: &hullScratch,
                    to: &tris
                )
            }
            swap(&prevPoly, &currPoly)
            lastBuiltIndex = i
        }

        if minX > maxX { return ([], .null) }
        let bounds = CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
        return (tris, bounds)
    }

    /// V173: Exact swept convex-hull ribbon for `BrushNib` matching `BrushNib.sweptPolygons`
    /// 1:1 — zero geometric gaps or V-notches on any bend, reversal, or rapid width swell/taper.
    private static func buildBrushRibbon(
        points: [CGPoint], widths: [CGFloat], rgba8: UInt32
    ) -> ([MetalSolidVertex], CGRect) {
        guard !points.isEmpty, points.count == widths.count else { return ([], .null) }
        var tris: [MetalSolidVertex] = []
        if points.count == 1 {
            let r = max(0.35, widths[0]) * 0.5
            tris.reserveCapacity(24 * 3)
            appendEllipseCap(
                center: points[0], major: r, minor: r, cosA: 1, sinA: 0,
                steps: 24, rgba8: rgba8, to: &tris
            )
            return (tris, CGRect(x: points[0].x - r, y: points[0].y - r, width: r * 2, height: r * 2))
        }

        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude

        let nibSteps = 18
        var unitCos = [CGFloat](repeating: 0, count: nibSteps)
        var unitSin = [CGFloat](repeating: 0, count: nibSteps)
        for s in 0..<nibSteps {
            let ph = CGFloat(s) * (2.0 * .pi / CGFloat(nibSteps))
            unitCos[s] = cos(ph)
            unitSin[s] = sin(ph)
        }

        var prevPoly = [CGPoint](repeating: .zero, count: nibSteps)
        var currPoly = [CGPoint](repeating: .zero, count: nibSteps)
        var combinedScratch: [CGPoint] = []
        combinedScratch.reserveCapacity(nibSteps * 2)
        var hullScratch: [CGPoint] = []
        hullScratch.reserveCapacity(nibSteps * 2 + 2)

        tris.reserveCapacity(points.count * nibSteps * 3)
        var lastBuiltIndex = -1

        for i in points.indices {
            let r = max(0.35, widths[i]) * 0.5
            if lastBuiltIndex >= 0 && i < points.count - 1 {
                let dPrev = hypot(points[i].x - points[lastBuiltIndex].x,
                                  points[i].y - points[lastBuiltIndex].y)
                let rPrev = max(0.35, widths[lastBuiltIndex]) * 0.5
                if dPrev < max(0.35, min(r, rPrev) * 0.25) && abs(r - rPrev) < 0.06 {
                    continue
                }
            }

            let p = points[i]
            if p.x - r < minX { minX = p.x - r }
            if p.x + r > maxX { maxX = p.x + r }
            if p.y - r < minY { minY = p.y - r }
            if p.y + r > maxY { maxY = p.y + r }

            for s in 0..<nibSteps {
                currPoly[s] = CGPoint(x: p.x + r * unitCos[s],
                                      y: p.y + r * unitSin[s])
            }

            if lastBuiltIndex < 0 {
                appendEllipseCap(
                    center: p, major: r, minor: r, cosA: 1, sinA: 0,
                    steps: nibSteps, rgba8: rgba8, to: &tris
                )
            } else {
                appendConvexHullFan(
                    prevPoly, currPoly, rgba8: rgba8,
                    combinedScratch: &combinedScratch,
                    hullScratch: &hullScratch,
                    to: &tris
                )
            }
            swap(&prevPoly, &currPoly)
            lastBuiltIndex = i
        }

        if minX > maxX { return ([], .null) }
        let bounds = CGRect(x: minX, y: minY, width: max(0.01, maxX - minX), height: max(0.01, maxY - minY))
        return (tris, bounds)
    }
}

// MARK: - Live stroke compiler

/// Avoids O(N^2) re-tessellation while writing long cursive words at 120–240 Hz.
/// - Skips recompilation completely when the confirmed stroke snapshot hasn't changed.
///
/// The incremental prefix splice that used to live here was removed in V127 (it produced visible
/// segment seams and doubled ink); every frame compiles the stroke in full, which costs ~0.3 ms
/// even for a very long stroke.
final class MetalLiveStrokeCompiler {
    private var cachedStrokeID: UUID?
    private var cachedAspect: CGFloat = 0
    private var cachedWidthMM: CGFloat = InkGeometry.pageWidthMM
    private var cachedStroke: InkStroke?
    private var cachedCompiled: MetalCompiledStroke?

    func reset() {
        cachedStrokeID = nil
        cachedStroke = nil
        cachedCompiled = nil
    }

    func compileLive(_ stroke: InkStroke, aspect: CGFloat,
                     widthMM: CGFloat = InkGeometry.pageWidthMM) -> MetalCompiledStroke? {
        if let prev = cachedStroke, let comp = cachedCompiled,
           cachedStrokeID == stroke.id, abs(cachedAspect - aspect) < 1e-4,
           abs(cachedWidthMM - widthMM) < 1e-4,
           prev == stroke {
            return comp
        }

        // V127 — THIS WAS THE "SEGMENTS THAT ARE NOT JOINED PROPERLY".
        //
        // This fast path froze the already-drawn prefix in blocks of 24 samples and then spliced
        // the newly compiled tail onto it: it searched for the closest capsule of the frozen
        // prefix and "bridged the micro-gap" by hard-assigning `firstTail.p0 = anchor`.
        //
        // Three defects, all visible while drawing:
        //  1. The prefix was compiled from a TRUNCATED sample array, so the Catmull-Rom tangent at
        //     the freeze boundary is not the tangent the full stroke has there. Every 24 samples
        //     the direction therefore changes slightly — a visible kink, i.e. a segment seam.
        //  2. The splice APPENDED the tail instead of replacing the overlapping region, so the
        //     last few capsules exist twice: once from the frozen prefix, once from the tail.
        //     Where they disagree the ink doubles up (darker, thicker) — "unsauber kombiniert".
        //  3. It only ran for ballpoint, which is exactly the pen used for handwriting, so the
        //     effect appeared on normal writing and not on the other tools.
        //
        // A stroke is cheap to tessellate in full (~0.3 ms for a very long one) and it is the only
        // way the geometry is a single continuous curve. So the incremental splice is gone; every
        // frame compiles the stroke from scratch.
        // V130a: the `if false { … }` branch was removed together with `compileIncrementalBallpoint`.
        // It was unreachable, so the compiler warned "will never be executed", and the dead function
        // and its five cache fields were the only reason the warning could not be silenced by
        // deleting a single line. Behaviour is identical: this path already always took the full
        // compile below.
        let compiled = MetalStrokeTessellator.compile(
            stroke, aspect: aspect, widthMM: widthMM, isLive: true
        )
        cachedStrokeID = stroke.id
        cachedAspect = aspect
        cachedWidthMM = widthMM
        cachedStroke = stroke
        cachedCompiled = compiled
        return compiled
    }

    /// Compiles a tiny 2–5 sample predicted ghost tail starting from the last confirmed sample
    /// so predicted touches NEVER force recompilation of the full confirmed stroke!
    static func compilePredictedTail(
        from stroke: InkStroke,
        predictedSamples: [StrokeSample],
        aspect: CGFloat,
        widthMM: CGFloat = InkGeometry.pageWidthMM
    ) -> MetalCompiledStroke? {
        guard !predictedSamples.isEmpty, !stroke.samples.isEmpty else { return nil }
        guard stroke.shape == nil, !stroke.isNote, !stroke.isImage, !stroke.isText, !stroke.isTable else {
            return nil
        }
        // Carry trailing confirmed samples so nib direction/force/width transitions seamlessly
        // without pinching or re-applying the stroke-start taper/hover ramp.
        // The scene additionally shares the confirmed live stroke's highlighter stencil
        // reference with this tail (see MetalPageScene), so the anchor overlap region is
        // painted exactly once — no double alpha at the pen tip.
        let tailAnchorCount: Int
        if stroke.appearance.kind == "ballpoint" || stroke.tool == .highlighter {
            tailAnchorCount = min(stroke.samples.count, 2)
        } else if stroke.appearance.kind == "fountain" || stroke.appearance.kind == "brush" {
            tailAnchorCount = min(stroke.samples.count, 5)
        } else {
            tailAnchorCount = min(stroke.samples.count, 3)
        }
        var tail = stroke
        tail.samples = Array(stroke.samples.suffix(tailAnchorCount)) + predictedSamples
        return MetalStrokeTessellator.compile(
            tail, aspect: aspect, widthMM: widthMM, isLive: true, isPredictedTail: true
        )
    }
}
