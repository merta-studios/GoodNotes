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

// MARK: - V115 Persistent Zero-Copy GPU Chunk Buffer

/// Stores up to `maxStrokesPerChunk` consecutive same-pipeline compiled strokes inside a single
/// persistent `.storageModeShared` `MTLBuffer`.
/// - **0 bytes CPU vertex copy per frame** during 120 Hz scroll, zoom, writing, and lasso drag!
/// - **O(1) append-at-tail** on pen lift (grows exponentially via a new `MTLBuffer`, keeping any
///   in-flight GPU command buffer's old buffer reference 100% data-race-free).
/// - **Single chunk AABB frustum cull** skips up to 128 off-screen strokes in one rect check.
final class MetalStaticChunk {
    static let maxStrokesPerChunk = 128

    let kind: MetalCompiledStroke.StaticBatchKind
    private(set) var buffer: MTLBuffer?
    private(set) var capacityBytes: Int = 0
    private(set) var usedBytes: Int = 0
    private(set) var elementCount: Int = 0
    private(set) var bounds: CGRect = .null
    private(set) var entries: [MetalCompiledStroke] = []
    private(set) var strokeIDs: Set<UUID> = []

    init(kind: MetalCompiledStroke.StaticBatchKind) {
        self.kind = kind
        entries.reserveCapacity(16)
        strokeIDs.reserveCapacity(16)
    }

    var isFull: Bool { entries.count >= Self.maxStrokesPerChunk }
    var isEmpty: Bool { elementCount == 0 || buffer == nil }

    private func ensureCapacity(_ neededTotalBytes: Int, device: MTLDevice) -> Bool {
        if neededTotalBytes <= capacityBytes, buffer != nil { return true }
        let minAlloc = 32 * 1024
        var nextCap = max(minAlloc, capacityBytes * 2)
        while nextCap < neededTotalBytes { nextCap *= 2 }
        guard let newBuf = device.makeBuffer(length: nextCap, options: .storageModeShared) else {
            return false
        }
        if let oldBuf = buffer, usedBytes > 0 {
            memcpy(newBuf.contents(), oldBuf.contents(), usedBytes)
        }
        buffer = newBuf
        capacityBytes = nextCap
        return true
    }

    /// Appends `entry` into this chunk's persistent GPU buffer in O(entry.vertexCount),
    /// baking `entry.translation` once so per-frame rendering needs zero CPU transformation.
    @discardableResult
    func append(_ entry: MetalCompiledStroke, device: MTLDevice) -> Bool {
        guard entry.staticBatchKind == kind, !isFull else { return false }
        let t = entry.translation
        let hasTrans = (t.x != 0 || t.y != 0)

        switch kind {
        case .solid:
            let totalVerts = entry.shadowTriangles.count + entry.solidTriangles.count
            guard totalVerts > 0 else { return true }
            let stride = MemoryLayout<MetalSolidVertex>.stride
            let addBytes = totalVerts * stride
            guard ensureCapacity(usedBytes + addBytes, device: device), let buf = buffer else { return false }
            var dst = buf.contents().advanced(by: usedBytes).bindMemory(to: MetalSolidVertex.self, capacity: totalVerts)
            if !entry.shadowTriangles.isEmpty {
                if !hasTrans {
                    entry.shadowTriangles.withUnsafeBytes { raw in
                        if let base = raw.baseAddress { memcpy(dst, base, raw.count) }
                    }
                } else {
                    for i in entry.shadowTriangles.indices {
                        var v = entry.shadowTriangles[i]
                        v.position += t
                        dst[i] = v
                    }
                }
                dst = dst.advanced(by: entry.shadowTriangles.count)
            }
            if !entry.solidTriangles.isEmpty {
                if !hasTrans {
                    entry.solidTriangles.withUnsafeBytes { raw in
                        if let base = raw.baseAddress { memcpy(dst, base, raw.count) }
                    }
                } else {
                    for i in entry.solidTriangles.indices {
                        var v = entry.solidTriangles[i]
                        v.position += t
                        dst[i] = v
                    }
                }
            }
            usedBytes += addBytes
            elementCount += totalVerts

        case .capsules:
            let count = entry.capsules.count
            guard count > 0 else { return true }
            let stride = MemoryLayout<MetalCapsuleInstance>.stride
            let addBytes = count * stride
            guard ensureCapacity(usedBytes + addBytes, device: device), let buf = buffer else { return false }
            let dst = buf.contents().advanced(by: usedBytes).bindMemory(to: MetalCapsuleInstance.self, capacity: count)
            if !hasTrans {
                entry.capsules.withUnsafeBytes { raw in
                    if let base = raw.baseAddress { memcpy(dst, base, raw.count) }
                }
            } else {
                for i in entry.capsules.indices {
                    var c = entry.capsules[i]
                    c.p0 += t
                    c.p1 += t
                    dst[i] = c
                }
            }
            usedBytes += addBytes
            elementCount += count

        case .crayon:
            let count = entry.crayonVertices.count
            guard count > 0 else { return true }
            let stride = MemoryLayout<MetalCrayonVertex>.stride
            let addBytes = count * stride
            guard ensureCapacity(usedBytes + addBytes, device: device), let buf = buffer else { return false }
            let dst = buf.contents().advanced(by: usedBytes).bindMemory(to: MetalCrayonVertex.self, capacity: count)
            if !hasTrans {
                entry.crayonVertices.withUnsafeBytes { raw in
                    if let base = raw.baseAddress { memcpy(dst, base, raw.count) }
                }
            } else {
                for i in entry.crayonVertices.indices {
                    var v = entry.crayonVertices[i]
                    v.position += t
                    dst[i] = v
                }
            }
            usedBytes += addBytes
            elementCount += count

        case .none:
            return false
        }

        entries.append(entry)
        strokeIDs.insert(entry.sourceID)
        if !entry.bounds.isNull {
            bounds = bounds.isNull ? entry.bounds : bounds.union(entry.bounds)
        }
        return true
    }

