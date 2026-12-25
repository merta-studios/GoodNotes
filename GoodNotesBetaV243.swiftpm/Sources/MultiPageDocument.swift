import UIKit

/// V103 (#16) / V105 (#22): Geometry & layout model for vertically stacked pages
/// (uniform A5 or mixed physical sizes like A3/A4/A5/A6/A7/custom imported templates)
/// inside `fingerScrollContent`. Pages are horizontally centered with a clean vertical gap.
struct DocumentPagesLayout {
    let pageSizes: [CGSize]
    let pageGap: CGFloat
    let contentWidth: CGFloat
    private let pageOriginsY: [CGFloat]
    let totalHeight: CGFloat

    init(pageCount: Int, pageSize: CGSize, pageGap: CGFloat) {
        let count = max(1, pageCount)
        self.init(pageSizes: Array(repeating: pageSize, count: count), pageGap: pageGap)
    }

    init(pageSizes: [CGSize], pageGap: CGFloat) {
        let safeSizes = pageSizes.isEmpty ? [CGSize(width: 1, height: InkGeometry.pageAspect)] : pageSizes
        self.pageSizes = safeSizes
        self.pageGap = pageGap
        self.contentWidth = safeSizes.reduce(CGFloat(1)) { max($0, $1.width) }
        var origins: [CGFloat] = []
        origins.reserveCapacity(safeSizes.count)
        var y: CGFloat = 0
        for (i, sz) in safeSizes.enumerated() {
            origins.append(y)
            y += max(1, sz.height)
            if i + 1 < safeSizes.count { y += pageGap }
        }
        self.pageOriginsY = origins
        self.totalHeight = max(1, y)
    }

    var pageCount: Int { pageSizes.count }
    var pageSize: CGSize { pageSizes.first ?? CGSize(width: 1, height: InkGeometry.pageAspect) }

    var contentSize: CGSize {
        CGSize(width: contentWidth, height: totalHeight)
    }

    func localRect(forPage index: Int) -> CGRect {
        let clamped = max(0, min(pageSizes.count - 1, index))
        let sz = pageSizes[clamped]
        let x = (contentWidth - sz.width) * 0.5
        return CGRect(x: x, y: pageOriginsY[clamped], width: sz.width, height: sz.height)
    }

    /// Returns the page index whose span best matches `localY` in `fingerScrollContent`.
    func pageIndex(containingLocalY y: CGFloat) -> Int {
        guard pageSizes.count > 1 else { return 0 }
        if y <= 0 { return 0 }
        // Binary search by top origin
        var lo = 0
        var hi = pageSizes.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if pageOriginsY[mid] - pageGap * 0.5 <= y {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return max(0, min(pageSizes.count - 1, lo))
    }

    /// Returns the inclusive page index range intersecting `[minY, maxY]` plus `prefetch` pages.
    func visiblePageRange(minY: CGFloat, maxY: CGFloat, prefetch: Int = 3) -> ClosedRange<Int> {
        guard !pageSizes.isEmpty else { return 0...0 }
        let firstHit = pageIndex(containingLocalY: minY)
        let lastHit = pageIndex(containingLocalY: max(minY, maxY))
        let first = max(0, firstHit - prefetch)
        let last = min(pageSizes.count - 1, lastHit + prefetch)
        if first > last { return 0...0 }
        return first...last
    }

    /// V104 (#14): Returns the page index with the LARGEST vertical overlap inside `[minY, maxY]`.
    func mostVisiblePageIndex(minY: CGFloat, maxY: CGFloat) -> Int {
        guard pageSizes.count > 1 else { return 0 }
        let range = visiblePageRange(minY: minY, maxY: maxY, prefetch: 1)
        var bestIndex = pageIndex(containingLocalY: (minY + maxY) * 0.5)
        var bestOverlap: CGFloat = -1
        for idx in range {
            let r = localRect(forPage: idx)
            let overlap = max(0, min(maxY, r.maxY) - max(minY, r.minY))
            if overlap > bestOverlap {
                bestOverlap = overlap
                bestIndex = idx
            }
        }
        return bestIndex
    }

    /// V118: Widest page currently inside `[minY, maxY]` — the rule that decides how far the user
    /// may zoom out. Only the pages REALLY on screen count (no prefetch), because the zoom limit
    /// has to follow what the eye sees, not a page that happens to be near.
    ///
    /// Returns nil when no page intersects the band (caller falls back to the active page).
    func widestVisiblePageSize(minY: CGFloat, maxY: CGFloat) -> CGSize? {
        guard !pageSizes.isEmpty else { return nil }
        let range = visiblePageRange(minY: minY, maxY: maxY, prefetch: 0)
        // V120: A page must be GENUINELY on screen, not just grazing an edge with a few points.
        // Taking the 1-point overlap as "visible" meant that slowly scrolling a wide sheet off
        // flipped the zoom-out limit the instant its last pixel touched the viewport — and back
        // again one frame later. That flip-flop was the visible "constant jumping".
        let bandHeight = max(1, maxY - minY)
        let minOverlap = max(120, bandHeight * 0.18)
        var widest: CGSize?
        for idx in range {
            let r = localRect(forPage: idx)
            let overlap = min(maxY, r.maxY) - max(minY, r.minY)
            guard overlap >= minOverlap else { continue }
            if widest == nil || r.width > (widest?.width ?? 0) {
                widest = r.size
            }
        }
        // Nothing qualifies (e.g. exactly between two pages): fall back to the nearest page so
        // the limit never collapses to nil mid-scroll.
        guard widest == nil else { return widest }
        let near = localRect(forPage: pageIndex(containingLocalY: (minY + maxY) * 0.5))
        return near.size
    }

    /// V107 (#7): Returns the horizontal `[minX, maxX]` envelope in `fingerScrollContent` coordinates
    /// across ALL pages currently intersecting `[minY, maxY]` (falling back to the nearest page).
    /// Used so narrow pages above/below wide pages NEVER leave the user stranded in empty gray space!
    func visibleHorizontalSpan(minY: CGFloat, maxY: CGFloat) -> (minX: CGFloat, maxX: CGFloat) {
        guard !pageSizes.isEmpty else { return (0, contentWidth) }
        var lo = CGFloat.greatestFiniteMagnitude
        var hi = -CGFloat.greatestFiniteMagnitude
        let range = visiblePageRange(minY: minY, maxY: maxY, prefetch: 0)
        for idx in range {
            let r = localRect(forPage: idx)
            if r.maxY >= minY && r.minY <= maxY {
                lo = min(lo, r.minX)
                hi = max(hi, r.maxX)
            }
        }
        if lo <= hi { return (lo, hi) }
        let fallback = localRect(forPage: pageIndex(containingLocalY: (minY + maxY) * 0.5))
        return (fallback.minX, fallback.maxX)
    }
}

/// V103 (#16) / V104 (#14) / V107 (#3): Recycled lightweight view representing a non-active visible
/// page in the vertical document stack. Empty pages allocate 0 bytes of bitmap backing.
/// Shadows live in a dedicated `pageShadowsContainer` strictly behind ALL pages so no page
/// (active or passive) can ever cast a drop shadow onto a neighboring page!
enum MultiPageShadowStyle {
    static let radius: CGFloat = 11
    static let offset: CGSize = CGSize(width: 0, height: 9)
    static func opacity(dark: Bool) -> Float { dark ? 0.45 : 0.21 }

