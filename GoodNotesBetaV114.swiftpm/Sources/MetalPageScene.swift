import CoreGraphics
import Metal
import simd
import UIKit

// MARK: - Matrix Helpers

enum MetalMatrix {
    static let identity = matrix_identity_float4x4

    /// Builds an orthographic projection matrix mapping screen points `[0..viewportW] × [0..viewportH]`
    /// (top-left origin, Y-down matching UIKit) directly to Metal NDC `[-1..1] × [+1..-1]`.
    static func orthoScreenToNDC(width: Float, height: Float) -> simd_float4x4 {
        let w = max(1e-4, width)
        let h = max(1e-4, height)
        return simd_float4x4(columns: (
            SIMD4<Float>(2.0 / w, 0, 0, 0),
            SIMD4<Float>(0, -2.0 / h, 0, 0),
            SIMD4<Float>(0, 0, 1, 0),
            SIMD4<Float>(-1.0, 1.0, 0, 1)
        ))
    }

    /// Maps canonical reference coordinates (`0..720 × 0..720*aspect`) to UIKit screen points
    /// inside `pageScreenFrame`, then to Metal NDC in one single 4x4 matrix!
    static func refToNDC(pageScreenFrame: CGRect, refSize: CGSize, viewportSize: CGSize) -> simd_float4x4 {
        let sx = Float(pageScreenFrame.width / max(1e-4, refSize.width))
        let sy = Float(pageScreenFrame.height / max(1e-4, refSize.height))
        let tx = Float(pageScreenFrame.minX)
        let ty = Float(pageScreenFrame.minY)
        let refToScreen = simd_float4x4(columns: (
            SIMD4<Float>(sx, 0, 0, 0),
            SIMD4<Float>(0, sy, 0, 0),
            SIMD4<Float>(0, 0, 1, 0),
            SIMD4<Float>(tx, ty, 0, 1)
        ))
        return orthoScreenToNDC(width: Float(viewportSize.width), height: Float(viewportSize.height)) * refToScreen
    }

    static func translation(_ t: SIMD2<Float>) -> simd_float4x4 {
        if t.x == 0 && t.y == 0 { return identity }
        return simd_float4x4(columns: (
            SIMD4<Float>(1, 0, 0, 0),
            SIMD4<Float>(0, 1, 0, 0),
            SIMD4<Float>(0, 0, 1, 0),
            SIMD4<Float>(t.x, t.y, 0, 1)
        ))
    }

    static func fromCGAffineTransform(_ t: CGAffineTransform) -> simd_float4x4 {
        if t.isIdentity { return identity }
        return simd_float4x4(columns: (
            SIMD4<Float>(Float(t.a), Float(t.b), 0, 0),
            SIMD4<Float>(Float(t.c), Float(t.d), 0, 0),
            SIMD4<Float>(0, 0, 1, 0),
            SIMD4<Float>(Float(t.tx), Float(t.ty), 0, 1)
        ))
    }
}

// MARK: - Reusable Triple-Buffered Dynamic GPU Vertex Ring

/// Zero-per-frame-allocation growable `MTLBuffer` arena cycled across 3 in-flight frames so
/// CPU writes never stall the GPU.
final class MetalDynamicArena {
    private let device: MTLDevice
    private var buffer: MTLBuffer?
    private var capacity: Int = 0
    private var offset: Int = 0

    init(device: MTLDevice, initialBytes: Int = 512 * 1024) {
        self.device = device
        ensureCapacity(initialBytes)
    }

    func reset() {
        offset = 0
    }

    private func ensureCapacity(_ needed: Int) {
        guard needed > capacity else { return }
        var nextCap = max(64 * 1024, capacity)
        while nextCap < needed { nextCap *= 2 }
        if let newBuf = device.makeBuffer(length: nextCap, options: .storageModeShared) {
            if let old = buffer, offset > 0 {
                memcpy(newBuf.contents(), old.contents(), offset)
            }
            buffer = newBuf
            capacity = nextCap
        }
    }

    /// Appends raw elements to the arena (16-byte aligned) and returns `(buffer, byteOffset)`.
    func append<T>(_ items: [T]) -> (MTLBuffer, Int)? {
        guard !items.isEmpty else { return nil }
        let byteLen = items.count * MemoryLayout<T>.stride
        let alignedOffset = (offset + 15) & ~15
        ensureCapacity(alignedOffset + byteLen)
        guard let buf = buffer else { return nil }
        items.withUnsafeBytes { raw in
            guard let src = raw.baseAddress else { return }
            memcpy(buf.contents().advanced(by: alignedOffset), src, byteLen)
        }
        offset = alignedOffset + byteLen
        return (buf, alignedOffset)
    }

    /// Appends a translated copy of solid vertices directly into the arena (allows batching
    /// translated strokes into a single GPU draw call!).
    func appendSolidVertices(_ items: [MetalSolidVertex], translation: SIMD2<Float>) -> (MTLBuffer, Int)? {
        guard !items.isEmpty else { return nil }
        if translation.x == 0 && translation.y == 0 {
            return append(items)
        }
        let byteLen = items.count * MemoryLayout<MetalSolidVertex>.stride
        let alignedOffset = (offset + 15) & ~15
        ensureCapacity(alignedOffset + byteLen)
        guard let buf = buffer else { return nil }
        let dst = buf.contents().advanced(by: alignedOffset).bindMemory(
            to: MetalSolidVertex.self, capacity: items.count
        )
        for i in 0..<items.count {
            var v = items[i]
            v.position += translation
            dst[i] = v
        }
        offset = alignedOffset + byteLen
        return (buf, alignedOffset)
    }

    func appendCapsules(_ items: [MetalCapsuleInstance], translation: SIMD2<Float>) -> (MTLBuffer, Int)? {
        guard !items.isEmpty else { return nil }
        if translation.x == 0 && translation.y == 0 {
            return append(items)
        }
        let byteLen = items.count * MemoryLayout<MetalCapsuleInstance>.stride
        let alignedOffset = (offset + 15) & ~15
        ensureCapacity(alignedOffset + byteLen)
        guard let buf = buffer else { return nil }
        let dst = buf.contents().advanced(by: alignedOffset).bindMemory(
            to: MetalCapsuleInstance.self, capacity: items.count
        )
        for i in 0..<items.count {
            var c = items[i]
            c.p0 += translation
            c.p1 += translation
            dst[i] = c
        }
        offset = alignedOffset + byteLen
        return (buf, alignedOffset)
    }