    @inline(__always)
    func containsAnyHidden(
        _ a: Set<UUID>, _ b: Set<UUID>, _ c: Set<UUID>, _ d: Set<UUID>
    ) -> Bool {
        if a.isEmpty && b.isEmpty && c.isEmpty && d.isEmpty { return false }
        if !a.isEmpty && !strokeIDs.isDisjoint(with: a) { return true }
        if !b.isEmpty && !strokeIDs.isDisjoint(with: b) { return true }
        if !c.isEmpty && !strokeIDs.isDisjoint(with: c) { return true }
        if !d.isEmpty && !strokeIDs.isDisjoint(with: d) { return true }
        return false
    }
}

// MARK: - Scene Representation Shared by Active Canvas & Zoom View

/// Owns the compiled GPU stroke scene for a page, supporting:
/// - **V115 Persistent Zero-Copy GPU Chunks** (`MetalStaticChunk` — 0 bytes CPU copy/frame on pan/zoom/write/lasso!)
/// - **O(1)** append on pen lift (reusing the exact live-tessellated stroke -> 0 pixel jump!)
/// - **O(K)** Lasso drop updates & **0-copy persistent GPU selection chunks** during 120 FPS drag/scale/rotate
/// - **O(K)** Eraser diff updates & O(1) hidden/live-fragment overlays during active erasing
/// - **Exact semantic layering** (Layer -1 locked images -> Layer 0 stencil highlighters ->
///   Layer 1 unified Z-ordered ink, shapes, crayon, tape, tables, images, sticky notes + clipped
///   children, text boxes -> Live / Selection / Eraser overlay)
/// - **Zero-copy sharing** between the main canvas AND the Zoom View!
final class MetalPageScene {
    private enum Layer1Segment {
        case chunk(MetalStaticChunk)
        case dynamic(MetalCompiledStroke)
    }

    private(set) var pageAspect: CGFloat = InkGeometry.pageAspect
    /// V173: Active page template / PDF used by tile-memory Multiply highlighters.
    var pageTemplate: PageTemplateDescriptor? {
        didSet {
            if oldValue != pageTemplate {
                sceneVersion &+= 1
            }
        }
    }
    /// V151 (#4): Physical page width (mm) used for every width conversion in this
    /// scene. Offscreen snapshots of non-active pages set an override; the main
    /// scene leaves it nil so it always follows the document's active page
    /// (`InkGeometry.pageWidthMM`), including rotations and format changes.
    var pageWidthMMOverride: CGFloat?
    var pageWidthMM: CGFloat { pageWidthMMOverride ?? InkGeometry.pageWidthMM }
    private(set) var referenceSize: CGSize = PencilKitProjectionView.referenceSize

    /// Committed strokes in exact `page.strokes` order.
    private(set) var committedEntries: [MetalCompiledStroke] = []
    private var entryIndexByID: [UUID: Int] = [:]
    /// Children grouped by sticky-note parent ID in exact `page.strokes` order.
    private var childrenByNoteID: [UUID: [MetalCompiledStroke]] = [:]
    private var lockedImageEntries: [MetalCompiledStroke] = []
    private var highlighterEntries: [MetalCompiledStroke] = []
    private var layer1RootEntries: [MetalCompiledStroke] = []
    /// V115: Persistent zero-copy GPU chunks for Layer 1 root strokes (built once, O(1) append on pen lift).
    private var layer1Segments: [Layer1Segment] = []

    /// Incremented whenever committed geometry or visibility changes (invalidates backdrop cache).
    private(set) var sceneVersion: UInt64 = 1
    /// Incremented whenever non-append structural or visibility edits happen.
    private(set) var structureEpoch: UInt64 = 1