    static func apply(to layer: CALayer, dark: Bool) {
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOffset = offset
        layer.shadowRadius = radius
        layer.shadowOpacity = opacity(dark: dark)
    }

    static func clear(from layer: CALayer) {
        layer.shadowOpacity = 0
        layer.shadowPath = nil
    }
}

/// V107 (#3): Dedicated shadow-casting backdrop placed strictly BEHIND all opaque page surfaces
/// inside `fingerScrollContent` so every page casts a uniform drop shadow onto the canvas background
/// without EVER casting a shadow onto pages above or below it!
final class PageShadowBackdropView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        isUserInteractionEnabled = false
        MultiPageShadowStyle.apply(to: layer, dark: false)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func applyTheme(dark: Bool) {
        MultiPageShadowStyle.apply(to: layer, dark: dark)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.shadowPath = UIBezierPath(rect: bounds).cgPath
    }
}

final class PassivePageSlotView: UIView {
    var pageIndex: Int = -1
    var renderedRevision: UInt64 = 0
    var renderedBucketWidth: Int = 0
    var pendingRequestToken: UInt64 = 0

    /// V110 (#3): Native `CATiledLayer` paper template surface beneath the passive ink bitmap
    /// so lined/grid/dotted/staff/imported page templates stay razor-sharp at ALL zoom levels
    /// on unfocused pages and hairlines never vanish!
    private(set) var templateView = PageTemplateBackgroundView(frame: .zero)
    let imageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        isUserInteractionEnabled = false
        MultiPageShadowStyle.clear(from: layer)

        templateView.isUserInteractionEnabled = false
        addSubview(templateView)

        imageView.backgroundColor = .clear
        imageView.isOpaque = false
        imageView.contentMode = .scaleToFill
        imageView.clipsToBounds = true
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func applyTheme(dark: Bool) {
        // Shadow lives in `pageShadowsContainer` behind all pages (zero inter-page shadow bleed!).
        MultiPageShadowStyle.clear(from: layer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        templateView.frame = bounds
        imageView.frame = bounds
    }

    // V159 (P5): REUSE the tiled backing instead of replacing it. Removing a
    // CATiledLayer and inserting a fresh one showed the empty layer for a
    // frame (the focus flicker, also on the outgoing/incoming passive slots
    // during a focus switch). The view now switches its template in place and
    // invalidates its tiles — the solid paper-coloured backing covers the gap.
    func setTemplateWithoutStaleTiles(_ template: PageTemplateDescriptor) {
        guard templateView.template != template else { return }
        templateView.template = template
        templateView.frame = bounds
    }

    func prepareForReuse() {
        pageIndex = -1
        renderedRevision = 0
        renderedBucketWidth = 0
        pendingRequestToken = 0
        imageView.image = nil
        // Retain the template identity so the next assignment can retire
        // its tiled layer if the recycled slot belongs to another template.
    }
}

/// V103 (#16): Bounded-LRU async bitmap cache for passive pages so scrolling smoothly through
/// 100 written A5 pages stays at 120 Hz and under ~40 MB of RAM.
final class PageRenderCache {
    struct CacheKey: Hashable {
        /// V197 (#3): Rendered bitmaps are document-scoped. Fast Bar-1 tab switches used to
        /// collide on `(pageIndex, revision)` across documents (every tab apply resets revisions
        /// to 1), so non-focused pages showed pages of the OLD document. The document identity
        /// in every key closes that hole.
        let documentID: UUID
        let pageIndex: Int
        let revision: UInt64
        let bucketWidth: Int
        let inkOnly: Bool
    }

    /// V197 (#3): Identity of the document the cache currently serves. Changing it purges every
    /// entry and orphans all in-flight renders of the previous document (their captured keys and
    /// completion guards carry the old id, so late results can never paint into the new one).
    var ownerDocumentID: UUID {
        didSet {
            guard ownerDocumentID != oldValue else { return }
            purgeAll()
        }
    }

    private func makeKey(pageIndex: Int, revision: UInt64, bucketWidth: Int, inkOnly: Bool) -> CacheKey {
        CacheKey(documentID: ownerDocumentID, pageIndex: pageIndex, revision: revision,
                 bucketWidth: bucketWidth, inkOnly: inkOnly)
    }

    private let maxEntries: Int
    private var entries: [CacheKey: UIImage] = [:]
    private var lruOrder: [CacheKey] = []
    private let renderQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "de.merta.goodnotes.passivePageRender"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 4
        return q
    }()
    /// V201 (#1): in-flight renders keyed by the FULL `CacheKey` — a quick-bucket pass and
    /// the full-bucket upgrade of the same page render CONCURRENTLY (queue runs 2 ops) and
    /// never cancel each other; only identical keys coalesce.
    private var inFlightOperations: [CacheKey: Operation] = [:]
    private var inFlightCompletions: [CacheKey: [(UIImage?) -> Void]] = [:]
    private var memoryObserver: NSObjectProtocol?

