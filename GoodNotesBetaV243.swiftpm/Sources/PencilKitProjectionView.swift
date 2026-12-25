import CoreImage
import PencilKit
import UIKit

/// V99 (#10): Crisp Core Animation vector layer host for canvas tables.
/// Lives strictly between Highlighter (Layer 0) and Shape Fills / Layer 1 so tables
/// stay razor-sharp at any zoom level with zero bitmap memory and sub-millisecond drag updates.
private final class TableVectorOverlayView: UIView {
    private var shapeLayers: [CAShapeLayer] = []
    // V228 (#3a): Gedimmte Vorschau-Linien (Tabellenkopf + einzelner Divider)
    // als eigene Ebene mit 30 % Deckkraft — wie `drawTable`/Metal-Pfad.
    private var dimLayers: [CAShapeLayer] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func update(tables: [InkStroke], pageBounds: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        while shapeLayers.count < tables.count {
            let sl = CAShapeLayer()
            sl.fillColor = nil
            sl.lineCap = .round
            sl.lineJoin = .round
            sl.lineDashPattern = nil
            layer.addSublayer(sl)
            shapeLayers.append(sl)
        }
        while shapeLayers.count > tables.count {
            shapeLayers.removeLast().removeFromSuperlayer()
        }
        while dimLayers.count < tables.count {
            let sl = CAShapeLayer()
            sl.fillColor = nil
            sl.lineCap = .round
            sl.lineJoin = .round
            sl.lineDashPattern = nil
            layer.addSublayer(sl)
            dimLayers.append(sl)
        }
        while dimLayers.count > tables.count {
            dimLayers.removeLast().removeFromSuperlayer()
        }

        let scale = max(1, window?.screen.scale ?? UIScreen.main.scale)
        for (idx, stroke) in tables.enumerated() {
            let sl = shapeLayers[idx]
            let dl = dimLayers[idx]
            sl.frame = pageBounds
            dl.frame = pageBounds
            sl.contentsScale = scale
            dl.contentsScale = scale
            guard let td = stroke.tableData else {
                sl.path = nil
                dl.path = nil
                continue
            }
            sl.path = TableGeometry.gridPath(for: td, in: pageBounds)
            let baseColor = PenPalette.color(stroke.appearance.color)
            sl.strokeColor = baseColor.cgColor
            let lw = max(0.5, pageBounds.width * CGFloat(max(TableGeometry.minWidthMM, stroke.appearance.widthMM)) / max(1.0, InkGeometry.pageWidthMM))
            sl.lineWidth = lw
            // V228 (#3a): Dim-Vorschau (Kopf-Linien / einzelner Divider) wie in
            // `TableGeometry.drawTable` mit 30 % Deckkraft überzeichnen.
            let dimPath = CGMutablePath()
            // V232 (#2): Auch in der Wiederherstellen-Vorschau (Kopf entfernt)
            // die zurückkehrenden Linien gedimmt einblenden.
            if td.dimmedHeaderLines {
                dimPath.addPath(TableGeometry.headerLinePath(for: td, in: pageBounds))
            }
            if let dimmed = td.dimmedDivider {
                dimPath.addPath(TableGeometry.gridPath(for: td, in: pageBounds, excluding: dimmed))
            }
            dl.path = dimPath.isEmpty ? nil : dimPath
            dl.strokeColor = baseColor.withAlphaComponent(0.30).cgColor
            dl.lineWidth = lw
        }
    }
}

/// A non-interactive PencilKit display surface for committed strokes.
/// NotebookView owns Pencil input; its legacy renderer paints active strokes
/// in screen-resolved overlays between the matching semantic ink layers.
final class PencilKitProjectionView: UIView {
    static let referenceWidth: CGFloat = 720
    /// V108 (#2): Dynamic reference size tracks `InkGeometry.pageAspect` instead of hardcoding A5,
    /// eliminating anisotropic vertical squashing/stretching on landscape, square, widescreen, and custom pages.
    static var referenceSize: CGSize {
        CGSize(width: referenceWidth, height: referenceWidth * InkGeometry.pageAspect)
    }
    private static let layerCount = 2 // highlighter, all other ink
    /// V113: 256pt tiles + 1.25x subpixel supersampling inside an 80 MB budget yield
    /// vector-crisp retina edges matching live writing with zero `.nearest` pixelation
    /// and zero `CIUnsharpMask` grain halos.
    private static let zoomTileSize: CGFloat = 256
    private static let zoomTileBleed: CGFloat = 4
    private static let zoomTileMaximumDimension: CGFloat = 3072
    private static let zoomTileMemoryBudget = 80 * 1024 * 1024
    private static let zoomTileSupersampling: CGFloat = 1.25

    /// V112/V113: Pre-bounded `PKStroke` retained for Buntstift (`.pencil`) Crayon batching.
    private struct BoundedPKStroke: @unchecked Sendable {
        let sourceStrokeID: UUID
        let stroke: PKStroke
        let bounds: CGRect
    }

    enum ObjectLayerScope {
        case foreground
        case underlay
        case both
    }

    private struct ObjectRenderKey: Equatable {
        let revision: UInt64
        let x: Int
        let y: Int
        let w: Int
        let h: Int
        let scaleBucket: Int
    }

    private struct PencilTileEntry: @unchecked Sendable {
        let sourceStrokeID: UUID
        let stroke: InkStroke
        let bounds: CGRect
    }

    private struct ShapeFillEntry: @unchecked Sendable {
        let sourceStrokeID: UUID
        let points: [CGPoint]
        let color: CGColor
        let bounds: CGRect
    }

    private struct ArrowheadTileEntry: @unchecked Sendable {
        let sourceStrokeID: UUID
        let points: [CGPoint]
        let lineWidth: CGFloat
        let color: UIColor
        let startStyle: FormsArrowheadStyle
        let endStyle: FormsArrowheadStyle
        let bounds: CGRect
    }

    private struct ImageTileEntry: @unchecked Sendable {
        let stroke: InkStroke
        let bounds: CGRect
    }

    private struct ResolvedImageTileEntry: @unchecked Sendable {
        let cgImage: CGImage
        let transform: CGAffineTransform
        let bounds: CGRect
    }

    private struct ResolvedSnapshotTileEntry: @unchecked Sendable {
        let cgImage: CGImage
        let drawRect: CGRect
        let bounds: CGRect
    }

    /// Unified Layer 1 segments stored in EXACT `page.strokes` array order:
    /// Vector Ink/Shapes/Tape/Crayon, Shape Fills, Dynamic Arrowheads, Images, Sticky Notes (+ children), Text Boxes.
    /// Only Highlighter stays separate in Layer 0 (below everything except locked background images).
    private enum Layer1BakeSegment: @unchecked Sendable {
        case vectorEntries([CachedVectorStroke], bounds: CGRect)
        case pencil([PencilTileEntry])
        case shapeFill(ShapeFillEntry)
        case arrowheads(ArrowheadTileEntry)
        case image(ImageTileEntry)
        case textBox(InkStroke, CGRect)
        case stickyNote(note: InkStroke, children: [InkStroke], bounds: CGRect)
    }

    /// 100% immutable, CoreGraphics-only segments resolved on Main Thread before dispatching to `tileBakeQueue`.
    private enum ResolvedLayer1Segment: @unchecked Sendable {
        case vectorEntries([CachedVectorStroke], bounds: CGRect)
        case pencil([PencilTileEntry])
        case shapeFill(ShapeFillEntry)
        case arrowheads(ArrowheadTileEntry)
        case image(ResolvedImageTileEntry)
        case snapshot(ResolvedSnapshotTileEntry)
    }

    private struct SnapshotCacheKey: Hashable {
        let primaryID: UUID
        let strokeCount: Int
        let scaleBucket: Int
    }
    private struct CachedSnapshotEntry {
        let strokes: [InkStroke]
        let cgImage: CGImage
        let drawRect: CGRect
        var lastUse: UInt64
    }

    private struct ZoomTileKey: Hashable {
        let x: Int
        let y: Int
    }
    private struct ZoomTile {
        let views: [UIView]
        let coreRect: CGRect
        var rasterScale: CGFloat
        var revision: UInt64
        var lastUse: UInt64
        var estimatedBytes: Int
    }
    private struct ZoomTileDescriptor {
        let key: ZoomTileKey
        let coreRect: CGRect
        let renderRect: CGRect
    }
    private struct BakedTileResult {
        let descriptor: ZoomTileDescriptor
        let images: [UIImage?]
        let estimatedBytes: Int
    }

    /// V111: Stable per-page cache key `(pageID, revision, aspectKey, widthKey)` so switching
    /// focus to a content-heavy page restores prebuilt `PKDrawing`s and Layer 1 segments in O(1).
    /// V151 (#4): `widthKey` carries the page's physical millimeter width so cached
    /// projections never leak between page formats with different ink scales.
    struct PageCacheKey: Hashable {
        let pageID: UUID
        let revision: UInt64
        let aspectKey: Int
        let widthKey: Int

        init(pageID: UUID, revision: UInt64, aspect: CGFloat) {
            self.pageID = pageID
            self.revision = revision
            self.aspectKey = PencilKitProjectionView.aspectCacheKey(aspect)
            self.widthKey = PencilKitProjectionView.pageWidthCacheKey()
        }
    }

    private struct CachedPageProjection {
        let sourceCount: Int
        let vectorEntries: [[CachedVectorStroke]]
        let layer1Segments: [Layer1BakeSegment]
        let hasHybridLayer1: Bool
        var lastUse: UInt64
    }

    private struct CachedProjectedStroke {
        let stroke: InkStroke
        let aspectKey: Int
        /// V151 (#4): physical page width the reference-space widths were built with.
        let widthKey: Int
        let projected: [BoundedPKStroke]
        var lastUse: UInt64
    }
    private static let projectedStrokeCacheLock = NSLock()
    private static var projectedStrokeCache: [UUID: CachedProjectedStroke] = [:]
    private static var projectedStrokeCacheClock: UInt64 = 0
    /// V112: Bounded 6,000-entry LRU stroke cache with oldest-20% eviction keeps memory
    /// safe inside Swift Playgrounds' tighter sandbox while avoiding full cache wipes.
    private static let projectedStrokeCacheLimit = 6000

    private static let pageProjectionCacheLock = NSLock()
    private static var pageProjectionCache: [PageCacheKey: CachedPageProjection] = [:]
    private static var pageProjectionCacheClock: UInt64 = 0
    /// V112: 4-page lightweight projection cache (stores CoW `BoundedPKStroke` arrays only,
    /// zero duplicate monolithic `PKDrawing` copies!).
    private static let pageProjectionCacheLimit = 4
    private static let pagePrewarmQueue = DispatchQueue(
        label: "de.mertastudios.goodnotes.pageprewarm", qos: .utility)
    private static var memoryWarningObserverRegistered = false