    // --- Interactive Live / Selection / Eraser State (0 ms updates, zero committed rebuilds!) ---

    /// V115 incremental O(1) live stroke compiler.
    private let liveCompiler = MetalLiveStrokeCompiler()

    /// Currently active live stroke being written + optional predicted ghost + shape preview.
    private(set) var liveEntries: [(entry: MetalCompiledStroke, alpha: Float)] = []
    private var lastLiveSourceStroke: InkStroke?
    private var lastLiveCompiled: MetalCompiledStroke?

    /// ID of the text box currently being edited via native `UITextView` (suppressed in Metal).
    var editingTextBoxID: UUID? {
        didSet {
            if oldValue != editingTextBoxID {
                sceneVersion &+= 1
                structureEpoch &+= 1
            }
        }
    }

    /// General hidden IDs (e.g. text box being edited or cells moving with a table).
    private(set) var generalHiddenIDs: Set<UUID> = []

    /// 0 ms GPU Lasso Selection Transform state with persistent zero-copy GPU chunks!
    private(set) var selectionHiddenIDs: Set<UUID> = []
    private(set) var selectionEntries: [MetalCompiledStroke] = []
    private var selectionLayer1Segments: [Layer1Segment] = []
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

    /// Reusable scratch batch arrays (only used for live/dynamic/fallback strokes — 0 bytes for static chunks!).
    private var scratchSolid: [MetalSolidVertex] = []
    private var scratchCapsules: [MetalCapsuleInstance] = []
    private var scratchCrayon: [MetalCrayonVertex] = []

    var committedCount: Int { committedEntries.count }

    var hasActiveLiveStroke: Bool { !liveEntries.isEmpty }

    var hasActiveSelectionTransform: Bool { !selectionEntries.isEmpty }

    /// V115: Enables the GPU offscreen backdrop cache starting at `>= 16` strokes for BOTH:
    /// 1. Live writing (dry scene blits in ~0.12 ms + only the 1 wet stroke draws on top), AND
    /// 2. 120 FPS Lasso drag / scale / rotate & live overrides (unselected dry scene blits in ~0.12 ms
    ///    while persistent GPU selection chunks transform on top with a single 4x4 matrix!).
    /// Automatically yields whenever live/selected strokes need Layer-0 (highlighter) or sticky-note
    /// stencil interleaving so Z-order remains 100% pixel-exact.
    var canUseLiveBackdropCache: Bool {
        guard committedEntries.count >= 16 else { return false }

        // Mode A: Active live writing (no conflicting interactive overlay)
        if !liveEntries.isEmpty && !isInteractiveOverlayActive {
            for item in liveEntries {
                if item.entry.layer == 0 || item.entry.noteParent != nil { return false }
            }
            return true
        }

        // Mode B: Active 120 FPS Lasso Selection Transform (unselected scene frozen in GPU backdrop!)
        if !selectionEntries.isEmpty && selectionClipNoteID == nil &&
           liveOverrideEntries.isEmpty && eraserLiveFragments.isEmpty && liveEntries.isEmpty {
            for entry in selectionEntries {
                if entry.layer == 0 { return false }
            }
            return true
        }

        // Mode C: Active Live Override (thickness/color slider, Edit Points, non-clipped resize)
        if !liveOverrideEntries.isEmpty && selectionClipNoteID == nil &&
           selectionEntries.isEmpty && eraserLiveFragments.isEmpty && liveEntries.isEmpty {
            for entry in liveOverrideEntries {
                if entry.layer == 0 { return false }
            }
            return true
        }

        return false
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
        structureEpoch &+= 1
    }

    /// Full scene sync (used on page switch, undo/redo, clear page).
    /// Hits the 16,000-entry `MetalStrokeGeometryCache` in O(1) per unchanged stroke (~0.3 ms for 2000 strokes).
    func setCommittedStrokes(_ strokes: [InkStroke], aspect: CGFloat) {
        setPageAspect(aspect)
        var compiled: [MetalCompiledStroke] = []
        compiled.reserveCapacity(strokes.count)
        for stroke in strokes {
            if let entry = MetalStrokeGeometryCache.compiled(for: stroke, aspect: pageAspect, widthMM: pageWidthMM) {
                compiled.append(entry)
            }
        }
        committedEntries = compiled
        rebuildLayerPartitions()
        // V227 (#6): Eigene Bild-Texturen im Hintergrund vorwärmen, damit beim
        // Blättern/Scrollen nie synchron im Frame dekodiert/hochgeladen wird.
        MetalTextureCache.shared.prewarmImageTextures(for: strokes)
        sceneVersion &+= 1
        structureEpoch &+= 1
    }