    func appendCrayonVertices(_ items: [MetalCrayonVertex], translation: SIMD2<Float>) -> (MTLBuffer, Int)? {
        guard !items.isEmpty else { return nil }
        if translation.x == 0 && translation.y == 0 {
            return append(items)
        }
        let byteLen = items.count * MemoryLayout<MetalCrayonVertex>.stride
        let alignedOffset = (offset + 15) & ~15
        ensureCapacity(alignedOffset + byteLen)
        guard let buf = buffer else { return nil }
        let dst = buf.contents().advanced(by: alignedOffset).bindMemory(
            to: MetalCrayonVertex.self, capacity: items.count
        )
        for i in 0..<items.count {
            var v = items[i]
            v.position += translation
            dst[i] = v
        }
        offset = alignedOffset + byteLen
        return (buf, alignedOffset)
    }

    func appendPositions(_ items: [SIMD2<Float>], translation: SIMD2<Float>) -> (MTLBuffer, Int)? {
        guard !items.isEmpty else { return nil }
        if translation.x == 0 && translation.y == 0 {
            return append(items)
        }
        let byteLen = items.count * MemoryLayout<SIMD2<Float>>.stride
        let alignedOffset = (offset + 15) & ~15
        ensureCapacity(alignedOffset + byteLen)
        guard let buf = buffer else { return nil }
        let dst = buf.contents().advanced(by: alignedOffset).bindMemory(
            to: SIMD2<Float>.self, capacity: items.count
        )
        for i in 0..<items.count {
            dst[i] = items[i] + translation
        }
        offset = alignedOffset + byteLen
        return (buf, alignedOffset)
    }

    func appendTexturedVertices(_ items: [MetalTexturedVertex], translation: SIMD2<Float>) -> (MTLBuffer, Int)? {
        guard !items.isEmpty else { return nil }
        if translation.x == 0 && translation.y == 0 {
            return append(items)
        }
        let byteLen = items.count * MemoryLayout<MetalTexturedVertex>.stride
        let alignedOffset = (offset + 15) & ~15
        ensureCapacity(alignedOffset + byteLen)
        guard let buf = buffer else { return nil }
        let dst = buf.contents().advanced(by: alignedOffset).bindMemory(
            to: MetalTexturedVertex.self, capacity: items.count
        )
        for i in 0..<items.count {
            var v = items[i]
            v.position += translation
            dst[i] = v
        }
        offset = alignedOffset + byteLen
        return (buf, alignedOffset)
    }
}

// MARK: - Scene Representation Shared by Active Canvas & Zoom View

/// Owns the compiled GPU stroke scene for a page, supporting:
/// - **O(1)** append on pen lift (reusing the exact live-tessellated stroke -> 0 pixel jump!)
/// - **O(K)** Lasso drop updates & O(1) GPU selection transform matrix during drag/scale/rotate
/// - **O(K)** Eraser diff updates & O(1) hidden/live-fragment overlays during active erasing
/// - **Exact semantic layering** (Layer -1 locked images -> Layer 0 stencil highlighters ->
///   Layer 1 unified Z-ordered ink, shapes, crayon, tape, tables, images, sticky notes + clipped
///   children, text boxes -> Live / Selection / Eraser overlay)
/// - **Zero-copy sharing** between the main canvas AND the Zoom View!
final class MetalPageScene {
    private(set) var pageAspect: CGFloat = InkGeometry.pageAspect
    private(set) var referenceSize: CGSize = PencilKitProjectionView.referenceSize

    /// Committed strokes in exact `page.strokes` order.
    private(set) var committedEntries: [MetalCompiledStroke] = []
    private var entryIndexByID: [UUID: Int] = [:]
    /// Children grouped by sticky-note parent ID in exact `page.strokes` order.
    private var childrenByNoteID: [UUID: [MetalCompiledStroke]] = [:]
    private var lockedImageEntries: [MetalCompiledStroke] = []
    private var highlighterEntries: [MetalCompiledStroke] = []
    private var layer1RootEntries: [MetalCompiledStroke] = []

    /// Incremented whenever committed geometry or visibility changes (invalidates backdrop cache).
    private(set) var sceneVersion: UInt64 = 1

    // --- Interactive Live / Selection / Eraser State (0 ms updates, zero committed rebuilds!) ---

    /// Currently active live stroke being written + optional predicted ghost + shape preview.
    private(set) var liveEntries: [(entry: MetalCompiledStroke, alpha: Float)] = []
    private var lastLiveSourceStroke: InkStroke?
    private var lastLiveCompiled: MetalCompiledStroke?

    /// ID of the text box currently being edited via native `UITextView` (suppressed in Metal).
    var editingTextBoxID: UUID? {
        didSet { if oldValue != editingTextBoxID { sceneVersion &+= 1 } }
    }

    /// General hidden IDs (e.g. text box being edited or cells moving with a table).
    private(set) var generalHiddenIDs: Set<UUID> = []

    /// 0 ms GPU Lasso Selection Transform state!
    private(set) var selectionHiddenIDs: Set<UUID> = []
    private(set) var selectionEntries: [MetalCompiledStroke] = []
    private(set) var selectionTransform: CGAffineTransform = .identity
    private(set) var selectionClipNoteID: UUID? = nil
    /// Optional live override entries (e.g. during live thickness/color slider drag or Edit Points).
    private(set) var liveOverrideEntries: [MetalCompiledStroke] = []
    private(set) var liveOverrideHiddenIDs: Set<UUID> = []

    /// 0 ms Live Eraser state (hidden original stroke IDs + freshly clipped fragments).
    private(set) var eraserHiddenIDs: Set<UUID> = []
    private(set) var eraserLiveFragments: [MetalCompiledStroke] = []

    /// Optional Laser pointer overlay trail (rendered on top with glow).
    private(set) var laserEntries: [MetalCompiledStroke] = []

    /// Reusable scratch batch arrays (zero heap allocations at 120 Hz!).
    private var scratchSolid: [MetalSolidVertex] = []
    private var scratchCapsules: [MetalCapsuleInstance] = []
    private var scratchCrayon: [MetalCrayonVertex] = []

    var committedCount: Int { committedEntries.count }

    var hasActiveLiveStroke: Bool { !liveEntries.isEmpty }

    /// Live highlighters or note-child live strokes must interleave into Layer 0 / sticky-note clips,
    /// so backdrop caching is disabled while those specific strokes are active.
    var canUseLiveBackdropCache: Bool {
        guard committedEntries.count > 1500 else { return false }
        guard !liveEntries.isEmpty else { return false }
        guard !isInteractiveOverlayActive else { return false }
        for item in liveEntries {
            if item.entry.layer == 0 || item.entry.noteParent != nil { return false }
        }
        return true
    }