    init(maxEntries: Int = 20) {
        self.maxEntries = maxEntries
        self.ownerDocumentID = UUID()
        memoryObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.purgeAll()
        }
    }

    deinit {
        if let memoryObserver {
            NotificationCenter.default.removeObserver(memoryObserver)
        }
        renderQueue.cancelAllOperations()
    }

    static func bucketWidth(forPixelWidth px: CGFloat) -> Int {
        // V105 (#9) / V112: Minimum 1440px Retina tier so passive pages stay razor-sharp
        // immediately after losing focus both at 1x overview and when zoomed in.
        if px <= 1440 { return 1440 }
        if px <= 2048 { return 2048 }
        return 2600
    }

    func cachedImage(pageIndex: Int, revision: UInt64, bucketWidth: Int, inkOnly: Bool = false) -> UIImage? {
        let key = makeKey(pageIndex: pageIndex, revision: revision, bucketWidth: bucketWidth, inkOnly: inkOnly)
        if let img = entries[key] {
            touch(key)
            return img
        }
        // Fallback: return the highest-resolution cached image for the exact same page+revision+mode
        // immediately while a sharper bucket renders in the background (zero white flash).
        var bestKey: CacheKey?
        var bestImg: UIImage?
        for (existingKey, img) in entries where existingKey.documentID == ownerDocumentID &&
            existingKey.pageIndex == pageIndex &&
            existingKey.revision == revision && existingKey.inkOnly == inkOnly {
            if bestKey == nil || existingKey.bucketWidth > bestKey!.bucketWidth {
                bestKey = existingKey
                bestImg = img
            }
        }
        if let bestKey, let bestImg {
            touch(bestKey)
            return bestImg
        }
        return nil
    }

    /// V111: Returns any previously rendered image for `pageIndex` + `inkOnly` (even from a prior
    /// revision) as an instant 0 ms placeholder while an async Retina render upgrades it off-main.
    func latestCachedImage(pageIndex: Int, inkOnly: Bool = false) -> UIImage? {
        var bestKey: CacheKey?
        var bestImg: UIImage?
        for (existingKey, img) in entries where existingKey.documentID == ownerDocumentID &&
            existingKey.pageIndex == pageIndex &&
            existingKey.inkOnly == inkOnly {
            if bestKey == nil || existingKey.revision > bestKey!.revision ||
                (existingKey.revision == bestKey!.revision && existingKey.bucketWidth > bestKey!.bucketWidth) {
                bestKey = existingKey
                bestImg = img
            }
        }
        return bestImg
    }

    func store(_ image: UIImage, pageIndex: Int, revision: UInt64, bucketWidth: Int, inkOnly: Bool = false) {
        store(image, key: makeKey(pageIndex: pageIndex, revision: revision,
                                  bucketWidth: bucketWidth, inkOnly: inkOnly))
    }

    /// V197 (#3): stores under the FULL captured key (document-scoped), so a render that was
    /// started for one document can never land in another document's page slot.
    private func store(_ image: UIImage, key: CacheKey) {
        let pageIndex = key.pageIndex
        let revision = key.revision
        // Drop stale revisions for this page index first (same document only).
        let staleKeys = entries.keys.filter {
            $0.documentID == key.documentID && $0.pageIndex == pageIndex && $0.revision != revision
        }
        for stale in staleKeys {
            entries.removeValue(forKey: stale)
            lruOrder.removeAll { $0 == stale }
        }
        entries[key] = image
        touch(key)
        trimIfNeeded()
    }

    func invalidate(pageIndex: Int) {
        for (key, op) in inFlightOperations
        where key.documentID == ownerDocumentID && key.pageIndex == pageIndex {
            op.cancel()
            inFlightOperations.removeValue(forKey: key)
            inFlightCompletions.removeValue(forKey: key)
        }
        let keys = entries.keys.filter {
            $0.documentID == ownerDocumentID && $0.pageIndex == pageIndex
        }
        for key in keys {
            entries.removeValue(forKey: key)
            lruOrder.removeAll { $0 == key }
        }
    }

    func cancelRender(forPage pageIndex: Int) {
        for (key, op) in inFlightOperations
        where key.documentID == ownerDocumentID && key.pageIndex == pageIndex {
            op.cancel()
            inFlightOperations.removeValue(forKey: key)
            inFlightCompletions.removeValue(forKey: key)
        }
    }

    func invalidateAll() {
        purgeAll()
    }

    func purgeAll() {
        renderQueue.cancelAllOperations()
        inFlightOperations.removeAll()
        inFlightCompletions.removeAll()
        entries.removeAll()
        lruOrder.removeAll()
    }

    func requestRender(pageIndex: Int,
                       revision: UInt64,
                       strokes: [InkStroke],
                       template: PageTemplateDescriptor = .defaultBlankA5,
                       bucketWidth: Int,
                       inkOnly: Bool = false,
                       completion: @escaping (UIImage?) -> Void) {
        let key = makeKey(pageIndex: pageIndex, revision: revision, bucketWidth: bucketWidth, inkOnly: inkOnly)
        if let hit = entries[key] {
            touch(key)
            completion(hit)
            return
        }
        // V109 (#4): If this exact `(pageIndex, revision, bucketWidth, inkOnly)` is already
        // rendering, coalesce the completion callback instead of restarting the render loop.
        // V201 (#1): in-flight renders are tracked PER KEY — a same-page request at another
        // bucket (quick preview + full upgrade) must NEVER cancel the running one. The old
        // per-page slot cancelled every preview just as the full request arrived, so fast
        // scrolling kept blanking pages ("Seiten tauchen verzögert auf").
        if let existing = inFlightOperations[key], !existing.isCancelled {
            inFlightCompletions[key, default: []].append(completion)
            return
        }
        inFlightCompletions[key] = [completion]
        let op = BlockOperation()
        op.addExecutionBlock { [weak op, weak self] in
            guard let op, !op.isCancelled else { return }
            let pixelW = CGFloat(bucketWidth)
            let pixelH = ceil(pixelW * template.aspectRatio)
            let rendered: UIImage? = autoreleasepool {
                PassivePageRenderer.render(
                    strokes: strokes,
                    template: template,
                    pixelSize: CGSize(width: pixelW, height: pixelH),
                    includeTemplate: !inkOnly)
            }
            guard !op.isCancelled else { return }
            DispatchQueue.main.async {
                guard let self, !op.isCancelled else { return }
                let callbacks: [(UIImage?) -> Void]
                if self.inFlightOperations[key] === op {
                    self.inFlightOperations.removeValue(forKey: key)
                    callbacks = self.inFlightCompletions.removeValue(forKey: key) ?? []
                } else {
                    callbacks = []
                }
                if let rendered {
                    self.store(rendered, key: key)
                }
                // V197 (#3): never deliver one document's bitmap into another document's slots —
                // this was the fast-tab-switch bug ("Seiten des alten Dokuments" auf
                // nicht-fokussierten Seiten). Renders of the previous document are dropped here.
                guard self.ownerDocumentID == key.documentID else { return }
                for cb in callbacks {
                    cb(rendered)
                }
            }
        }
        inFlightOperations[key] = op
        renderQueue.addOperation(op)
    }

    private func touch(_ key: CacheKey) {
        if let idx = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(key)
    }

    private func trimIfNeeded() {
        while lruOrder.count > maxEntries {
            let evicted = lruOrder.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }
}

/// Pure, thread-safe page snapshot renderer working strictly on immutable `[InkStroke]` values.
enum PassivePageRenderer {
    static func render(strokes: [InkStroke],
                       template: PageTemplateDescriptor = .defaultBlankA5,
                       pixelSize: CGSize,
                       includeTemplate: Bool = true) -> UIImage? {
        guard pixelSize.width >= 8, pixelSize.height >= 8 else { return nil }
        if !includeTemplate && strokes.isEmpty { return nil }
        // V114: Render ink layers directly via the Native Metal GPU Vector Engine (4× MSAA)
        // for 100% visual parity (including Option-A Metal GPU Crayon!) across active pages,
        // passive scrolled pages, sidebar thumbnails, and exports!
        if MetalInkContext.shared != nil {
            if !includeTemplate {
                return MetalVectorCanvasView.renderOffscreenSnapshot(
                    strokes: strokes,
                    aspect: template.aspectRatio,
                    pixelSize: pixelSize,
                    widthMM: template.physicalSizeMM.width,
                    template: template
                )
            }
            let metalInk = strokes.isEmpty ? nil : MetalVectorCanvasView.renderOffscreenSnapshot(
                strokes: strokes,
                aspect: template.aspectRatio,
                pixelSize: pixelSize,
                widthMM: template.physicalSizeMM.width,
                template: template
            )
            let format = UIGraphicsImageRendererFormat()
            format.opaque = true
            format.scale = 1
            return UIGraphicsImageRenderer(size: pixelSize, format: format).image { renderer in
                let ctx = renderer.cgContext
                let frame = CGRect(origin: .zero, size: pixelSize)
                let refW: CGFloat = 720.0
                let refH = refW * (frame.height / max(0.001, frame.width))
                ctx.saveGState()
                ctx.scaleBy(x: frame.width / refW, y: frame.height / refH)
                PageTemplateRenderer.draw(template: template, in: ctx,
                                          frame: CGRect(x: 0, y: 0, width: refW, height: refH))
                ctx.restoreGState()
                metalInk?.draw(in: frame)
            }
        }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = includeTemplate
        format.scale = 1
        return UIGraphicsImageRenderer(size: pixelSize, format: format).image { renderer in
            let ctx = renderer.cgContext
            let frame = CGRect(origin: .zero, size: pixelSize)
            if includeTemplate {
                let refW: CGFloat = 720.0
                let refH = refW * (frame.height / max(0.001, frame.width))
                ctx.saveGState()
                ctx.scaleBy(x: frame.width / refW, y: frame.height / refH)
                PageTemplateRenderer.draw(template: template, in: ctx,
                                          frame: CGRect(x: 0, y: 0, width: refW, height: refH))
                ctx.restoreGState()
            } else {
                ctx.clear(frame)
            }
            guard !strokes.isEmpty else { return }

            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            var collapsedNoteIDs: Set<UUID> = []
            for s in strokes where s.isNote && s.noteCollapsed {
                collapsedNoteIDs.insert(s.id)
            }

            var buckets: [[InkStroke]] = [[], [], [], []]
            for stroke in strokes {
                if let parent = stroke.noteParent, collapsedNoteIDs.contains(parent) {
                    continue
                }
                buckets[visualLayer(for: stroke)].append(stroke)
            }

            let noteParents = noteParentMap(strokes)
            for bucket in buckets {
                // V151 (#4): passive-page ink uses THIS template's physical width.
                drawStrokeList(bucket, in: ctx, frame: frame, scale: 1.0,
                               widthMM: template.physicalSizeMM.width,
                               noteParents: noteParents)
            }
        }
    }