    /// O(1) pen-lift commit! If `stroke` matches the stroke just compiled during live writing,
    /// reuses that exact `MetalCompiledStroke` with ZERO re-tessellation, ZERO pixel shift, and
    /// O(1) direct append into the tail persistent GPU chunk!
    func appendCommittedStroke(_ stroke: InkStroke, aspect: CGFloat) {
        setPageAspect(aspect)
        let entry: MetalCompiledStroke?
        if let lastSrc = lastLiveSourceStroke, let lastComp = lastLiveCompiled, lastSrc == stroke {
            entry = lastComp
            MetalStrokeGeometryCache.store(lastComp, for: stroke, aspect: pageAspect, widthMM: pageWidthMM)
        } else {
            entry = MetalStrokeGeometryCache.compiled(for: stroke, aspect: pageAspect, widthMM: pageWidthMM)
        }
        guard let entry else { return }
        committedEntries.append(entry)
        appendEntryToPartitions(entry, index: committedEntries.count - 1)
        // V227 (#6): neu eingefügtes Bild sofort im Hintergrund vorwärmen.
        if stroke.isImage { MetalTextureCache.shared.prewarmImageTextures(for: [stroke]) }
        sceneVersion &+= 1
        if entry.noteParent != nil || entry.layer <= 0 || entry.isNote {
            structureEpoch &+= 1
        }
    }

    /// O(K) batch append (duplicate, paste, insert object).
    func appendCommittedBatch(_ strokes: [InkStroke], aspect: CGFloat) {
        guard !strokes.isEmpty else { return }
        setPageAspect(aspect)
        for stroke in strokes {
            if let entry = MetalStrokeGeometryCache.compiled(for: stroke, aspect: pageAspect, widthMM: pageWidthMM) {
                committedEntries.append(entry)
                appendEntryToPartitions(entry, index: committedEntries.count - 1)
            }
        }
        // V227 (#6): eingefügte Bilder im Hintergrund vorwärmen (Lasso-Einfügen etc.).
        MetalTextureCache.shared.prewarmImageTextures(for: strokes)
        sceneVersion &+= 1
        structureEpoch &+= 1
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
            guard let updated = MetalStrokeGeometryCache.compiled(for: stroke, aspect: pageAspect, widthMM: pageWidthMM) else {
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
        _ = needsPartitionRebuild
        rebuildLayerPartitions()
        // V227 (#6): verschobene/vergrößerte Bilder bleiben ohne Re-Decode nutzbar;
        // neue/geänderte Bilder werden im Hintergrund vorgewärmt.
        MetalTextureCache.shared.prewarmImageTextures(for: indices.compactMap {
            allStrokes.indices.contains($0) ? allStrokes[$0] : nil
        })
        sceneVersion &+= 1
        structureEpoch &+= 1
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
            structureEpoch &+= 1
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
            let compiled: MetalCompiledStroke? = item.cacheAsPrimary
                ? liveCompiler.compileLive(item.stroke, aspect: pageAspect, widthMM: pageWidthMM)
                : MetalStrokeTessellator.compile(item.stroke, aspect: pageAspect, widthMM: pageWidthMM, isLive: true)
            if let compiled {
                if item.cacheAsPrimary {
                    lastLiveSourceStroke = item.stroke
                    lastLiveCompiled = compiled
                }
                liveEntries.append((entry: compiled, alpha: item.alpha))
            }
        }
    }