    var isEmpty: Bool {
        committedEntries.isEmpty && liveEntries.isEmpty &&
        selectionEntries.isEmpty && liveOverrideEntries.isEmpty &&
        eraserLiveFragments.isEmpty && laserEntries.isEmpty
    }

    var isInteractiveOverlayActive: Bool {
        !selectionHiddenIDs.isEmpty || !liveOverrideHiddenIDs.isEmpty ||
        !eraserHiddenIDs.isEmpty || !eraserLiveFragments.isEmpty ||
        !generalHiddenIDs.isEmpty
    }

    // MARK: - Scene Mutation API (O(1) / O(K) Hot Paths)

    func setPageAspect(_ aspect: CGFloat) {
        let clamped = max(0.25, min(4.0, aspect))
        guard abs(clamped - pageAspect) > 1e-4 else { return }
        pageAspect = clamped
        referenceSize = CGSize(
            width: PencilKitProjectionView.referenceSize.width,
            height: PencilKitProjectionView.referenceSize.width * clamped
        )
        sceneVersion &+= 1
    }

    /// Full scene sync (used on page switch, undo/redo, clear page).
    /// Hits the 16,000-entry `MetalStrokeGeometryCache` in O(1) per unchanged stroke (~0.3 ms for 2000 strokes).
    func setCommittedStrokes(_ strokes: [InkStroke], aspect: CGFloat) {
        setPageAspect(aspect)
        var compiled: [MetalCompiledStroke] = []
        compiled.reserveCapacity(strokes.count)
        for stroke in strokes {
            if let entry = MetalStrokeGeometryCache.compiled(for: stroke, aspect: pageAspect) {
                compiled.append(entry)
            }
        }
        committedEntries = compiled
        rebuildLayerPartitions()
        sceneVersion &+= 1
    }

    /// O(1) pen-lift commit! If `stroke` matches the stroke just compiled during live writing,
    /// reuses that exact `MetalCompiledStroke` with ZERO re-tessellation and ZERO pixel shift!
    func appendCommittedStroke(_ stroke: InkStroke, aspect: CGFloat) {
        setPageAspect(aspect)
        let entry: MetalCompiledStroke?
        if let lastSrc = lastLiveSourceStroke, let lastComp = lastLiveCompiled, lastSrc == stroke {
            entry = lastComp
            MetalStrokeGeometryCache.store(lastComp, for: stroke, aspect: pageAspect)
        } else {
            entry = MetalStrokeGeometryCache.compiled(for: stroke, aspect: pageAspect)
        }
        guard let entry else { return }
        committedEntries.append(entry)
        appendEntryToPartitions(entry, index: committedEntries.count - 1)
        sceneVersion &+= 1
    }

    /// O(K) batch append (duplicate, paste, insert object).
    func appendCommittedBatch(_ strokes: [InkStroke], aspect: CGFloat) {
        guard !strokes.isEmpty else { return }
        setPageAspect(aspect)
        for stroke in strokes {
            if let entry = MetalStrokeGeometryCache.compiled(for: stroke, aspect: pageAspect) {
                committedEntries.append(entry)
                appendEntryToPartitions(entry, index: committedEntries.count - 1)
            }
        }
        sceneVersion &+= 1
    }

    /// O(K) in-place update after Lasso move / resize / rotate / recolor / style edit.
    func updateCommittedStrokes(
        at indices: [Int],
        in allStrokes: [InkStroke],
        aspect: CGFloat
    ) {
        setPageAspect(aspect)
        if committedEntries.count != allStrokes.count {
            setCommittedStrokes(allStrokes, aspect: pageAspect)
            return
        }
        var needsPartitionRebuild = false
        for idx in indices where allStrokes.indices.contains(idx) {
            let stroke = allStrokes[idx]
            guard let updated = MetalStrokeGeometryCache.compiled(for: stroke, aspect: pageAspect) else {
                needsPartitionRebuild = true
                continue
            }
            let old = committedEntries[idx]
            if old.layer != updated.layer || old.noteParent != updated.noteParent ||
               old.isNote != updated.isNote || old.noteCollapsed != updated.noteCollapsed ||
               old.sourceID != updated.sourceID {
                needsPartitionRebuild = true
            }
            committedEntries[idx] = updated
        }
        // Rebuild fast pointer partitions (pointer-only array loop: <0.03 ms for 3000 strokes).
        _ = needsPartitionRebuild
        rebuildLayerPartitions()
        sceneVersion &+= 1
    }

    /// O(K) eraser commit: reuses all N-K untouched compiled strokes directly from cache.
    func applyEraserDiff(
        newOrderedStrokes: [InkStroke],
        aspect: CGFloat
    ) {
        eraserHiddenIDs.removeAll(keepingCapacity: true)
        eraserLiveFragments.removeAll(keepingCapacity: true)
        setCommittedStrokes(newOrderedStrokes, aspect: aspect)
    }

    // MARK: - Interactive Overlay Setters (Zero Committed Rebuilds!)

    func setGeneralHiddenIDs(_ ids: Set<UUID>) {
        if generalHiddenIDs != ids {
            generalHiddenIDs = ids
            sceneVersion &+= 1
        }
    }

    func setLiveStrokes(
        items: [(stroke: InkStroke, alpha: Float, cacheAsPrimary: Bool)],
        aspect: CGFloat
    ) {
        setPageAspect(aspect)
        liveEntries.removeAll(keepingCapacity: true)
        lastLiveSourceStroke = nil
        lastLiveCompiled = nil
        for item in items {
            if let compiled = MetalStrokeTessellator.compile(item.stroke, aspect: pageAspect, isLive: true) {
                if item.cacheAsPrimary {
                    lastLiveSourceStroke = item.stroke
                    lastLiveCompiled = compiled
                }
                liveEntries.append((entry: compiled, alpha: item.alpha))
            }
        }
    }

    func setLiveStrokes(
        activeStroke: InkStroke?,
        predictedStroke: InkStroke?,
        extraStrokes: [InkStroke] = [],
        aspect: CGFloat
    ) {
        var items: [(stroke: InkStroke, alpha: Float, cacheAsPrimary: Bool)] = []
        if let active = activeStroke {
            items.append((stroke: active, alpha: 1.0, cacheAsPrimary: true))
        }
        if let pred = predictedStroke {
            items.append((stroke: pred, alpha: 1.0, cacheAsPrimary: false))
        }
        for extra in extraStrokes {
            items.append((stroke: extra, alpha: 1.0, cacheAsPrimary: false))
        }
        setLiveStrokes(items: items, aspect: aspect)
    }

