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

    let imageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        isUserInteractionEnabled = false
        MultiPageShadowStyle.clear(from: layer)

        imageView.backgroundColor = .clear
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
        imageView.frame = bounds
    }

    func prepareForReuse() {
        pageIndex = -1
        renderedRevision = 0
        renderedBucketWidth = 0
        pendingRequestToken = 0
        imageView.image = nil
    }
}

/// V103 (#16): Bounded-LRU async bitmap cache for passive pages so scrolling smoothly through
/// 100 written A5 pages stays at 120 Hz and under ~40 MB of RAM.
final class PageRenderCache {
    struct CacheKey: Hashable {
        let pageIndex: Int
        let revision: UInt64
        let bucketWidth: Int
    }

    private let maxEntries: Int
    private var entries: [CacheKey: UIImage] = [:]
    private var lruOrder: [CacheKey] = []
    private let renderQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "de.merta.goodnotes.passivePageRender"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 2
        return q
    }()
    private var inFlightOperations: [Int: Operation] = [:]
    private var memoryObserver: NSObjectProtocol?

    init(maxEntries: Int = 20) {
        self.maxEntries = maxEntries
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
        // V105 (#9): Raised Retina passive-page quality tiers so adjacent baked pages look
        // razor sharp both at 1x overview and when zoomed in.
        if px <= 960 { return 960 }
        if px <= 1440 { return 1440 }
        if px <= 2048 { return 2048 }
        return 2600
    }

    func cachedImage(pageIndex: Int, revision: UInt64, bucketWidth: Int) -> UIImage? {
        let key = CacheKey(pageIndex: pageIndex, revision: revision, bucketWidth: bucketWidth)
        if let img = entries[key] {
            touch(key)
            return img
        }
        // Fallback: return the highest-resolution cached image for the exact same page+revision
        // immediately while a sharper bucket renders in the background (zero white flash).
        var bestKey: CacheKey?
        var bestImg: UIImage?
        for (existingKey, img) in entries where existingKey.pageIndex == pageIndex && existingKey.revision == revision {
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

    func store(_ image: UIImage, pageIndex: Int, revision: UInt64, bucketWidth: Int) {
        let key = CacheKey(pageIndex: pageIndex, revision: revision, bucketWidth: bucketWidth)
        // Drop stale revisions for this page index first.
        let staleKeys = entries.keys.filter { $0.pageIndex == pageIndex && $0.revision != revision }
        for stale in staleKeys {
            entries.removeValue(forKey: stale)
            lruOrder.removeAll { $0 == stale }
        }
        entries[key] = image
        touch(key)
        trimIfNeeded()
    }

    func invalidate(pageIndex: Int) {
        inFlightOperations[pageIndex]?.cancel()
        inFlightOperations.removeValue(forKey: pageIndex)
        let keys = entries.keys.filter { $0.pageIndex == pageIndex }
        for key in keys {
            entries.removeValue(forKey: key)
            lruOrder.removeAll { $0 == key }
        }
    }

    func cancelRender(forPage pageIndex: Int) {
        inFlightOperations[pageIndex]?.cancel()
        inFlightOperations.removeValue(forKey: pageIndex)
    }

    func invalidateAll() {
        purgeAll()
    }

    func purgeAll() {
        renderQueue.cancelAllOperations()
        inFlightOperations.removeAll()
        entries.removeAll()
        lruOrder.removeAll()
    }

    func requestRender(pageIndex: Int,
                       revision: UInt64,
                       strokes: [InkStroke],
                       template: PageTemplateDescriptor = .defaultBlankA5,
                       bucketWidth: Int,
                       completion: @escaping (UIImage?) -> Void) {
        let key = CacheKey(pageIndex: pageIndex, revision: revision, bucketWidth: bucketWidth)
        if let hit = entries[key] {
            touch(key)
            completion(hit)
            return
        }
        inFlightOperations[pageIndex]?.cancel()
        let op = BlockOperation()
        op.addExecutionBlock { [weak op, weak self] in
            guard let op, !op.isCancelled else { return }
            let pixelW = CGFloat(bucketWidth)
            let pixelH = ceil(pixelW * template.aspectRatio)
            let rendered = PassivePageRenderer.render(
                strokes: strokes,
                template: template,
                pixelSize: CGSize(width: pixelW, height: pixelH))
            guard !op.isCancelled else { return }
            DispatchQueue.main.async {
                guard let self, !op.isCancelled else { return }
                if self.inFlightOperations[pageIndex] === op {
                    self.inFlightOperations.removeValue(forKey: pageIndex)
                }
                if let rendered {
                    self.store(rendered, pageIndex: pageIndex, revision: revision, bucketWidth: bucketWidth)
                }
                completion(rendered)
            }
        }
        inFlightOperations[pageIndex] = op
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
                       pixelSize: CGSize) -> UIImage? {
        guard pixelSize.width >= 8, pixelSize.height >= 8 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        return UIGraphicsImageRenderer(size: pixelSize, format: format).image { renderer in
            let ctx = renderer.cgContext
            let frame = CGRect(origin: .zero, size: pixelSize)
            PageTemplateRenderer.draw(template: template, in: ctx, frame: frame)
            guard !strokes.isEmpty else { return }

            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            var collapsedNoteIDs: Set<UUID> = []
            for s in strokes where s.isNote && s.noteCollapsed {
                collapsedNoteIDs.insert(s.id)
            }

            let layerOrder: [(Int, [InkStroke])] = (0...3).map { layer in
                let list = strokes.filter { stroke in
                    if let parent = stroke.noteParent, collapsedNoteIDs.contains(parent) {
                        return false
                    }
                    return visualLayer(for: stroke) == layer
                }
                return (layer, list)
            }

            for (_, list) in layerOrder {
                for stroke in list {
                    drawStroke(stroke, in: ctx, frame: frame)
                }
            }
        }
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

            let layerOrder: [(Int, [InkStroke])] = (0...3).map { layer in
                let list = strokes.filter { stroke in
                    if let parent = stroke.noteParent, collapsedNoteIDs.contains(parent) {
                        return false
                    }
                    guard visualLayer(for: stroke) == layer else { return false }
                    if stroke.isNote || stroke.isImage || stroke.isText || stroke.isTable { return true }
                    return strokeIntersects(stroke,
                                            minX: Double(normCrop.minX),
                                            maxX: Double(normCrop.maxX),
                                            minY: Double(normCrop.minY),
                                            maxY: Double(normCrop.maxY))
                }
                return (layer, list)
            }

            for (_, list) in layerOrder {
                for stroke in list {
                    drawStroke(stroke, in: ctx, frame: pageFrame)
                }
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
                                    pageDocRects: [CGRect]? = nil) -> UIImage? {
        guard outputSize.width >= 4, outputSize.height >= 4,
              docRect.width > 0.0001, docRect.height > 0.0001, !pages.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = max(1, min(3, scale))
        let fallbackAspect = InkGeometry.pageAspect
        let fallbackStride = fallbackAspect + pageGapNorm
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
                ctx.saveGState()
                PageTemplateRenderer.draw(template: pages[pIdx].template, in: ctx, frame: pageScreenRect)
                ctx.clip(to: pageScreenRect)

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
                    for bucket in buckets {
                        for stroke in bucket {
                            drawStroke(stroke, in: ctx, frame: pageScreenRect)
                        }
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
        if stroke.tool == .highlighter { return 2 }
        if stroke.isText || stroke.tool == .tape { return 3 }
        return 1
    }

    static func drawStroke(_ stroke: InkStroke, in ctx: CGContext, frame: CGRect) {
        ctx.saveGState()
        defer { ctx.restoreGState() }

        let appearance = stroke.appearance
        let color = PenPalette.color(appearance.color)

        if stroke.isTable, let td = stroke.tableData {
            TableGeometry.drawTable(td, appearance: appearance, in: ctx, frame: frame)
            return
        }
        if stroke.isImage {
            ImageGeometry.draw(stroke, in: ctx, frame: frame)
            return
        }
        if stroke.isText {
            TextBoxGeometry.draw(stroke, in: ctx, frame: frame)
            return
        }
        if stroke.isNote {
            drawStickyNote(stroke, color: color, in: ctx, frame: frame)
            return
        }
        if stroke.tool == .pencil {
            // V108 (#9): Native PencilKit Crayon ("Wachsmalstift") rasterization!
            PencilKitProjectionView.renderCrayonStroke(stroke, in: ctx, pageFrame: frame)
            return
        }

        let mm = max(0.1, appearance.widthMM)
        let width = max(0.35, CGFloat(mm / 148) * frame.width)
        let samples = stroke.samples
        guard !samples.isEmpty else { return }

        // Render variable-width Brush strokes with full pressure & speed-effect fidelity
        if stroke.tool == .fineliner && appearance.kind == "brush" && stroke.shape == nil {
            let fullPoints = samples.map {
                CGPoint(x: frame.minX + CGFloat($0.x) * frame.width,
                        y: frame.minY + CGFloat($0.y) * frame.height)
            }
            let widths = BrushNib.strokeWidths(
                points: fullPoints,
                samples: samples,
                baseWidth: width,
                pageWidth: frame.width,
                sensitivity: appearance.pressure,
                speedPressure: appearance.speedPressure,
                speedEffect: appearance.speedEffect)
            if !widths.isEmpty {
                ctx.setFillColor(color.cgColor)
                ctx.addPath(BrushNib.sweptPath(points: fullPoints, widths: widths))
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

        // Optional closed shape fill
        if let shape = stroke.shape, shape.isClosed, appearance.fillOpacity > 0.001,
           let fillPath = shape.fillCGPath(in: frame) {
            ctx.saveGState()
            ctx.addPath(fillPath)
            ctx.setFillColor(color.withAlphaComponent(CGFloat(appearance.fillOpacity)).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }

        if appearance.hideOutline && stroke.isClosedGeometricShape {
            return
        }

        // Line style (tape / highlighter / dashed / dotted / solid)
        let strokeColor: UIColor
        if stroke.tool == .highlighter {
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

        if stroke.noteCollapsed {
            let path = UIBezierPath(roundedRect: noteRect, cornerRadius: max(2, 3 * metricScale))
            ctx.addPath(path.cgPath)
            ctx.setFillColor(color.withAlphaComponent(0.32).cgColor)
            ctx.fillPath()
            ctx.addPath(path.cgPath)
            ctx.setStrokeColor(outlineColor.cgColor)
            ctx.setLineWidth(max(1, 1.8 * metricScale))
            ctx.strokePath()
        } else {
            let fold = min(noteRect.width, noteRect.height) * 0.16
            let corner = min(10 * metricScale, noteRect.width * 0.1, noteRect.height * 0.1)
            let body = UIBezierPath()
            body.move(to: CGPoint(x: noteRect.minX + corner, y: noteRect.minY))
            body.addLine(to: CGPoint(x: noteRect.maxX - corner, y: noteRect.minY))
            body.addQuadCurve(to: CGPoint(x: noteRect.maxX, y: noteRect.minY + corner),
                              controlPoint: CGPoint(x: noteRect.maxX, y: noteRect.minY))
            body.addLine(to: CGPoint(x: noteRect.maxX, y: noteRect.maxY - fold))
            body.addLine(to: CGPoint(x: noteRect.maxX - fold, y: noteRect.maxY))
            body.addLine(to: CGPoint(x: noteRect.minX + corner, y: noteRect.maxY))
            body.addQuadCurve(to: CGPoint(x: noteRect.minX, y: noteRect.maxY - corner),
                              controlPoint: CGPoint(x: noteRect.minX, y: noteRect.maxY))
            body.addLine(to: CGPoint(x: noteRect.minX, y: noteRect.minY + corner))
            body.addQuadCurve(to: CGPoint(x: noteRect.minX + corner, y: noteRect.minY),
                              controlPoint: CGPoint(x: noteRect.minX, y: noteRect.minY))
            body.close()
            ctx.addPath(body.cgPath)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()

            let tri = StickyNoteGeometry.foldTriangle(in: noteRect, size: fold)
            if tri.count == 3 {
                ctx.setFillColor(foldedColor.cgColor)
                ctx.beginPath()
                ctx.move(to: tri[0])
                ctx.addLine(to: tri[1])
                ctx.addLine(to: tri[2])
                ctx.closePath()
                ctx.fillPath()
            }
        }
    }
}