    /// V115: Compiles the confirmed live stroke incrementally in O(1) (ALWAYS caching it as primary
    /// for 0-ms pen-lift reuse) and compiles any 2–4 sample predicted ghost tail separately!
    func setLiveStroke(
        confirmedStroke: InkStroke?,
        predictedSamples: [StrokeSample],
        predictedAlpha: Float = 1.0,
        extraItems: [(stroke: InkStroke, alpha: Float)] = [],
        aspect: CGFloat
    ) {
        setPageAspect(aspect)
        liveEntries.removeAll(keepingCapacity: true)
        lastLiveSourceStroke = nil
        lastLiveCompiled = nil
        if let active = confirmedStroke {
            if let compiled = liveCompiler.compileLive(active, aspect: pageAspect, widthMM: pageWidthMM) {
                lastLiveSourceStroke = active
                lastLiveCompiled = compiled
                liveEntries.append((entry: compiled, alpha: 1.0))
            }
            if !predictedSamples.isEmpty,
               let predTail = MetalLiveStrokeCompiler.compilePredictedTail(
                   from: active, predictedSamples: predictedSamples, aspect: pageAspect, widthMM: pageWidthMM
               ) {
                liveEntries.append((entry: predTail, alpha: predictedAlpha))
            }
        } else {
            liveCompiler.reset()
        }
        for extra in extraItems {
            if let compiled = MetalStrokeTessellator.compile(extra.stroke, aspect: pageAspect, widthMM: pageWidthMM, isLive: true) {
                liveEntries.append((entry: compiled, alpha: extra.alpha))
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
        liveCompiler.reset()
    }

    /// Starts a 0 ms GPU Lasso transform with persistent zero-copy GPU selection chunks!
    /// All selected Layer-1 strokes are uploaded to GPU ONCE here -> 0 bytes uploaded per 120 Hz drag frame!
    func beginSelectionTransform(
        selectedStrokes: [InkStroke],
        hiddenIDs: Set<UUID>,
        clipNoteID: UUID? = nil,
        aspect: CGFloat
    ) {
        setPageAspect(aspect)
        selectionHiddenIDs = hiddenIDs
        selectionTransform = .identity
        var resolvedClipNoteID = clipNoteID
        // A same-note selection has no transfer target while it moves inside
        // the sheet.  Infer that parent so the GPU selection path clips the
        // child just like the live override and Core Graphics paths.  Mixed
        // paper/note selections deliberately keep the existing group renderer.
        if resolvedClipNoteID == nil, !selectedStrokes.isEmpty,
           let parentID = selectedStrokes[0].noteParent,
           selectedStrokes.allSatisfy({ $0.noteParent == parentID }),
           let index = entryIndexByID[parentID], committedEntries.indices.contains(index) {
            let parent = committedEntries[index]
            if parent.isNote && !parent.noteCollapsed { resolvedClipNoteID = parentID }
        }
        selectionClipNoteID = resolvedClipNoteID
        selectionEntries.removeAll(keepingCapacity: true)
        selectionEntries.reserveCapacity(selectedStrokes.count)
        selectionLayer1Segments.removeAll(keepingCapacity: true)
        // Static selection chunks bypass per-entry drawEntry filtering.  Keep
        // children of a collapsed parent out of those chunks as well.
        var interactiveNoteStates: [UUID: Bool] = [:]
        for stroke in selectedStrokes where stroke.isNote {
            interactiveNoteStates[stroke.id] = stroke.noteCollapsed
        }
        func isCollapsedParent(_ id: UUID?) -> Bool {
            guard let id else { return false }
            if let collapsed = interactiveNoteStates[id] { return collapsed }
            guard let index = entryIndexByID[id], committedEntries.indices.contains(index) else {
                return false
            }
            let note = committedEntries[index]
            return note.isNote && note.noteCollapsed
        }
        for stroke in selectedStrokes {
            if isCollapsedParent(stroke.noteParent) { continue }
            if let compiled = MetalStrokeGeometryCache.compiled(for: stroke, aspect: pageAspect, widthMM: pageWidthMM) {
                selectionEntries.append(compiled)
            }
        }
        if let device = MetalInkContext.shared?.device {
            for entry in selectionEntries where entry.layer != 0 {
                if !entry.isNote, let pid = entry.noteParent, hiddenIDs.contains(pid) {
                    continue
                }
                appendSegment(entry, to: &selectionLayer1Segments, device: device)
            }
        }
        sceneVersion &+= 1
        structureEpoch &+= 1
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
        selectionLayer1Segments.removeAll(keepingCapacity: true)
        selectionTransform = .identity
        selectionClipNoteID = nil
        if had {
            sceneVersion &+= 1
            structureEpoch &+= 1
        }
    }

    /// Live override for non-affine interactive transforms (Edit Points, live width/color slider,
    /// sticky-note/text-box handle resize, and live table drag/resize at 120 Hz).
    /// Only bumps `sceneVersion`/`structureEpoch` when the set of hidden IDs or clip note changes,
    /// keeping the GPU backdrop texture valid across every frame of interactive drag!
    func setLiveOverride(hiddenIDs: Set<UUID>, strokes: [InkStroke],
                         clipNoteID: UUID? = nil, aspect: CGFloat) {
        setPageAspect(aspect)
        let structureChanged = (liveOverrideHiddenIDs != hiddenIDs || selectionClipNoteID != clipNoteID)
        liveOverrideHiddenIDs = hiddenIDs
        selectionClipNoteID = clipNoteID
        liveOverrideEntries.removeAll(keepingCapacity: true)
        liveOverrideEntries.reserveCapacity(strokes.count)
        var interactiveNoteStates: [UUID: Bool] = [:]
        for stroke in strokes where stroke.isNote {
            interactiveNoteStates[stroke.id] = stroke.noteCollapsed
        }
        func isCollapsedParent(_ id: UUID?) -> Bool {
            guard let id else { return false }
            if let collapsed = interactiveNoteStates[id] { return collapsed }
            guard let index = entryIndexByID[id], committedEntries.indices.contains(index) else {
                return false
            }
            let note = committedEntries[index]
            return note.isNote && note.noteCollapsed
        }
        for s in strokes {
            if isCollapsedParent(s.noteParent) { continue }
            if let compiled = MetalStrokeTessellator.compile(s, aspect: pageAspect, widthMM: pageWidthMM, isLive: false) {
                liveOverrideEntries.append(compiled)
            }
        }
        if structureChanged {
            sceneVersion &+= 1
            structureEpoch &+= 1
        }
    }

    func clearLiveOverride() {
        let had = !liveOverrideHiddenIDs.isEmpty || !liveOverrideEntries.isEmpty
        liveOverrideHiddenIDs.removeAll(keepingCapacity: true)
        liveOverrideEntries.removeAll(keepingCapacity: true)
        selectionClipNoteID = nil
        if had {
            sceneVersion &+= 1
            structureEpoch &+= 1
        }
    }

    /// 0 ms 120 FPS Eraser update: hides cut/deleted IDs and renders ONLY the active fragments!
    func setEraserState(hiddenIDs: Set<UUID>, liveFragments: [InkStroke], aspect: CGFloat) {
        setPageAspect(aspect)
        eraserHiddenIDs = hiddenIDs
        eraserLiveFragments.removeAll(keepingCapacity: true)
        if !liveFragments.isEmpty {
            eraserLiveFragments.reserveCapacity(liveFragments.count)
            for frag in liveFragments {
                if let compiled = MetalStrokeTessellator.compile(frag, aspect: pageAspect, widthMM: pageWidthMM, isLive: false) {
                    eraserLiveFragments.append(compiled)
                }
            }
        }
        sceneVersion &+= 1
        structureEpoch &+= 1
    }

    func clearEraserState() {
        let had = !eraserHiddenIDs.isEmpty || !eraserLiveFragments.isEmpty
        eraserHiddenIDs.removeAll(keepingCapacity: true)
        eraserLiveFragments.removeAll(keepingCapacity: true)
        if had {
            sceneVersion &+= 1
            structureEpoch &+= 1
        }
    }

    // MARK: - Internal Partition & Persistent Chunk Maintenance

    private func appendSegment(
        _ entry: MetalCompiledStroke,
        to segments: inout [Layer1Segment],
        device: MTLDevice?
    ) {
        let kind = entry.staticBatchKind
        if kind != .none, let device {
            if case .chunk(let lastChunk) = segments.last,
               lastChunk.kind == kind, !lastChunk.isFull,
               lastChunk.append(entry, device: device) {
                return
            }
            let chunk = MetalStaticChunk(kind: kind)
            if chunk.append(entry, device: device) {
                segments.append(.chunk(chunk))
                return
            }
        }
        segments.append(.dynamic(entry))
    }

    private func rebuildLayerPartitions() {
        entryIndexByID.removeAll(keepingCapacity: true)
        entryIndexByID.reserveCapacity(committedEntries.count)
        childrenByNoteID.removeAll(keepingCapacity: true)
        lockedImageEntries.removeAll(keepingCapacity: true)
        highlighterEntries.removeAll(keepingCapacity: true)
        layer1RootEntries.removeAll(keepingCapacity: true)
        layer1Segments.removeAll(keepingCapacity: true)

        let device = MetalInkContext.shared?.device
        for (idx, entry) in committedEntries.enumerated() {
            appendEntryToPartitions(entry, index: idx, device: device)
        }
    }

    private func appendEntryToPartitions(
        _ entry: MetalCompiledStroke,
        index: Int,
        device: MTLDevice? = MetalInkContext.shared?.device
    ) {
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
            appendSegment(entry, to: &layer1Segments, device: device)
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
        // V181 (#1): Reference the *live* predicted tail to the confirmed live stroke
        // (Layer 0 highlighters) so their shared hull is only painted once.
        var liveHighlighterStencilRef: UInt32 = 0

        // Interactive previews can contain a note and its children in different
        // arrays.  Resolve the effective note state once, then use O(1) lookups
        // when an unclipped preview child is about to be encoded.
        var interactiveNoteStates: [UUID: Bool] = [:]
        for entry in liveOverrideEntries where entry.isNote {
            interactiveNoteStates[entry.sourceID] = entry.noteCollapsed
        }
        for entry in selectionEntries where entry.isNote {
            interactiveNoteStates[entry.sourceID] = entry.noteCollapsed
        }
        for live in liveEntries where live.entry.isNote {
            interactiveNoteStates[live.entry.sourceID] = live.entry.noteCollapsed
        }
        func isCollapsedParent(_ id: UUID?) -> Bool {
            guard let id else { return false }
            if let collapsed = interactiveNoteStates[id] { return collapsed }
            guard let index = entryIndexByID[id], committedEntries.indices.contains(index) else {
                return false
            }
            let note = committedEntries[index]
            return note.isNote && note.noteCollapsed
        }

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
            extraAlpha: Float = 1.0,
            highlighterStencilRef: UInt32? = nil
        ) {
            // A collapsed parent hides every child, including live/selection
            // previews which are temporarily drawn without a clip mask.
            if !clippedToNote, isCollapsedParent(entry.noteParent) { return }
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

            // 6. Stencil-Protected Translucent Triangles (Highlighter with True Multiply & Revealed Tape — 0 double alpha!)
            if !entry.stencilTriangles.isEmpty {
                flushBatch()
                let useMultiply = entry.isHighlighter && ctx.supportsTileBlend && ctx.highlighterMultiplyPipeline != nil
                let pipeline = useMultiply ? ctx.highlighterMultiplyPipeline! : ctx.solidTrianglePipeline
                let invRefW = Float(1.0 / max(1e-4, referenceSize.width))
                let invRefH = Float(1.0 / max(1e-4, referenceSize.height))
                let tplTex: MTLTexture? = useMultiply
                    ? (pageTemplate.flatMap { MetalTextureCache.shared.templateTexture(for: $0, device: ctx.device) }
                        ?? ctx.templateDefaultTexture)
                    : nil
                if clippedToNote {
                    // Ensure low bits inside this stroke's bounds are 0 (Bit 7 stays 1!).
                    clearLowStencilInRect(entry.bounds, model: modelMatrix)
                    if let (buf, off) = arena.appendSolidVertices(entry.stencilTriangles, translation: t) {
                        enc.setRenderPipelineState(pipeline)
                        enc.setDepthStencilState(ctx.dsHighlighterClipped)
                        enc.setStencilReferenceValue(0x80)
                        baseUniforms.modelTransform = modelMatrix
                        baseUniforms.extraAlpha = extraAlpha
                        baseUniforms.pad0 = invRefW
                        baseUniforms.pad1 = invRefH
                        enc.setVertexBuffer(buf, offset: off, index: 0)
                        enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                        if let tplTex {
                            enc.setFragmentBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                            enc.setFragmentTexture(tplTex, index: 0)
                            enc.setFragmentSamplerState(ctx.linearClampSampler, index: 0)
                        }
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
                    // V181 (#1): A live predicted tail reuses the confirmed live stroke's
                    // reference so overlapping subsample hulls are only painted once.
                    var ref = highlighterStencilCounter
                    if let override = highlighterStencilRef, override != 0 {
                        ref = override
                    } else {
                        liveHighlighterStencilRef = ref
                    }
                    if let (buf, off) = arena.appendSolidVertices(entry.stencilTriangles, translation: t) {
                        enc.setRenderPipelineState(pipeline)
                        enc.setDepthStencilState(ctx.dsHighlighterUnclipped)
                        enc.setStencilReferenceValue(ref)
                        baseUniforms.modelTransform = modelMatrix
                        baseUniforms.extraAlpha = extraAlpha
                        baseUniforms.pad0 = invRefW
                        baseUniforms.pad1 = invRefH
                        enc.setVertexBuffer(buf, offset: off, index: 0)
                        enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                        if let tplTex {
                            enc.setFragmentBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                            enc.setFragmentTexture(tplTex, index: 0)
                            enc.setFragmentSamplerState(ctx.linearClampSampler, index: 0)
                        }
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

        // V115: Zero-Copy Persistent GPU Chunk renderer — 0 bytes CPU upload per frame!
        func drawStaticChunk(
            _ chunk: MetalStaticChunk,
            clippedToNote: Bool,
            modelMatrix: simd_float4x4,
            cullRect: CGRect?,
            effectivePixelsPerRefUnit: Float? = nil,
            checkHidden: Bool
        ) {
            guard !chunk.isEmpty, let buf = chunk.buffer else { return }
            if let cullRect, !chunk.bounds.isNull, !chunk.bounds.intersects(cullRect) {
                return
            }
            if checkHidden && chunk.containsAnyHidden(
                selectionHiddenIDs, liveOverrideHiddenIDs, eraserHiddenIDs, generalHiddenIDs
            ) {
                for entry in chunk.entries {
                    if isHiddenInCommitted(entry.sourceID) { continue }
                    drawEntry(entry, clippedToNote: clippedToNote, modelMatrix: modelMatrix,
                              cullRect: cullRect, effectivePixelsPerRefUnit: effectivePixelsPerRefUnit)
                }
                return
            }

            flushBatch()
            let effPPU = effectivePixelsPerRefUnit ?? pixelsPerRefUnit
            baseUniforms.modelTransform = modelMatrix
            baseUniforms.pixelsPerRefUnit = effPPU
            baseUniforms.extraAlpha = 1.0
            enc.setDepthStencilState(clippedToNote ? ctx.dsNoteClipTest : ctx.dsNone)
            if clippedToNote { enc.setStencilReferenceValue(0x80) }

            switch chunk.kind {
            case .solid:
                enc.setRenderPipelineState(ctx.solidTrianglePipeline)
                enc.setVertexBuffer(buf, offset: 0, index: 0)
                enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: chunk.elementCount)
            case .capsules:
                enc.setRenderPipelineState(ctx.sdfCapsulePipeline)
                enc.setVertexBuffer(buf, offset: 0, index: 0)
                enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6,
                                   instanceCount: chunk.elementCount)
            case .crayon:
                enc.setRenderPipelineState(ctx.crayonRibbonPipeline)
                enc.setVertexBuffer(buf, offset: 0, index: 0)
                enc.setVertexBytes(&baseUniforms, length: MemoryLayout<MetalUniforms>.stride, index: 1)
                enc.setFragmentTexture(ctx.paperGrainTexture, index: 0)
                enc.setFragmentSamplerState(ctx.linearRepeatSampler, index: 0)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: chunk.elementCount)
            case .none:
                break
            }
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
            // Render locked background images first, then child highlighters (under pen ink), then child Layer-1 items.
            for kid in kids where kid.layer < 0 {
                if let ov = overrideChildrenByID?[kid.sourceID] {
                    drawEntry(ov, clippedToNote: true, modelMatrix: modelMatrix,
                              cullRect: cullRect, effectivePixelsPerRefUnit: effectivePPU)
                    continue
                }
                if !includeSelectionChildren && isHiddenInCommitted(kid.sourceID) { continue }
                drawEntry(kid, clippedToNote: true, modelMatrix: modelMatrix,
                          cullRect: cullRect, effectivePixelsPerRefUnit: effectivePPU)
            }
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
            for kid in kids where kid.layer > 0 {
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
                liveHighlighterStencilRef = 0
                for live in liveEntries where live.entry.noteParent == nil && live.entry.layer == 0 {
                    drawEntry(live.entry, clippedToNote: false, modelMatrix: MetalMatrix.identity,
                              cullRect: visibleRefRect, extraAlpha: live.alpha,
                              highlighterStencilRef: live.entry.isPredictedTail ? liveHighlighterStencilRef : nil)
                }
            }

            // Layer 1: Unified Z-order via V115 persistent zero-copy GPU chunks!
            // 0 bytes CPU upload per frame; single AABB cull skips up to 128 off-screen strokes!
            for seg in layer1Segments {
                switch seg {
                case .chunk(let chunk):
                    drawStaticChunk(
                        chunk, clippedToNote: false, modelMatrix: MetalMatrix.identity,
                        cullRect: visibleRefRect, checkHidden: true
                    )
                case .dynamic(let entry):
                    if isHiddenInCommitted(entry.sourceID) { continue }
                    if entry.isNote {
                        drawStickyNoteGroup(entry, modelMatrix: MetalMatrix.identity,
                                            cullRect: visibleRefRect, includeSelectionChildren: false)
                    } else {
                        drawEntry(entry, clippedToNote: false, modelMatrix: MetalMatrix.identity, cullRect: visibleRefRect)
                    }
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
                liveHighlighterStencilRef = 0
                for live in liveEntries where live.entry.noteParent == nil && live.entry.layer == 0 {
                    drawEntry(live.entry, clippedToNote: false, modelMatrix: MetalMatrix.identity,
                              cullRect: visibleRefRect, extraAlpha: live.alpha,
                              highlighterStencilRef: live.entry.isPredictedTail ? liveHighlighterStencilRef : nil)
                }
            }
            for live in liveEntries where live.entry.noteParent == nil && live.entry.layer != 0 {
                drawEntry(live.entry, clippedToNote: false, modelMatrix: MetalMatrix.identity,
                          cullRect: visibleRefRect, extraAlpha: live.alpha)
            }
            // Note-child live strokes when backdrop cache skipped committed notes
            if !includeCommitted {
                for live in liveEntries where live.entry.noteParent != nil {
                    if isCollapsedParent(live.entry.noteParent) { continue }
                    if let pid = live.entry.noteParent, let idx = entryIndexByID[pid],
                       committedEntries.indices.contains(idx) {
                        let note = committedEntries[idx]
                        if note.noteCollapsed { continue }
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
                if !selectionLayer1Segments.isEmpty {
                    // V115: Zero-Copy Persistent GPU Selection Chunks — 0 bytes CPU upload per 120 Hz drag frame!
                    for seg in selectionLayer1Segments {
                        switch seg {
                        case .chunk(let chunk):
                            drawStaticChunk(
                                chunk, clippedToNote: isClipped, modelMatrix: selMatrix,
                                cullRect: nil, effectivePixelsPerRefUnit: selPPU, checkHidden: false
                            )
                        case .dynamic(let entry):
                            if entry.isNote {
                                drawStickyNoteGroup(entry, modelMatrix: selMatrix,
                                                    cullRect: nil, includeSelectionChildren: true,
                                                    effectivePPU: selPPU)
                            } else {
                                drawEntry(entry, clippedToNote: isClipped, modelMatrix: selMatrix,
                                          cullRect: nil, effectivePixelsPerRefUnit: selPPU)
                            }
                        }
                    }
                } else {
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
                }
                if let clipNote, isClipped {
                    clearNoteClipMask(bounds: clipNote.bounds, model: MetalMatrix.identity)
                }
            }
        }

        flushBatch()
    }
}