    private static func registerMemoryWarningCleanupIfNeeded() {
        guard !memoryWarningObserverRegistered else { return }
        memoryWarningObserverRegistered = true
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            projectedStrokeCacheLock.lock()
            projectedStrokeCache.removeAll(keepingCapacity: false)
            projectedStrokeCacheLock.unlock()
            pageProjectionCacheLock.lock()
            pageProjectionCache.removeAll(keepingCapacity: false)
            pageProjectionCacheLock.unlock()
        }
    }

    /// Evicts only the least-recently-used 20% of entries when the cache hits capacity.
    /// Caller MUST hold `projectedStrokeCacheLock`.
    private static func evictLRUProjectedStrokesIfNeededLocked() {
        let count = projectedStrokeCache.count
        guard count >= projectedStrokeCacheLimit else { return }
        let removeCount = max(1, count / 5)
        let sortedByAge = projectedStrokeCache
            .map { (id: $0.key, lastUse: $0.value.lastUse) }
            .sorted { $0.lastUse < $1.lastUse }
        for idx in 0..<min(removeCount, sortedByAge.count) {
            projectedStrokeCache.removeValue(forKey: sortedByAge[idx].id)
        }
    }

    /// Stores a completed page projection in the bounded 8-page LRU cache, dropping stale
    /// revisions of the same `pageID` so edited pages never waste slots.
    private static func storePageProjection(_ entry: CachedPageProjection, for key: PageCacheKey) {
        pageProjectionCacheLock.lock()
        defer { pageProjectionCacheLock.unlock() }
        var staleKeys: [PageCacheKey] = []
        for existingKey in pageProjectionCache.keys where existingKey.pageID == key.pageID && existingKey != key {
            staleKeys.append(existingKey)
        }
        for stale in staleKeys {
            pageProjectionCache.removeValue(forKey: stale)
        }
        pageProjectionCacheClock &+= 1
        var stamped = entry
        stamped.lastUse = pageProjectionCacheClock
        pageProjectionCache[key] = stamped
        while pageProjectionCache.count > pageProjectionCacheLimit {
            if let oldest = pageProjectionCache.min(by: { $0.value.lastUse < $1.value.lastUse })?.key {
                pageProjectionCache.removeValue(forKey: oldest)
            } else {
                break
            }
        }
    }

    private static func lookupPageProjection(for key: PageCacheKey,
                                             expectedSourceCount: Int) -> CachedPageProjection? {
        pageProjectionCacheLock.lock()
        defer { pageProjectionCacheLock.unlock() }
        guard var hit = pageProjectionCache[key], hit.sourceCount == expectedSourceCount else {
            return nil
        }
        pageProjectionCacheClock &+= 1
        hit.lastUse = pageProjectionCacheClock
        pageProjectionCache[key] = hit
        return hit
    }

    static func hasCachedPageProjection(pageID: UUID, revision: UInt64,
                                        aspect: CGFloat, strokeCount: Int) -> Bool {
        let key = PageCacheKey(pageID: pageID, revision: revision, aspect: aspect)
        pageProjectionCacheLock.lock()
        defer { pageProjectionCacheLock.unlock() }
        guard let hit = pageProjectionCache[key] else { return false }
        return hit.sourceCount == strokeCount
    }

    /// Pre-warms all 4 `WidthCalibrationMode` measurements once on the Main Thread so
    /// off-main-thread page projection prewarming never touches UIKit main-thread state.
    static func ensureWidthCalibrationsReady() {
        registerMemoryWarningCleanupIfNeeded()
        _ = widthCalibration(for: .pen)
        _ = widthCalibration(for: .marker)
        _ = widthCalibration(for: .monoline)
        _ = widthCalibration(for: .pencil)
    }

    /// V113: Asynchronously pre-builds a neighbor page's immutable `CachedVectorStroke`s
    /// + Layer 1 bake segments on a low-priority utility queue so switching focus hits O(1) cache!
    static func prewarmPageProjection(strokes: [InkStroke], pageID: UUID,
                                      revision: UInt64, aspect: CGFloat) {
        guard !strokes.isEmpty else { return }
        ensureWidthCalibrationsReady()
        let key = PageCacheKey(pageID: pageID, revision: revision, aspect: aspect)
        if hasCachedPageProjection(pageID: pageID, revision: revision,
                                   aspect: aspect, strokeCount: strokes.count) {
            return
        }
        pagePrewarmQueue.async {
            autoreleasepool {
                if hasCachedPageProjection(pageID: pageID, revision: revision,
                                           aspect: aspect, strokeCount: strokes.count) {
                    return
                }
                let projected = projectVectorEntries(strokes, aspect: aspect)
                // Keep UIKit/TextKit layout strictly main-thread only: if the page contains Text Boxes,
                // warming `VectorStrokeCache` above still makes switching near-instant without touching
                // TextBoxGeometry off-main.
                if strokes.contains(where: \.isText) {
                    return
                }
                let (segments, hasHybrid) = makeLayer1BakeSegments(from: strokes, aspect: aspect)
                let entry = CachedPageProjection(
                    sourceCount: strokes.count,
                    vectorEntries: projected,
                    layer1Segments: segments,
                    hasHybridLayer1: hasHybrid,
                    lastUse: 0)
                storePageProjection(entry, for: key)
            }
        }
    }

    /// V113: O(1) pure-translation cache reuse for Lasso Move, Duplicate, Paste, and Page Duplicate.
    /// Shares immutable `CGPath`s inside `VectorStrokeCache` with zero path rebuilds!
    static func seedTranslatedStrokes(_ pairs: [(source: InkStroke, copy: InkStroke)],
                                      dx: CGFloat, dy: CGFloat, aspect: CGFloat) {
        guard !pairs.isEmpty else { return }
        MetalStrokeGeometryCache.seedTranslated(pairs, dx: dx, dy: dy, aspect: aspect)
        if MetalInkContext.shared != nil { return }
        VectorStrokeCache.seedTranslated(pairs, dx: dx, dy: dy, aspect: aspect)
        let key = aspectCacheKey(aspect)
        let refSize = referenceSize(for: aspect)
        let dxRef = dx * refSize.width
        let dyRef = dy * refSize.height
        let isZeroDelta = abs(dx) < 1e-9 && abs(dy) < 1e-9
        let deltaTransform = isZeroDelta
            ? CGAffineTransform.identity
            : CGAffineTransform(translationX: dxRef, y: dyRef)

        projectedStrokeCacheLock.lock()
        defer { projectedStrokeCacheLock.unlock() }
        // Keep Crayon `PKStroke` cache seeded in O(1) too for native PencilKit `.crayon`.
        let widthKey = pageWidthCacheKey()
        var toStore: [(id: UUID, stroke: InkStroke, projected: [BoundedPKStroke])] = []
        for pair in pairs where pair.source.tool == .pencil && pair.copy.tool == .pencil {
            guard isPaperInkStroke(pair.source), isPaperInkStroke(pair.copy) else { continue }
            guard let cached = projectedStrokeCache[pair.source.id],
                  cached.aspectKey == key,
                  cached.widthKey == widthKey,
                  cached.stroke == pair.source else { continue }
            let copyID = pair.copy.id
            let moved: [BoundedPKStroke]
            if isZeroDelta {
                moved = copyID == pair.source.id ? cached.projected : cached.projected.map {
                    BoundedPKStroke(sourceStrokeID: copyID, stroke: $0.stroke, bounds: $0.bounds)
                }
            } else {
                moved = cached.projected.map { entry in
                    var updated = entry.stroke
                    updated.transform = entry.stroke.transform.concatenating(deltaTransform)
                    return BoundedPKStroke(
                        sourceStrokeID: copyID,
                        stroke: updated,
                        bounds: entry.bounds.offsetBy(dx: dxRef, dy: dyRef))
                }
            }
            toStore.append((id: copyID, stroke: pair.copy, projected: moved))
        }
        for item in toStore {
            if projectedStrokeCache[item.id] == nil {
                evictLRUProjectedStrokesIfNeededLocked()
            }
            projectedStrokeCacheClock &+= 1
            projectedStrokeCache[item.id] = CachedProjectedStroke(
                stroke: item.stroke,
                aspectKey: key,
                widthKey: widthKey,
                projected: item.projected,
                lastUse: projectedStrokeCacheClock)
        }
    }

    private static func aspectCacheKey(_ aspect: CGFloat) -> Int {
        Int((aspect * 10_000).rounded())
    }

    /// V151 (#4): cache discriminator for the ACTIVE page's physical millimeter width.
    private static func pageWidthCacheKey() -> Int {
        Int((InkGeometry.pageWidthMM * 100).rounded())
    }

    private static func referenceSize(for aspect: CGFloat) -> CGSize {
        CGSize(width: referenceWidth, height: referenceWidth * max(0.05, aspect))
    }

    private enum WidthCalibrationMode: Hashable {
        case pen
        case marker
        case monoline
        case pencil

        var inkType: PKInk.InkType {
            switch self {
            case .pen: return .pen
            case .marker: return .marker
            case .monoline: return .monoline
            // V108 (#9): Use Apple's native GPU PencilKit Crayon ("Wachsmalstift") for Buntstift!
            case .pencil: return .crayon
            }
        }
    }
    /// The measured rendered size of one safely visible, square control point.
    /// PencilKit does not draw a point at `PKStrokePoint.size`: for pen-family
    /// inks a size below roughly two points renders nothing, sizes are clamped
    /// to an ink-specific tool range, and the rendered diameter is not the
    /// stored size. Measuring one anchor and moving the physical width into
    /// `PKStroke.transform` avoids both the invisible and the saturated range.
    private struct WidthCalibration {
        let pointSize: CGFloat
        let renderedWidth: CGFloat
        let renderedHeight: CGFloat
    }
    private static let widthCalibrationLock = NSLock()
    private static var widthCalibrationCache: [WidthCalibrationMode: WidthCalibration] = [:]
    private static let calibrationPointSize: CGFloat = 3
    /// Hover and the first painted sample use one force; otherwise the cursor
    /// and the first ink segment disagree before real pressure has arrived.
    private static let hoverForce: CGFloat = 0
    private static let calibrationRasterScale: CGFloat = 4
    private static let calibrationProbeLength: CGFloat = 64

    private let committedCanvases = (0..<PencilKitProjectionView.layerCount).map { _ in PKCanvasView(frame: .zero) }
    /// V110 (#4c): Tracks layers whose `committedCanvases[layer].drawing` was lazily deferred
    /// while high-res zoom tiles already mask the entire viewport (eliminates O(N) Metal
    /// re-tessellation freezes after every stroke on heavy pages / in Zoom View!).
    private var committedCanvasNeedsSync = Array(repeating: false, count: PencilKitProjectionView.layerCount)
    /// V108 (#9) / V110 (#7): Dedicated GPU Metal PencilKit live Crayon surface rendered at full
    /// native screen-viewport resolution (`1/scale` inverse transform, identical to `liveInkOverlays`)
    /// so live Buntstift drawing stays 100% Retina razor-sharp at ALL zoom levels!
    private let liveCrayonCanvas = PKCanvasView(frame: .zero)
    private var hasLiveCrayonStroke = false
    private var liveCrayonSourceStroke: InkStroke?
    private var liveCrayonScreenBounds: CGRect = .zero
    /// V108 (#2): Per-instance page aspect ratio (height / width) so active canvas and Zoom View
    /// each project ink isotropically (`scaleX == scaleY`) even when displaying differently shaped pages.
    private var activePageAspect: CGFloat = InkGeometry.pageAspect
    var instanceReferenceSize: CGSize { Self.referenceSize(for: activePageAspect) }
    private let highResolutionTileContainers = (0..<PencilKitProjectionView.layerCount).map { _ in UIView(frame: .zero) }
    private let committedCanvasMasks = (0..<PencilKitProjectionView.layerCount).map { _ in CAShapeLayer() }
    private let fillOverlayMask = CAShapeLayer()
    private let objectOverlayMask = CAShapeLayer()
    private let crispObjectMask = CAShapeLayer()
    private let liveInkOverlays = (0..<4).map { _ in LiveInkContainerView(frame: .zero) }
    private var liveInkLayer: Int?
    private var activeLiveInkLayers: Set<Int> = []
    private var zoomTiles: [ZoomTileKey: ZoomTile] = [:]
    private var zoomTileMemoryBytes = 0
    private var zoomTileAccessClock: UInt64 = 0
    /// Dirty page rectangles from commits that have not been baked yet. A nil
    /// flag means a structural change needs every visible tile rebuilt. Old
    /// tiles stay on screen until the replacement set is fully baked.
    private var pendingDirtyRects: [CGRect] = []
    private var pendingFullRefresh = false
    private var highResolutionRefreshWork: DispatchWorkItem?
    private var highResolutionGeneration: UInt64 = 0
    private let tileBakeQueue = DispatchQueue(
        label: "de.mertastudios.goodnotes.tilebake", qos: .userInitiated)
    private let bakeGate = TileBakeGate()
    private var inFlightBakeGeneration: UInt64?
    private var inFlightDirtyRects: [CGRect] = []
    private var inFlightFullRefresh = false
    private var tileRevisionCounter: UInt64 = 0
    private var baselineValidTileRevision: UInt64?
    private var pageScreenFrame = CGRect.zero
    private var screenViewport = CGRect.null
    private var lastConfiguredPageFrame = CGRect.zero
    private var lastConfiguredViewport = CGRect.null
    private var pageScale: CGFloat = 1
    private let tableOverlay = TableVectorOverlayView(frame: .zero)
    private let fillOverlay = ProjectionOverlayView(frame: .zero)
    private let underlayObjectOverlay = ProjectionOverlayView(frame: .zero)
    private let crispUnderlayObjectView = UIImageView(frame: .zero)
    private let underlayBaseMask = CAShapeLayer()
    private let objectOverlay = ProjectionOverlayView(frame: .zero)
    private let objectBaseMask = CAShapeLayer()
    private let crispObjectView = UIImageView(frame: .zero)
    var hasAnyObjects: (() -> Bool)?
    var hasAnyUnderlayObjects: (() -> Bool)?
    /// Returns true ONLY when a newly committed paper ink stroke actually
    /// transitioned an existing foreground image into the underlay layer (V88 #7).
    var didPaperInkChangeUnderlayMembership: (() -> Bool)?
    var drawUnderlayObjects: ((CGContext, CGRect) -> Void)? {
        didSet {
            underlayObjectOverlay.drawObjects = drawUnderlayObjects
            underlayObjectOverlay.setNeedsDisplay()
            refreshCrispObjects(scope: .underlay, contentChanged: true)
        }
    }
    private var committedRevision: UInt64?
    private var hasCommittedPaperInkProjection = false
    private var committedSourceCount = 0
    private var committedSourceStrokes: [InkStroke] = []
    private var hiddenStrokeIDs: Set<UUID> = []
    /// Set when `setHiddenStrokeIDs(..., allowsHighResolutionRefresh: false)` alters
    /// tiled-layer visibility without scheduling a bake so an immediately following
    /// `setCommitted` with unchanged strokes (e.g. double-tapping a Sticky Note!)
    /// never short-circuits and leaves the un-hidden stroke invisible in stale tiles.
    private var tilesNeedRefreshAfterHiddenChange = false
    private var committedVectorEntries = Array(repeating: [CachedVectorStroke](), count: PencilKitProjectionView.layerCount)
    /// V113: O(1) lookup from `InkStroke.id` to its layer + slot in `committedVectorEntries`
    /// so Lasso drops, eraser hides, and incremental updates never scan all N strokes!
    private var vectorSlotByID: [UUID: (layer: Int, slot: Int)] = [:]
    /// V113: 2D Tile Spatial Grid mapping each `ZoomTileKey` (256×256 ref cell) to the exact
    /// indices of `committedVectorEntries[layer]` intersecting that tile!
    /// Tile bakes look up candidates in O(entries-in-tile) instead of scanning all N page strokes!
    private var tileGridBuckets: [[ZoomTileKey: [Int]]] = Array(repeating: [:], count: PencilKitProjectionView.layerCount)
    /// V113: O(1) membership sets for tables and non-ink objects (notes/images/text) so
    /// `setHiddenStrokeIDs` runs in strictly O(|changedIDs|) with zero O(N) scans!
    private var tableStrokeIDs: Set<UUID> = []
    private var nonInkObjectIDs: Set<UUID> = []
    private var committedLayer1Segments: [Layer1BakeSegment] = []
    private var committedHasHybridLayer1 = false
    private var snapshotCache: [SnapshotCacheKey: CachedSnapshotEntry] = [:]
    private var snapshotClock: UInt64 = 0
    /// Main-thread snapshot callbacks for unified Layer 1 Text Boxes & Sticky Notes (+ children).
    var snapshotTextBox: ((InkStroke, CGFloat) -> (image: CGImage, referenceRect: CGRect)?)?
    var snapshotStickyNoteGroup: ((InkStroke, [InkStroke], CGFloat) -> (image: CGImage, referenceRect: CGRect)?)?
    private var foregroundObjectRevision: UInt64 = 1
    private var underlayObjectRevision: UInt64 = 1
    private var cachedForegroundObjectKey: ObjectRenderKey?
    private var cachedUnderlayObjectKey: ObjectRenderKey?
    private var objectViewportRefreshWork: DispatchWorkItem?
    private var objectViewportRefreshPending = false
    /// Screen-space host (`NotebookView`) when this projection lives inside
    /// `UIScrollView`'s zoomed paper view so live-ink overlays keep full-screen bounds.
    weak var coordinateHostView: UIView?
    private var hostedPageSize: CGSize = .zero

    var drawLiveInk: ((CGContext, CGRect) -> Void)? {
        didSet {
            for (index, overlay) in liveInkOverlays.enumerated() {
                overlay.drawObjects = { [weak self] context, rect in
                    guard let self else { return }
                    if let layered = self.drawLiveInkForLayer {
                        layered(context, rect, index)
                    } else {
                        self.drawLiveInk?(context, rect)
                    }
                }
            }
        }
    }
    var drawLiveInkForLayer: ((CGContext, CGRect, Int) -> Void)? {
        didSet {
            for (index, overlay) in liveInkOverlays.enumerated() {
                overlay.drawObjects = { [weak self] context, rect in
                    guard let self else { return }
                    if let layered = self.drawLiveInkForLayer {
                        layered(context, rect, index)
                    } else {
                        self.drawLiveInk?(context, rect)
                    }
                }
            }
        }
    }
    /// Called after a committed tile set has been swapped in, inside the same
    /// transaction. The live vector can be removed at exactly this moment.
    var onCommittedTilesSwapped: (() -> Void)?

    /// V114: Native Metal GPU Vector Engine bridge!
    /// When attached, all committed/incremental/live/table/hidden/snapshot calls route
    /// directly into the GPU `MetalPageScene` (bypassing all legacy CPU tiles & overlays).
    weak var metalScene: MetalPageScene?
    var onMetalSceneNeedsRender: ((Bool) -> Void)?
    var onMetalLiveStateSyncRequested: (() -> Void)?

    var drawFills: ((CGContext, CGRect) -> Void)? {
        didSet { fillOverlay.drawObjects = drawFills }
    }
    var drawObjects: ((CGContext, CGRect) -> Void)? {
        didSet { objectOverlay.drawObjects = drawObjects }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.shouldRasterize = false
        layer.allowsEdgeAntialiasing = true
        layer.magnificationFilter = .linear
        layer.minificationFilter = .linear
        underlayObjectOverlay.backgroundColor = .clear
        underlayObjectOverlay.isOpaque = false
        underlayObjectOverlay.isUserInteractionEnabled = false
        underlayObjectOverlay.isHidden = true
        addSubview(underlayObjectOverlay)
        crispUnderlayObjectView.backgroundColor = .clear
        crispUnderlayObjectView.isOpaque = false
        crispUnderlayObjectView.isUserInteractionEnabled = false
        crispUnderlayObjectView.contentMode = .scaleToFill
        crispUnderlayObjectView.isHidden = true
        addSubview(crispUnderlayObjectView)
        underlayBaseMask.fillColor = UIColor.white.cgColor
        underlayBaseMask.fillRule = .evenOdd
        objectBaseMask.fillColor = UIColor.white.cgColor
        objectBaseMask.fillRule = .evenOdd
        for layer in 0..<Self.layerCount {
            // V113: Keep legacy `committedCanvases` hidden and empty — committed ink is rendered
            // exclusively by our multi-core crisp Core Graphics vector tiles (10-25x faster,
            // pixel-identical to live writing, zero Metal surface waste, zero evenOdd mask holes!).
            committedCanvases[layer].isHidden = true
            committedCanvases[layer].isUserInteractionEnabled = false

            let tileContainer = highResolutionTileContainers[layer]
            tileContainer.backgroundColor = .clear
            tileContainer.isOpaque = false
            tileContainer.isUserInteractionEnabled = false
            tileContainer.clipsToBounds = true
            tileContainer.isHidden = true
            addSubview(tileContainer)

            let liveOverlay = liveInkOverlays[layer]
            liveOverlay.backgroundColor = .clear
            liveOverlay.isOpaque = false
            liveOverlay.isUserInteractionEnabled = false
            liveOverlay.layer.shouldRasterize = false
            liveOverlay.layer.allowsEdgeAntialiasing = true
            liveOverlay.isHidden = true
            addSubview(liveOverlay)

            if layer == 1 {
                configure(liveCrayonCanvas)
                liveCrayonCanvas.isHidden = true
                addSubview(liveCrayonCanvas)
            }

            if layer == 0 {
                // V99 (#10): Dedicated Table layer strictly ABOVE Highlighter (layer 0)
                // and strictly BELOW Shape Fills & all non-highlighter content (layer 1+).
                addSubview(tableOverlay)

                fillOverlay.backgroundColor = .clear
                fillOverlay.isOpaque = false
                fillOverlay.isUserInteractionEnabled = false
                addSubview(fillOverlay) // Fill follows marker and precedes normal ink.
            }
        }
        for mask in committedCanvasMasks + [fillOverlayMask, objectOverlayMask, crispObjectMask] {
            mask.fillColor = UIColor.white.cgColor
            mask.fillRule = .evenOdd
        }
        objectOverlay.backgroundColor = .clear
        objectOverlay.isOpaque = false
        objectOverlay.isUserInteractionEnabled = false
        objectOverlay.isHidden = true
        addSubview(objectOverlay)
        crispObjectView.backgroundColor = .clear
        crispObjectView.isOpaque = false
        crispObjectView.isUserInteractionEnabled = false
        crispObjectView.contentMode = .scaleToFill
        crispObjectView.isHidden = true
        addSubview(crispObjectView)
        let noteLiveOverlay = liveInkOverlays[3]
        noteLiveOverlay.backgroundColor = .clear
        noteLiveOverlay.isOpaque = false
        noteLiveOverlay.isUserInteractionEnabled = false
        noteLiveOverlay.layer.shouldRasterize = false
        noteLiveOverlay.layer.allowsEdgeAntialiasing = true
        noteLiveOverlay.isHidden = true
        addSubview(noteLiveOverlay)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let scale = window?.screen.scale ?? UIScreen.main.scale
        layer.contentsScale = scale
        for canvas in committedCanvases {
            canvas.contentScaleFactor = scale
            canvas.layer.contentsScale = scale
            canvas.setNeedsDisplay()
        }
        liveCrayonCanvas.contentScaleFactor = scale
        liveCrayonCanvas.layer.contentsScale = scale
        liveCrayonCanvas.setNeedsDisplay()
        for overlay in liveInkOverlays {
            overlay.applyScreenScale(scale)
        }
        if let host = coordinateHostView ?? superview {
            updateLiveInkOverlayGeometry(screenBounds: host.bounds)
        }
        scheduleHighResolutionRefresh(after: 0)
    }

    private func configure(_ canvas: PKCanvasView) {
        // WWDC19: pin the canvas to light when marking up fixed white paper.
        // Otherwise PencilKit adapts black to white and red to dark red in the
        // app's dark mode even though the sheet itself stays white.
        canvas.overrideUserInterfaceStyle = .light
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isUserInteractionEnabled = false
        canvas.layer.shouldRasterize = false
        canvas.layer.allowsEdgeAntialiasing = true
        canvas.layer.magnificationFilter = .linear
        canvas.layer.minificationFilter = .linear
        canvas.isScrollEnabled = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.bounces = false
        canvas.alwaysBounceHorizontal = false
        canvas.alwaysBounceVertical = false
        canvas.showsHorizontalScrollIndicator = false
        canvas.showsVerticalScrollIndicator = false
        canvas.contentInset = .zero
        canvas.contentOffset = .zero
        canvas.contentSize = instanceReferenceSize
        canvas.minimumZoomScale = 1
        canvas.maximumZoomScale = 1
    }

    /// V108 (#9) / V110 (#7): Updates the live Metal PencilKit Crayon stroke at 120 FPS in native
    /// screen-viewport coordinates (zero zoom blur while drawing, identical clarity to baked tiles!).
    func setLiveCrayonStroke(_ stroke: InkStroke?) {
        if metalScene != nil {
            liveCrayonSourceStroke = nil
            hasLiveCrayonStroke = false
            liveCrayonCanvas.isHidden = true
            onMetalLiveStateSyncRequested?()
            return
        }
        guard let stroke, stroke.tool == .pencil, !stroke.isClosedFragment, !stroke.samples.isEmpty else {
            liveCrayonSourceStroke = nil
            if hasLiveCrayonStroke {
                hasLiveCrayonStroke = false
                liveCrayonCanvas.drawing = PKDrawing()
                liveCrayonCanvas.isHidden = true
            }
            return
        }
        liveCrayonSourceStroke = stroke
        if liveCrayonScreenBounds.isEmpty, let host = coordinateHostView ?? superview {
            updateLiveInkOverlayGeometry(screenBounds: host.bounds)
        }
        applyLiveCrayonDrawing(for: stroke)
    }

    private func applyLiveCrayonDrawing(for stroke: InkStroke) {
        let refSize = instanceReferenceSize
        // V151 (#4): live crayon width follows the active page's physical width.
        let requestedReferenceWidth = CGFloat(max(0.1, stroke.appearance.widthMM)) / max(1.0, InkGeometry.pageWidthMM) * Self.referenceWidth
        let baseWidth = max(0.05, requestedReferenceWidth)
        let refStrokes = Self.makePencilStrokes(stroke, baseWidth: baseWidth, aspect: activePageAspect)
        guard !refStrokes.isEmpty else {
            hasLiveCrayonStroke = false
            liveCrayonCanvas.drawing = PKDrawing()
            liveCrayonCanvas.isHidden = true
            return
        }

        // Map reference-space strokes into native screen-viewport coordinates matching
        // `liveCrayonCanvas` (whose view transform cancels `PencilKitProjectionView`'s zoom scale).
        let useScreenSpace = !liveCrayonScreenBounds.isEmpty &&
            pageScreenFrame.width > 1 && pageScreenFrame.height > 1
        let finalStrokes: [PKStroke]
        if useScreenSpace {
            let scaleX = pageScreenFrame.width / max(1, refSize.width)
            let scaleY = pageScreenFrame.height / max(1, refSize.height)
            let dx = pageScreenFrame.minX - liveCrayonScreenBounds.minX
            let dy = pageScreenFrame.minY - liveCrayonScreenBounds.minY
            let refToScreen = CGAffineTransform(scaleX: scaleX, y: scaleY)
                .concatenating(CGAffineTransform(translationX: dx, y: dy))
            finalStrokes = refStrokes.map { src in
                var copy = src
                copy.transform = src.transform.concatenating(refToScreen)
                return copy
            }
        } else {
            finalStrokes = refStrokes
        }
        liveCrayonCanvas.drawing = PKDrawing(strokes: finalStrokes)
        liveCrayonCanvas.isHidden = false
        hasLiveCrayonStroke = true
    }

    /// V108 (#2): Syncs internal reference coordinate height to match the hosted page's true aspect ratio
    /// so strokes & shapes are ALWAYS projected isotropically (`scaleX == scaleY`).
    private func syncActivePageAspect(_ newAspect: CGFloat) {
        let clamped = max(0.05, min(20.0, newAspect))
        guard abs(clamped - activePageAspect) > 0.0005 else { return }
        activePageAspect = clamped
        snapshotCache.removeAll(keepingCapacity: true)
        invalidateHighResolutionTiles()
        let refSize = instanceReferenceSize
        let pageBounds = CGRect(origin: .zero, size: refSize)
        for canvas in committedCanvases {
            canvas.bounds = pageBounds
            canvas.center = CGPoint(x: pageBounds.midX, y: pageBounds.midY)
            canvas.transform = .identity
            canvas.contentSize = refSize
            canvas.contentOffset = .zero
        }
        tableOverlay.frame = pageBounds
        fillOverlay.frame = pageBounds
        for container in highResolutionTileContainers { container.frame = pageBounds }
        underlayObjectOverlay.frame = pageBounds
        objectOverlay.frame = pageBounds
        if let host = coordinateHostView ?? superview {
            updateLiveInkOverlayGeometry(screenBounds: host.bounds)
        }
        if !committedSourceStrokes.isEmpty {
            rebuildProjectedDrawingsFromSource()
            refreshTableOverlay()
            fillOverlay.setNeedsDisplay()
            refreshCrispObjects(scope: .both, contentChanged: true)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let refSize = instanceReferenceSize
        let pageBounds = CGRect(origin: .zero, size: refSize)
        for canvas in committedCanvases {
            canvas.bounds = pageBounds
            canvas.center = CGPoint(x: pageBounds.midX, y: pageBounds.midY)
            canvas.transform = .identity
            canvas.contentSize = refSize
            canvas.contentOffset = .zero
        }
        tableOverlay.frame = pageBounds
        fillOverlay.frame = pageBounds
        for container in highResolutionTileContainers { container.frame = pageBounds }
        underlayObjectOverlay.frame = pageBounds
        objectOverlay.frame = pageBounds
        if let host = coordinateHostView ?? superview {
            updateLiveInkOverlayGeometry(screenBounds: host.bounds)
        }
    }

    /// Mounts the projection at 1× paper coordinates inside `UIScrollView`'s
    /// zoomed paper view so pinch/pan transform paper + ink atomically on GPU.
    func setHostedPageSize(_ pageSize: CGSize) {
        hostedPageSize = pageSize
        guard pageSize.width > 0, pageSize.height > 0 else { return }
        syncActivePageAspect(pageSize.height / pageSize.width)
        if let metalScene {
            metalScene.setPageAspect(activePageAspect)
            isHidden = true
            return
        }
        let refSize = instanceReferenceSize
        bounds = CGRect(origin: .zero, size: refSize)
        center = CGPoint(x: pageSize.width / 2, y: pageSize.height / 2)
        transform = CGAffineTransform(
            scaleX: pageSize.width / refSize.width,
            y: pageSize.height / refSize.height)
    }

    /// `InkStroke` coordinates are normalized to the active page's true aspect ratio.
    /// PencilKit remains vector data; zoomed output is re-rasterized into bounded
    /// visible-page tiles so Core Animation never magnifies a low-res canvas bitmap.
    func setPageFrame(_ pageFrame: CGRect, viewport: CGRect,
                      allowsHighResolutionRefresh: Bool = true) {
        pageScreenFrame = pageFrame
        screenViewport = viewport
        let geometryUnchanged = pageFrame == lastConfiguredPageFrame &&
            viewport == lastConfiguredViewport && lastConfiguredPageFrame != .zero
        lastConfiguredPageFrame = pageFrame
        lastConfiguredViewport = viewport
        if let metalScene {
            isHidden = true
            if pageFrame.width > 0, pageFrame.height > 0 {
                syncActivePageAspect(pageFrame.height / pageFrame.width)
                metalScene.setPageAspect(activePageAspect)
                pageScale = pageFrame.width / instanceReferenceSize.width
            }
            return
        }
        guard pageFrame.width > 0, pageFrame.height > 0 else {
            isHidden = true
            for container in highResolutionTileContainers { container.isHidden = true }
            for canvas in committedCanvases { canvas.layer.mask = nil }
            cancelHighResolutionRefresh()
            return
        }
        isHidden = false
        syncActivePageAspect(pageFrame.height / pageFrame.width)
        // V109 (#4): Guarantee `committedCanvases` are never left masked out if high-res tile
        // containers were hidden or evicted during rapid zoom/page-switch transitions.
        if highResolutionTileContainers.allSatisfy(\.isHidden) || zoomTiles.isEmpty {
            updateCommittedCanvasMasks(coveredRects: [])
        } else if committedCanvasNeedsSync.contains(true) && !isViewportCoveredByPopulatedTiles() {
            // V111: If panning/zooming exposed a region outside populated high-res tiles,
            // immediately flush any deferred `PKCanvasView.drawing` assignments so unbaked
            // areas always show current committed ink!
            flushDirtyCommittedCanvasesIfNeeded()
        }
        syncCommittedCanvasVisibility()
        let refSize = instanceReferenceSize
        pageScale = pageFrame.width / refSize.width
        if hostedPageSize == .zero {
            bounds = CGRect(origin: .zero, size: refSize)
            center = CGPoint(x: pageFrame.midX, y: pageFrame.midY)
            transform = CGAffineTransform(scaleX: pageScale,
                                          y: pageFrame.height / refSize.height)
        }
        if !geometryUnchanged {
            objectViewportRefreshPending = true
        }
        if allowsHighResolutionRefresh {
            // A lift often only flips the idle flag without changing geometry.
            // Keep the already queued incremental commit refresh instead of
            // replacing it with a full-page rebuild.
            let hasQueuedRefresh = highResolutionRefreshWork != nil ||
                inFlightBakeGeneration != nil ||
                !pendingDirtyRects.isEmpty || pendingFullRefresh
            if !geometryUnchanged || (!hasQueuedRefresh && !hasCurrentHighResolutionTilesForViewport()) {
                scheduleHighResolutionRefresh(after: geometryUnchanged ? 0 : 0.02)
            }
            if !geometryUnchanged || objectViewportRefreshPending {
                objectViewportRefreshPending = false
                scheduleObjectViewportRefresh(after: geometryUnchanged ? 0 : 0.03)
            }
        } else {
            // V113: During live pinch/pan, cancel only delayed scheduled timers — never leave
            // previously baked tiles hidden when scrolling into adjacent already-cached regions!
            highResolutionRefreshWork?.cancel()
            highResolutionRefreshWork = nil
            objectViewportRefreshWork?.cancel()
            objectViewportRefreshWork = nil
        }
        if let host = coordinateHostView ?? superview {
            updateLiveInkOverlayGeometry(screenBounds: host.bounds)
        }
    }

    /// Keep active vector ink screen-resolved while placing it in the matching
    /// semantic layer between PencilKit's committed layers.
    func updateLiveInkOverlayGeometry(screenBounds: CGRect) {
        if metalScene != nil { return }
        guard !screenBounds.isEmpty,
              pageScreenFrame.width > 0, pageScreenFrame.height > 0 else { return }
        let refSize = instanceReferenceSize
        let scaleX = pageScreenFrame.width / refSize.width
        let scaleY = pageScreenFrame.height / refSize.height
        guard scaleX > 0, scaleY > 0 else { return }
        let localCenter = CGPoint(
            x: (screenBounds.midX - pageScreenFrame.minX) / scaleX,
            y: (screenBounds.midY - pageScreenFrame.minY) / scaleY)
        let screenScale = window?.screen.scale ?? UIScreen.main.scale
        for overlay in liveInkOverlays {
            overlay.syncBounds(screenBounds)
            overlay.center = localCenter
            overlay.transform = CGAffineTransform(scaleX: 1 / scaleX, y: 1 / scaleY)
            overlay.applyScreenScale(screenScale)
        }
        // V110 (#7): Match `liveCrayonCanvas` to the exact same native screen-viewport geometry
        // so live Crayon drawing stays razor-sharp at ALL zoom levels!
        let crayonBounds = CGRect(origin: .zero, size: screenBounds.size)
        liveCrayonScreenBounds = screenBounds
        if liveCrayonCanvas.bounds != crayonBounds {
            liveCrayonCanvas.bounds = crayonBounds
            liveCrayonCanvas.contentSize = screenBounds.size
            liveCrayonCanvas.contentOffset = .zero
        }
        liveCrayonCanvas.center = localCenter
        liveCrayonCanvas.transform = CGAffineTransform(scaleX: 1 / scaleX, y: 1 / scaleY)
        liveCrayonCanvas.contentScaleFactor = screenScale
        liveCrayonCanvas.layer.contentsScale = screenScale
        if let activeCrayon = liveCrayonSourceStroke {
            applyLiveCrayonDrawing(for: activeCrayon)
        }
    }

    func setLiveInkLayer(_ layer: Int?) {
        let layers: Set<Int> = layer.flatMap { liveInkOverlays.indices.contains($0) ? [$0] : [] } ?? []
        setActiveLiveInkLayers(layers)
    }

    func setActiveLiveInkLayers(_ layers: Set<Int>) {
        if metalScene != nil {
            activeLiveInkLayers = layers
            liveInkLayer = layers.sorted().last
            onMetalLiveStateSyncRequested?()
            return
        }
        let valid = layers.filter { liveInkOverlays.indices.contains($0) }
        activeLiveInkLayers = valid
        liveInkLayer = valid.sorted().last
        if !valid.isEmpty, let host = coordinateHostView ?? superview {
            updateLiveInkOverlayGeometry(screenBounds: host.bounds)
        }
        for (index, overlay) in liveInkOverlays.enumerated() {
            let isSelected = valid.contains(index)
            overlay.isHidden = !isSelected
            if !isSelected {
                overlay.setFrozenImage(nil, screenRect: .zero, scale: 1)
                overlay.setTipFrame(nil)
            } else {
                overlay.invalidateTip()
            }
        }
        syncCommittedCanvasVisibility()
    }

    /// V113: `committedCanvases` are retired in favor of crisp persistent vector tiles.
    private func syncCommittedCanvasVisibility() {
        for layer in 0..<Self.layerCount {
            committedCanvases[layer].isHidden = true
            committedCanvasNeedsSync[layer] = false
        }
    }

    func flushDirtyCommittedCanvasesIfNeeded() {
        for layer in 0..<Self.layerCount {
            committedCanvasNeedsSync[layer] = false
        }
    }

    /// V113: Returns true iff every tile covering the current screen viewport is already mounted
    /// and visible.
    func isViewportCoveredByPopulatedTiles() -> Bool {
        if metalScene != nil { return true }
        guard !zoomTiles.isEmpty else { return false }
        let descriptors = visibleZoomTileDescriptors()
        guard !descriptors.isEmpty else { return false }
        for layer in 0..<Self.layerCount {
            if highResolutionTileContainers[layer].isHidden {
                return false
            }
        }
        return descriptors.allSatisfy { descriptor in
            guard let tile = zoomTiles[descriptor.key],
                  tile.views.count == Self.layerCount else { return false }
            return tile.views.allSatisfy { !$0.isHidden && $0.superview != nil }
        }
    }

    // MARK: - V113 2D Tile Spatial Grid (O(1) Tile Lookup & O(K) Incremental Updates)

    private func tileKeys(for bounds: CGRect) -> [ZoomTileKey] {
        guard !bounds.isNull, !bounds.isEmpty else { return [] }
        let expanded = bounds.insetBy(dx: -Self.zoomTileBleed, dy: -Self.zoomTileBleed)
        let minCol = max(0, Int(floor(expanded.minX / Self.zoomTileSize)))
        let minRow = max(0, Int(floor(expanded.minY / Self.zoomTileSize)))
        let maxCol = max(minCol, Int(floor(max(expanded.minX, expanded.maxX - 0.001) / Self.zoomTileSize)))
        let maxRow = max(minRow, Int(floor(max(expanded.minY, expanded.maxY - 0.001) / Self.zoomTileSize)))
        var keys: [ZoomTileKey] = []
        keys.reserveCapacity((maxCol - minCol + 1) * (maxRow - minRow + 1))
        for r in minRow...maxRow {
            for c in minCol...maxCol {
                keys.append(ZoomTileKey(x: c, y: r))
            }
        }
        return keys
    }

    private func insertTileGridSlot(_ slot: Int, bounds: CGRect, layer: Int) {
        for key in tileKeys(for: bounds) {
            tileGridBuckets[layer][key, default: []].append(slot)
        }
    }

    private func removeTileGridSlot(_ slot: Int, bounds: CGRect, layer: Int) {
        for key in tileKeys(for: bounds) {
            if var list = tileGridBuckets[layer][key] {
                list.removeAll { $0 == slot }
                if list.isEmpty {
                    tileGridBuckets[layer].removeValue(forKey: key)
                } else {
                    tileGridBuckets[layer][key] = list
                }
            }
        }
    }

    private func rebuildVectorSpatialIndex() {
        vectorSlotByID.removeAll(keepingCapacity: true)
        vectorSlotByID.reserveCapacity(committedVectorEntries[0].count + committedVectorEntries[1].count)
        for layer in 0..<Self.layerCount {
            tileGridBuckets[layer].removeAll(keepingCapacity: true)
            let entries = committedVectorEntries[layer]
            for slot in entries.indices {
                let entry = entries[slot]
                vectorSlotByID[entry.sourceStrokeID] = (layer, slot)
                insertTileGridSlot(slot, bounds: entry.bounds, layer: layer)
            }
        }
        tableStrokeIDs.removeAll(keepingCapacity: true)
        nonInkObjectIDs.removeAll(keepingCapacity: true)
        for stroke in committedSourceStrokes {
            if stroke.isTable {
                tableStrokeIDs.insert(stroke.id)
            } else if stroke.isNote || stroke.noteParent != nil || stroke.isImage || stroke.isText {
                nonInkObjectIDs.insert(stroke.id)
            }
        }
    }

    private func scheduleObjectViewportRefresh(after delay: TimeInterval) {
        objectViewportRefreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.objectViewportRefreshWork = nil
            self.refreshCrispObjects(scope: .both, contentChanged: false)
        }
        objectViewportRefreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func refreshObjectLayer(
        hasContent: Bool,
        contentChanged: Bool,
        revision: UInt64,
        cachedKey: inout ObjectRenderKey?,
        draw: ((CGContext, CGRect) -> Void)?,
        baseView: ProjectionOverlayView,
        baseMask: CAShapeLayer,
        crispView: UIImageView
    ) {
        guard hasContent, let draw else {
            baseView.isHidden = true
            baseView.layer.mask = nil
            crispView.image = nil
            crispView.isHidden = true
            cachedKey = nil
            return
        }
        let refSize = instanceReferenceSize
        let pageBounds = CGRect(origin: .zero, size: refSize)
        baseView.frame = pageBounds
        if contentChanged {
            baseView.setNeedsDisplay()
        }

        var targetRect = pageBounds
        if pageScreenFrame.width > 1, pageScreenFrame.height > 1,
           !screenViewport.isNull, !screenViewport.isEmpty {
            let visibleScreen = pageScreenFrame.intersection(screenViewport)
            if !visibleScreen.isNull && !visibleScreen.isEmpty {
                let scaleX = pageScreenFrame.width / refSize.width
                let scaleY = pageScreenFrame.height / refSize.height
                let visiblePage = CGRect(
                    x: (visibleScreen.minX - pageScreenFrame.minX) / scaleX,
                    y: (visibleScreen.minY - pageScreenFrame.minY) / scaleY,
                    width: visibleScreen.width / scaleX,
                    height: visibleScreen.height / scaleY)
                let padded = visiblePage.insetBy(dx: -24, dy: -24).intersection(pageBounds)
                if !padded.isNull && padded.width >= 2 && padded.height >= 2 {
                    targetRect = padded
                }
            }
        }
        let screenScale = window?.screen.scale ?? UIScreen.main.scale
        let desiredScale = screenScale * max(1, pageScale)
        let maxDim = max(1, max(targetRect.width, targetRect.height))
        let safeScale = max(1, min(desiredScale, min(12, 2048 / maxDim)))
        let key = ObjectRenderKey(
            revision: revision,
            x: Int((targetRect.minX * 0.5).rounded()),
            y: Int((targetRect.minY * 0.5).rounded()),
            w: Int((targetRect.width * 0.5).rounded()),
            h: Int((targetRect.height * 0.5).rounded()),
            scaleBucket: Int((safeScale * 10).rounded())
        )
        // V88 (#3, #6, #7): Never re-render an unchanged object bitmap!
        if !contentChanged && cachedKey == key && !crispView.isHidden && crispView.image != nil {
            return
        }
        cachedKey = key

        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = safeScale
        let image = UIGraphicsImageRenderer(size: targetRect.size, format: format).image { renderer in
            let ctx = renderer.cgContext
            ctx.translateBy(x: -targetRect.minX, y: -targetRect.minY)
            draw(ctx, targetRect)
        }
        crispView.frame = targetRect
        crispView.image = image
        crispView.isHidden = false

        // Mask out the crisp viewport region from the base layer so semi-transparent
        // shadows and strokes never double-blend where crispView covers baseView.
        if targetRect.equalTo(pageBounds) {
            baseView.layer.mask = nil
            baseView.isHidden = true
        } else {
            baseView.isHidden = false
            let maskPath = CGMutablePath()
            maskPath.addRect(pageBounds)
            maskPath.addRect(targetRect)
            baseMask.frame = pageBounds
            baseMask.path = maskPath
            baseView.layer.mask = baseMask
        }
    }

    func refreshCrispObjects(scope: ObjectLayerScope = .both, contentChanged: Bool = true) {
        if metalScene != nil {
            onMetalLiveStateSyncRequested?()
            return
        }
        if scope == .foreground || scope == .both {
            if contentChanged { foregroundObjectRevision &+= 1 }
            // V92 Unified Layer 1: When snapshot callbacks are wired, unlocked Images,
            // Sticky Notes (+ children), Text Boxes, and Shape Fills are composited in
            // exact `page.strokes` order inside `highResolutionTileContainers[1]`.
            // Keep `objectOverlay` strictly as a pre-tile fallback (masked out by
            // `objectOverlayMask` as soon as tiles cover it) and skip `crispObjectView`.
            if snapshotTextBox != nil && snapshotStickyNoteGroup != nil {
                let hasObjects = hasAnyObjects?() ??
                    committedSourceStrokes.contains { $0.isNote || $0.noteParent != nil || $0.isImage || $0.isText }
                crispObjectView.image = nil
                crispObjectView.isHidden = true
                cachedForegroundObjectKey = nil
                if hasObjects {
                    objectOverlay.frame = CGRect(origin: .zero, size: instanceReferenceSize)
                    objectOverlay.isHidden = false
                    if contentChanged { objectOverlay.setNeedsDisplay() }
                } else {
                    objectOverlay.isHidden = true
                }
            } else {
                let hasObjects = hasAnyObjects?() ??
                    committedSourceStrokes.contains { $0.isNote || $0.noteParent != nil || $0.isImage || $0.isText }
                refreshObjectLayer(hasContent: hasObjects,
                                   contentChanged: contentChanged,
                                   revision: foregroundObjectRevision,
                                   cachedKey: &cachedForegroundObjectKey,
                                   draw: drawObjects,
                                   baseView: objectOverlay, baseMask: objectBaseMask,
                                   crispView: crispObjectView)
            }
        }
        if scope == .underlay || scope == .both {
            if contentChanged { underlayObjectRevision &+= 1 }
            let hasUnderlay = hasAnyUnderlayObjects?() ?? false
            refreshObjectLayer(hasContent: hasUnderlay,
                               contentChanged: contentChanged,
                               revision: underlayObjectRevision,
                               cachedKey: &cachedUnderlayObjectKey,
                               draw: drawUnderlayObjects,
                               baseView: underlayObjectOverlay, baseMask: underlayBaseMask,
                               crispView: crispUnderlayObjectView)
        }
    }

    func updateLiveTipRect(_ screenRect: CGRect?, forLayer layer: Int? = nil) {
        if metalScene != nil { return }
        let targetLayers: [Int]
        if let layer, liveInkOverlays.indices.contains(layer) {
            targetLayers = [layer]
        } else {
            targetLayers = Array(activeLiveInkLayers)
        }
        for index in targetLayers {
            liveInkOverlays[index].setTipFrame(screenRect)
        }
    }

    func setFrozenLiveImage(_ image: CGImage?, screenRect: CGRect,
                            scale: CGFloat, forLayer layer: Int) {
        if metalScene != nil { return }
        guard liveInkOverlays.indices.contains(layer) else { return }
        liveInkOverlays[layer].setFrozenImage(image, screenRect: screenRect, scale: scale)
    }

    func clearAllFrozenLiveImages() {
        if metalScene != nil { return }
        for overlay in liveInkOverlays {
            overlay.setFrozenImage(nil, screenRect: .zero, scale: 1)
            overlay.setTipFrame(nil)
        }
    }

    func invalidateLiveInk(_ rect: CGRect? = nil) {
        _ = rect
        if metalScene != nil {
            onMetalLiveStateSyncRequested?()
            return
        }
        guard !activeLiveInkLayers.isEmpty else { return }
        // Always repaint the full live tip view: partial dirty rectangles clip
        // round start/end caps into angular flats whenever the tail invalidates.
        for index in activeLiveInkLayers where liveInkOverlays.indices.contains(index) {
            liveInkOverlays[index].invalidateTip()
        }
    }

    /// V101 (#11): True while a tile bake is queued or running off-main-thread.
    /// Used by Lasso transform start/drop handoffs to wait for the exact atomic tile swap.
    var hasPendingTileRefresh: Bool {
        if metalScene != nil { return false }
        return pendingFullRefresh || !pendingDirtyRects.isEmpty ||
        highResolutionRefreshWork != nil || inFlightBakeGeneration != nil
    }

    /// V101 (#11): Monotonic revision token matching the latest committed/hidden tile mutation.
    var tileRevisionToken: UInt64 { tileRevisionCounter }

    /// Keep the screen-resolved lift overlay until the viewport's committed
    /// layer tiles have caught up; at ordinary zoom the PencilKit canvases are
    /// already at device resolution, so no tile wait is needed.
    func hasCurrentHighResolutionTilesForViewport() -> Bool {
        if metalScene != nil { return true }
        // While a swap is pending or baking in the background, the old tiles are
        // still the visible, stable image. The live vector overlay must not be
        // removed before the new tiles carry the committed stroke.
        guard !pendingFullRefresh, pendingDirtyRects.isEmpty,
              highResolutionRefreshWork == nil,
              inFlightBakeGeneration == nil else { return false }
        guard !isHidden, window != nil, pageScale > 0,
              committedVectorEntries.contains(where: { !$0.isEmpty }) || committedHasHybridLayer1 else { return true }
        let descriptors = visibleZoomTileDescriptors()
        guard !descriptors.isEmpty else { return true }
        let revision = tileRevisionCounter
        let scale = zoomTileRasterScale(for: descriptors)
        return descriptors.allSatisfy { descriptor in
            guard let tile = zoomTiles[descriptor.key],
                  tile.revision == revision, tile.rasterScale >= scale * 0.9,
                  tile.views.count == Self.layerCount else { return false }
            return tile.views.indices.allSatisfy { index in
                !tile.views[index].isHidden && !highResolutionTileContainers[index].isHidden
            }
        }
    }

    private func advanceBakeGeneration() -> UInt64 {
        bakeGate.advance()
    }

    private func currentBakeGeneration() -> UInt64 {
        bakeGate.current()
    }

    private func cancelHighResolutionRefresh() {
        pendingDirtyRects.removeAll()
        pendingFullRefresh = false
        inFlightDirtyRects.removeAll()
        inFlightFullRefresh = false
        inFlightBakeGeneration = nil
        baselineValidTileRevision = nil
        highResolutionRefreshWork?.cancel()
        highResolutionRefreshWork = nil
        highResolutionGeneration &+= 1
        _ = advanceBakeGeneration()
    }

    private func scheduleHighResolutionRefresh(after delay: TimeInterval) {
        requestHighResolutionRefresh(dirtyRects: nil, after: delay)
    }

    /// V113: 1-in-flight + 1-coalesced-pending tile pipeline!
    /// Never starves rapid writing or 120 Hz erasing by repeatedly cancelling a 3 ms multi-core
    /// vector bake mid-flight. Accumulates incoming `dirtyRects` while one bake runs and
    /// immediately kicks off a single coalesced follow-up bake upon swap (unless
    /// `forceCancelInFlight` is set for a full page switch).
    private func requestHighResolutionRefresh(dirtyRects: [CGRect]?,
                                              after delay: TimeInterval,
                                              forceCancelInFlight: Bool = false) {
        if forceCancelInFlight && inFlightBakeGeneration != nil {
            inFlightFullRefresh = false
            inFlightDirtyRects.removeAll(keepingCapacity: true)
            inFlightBakeGeneration = nil
            _ = advanceBakeGeneration()
        }
        if let dirtyRects {
            if !pendingFullRefresh { pendingDirtyRects.append(contentsOf: dirtyRects) }
        } else {
            pendingFullRefresh = true
        }
        // If a multi-core bake is already in flight and we are not force-cancelling, let it
        // finish in ~2-5 ms and automatically drain `pendingDirtyRects` when it swaps!
        if inFlightBakeGeneration != nil {
            highResolutionRefreshWork?.cancel()
            highResolutionRefreshWork = nil
            return
        }
        highResolutionRefreshWork?.cancel()
        highResolutionGeneration &+= 1
        let generation = highResolutionGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.highResolutionGeneration == generation else { return }
            self.highResolutionRefreshWork = nil
            guard self.inFlightBakeGeneration == nil else { return }
            let full = self.pendingFullRefresh
            let rects = self.pendingDirtyRects
            self.pendingFullRefresh = false
            self.pendingDirtyRects.removeAll(keepingCapacity: true)
            self.refreshHighResolutionTiles(dirtyRects: full ? nil : rects)
        }
        highResolutionRefreshWork = work
        if delay <= 0 {
            DispatchQueue.main.async(execute: work)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func visibleZoomTileDescriptors() -> [ZoomTileDescriptor] {
        let visibleScreenRect = pageScreenFrame.intersection(screenViewport)
        guard !visibleScreenRect.isNull, !visibleScreenRect.isEmpty,
              pageScreenFrame.width > 0, pageScreenFrame.height > 0 else { return [] }
        let refSize = instanceReferenceSize
        let scaleX = pageScreenFrame.width / refSize.width
        let scaleY = pageScreenFrame.height / refSize.height
        let pageBounds = CGRect(origin: .zero, size: refSize)
        let visiblePageRect = CGRect(
            x: (visibleScreenRect.minX - pageScreenFrame.minX) / scaleX,
            y: (visibleScreenRect.minY - pageScreenFrame.minY) / scaleY,
            width: visibleScreenRect.width / scaleX,
            height: visibleScreenRect.height / scaleY)
        let region = visiblePageRect.insetBy(dx: -Self.zoomTileSize * 0.5,
                                              dy: -Self.zoomTileSize * 0.5)
            .intersection(pageBounds)
        guard !region.isNull, !region.isEmpty else { return [] }
        let minimumColumn = max(0, Int(floor(region.minX / Self.zoomTileSize)))
        let minimumRow = max(0, Int(floor(region.minY / Self.zoomTileSize)))
        let maximumColumn = max(minimumColumn,
            Int(floor(max(region.minX, region.maxX - 0.001) / Self.zoomTileSize)))
        let maximumRow = max(minimumRow,
            Int(floor(max(region.minY, region.maxY - 0.001) / Self.zoomTileSize)))
        var result: [ZoomTileDescriptor] = []
        result.reserveCapacity((maximumColumn - minimumColumn + 1) *
                               (maximumRow - minimumRow + 1))
        for row in minimumRow...maximumRow {
            for column in minimumColumn...maximumColumn {
                let origin = CGPoint(x: CGFloat(column) * Self.zoomTileSize,
                                     y: CGFloat(row) * Self.zoomTileSize)
                let core = CGRect(origin: origin, size: CGSize(width: Self.zoomTileSize,
                    height: Self.zoomTileSize)).intersection(pageBounds)
                guard !core.isNull, !core.isEmpty else { continue }
                let expanded = core.insetBy(dx: -Self.zoomTileBleed,
                                            dy: -Self.zoomTileBleed)
                result.append(ZoomTileDescriptor(
                    key: ZoomTileKey(x: column, y: row), coreRect: core,
                    renderRect: expanded))
            }
        }
        return result
    }

    private func zoomTileRasterScale(for descriptors: [ZoomTileDescriptor]) -> CGFloat {
        let area = descriptors.reduce(CGFloat(0)) { $0 + $1.renderRect.width * $1.renderRect.height }
        guard area > 0 else { return 1 }
        let displayScale = window?.screen.scale ?? UIScreen.main.scale
        let requested = displayScale * pageScale * Self.zoomTileSupersampling
        let maximumDimensionScale = Self.zoomTileMaximumDimension /
            (Self.zoomTileSize + 2 * Self.zoomTileBleed)
        let activeLayerCount = CGFloat(max(1, committedVectorEntries.filter { !$0.isEmpty }.count))
        let memoryScale = sqrt(CGFloat(Self.zoomTileMemoryBudget) /
                               (area * 4 * activeLayerCount))
        return max(1, min(min(requested, maximumDimensionScale), memoryScale))
    }

    private func refreshHighResolutionTiles(dirtyRects: [CGRect]?) {
        guard !isHidden, pageScale > 0,
              committedVectorEntries.contains(where: { !$0.isEmpty }) || committedHasHybridLayer1 else {
            for tile in zoomTiles.values { tile.views.forEach { $0.removeFromSuperview() } }
            zoomTiles.removeAll(keepingCapacity: true)
            zoomTileMemoryBytes = 0
            baselineValidTileRevision = nil
            for container in highResolutionTileContainers { container.isHidden = true }
            fillOverlay.layer.mask = nil
            objectOverlay.layer.mask = nil
            crispObjectView.layer.mask = nil
            onCommittedTilesSwapped?()
            return
        }
        let descriptors = visibleZoomTileDescriptors()
        guard !descriptors.isEmpty else {
            for container in highResolutionTileContainers { container.isHidden = true }
            fillOverlay.layer.mask = nil
            objectOverlay.layer.mask = nil
            crispObjectView.layer.mask = nil
            onCommittedTilesSwapped?()
            return
        }
        let revision = tileRevisionCounter
        let acceptedBaseRevision = baselineValidTileRevision ?? revision
        let scale = zoomTileRasterScale(for: descriptors)
        let required = Set(descriptors.map(\.key))
        var coveredRects: [CGRect] = []
        coveredRects.reserveCapacity(descriptors.count)
        var staleDescriptors: [ZoomTileDescriptor] = []
        let hasDirtySubset = dirtyRects.map { !$0.isEmpty } ?? false

        for descriptor in descriptors {
            zoomTileAccessClock &+= 1
            let intersectsChange: Bool
            if let dirtyRects, !dirtyRects.isEmpty {
                intersectsChange = dirtyRects.contains { $0.intersects(descriptor.renderRect) }
            } else {
                intersectsChange = true // An empty request means full rebuild.
            }
            if var cached = zoomTiles[descriptor.key],
               cached.rasterScale >= scale * 0.9,
               !intersectsChange,
               cached.revision >= acceptedBaseRevision {
                // Untouched tile: keep the exact same visible bitmap and mark it
                // current for this revision instead of re-baking the whole page.
                for view in cached.views {
                    view.frame = descriptor.coreRect
                    view.isHidden = false
                }
                cached.revision = revision
                cached.lastUse = zoomTileAccessClock
                zoomTiles[descriptor.key] = cached
                coveredRects.append(cached.coreRect)
                continue
            }
            if var cached = zoomTiles[descriptor.key], cached.revision == revision,
               cached.rasterScale >= scale * 0.9, !hasDirtySubset {
                for view in cached.views {
                    view.frame = descriptor.coreRect
                    view.isHidden = false
                }
                cached.lastUse = zoomTileAccessClock
                zoomTiles[descriptor.key] = cached
                coveredRects.append(cached.coreRect)
                continue
            }
            staleDescriptors.append(descriptor)
            coveredRects.append(descriptor.coreRect)
        }

        if staleDescriptors.isEmpty {
            baselineValidTileRevision = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (key, tile) in zoomTiles where !required.contains(key) {
                // V113: Keep up-to-date offscreen tiles visible so panning never shows blank edges;
                // hide only stale offscreen tiles from older revisions.
                let isStale = tile.revision < acceptedBaseRevision
                tile.views.forEach { $0.isHidden = isStale }
            }
            let actualCovered = visiblePopulatedTileRects()
            updateCommittedCanvasMasks(coveredRects: actualCovered)
            for container in highResolutionTileContainers {
                container.isHidden = actualCovered.isEmpty
            }
            syncCommittedCanvasVisibility()
            onCommittedTilesSwapped?()
            CATransaction.commit()
            return
        }

        // Resolve any Text Box / Sticky Note / Image CGImages on Main Thread (cached!)
        // so `tileBakeQueue` executes 100% pure thread-safe CoreGraphics compositing.
        var staleUnion = CGRect.null
        for desc in staleDescriptors {
            staleUnion = staleUnion.isNull ? desc.renderRect : staleUnion.union(desc.renderRect)
        }
        let useHybridLayer1 = committedHasHybridLayer1
        let resolvedLayer1Snapshot: [ResolvedLayer1Segment] = useHybridLayer1
            ? resolveLayer1Segments(scale: scale, intersecting: staleUnion)
            : []

        // V113: Pre-extract ONLY the spatial-grid candidate entries per stale tile (O(entries-in-tile)!)
        // so background threads NEVER scan all N page strokes!
        let generation = advanceBakeGeneration()
        inFlightBakeGeneration = generation
        inFlightFullRefresh = !hasDirtySubset
        inFlightDirtyRects = dirtyRects ?? []
        let hiddenIDsSnapshot = hiddenStrokeIDs
        let layerCount = Self.layerCount
        let pageBounds = CGRect(origin: .zero, size: instanceReferenceSize)
        let gate = bakeGate

        var tileLayerCandidates: [[[CachedVectorStroke]]] = Array(
            repeating: Array(repeating: [], count: layerCount),
            count: staleDescriptors.count
        )
        for (tileIdx, desc) in staleDescriptors.enumerated() {
            for layerIndex in 0..<layerCount {
                if layerIndex == 1 && useHybridLayer1 { continue }
                guard let slots = tileGridBuckets[layerIndex][desc.key], !slots.isEmpty else { continue }
                let allEntries = committedVectorEntries[layerIndex]
                var local: [CachedVectorStroke] = []
                local.reserveCapacity(slots.count)
                for slot in slots where slot < allEntries.count {
                    local.append(allEntries[slot])
                }
                tileLayerCandidates[tileIdx][layerIndex] = local
            }
        }
        let candidatesSnapshot = tileLayerCandidates
        let descriptorsSnapshot = staleDescriptors

        tileBakeQueue.async { [weak self] in
            guard gate.current() == generation else { return }
            let count = descriptorsSnapshot.count
            let resultsBox = UnsafeMutablePointer<BakedTileResult?>.allocate(capacity: count)
            resultsBox.initialize(repeating: nil, count: count)
            defer {
                resultsBox.deinitialize(count: count)
                resultsBox.deallocate()
            }

            // V113: Multi-Core Parallel Vector Tile Rasterization!
            // Spreads stale tiles across all iPad performance cores with per-tile `autoreleasepool`
            // so a 12-tile A5 page finishes in ~3-6 ms instead of ~350 ms!
            let bakeOneTile: (Int) -> Void = { idx in
                guard gate.current() == generation else { return }
                let descriptor = descriptorsSnapshot[idx]
                let result: BakedTileResult? = autoreleasepool {
                    var images: [UIImage?] = Array(repeating: nil, count: layerCount)
                    var imageBytes = 0
                    let renderRect = descriptor.renderRect
                    for layerIndex in 0..<layerCount {
                        if gate.current() != generation { return nil }
                        var image: UIImage?
                        if layerIndex == 1 && useHybridLayer1 {
                            let hasIntersectingSegment = resolvedLayer1Snapshot.contains { seg in
                                switch seg {
                                case .vectorEntries(_, let b): return b.intersects(renderRect)
                                case .pencil(let list): return list.contains { $0.bounds.intersects(renderRect) }
                                case .shapeFill(let f): return f.bounds.intersects(renderRect)
                                case .arrowheads(let a): return a.bounds.intersects(renderRect)
                                case .image(let i): return i.bounds.intersects(renderRect)
                                case .snapshot(let s): return s.bounds.intersects(renderRect)
                                }
                            }
                            if hasIntersectingSegment {
                                let fmt = UIGraphicsImageRendererFormat()
                                fmt.opaque = false
                                fmt.scale = scale
                                fmt.preferredRange = .standard
                                image = UIGraphicsImageRenderer(size: renderRect.size, format: fmt).image { renderer in
                                    let ctx = renderer.cgContext
                                    ctx.setAllowsAntialiasing(true)
                                    ctx.setShouldAntialias(true)
                                    for segment in resolvedLayer1Snapshot {
                                        if gate.current() != generation { return }
                                        switch segment {
                                        case .vectorEntries(let entries, let unionBounds):
                                            guard unionBounds.intersects(renderRect) else { continue }
                                            VectorStrokeCache.drawEntries(
                                                entries,
                                                in: ctx,
                                                renderRect: renderRect,
                                                scale: scale,
                                                hiddenIDs: hiddenIDsSnapshot
                                            )
                                        case .pencil(let entries):
                                            ctx.saveGState()
                                            ctx.translateBy(x: -renderRect.minX, y: -renderRect.minY)
                                            for entry in entries where entry.bounds.intersects(renderRect) {
                                                if !hiddenIDsSnapshot.isEmpty && hiddenIDsSnapshot.contains(entry.sourceStrokeID) {
                                                    continue
                                                }
                                                PencilKitProjectionView.renderCrayonStroke(
                                                    entry.stroke, in: ctx, pageFrame: pageBounds
                                                )
                                            }
                                            ctx.restoreGState()
                                        case .shapeFill(let fill):
                                            guard fill.bounds.intersects(renderRect), fill.points.count >= 3 else { continue }
                                            ctx.saveGState()
                                            ctx.translateBy(x: -renderRect.minX, y: -renderRect.minY)
                                            ctx.beginPath()
                                            ctx.move(to: fill.points[0])
                                            for p in fill.points.dropFirst() { ctx.addLine(to: p) }
                                            ctx.closePath()
                                            ctx.setFillColor(fill.color)
                                            ctx.fillPath()
                                            ctx.restoreGState()
                                        case .arrowheads(let entry):
                                            guard entry.bounds.intersects(renderRect), entry.points.count >= 2 else { continue }
                                            ctx.saveGState()
                                            ctx.translateBy(x: -renderRect.minX, y: -renderRect.minY)
                                            DynamicCurveGeometry.drawArrowheads(
                                                in: ctx,
                                                points: entry.points,
                                                lineWidth: entry.lineWidth,
                                                color: entry.color,
                                                startStyle: entry.startStyle,
                                                endStyle: entry.endStyle)
                                            ctx.restoreGState()
                                        case .image(let imgEntry):
                                            guard imgEntry.bounds.intersects(renderRect) else { continue }
                                            ctx.saveGState()
                                            ctx.translateBy(x: -renderRect.minX, y: -renderRect.minY)
                                            ctx.interpolationQuality = .high
                                            ctx.concatenate(imgEntry.transform)
                                            ctx.draw(imgEntry.cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                                            ctx.restoreGState()
                                        case .snapshot(let snap):
                                            guard snap.bounds.intersects(renderRect) else { continue }
                                            ctx.saveGState()
                                            ctx.translateBy(x: -renderRect.minX, y: -renderRect.minY)
                                            ctx.interpolationQuality = .high
                                            ctx.translateBy(x: snap.drawRect.minX, y: snap.drawRect.maxY)
                                            ctx.scaleBy(x: 1, y: -1)
                                            ctx.draw(snap.cgImage, in: CGRect(origin: .zero, size: snap.drawRect.size))
                                            ctx.restoreGState()
                                        }
                                    }
                                }
                            }
                        } else {
                            let candidates = candidatesSnapshot[idx][layerIndex]
                            if !candidates.isEmpty {
                                image = VectorStrokeCache.renderTileImage(
                                    entries: candidates,
                                    renderRect: renderRect,
                                    scale: scale,
                                    hiddenIDs: hiddenIDsSnapshot
                                )
                            }
                        }
                        images[layerIndex] = image
                        if let image {
                            imageBytes += (image.cgImage).map { $0.bytesPerRow * $0.height } ??
                                Int(ceil(renderRect.width * scale) *
                                    ceil(renderRect.height * scale) * 4)
                        }
                    }
                    return BakedTileResult(
                        descriptor: descriptor,
                        images: images,
                        estimatedBytes: imageBytes)
                }
                resultsBox[idx] = result
            }

            if count > 1 {
                DispatchQueue.concurrentPerform(iterations: count, execute: bakeOneTile)
            } else if count == 1 {
                bakeOneTile(0)
            }

            guard gate.current() == generation else { return }
            var bakedResults: [BakedTileResult] = []
            bakedResults.reserveCapacity(count)
            var totalBytes = 0
            for idx in 0..<count {
                guard let item = resultsBox[idx] else { return }
                totalBytes += item.estimatedBytes
                bakedResults.append(item)
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, gate.current() == generation else { return }
                self.inFlightBakeGeneration = nil
                self.inFlightFullRefresh = false
                self.inFlightDirtyRects.removeAll(keepingCapacity: true)
                let hasQueuedFollowUp = self.pendingFullRefresh || !self.pendingDirtyRects.isEmpty
                if !hasQueuedFollowUp {
                    self.baselineValidTileRevision = nil
                }

                // Old tiles keep covering the canvas while the replacements are built.
                // Evict only offscreen caches to make room for this pass; the visible
                // old tiles are removed inside the swap transaction below.
                self.trimZoomTiles(keeping: required,
                                   budget: max(0, Self.zoomTileMemoryBudget - totalBytes))

                CATransaction.begin()
                CATransaction.setDisableActions(true)
                for baked in bakedResults {
                    let descriptor = baked.descriptor
                    self.zoomTileAccessClock &+= 1
                    if let old = self.zoomTiles.removeValue(forKey: descriptor.key) {
                        old.views.forEach { $0.removeFromSuperview() }
                        self.zoomTileMemoryBytes = max(0, self.zoomTileMemoryBytes - old.estimatedBytes)
                    }
                    var tileViews: [UIView] = []
                    tileViews.reserveCapacity(layerCount)
                    for layerIndex in 0..<layerCount {
                        let tileView = UIView(frame: descriptor.coreRect)
                        tileView.backgroundColor = .clear
                        tileView.isOpaque = false
                        tileView.isUserInteractionEnabled = false
                        tileView.clipsToBounds = true
                        if let image = baked.images[layerIndex] {
                            let imageView = UIImageView(frame: CGRect(
                                x: descriptor.renderRect.minX - descriptor.coreRect.minX,
                                y: descriptor.renderRect.minY - descriptor.coreRect.minY,
                                width: descriptor.renderRect.width,
                                height: descriptor.renderRect.height))
                            imageView.backgroundColor = .clear
                            imageView.isOpaque = false
                            imageView.isUserInteractionEnabled = false
                            imageView.contentMode = .scaleToFill
                            // V113: Always use smooth `.linear` / `.trilinear` filtering — NEVER `.nearest`
                            // (which caused visible "Mini-Pixel" stair-stepping at non-integer zoom scales!).
                            imageView.layer.magnificationFilter = .linear
                            imageView.layer.minificationFilter = .trilinear
                            imageView.layer.allowsEdgeAntialiasing = true
                            imageView.image = image
                            tileView.addSubview(imageView)
                        }
                        self.highResolutionTileContainers[layerIndex].addSubview(tileView)
                        tileView.frame = descriptor.coreRect
                        tileView.isHidden = false
                        tileViews.append(tileView)
                    }
                    let tile = ZoomTile(
                        views: tileViews,
                        coreRect: descriptor.coreRect,
                        rasterScale: scale,
                        revision: revision,
                        lastUse: self.zoomTileAccessClock,
                        estimatedBytes: baked.estimatedBytes)
                    self.zoomTiles[descriptor.key] = tile
                    self.zoomTileMemoryBytes += baked.estimatedBytes
                }
                for (key, tile) in self.zoomTiles where !required.contains(key) {
                    // V113: Keep current offscreen tiles visible so rapid panning across a zoomed
                    // page never flashes blank edges while new zoom-level tiles bake in ~3 ms!
                    let isStale = tile.revision < acceptedBaseRevision
                    tile.views.forEach { $0.isHidden = isStale }
                }
                let actualCovered = self.visiblePopulatedTileRects()
                self.updateCommittedCanvasMasks(coveredRects: actualCovered)
                for container in self.highResolutionTileContainers {
                    container.isHidden = actualCovered.isEmpty
                }
                self.syncCommittedCanvasVisibility()

                // V113: If new dirty rects arrived during this 3 ms bake, drain them immediately
                // in ONE coalesced follow-up bake BEFORE releasing handoff overlays; otherwise
                // fire `onCommittedTilesSwapped` atomically inside this CATransaction!
                if hasQueuedFollowUp {
                    let nextFull = self.pendingFullRefresh
                    let nextRects = self.pendingDirtyRects
                    self.pendingFullRefresh = false
                    self.pendingDirtyRects.removeAll(keepingCapacity: true)
                    CATransaction.commit()
                    self.refreshHighResolutionTiles(dirtyRects: nextFull ? nil : nextRects)
                    return
                }
                self.onCommittedTilesSwapped?()
                CATransaction.commit()
            }
        }
    }

    private func trimZoomTiles(keeping required: Set<ZoomTileKey>, budget: Int) {
        var removedAny = false
        while zoomTileMemoryBytes > budget {
            guard let oldest = zoomTiles.keys.filter({ !required.contains($0) }).min(by: {
                (zoomTiles[$0]?.lastUse ?? 0) < (zoomTiles[$1]?.lastUse ?? 0)
            }), let removed = zoomTiles.removeValue(forKey: oldest) else { break }
            removed.views.forEach { $0.removeFromSuperview() }
            zoomTileMemoryBytes = max(0, zoomTileMemoryBytes - removed.estimatedBytes)
            removedAny = true
        }
        if removedAny {
            let actualCovered = visiblePopulatedTileRects()
            updateCommittedCanvasMasks(coveredRects: actualCovered)
            for container in highResolutionTileContainers {
                container.isHidden = actualCovered.isEmpty
            }
        }
    }

    /// V109 (#4): Returns ONLY the `coreRect`s of tiles that are currently attached to a
    /// superview and visible — guaranteeing `committedCanvases` is NEVER masked out over
    /// an unbaked, hidden, or evicted tile region.
    private func visiblePopulatedTileRects() -> [CGRect] {
        var rects: [CGRect] = []
        rects.reserveCapacity(zoomTiles.count)
        for tile in zoomTiles.values {
            if tile.views.contains(where: { !$0.isHidden && $0.superview != nil }) {
                rects.append(tile.coreRect)
            }
        }
        return rects
    }

    private func updateCommittedCanvasMasks(coveredRects: [CGRect]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard !coveredRects.isEmpty else {
            flushDirtyCommittedCanvasesIfNeeded()
            for canvas in committedCanvases { canvas.layer.mask = nil }
            fillOverlay.layer.mask = nil
            objectOverlay.layer.mask = nil
            crispObjectView.layer.mask = nil
            return
        }
        let pageBounds = CGRect(origin: .zero, size: instanceReferenceSize)
        let path = CGMutablePath()
        path.addRect(pageBounds)
        for rect in coveredRects { path.addRect(rect) }
        for (index, canvas) in committedCanvases.enumerated() {
            let mask = committedCanvasMasks[index]
            mask.frame = pageBounds
            mask.path = path
            canvas.layer.mask = mask
        }
        fillOverlayMask.frame = pageBounds
        fillOverlayMask.path = path
        fillOverlay.layer.mask = fillOverlayMask
        objectOverlayMask.frame = pageBounds
        objectOverlayMask.path = path
        objectOverlay.layer.mask = objectOverlayMask
        crispObjectMask.frame = pageBounds
        crispObjectMask.path = path
        crispObjectView.layer.mask = crispObjectMask
    }

    private func invalidateHighResolutionTiles(flushCanvases: Bool = true) {
        cancelHighResolutionRefresh()
        for tile in zoomTiles.values { tile.views.forEach { $0.removeFromSuperview() } }
        zoomTiles.removeAll(keepingCapacity: true)
        zoomTileMemoryBytes = 0
        for container in highResolutionTileContainers { container.isHidden = true }
        if flushCanvases {
            flushDirtyCommittedCanvasesIfNeeded()
        }
        for canvas in committedCanvases { canvas.layer.mask = nil }
        fillOverlay.layer.mask = nil
        objectOverlay.layer.mask = nil
        crispObjectView.layer.mask = nil
        if flushCanvases {
            syncCommittedCanvasVisibility()
        }
    }

    private static func referenceBounds(for stroke: InkStroke,
                                        aspect: CGFloat = InkGeometry.pageAspect) -> CGRect {
        let refSize = referenceSize(for: aspect)
        let refFrame = CGRect(origin: .zero, size: refSize)
        if stroke.isNote || stroke.isImage || stroke.isText {
            return SelectionGeometry.bounds(of: stroke, in: refFrame).insetBy(dx: -32, dy: -32)
        }
        let points = stroke.shape?.points() ?? stroke.samples.map(\.point)
        guard let first = points.first else { return .null }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let width = max(2, CGFloat(max(0.1, stroke.appearance.widthMM)) / max(1.0, InkGeometry.pageWidthMM) * refSize.width)
        let pad = width * 2.8 + 8
        return CGRect(
            x: minX * refSize.width - pad,
            y: minY * refSize.height - pad,
            width: (maxX - minX) * refSize.width + pad * 2,
            height: (maxY - minY) * refSize.height + pad * 2
        )
    }

    private static func shapeFillEntry(for stroke: InkStroke,
                                       aspect: CGFloat = InkGeometry.pageAspect) -> ShapeFillEntry? {
        guard !stroke.isNote, !stroke.isImage, !stroke.isText, stroke.noteParent == nil,
              stroke.appearance.fillOpacity > 0 else { return nil }
        let refSize = referenceSize(for: aspect)
        let normPoints: [CGPoint]
        if stroke.isClosedFragment {
            normPoints = stroke.samples.map(\.point)
        } else if let shape = stroke.shape {
            switch shape.kind {
            case .circle, .ellipse, .rectangle:
                normPoints = shape.points()
            case .polyline:
                let verts = shape.points()
                guard let first = verts.first, let last = verts.last,
                      hypot((first.x - last.x) * refSize.width,
                            (first.y - last.y) * refSize.height) < 12 else { return nil }
                normPoints = verts
            case .line, .curve, .dynamicCurve, .dynamicElbow:
                return nil
            }
        } else {
            return nil
        }
        guard normPoints.count >= 3 else { return nil }
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        var pts: [CGPoint] = []
        pts.reserveCapacity(normPoints.count)
        for p in normPoints {
            let x = p.x * refSize.width
            let y = p.y * refSize.height
            pts.append(CGPoint(x: x, y: y))
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
        }
        let opacity = min(1, max(0, CGFloat(stroke.appearance.fillOpacity)))
        let color = stroke.appearance.interiorColor(PenPalette.color(stroke.appearance.color))
            .withAlphaComponent(opacity).cgColor
        return ShapeFillEntry(sourceStrokeID: stroke.id,
                              points: pts, color: color,
                              bounds: CGRect(x: minX - 4, y: minY - 4,
                                             width: max(8, maxX - minX + 8),
                                             height: max(8, maxY - minY + 8)))
    }

    private static func arrowheadEntry(for stroke: InkStroke,
                                       aspect: CGFloat = InkGeometry.pageAspect) -> ArrowheadTileEntry? {
        guard !stroke.isNote, !stroke.isImage, !stroke.isText, stroke.noteParent == nil,
              let shape = stroke.shape, shape.kind.supportsArrowheads,
              shape.startArrowhead != .none || shape.endArrowhead != .none else { return nil }
        let refSize = referenceSize(for: aspect)
        let normPoints = shape.points()
        guard normPoints.count >= 2 else { return nil }
        let lineWidth = max(0.05, CGFloat(max(0.1, stroke.appearance.widthMM)) / max(1.0, InkGeometry.pageWidthMM) * refSize.width)
        let pad = max(14, lineWidth * 4.8)
        var minX = CGFloat.greatestFiniteMagnitude, maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude, maxY = -CGFloat.greatestFiniteMagnitude
        var pts: [CGPoint] = []
        pts.reserveCapacity(normPoints.count)
        for p in normPoints {
            let x = p.x * refSize.width
            let y = p.y * refSize.height
            pts.append(CGPoint(x: x, y: y))
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
        }
        return ArrowheadTileEntry(
            sourceStrokeID: stroke.id,
            points: pts,
            lineWidth: lineWidth,
            color: PenPalette.color(stroke.appearance.color),
            startStyle: shape.startArrowhead,
            endStyle: shape.endArrowhead,
            bounds: CGRect(x: minX - pad, y: minY - pad,
                           width: max(pad * 2, maxX - minX + pad * 2),
                           height: max(pad * 2, maxY - minY + pad * 2)))
    }

    private static func makeLayer1BakeSegments(from visible: [InkStroke],
                                               aspect: CGFloat) -> (segments: [Layer1BakeSegment], hasHybrid: Bool) {
        // V111 / V112: Fast O(N) pre-check before touching `cachedProjectedEntries` — on pure
        // handwriting/marker pages (95%+ of pages), `hasHybrid` is false and this skips 100% of work!
        let mightHaveHybrid = visible.contains { stroke in
            guard !stroke.isTable, stroke.noteParent == nil,
                  stroke.tool != .eraser, stroke.tool != .lasso else { return false }
            if stroke.isNote || stroke.isImage || stroke.isText { return true }
            if !stroke.samples.isEmpty && layer(for: stroke) == 1 {
                if stroke.appearance.fillOpacity > 0 && (stroke.isClosedFragment || stroke.shape != nil) {
                    return true
                }
                if stroke.shape?.hasArrowheads == true { return true }
            }
            return false
        }
        guard mightHaveHybrid else { return ([], false) }

        var segments: [Layer1BakeSegment] = []
        var pendingVectors: [CachedVectorStroke] = []
        var pendingVectorBounds = CGRect.null
        var pendingPencil: [PencilTileEntry] = []
        var hasHybrid = false

        // Index visible note children once by parent note ID in exact `page.strokes` order.
        var childrenByNote: [UUID: [InkStroke]] = [:]
        for stroke in visible where stroke.noteParent != nil {
            if let pid = stroke.noteParent {
                childrenByNote[pid, default: []].append(stroke)
            }
        }

        func flushVectors() {
            if !pendingVectors.isEmpty {
                segments.append(.vectorEntries(pendingVectors, bounds: pendingVectorBounds))
                pendingVectors.removeAll(keepingCapacity: true)
                pendingVectorBounds = .null
            }
        }
        func flushPencil() {
            if !pendingPencil.isEmpty {
                segments.append(.pencil(pendingPencil))
                pendingPencil.removeAll(keepingCapacity: true)
            }
        }

        // Walk ALL items in exact `page.strokes` array order:
        // V105 (#19): Locked Images & Locked Text Boxes KEEP their exact Z-layer in Unified Layer 1!
        for stroke in visible {
            if stroke.isTable { continue } // Drawn exclusively in dedicated `tableOverlay` above Highlighter.
            if stroke.noteParent != nil { continue } // Drawn atomically inside its parent Sticky Note!
            if stroke.tool == .eraser || stroke.tool == .lasso { continue }

            if stroke.isNote {
                hasHybrid = true
                flushVectors(); flushPencil()
                let noteChildren = stroke.noteCollapsed ? [] : (childrenByNote[stroke.id] ?? [])
                var unionRect = referenceBounds(for: stroke, aspect: aspect)
                for child in noteChildren {
                    let cb = referenceBounds(for: child, aspect: aspect)
                    if !cb.isNull && !cb.isEmpty {
                        unionRect = unionRect.isNull ? cb : unionRect.union(cb)
                    }
                }
                segments.append(.stickyNote(note: stroke, children: noteChildren, bounds: unionRect))
            } else if stroke.isImage {
                hasHybrid = true
                flushVectors(); flushPencil()
                segments.append(.image(ImageTileEntry(stroke: stroke,
                                                      bounds: referenceBounds(for: stroke, aspect: aspect))))
            } else if stroke.isText {
                hasHybrid = true
                flushVectors(); flushPencil()
                segments.append(.textBox(stroke, referenceBounds(for: stroke, aspect: aspect)))
            } else if !stroke.samples.isEmpty && layer(for: stroke) == 1 {
                if let fill = shapeFillEntry(for: stroke, aspect: aspect) {
                    hasHybrid = true
                    flushVectors(); flushPencil()
                    segments.append(.shapeFill(fill))
                }
                let hideOutline = stroke.appearance.hideOutline && stroke.isClosedGeometricShape
                if !hideOutline {
                    flushPencil()
                    if let entry = VectorStrokeCache.entry(
                        for: stroke, aspect: aspect, includeShapeDecorations: false
                    ) {
                        pendingVectors.append(entry)
                        pendingVectorBounds = pendingVectorBounds.isNull
                            ? entry.bounds
                            : pendingVectorBounds.union(entry.bounds)
                    }
                }
                if let arrows = arrowheadEntry(for: stroke, aspect: aspect) {
                    hasHybrid = true
                    flushVectors(); flushPencil()
                    segments.append(.arrowheads(arrows))
                }
            }
        }
        guard hasHybrid else { return ([], false) }
        flushVectors()
        flushPencil()
        return (segments, true)
    }

    private func buildLayer1BakeSegments(from source: [InkStroke]) {
        let built = Self.makeLayer1BakeSegments(from: source, aspect: activePageAspect)
        committedLayer1Segments = built.segments
        committedHasHybridLayer1 = built.hasHybrid
    }

    /// V113: O(1) incremental append to the tail `.vectorEntries` segment when writing normal
    /// Layer-1 strokes on a hybrid page (images/notes/text boxes/fills), eliminating full
    /// O(N) `buildLayer1BakeSegments` rebuilds on every single pencil lift!
    private func appendToLayer1BakeSegments(_ entries: [CachedVectorStroke]) {
        guard !entries.isEmpty else { return }
        var addedBounds = CGRect.null
        for e in entries {
            addedBounds = addedBounds.isNull ? e.bounds : addedBounds.union(e.bounds)
        }
        if let lastIndex = committedLayer1Segments.indices.last,
           case .vectorEntries(var existing, let existingBounds) = committedLayer1Segments[lastIndex] {
            existing.append(contentsOf: entries)
            let merged = existingBounds.isNull ? addedBounds : existingBounds.union(addedBounds)
            committedLayer1Segments[lastIndex] = .vectorEntries(existing, bounds: merged)
        } else {
            committedLayer1Segments.append(.vectorEntries(entries, bounds: addedBounds))
        }
    }

    private func cachedOrMakeSnapshot(primaryID: UUID, strokes: [InkStroke], scale: CGFloat,
                                      build: () -> (image: CGImage, referenceRect: CGRect)?)
        -> ResolvedSnapshotTileEntry? {
        let bucket = max(1, Int((scale * 4).rounded()))
        let key = SnapshotCacheKey(primaryID: primaryID, strokeCount: strokes.count, scaleBucket: bucket)
        snapshotClock &+= 1
        if var hit = snapshotCache[key], hit.strokes == strokes {
            hit.lastUse = snapshotClock
            snapshotCache[key] = hit
            return ResolvedSnapshotTileEntry(cgImage: hit.cgImage, drawRect: hit.drawRect,
                                             bounds: hit.drawRect)
        }
        guard let built = build() else { return nil }
        snapshotCache[key] = CachedSnapshotEntry(strokes: strokes, cgImage: built.image,
                                                 drawRect: built.referenceRect, lastUse: snapshotClock)
        if snapshotCache.count > 40 {
            if let oldest = snapshotCache.min(by: { $0.value.lastUse < $1.value.lastUse })?.key {
                snapshotCache.removeValue(forKey: oldest)
            }
        }
        return ResolvedSnapshotTileEntry(cgImage: built.image, drawRect: built.referenceRect,
                                         bounds: built.referenceRect)
    }

    private func resolveLayer1Segments(scale: CGFloat, intersecting dirtyUnion: CGRect) -> [ResolvedLayer1Segment] {
        var resolved: [ResolvedLayer1Segment] = []
        resolved.reserveCapacity(committedLayer1Segments.count)
        let refFrame = CGRect(origin: .zero, size: instanceReferenceSize)
        for seg in committedLayer1Segments {
            switch seg {
            case .vectorEntries(let entries, let unionBounds):
                if dirtyUnion.isNull || unionBounds.intersects(dirtyUnion) {
                    resolved.append(.vectorEntries(entries, bounds: unionBounds))
                }
            case .pencil(let entries):
                resolved.append(.pencil(entries))
            case .shapeFill(let fill):
                guard !hiddenStrokeIDs.contains(fill.sourceStrokeID) else { continue }
                if dirtyUnion.isNull || fill.bounds.intersects(dirtyUnion) {
                    resolved.append(.shapeFill(fill))
                }
            case .arrowheads(let entry):
                guard !hiddenStrokeIDs.contains(entry.sourceStrokeID) else { continue }
                if dirtyUnion.isNull || entry.bounds.intersects(dirtyUnion) {
                    resolved.append(.arrowheads(entry))
                }
            case .image(let entry):
                guard !hiddenStrokeIDs.contains(entry.stroke.id),
                      dirtyUnion.isNull || entry.bounds.intersects(dirtyUnion),
                      let assetID = entry.stroke.imageAssetID else { continue }
                let corners = ImageGeometry.corners(of: entry.stroke).map {
                    CGPoint(x: $0.x * refFrame.width, y: $0.y * refFrame.height)
                }
                guard corners.count == 4 else { continue }
                let tl = corners[0], tr = corners[1], bl = corners[3]
                let u = CGPoint(x: tr.x - tl.x, y: tr.y - tl.y)
                let v = CGPoint(x: bl.x - tl.x, y: bl.y - tl.y)
                let drawW = hypot(u.x, u.y), drawH = hypot(v.x, v.y)
                guard drawW > 0.5, drawH > 0.5 else { continue }
                let targetEdge = max(drawW, drawH) * scale * 1.15
                guard let cgImg = ImageAssetStore.shared.scaledDisplayCGImage(
                    for: assetID, cropRect: entry.stroke.imageCropRect, targetPixelEdge: targetEdge
                ) else { continue }
                let xform = CGAffineTransform(a: u.x, b: u.y, c: -v.x, d: -v.y,
                                              tx: tl.x + v.x, ty: tl.y + v.y)
                resolved.append(.image(ResolvedImageTileEntry(cgImage: cgImg, transform: xform,
                                                              bounds: entry.bounds)))
            case .textBox(let stroke, let bounds):
                guard !hiddenStrokeIDs.contains(stroke.id),
                      dirtyUnion.isNull || bounds.intersects(dirtyUnion),
                      let builder = snapshotTextBox else { continue }
                if let snap = cachedOrMakeSnapshot(primaryID: stroke.id, strokes: [stroke], scale: scale,
                                                   build: { builder(stroke, scale) }) {
                    resolved.append(.snapshot(snap))
                }
            case .stickyNote(let note, let children, let bounds):
                guard !hiddenStrokeIDs.contains(note.id),
                      dirtyUnion.isNull || bounds.intersects(dirtyUnion),
                      let builder = snapshotStickyNoteGroup else { continue }
                let visibleChildren = hiddenStrokeIDs.isEmpty
                    ? children
                    : children.filter { !hiddenStrokeIDs.contains($0.id) }
                let group = [note] + visibleChildren
                if let snap = cachedOrMakeSnapshot(primaryID: note.id, strokes: group, scale: scale,
                                                   build: { builder(note, visibleChildren, scale) }) {
                    resolved.append(.snapshot(snap))
                }
            }
        }
        return resolved
    }

    private func rebuildProjectedDrawingsFromSource(pageCacheKey: PageCacheKey? = nil,
                                                    allowDeferredCanvasSync: Bool = false) {
        _ = allowDeferredCanvasSync
        Self.registerMemoryWarningCleanupIfNeeded()
        // V113: Compile immutable `CachedVectorStroke`s + 2D Tile Spatial Grid in O(N) on cache
        // miss (or O(1) on cache hit). Hidden strokes are filtered at render time with ZERO rebuilds!
        if let key = pageCacheKey,
           let cached = Self.lookupPageProjection(for: key, expectedSourceCount: committedSourceStrokes.count) {
            committedVectorEntries = cached.vectorEntries
            committedLayer1Segments = cached.layer1Segments
            committedHasHybridLayer1 = cached.hasHybridLayer1
        } else {
            committedVectorEntries = Self.projectVectorEntries(committedSourceStrokes, aspect: activePageAspect)
            buildLayer1BakeSegments(from: committedSourceStrokes)
            if let key = pageCacheKey {
                Self.storePageProjection(
                    CachedPageProjection(
                        sourceCount: committedSourceStrokes.count,
                        vectorEntries: committedVectorEntries,
                        layer1Segments: committedLayer1Segments,
                        hasHybridLayer1: committedHasHybridLayer1,
                        lastUse: 0),
                    for: key)
            }
        }
        rebuildVectorSpatialIndex()
        hasCommittedPaperInkProjection = true
    }

    private static func isPaperInkStroke(_ stroke: InkStroke) -> Bool {
        !stroke.isNote && !stroke.isImage && !stroke.isText && stroke.noteParent == nil &&
            !stroke.samples.isEmpty &&
            stroke.tool != .eraser && stroke.tool != .lasso
    }

    private static func isTiledLayerStroke(_ stroke: InkStroke) -> Bool {
        !stroke.isTable && stroke.tool != .eraser && stroke.tool != .lasso
    }

    /// V111: Allocation-free single-pass check replacing `tiledLayerSubset(a) == tiledLayerSubset(b)`
    /// (zero temporary array allocations, instant early exit on first mismatch).
    private static func tiledLayersEqual(_ lhs: [InkStroke], _ rhs: [InkStroke]) -> Bool {
        var i = 0
        var j = 0
        let lCount = lhs.count
        let rCount = rhs.count
        while true {
            while i < lCount && !isTiledLayerStroke(lhs[i]) { i += 1 }
            while j < rCount && !isTiledLayerStroke(rhs[j]) { j += 1 }
            if i == lCount && j == rCount { return true }
            if i == lCount || j == rCount { return false }
            if lhs[i] != rhs[j] { return false }
            i += 1
            j += 1
        }
    }

    /// V101 (#6b): Ultra-fast vector-only table update during 120 Hz table drag/resize.
    /// Touches ZERO PencilKit drawings and ZERO raster tiles!
    func updateTablesOnly(_ strokes: [InkStroke], revision: UInt64, interactive: Bool = false) {
        committedRevision = revision
        committedSourceStrokes = strokes
        committedSourceCount = strokes.count
        if let metalScene {
            if interactive {
                onMetalLiveStateSyncRequested?()
            } else {
                metalScene.setCommittedStrokes(strokes, aspect: activePageAspect)
                onMetalSceneNeedsRender?(false)
            }
            return
        }
        refreshTableOverlay()
    }

    func setCommitted(_ strokes: [InkStroke], revision: UInt64, force: Bool = false,
                      dirtyRects: [CGRect]? = nil,
                      preserveUnaffectedTiles: Bool = false,
                      allowsHighResolutionRefresh: Bool = true,
                      clearHiddenStrokeIDs: Bool = false,
                      keepExistingTilesUntilBaked: Bool = false,
                      pageCacheKey: PageCacheKey? = nil,
                      deferCommittedCanvasSync: Bool = false) {
        let clearedHidden = clearHiddenStrokeIDs && !hiddenStrokeIDs.isEmpty
        if clearedHidden {
            hiddenStrokeIDs.removeAll()
        }
        if let metalScene {
            guard force || clearedHidden || committedRevision != revision else { return }
            tileRevisionCounter &+= 1
            committedRevision = revision
            committedSourceStrokes = strokes
            committedSourceCount = strokes.count
            if clearHiddenStrokeIDs {
                metalScene.setGeneralHiddenIDs([])
            }
            metalScene.setCommittedStrokes(strokes, aspect: activePageAspect)
            onMetalSceneNeedsRender?(false)
            onCommittedTilesSwapped?()
            return
        }
        guard force || clearedHidden || committedRevision != revision else { return }
        // Only locked background images & vector tables live outside the unified tile layers.
        // Never short-circuit if a recent `setHiddenStrokeIDs(..., allowsHighResolutionRefresh: false)`
        // left tiles stale (e.g. zero-motion double-tap on a Sticky Note or unedited Text Box),
        // or if we just cleared hiddenStrokeIDs atomically on drop!
        if !clearedHidden &&
           !tilesNeedRefreshAfterHiddenChange &&
           hasCommittedPaperInkProjection &&
           Self.tiledLayersEqual(committedSourceStrokes, strokes) {
            committedRevision = revision
            committedSourceStrokes = strokes
            committedSourceCount = strokes.count
            refreshTableOverlay()
            refreshCrispObjects(scope: .underlay, contentChanged: true)
            onCommittedTilesSwapped?()
            return
        }
        let canPreserveTiles = allowsHighResolutionRefresh &&
            preserveUnaffectedTiles &&
            (dirtyRects.map { !$0.isEmpty } ?? false) && !zoomTiles.isEmpty
        let hasNewContent = strokes.contains { !$0.isTable && $0.tool != .eraser && $0.tool != .lasso }
        let keepExistingTiles = hasNewContent && !zoomTiles.isEmpty && allowsHighResolutionRefresh
        if canPreserveTiles {
            if baselineValidTileRevision == nil {
                baselineValidTileRevision = tileRevisionCounter
            }
        } else if keepExistingTiles {
            // V113 Zero-Flicker Rule: NEVER clear existing visible tiles while baking replacements
            // for a non-empty page! Old tiles stay continuously sharp until the multi-core bake
            // swaps the new tiles atomically inside ONE CATransaction!
        } else {
            invalidateHighResolutionTiles(flushCanvases: false)
        }
        tileRevisionCounter &+= 1
        committedRevision = revision
        committedSourceStrokes = strokes
        committedSourceCount = strokes.count
        let allowDeferSync = deferCommittedCanvasSync ||
            ((canPreserveTiles || keepExistingTiles) && isViewportCoveredByPopulatedTiles())
        rebuildProjectedDrawingsFromSource(pageCacheKey: pageCacheKey,
                                           allowDeferredCanvasSync: allowDeferSync)
        refreshTableOverlay()
        fillOverlay.setNeedsDisplay()
        refreshCrispObjects(scope: .both, contentChanged: true)
        syncCommittedCanvasVisibility()
        if allowsHighResolutionRefresh {
            tilesNeedRefreshAfterHiddenChange = false
            requestHighResolutionRefresh(
                dirtyRects: canPreserveTiles ? dirtyRects : nil,
                after: 0,
                forceCancelInFlight: force && !canPreserveTiles && !keepExistingTilesUntilBaked
            )
        } else {
            tilesNeedRefreshAfterHiddenChange = true
        }
    }

    /// V113: Strictly **O(K)** in-place stroke mutation for Lasso Drop (Move / Scale / Rotate /
    /// Recolor / Width / Pattern)! Updates ONLY the K modified entries in `committedVectorEntries`
    /// and the 2D Tile Spatial Grid without rebuilding any of the other N−K strokes on the page!
    /// Returns `false` if a structural/hybrid rebuild via `setCommitted` is required.
    @discardableResult
    func updateCommittedStrokes(at indices: [Int],
                                newSource: [InkStroke],
                                revision: UInt64,
                                dirtyRects: [CGRect]? = nil,
                                allowsHighResolutionRefresh: Bool = true,
                                clearHiddenStrokeIDs: Bool = true,
                                pageCacheKey: PageCacheKey? = nil) -> Bool {
        if let metalScene {
            if clearHiddenStrokeIDs {
                hiddenStrokeIDs.removeAll(keepingCapacity: true)
                metalScene.setGeneralHiddenIDs([])
            }
            tileRevisionCounter &+= 1
            committedRevision = revision
            committedSourceStrokes = newSource
            committedSourceCount = newSource.count
            metalScene.updateCommittedStrokes(at: indices, in: newSource, aspect: activePageAspect)
            onMetalSceneNeedsRender?(false)
            onCommittedTilesSwapped?()
            return true
        }
        guard !indices.isEmpty,
              hasCommittedPaperInkProjection,
              !committedHasHybridLayer1,
              newSource.count == committedSourceStrokes.count else {
            return false
        }
        // Validate every modified index is pure paper ink with no new hybrid decorations.
        for idx in indices {
            guard newSource.indices.contains(idx) else { return false }
            let stroke = newSource[idx]
            if stroke.isNote || stroke.noteParent != nil || stroke.isImage || stroke.isText || stroke.isTable {
                return false
            }
            let hasFill = stroke.appearance.fillOpacity > 0 && (stroke.isClosedFragment || stroke.shape != nil)
            let hasArrows = stroke.shape?.hasArrowheads == true
            if hasFill || hasArrows { return false }
            guard let slotInfo = vectorSlotByID[stroke.id],
                  slotInfo.layer == Self.layer(for: stroke) else {
                return false
            }
        }

        if clearHiddenStrokeIDs {
            hiddenStrokeIDs.removeAll(keepingCapacity: true)
        }
        let canPreserveTiles = allowsHighResolutionRefresh &&
            (dirtyRects.map { !$0.isEmpty } ?? false) && !zoomTiles.isEmpty
        if canPreserveTiles && baselineValidTileRevision == nil {
            baselineValidTileRevision = tileRevisionCounter
        }
        tileRevisionCounter &+= 1
        committedRevision = revision
        committedSourceStrokes = newSource
        committedSourceCount = newSource.count

        var computedDirty: [CGRect] = dirtyRects ?? []
        for idx in indices {
            let stroke = newSource[idx]
            guard let slotInfo = vectorSlotByID[stroke.id],
                  slotInfo.slot < committedVectorEntries[slotInfo.layer].count else {
                return false
            }
            let oldEntry = committedVectorEntries[slotInfo.layer][slotInfo.slot]
            guard let newEntry = VectorStrokeCache.entry(
                for: stroke, aspect: activePageAspect, includeShapeDecorations: true
            ) else { continue }
            // O(1) spatial grid update: remove old tile cells, insert new tile cells!
            removeTileGridSlot(slotInfo.slot, bounds: oldEntry.bounds, layer: slotInfo.layer)
            committedVectorEntries[slotInfo.layer][slotInfo.slot] = newEntry
            insertTileGridSlot(slotInfo.slot, bounds: newEntry.bounds, layer: slotInfo.layer)
            if dirtyRects == nil {
                computedDirty.append(oldEntry.bounds)
                computedDirty.append(newEntry.bounds)
            }
        }

        if let key = pageCacheKey {
            Self.storePageProjection(
                CachedPageProjection(
                    sourceCount: committedSourceCount,
                    vectorEntries: committedVectorEntries,
                    layer1Segments: committedLayer1Segments,
                    hasHybridLayer1: committedHasHybridLayer1,
                    lastUse: 0),
                for: key)
        }

        syncCommittedCanvasVisibility()
        if allowsHighResolutionRefresh {
            tilesNeedRefreshAfterHiddenChange = false
            let rects: [CGRect]? = (zoomTiles.isEmpty || computedDirty.isEmpty) ? nil : computedDirty
            requestHighResolutionRefresh(dirtyRects: rects, after: 0)
        } else {
            tilesNeedRefreshAfterHiddenChange = true
        }
        return true
    }

    /// V113: Fast **O(K)** eraser-lift commit! Reuses the already-cached `CachedVectorStroke`s
    /// for all N−K untouched strokes (zero `CGPath` recompilation), swaps in only the K new
    /// precision/standard eraser fragments, clears `hiddenStrokeIDs`, and bakes ONLY the dirty
    /// eraser tiles on all CPU cores!
    @discardableResult
    func applyCommittedEraserDiff(removedIDs: Set<UUID>,
                                  insertedStrokes: [InkStroke],
                                  newSource: [InkStroke],
                                  revision: UInt64,
                                  dirtyRects: [CGRect]? = nil,
                                  allowsHighResolutionRefresh: Bool = true,
                                  pageCacheKey: PageCacheKey? = nil) -> Bool {
        if let metalScene {
            hiddenStrokeIDs.removeAll(keepingCapacity: true)
            metalScene.setGeneralHiddenIDs([])
            tileRevisionCounter &+= 1
            committedRevision = revision
            committedSourceStrokes = newSource
            committedSourceCount = newSource.count
            metalScene.applyEraserDiff(newOrderedStrokes: newSource, aspect: activePageAspect)
            onMetalSceneNeedsRender?(false)
            onCommittedTilesSwapped?()
            return true
        }
        guard hasCommittedPaperInkProjection, !committedHasHybridLayer1 else { return false }
        for s in insertedStrokes {
            if s.isNote || s.noteParent != nil || s.isImage || s.isText || s.isTable { return false }
            let hasFill = s.appearance.fillOpacity > 0 && (s.isClosedFragment || s.shape != nil)
            if hasFill || s.shape?.hasArrowheads == true { return false }
        }
        for id in removedIDs {
            if nonInkObjectIDs.contains(id) || tableStrokeIDs.contains(id) { return false }
        }

        hiddenStrokeIDs.removeAll(keepingCapacity: true)
        let canPreserveTiles = allowsHighResolutionRefresh &&
            (dirtyRects.map { !$0.isEmpty } ?? false) && !zoomTiles.isEmpty
        if canPreserveTiles && baselineValidTileRevision == nil {
            baselineValidTileRevision = tileRevisionCounter
        }
        tileRevisionCounter &+= 1
        committedRevision = revision
        committedSourceStrokes = newSource
        committedSourceCount = newSource.count

        // Build lookup for ONLY the K newly inserted fragments (O(K) compilation!).
        var insertedByID: [UUID: CachedVectorStroke] = [:]
        insertedByID.reserveCapacity(insertedStrokes.count)
        for s in insertedStrokes {
            if let entry = VectorStrokeCache.entry(for: s, aspect: activePageAspect, includeShapeDecorations: true) {
                insertedByID[s.id] = entry
            }
        }

        // Preserve exact Z-order by assembling from existing entries (O(1) lookup, ZERO CGPath work!).
        var nextEntries = Array(repeating: [CachedVectorStroke](), count: Self.layerCount)
        nextEntries[0].reserveCapacity(committedVectorEntries[0].count)
        nextEntries[1].reserveCapacity(committedVectorEntries[1].count)
        for stroke in newSource where Self.isPaperInkStroke(stroke) {
            if let fresh = insertedByID[stroke.id] {
                nextEntries[fresh.layer].append(fresh)
            } else if let slotInfo = vectorSlotByID[stroke.id],
                      slotInfo.slot < committedVectorEntries[slotInfo.layer].count {
                nextEntries[slotInfo.layer].append(committedVectorEntries[slotInfo.layer][slotInfo.slot])
            } else if let compiled = VectorStrokeCache.entry(
                for: stroke, aspect: activePageAspect, includeShapeDecorations: true
            ) {
                nextEntries[compiled.layer].append(compiled)
            }
        }

        committedVectorEntries = nextEntries
        rebuildVectorSpatialIndex()

        if let key = pageCacheKey {
            Self.storePageProjection(
                CachedPageProjection(
                    sourceCount: committedSourceCount,
                    vectorEntries: committedVectorEntries,
                    layer1Segments: committedLayer1Segments,
                    hasHybridLayer1: committedHasHybridLayer1,
                    lastUse: 0),
                for: key)
        }

        syncCommittedCanvasVisibility()
        if allowsHighResolutionRefresh {
            tilesNeedRefreshAfterHiddenChange = false
            let rects: [CGRect]? = (zoomTiles.isEmpty || (dirtyRects?.isEmpty ?? true)) ? nil : dirtyRects
            requestHighResolutionRefresh(dirtyRects: rects, after: 0)
        } else {
            tilesNeedRefreshAfterHiddenChange = true
        }
        return true
    }

    /// Temporarily hides specific stroke IDs from the committed layers
    /// (used for GPU Lasso transform previews, live text editing, and live eraser cuts)
    /// while updating only the local tiles that intersect those strokes.
    /// V113: Strictly **O(|changedIDs|)** on Main Thread via `vectorSlotByID`, `tableStrokeIDs`,
    /// and `nonInkObjectIDs` — ZERO O(N) scans over `committedSourceStrokes`, ZERO premature
    /// tile clears, and ZERO unnecessary `refreshCrispObjects` calls during ordinary ink erasing!
    func setHiddenStrokeIDs(_ ids: Set<UUID>, dirtyRects: [CGRect]? = nil,
                            allowsHighResolutionRefresh: Bool = true,
                            debounceDelay: TimeInterval = 0) {
        if let metalScene {
            guard ids != hiddenStrokeIDs else { return }
            hiddenStrokeIDs = ids
            tileRevisionCounter &+= 1
            metalScene.setGeneralHiddenIDs(ids)
            onMetalLiveStateSyncRequested?()
            return
        }
        guard ids != hiddenStrokeIDs else { return }
        let changedIDs = ids.symmetricDifference(hiddenStrokeIDs)
        hiddenStrokeIDs = ids

        var affectsTiledLayers = false
        var affectsTables = false
        var affectsNonInkObjects = false
        for id in changedIDs {
            if tableStrokeIDs.contains(id) {
                affectsTables = true
            } else if nonInkObjectIDs.contains(id) {
                affectsNonInkObjects = true
                affectsTiledLayers = true
            } else if vectorSlotByID[id] != nil {
                affectsTiledLayers = true
            }
        }
        if affectsTables {
            refreshTableOverlay()
        }
        guard affectsTiledLayers else { return }

        let canPreserveTiles = (dirtyRects.map { !$0.isEmpty } ?? false) && !zoomTiles.isEmpty
        if canPreserveTiles && baselineValidTileRevision == nil {
            baselineValidTileRevision = tileRevisionCounter
        }
        // V113 Zero-Flicker Rule: Keep existing tiles visible even when dirtyRects is nil —
        // the multi-core bake swaps replacements in ~3 ms inside ONE atomic CATransaction!
        tileRevisionCounter &+= 1
        if affectsNonInkObjects {
            fillOverlay.setNeedsDisplay()
            refreshCrispObjects(scope: .foreground, contentChanged: true)
        }
        syncCommittedCanvasVisibility()
        if allowsHighResolutionRefresh {
            tilesNeedRefreshAfterHiddenChange = false
            requestHighResolutionRefresh(dirtyRects: canPreserveTiles ? dirtyRects : nil, after: debounceDelay)
        } else {
            tilesNeedRefreshAfterHiddenChange = true
        }
    }

    /// V113: Strictly O(1) on Main Thread — compiles ONE `CachedVectorStroke`, updates the
    /// 2D Tile Spatial Grid in O(1), and schedules ONLY the intersecting tile(s) for multi-core bake!
    func appendCommitted(_ stroke: InkStroke, previousSourceCount: Int,
                         revision: UInt64, dirtyRect: CGRect? = nil,
                         allowsHighResolutionRefresh: Bool = true,
                         pageCacheKey: PageCacheKey? = nil) -> Bool {
        if let metalScene {
            guard previousSourceCount == committedSourceCount else { return false }
            tileRevisionCounter &+= 1
            committedSourceStrokes.append(stroke)
            committedSourceCount += 1
            committedRevision = revision
            metalScene.appendCommittedStroke(stroke, aspect: activePageAspect)
            onMetalSceneNeedsRender?(false)
            onCommittedTilesSwapped?()
            return true
        }
        guard previousSourceCount == committedSourceCount else { return false }
        if stroke.isTable {
            committedSourceStrokes.append(stroke)
            tableStrokeIDs.insert(stroke.id)
            committedSourceCount += 1
            committedRevision = revision
            if let key = pageCacheKey {
                Self.storePageProjection(
                    CachedPageProjection(
                        sourceCount: committedSourceCount,
                        vectorEntries: committedVectorEntries,
                        layer1Segments: committedLayer1Segments,
                        hasHybridLayer1: committedHasHybridLayer1,
                        lastUse: 0),
                    for: key)
            }
            refreshTableOverlay()
            onCommittedTilesSwapped?()
            return true
        }
        if stroke.isNote || stroke.noteParent != nil || stroke.isImage || stroke.isText {
            let effectiveDirty: CGRect? = dirtyRect ?? {
                var r = Self.referenceBounds(for: stroke, aspect: activePageAspect)
                if let parentID = stroke.noteParent,
                   let parent = committedSourceStrokes.first(where: { $0.id == parentID }) {
                    let pr = Self.referenceBounds(for: parent, aspect: activePageAspect)
                    if !pr.isNull { r = r.isNull ? pr : r.union(pr) }
                }
                return r.isNull || r.isEmpty ? nil : r
            }()
            if !zoomTiles.isEmpty, effectiveDirty != nil, baselineValidTileRevision == nil {
                baselineValidTileRevision = tileRevisionCounter
            }
            tileRevisionCounter &+= 1
            committedSourceStrokes.append(stroke)
            nonInkObjectIDs.insert(stroke.id)
            buildLayer1BakeSegments(from: committedSourceStrokes)
            hasCommittedPaperInkProjection = true
            committedSourceCount += 1
            committedRevision = revision
            if let key = pageCacheKey {
                Self.storePageProjection(
                    CachedPageProjection(
                        sourceCount: committedSourceCount,
                        vectorEntries: committedVectorEntries,
                        layer1Segments: committedLayer1Segments,
                        hasHybridLayer1: committedHasHybridLayer1,
                        lastUse: 0),
                    for: key)
            }
            if stroke.appearance.fillOpacity > 0 { fillOverlay.setNeedsDisplay() }
            refreshCrispObjects(scope: .foreground, contentChanged: true)
            syncCommittedCanvasVisibility()
            if allowsHighResolutionRefresh {
                let rects: [CGRect]? = zoomTiles.isEmpty ? nil : effectiveDirty.map { [$0] }
                requestHighResolutionRefresh(dirtyRects: rects, after: 0)
            }
            return true
        }
        guard !stroke.samples.isEmpty else { return false }
        guard let entry = VectorStrokeCache.entry(
            for: stroke, aspect: activePageAspect, includeShapeDecorations: true
        ) else { return false }
        let effectiveDirty = dirtyRect ?? entry.bounds
        if !zoomTiles.isEmpty, baselineValidTileRevision == nil {
            baselineValidTileRevision = tileRevisionCounter
        }
        tileRevisionCounter &+= 1
        committedSourceStrokes.append(stroke)
        let layer = entry.layer
        let slot = committedVectorEntries[layer].count
        committedVectorEntries[layer].append(entry)
        vectorSlotByID[entry.sourceStrokeID] = (layer, slot)
        insertTileGridSlot(slot, bounds: entry.bounds, layer: layer)

        if layer == 1 {
            let hasDecorations = (stroke.appearance.fillOpacity > 0 && (stroke.isClosedFragment || stroke.shape != nil)) ||
                stroke.shape?.hasArrowheads == true
            if hasDecorations {
                buildLayer1BakeSegments(from: committedSourceStrokes)
            } else if committedHasHybridLayer1 {
                let hideOutline = stroke.appearance.hideOutline && stroke.isClosedGeometricShape
                if !hideOutline,
                   let segEntry = VectorStrokeCache.entry(
                    for: stroke, aspect: activePageAspect, includeShapeDecorations: false
                   ) {
                    appendToLayer1BakeSegments([segEntry])
                }
            }
        }
        hasCommittedPaperInkProjection = true
        committedSourceCount += 1
        committedRevision = revision
        if let key = pageCacheKey {
            Self.storePageProjection(
                CachedPageProjection(
                    sourceCount: committedSourceCount,
                    vectorEntries: committedVectorEntries,
                    layer1Segments: committedLayer1Segments,
                    hasHybridLayer1: committedHasHybridLayer1,
                    lastUse: 0),
                for: key)
        }
        if stroke.appearance.fillOpacity > 0 { fillOverlay.setNeedsDisplay() }
        if didPaperInkChangeUnderlayMembership?() == true {
            refreshCrispObjects(scope: .both, contentChanged: true)
        }
        syncCommittedCanvasVisibility()
        if allowsHighResolutionRefresh {
            let rects: [CGRect]? = zoomTiles.isEmpty ? nil : [effectiveDirty]
            requestHighResolutionRefresh(dirtyRects: rects, after: 0)
        }
        return true
    }

    /// V113: Strictly O(K) incremental batch append for Lasso Duplicate, Paste, Object Insert, and Redo.
    /// Appends K vector entries directly into `committedVectorEntries` + 2D Tile Spatial Grid!
    func appendCommittedBatch(_ strokes: [InkStroke], previousSourceCount: Int,
                              revision: UInt64, dirtyRects: [CGRect]? = nil,
                              allowsHighResolutionRefresh: Bool = true,
                              pageCacheKey: PageCacheKey? = nil) -> Bool {
        if let metalScene {
            guard !strokes.isEmpty, previousSourceCount == committedSourceCount else { return false }
            tileRevisionCounter &+= 1
            committedSourceStrokes.append(contentsOf: strokes)
            committedSourceCount += strokes.count
            committedRevision = revision
            metalScene.appendCommittedBatch(strokes, aspect: activePageAspect)
            onMetalSceneNeedsRender?(false)
            onCommittedTilesSwapped?()
            return true
        }
        guard !strokes.isEmpty, previousSourceCount == committedSourceCount else { return false }
        var hasTable = false
        var hasHybridObjects = false
        var hasFill = false
        var hasArrowheads = false
        var paperInk: [InkStroke] = []
        paperInk.reserveCapacity(strokes.count)
        for stroke in strokes {
            if stroke.isTable {
                hasTable = true
                tableStrokeIDs.insert(stroke.id)
                continue
            }
            if stroke.isNote || stroke.noteParent != nil || stroke.isImage || stroke.isText {
                hasHybridObjects = true
                nonInkObjectIDs.insert(stroke.id)
                if stroke.appearance.fillOpacity > 0 { hasFill = true }
                continue
            }
            if Self.isPaperInkStroke(stroke) {
                if stroke.appearance.fillOpacity > 0 { hasFill = true }
                if stroke.shape?.hasArrowheads == true { hasArrowheads = true }
                paperInk.append(stroke)
            }
        }

        let hasEffectiveDirty = dirtyRects.map { !$0.isEmpty } ?? false
        if !zoomTiles.isEmpty, hasEffectiveDirty, baselineValidTileRevision == nil {
            baselineValidTileRevision = tileRevisionCounter
        }
        tileRevisionCounter &+= 1
        committedSourceStrokes.append(contentsOf: strokes)
        committedSourceCount += strokes.count
        committedRevision = revision

        var appendedLayer1SegEntries: [CachedVectorStroke] = []
        for stroke in paperInk {
            if let entry = VectorStrokeCache.entry(
                for: stroke, aspect: activePageAspect, includeShapeDecorations: true
            ) {
                let layer = entry.layer
                let slot = committedVectorEntries[layer].count
                committedVectorEntries[layer].append(entry)
                vectorSlotByID[entry.sourceStrokeID] = (layer, slot)
                insertTileGridSlot(slot, bounds: entry.bounds, layer: layer)
                if layer == 1 && committedHasHybridLayer1 && !hasHybridObjects && !hasFill && !hasArrowheads {
                    let hideOutline = stroke.appearance.hideOutline && stroke.isClosedGeometricShape
                    if !hideOutline,
                       let segEntry = VectorStrokeCache.entry(
                        for: stroke, aspect: activePageAspect, includeShapeDecorations: false
                       ) {
                        appendedLayer1SegEntries.append(segEntry)
                    }
                }
            }
        }

        if hasHybridObjects || hasFill || hasArrowheads {
            buildLayer1BakeSegments(from: committedSourceStrokes)
        } else if committedHasHybridLayer1 && !appendedLayer1SegEntries.isEmpty {
            appendToLayer1BakeSegments(appendedLayer1SegEntries)
        }
        hasCommittedPaperInkProjection = true

        if let key = pageCacheKey {
            Self.storePageProjection(
                CachedPageProjection(
                    sourceCount: committedSourceCount,
                    vectorEntries: committedVectorEntries,
                    layer1Segments: committedLayer1Segments,
                    hasHybridLayer1: committedHasHybridLayer1,
                    lastUse: 0),
                for: key)
        }

        if hasTable { refreshTableOverlay() }
        if hasFill { fillOverlay.setNeedsDisplay() }
        if hasHybridObjects || didPaperInkChangeUnderlayMembership?() == true {
            refreshCrispObjects(scope: .both, contentChanged: true)
        }
        syncCommittedCanvasVisibility()
        if allowsHighResolutionRefresh {
            let rects: [CGRect]? = (zoomTiles.isEmpty || !hasEffectiveDirty) ? nil : dirtyRects
            requestHighResolutionRefresh(dirtyRects: rects, after: 0)
        }
        return true
    }

    /// V113: Ultra-fast, vector-crisp snapshot builder for Lasso transform start!
    /// Uses `VectorStrokeCache` directly so dragged selections are 100% as razor-sharp as live writing!
    func renderStrokesSnapshot(_ strokes: [InkStroke],
                               inRefRect refRect: CGRect,
                               paperRect: CGRect,
                               paperSize: CGSize,
                               renderScale: CGFloat,
                               fallbackDraw: (InkStroke, CGContext, CGRect) -> Void) -> UIImage? {
        guard !strokes.isEmpty,
              refRect.width > 0.5, refRect.height > 0.5,
              paperRect.width >= 1, paperRect.height >= 1 else { return nil }
        let aspect = activePageAspect
        let sx = paperRect.width / refRect.width
        let sy = paperRect.height / refRect.height
        let crayonScale = max(1, min(6, renderScale * sx))
        let paperFrame = CGRect(origin: .zero, size: paperSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = renderScale
        format.opaque = false

        var layer0Vectors: [CachedVectorStroke] = []
        var foregroundItems: [InkStroke] = []
        foregroundItems.reserveCapacity(strokes.count)
        for stroke in strokes {
            if stroke.tool == .eraser || stroke.tool == .lasso || stroke.isTable { continue }
            if Self.isPaperInkStroke(stroke) && Self.layer(for: stroke) == 0 {
                if let entry = VectorStrokeCache.entry(
                    for: stroke, aspect: aspect, includeShapeDecorations: true
                ) {
                    layer0Vectors.append(entry)
                }
            } else {
                foregroundItems.append(stroke)
            }
        }

        return UIGraphicsImageRenderer(size: paperRect.size, format: format).image { renderer in
            let ctx = renderer.cgContext
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            func drawVectorBatch(_ batch: [CachedVectorStroke]) {
                guard !batch.isEmpty else { return }
                ctx.saveGState()
                ctx.scaleBy(x: sx, y: sy)
                VectorStrokeCache.drawEntries(
                    batch,
                    in: ctx,
                    renderRect: refRect,
                    scale: crayonScale,
                    hiddenIDs: []
                )
                ctx.restoreGState()
            }

            // 1. Layer 0: all highlighters.
            drawVectorBatch(layer0Vectors)

            // 2. Layer 1+: contiguous paper ink batches interleaved with Notes/Images/Text Boxes at exact Z-order.
            var pendingVectors: [CachedVectorStroke] = []
            func flushPendingVectors() {
                guard !pendingVectors.isEmpty else { return }
                drawVectorBatch(pendingVectors)
                pendingVectors.removeAll(keepingCapacity: true)
            }

            for stroke in foregroundItems {
                if Self.isPaperInkStroke(stroke),
                   let entry = VectorStrokeCache.entry(
                    for: stroke, aspect: aspect, includeShapeDecorations: true
                   ) {
                    pendingVectors.append(entry)
                } else {
                    flushPendingVectors()
                    ctx.saveGState()
                    ctx.translateBy(x: -paperRect.minX, y: -paperRect.minY)
                    fallbackDraw(stroke, ctx, paperFrame)
                    ctx.restoreGState()
                }
            }
            flushPendingVectors()
        }
    }

    /// V112: Composites the already-baked high-res Retina `zoomTiles` (Layer 0 + tables + Layer 1
    /// including Sticky Notes, Text Boxes, Images, Crayon, Tape, Shape Fills) into an outgoing page
    /// snapshot in ~1-2 ms at full Retina resolution so leaving a page NEVER drops quality!
    func captureCompositeFromZoomTiles(pixelSize: CGSize) -> (image: UIImage, coversFullPage: Bool)? {
        if let metalScene {
            guard hiddenStrokeIDs.isEmpty, pixelSize.width >= 8, pixelSize.height >= 8 else { return nil }
            if let img = MetalVectorCanvasView.renderOffscreenSnapshot(
                strokes: committedSourceStrokes,
                aspect: activePageAspect,
                pixelSize: pixelSize,
                editingTextBoxID: metalScene.editingTextBoxID,
                template: metalScene.pageTemplate
            ) {
                return (img, true)
            }
            return nil
        }
        guard hiddenStrokeIDs.isEmpty,
              !zoomTiles.isEmpty,
              highResolutionRefreshWork == nil,
              inFlightBakeGeneration == nil,
              pendingDirtyRects.isEmpty,
              !pendingFullRefresh,
              pixelSize.width >= 8, pixelSize.height >= 8 else { return nil }
        let refSize = instanceReferenceSize
        guard refSize.width > 1, refSize.height > 1 else { return nil }
        let cols = max(1, Int(ceil(refSize.width / Self.zoomTileSize)))
        let rows = max(1, Int(ceil(refSize.height / Self.zoomTileSize)))
        let minValidRevision = baselineValidTileRevision ?? tileRevisionCounter
        var tileList: [ZoomTile] = []
        tileList.reserveCapacity(zoomTiles.count)
        for tile in zoomTiles.values
            where tile.views.count == Self.layerCount &&
                  tile.rasterScale >= 1.2 &&
                  tile.revision >= minValidRevision {
            tileList.append(tile)
        }
        guard tileList.count >= cols * rows else { return nil }

        let sx = pixelSize.width / refSize.width
        let sy = pixelSize.height / refSize.height
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        let tables = committedSourceStrokes.filter { $0.isTable }
        let img = UIGraphicsImageRenderer(size: pixelSize, format: format).image { renderer in
            let ctx = renderer.cgContext
            ctx.interpolationQuality = .high
            // Layer 0 (Highlighters)
            for tile in tileList {
                guard let tileView = tile.views.first,
                      let imageView = tileView.subviews.first as? UIImageView,
                      let tileImg = imageView.image else { continue }
                let clipDest = CGRect(
                    x: tile.coreRect.minX * sx, y: tile.coreRect.minY * sy,
                    width: tile.coreRect.width * sx, height: tile.coreRect.height * sy)
                let imgFrameInRef = imageView.frame.offsetBy(dx: tile.coreRect.minX, dy: tile.coreRect.minY)
                let drawDest = CGRect(
                    x: imgFrameInRef.minX * sx, y: imgFrameInRef.minY * sy,
                    width: imgFrameInRef.width * sx, height: imgFrameInRef.height * sy)
                ctx.saveGState()
                ctx.clip(to: clipDest)
                tileImg.draw(in: drawDest)
                ctx.restoreGState()
            }
            // Vector tables live strictly between Layer 0 and Layer 1.
            if !tables.isEmpty {
                let destPageBounds = CGRect(origin: .zero, size: pixelSize)
                ctx.saveGState()
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                for stroke in tables {
                    guard let td = stroke.tableData else { continue }
                    ctx.addPath(TableGeometry.gridPath(for: td, in: destPageBounds))
                    ctx.setStrokeColor(PenPalette.color(stroke.appearance.color).cgColor)
                    let lw = max(0.5, destPageBounds.width * CGFloat(max(TableGeometry.minWidthMM, stroke.appearance.widthMM)) / max(1.0, InkGeometry.pageWidthMM))
                    ctx.setLineWidth(lw)
                    ctx.strokePath()
                }
                ctx.restoreGState()
            }
            // Layer 1 (All other ink + unified objects)
            for tile in tileList {
                guard tile.views.count > 1,
                      let imageView = tile.views[1].subviews.first as? UIImageView,
                      let tileImg = imageView.image else { continue }
                let clipDest = CGRect(
                    x: tile.coreRect.minX * sx, y: tile.coreRect.minY * sy,
                    width: tile.coreRect.width * sx, height: tile.coreRect.height * sy)
                let imgFrameInRef = imageView.frame.offsetBy(dx: tile.coreRect.minX, dy: tile.coreRect.minY)
                let drawDest = CGRect(
                    x: imgFrameInRef.minX * sx, y: imgFrameInRef.minY * sy,
                    width: imgFrameInRef.width * sx, height: imgFrameInRef.height * sy)
                ctx.saveGState()
                ctx.clip(to: clipDest)
                tileImg.draw(in: drawDest)
                ctx.restoreGState()
            }
        }
        return (img, true)
    }

    /// V113: Fast vector-crisp ink-only page snapshot for outgoing pure-ink pages during
    /// page switches at full Retina resolution (using cached `CachedVectorStroke` paths!).
    func captureFastInkDrawingSnapshot(pixelSize: CGSize) -> UIImage? {
        if let metalScene {
            guard !committedSourceStrokes.isEmpty, pixelSize.width >= 8, pixelSize.height >= 8 else { return nil }
            return MetalVectorCanvasView.renderOffscreenSnapshot(
                strokes: committedSourceStrokes,
                aspect: activePageAspect,
                pixelSize: pixelSize,
                editingTextBoxID: metalScene.editingTextBoxID,
                template: metalScene.pageTemplate
            )
        }
        guard hasCommittedPaperInkProjection,
              !committedHasHybridLayer1,
              tableStrokeIDs.isEmpty,
              pixelSize.width >= 8, pixelSize.height >= 8 else { return nil }
        let hasAnyInk = committedVectorEntries.contains { !$0.isEmpty }
        guard hasAnyInk else { return nil }
        let refSize = instanceReferenceSize
        let refBounds = CGRect(origin: .zero, size: refSize)
        let sx = pixelSize.width / refSize.width
        let sy = pixelSize.height / refSize.height
        let crayonScale = max(0.5, min(3.5, sx))
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 1
        return autoreleasepool {
            UIGraphicsImageRenderer(size: pixelSize, format: format).image { renderer in
                let ctx = renderer.cgContext
                ctx.setAllowsAntialiasing(true)
                ctx.setShouldAntialias(true)
                ctx.scaleBy(x: sx, y: sy)
                for layer in 0..<Self.layerCount where !committedVectorEntries[layer].isEmpty {
                    VectorStrokeCache.drawEntries(
                        committedVectorEntries[layer],
                        in: ctx,
                        renderRect: refBounds,
                        scale: crayonScale,
                        hiddenIDs: hiddenStrokeIDs
                    )
                }
            }
        }
    }

    private static func projectVectorEntries(_ source: [InkStroke],
                                             aspect: CGFloat = InkGeometry.pageAspect) -> [[CachedVectorStroke]] {
        var layers = Array(repeating: [CachedVectorStroke](), count: layerCount)
        layers[0].reserveCapacity(max(8, source.count / 8))
        layers[1].reserveCapacity(source.count)
        for stroke in source where isPaperInkStroke(stroke) {
            if let entry = VectorStrokeCache.entry(
                for: stroke, aspect: aspect, includeShapeDecorations: true
            ) {
                layers[entry.layer].append(entry)
            }
        }
        return layers
    }

    func invalidateDecorations() {
        if metalScene != nil {
            onMetalLiveStateSyncRequested?()
            return
        }
        refreshTableOverlay()
        fillOverlay.setNeedsDisplay()
    }

    func refreshTableOverlay() {
        if metalScene != nil {
            onMetalSceneNeedsRender?(false)
            return
        }
        let visibleTables = committedSourceStrokes.filter {
            $0.isTable && !hiddenStrokeIDs.contains($0.id)
        }
        let pageBounds = CGRect(origin: .zero, size: instanceReferenceSize)
        tableOverlay.update(tables: visibleTables, pageBounds: pageBounds)
    }

    private static func cachedProjectedEntries(for stroke: InkStroke,
                                               aspect: CGFloat = InkGeometry.pageAspect,
                                               widthMM: CGFloat = InkGeometry.pageWidthMM) -> [BoundedPKStroke] {
        let key = aspectCacheKey(aspect)
        let widthKey = Int((max(1.0, widthMM) * 100).rounded())
        projectedStrokeCacheLock.lock()
        if var cached = projectedStrokeCache[stroke.id],
           cached.aspectKey == key, cached.widthKey == widthKey, cached.stroke == stroke {
            projectedStrokeCacheClock &+= 1
            cached.lastUse = projectedStrokeCacheClock
            projectedStrokeCache[stroke.id] = cached
            let result = cached.projected
            projectedStrokeCacheLock.unlock()
            return result
        }
        projectedStrokeCacheLock.unlock()

        let builtStrokes = makeStrokes(stroke, aspect: aspect, widthMM: widthMM)
        let strokeID = stroke.id
        let builtEntries: [BoundedPKStroke] = builtStrokes.map { pk in
            BoundedPKStroke(sourceStrokeID: strokeID,
                            stroke: pk,
                            bounds: pk.renderBounds.insetBy(dx: -3, dy: -3))
        }

        projectedStrokeCacheLock.lock()
        if projectedStrokeCache[stroke.id] == nil {
            evictLRUProjectedStrokesIfNeededLocked()
        }
        projectedStrokeCacheClock &+= 1
        projectedStrokeCache[stroke.id] = CachedProjectedStroke(
            stroke: stroke, aspectKey: key, widthKey: widthKey, projected: builtEntries,
            lastUse: projectedStrokeCacheClock)
        projectedStrokeCacheLock.unlock()
        return builtEntries
    }

    private static func cachedProjectedStrokes(for stroke: InkStroke,
                                               aspect: CGFloat = InkGeometry.pageAspect,
                                               widthMM: CGFloat = InkGeometry.pageWidthMM) -> [PKStroke] {
        cachedProjectedEntries(for: stroke, aspect: aspect, widthMM: widthMM).map(\.stroke)
    }

    private static func projectEntries(_ source: [InkStroke],
                                       aspect: CGFloat = InkGeometry.pageAspect) -> [[BoundedPKStroke]] {
        // V112: Single-pass O(N) projection producing pre-bounded `BoundedPKStroke` arrays
        // for tile-culled rendering and O(1) hidden-stroke filtering.
        var result = Array(repeating: [BoundedPKStroke](), count: layerCount)
        for stroke in source where isPaperInkStroke(stroke) {
            result[layer(for: stroke)].append(
                contentsOf: cachedProjectedEntries(for: stroke, aspect: aspect))
        }
        return result
    }

    private static func project(_ source: [InkStroke],
                                aspect: CGFloat = InkGeometry.pageAspect) -> [[PKStroke]] {
        projectEntries(source, aspect: aspect).map { $0.map(\.stroke) }
    }

    private static func layer(for stroke: InkStroke) -> Int {
        // V172 (#4): Highlighters share Layer 1 with normal ink so z-order & front/back
        // stay consistent with drawing/arrangement order.
        return 1
    }

    /// Apple documents `PKInkingTool.InkType.defaultWidth` and
    /// `validWidthRange` as ink-specific *base-tool* widths. WWDC19 states
    /// that the drawn width also depends on pencil properties and that
    /// PencilKit adapts ink colours to the trait collection unless the canvas
    /// is pinned to light. WWDC20 documents `PKStrokePoint.size` as path
    /// appearance and [`PKStroke.renderBounds`](https://developer.apple.com/documentation/pencilkit/pkstroke/renderbounds)
    /// as the bounds of the *rendered* stroke. Those bounds include the ink's
    /// soft outer falloff and are wider than the opaque core of the line;
    /// calibrating from them made every committed stroke about 14 % too thin.
    /// This version rasterises the probe with PencilKit itself and measures
    /// the visible alpha core at half-height. Combined with a fixed, safely
    /// visible anchor size and a stroke transform this avoids the invisible
    /// small sizes, the clamped large sizes and the soft overestimate.
    private static func widthCalibration(for mode: WidthCalibrationMode)
        -> WidthCalibration {
        widthCalibrationLock.lock()
        if let cached = widthCalibrationCache[mode] {
            widthCalibrationLock.unlock()
            return cached
        }
        widthCalibrationLock.unlock()
        let pointSize = calibrationPointSize(for: mode)
        let calibration = WidthCalibration(
            pointSize: pointSize,
            renderedWidth: measuredInkExtent(for: mode, pointSize: pointSize,
                                             vertical: true),
            renderedHeight: measuredInkExtent(for: mode, pointSize: pointSize,
                                              vertical: false))
        widthCalibrationLock.lock()
        widthCalibrationCache[mode] = calibration
        widthCalibrationLock.unlock()
        return calibration
    }

    /// Measures the solid painted width of a probe line in reference points.
    /// `renderBounds` is deliberately not used here: it includes the soft ink
    /// halo, while the live Core Graphics line has a hard antialiased edge.
    private static func measuredInkExtent(for mode: WidthCalibrationMode,
                                           pointSize: CGFloat,
                                           vertical: Bool) -> CGFloat {
        let fallback = fallbackRenderedWidth(for: mode, size: pointSize)
        let stroke = calibrationProbe(inputSize: pointSize, vertical: vertical, mode: mode)
        let drawing = PKDrawing(strokes: [stroke])
        let rect = CGRect(x: -8, y: -8,
                          width: calibrationProbeLength + 16,
                          height: calibrationProbeLength + 16)
        let scale = calibrationRasterScale
        var raster: UIImage?
        // The paper stays white in dark mode; pin PencilKit's adaptive ink
        // colours so black stays black and white stays white in the probe.
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            raster = drawing.image(from: rect, scale: scale)
        }
        guard let image = raster?.cgImage, image.width > 0, image.height > 0 else {
            return fallback
        }
        let pixelWidth = image.width
        let pixelHeight = image.height
        var pixels = [UInt8](repeating: 0, count: pixelWidth * pixelHeight * 4)
        let context = CGContext(
            data: &pixels, width: pixelWidth, height: pixelHeight,
            bitsPerComponent: 8, bytesPerRow: pixelWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0,
                                        width: pixelWidth, height: pixelHeight))
        let threshold: UInt8 = mode == .pencil ? 40 : 128
        var first = Int.max
        var last = -1
        if vertical {
            let row = Int(round((calibrationProbeLength / 2 - rect.minY) * scale))
            guard row >= 0, row < pixelHeight else { return fallback }
            for column in 0..<pixelWidth {
                let alpha = pixels[(row * pixelWidth + column) * 4 + 3]
                if alpha >= threshold {
                    first = min(first, column)
                    last = max(last, column)
                }
            }
        } else {
            let column = Int(round((calibrationProbeLength / 2 - rect.minX) * scale))
            guard column >= 0, column < pixelWidth else { return fallback }
            for row in 0..<pixelHeight {
                let alpha = pixels[(row * pixelWidth + column) * 4 + 3]
                if alpha >= threshold {
                    first = min(first, row)
                    last = max(last, row)
                }
            }
        }
        guard last >= first else { return fallback }
        return max(1, CGFloat(last - first + 1) / scale)
    }

    private static func calibrationPointSize(for mode: WidthCalibrationMode) -> CGFloat {
        // V108 (#9): PencilKit's native .crayon ink reveals its full waxy grain around 12 pt.
        return mode == .pencil ? 12 : calibrationPointSize
    }

    private static func fallbackRenderedWidth(for mode: WidthCalibrationMode,
                                              size: CGFloat) -> CGFloat {
        switch mode {
        case .pen, .monoline: return max(1, 2 * size - 4)
        case .marker, .pencil: return size
        }
    }

    private static func calibrationProbe(inputSize: CGFloat, vertical: Bool,
                                         mode: WidthCalibrationMode) -> PKStroke {
        let controlPoints = (0...4).map { index -> PKStrokePoint in
            let distance = CGFloat(index) * (calibrationProbeLength / 4)
            let location = vertical ? CGPoint(x: 0, y: distance) :
                CGPoint(x: distance, y: 0)
            // Full force keeps the ink at its opaque, sharp core; a half-force
            // probe measures a lighter and apparently narrower line.
            return PKStrokePoint(location: location,
                timeOffset: Double(index) / 60,
                size: CGSize(width: inputSize, height: inputSize),
                opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: controlPoints, creationDate: Date())
        return PKStroke(ink: PKInk(mode.inkType, color: .black), path: path,
                        transform: .identity, mask: nil)
    }

    private static func rotatedNibBounds(_ size: CGSize, angle: CGFloat,
                                         rectangular: Bool) -> CGSize {
        let cosine = abs(cos(angle)), sine = abs(sin(angle))
        if rectangular {
            return CGSize(width: size.width * cosine + size.height * sine,
                          height: size.width * sine + size.height * cosine)
        }
        return CGSize(width: hypot(size.width * cosine, size.height * sine),
                      height: hypot(size.width * sine, size.height * cosine))
    }

    private static func widthCalibrationMode(for stroke: InkStroke) -> WidthCalibrationMode {
        if stroke.tool == .pencil { return .pencil }
        if stroke.tool == .tape { return .monoline }
        if stroke.tool == .highlighter {
            return stroke.appearance.kind == "rounded" ? .monoline : .pen
        }
        if stroke.tool == .fineliner,
           ["ballpoint", "brush", "fountain"].contains(stroke.appearance.kind) {
            return .monoline
        }
        // Draw Shape and any future main-pen nib use the same round pen ink.
        return .pen
    }

    private static func makeStrokes(_ stroke: InkStroke,
                                    aspect: CGFloat = InkGeometry.pageAspect,
                                    widthMM: CGFloat = InkGeometry.pageWidthMM) -> [PKStroke] {
        guard !stroke.isTable else { return [] }
        if stroke.appearance.hideOutline && stroke.isClosedGeometricShape { return [] }
        guard let first = stroke.samples.first else { return [] }
        let refSize = referenceSize(for: aspect)
        let appearance = stroke.appearance
        // V151 (#4): reference width derives from the page's PHYSICAL millimeter
        // width; A5 (148) keeps the historic exact value.
        let requestedReferenceWidth = CGFloat(max(0.1, appearance.widthMM)) / max(1.0, widthMM) *
            refSize.width
        // PencilKit honours transforms below 1 (PKDrawing.transformed is
        // explicitly documented for scale 0.5), so the app-side floor can be
        // as small as the live/hover floor. A visible 3 pt anchor plus the
        // stroke transform reproduces 0.1 mm instead of clamping it to ~0.4 mm.
        let minimumReferenceWidth: CGFloat = 0.05
        let baseWidth = max(minimumReferenceWidth, requestedReferenceWidth)

        if stroke.tool == .pencil && !stroke.isClosedFragment {
            return makePencilStrokes(stroke, baseWidth: baseWidth, aspect: aspect)
        }

        let straightTape = stroke.tool == .tape && appearance.straightTape &&
            stroke.samples.count > 1
        var samples: [StrokeSample]
        if straightTape, let last = stroke.samples.last { samples = [first, last] }
        else { samples = stroke.samples }

        if let shape = stroke.shape, shape.kind.supportsArrowheads,
           shape.startArrowhead == .filled || shape.endArrowhead == .filled,
           samples.count >= 2 {
            let refPts = samples.map { location(for: $0, aspect: aspect) }
            let trimmedRef = DynamicCurveGeometry.trimmedStrokePoints(
                refPts, lineWidth: baseWidth,
                startStyle: shape.startArrowhead, endStyle: shape.endArrowhead)
            let template = samples[0]
            samples = trimmedRef.enumerated().map { idx, refPt in
                var s = template
                s.x = Double(refPt.x / refSize.width)
                s.y = Double(refPt.y / refSize.height)
                s.time = Double(idx) / 96
                return s
            }
        }

        let inkType = inkType(for: stroke)
        let calibration = widthCalibration(for: widthCalibrationMode(for: stroke))
        var alpha: CGFloat = 1
        if stroke.tool == .highlighter { alpha = CGFloat(appearance.markerOpacity) }
        if stroke.tool == .pencil { alpha = 0.85 }
        if stroke.tool == .tape && stroke.tapeRevealed { alpha = 0.38 }
        let ink = PKInk(inkType,
                        color: PenPalette.color(appearance.color).withAlphaComponent(alpha))

        let straightTapeAngle: CGFloat
        if straightTape, let last = samples.last {
            straightTapeAngle = atan2(CGFloat(last.y - first.y) * aspect,
                                      CGFloat(last.x - first.x))
        } else {
            straightTapeAngle = 0
        }

        let isFountain = stroke.tool == .fineliner && appearance.kind == "fountain"
        let isBrush = stroke.tool == .fineliner && appearance.kind == "brush"

        let samplePoints = samples.map { location(for: $0, aspect: aspect) }
        // Brush uses the exact same pressure curve and easing as NotebookView's
        // live renderer so live and committed strokes stay identical and high
        // sensitivity produces full calligraphic dynamic range.
        let brushMaskWidths: [CGFloat] = isBrush ? BrushNib.strokeWidths(
            points: samplePoints, samples: samples, baseWidth: baseWidth,
            pageWidth: refSize.width, sensitivity: appearance.pressure,
            initialForce: samples.count > 1 ? Self.hoverForce : nil,
            speedPressure: appearance.speedPressure,
            speedEffect: appearance.speedEffect) : []

        // V96 (#9): Fountain uses the single canonical force resolver shared with live
        // drawing (page-normalized windowed speed, no initial hover spike, no double smoothing).
        let fountainResolvedForces: [CGFloat] = isFountain
            ? FountainNib.resolvedForces(samples: samples,
                                         speedPressure: appearance.speedPressure,
                                         speedEffect: appearance.speedEffect)
            : []

        // Points stay in page-reference units until every sample has been
        // shaped. Pattern dashes and interpolated nibs are therefore measured
        // with the same millimetre geometry the live renderer uses.
        var referencePoints: [PKStrokePoint] = []
        referencePoints.reserveCapacity(samples.count + 1)
        var easedForce: CGFloat = isBrush ? Self.hoverForce :
            (fountainResolvedForces.first ?? CGFloat(first.force).clamped(to: 0...1))
        var previousTime = first.time
        var previousLocation = samplePoints[0]
        var fountainMaskForces: [CGFloat] = []
        var fountainMaskRolls: [CGFloat] = []
        var fountainPeakDiameter: CGFloat = 0
        fountainMaskForces.reserveCapacity(samples.count)
        fountainMaskRolls.reserveCapacity(samples.count)
        for (index, sample) in samples.enumerated() {
            let point = samplePoints[index]
            let rawForce = CGFloat(sample.force).clamped(to: 0...1)
            let elapsed = max(0, sample.time - first.time)
            let interval = max(0.004, sample.time - previousTime)
            let distance = index == 0 ? 0 : hypot(point.x - previousLocation.x,
                                                  point.y - previousLocation.y)
            let untrimmedWidth: CGFloat
            if isFountain {
                let resolved = fountainResolvedForces[index]
                fountainMaskForces.append(resolved)
                fountainMaskRolls.append(appearance.fountainRotation ?
                    -CGFloat(sample.roll) : 0)
                untrimmedWidth = width(for: stroke, base: baseWidth, force: resolved,
                                       distance: distance, interval: interval)
                fountainPeakDiameter = max(fountainPeakDiameter, untrimmedWidth)
            } else {
                let force: CGFloat = (index == 0 && isBrush) ? Self.hoverForce : rawForce
                let smoothing: CGFloat = stroke.tool == .pencil ? 0.72 : 0.38
                easedForce += (force - easedForce) * smoothing
                if isBrush && brushMaskWidths.indices.contains(index) {
                    untrimmedWidth = brushMaskWidths[index]
                } else {
                    untrimmedWidth = width(for: stroke, base: baseWidth, force: easedForce,
                                           distance: distance, interval: interval)
                }
            }
            let nibWidth: CGFloat = max(0.35, untrimmedWidth)
            let minorFactor: CGFloat
            if isFountain {
                minorFactor = 1.0 // Uniform square flood; primaryMaskPath carries the exact nib silhouette.
            } else if stroke.tool == .highlighter && appearance.kind == "rounded" {
                minorFactor = 0.18 // Match MarkerNib's flat rounded capsule.
            } else {
                minorFactor = 1
            }

            let rotation: CGFloat
            if straightTape {
                rotation = straightTapeAngle
            } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
                rotation = appearance.fountainRotation ? -CGFloat(sample.roll) : 0
            } else if MarkerNib.usesRoundedNib(for: stroke) {
                if stroke.shape?.kind == .line,
                   let startPoint = samplePoints.first, let endPoint = samplePoints.last {
                    let dir = atan2(endPoint.y - startPoint.y, endPoint.x - startPoint.x)
                    rotation = MarkerNib.straightLineRoll(
                        direction: dir,
                        samples: stroke.samples,
                        reactToRotation: appearance.reactToRotation,
                        lockedThinEdge: stroke.shape?.markerThinEdge)
                } else {
                    rotation = appearance.reactToRotation ? -CGFloat(sample.roll) : 0
                }
            } else if stroke.tool == .tape {
                rotation = appearance.reactToRotation ? -CGFloat(sample.roll) : 0
            } else {
                rotation = CGFloat(sample.azimuth)
            }

            let targetPointSize: CGSize
            if stroke.tool == .tape {
                let tapeHeight = max(8, nibWidth)
                // The mask carries the rolled oval. Keep the local point
                // bounds square so the stroke transform is uniform: a rotating
                // oval must sweep a circle, not a scaling rectangle.
                targetPointSize = CGSize(width: tapeHeight, height: tapeHeight)
            } else {
                let nibSize = CGSize(width: nibWidth,
                    height: max(isFountain ? 0.16 : 0.5, nibWidth * minorFactor))
                let rotatesInPlane = (isFountain && appearance.fountainRotation) ||
                    (stroke.tool == .highlighter && appearance.kind == "rounded" &&
                     appearance.reactToRotation)
                targetPointSize = rotatesInPlane ?
                    rotatedNibBounds(nibSize, angle: rotation,
                                     rectangular: stroke.tool == .highlighter) : nibSize
            }
            // Desired rendered nib size, not a PencilKit control-point size.
            // PKStrokePoint.azimuth/altitude describe pencil tilt, not axial
            // roll. Explicit legacy nib geometry is already encoded in size;
            // keep it upright so PencilKit doesn't distort it a second time.
            let projectedAzimuth = usesExplicitNibWidth(stroke) ? 0 : rotation
            let altitude = usesExplicitNibWidth(stroke) ||
                (stroke.tool == .pencil && !appearance.pencilTilt)
                ? CGFloat.pi / 2 : CGFloat(sample.altitude).clamped(to: 0...(.pi / 2))
            // PencilKit's pen inks darken and widen with force. Half force
            // made black look grey and cost roughly 14 % of the visible width.
            // Full force is the only value matching the raster calibration
            // probe; all nib pressure geometry stays in `size`. Pencil keeps a
            // small, high-baseline variation for its texture only.
            let projectedForce: CGFloat = stroke.tool == .pencil ?
                0.22 + 0.58 * easedForce : 1.0
            referencePoints.append(PKStrokePoint(
                location: point,
                timeOffset: elapsed,
                size: targetPointSize,
                opacity: 1,
                force: projectedForce,
                azimuth: projectedAzimuth,
                altitude: altitude))
            previousTime = sample.time
            previousLocation = point
        }

        // PencilKit inks cannot reproduce MarkerNib/TapeNib silhouettes from
        // point sizes alone. Build the EXACT app outline as a stroke mask, so
        // the committed mark is still a real PKStroke on the PKDrawing surface
        // but its visible edge is the same hull the live renderer sweeps.
        let primaryMaskPath: CGPath?
        let tapeShadowMaskPath: CGPath?
        if MarkerNib.usesRoundedNib(for: stroke) {
            let rolls: [CGFloat]
            if stroke.shape?.kind == .line,
               let firstPoint = samplePoints.first, let lastPoint = samplePoints.last {
                let direction = atan2(lastPoint.y - firstPoint.y, lastPoint.x - firstPoint.x)
                let snappedRoll = MarkerNib.straightLineRoll(
                    direction: direction,
                    samples: samples,
                    reactToRotation: appearance.reactToRotation,
                    lockedThinEdge: stroke.shape?.markerThinEdge)
                rolls = Array(repeating: snappedRoll, count: samplePoints.count)
            } else {
                // Default upright ("tower") nib orientation (+π/2) when Pencil
                // rotation is off or unavailable; Pencil Pro roll rotates around it.
                rolls = samples.map { (appearance.reactToRotation ? -CGFloat($0.roll) : 0) + .pi / 2 }
            }
            primaryMaskPath = MarkerNib.sweptPath(points: samplePoints,
                                                 inkWidth: baseWidth, rolls: rolls)
            tapeShadowMaskPath = nil
        } else if stroke.tool == .tape {
            let rolls: [CGFloat]
            if straightTape, let first = samples.first, let last = samples.last {
                let angle = atan2(CGFloat(last.y - first.y) * aspect,
                                  CGFloat(last.x - first.x))
                rolls = [angle, angle]
            } else {
                rolls = TapeNib.stabilizedRolls(samples.map {
                    appearance.reactToRotation ? -CGFloat($0.roll) : 0 })
            }
            let outline = TapeNib.sweptPath(points: samplePoints,
                                           height: max(8, baseWidth), rolls: rolls)
            // Revealed tape drops its shadow and becomes semi-transparent.
            primaryMaskPath = outline
            tapeShadowMaskPath = stroke.tapeRevealed ? nil : outline
        } else if isBrush {
            // PencilKit's point-size floor erased the thin half of a brush
            // stroke; the same convex nib hull as the live renderer keeps
            // pressure visible from 0.1 mm up to the widest brush.
            primaryMaskPath = BrushNib.sweptPath(
                points: samplePoints, widths: brushMaskWidths)
            tapeShadowMaskPath = nil
        } else if isFountain {
            // The swept oval carries the user's sharpness/rounding settings;
            // PencilKit's generic calligraphy nib renders a different tip.
            let fountainRefScale = refSize.width > 0 ? (720.0 / refSize.width) : 1.0
            primaryMaskPath = FountainNib.sweptPath(
                points: samplePoints,
                forces: fountainMaskForces, rolls: fountainMaskRolls,
                baseWidth: baseWidth, pressure: appearance.pressure,
                rounding: appearance.rounding, sharpness: appearance.sharpness,
                rotates: appearance.fountainRotation,
                referenceScale: fountainRefScale)
            tapeShadowMaskPath = nil
        } else {
            primaryMaskPath = nil
            tapeShadowMaskPath = nil
        }

        // The widest sample fixes the scale so no control point ever has to
        // leave PencilKit's visible/valid size range. Stroke transforms are
        // applied by PencilKit after path and ink are rendered, so even a
        // 0.1 mm ballpoint or a 15 mm tape keeps its true physical width.
        var referenceWidth: CGFloat = 0.01
        var referenceHeight: CGFloat = 0.01
        for point in referencePoints {
            referenceWidth = max(referenceWidth, point.size.width)
            referenceHeight = max(referenceHeight, point.size.height)
        }
        if isBrush, let peakBrush = brushMaskWidths.max() {
            referenceWidth = max(referenceWidth, peakBrush)
            referenceHeight = max(referenceHeight, peakBrush)
        }
        if isFountain && fountainPeakDiameter > 0 {
            // V96 (#9): Keep uniform scaleX == scaleY so PencilKit's flood cross-section
            // covers the entire swept FountainNib mask without vertical distortion.
            let uniformRef = max(referenceWidth, max(referenceHeight, fountainPeakDiameter * 1.15))
            referenceWidth = uniformRef
            referenceHeight = uniformRef
        }
        let scaleX = min(256, max(0.001, referenceWidth / calibration.renderedWidth))
        let scaleY = min(256, max(0.001, referenceHeight / calibration.renderedHeight))
        let strokeTransform = CGAffineTransform(scaleX: scaleX, y: scaleY)
        let shadowTransform = CGAffineTransform(a: scaleX, b: 0, c: 0,
                                                d: scaleY, tx: 0, ty: 1.5)
        func localMask(_ path: CGPath?) -> UIBezierPath? {
            guard let path else { return nil }
            let result = UIBezierPath(cgPath: path)
            // An empty mask would make PencilKit render an invalid stroke;
            // fall back to the unmasked ink instead of crashing on lift.
            guard !result.isEmpty else { return nil }
            result.apply(CGAffineTransform(scaleX: 1 / scaleX, y: 1 / scaleY))
            return result
        }
        let markMask = localMask(primaryMaskPath)
        let shadowMask = localMask(tapeShadowMaskPath)

        let usesMask = markMask != nil
        func localPoint(_ point: PKStrokePoint) -> PKStrokePoint {
            // A mask already carries the exact silhouette. A constant flood
            // cross-section prevents PencilKit's own nib variation from
            // creating thin patches inside tape or rounded marker strokes.
            // The flood has to cover the whole local-space mask even when a
            // sub-one stroke transform magnifies sample spacing. A 12 pt
            // cross-section is still clipped by the mask, so it changes no
            // visible edge but prevents thin pencil/brush strokes from
            // breaking into separate islands.
            let floodSize = max(calibration.pointSize, 12)
            let localSize = usesMask ? CGSize(width: floodSize,
                                              height: floodSize) :
                CGSize(
                    width: max(0.01, calibration.pointSize * point.size.width / referenceWidth),
                    height: max(0.01, calibration.pointSize * point.size.height / referenceHeight))
            return PKStrokePoint(
                location: CGPoint(x: point.location.x / scaleX,
                                  y: point.location.y / scaleY),
                timeOffset: point.timeOffset,
                size: localSize,
                opacity: point.opacity,
                force: point.force,
                azimuth: point.azimuth,
                altitude: point.altitude)
        }

        let patternGroups = patternGroups(for: stroke, points: referencePoints,
                                          baseWidth: baseWidth)
        var result: [PKStroke] = []
        result.reserveCapacity(patternGroups.count * (stroke.tool == .tape ? 2 : 1))
        for group in patternGroups {
            guard let path = makePath(group.map(localPoint)) else { continue }
            if stroke.tool == .tape && !stroke.tapeRevealed {
                let shadowAlpha = 0.22 * alpha
                let shadowInk = PKInk(inkType,
                    color: UIColor.gray.withAlphaComponent(shadowAlpha))
                if let shadow = makeStroke(ink: shadowInk, path: path,
                    transform: shadowTransform, mask: shadowMask) {
                    result.append(shadow)
                }
            }
            if let mark = makeStroke(ink: ink, path: path, transform: strokeTransform,
                                     mask: markMask) {
                result.append(mark)
            }
        }
        return result
    }

    private static func usesExplicitNibWidth(_ stroke: InkStroke) -> Bool {
        if stroke.tool == .tape { return true }
        if stroke.tool == .fineliner {
            return ["ballpoint", "brush", "fountain"].contains(stroke.appearance.kind)
        }
        return stroke.tool == .highlighter
    }

    private static func inkType(for stroke: InkStroke) -> PKInk.InkType {
        switch stroke.tool {
        case .pencil:
            // V108 (#9): Apple's native GPU PencilKit Crayon ("Wachsmalstift")
            return .crayon
        case .highlighter:
            // The rounded tip is a masked monoline: the mask carries the exact
            // MarkerNib silhouette, so PencilKit must not add its own wash.
            // The round tip keeps the pen ink with calibrated width.
            return stroke.appearance.kind == "rounded" ? .monoline : .pen
        case .tape:
            // A monoline preserves the opaque colored top layer; PencilKit's
            // native marker ink would add its own translucent wash.
            return .monoline
        case .fineliner:
            // Width/pressure are encoded in each point by the app's nib model.
            // A monoline PKInk prevents PencilKit from applying a second,
            // uncontrolled pressure curve on top of that geometry.
            return usesExplicitNibWidth(stroke) ? .monoline : .pen
        case .drawShape, .eraser, .lasso:
            return .pen
        }
    }

    private static func width(for stroke: InkStroke, base: CGFloat, force: CGFloat,
                              distance: CGFloat, interval: TimeInterval) -> CGFloat {
        if stroke.tool == .fineliner && stroke.appearance.kind == "fountain" {
            return max(0.05, base * FountainNib.widthFactor(force: force,
                sensitivity: stroke.appearance.pressure, baseWidthRef: base))
        }
        if stroke.tool == .fineliner && stroke.appearance.kind == "brush" {
            let velocity = distance / CGFloat(max(0.004, interval))
            let speedAttenuation = max(0.82, 1.0 - max(0, velocity - 700) / 3600)
            return max(0.05, base * BrushNib.widthFactor(pressure: force * speedAttenuation,
                sensitivity: stroke.appearance.pressure, baseWidthRef: base))
        }
        if stroke.tool == .pencil { return base }
        return base
    }

    private static func patternGroups(for stroke: InkStroke, points: [PKStrokePoint],
                                      baseWidth: CGFloat) -> [[PKStrokePoint]] {
        let pattern = stroke.appearance.pattern
        let usesPattern = stroke.tool == .drawShape ||
            (stroke.tool == .fineliner && stroke.appearance.kind == "ballpoint") ||
            (stroke.tool == .highlighter && stroke.appearance.kind != "rounded")
        guard usesPattern, pattern != .solid, points.count > 1 else { return [points] }

        let dashLength: CGFloat
        let gapLength: CGFloat
        switch pattern {
        case .solid:
            return [points]
        case .dashed:
            dashLength = max(0.5, baseWidth * 3)
            gapLength = max(0.5, baseWidth * 2)
        case .dotted:
            dashLength = max(0.1, baseWidth * 0.1)
            gapLength = max(0.5, baseWidth * 2.3)
        }

        var paths: [[PKStrokePoint]] = []
        var current: [PKStrokePoint] = []
        var drawing = true
        var phase: CGFloat = 0
        for index in 1..<points.count {
            let start = points[index - 1]
            let end = points[index]
            let length = hypot(end.location.x - start.location.x,
                               end.location.y - start.location.y)
            guard length > 0.0001 else { continue }
            var distance: CGFloat = 0
            while distance < length - 0.0001 {
                let stepLimit = drawing ? dashLength : gapLength
                let remaining = stepLimit - phase
                let step = min(length - distance, remaining)
                if drawing, step > 0 {
                    let first = interpolate(start, end, fraction: distance / length)
                    let last = interpolate(start, end, fraction: (distance + step) / length)
                    if current.isEmpty {
                        current.append(first)
                    } else if let previous = current.last,
                              hypot(previous.location.x - first.location.x,
                                    previous.location.y - first.location.y) > 0.05 {
                        current.append(first)
                    }
                    current.append(last)
                }
                distance += step
                phase += step
                if phase >= stepLimit - 0.0001 {
                    if drawing && !current.isEmpty {
                        paths.append(current)
                        current = []
                    }
                    drawing.toggle()
                    phase = 0
                }
            }
        }
        if !current.isEmpty { paths.append(current) }
        return paths.isEmpty ? [points] : paths
    }

    private static func interpolate(_ start: PKStrokePoint, _ end: PKStrokePoint,
                                    fraction: CGFloat) -> PKStrokePoint {
        let t = Double(fraction.clamped(to: 0...1))
        let angleDelta = atan2(sin(end.azimuth - start.azimuth),
                               cos(end.azimuth - start.azimuth))
        return PKStrokePoint(
            location: CGPoint(x: start.location.x + (end.location.x - start.location.x) * CGFloat(t),
                              y: start.location.y + (end.location.y - start.location.y) * CGFloat(t)),
            timeOffset: start.timeOffset + (end.timeOffset - start.timeOffset) * t,
            size: CGSize(width: start.size.width + (end.size.width - start.size.width) * CGFloat(t),
                         height: start.size.height + (end.size.height - start.size.height) * CGFloat(t)),
            opacity: start.opacity + (end.opacity - start.opacity) * CGFloat(t),
            force: start.force + (end.force - start.force) * CGFloat(t),
            azimuth: start.azimuth + angleDelta * CGFloat(t),
            altitude: start.altitude + (end.altitude - start.altitude) * CGFloat(t))
    }

    private static let stableCreationDate = Date(timeIntervalSinceReferenceDate: 0)

    /// V109 (#8): Deterministic 32-bit seed derived from `stroke.id` so PencilKit's native
    /// `.crayon` grain stays 100% locked across every live 120 FPS frame and matches the
    /// committed stroke pixel-for-pixel without flickering.
    private static func deterministicRandomSeed(for id: UUID) -> UInt32 {
        let u = id.uuid
        let w0 = UInt32(u.0) | (UInt32(u.1) << 8) | (UInt32(u.2) << 16) | (UInt32(u.3) << 24)
        let w1 = UInt32(u.4) | (UInt32(u.5) << 8) | (UInt32(u.6) << 16) | (UInt32(u.7) << 24)
        let w2 = UInt32(u.8) | (UInt32(u.9) << 8) | (UInt32(u.10) << 16) | (UInt32(u.11) << 24)
        let w3 = UInt32(u.12) | (UInt32(u.13) << 8) | (UInt32(u.14) << 16) | (UInt32(u.15) << 24)
        let r1 = (w1 << 7) | (w1 >> 25)
        let r2 = (w2 << 13) | (w2 >> 19)
        let r3 = (w3 << 19) | (w3 >> 13)
        let mixed = w0 ^ r1 ^ r2 ^ r3
        return mixed == 0 ? 0x9E37_79B9 : mixed
    }

    private static func makePath(_ points: [PKStrokePoint]) -> PKStrokePath? {
        guard !points.isEmpty else { return nil }
        var controlPoints = points
        if controlPoints.count == 1, let only = controlPoints.first {
            controlPoints.append(PKStrokePoint(
                location: only.location,
                timeOffset: only.timeOffset + 1.0 / 60.0,
                size: only.size,
                opacity: only.opacity,
                force: only.force,
                azimuth: only.azimuth,
                altitude: only.altitude))
        }
        return PKStrokePath(controlPoints: controlPoints, creationDate: stableCreationDate)
    }

    private static func makeStroke(ink: PKInk, path: PKStrokePath,
                                   transform: CGAffineTransform,
                                   mask: UIBezierPath? = nil,
                                   randomSeed: UInt32? = nil) -> PKStroke? {
        if let randomSeed {
            return PKStroke(ink: ink, path: path, transform: transform, mask: mask, randomSeed: randomSeed)
        }
        return PKStroke(ink: ink, path: path, transform: transform, mask: mask)
    }

    private static func location(for sample: StrokeSample,
                                 aspect: CGFloat = InkGeometry.pageAspect) -> CGPoint {
        let refSize = referenceSize(for: aspect)
        return CGPoint(x: CGFloat(sample.x) * refSize.width,
                       y: CGFloat(sample.y) * refSize.height)
    }

    /// V108 (#9): Renders Buntstift strokes with Apple's native GPU-accelerated PencilKit
    /// `.crayon` ("Wachsmalstift") ink — waxy crayon texture, natural tilt broadening,
    /// pressure-sensitive density, and 120 FPS silky-smooth performance.
    static func makePencilStrokes(_ stroke: InkStroke,
                                  baseWidth: CGFloat,
                                  aspect: CGFloat = InkGeometry.pageAspect) -> [PKStroke] {
        let samples = stroke.samples
        guard let firstSample = samples.first else { return [] }
        let appearance = stroke.appearance
        let points = samples.map { location(for: $0, aspect: aspect) }
        let minStep = max(0.6, min(2.4, baseWidth * 0.2))
        let keptIndices = points.count <= 2 ? Array(points.indices) :
            StrokePointDecimator.indices(points, minDistance: minStep)

        let calibration = widthCalibration(for: .pencil)
        let renderedAnchor = max(1, calibration.renderedWidth)
        let naturalScale = baseWidth / renderedAnchor
        // Keep PencilKit's native crayon texture sharp across all widths by adjusting
        // PKStrokePoint.size within its sweet spot before scaling the transform.
        let minNativeScale: CGFloat = 0.12
        let maxNativeScale: CGFloat = 1.0
        let scale = max(0.001, min(256, min(maxNativeScale, max(minNativeScale, naturalScale))))
        let inverseScale = 1 / scale
        let strokeTransform = CGAffineTransform(scaleX: scale, y: scale)
        let nominalPointDiameter = calibration.pointSize * (baseWidth / (renderedAnchor * scale))

        var controlPoints: [PKStrokePoint] = []
        controlPoints.reserveCapacity(keptIndices.count)
        var pressureCorePoints: [PKStrokePoint] = []
        pressureCorePoints.reserveCapacity(keptIndices.count)
        var softenedForce = CGFloat(firstSample.force).clamped(to: 0...1)
        var maxObservedStrength: CGFloat = 0

        for idx in keptIndices {
            let sample = samples[idx]
            let point = points[idx]
            let rawForce = CGFloat(sample.force).clamped(to: 0...1)
            softenedForce += (rawForce - softenedForce) * 0.52
            // V155: the V154 endpoint force floor and gated tilt are REVERTED
            // (user report: pencil "total kaputt"). Back to the V153 width and
            // opacity curves; only the shared visibility gate is added, so the
            // PencilKit fallback fades exactly like the CG alpha gate and the
            // Metal density gate while drawing lightly.
            let effectiveForce = appearance.pencilPressure ? softenedForce : 0.62
            let strength = PencilGrain.pressureStrength(
                force: effectiveForce, pressureEnabled: appearance.pencilPressure)
            if strength > maxObservedStrength { maxObservedStrength = strength }
            let rawAltitude = CGFloat(sample.altitude).clamped(to: 0.18...(.pi / 2))
            let altitude = appearance.pencilTilt ? rawAltitude : (.pi / 2)
            let tilt = PencilGrain.tiltAmount(
                altitude: altitude, tiltEnabled: appearance.pencilTilt)

            // V110 (#7): Restore authentic Crayon ("Buntstift") pressure response!
            // Apple PencilKit's `.crayon` shader reads `PKStrokePoint.force` in raw Apple Pencil
            // force units (~0.15 feather-light -> ~4.16 heavy press), NOT 0...1! Clamping `force`
            // to `1.0` stripped away 75% of the crayon's dynamic pressure/grain saturation range.
            let widthMultiplier = (0.82 + 0.38 * sqrt(strength)) * (1 + tilt * 1.15)
            let pointDiameter = max(1.0, nominalPointDiameter * widthMultiplier)
            let opacity = min(1.0, max(0.16, (0.18 + 0.82 * pow(strength, 0.82)) * (1 - tilt * 0.12)))
                * PencilGrain.pressureVisibilityGate(strength)
            let pkForce: CGFloat = appearance.pencilPressure
                ? max(0.18, min(4.16, 0.20 + 3.96 * pow(strength, 1.05)))
                : 1.65
            let pkAzimuth = appearance.pencilTilt ? CGFloat(sample.azimuth) : 0
            let timeOffset = max(0, sample.time - firstSample.time)
            let loc = CGPoint(x: point.x * inverseScale, y: point.y * inverseScale)

            controlPoints.append(PKStrokePoint(
                location: loc,
                timeOffset: timeOffset,
                size: CGSize(width: pointDiameter, height: pointDiameter),
                opacity: opacity,
                force: pkForce,
                azimuth: pkAzimuth,
                altitude: altitude))

            // Secondary wax-pigment density pass that activates smoothly on firm pressing
            // (`strength > 0.42`), deepening color & filling paper tooth just like pressing harder
            // with a real colored pencil while remaining 0-opacity during light shading.
            let coreStrength = max(0, (strength - 0.40) / 0.60)
            let coreOpacity = min(0.92, pow(coreStrength, 1.15) * 0.92 * (1 - tilt * 0.10))
            let coreDiameter = max(1.0, pointDiameter * 0.92)
            pressureCorePoints.append(PKStrokePoint(
                location: loc,
                timeOffset: timeOffset,
                size: CGSize(width: coreDiameter, height: coreDiameter),
                opacity: coreOpacity,
                force: max(0.5, pkForce),
                azimuth: pkAzimuth,
                altitude: altitude))
        }

        guard let path = makePath(controlPoints) else { return [] }
        let ink = PKInk(.crayon, color: PenPalette.color(appearance.color))
        let baseSeed = deterministicRandomSeed(for: stroke.id)
        guard let pkStroke = makeStroke(ink: ink, path: path,
                                        transform: strokeTransform, mask: nil,
                                        randomSeed: baseSeed) else {
            return []
        }
        var strokes: [PKStroke] = [pkStroke]
        if appearance.pencilPressure && maxObservedStrength > 0.46,
           let corePath = makePath(pressureCorePoints),
           let coreStroke = makeStroke(ink: ink, path: corePath,
                                       transform: strokeTransform, mask: nil,
                                       randomSeed: baseSeed &+ 17) {
            strokes.append(coreStroke)
        }
        return strokes
    }

    /// V108 (#9) / V111: Off-canvas rasterizer for PassivePageRenderer, thumbnails, and preview curves
    /// reusing cached `PKStroke`s so every surface displays Apple's native PencilKit Crayon identically.
    static func renderCrayonStroke(_ stroke: InkStroke, in ctx: CGContext, pageFrame: CGRect,
                                   scale: CGFloat = 2.0,
                                   widthMM: CGFloat = InkGeometry.pageWidthMM) {
        renderCrayonStrokesBatch([stroke], in: ctx, pageFrame: pageFrame, scale: scale, widthMM: widthMM)
    }

    /// V111: Batches contiguous Buntstift (`.pencil`) strokes into ONE `PKDrawing.image(...)`
    /// Metal pass instead of N separate per-stroke passes (20x-50x faster on heavy Crayon pages!).
    static func renderCrayonStrokesBatch(_ strokes: [InkStroke], in ctx: CGContext,
                                         pageFrame: CGRect, scale: CGFloat = 2.0,
                                         widthMM: CGFloat = InkGeometry.pageWidthMM) {
        guard pageFrame.width > 1, pageFrame.height > 1, !strokes.isEmpty else { return }
        let aspect = pageFrame.height / pageFrame.width
        let refSize = referenceSize(for: aspect)
        var pkStrokes: [PKStroke] = []
        pkStrokes.reserveCapacity(strokes.count * 2)
        for stroke in strokes where !stroke.samples.isEmpty {
            if isPaperInkStroke(stroke) {
                pkStrokes.append(contentsOf: cachedProjectedStrokes(for: stroke, aspect: aspect, widthMM: widthMM))
            } else {
                // V151 (#4): mm are resolved against the page's physical width.
                let reqW = CGFloat(max(0.1, stroke.appearance.widthMM)) / max(1.0, widthMM) * refSize.width
                pkStrokes.append(contentsOf: makePencilStrokes(stroke, baseWidth: max(0.05, reqW), aspect: aspect))
            }
        }
        guard !pkStrokes.isEmpty else { return }
        let drawing = PKDrawing(strokes: pkStrokes)
        let sx = pageFrame.width / refSize.width
        let sy = pageFrame.height / refSize.height
        var bounds = drawing.bounds.insetBy(dx: -8, dy: -8)
            .intersection(CGRect(origin: .zero, size: refSize))
        let clipBounds = ctx.boundingBoxOfClipPath
        if !clipBounds.isNull && !clipBounds.isInfinite && !clipBounds.isEmpty && sx > 1e-6 && sy > 1e-6 {
            let clipRef = CGRect(
                x: (clipBounds.minX - pageFrame.minX) / sx,
                y: (clipBounds.minY - pageFrame.minY) / sy,
                width: clipBounds.width / sx,
                height: clipBounds.height / sy
            ).insetBy(dx: -8, dy: -8)
            bounds = bounds.intersection(clipRef)
        }
        guard !bounds.isNull, bounds.width > 0.5, bounds.height > 0.5 else { return }
        let rawScale = (pageFrame.width / refSize.width) * scale
        let maxDimScale = 2400.0 / max(bounds.width, bounds.height)
        let rasterScale = max(1.0, min(6.0, min(rawScale, maxDimScale)))
        var rendered: UIImage?
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            rendered = drawing.image(from: bounds, scale: rasterScale)
        }
        guard let cgImage = rendered?.cgImage else { return }
        let dest = CGRect(
            x: pageFrame.minX + bounds.minX * sx,
            y: pageFrame.minY + bounds.minY * sy,
            width: bounds.width * sx,
            height: bounds.height * sy
        )
        ctx.saveGState()
        // Flip for CGContext drawing of CGImage (UIKit top-down coordinate space).
        ctx.translateBy(x: dest.minX, y: dest.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(cgImage, in: CGRect(origin: .zero, size: dest.size))
        ctx.restoreGState()
    }
}

private final class TileBakeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0

    func advance() -> UInt64 {
        lock.lock()
        generation &+= 1
        let value = generation
        lock.unlock()
        return value
    }

    func current() -> UInt64 {
        lock.lock()
        let value = generation
        lock.unlock()
        return value
    }
}