    /// V185 (#5): High-precision vector export renderer used by BOTH PDF and 600 DPI PNG export.
    /// Draws true infinite-resolution vector templates, CoreGraphics `VectorStrokeCache` ink paths,
    /// vector shapes/arrowheads, vector tables, CoreText text boxes, sticky notes, and full-res
    /// embedded images directly into `ctx`. Only contiguous `.pencil` (crayon/Wachsmalstift)
    /// batches are rasterized via the Metal GPU at `crayonPixelSize` (up to 6144 px) for exact
    /// grain parity with the live canvas.
    static func drawVectorExportPage(
        strokes: [InkStroke],
        template: PageTemplateDescriptor,
        in ctx: CGContext,
        frame: CGRect,
        includeTemplate: Bool,
        opaqueBackgroundWhenNoTemplate: Bool,
        crayonPixelSize: CGSize
    ) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.interpolationQuality = .high
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        if includeTemplate {
            let refW: CGFloat = 720.0
            let refH = refW * (frame.height / max(0.001, frame.width))
            ctx.saveGState()
            ctx.translateBy(x: frame.minX, y: frame.minY)
            ctx.scaleBy(x: frame.width / refW, y: frame.height / refH)
            PageTemplateRenderer.draw(template: template, in: ctx,
                                      frame: CGRect(x: 0, y: 0, width: refW, height: refH))
            ctx.restoreGState()
        } else if opaqueBackgroundWhenNoTemplate {
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(frame)
        } else {
            ctx.clear(frame)
        }

        guard !strokes.isEmpty else { return }

        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        var collapsedNoteIDs: Set<UUID> = []
        for s in strokes where s.isNote && s.noteCollapsed {
            collapsedNoteIDs.insert(s.id)
        }

        var buckets: [[InkStroke]] = [[], [], [], []]
        for stroke in strokes {
            if let parent = stroke.noteParent, collapsedNoteIDs.contains(parent) {
                continue
            }
            buckets[visualLayer(for: stroke)].append(stroke)
        }

        let noteParents = noteParentMap(strokes)
        let widthMM = template.physicalSizeMM.width
        let aspect = max(0.05, template.aspectRatio)
        let hasMetal = MetalInkContext.shared != nil