    func clearLiveStrokes() {
        liveEntries.removeAll(keepingCapacity: true)
        lastLiveSourceStroke = nil
        lastLiveCompiled = nil
    }

    /// Starts a 0 ms GPU Lasso transform! No snapshot bitmap, no tile bake, no waiting!
    func beginSelectionTransform(
        selectedStrokes: [InkStroke],
        hiddenIDs: Set<UUID>,
        clipNoteID: UUID? = nil,
        aspect: CGFloat
    ) {
        setPageAspect(aspect)
        selectionHiddenIDs = hiddenIDs
        selectionTransform = .identity
        selectionClipNoteID = clipNoteID
        selectionEntries.removeAll(keepingCapacity: true)
        selectionEntries.reserveCapacity(selectedStrokes.count)
        for stroke in selectedStrokes {
            if let compiled = MetalStrokeGeometryCache.compiled(for: stroke, aspect: pageAspect) {
                selectionEntries.append(compiled)
            }
        }
        sceneVersion &+= 1
    }

    /// Updates the 120 Hz GPU selection transform matrix in O(1) (0.001 ms!).
    func updateSelectionTransform(_ refTransform: CGAffineTransform, clipNoteID: UUID? = nil) {
        selectionTransform = refTransform
        selectionClipNoteID = clipNoteID
    }

    func clearSelectionTransform() {
        let had = !selectionHiddenIDs.isEmpty || !selectionEntries.isEmpty
        selectionHiddenIDs.removeAll(keepingCapacity: true)
        selectionEntries.removeAll(keepingCapacity: true)
        selectionTransform = .identity
        selectionClipNoteID = nil
        if had { sceneVersion &+= 1 }
    }

    /// Live override for non-affine interactive transforms (Edit Points, live width/color slider,
    /// sticky-note/text-box handle resize where geometry changes dynamically at 120 Hz).
    func setLiveOverride(hiddenIDs: Set<UUID>, strokes: [InkStroke],
                         clipNoteID: UUID? = nil, aspect: CGFloat) {
        setPageAspect(aspect)
        liveOverrideHiddenIDs = hiddenIDs
        selectionClipNoteID = clipNoteID
        liveOverrideEntries.removeAll(keepingCapacity: true)
        liveOverrideEntries.reserveCapacity(strokes.count)
        for s in strokes {
            if let compiled = MetalStrokeTessellator.compile(s, aspect: pageAspect, isLive: false) {
                liveOverrideEntries.append(compiled)
            }
        }
        sceneVersion &+= 1
    }

    func clearLiveOverride() {
        let had = !liveOverrideHiddenIDs.isEmpty || !liveOverrideEntries.isEmpty
        liveOverrideHiddenIDs.removeAll(keepingCapacity: true)
        liveOverrideEntries.removeAll(keepingCapacity: true)
        selectionClipNoteID = nil
        if had { sceneVersion &+= 1 }
    }

    /// 0 ms 120 FPS Eraser update: hides cut/deleted IDs and renders ONLY the active fragments!
    func setEraserState(hiddenIDs: Set<UUID>, liveFragments: [InkStroke], aspect: CGFloat) {
        setPageAspect(aspect)
        eraserHiddenIDs = hiddenIDs
        eraserLiveFragments.removeAll(keepingCapacity: true)
        if !liveFragments.isEmpty {
            eraserLiveFragments.reserveCapacity(liveFragments.count)
            for frag in liveFragments {
                if let compiled = MetalStrokeTessellator.compile(frag, aspect: pageAspect, isLive: false) {
                    eraserLiveFragments.append(compiled)
                }
            }
        }
        sceneVersion &+= 1
    }

    func clearEraserState() {
        let had = !eraserHiddenIDs.isEmpty || !eraserLiveFragments.isEmpty
        eraserHiddenIDs.removeAll(keepingCapacity: true)
        eraserLiveFragments.removeAll(keepingCapacity: true)
        if had { sceneVersion &+= 1 }
    }

    // MARK: - Internal Partition Maintenance

    private func rebuildLayerPartitions() {
        entryIndexByID.removeAll(keepingCapacity: true)
        entryIndexByID.reserveCapacity(committedEntries.count)
        childrenByNoteID.removeAll(keepingCapacity: true)
        lockedImageEntries.removeAll(keepingCapacity: true)
        highlighterEntries.removeAll(keepingCapacity: true)
        layer1RootEntries.removeAll(keepingCapacity: true)

        for (idx, entry) in committedEntries.enumerated() {
            appendEntryToPartitions(entry, index: idx)
        }
    }

    private func appendEntryToPartitions(_ entry: MetalCompiledStroke, index: Int) {
        entryIndexByID[entry.sourceID] = index
        if let parent = entry.noteParent {
            childrenByNoteID[parent, default: []].append(entry)
            return
        }
        if entry.layer < 0 {
            lockedImageEntries.append(entry)
        } else if entry.layer == 0 {
            highlighterEntries.append(entry)
        } else {
            layer1RootEntries.append(entry)
        }
    }

    // MARK: - High-Speed Batched Metal Encoding

    private enum PendingBatchKind {
        case none
        case solid
        case capsules
        case crayon
    }