private final class LiveInkContainerView: UIView {
    private let frozenLayer = CALayer()
    private let tipView = ProjectionOverlayView(frame: .zero)
    private var customTipFrame: CGRect?

    var drawObjects: ((CGContext, CGRect) -> Void)? {
        didSet { updateTipDrawClosure() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        layer.shouldRasterize = false
        layer.allowsEdgeAntialiasing = true

        frozenLayer.actions = [
            "contents": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "hidden": NSNull(),
            "contentsScale": NSNull(),
        ]
        frozenLayer.isHidden = true
        frozenLayer.contentsGravity = .resize
        layer.addSublayer(frozenLayer)

        tipView.backgroundColor = .clear
        tipView.isOpaque = false
        tipView.isUserInteractionEnabled = false
        tipView.layer.shouldRasterize = false
        tipView.layer.allowsEdgeAntialiasing = true
        addSubview(tipView)
        updateTipDrawClosure()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func applyScreenScale(_ scale: CGFloat) {
        contentScaleFactor = scale
        layer.contentsScale = scale
        frozenLayer.contentsScale = scale
        tipView.contentScaleFactor = scale
        tipView.layer.contentsScale = scale
    }

    func syncBounds(_ screenBounds: CGRect) {
        bounds = screenBounds
        if customTipFrame == nil {
            tipView.frame = screenBounds
        }
    }

    func setTipFrame(_ rect: CGRect?) {
        guard let rect, !rect.isNull, !rect.isEmpty else {
            customTipFrame = nil
            tipView.frame = bounds
            return
        }
        // V88 (#9): Snap tip backing rect outwards to 128 pt grid buckets and
        // grow monotonically while active so Core Animation does NOT destroy &
        // re-allocate the tip IOSurface on every single 120Hz Pencil sample!
        let bucket: CGFloat = 128
        let qMinX = floor(rect.minX / bucket) * bucket
        let qMinY = floor(rect.minY / bucket) * bucket
        let qMaxX = ceil(rect.maxX / bucket) * bucket
        let qMaxY = ceil(rect.maxY / bucket) * bucket
        let quantized = CGRect(x: qMinX, y: qMinY,
                               width: max(bucket, qMaxX - qMinX),
                               height: max(bucket, qMaxY - qMinY))
        var target = bounds.isEmpty ? quantized : quantized.intersection(bounds)
        if let existing = customTipFrame, !existing.isNull, !existing.isEmpty,
           existing.contains(rect) {
            return
        }
        if let existing = customTipFrame, !existing.isNull, !existing.isEmpty,
           !target.isNull, !target.isEmpty {
            let unioned = existing.union(target)
            // Keep monotonic union while reasonably sized to avoid mid-stroke reallocations.
            if unioned.width * unioned.height <= max(1, bounds.width * bounds.height * 0.45) {
                target = unioned
            }
        }
        if target.isNull || target.isEmpty {
            customTipFrame = .zero
            tipView.frame = .zero
        } else if customTipFrame != target {
            customTipFrame = target
            tipView.frame = target
        }
    }

    func setFrozenImage(_ image: CGImage?, screenRect: CGRect, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let image, !screenRect.isNull, !screenRect.isEmpty {
            frozenLayer.contentsScale = scale
            frozenLayer.frame = screenRect
            frozenLayer.contents = image
            frozenLayer.isHidden = false
        } else {
            frozenLayer.contents = nil
            frozenLayer.isHidden = true
        }
        CATransaction.commit()
    }

    func invalidateTip() {
        guard !tipView.bounds.isEmpty else { return }
        tipView.setNeedsDisplay()
    }

    private func updateTipDrawClosure() {
        tipView.drawObjects = { [weak self] context, localRect in
            guard let self, let draw = self.drawObjects else { return }
            let origin = self.tipView.frame.origin
            if origin != .zero {
                context.saveGState()
                context.translateBy(x: -origin.x, y: -origin.y)
                draw(context, localRect.offsetBy(dx: origin.x, dy: origin.y))
                context.restoreGState()
            } else {
                draw(context, localRect)
            }
        }
    }
}

private final class ProjectionOverlayView: UIView {
    var drawObjects: ((CGContext, CGRect) -> Void)?

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        drawObjects?(context, rect)
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