        for bucket in buckets {
            guard !bucket.isEmpty else { continue }
            var pendingCrayon: [InkStroke] = []
            func flushCrayon() {
                guard !pendingCrayon.isEmpty else { return }
                let batch = pendingCrayon
                pendingCrayon.removeAll(keepingCapacity: true)
                autoreleasepool {
                    if hasMetal,
                       let crayonImg = MetalVectorCanvasView.renderOffscreenSnapshot(
                           strokes: batch,
                           aspect: aspect,
                           pixelSize: crayonPixelSize,
                           widthMM: widthMM,
                           template: template,
                           maxEdge: 6144
                       ) {
                        crayonImg.draw(in: frame)
                    } else {
                        PencilKitProjectionView.renderCrayonStrokesBatch(
                            batch, in: ctx, pageFrame: frame, scale: 4.0, widthMM: widthMM)
                    }
                }
            }
            for stroke in bucket {
                let isBatchableCrayon = stroke.tool == .pencil &&
                    !stroke.isClosedFragment &&
                    !stroke.isNote && !stroke.isImage && !stroke.isText && !stroke.isTable &&
                    stroke.noteParent == nil && !stroke.samples.isEmpty &&
                    !(stroke.appearance.hideOutline && stroke.isClosedGeometricShape) &&
                    !(stroke.appearance.fillOpacity > 0 && (stroke.isClosedFragment || stroke.shape != nil)) &&
                    stroke.shape?.hasArrowheads != true
                if isBatchableCrayon {
                    pendingCrayon.append(stroke)
                } else {
                    flushCrayon()
                    drawStrokeWithNoteClip(stroke, in: ctx, frame: frame, widthMM: widthMM,
                                           forExport: true, noteParents: noteParents)
                }
            }
            flushCrayon()
        }
    }

    private static func noteParentMap(_ strokes: [InkStroke]) -> [UUID: InkStroke] {
        var result: [UUID: InkStroke] = [:]
        for stroke in strokes where stroke.isNote {
            result[stroke.id] = stroke
        }
        return result
    }

    /// Draw one object with the same open-note silhouette clip used by the live
    /// canvas and Metal scene.  The model coordinates remain untouched.
    private static func drawStrokeWithNoteClip(
        _ stroke: InkStroke, in ctx: CGContext, frame: CGRect,
        widthMM: CGFloat, forExport: Bool,
        noteParents: [UUID: InkStroke]
    ) {
        guard let parentID = stroke.noteParent, let parent = noteParents[parentID] else {
            drawStroke(stroke, in: ctx, frame: frame, widthMM: widthMM, forExport: forExport)
            return
        }
        guard !parent.noteCollapsed else { return }
        let box = StickyNoteGeometry.rect(parent)
        let parentRect = CGRect(
            x: frame.minX + box.minX * frame.width,
            y: frame.minY + box.minY * frame.height,
            width: box.width * frame.width,
            height: box.height * frame.height)
        ctx.saveGState()
        ctx.beginPath()
        ctx.addPath(StickyNoteGeometry.sheetPath(
            in: parentRect, collapsed: false, frameWidth: frame.width).cgPath)
        ctx.clip(using: .evenOdd)
        drawStroke(stroke, in: ctx, frame: frame, widthMM: widthMM, forExport: forExport)
        ctx.restoreGState()
    }

    /// V111: Coalesces contiguous paper Buntstift (`.pencil`) strokes into a single GPU
    /// `PKDrawing` batch pass instead of N separate per-stroke Metal renders (20x-50x faster!).
    private static func drawStrokeList(_ list: [InkStroke], in ctx: CGContext,
                                       frame: CGRect, scale: CGFloat,
                                       widthMM: CGFloat,
                                       noteParents: [UUID: InkStroke]) {
        guard !list.isEmpty else { return }
        var pendingCrayon: [InkStroke] = []
        func flushCrayon() {
            guard !pendingCrayon.isEmpty else { return }
            PencilKitProjectionView.renderCrayonStrokesBatch(
                pendingCrayon, in: ctx, pageFrame: frame, scale: scale, widthMM: widthMM)
            pendingCrayon.removeAll(keepingCapacity: true)
        }
        for stroke in list {
            let isBatchableCrayon = stroke.tool == .pencil &&
                !stroke.isClosedFragment &&
                !stroke.isNote && !stroke.isImage && !stroke.isText && !stroke.isTable &&
                stroke.noteParent == nil && !stroke.samples.isEmpty &&
                !(stroke.appearance.hideOutline && stroke.isClosedGeometricShape) &&
                !(stroke.appearance.fillOpacity > 0 && (stroke.isClosedFragment || stroke.shape != nil)) &&
                stroke.shape?.hasArrowheads != true
            if isBatchableCrayon {
                pendingCrayon.append(stroke)
            } else {
                flushCrayon()
                drawStrokeWithNoteClip(stroke, in: ctx, frame: frame, widthMM: widthMM,
                                       forExport: false, noteParents: noteParents)
            }
        }
        flushCrayon()
    }

    /// V108 (#1): Viewport-cropped high-resolution renderer for live Undo/Redo scrubbing.
    /// Renders ONLY the visible region of the active page at full `screenScale * zoom`
    /// so scrubbing stays razor-sharp even when deeply zoomed in (zero blur, fast off-main bake!).
    static func renderCrop(strokes: [InkStroke],
                           template: PageTemplateDescriptor = .defaultBlankA5,
                           pageSize: CGSize,
                           cropRectInPage: CGRect,
                           scale: CGFloat) -> UIImage? {
        guard pageSize.width >= 4, pageSize.height >= 4,
              cropRectInPage.width >= 4, cropRectInPage.height >= 4 else { return nil }
        let safeScale = max(1.0, min(scale, min(16.0, 2400.0 / max(cropRectInPage.width, cropRectInPage.height))))
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = safeScale
        let pageFrame = CGRect(origin: .zero, size: pageSize)
        return UIGraphicsImageRenderer(size: cropRectInPage.size, format: format).image { renderer in
            let ctx = renderer.cgContext
            ctx.translateBy(x: -cropRectInPage.minX, y: -cropRectInPage.minY)
            PageTemplateRenderer.draw(template: template, in: ctx, frame: pageFrame)
            guard !strokes.isEmpty else { return }

            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            var collapsedNoteIDs: Set<UUID> = []
            for s in strokes where s.isNote && s.noteCollapsed {
                collapsedNoteIDs.insert(s.id)
            }

            // AABB cull in normalized page coordinates to keep zoomed renders sub-10ms.
            let padX = max(0.03, 24.0 / pageSize.width)
            let padY = max(0.03, 24.0 / pageSize.height)
            let normCrop = CGRect(
                x: cropRectInPage.minX / pageSize.width - padX,
                y: cropRectInPage.minY / pageSize.height - padY,
                width: cropRectInPage.width / pageSize.width + padX * 2,
                height: cropRectInPage.height / pageSize.height + padY * 2)

            var buckets: [[InkStroke]] = [[], [], [], []]
            for stroke in strokes {
                if let parent = stroke.noteParent, collapsedNoteIDs.contains(parent) {
                    continue
                }
                if !stroke.isNote && !stroke.isImage && !stroke.isText && !stroke.isTable &&
                    !strokeIntersects(stroke,
                                      minX: Double(normCrop.minX),
                                      maxX: Double(normCrop.maxX),
                                      minY: Double(normCrop.minY),
                                      maxY: Double(normCrop.maxY)) {
                    continue
                }
                buckets[visualLayer(for: stroke)].append(stroke)
            }

                let noteParents = noteParentMap(strokes)
                for bucket in buckets {
                    drawStrokeList(bucket, in: ctx, frame: pageFrame, scale: safeScale,
                                   widthMM: template.physicalSizeMM.width,
                                   noteParents: noteParents)
                }
        }
    }

    /// V104 (#16): High-speed AABB-culled slice renderer for Zoom View Mode (and its blue
    /// auto-advance preview). Renders the exact document rectangle `docRect` (in page-width
    /// normalized units, spanning 1 or 2 adjacent pages seamlessly) into `outputSize` at `scale`.
    static func renderDocumentSlice(pages: [NotebookPage],
                                    pageGapNorm: CGFloat,
                                    docRect: CGRect,
                                    outputSize: CGSize,
                                    scale: CGFloat,
                                    darkCanvas: Bool,
                                    hiddenStrokeIDs: Set<UUID> = [],
                                    pageDocRects: [CGRect]? = nil,
                                    onlyPageIndex: Int? = nil) -> UIImage? {
        guard outputSize.width >= 4, outputSize.height >= 4,
              docRect.width > 0.0001, docRect.height > 0.0001, !pages.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = max(1, min(3, scale))
        let pxPerDocUnitX = outputSize.width / docRect.width
        let pxPerDocUnitY = outputSize.height / docRect.height

        return UIGraphicsImageRenderer(size: outputSize, format: format).image { renderer in
            let ctx = renderer.cgContext
            let backdropColor = darkCanvas
                ? UIColor(red: 0.065, green: 0.077, blue: 0.071, alpha: 1)
                : UIColor(red: 0.92, green: 0.93, blue: 0.92, alpha: 1)
            ctx.setFillColor(backdropColor.cgColor)
            ctx.fill(CGRect(origin: .zero, size: outputSize))

            let hasExplicitRects = (pageDocRects?.count == pages.count)
            var fallbackRects: [CGRect] = []
            if !hasExplicitRects {
                fallbackRects.reserveCapacity(pages.count)
                var curY: CGFloat = 0
                for page in pages {
                    let h = max(0.05, page.template.aspectRatio)
                    fallbackRects.append(CGRect(x: 0, y: curY, width: 1.0, height: h))
                    curY += h + pageGapNorm
                }
            }
            let pageRange: ClosedRange<Int> = 0...(pages.count - 1)

            for pIdx in pageRange {
                if let only = onlyPageIndex, pIdx != only { continue }
                let pDocRect: CGRect
                if let explicit = pageDocRects, explicit.indices.contains(pIdx) {
                    pDocRect = explicit[pIdx]
                } else {
                    pDocRect = fallbackRects[pIdx]
                }
                guard pDocRect.intersects(docRect) else { continue }
                let pageScreenRect = CGRect(
                    x: (pDocRect.minX - docRect.minX) * pxPerDocUnitX,
                    y: (pDocRect.minY - docRect.minY) * pxPerDocUnitY,
                    width: pDocRect.width * pxPerDocUnitX,
                    height: pDocRect.height * pxPerDocUnitY)
                guard pageScreenRect.intersects(CGRect(origin: .zero, size: outputSize)) else { continue }

                // Page sheet template clipped cleanly to page bounds
                // Draw in canonical 720pt reference width and scale into pageScreenRect so
                // line/dot thicknesses match the live Zoom Area template view identically.
                ctx.saveGState()
                ctx.clip(to: pageScreenRect)
                let refW: CGFloat = 720.0
                let refH = refW * (pageScreenRect.height / max(0.001, pageScreenRect.width))
                ctx.saveGState()
                ctx.translateBy(x: pageScreenRect.minX, y: pageScreenRect.minY)
                ctx.scaleBy(x: pageScreenRect.width / refW, y: pageScreenRect.height / refH)
                PageTemplateRenderer.draw(template: pages[pIdx].template,
                                          in: ctx,
                                          frame: CGRect(x: 0, y: 0, width: refW, height: refH))
                ctx.restoreGState()

                let strokes = pages[pIdx].strokes
                if !strokes.isEmpty {
                    ctx.setAllowsAntialiasing(true)
                    ctx.setShouldAntialias(true)
                    ctx.setLineCap(.round)
                    ctx.setLineJoin(.round)

                    // Visible normalized rect within page `pIdx` (with margin for thick strokes)
                    let padX = 0.05
                    let padY = 0.05
                    let pageW = max(0.001, pDocRect.width)
                    let pageH = max(0.001, pDocRect.height)
                    let visPageMinX = Double((docRect.minX - pDocRect.minX) / pageW) - padX
                    let visPageMaxX = Double((docRect.maxX - pDocRect.minX) / pageW) + padX
                    let visPageMinY = Double((docRect.minY - pDocRect.minY) / pageH) - padY
                    let visPageMaxY = Double((docRect.maxY - pDocRect.minY) / pageH) + padY

                    var collapsedNoteIDs: Set<UUID> = []
                    for s in strokes where s.isNote && s.noteCollapsed {
                        collapsedNoteIDs.insert(s.id)
                    }

                    // Filter visible strokes by fast normalized AABB before layering
                    var buckets: [[InkStroke]] = [[], [], [], []]
                    for stroke in strokes {
                        if hiddenStrokeIDs.contains(stroke.id) { continue }
                        if let parent = stroke.noteParent, collapsedNoteIDs.contains(parent) { continue }
                        if !strokeIntersects(stroke, minX: visPageMinX, maxX: visPageMaxX,
                                             minY: visPageMinY, maxY: visPageMaxY) {
                            continue
                        }
                        buckets[visualLayer(for: stroke)].append(stroke)
                    }
                    let noteParents = noteParentMap(strokes)
                    for bucket in buckets {
                        // V151 (#4): zoom slice renders may span formats — use each page's own width.
                        drawStrokeList(bucket, in: ctx, frame: pageScreenRect, scale: format.scale,
                                       widthMM: pages[pIdx].template.physicalSizeMM.width,
                                       noteParents: noteParents)
                    }
                }
                ctx.restoreGState()
            }
        }
    }

    private static func strokeIntersects(_ stroke: InkStroke,
                                         minX: Double, maxX: Double,
                                         minY: Double, maxY: Double) -> Bool {
        if let td = stroke.tableData {
            let b = td.bounds
            return Double(b.maxX) >= minX && Double(b.minX) <= maxX &&
                   Double(b.maxY) >= minY && Double(b.minY) <= maxY
        }
        if stroke.isNote {
            let b = StickyNoteGeometry.rect(stroke)
            return Double(b.maxX) >= minX && Double(b.minX) <= maxX &&
                   Double(b.maxY) >= minY && Double(b.minY) <= maxY
        }
        if stroke.isText {
            let b = TextBoxGeometry.rect(of: stroke)
            return Double(b.maxX) >= minX && Double(b.minX) <= maxX &&
                   Double(b.maxY) >= minY && Double(b.minY) <= maxY
        }
        guard !stroke.samples.isEmpty else { return false }
        var sMinX = Double.greatestFiniteMagnitude, sMaxX = -Double.greatestFiniteMagnitude
        var sMinY = Double.greatestFiniteMagnitude, sMaxY = -Double.greatestFiniteMagnitude
        for s in stroke.samples {
            if s.x < sMinX { sMinX = s.x }
            if s.x > sMaxX { sMaxX = s.x }
            if s.y < sMinY { sMinY = s.y }
            if s.y > sMaxY { sMaxY = s.y }
        }
        return sMaxX >= minX && sMinX <= maxX && sMaxY >= minY && sMinY <= maxY
    }

    private static func visualLayer(for stroke: InkStroke) -> Int {
        if stroke.isNote || stroke.isTable || stroke.isImage { return 0 }
        if stroke.isText || stroke.tool == .tape { return 3 }
        return 1
    }

    static func drawStroke(_ stroke: InkStroke, in ctx: CGContext, frame: CGRect,
                           widthMM: CGFloat = InkGeometry.pageWidthMM,
                           forExport: Bool = false) {
        ctx.saveGState()
        defer { ctx.restoreGState() }

        let appearance = stroke.appearance
        let color = PenPalette.color(appearance.color)

        if stroke.isTable, let td = stroke.tableData {
            TableGeometry.drawTable(td, appearance: appearance, in: ctx, frame: frame, widthMM: widthMM)
            return
        }
        if stroke.isImage {
            ImageGeometry.draw(stroke, in: ctx, frame: frame, forExport: forExport)
            return
        }
        if stroke.isText {
            // V151 (#4): passive pages render text with THIS page's physical width.
            TextBoxGeometry.draw(stroke, in: ctx, frame: frame, widthMM: widthMM)
            return
        }
        if stroke.isNote {
            drawStickyNote(stroke, color: color, in: ctx, frame: frame)
            return
        }
        if stroke.tool == .pencil {
            // V108 (#9): Native PencilKit Crayon ("Wachsmalstift") rasterization!
            PencilKitProjectionView.renderCrayonStroke(stroke, in: ctx, pageFrame: frame, widthMM: widthMM)
            return
        }

        // V113: Reuse pre-built immutable `CachedVectorStroke` paths so passive pages,
        // sidebar thumbnails, and Zoom View previews render 10x faster and 100% pixel-identical
        // to both live writing and active committed tiles!
        if !stroke.samples.isEmpty, frame.width > 1, frame.height > 1 {
            let aspect = frame.height / frame.width
            if let entry = VectorStrokeCache.entry(
                for: stroke, aspect: aspect, includeShapeDecorations: true, widthMM: widthMM
            ) {
                let refWidth = PencilKitProjectionView.referenceSize.width
                let scaleX = frame.width / refWidth
                let scaleY = frame.height / (refWidth * aspect)
                ctx.translateBy(x: frame.minX, y: frame.minY)
                ctx.scaleBy(x: scaleX, y: scaleY)
                ctx.setAllowsAntialiasing(true)
                ctx.setShouldAntialias(true)
                entry.drawVector(in: ctx)
                return
            }
        }

        let mm = max(0.1, appearance.widthMM)
        // V151 (#4): mm resolve against this page's physical width.
        let width = max(0.35, CGFloat(mm) / max(1.0, widthMM) * frame.width)
        let samples = stroke.samples
        guard !samples.isEmpty else { return }

        let allPoints = samples.map {
            CGPoint(x: frame.minX + CGFloat($0.x) * frame.width,
                    y: frame.minY + CGFloat($0.y) * frame.height)
        }

        // V109 (#2, #3): Closed precision-clipped fragments (fill + outline).
        if stroke.isClosedFragment, allPoints.count >= 3 {
            let outlinePath = CGMutablePath()
            outlinePath.move(to: allPoints[0])
            for pt in allPoints.dropFirst() { outlinePath.addLine(to: pt) }
            outlinePath.closeSubpath()
            if appearance.fillOpacity > 0.001 {
                ctx.saveGState()
                if stroke.tool == .highlighter {
                    // V189 (#3): Exact 1:1 fill opacity matching the highlighter outline.
                    let outlineAlpha = CGFloat(max(0.05, 0.35 * appearance.markerOpacity))
                    let effFill = outlineAlpha
                    if !appearance.hideOutline, width > 0.2 {
                        let clipOuter = outlinePath.boundingBoxOfPath.insetBy(dx: -width * 2 - 4, dy: -width * 2 - 4)
                        let strokedOutline = outlinePath.copy(
                            strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 2)
                        let mask = CGMutablePath()
                        mask.addRect(clipOuter)
                        mask.addPath(strokedOutline)
                        ctx.addPath(mask)
                        ctx.clip(using: .evenOdd)
                    }
                    ctx.setBlendMode(.multiply)
                    ctx.addPath(outlinePath)
                    ctx.setFillColor(color.withAlphaComponent(effFill).cgColor)
                    ctx.fillPath()
                } else {
                    ctx.addPath(outlinePath)
                    ctx.setFillColor(appearance.interiorColor(color)
                        .withAlphaComponent(CGFloat(appearance.fillOpacity)).cgColor)
                    ctx.fillPath()
                }
                ctx.restoreGState()
            }
            if !appearance.hideOutline {
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(width)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                if appearance.pattern == .dashed {
                    ctx.setLineDash(phase: 0, lengths: [max(4, width * 3.0), max(3, width * 2.2)])
                } else if appearance.pattern == .dotted {
                    ctx.setLineDash(phase: 0, lengths: [0.01, max(3.5, width * 2.3)])
                }
                ctx.addPath(outlinePath)
                ctx.strokePath()
            }
            return
        }

        // V109 (#2, #3): Full-fidelity Tape nib ribbon (subtle drop shadow + reveal state).
        if stroke.tool == .tape {
            let tapeHeight = max(8.0 * (frame.width / 720.0), width)
            let kept = StrokePointDecimator.indices(allPoints, minDistance: max(0.8, tapeHeight * 0.14))
            let positions = kept.map { allPoints[$0] }
            let rolls: [CGFloat]
            if positions.count == 2, let a = positions.first, let b = positions.last,
               hypot(b.x - a.x, b.y - a.y) > 0.5 {
                let angle = atan2(b.y - a.y, b.x - a.x)
                rolls = [angle, angle]
            } else {
                rolls = TapeNib.stabilizedRolls(kept.map { i in
                    appearance.reactToRotation ? -CGFloat(samples[i].roll) : 0
                })
            }
            let ribbon = TapeNib.sweptPath(points: positions, height: tapeHeight, rolls: rolls)
            if !stroke.tapeRevealed {
                let sOffset = max(0.8, frame.width / 420.0)
                ctx.saveGState()
                ctx.translateBy(x: sOffset, y: sOffset * 1.1)
                ctx.addPath(ribbon)
                ctx.setFillColor(UIColor.black.withAlphaComponent(0.14).cgColor)
                ctx.fillPath()
                ctx.restoreGState()
            }
            let tapeColor = stroke.tapeRevealed ? color.withAlphaComponent(0.22) : color
            ctx.setFillColor(tapeColor.cgColor)
            ctx.addPath(ribbon)
            ctx.fillPath()
            return
        }

        // V109 (#2, #3) / V189 (#3): Full-fidelity Rounded Highlighter (`MarkerNib`) for freehand
        // & straight `.line` strokes (other geometric shapes automatically become round).
        if MarkerNib.usesRoundedNib(for: stroke) {
            let markerAlpha = CGFloat(max(0.05, min(0.72, 0.48 * appearance.markerOpacity)))
            let kept = StrokePointDecimator.indices(allPoints, minDistance: max(0.5, width * 0.12))
            let positions = kept.map { allPoints[$0] }
            let rolls: [CGFloat]
            if stroke.shape?.kind == .line, let first = positions.first, let last = positions.last {
                let dir = atan2(last.y - first.y, last.x - first.x)
                let snappedRoll = MarkerNib.straightLineRoll(
                    direction: dir,
                    samples: samples,
                    reactToRotation: appearance.reactToRotation,
                    lockedThinEdge: stroke.shape?.markerThinEdge)
                rolls = Array(repeating: snappedRoll, count: positions.count)
            } else {
                rolls = kept.map { i in
                    (appearance.reactToRotation ? -CGFloat(samples[i].roll) : 0) + .pi / 2
                }
            }
            // V191 (#4b): Match canvas `.multiply` blend mode on rounded highlighter fallback.
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(color.withAlphaComponent(markerAlpha).cgColor)
            ctx.addPath(MarkerNib.sweptPath(points: positions, inkWidth: width, rolls: rolls))
            ctx.fillPath()
            return
        }

        // V109 (#2, #3): Full-fidelity variable-width Fountain Pen (`FountainNib`) on passive pages,
        // Zoom View live strokes, and blue auto-advance preview!
        if stroke.tool == .fineliner && appearance.kind == "fountain" && stroke.shape == nil {
            let forces = FountainNib.resolvedForces(
                samples: samples,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect)
            let rolls = samples.map { -CGFloat($0.roll) }
            let refScale = frame.width > 0 ? (720.0 / frame.width) : 1.0
            ctx.setFillColor(color.cgColor)
            ctx.addPath(FountainNib.sweptPath(
                points: allPoints,
                forces: forces,
                rolls: rolls,
                baseWidth: width,
                pressure: appearance.pressure,
                rounding: appearance.rounding,
                sharpness: appearance.sharpness,
                rotates: appearance.fountainRotation,
                taperStart: true,
                taperEnd: true,
                referenceScale: refScale))
            ctx.fillPath()
            return
        }

        // Render variable-width Brush strokes with full pressure & speed-effect fidelity
        if stroke.tool == .fineliner && appearance.kind == "brush" && stroke.shape == nil {
            let widths = BrushNib.strokeWidths(
                points: allPoints,
                samples: samples,
                baseWidth: width,
                pageWidth: frame.width,
                sensitivity: appearance.pressure,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect)
            if !widths.isEmpty {
                ctx.setFillColor(color.cgColor)
                ctx.addPath(BrushNib.sweptPath(points: allPoints, widths: widths))
                ctx.fillPath()
                return
            }
        }

        let step = max(1, samples.count / 500)
        var points: [CGPoint] = []
        points.reserveCapacity(samples.count / step + 2)
        var i = 0
        while i < samples.count {
            let s = samples[i]
            points.append(CGPoint(x: frame.minX + CGFloat(s.x) * frame.width,
                                  y: frame.minY + CGFloat(s.y) * frame.height))
            i += step
        }
        if let last = samples.last, (samples.count - 1) % step != 0 {
            points.append(CGPoint(x: frame.minX + CGFloat(last.x) * frame.width,
                                  y: frame.minY + CGFloat(last.y) * frame.height))
        }
        guard let first = points.first else { return }

        // Optional closed shape fill — V197 (#1): ONLY on genuinely merged closed forms
        // (see `isSnappedClosedForm`), matching every on-screen fill path 1:1.
        if stroke.isSnappedClosedForm, let shape = stroke.shape, appearance.fillOpacity > 0.001,
           let fillPath = shape.fillCGPath(in: frame) {
            ctx.saveGState()
            if stroke.tool == .highlighter {
                // V188 (#4) / V189 (#3): Uniform Multiply fill matching outline opacity 1:1,
                // clipped OUTSIDE the outline stroke so borders never double in opacity.
                let outlineAlpha = CGFloat(max(0.05, 0.35 * appearance.markerOpacity))
                let effFill = outlineAlpha
                if !(appearance.hideOutline && stroke.isClosedGeometricShape), width > 0.2 {
                    let clipOuter = fillPath.boundingBoxOfPath.insetBy(dx: -width * 2 - 4, dy: -width * 2 - 4)
                    let strokedOutline = fillPath.copy(
                        strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 2)
                    let mask = CGMutablePath()
                    mask.addRect(clipOuter)
                    mask.addPath(strokedOutline)
                    ctx.addPath(mask)
                    ctx.clip(using: .evenOdd)
                }
                ctx.setBlendMode(.multiply)
                ctx.addPath(fillPath)
                ctx.setFillColor(color.withAlphaComponent(effFill).cgColor)
                ctx.fillPath()
            } else {
                ctx.addPath(fillPath)
                ctx.setFillColor(appearance.interiorColor(color)
                    .withAlphaComponent(CGFloat(appearance.fillOpacity)).cgColor)
                ctx.fillPath()
            }
            ctx.restoreGState()
        }

        if appearance.hideOutline && stroke.isClosedGeometricShape {
            return
        }

        // Line style (tape / highlighter / dashed / dotted / solid)
        let strokeColor: UIColor
        if stroke.tool == .highlighter {
            ctx.setBlendMode(.multiply)
            strokeColor = color.withAlphaComponent(CGFloat(max(0.05, 0.35 * appearance.markerOpacity)))
        } else if stroke.tool == .tape {
            strokeColor = stroke.tapeRevealed ? color.withAlphaComponent(0.22) : color
        } else {
            strokeColor = color
        }

        ctx.setStrokeColor(strokeColor.cgColor)
        ctx.setFillColor(strokeColor.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(stroke.tool == .highlighter && appearance.kind == "chisel" ? .square : .round)
        ctx.setLineJoin(.round)

        if appearance.pattern == .dashed {
            ctx.setLineDash(phase: 0, lengths: [max(4, width * 3.0), max(3, width * 2.2)])
        } else if appearance.pattern == .dotted {
            ctx.setLineDash(phase: 0, lengths: [0.01, max(3.5, width * 2.3)])
        }

        if points.count == 1 {
            let r = width * 0.5
            ctx.fillEllipse(in: CGRect(x: first.x - r, y: first.y - r, width: width, height: width))
            return
        }

        ctx.beginPath()
        ctx.move(to: first)
        if points.count == 2 {
            ctx.addLine(to: points[1])
        } else {
            for idx in 1..<(points.count - 1) {
                let mid = CGPoint(x: (points[idx].x + points[idx + 1].x) * 0.5,
                                  y: (points[idx].y + points[idx + 1].y) * 0.5)
                ctx.addQuadCurve(to: mid, control: points[idx])
            }
            if let last = points.last {
                ctx.addLine(to: last)
            }
        }
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])

        // Arrowheads on dynamic curves & elbows
        if let shape = stroke.shape, shape.hasArrowheads {
            DynamicCurveGeometry.drawArrowheads(
                in: ctx,
                points: points,
                lineWidth: width,
                color: strokeColor,
                startStyle: shape.startArrowhead,
                endStyle: shape.endArrowhead)
        }
    }

    private static func drawStickyNote(_ stroke: InkStroke, color: UIColor,
                                       in ctx: CGContext, frame: CGRect) {
        let box = StickyNoteGeometry.rect(stroke)
        let noteRect = CGRect(
            x: frame.minX + box.minX * frame.width,
            y: frame.minY + box.minY * frame.height,
            width: box.width * frame.width,
            height: box.height * frame.height)
        let metricScale = max(0.25, frame.width / 720)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        let outlineColor = UIColor(red: r * 0.52, green: g * 0.52, blue: b * 0.52, alpha: 1)
        let foldedColor = UIColor(red: r * 0.74, green: g * 0.74, blue: b * 0.74, alpha: 1)

        // V52 export parity: one continuous rounded body and a shaded lower-right
        // triangle overlay in either state; no diagonal cut or second corner.
        // Use the same state-specific corner radius as the live canvas.
        let body = StickyNoteGeometry.sheetPath(
            in: noteRect, collapsed: stroke.noteCollapsed, frameWidth: frame.width)
        ctx.setShadow(offset: CGSize(width: 0, height: 3 * metricScale),
                      blur: 7 * metricScale,
                      color: UIColor.black.withAlphaComponent(0.17).cgColor)
        ctx.beginPath()
        ctx.addPath(body.cgPath)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0)
        if stroke.noteCollapsed {
            let inset = noteRect.insetBy(dx: 1.5 * metricScale, dy: 1.5 * metricScale)
            let outline = UIBezierPath(roundedRect: inset,
                cornerRadius: min(3 * metricScale, inset.width / 5, inset.height / 5))
            ctx.beginPath()
            ctx.addPath(outline.cgPath)
            ctx.setStrokeColor(outlineColor.cgColor)
            ctx.setLineWidth(max(1, 2.4 * metricScale))
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.strokePath()
        }
        let fold = StickyNoteGeometry.foldSize(
            in: noteRect, collapsed: stroke.noteCollapsed, frameWidth: frame.width)
        let tri = StickyNoteGeometry.foldTriangle(in: noteRect, size: fold)
        if tri.count == 3 {
            ctx.saveGState()
            ctx.beginPath()
            ctx.addPath(body.cgPath)
            ctx.clip(using: .evenOdd)
            ctx.setShadow(offset: CGSize(width: metricScale, height: 2 * metricScale),
                          blur: 4 * metricScale,
                          color: UIColor.black.withAlphaComponent(0.28).cgColor)
            ctx.setFillColor(foldedColor.cgColor)
            ctx.beginPath()
            ctx.move(to: tri[0])
            ctx.addLine(to: tri[1])
            ctx.addLine(to: tri[2])
            ctx.closePath()
            ctx.fillPath()
            ctx.restoreGState()
        }
    }
}