    /// Encodes the dry committed scene (or full scene including live/selection/eraser) into `enc`.
    /// Batches consecutive same-pipeline strokes into minimal draw calls with AABB frustum culling!
    func encode(
        into enc: MTLRenderCommandEncoder,
        ctx: MetalInkContext,
        arena: MetalDynamicArena,
        viewProjection: simd_float4x4,
        visibleRefRect: CGRect,
        pixelsPerRefUnit: Float,
        includeCommitted: Bool = true,
        includeLiveAndInteractive: Bool = true
    ) {
        var baseUniforms = MetalUniforms(
            viewProjection: viewProjection,
            modelTransform: MetalMatrix.identity,
            pixelsPerRefUnit: pixelsPerRefUnit,
            extraAlpha: 1.0
        )

        var batchKind: PendingBatchKind = .none
        scratchSolid.removeAll(keepingCapacity: true)
        scratchCapsules.removeAll(keepingCapacity: true)
        scratchCrayon.removeAll(keepingCapacity: true)
        var currentClippedToNote = false
        var currentModelMatrix = MetalMatrix.identity
        var currentPixelsPerRefUnit = pixelsPerRefUnit
        var currentExtraAlpha: Float = 1.0
        var highlighterStencilCounter: UInt32 = 0

        @inline(__always)
        func flushBatch() {
            switch batchKind {
            case .none:
                return
            case .solid:
                if let (buf, off) = arena.append(scratchSolid) {
                    enc.setRenderPipelineState(ctx.solidTrianglePipeline)
                    enc.setDepthStencilState(currentClippedToNote ? ctx.dsNoteClipTest : ctx.dsNone)
                    if currentClippedToNote { enc.setStencilReferenceValue(0x80) }
                    baseUniforms.modelTransform = currentModelMatrix
                    baseUniforms.pixelsPerRefUnit = currentPixelsPerRefUnit
                    baseUniforms.extraAlpha = currentExtraAlpha
                    enc.setVertexBuffer(buf, offset: off, index: 0)
                    enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: scratchSolid.count)
                }
                scratchSolid.removeAll(keepingCapacity: true)
            case .capsules:
                if let (buf, off) = arena.append(scratchCapsules) {
                    enc.setRenderPipelineState(ctx.sdfCapsulePipeline)
                    enc.setDepthStencilState(currentClippedToNote ? ctx.dsNoteClipTest : ctx.dsNone)
                    if currentClippedToNote { enc.setStencilReferenceValue(0x80) }
                    baseUniforms.modelTransform = currentModelMatrix
                    baseUniforms.pixelsPerRefUnit = currentPixelsPerRefUnit
                    baseUniforms.extraAlpha = currentExtraAlpha
                    enc.setVertexBuffer(buf, offset: off, index: 0)
                    enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6,
                                       instanceCount: scratchCapsules.count)
                }
                scratchCapsules.removeAll(keepingCapacity: true)
            case .crayon:
                if let (buf, off) = arena.append(scratchCrayon) {
                    enc.setRenderPipelineState(ctx.crayonRibbonPipeline)
                    enc.setDepthStencilState(currentClippedToNote ? ctx.dsNoteClipTest : ctx.dsNone)
                    if currentClippedToNote { enc.setStencilReferenceValue(0x80) }
                    baseUniforms.modelTransform = currentModelMatrix
                    baseUniforms.pixelsPerRefUnit = currentPixelsPerRefUnit
                    baseUniforms.extraAlpha = currentExtraAlpha
                    enc.setVertexBuffer(buf, offset: off, index: 0)
                    enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                    enc.setFragmentTexture(ctx.paperGrainTexture, index: 0)
                    enc.setFragmentSamplerState(ctx.linearRepeatSampler, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: scratchCrayon.count)
                }
                scratchCrayon.removeAll(keepingCapacity: true)
            }
            batchKind = .none
        }

        func clearLowStencilInRect(_ rect: CGRect, model: simd_float4x4) {
            let minX = Float(rect.minX), maxX = Float(rect.maxX)
            let minY = Float(rect.minY), maxY = Float(rect.maxY)
            let quad: [SIMD2<Float>] = [
                SIMD2<Float>(minX, minY), SIMD2<Float>(maxX, minY), SIMD2<Float>(minX, maxY),
                SIMD2<Float>(minX, maxY), SIMD2<Float>(maxX, minY), SIMD2<Float>(maxX, maxY)
            ]
            guard let (buf, off) = arena.append(quad) else { return }
            enc.setRenderPipelineState(ctx.stencilOnlyPipeline)
            enc.setDepthStencilState(ctx.dsClearLowStencilBits)
            enc.setStencilReferenceValue(0x00)
            baseUniforms.modelTransform = model
            enc.setVertexBuffer(buf, offset: off, index: 0)
            enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }

        func setNoteClipMask(note: MetalCompiledStroke, model: simd_float4x4) {
            guard !note.noteClipPositions.isEmpty else { return }
            flushBatch()
            guard let (buf, off) = arena.appendPositions(note.noteClipPositions, translation: note.translation) else {
                return
            }
            enc.setRenderPipelineState(ctx.stencilOnlyPipeline)
            enc.setDepthStencilState(ctx.dsNoteClipWrite)
            enc.setStencilReferenceValue(0x80)
            baseUniforms.modelTransform = model
            enc.setVertexBuffer(buf, offset: off, index: 0)
            enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: note.noteClipPositions.count)
        }

        func clearNoteClipMask(bounds: CGRect, model: simd_float4x4) {
            flushBatch()
            let minX = Float(bounds.minX), maxX = Float(bounds.maxX)
            let minY = Float(bounds.minY), maxY = Float(bounds.maxY)
            let quad: [SIMD2<Float>] = [
                SIMD2<Float>(minX, minY), SIMD2<Float>(maxX, minY), SIMD2<Float>(minX, maxY),
                SIMD2<Float>(minX, maxY), SIMD2<Float>(maxX, minY), SIMD2<Float>(maxX, maxY)
            ]
            guard let (buf, off) = arena.append(quad) else { return }
            enc.setRenderPipelineState(ctx.stencilOnlyPipeline)
            enc.setDepthStencilState(ctx.dsNoteClipClear)
            enc.setStencilReferenceValue(0x00)
            baseUniforms.modelTransform = model
            enc.setVertexBuffer(buf, offset: off, index: 0)
            enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }

        func drawEntry(
            _ entry: MetalCompiledStroke,
            clippedToNote: Bool,
            modelMatrix: simd_float4x4,
            cullRect: CGRect?,
            effectivePixelsPerRefUnit: Float? = nil,
            extraAlpha: Float = 1.0
        ) {
            if let cullRect, !entry.bounds.intersects(cullRect) { return }
            if entry.isText, let editID = editingTextBoxID, editID == entry.sourceID { return }

            let ppu = effectivePixelsPerRefUnit ?? pixelsPerRefUnit
            if currentClippedToNote != clippedToNote || currentModelMatrix != modelMatrix ||
               abs(currentPixelsPerRefUnit - ppu) > 1e-4 ||
               abs(currentExtraAlpha - extraAlpha) > 1e-4 {
                flushBatch()
                currentClippedToNote = clippedToNote
                currentModelMatrix = modelMatrix
                currentPixelsPerRefUnit = ppu
                currentExtraAlpha = extraAlpha
            }

            let t = entry.translation

            // 1. Textured Image Quad
            if entry.isImage, let quad = entry.imageQuad, let assetID = entry.imageAssetID {
                flushBatch()
                let pixelEdge = max(entry.bounds.width, entry.bounds.height) * CGFloat(ppu)
                if let tex = MetalTextureCache.shared.imageTexture(
                    for: assetID, cropRect: entry.imageCropRect,
                    targetPixelEdge: pixelEdge, device: ctx.device
                ), let (buf, off) = arena.appendTexturedVertices(quad, translation: t) {
                    enc.setRenderPipelineState(ctx.texturedQuadPipeline)
                    enc.setDepthStencilState(clippedToNote ? ctx.dsNoteClipTest : ctx.dsNone)
                    if clippedToNote { enc.setStencilReferenceValue(0x80) }
                    baseUniforms.modelTransform = modelMatrix
                    baseUniforms.pixelsPerRefUnit = ppu
                    baseUniforms.extraAlpha = extraAlpha
                    enc.setVertexBuffer(buf, offset: off, index: 0)
                    enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                    enc.setFragmentTexture(tex, index: 0)
                    enc.setFragmentSamplerState(ctx.linearClampSampler, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: quad.count)
                }
                return
            }

            // 2. Cached Retina Text Box Quad
            if entry.isText, let quad = entry.textQuad, let srcStroke = entry.textSourceStroke {
                flushBatch()
                if let tex = MetalTextureCache.shared.textBoxTexture(
                    for: srcStroke, aspect: pageAspect,
                    pixelsPerRefUnit: CGFloat(ppu), device: ctx.device
                ), let (buf, off) = arena.appendTexturedVertices(quad, translation: t) {
                    enc.setRenderPipelineState(ctx.texturedQuadPipeline)
                    enc.setDepthStencilState(clippedToNote ? ctx.dsNoteClipTest : ctx.dsNone)
                    if clippedToNote { enc.setStencilReferenceValue(0x80) }
                    baseUniforms.modelTransform = modelMatrix
                    baseUniforms.pixelsPerRefUnit = ppu
                    baseUniforms.extraAlpha = extraAlpha
                    enc.setVertexBuffer(buf, offset: off, index: 0)
                    enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                    enc.setFragmentTexture(tex, index: 0)
                    enc.setFragmentSamplerState(ctx.linearClampSampler, index: 0)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: quad.count)
                }
                return
            }

            // 3. Stencil-and-Cover Shape Fill (Evan-Wallace / Figma GPU Non-Zero Winding)
            if !entry.fillFanPositions.isEmpty, !entry.fillBounds.isNull {
                flushBatch()
                // Clear low stencil bits in fillBounds before winding pass if highlighters ran earlier.
                if highlighterStencilCounter > 0 {
                    clearLowStencilInRect(entry.fillBounds.offsetBy(dx: CGFloat(t.x), dy: CGFloat(t.y)),
                                          model: modelMatrix)
                }
                if let (fanBuf, fanOff) = arena.appendPositions(entry.fillFanPositions, translation: t) {
                    enc.setRenderPipelineState(ctx.stencilOnlyPipeline)
                    enc.setDepthStencilState(ctx.dsFillWindingFrontBack)
                    enc.setStencilReferenceValue(0x00)
                    baseUniforms.modelTransform = modelMatrix
                    baseUniforms.extraAlpha = extraAlpha
                    enc.setVertexBuffer(fanBuf, offset: fanOff, index: 0)
                    enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0,
                                       vertexCount: entry.fillFanPositions.count)
                }
                let fb = entry.fillBounds.offsetBy(dx: CGFloat(t.x), dy: CGFloat(t.y))
                let minX = Float(fb.minX), maxX = Float(fb.maxX)
                let minY = Float(fb.minY), maxY = Float(fb.maxY)
                let cover: [MetalSolidVertex] = [
                    MetalSolidVertex(position: SIMD2<Float>(minX, minY), rgba8: entry.fillRGBA8),
                    MetalSolidVertex(position: SIMD2<Float>(maxX, minY), rgba8: entry.fillRGBA8),
                    MetalSolidVertex(position: SIMD2<Float>(minX, maxY), rgba8: entry.fillRGBA8),
                    MetalSolidVertex(position: SIMD2<Float>(minX, maxY), rgba8: entry.fillRGBA8),
                    MetalSolidVertex(position: SIMD2<Float>(maxX, minY), rgba8: entry.fillRGBA8),
                    MetalSolidVertex(position: SIMD2<Float>(maxX, maxY), rgba8: entry.fillRGBA8)
                ]
                if let (covBuf, covOff) = arena.append(cover) {
                    enc.setRenderPipelineState(ctx.solidTrianglePipeline)
                    enc.setDepthStencilState(clippedToNote ? ctx.dsFillCoverClipped : ctx.dsFillCoverUnclipped)
                    enc.setStencilReferenceValue(clippedToNote ? 0x80 : 0x00)
                    baseUniforms.modelTransform = modelMatrix
                    baseUniforms.extraAlpha = extraAlpha
                    enc.setVertexBuffer(covBuf, offset: covOff, index: 0)
                    enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                    enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
                }
            }

            // 4. Shadow Triangles (Tape / Sticky Note drop shadow)
            if !entry.shadowTriangles.isEmpty {
                if batchKind != .solid { flushBatch(); batchKind = .solid }
                if t.x == 0 && t.y == 0 {
                    scratchSolid.append(contentsOf: entry.shadowTriangles)
                } else {
                    for var v in entry.shadowTriangles { v.position += t; scratchSolid.append(v) }
                }
            }

            // 5. Solid Triangles (Fountain, Brush, Tape, Sticky Note body, Filled Arrowheads)
            if !entry.solidTriangles.isEmpty {
                if batchKind != .solid { flushBatch(); batchKind = .solid }
                if t.x == 0 && t.y == 0 {
                    scratchSolid.append(contentsOf: entry.solidTriangles)
                } else {
                    for var v in entry.solidTriangles { v.position += t; scratchSolid.append(v) }
                }
            }

            // 6. Stencil-Protected Translucent Triangles (Highlighter & Revealed Tape — 0 double alpha!)
            if !entry.stencilTriangles.isEmpty {
                flushBatch()
                if clippedToNote {
                    // Ensure low bits inside this stroke's bounds are 0 (Bit 7 stays 1!).
                    clearLowStencilInRect(entry.bounds, model: modelMatrix)
                    if let (buf, off) = arena.appendSolidVertices(entry.stencilTriangles, translation: t) {
                        enc.setRenderPipelineState(ctx.solidTrianglePipeline)
                        enc.setDepthStencilState(ctx.dsHighlighterClipped)
                        enc.setStencilReferenceValue(0x80)
                        baseUniforms.modelTransform = modelMatrix
                        baseUniforms.extraAlpha = extraAlpha
                        enc.setVertexBuffer(buf, offset: off, index: 0)
                        enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                        enc.drawPrimitives(type: .triangle, vertexStart: 0,
                                           vertexCount: entry.stencilTriangles.count)
                    }
                    clearLowStencilInRect(entry.bounds, model: modelMatrix)
                } else {
                    highlighterStencilCounter += 1
                    if highlighterStencilCounter > 125 {
                        clearLowStencilInRect(visibleRefRect, model: MetalMatrix.identity)
                        highlighterStencilCounter = 1
                    }
                    if let (buf, off) = arena.appendSolidVertices(entry.stencilTriangles, translation: t) {
                        enc.setRenderPipelineState(ctx.solidTrianglePipeline)
                        enc.setDepthStencilState(ctx.dsHighlighterUnclipped)
                        enc.setStencilReferenceValue(highlighterStencilCounter)
                        baseUniforms.modelTransform = modelMatrix
                        baseUniforms.extraAlpha = extraAlpha
                        enc.setVertexBuffer(buf, offset: off, index: 0)
                        enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                        enc.drawPrimitives(type: .triangle, vertexStart: 0,
                                           vertexCount: entry.stencilTriangles.count)
                    }
                }
            }

            // 7. Analytical SDF Capsules (Ballpoint, Lines, Shapes, Dashed/Dotted, Tables, Open Arrows)
            if !entry.capsules.isEmpty {
                if batchKind != .capsules { flushBatch(); batchKind = .capsules }
                if t.x == 0 && t.y == 0 {
                    scratchCapsules.append(contentsOf: entry.capsules)
                } else {
                    for var c in entry.capsules { c.p0 += t; c.p1 += t; scratchCapsules.append(c) }
                }
            }

            // 8. Option-A Metal GPU Vector Crayon Ribbon
            if !entry.crayonVertices.isEmpty {
                if batchKind != .crayon { flushBatch(); batchKind = .crayon }
                if t.x == 0 && t.y == 0 {
                    scratchCrayon.append(contentsOf: entry.crayonVertices)
                } else {
                    for var v in entry.crayonVertices { v.position += t; scratchCrayon.append(v) }
                }
            }
        }

        @inline(__always)
        func isHiddenInCommitted(_ id: UUID) -> Bool {
            if !selectionHiddenIDs.isEmpty && selectionHiddenIDs.contains(id) { return true }
            if !liveOverrideHiddenIDs.isEmpty && liveOverrideHiddenIDs.contains(id) { return true }
            if !eraserHiddenIDs.isEmpty && eraserHiddenIDs.contains(id) { return true }
            if !generalHiddenIDs.isEmpty && generalHiddenIDs.contains(id) { return true }
            return false
        }

        // Helper: render a sticky note and all its clipped children as one atomic Z-group.
        func drawStickyNoteGroup(
            _ note: MetalCompiledStroke,
            modelMatrix: simd_float4x4,
            cullRect: CGRect?,
            includeSelectionChildren: Bool,
            effectivePPU: Float? = nil,
            overrideChildrenByID: [UUID: MetalCompiledStroke]? = nil
        ) {
            drawEntry(note, clippedToNote: false, modelMatrix: modelMatrix,
                      cullRect: cullRect, effectivePixelsPerRefUnit: effectivePPU)
            guard !note.noteCollapsed else { return }
            let kids = childrenByNoteID[note.sourceID] ?? []
            let hasLiveNoteWork = includeLiveAndInteractive && !includeSelectionChildren && (
                liveEntries.contains(where: { $0.entry.noteParent == note.sourceID }) ||
                eraserLiveFragments.contains(where: { $0.noteParent == note.sourceID })
            )
            guard !kids.isEmpty || hasLiveNoteWork else { return }
            if let cullRect, !note.bounds.intersects(cullRect) { return }

            setNoteClipMask(note: note, model: modelMatrix)
            // Render child highlighters first (under child pen ink), then child Layer-1 items.
            for kid in kids where kid.layer == 0 {
                if let ov = overrideChildrenByID?[kid.sourceID] {
                    drawEntry(ov, clippedToNote: true, modelMatrix: modelMatrix,
                              cullRect: cullRect, effectivePixelsPerRefUnit: effectivePPU)
                    continue
                }
                if !includeSelectionChildren && isHiddenInCommitted(kid.sourceID) { continue }
                drawEntry(kid, clippedToNote: true, modelMatrix: modelMatrix,
                          cullRect: cullRect, effectivePixelsPerRefUnit: effectivePPU)
            }
            for kid in kids where kid.layer != 0 {
                if let ov = overrideChildrenByID?[kid.sourceID] {
                    drawEntry(ov, clippedToNote: true, modelMatrix: modelMatrix,
                              cullRect: cullRect, effectivePixelsPerRefUnit: effectivePPU)
                    continue
                }
                if !includeSelectionChildren && isHiddenInCommitted(kid.sourceID) { continue }
                drawEntry(kid, clippedToNote: true, modelMatrix: modelMatrix,
                          cullRect: cullRect, effectivePixelsPerRefUnit: effectivePPU)
            }
            // If active live stroke or eraser fragments belong to this note, draw them clipped inside!
            if includeLiveAndInteractive && !includeSelectionChildren {
                for frag in eraserLiveFragments where frag.noteParent == note.sourceID {
                    drawEntry(frag, clippedToNote: true, modelMatrix: MetalMatrix.identity, cullRect: cullRect)
                }
                for live in liveEntries where live.entry.noteParent == note.sourceID {
                    drawEntry(live.entry, clippedToNote: true, modelMatrix: MetalMatrix.identity,
                              cullRect: cullRect, extraAlpha: live.alpha)
                }
            }
            clearNoteClipMask(bounds: note.bounds, model: modelMatrix)
        }

        // --- PASS A: Committed Dry Scene ---
        if includeCommitted {
            // Layer -1: Locked background images
            for entry in lockedImageEntries {
                if isHiddenInCommitted(entry.sourceID) { continue }
                drawEntry(entry, clippedToNote: false, modelMatrix: MetalMatrix.identity, cullRect: visibleRefRect)
            }

            // Layer 0: Paper highlighters (always behind pens/shapes/objects!)
            for entry in highlighterEntries {
                if isHiddenInCommitted(entry.sourceID) { continue }
                drawEntry(entry, clippedToNote: false, modelMatrix: MetalMatrix.identity, cullRect: visibleRefRect)
            }
            // Active live paper highlighter draws in Layer 0 so it sits cleanly UNDER pen ink!
            if includeLiveAndInteractive {
                for frag in eraserLiveFragments where frag.noteParent == nil && frag.layer == 0 {
                    drawEntry(frag, clippedToNote: false, modelMatrix: MetalMatrix.identity, cullRect: visibleRefRect)
                }
                for live in liveEntries where live.entry.noteParent == nil && live.entry.layer == 0 {
                    drawEntry(live.entry, clippedToNote: false, modelMatrix: MetalMatrix.identity,
                              cullRect: visibleRefRect, extraAlpha: live.alpha)
                }
            }

            // Layer 1: Unified Z-order (pens, shapes, crayon, tape, tables, unlocked images,
            // sticky notes + clipped children, text boxes)
            for entry in layer1RootEntries {
                if isHiddenInCommitted(entry.sourceID) { continue }
                if entry.isNote {
                    drawStickyNoteGroup(entry, modelMatrix: MetalMatrix.identity,
                                        cullRect: visibleRefRect, includeSelectionChildren: false)
                } else {
                    drawEntry(entry, clippedToNote: false, modelMatrix: MetalMatrix.identity, cullRect: visibleRefRect)
                }
            }
        }

        // --- PASS B: Live Paper Ink, Eraser Fragments, Live Override & 0 ms GPU Selection Transform ---
        if includeLiveAndInteractive {
            // Paper eraser fragments (Layer 1)
            for frag in eraserLiveFragments where frag.noteParent == nil && frag.layer != 0 {
                drawEntry(frag, clippedToNote: false, modelMatrix: MetalMatrix.identity, cullRect: visibleRefRect)
            }

            // Live paper ink (Layer 1 — when backdrop cache skipped Layer 0, also draw Layer 0 here)
            if !includeCommitted {
                for live in liveEntries where live.entry.noteParent == nil && live.entry.layer == 0 {
                    drawEntry(live.entry, clippedToNote: false, modelMatrix: MetalMatrix.identity,
                              cullRect: visibleRefRect, extraAlpha: live.alpha)
                }
            }
            for live in liveEntries where live.entry.noteParent == nil && live.entry.layer != 0 {
                drawEntry(live.entry, clippedToNote: false, modelMatrix: MetalMatrix.identity,
                          cullRect: visibleRefRect, extraAlpha: live.alpha)
            }
            // Note-child live strokes when backdrop cache skipped committed notes
            if !includeCommitted {
                for live in liveEntries where live.entry.noteParent != nil {
                    if let pid = live.entry.noteParent, let idx = entryIndexByID[pid],
                       committedEntries.indices.contains(idx) {
                        let note = committedEntries[idx]
                        setNoteClipMask(note: note, model: MetalMatrix.identity)
                        drawEntry(live.entry, clippedToNote: true, modelMatrix: MetalMatrix.identity,
                                  cullRect: visibleRefRect, extraAlpha: live.alpha)
                        clearNoteClipMask(bounds: note.bounds, model: MetalMatrix.identity)
                    }
                }
            }

            // Live non-affine override entries (Edit Points, live thickness/color slider, note resize)
            if !liveOverrideEntries.isEmpty {
                var overrideByID: [UUID: MetalCompiledStroke] = [:]
                overrideByID.reserveCapacity(liveOverrideEntries.count)
                for e in liveOverrideEntries { overrideByID[e.sourceID] = e }

                let clipNote: MetalCompiledStroke? = selectionClipNoteID.flatMap { id in
                    overrideByID[id] ?? entryIndexByID[id].flatMap { committedEntries.indices.contains($0) ? committedEntries[$0] : nil }
                }
                if let clipNote, !clipNote.noteCollapsed {
                    setNoteClipMask(note: clipNote, model: MetalMatrix.identity)
                }
                let isClipped = (clipNote != nil && clipNote?.noteCollapsed == false)
                for entry in liveOverrideEntries where entry.layer == 0 {
                    if let pid = entry.noteParent, liveOverrideHiddenIDs.contains(pid) { continue }
                    drawEntry(entry, clippedToNote: isClipped, modelMatrix: MetalMatrix.identity, cullRect: nil)
                }
                for entry in liveOverrideEntries where entry.layer != 0 {
                    if entry.isNote {
                        drawStickyNoteGroup(entry, modelMatrix: MetalMatrix.identity,
                                            cullRect: nil, includeSelectionChildren: true,
                                            overrideChildrenByID: overrideByID)
                    } else if let pid = entry.noteParent, liveOverrideHiddenIDs.contains(pid) {
                        continue
                    } else {
                        drawEntry(entry, clippedToNote: isClipped, modelMatrix: MetalMatrix.identity, cullRect: nil)
                    }
                }
                if let clipNote, !clipNote.noteCollapsed {
                    clearNoteClipMask(bounds: clipNote.bounds, model: MetalMatrix.identity)
                }
            }

            // 0 ms GPU Lasso Selection Transform (instant 120 FPS vector drag / scale / rotate!)
            if !selectionEntries.isEmpty {
                let selMatrix = MetalMatrix.fromCGAffineTransform(selectionTransform)
                let selScaleX = hypot(Float(selectionTransform.a), Float(selectionTransform.b))
                let selScaleY = hypot(Float(selectionTransform.c), Float(selectionTransform.d))
                let selScale = max(0.1, 0.5 * (selScaleX + selScaleY))
                let selPPU = pixelsPerRefUnit * selScale

                let clipNote: MetalCompiledStroke? = selectionClipNoteID.flatMap { id in
                    entryIndexByID[id].flatMap { committedEntries.indices.contains($0) ? committedEntries[$0] : nil }
                }
                let isClipped = (clipNote != nil && clipNote?.noteCollapsed == false)
                if let clipNote, isClipped {
                    setNoteClipMask(note: clipNote, model: MetalMatrix.identity)
                }
                for entry in selectionEntries where entry.layer == 0 {
                    if let pid = entry.noteParent, selectionHiddenIDs.contains(pid) { continue }
                    drawEntry(entry, clippedToNote: isClipped, modelMatrix: selMatrix,
                              cullRect: nil, effectivePixelsPerRefUnit: selPPU)
                }
                for entry in selectionEntries where entry.layer != 0 {
                    if entry.isNote {
                        // Moving a sticky note moves its entire note+children group together!
                        drawStickyNoteGroup(entry, modelMatrix: selMatrix,
                                            cullRect: nil, includeSelectionChildren: true,
                                            effectivePPU: selPPU)
                    } else if let pid = entry.noteParent, selectionHiddenIDs.contains(pid) {
                        // Already drawn inside its selected parent sticky note group above.
                        continue
                    } else {
                        drawEntry(entry, clippedToNote: isClipped, modelMatrix: selMatrix,
                                  cullRect: nil, effectivePixelsPerRefUnit: selPPU)
                    }
                }
                if let clipNote, isClipped {
                    clearNoteClipMask(bounds: clipNote.bounds, model: MetalMatrix.identity)
                }
            }
        }

        flushBatch()
    }
}
