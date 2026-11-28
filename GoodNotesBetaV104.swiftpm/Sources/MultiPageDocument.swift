import UIKit

/// V103 (#16): Geometry & layout model for vertically stacked A5 pages inside
/// `fingerScrollContent`. Pages are placed edge-to-edge with a clean vertical gap
/// (`pageGap`), keeping `pageRect(at:)` O(1) for 100+ pages.
struct DocumentPagesLayout {
    let pageCount: Int
    let pageSize: CGSize
    let pageGap: CGFloat

    var totalHeight: CGFloat {
        guard pageCount > 0 else { return pageSize.height }
        return CGFloat(pageCount) * pageSize.height + CGFloat(max(0, pageCount - 1)) * pageGap
    }

    var contentSize: CGSize {
        CGSize(width: pageSize.width, height: totalHeight)
    }

    func localRect(forPage index: Int) -> CGRect {
        let clamped = max(0, min(max(0, pageCount - 1), index))
        let y = CGFloat(clamped) * (pageSize.height + pageGap)
        return CGRect(x: 0, y: y, width: pageSize.width, height: pageSize.height)
    }

    /// Returns the page index whose center/span best matches `localY` in `fingerScrollContent`.
    func pageIndex(containingLocalY y: CGFloat) -> Int {
        guard pageCount > 1 else { return 0 }
        let stride = max(1, pageSize.height + pageGap)
        let raw = Int(floor((y + pageGap * 0.5) / stride))
        return max(0, min(pageCount - 1, raw))
    }

    /// Returns the inclusive page index range intersecting `[minY, maxY]` plus `prefetch` pages.
    func visiblePageRange(minY: CGFloat, maxY: CGFloat, prefetch: Int = 3) -> ClosedRange<Int> {
        guard pageCount > 0 else { return 0...0 }
        let stride = max(1, pageSize.height + pageGap)
        let first = max(0, Int(floor(minY / stride)) - prefetch)
        let last = min(pageCount - 1, Int(floor(max(0, maxY) / stride)) + prefetch)
        if first > last { return 0...0 }
        return first...last
    }

    /// V104 (#14): Returns the page index with the LARGEST vertical overlap inside `[minY, maxY]`
    /// so actions like "Seite leeren" and high-resolution active rendering always track whichever
    /// page occupies the majority of the viewport.
    func mostVisiblePageIndex(minY: CGFloat, maxY: CGFloat) -> Int {
        guard pageCount > 1 else { return 0 }
        let range = visiblePageRange(minY: minY, maxY: maxY, prefetch: 0)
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
}

/// V103 (#16) / V104 (#14): Recycled lightweight view representing a non-active visible page in the
/// vertical document stack. Empty pages allocate 0 bytes of bitmap backing. Uses the exact same
/// single shadow configuration as `activePaperSheet` so shadows never stack or darken.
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
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.21
        layer.shadowRadius = 22
        layer.shadowOffset = CGSize(width: 0, height: 9)

        imageView.backgroundColor = .clear
        imageView.contentMode = .scaleToFill
        imageView.clipsToBounds = true
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    func applyTheme(dark: Bool) {
        layer.shadowOpacity = dark ? 0.55 : 0.21
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = bounds
        layer.shadowPath = UIBezierPath(rect: bounds).cgPath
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
        if px <= 480 { return 480 }
        if px <= 820 { return 820 }
        if px <= 1280 { return 1280 }
        return 1600
    }

    func cachedImage(pageIndex: Int, revision: UInt64, bucketWidth: Int) -> UIImage? {
        let key = CacheKey(pageIndex: pageIndex, revision: revision, bucketWidth: bucketWidth)
        if let img = entries[key] {
            touch(key)
            return img
        }
        // Fallback: return any cached resolution for the exact same page+revision immediately
        // while a sharper bucket renders in the background (zero white flicker on zoom).
        for (existingKey, img) in entries where existingKey.pageIndex == pageIndex && existingKey.revision == revision {
            touch(existingKey)
            return img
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

    func purgeAll() {
        renderQueue.cancelAllOperations()
        inFlightOperations.removeAll()
        entries.removeAll()
        lruOrder.removeAll()
    }

    func requestRender(pageIndex: Int,
                       revision: UInt64,
                       strokes: [InkStroke],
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
            let pixelH = ceil(pixelW * InkGeometry.pageAspect)
            let rendered = PassivePageRenderer.render(
                strokes: strokes,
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
    static func render(strokes: [InkStroke], pixelSize: CGSize) -> UIImage? {
        guard pixelSize.width >= 8, pixelSize.height >= 8 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        return UIGraphicsImageRenderer(size: pixelSize, format: format).image { renderer in
            let ctx = renderer.cgContext
            let frame = CGRect(origin: .zero, size: pixelSize)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(frame)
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

    /// V104 (#16): High-speed AABB-culled slice renderer for Zoom View Mode (and its blue
    /// auto-advance preview). Renders the exact document rectangle `docRect` (in page-width
    /// normalized units, spanning 1 or 2 adjacent pages seamlessly) into `outputSize` at `scale`.
    static func renderDocumentSlice(pages: [NotebookPage],
                                    pageGapNorm: CGFloat,
                                    docRect: CGRect,
                                    outputSize: CGSize,
                                    scale: CGFloat,
                                    darkCanvas: Bool,
                                    hiddenStrokeIDs: Set<UUID> = []) -> UIImage? {
        guard outputSize.width >= 4, outputSize.height >= 4,
              docRect.width > 0.0001, docRect.height > 0.0001, !pages.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = max(1, min(3, scale))
        let pageAspect = InkGeometry.pageAspect
        let stride = pageAspect + pageGapNorm
        let pxPerDocUnitX = outputSize.width / docRect.width
        let pxPerDocUnitY = outputSize.height / docRect.height

        return UIGraphicsImageRenderer(size: outputSize, format: format).image { renderer in
            let ctx = renderer.cgContext
            let backdropColor = darkCanvas
                ? UIColor(red: 0.065, green: 0.077, blue: 0.071, alpha: 1)
                : UIColor(red: 0.92, green: 0.93, blue: 0.92, alpha: 1)
            ctx.setFillColor(backdropColor.cgColor)
            ctx.fill(CGRect(origin: .zero, size: outputSize))

            let firstPage = max(0, Int(floor(docRect.minY / max(0.01, stride))))
            let lastPage = min(pages.count - 1, Int(floor(max(0, docRect.maxY) / max(0.01, stride))))
            guard firstPage <= lastPage else { return }

            for pIdx in firstPage...lastPage {
                let pageTopDoc = CGFloat(pIdx) * stride
                let pageScreenRect = CGRect(
                    x: (0 - docRect.minX) * pxPerDocUnitX,
                    y: (pageTopDoc - docRect.minY) * pxPerDocUnitY,
                    width: 1.0 * pxPerDocUnitX,
                    height: pageAspect * pxPerDocUnitY)
                guard pageScreenRect.intersects(CGRect(origin: .zero, size: outputSize)) else { continue }

                // White page sheet clipped cleanly to page bounds
                ctx.saveGState()
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fill(pageScreenRect)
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
                    let visPageMinX = Double(docRect.minX) - padX
                    let visPageMaxX = Double(docRect.maxX) + padX
                    let visPageMinY = Double((docRect.minY - pageTopDoc) / pageAspect) - padY
                    let visPageMaxY = Double((docRect.maxY - pageTopDoc) / pageAspect) + padY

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
            PencilGrain.drawStroke(stroke, in: ctx, pageFrame: frame, opacity: 1)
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

/// V103 (#16): Minimal popover for Bar 2's Add Page button with a single "Hinzufügen"
/// button that appends a new blank A5 page at the bottom of the document.
final class AddPagePopoverViewController: UIViewController, BubbleHostedPanel {
    var onAddPage: (() -> Void)?
    var onBubbleDismiss: (() -> Void)?
    var onBubbleSizeChange: (() -> Void)?
    var onActivation: ((UIView, Bool) -> Void)?

    private let titleLabel = UILabel()
    private let closeButton = GlassCloseButton(frame: .zero)
    private let addButton = AccessoryButton(frame: .zero)

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
        preferredContentSize = CGSize(width: 244, height: 118)
    }

    required init?(coder: NSCoder) { fatalError("Use init()") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear

        titleLabel.text = "Seite hinzufügen"
        titleLabel.font = AppTheme.futuraDemi(16)
        titleLabel.textColor = AppTheme.ink
        view.addSubview(titleLabel)

        closeButton.accessibilityLabel = "Schließen"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        view.addSubview(closeButton)

        addButton.setTitle("Hinzufügen", for: .normal)
        addButton.setTitleColor(.white, for: .normal)
        addButton.titleLabel?.font = AppTheme.futuraDemi(15)
        addButton.restingColor = AppTheme.penSelection
        addButton.hoverSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.88)
        addButton.pressedSurfaceColor = AppTheme.penSelection.withAlphaComponent(0.75)
        addButton.layer.cornerRadius = 12
        addButton.animatePressScale = true
        addButton.accessibilityLabel = "Hinzufügen"
        addButton.addTarget(self, action: #selector(addTapped), for: .touchUpInside)
        view.addSubview(addButton)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        closeButton.frame = CGRect(x: w - 50, y: 6, width: 44, height: 44)
        titleLabel.frame = CGRect(x: 16, y: 14, width: max(80, closeButton.frame.minX - 20), height: 28)
        addButton.setRestingFrame(CGRect(x: 16, y: 58, width: max(120, w - 32), height: 44))
    }

    @objc private func closeTapped() {
        onActivation?(closeButton, closeButton.wasPressedByPencil)
        onBubbleDismiss?()
    }

    @objc private func addTapped() {
        onActivation?(addButton, addButton.wasPressedByPencil)
        onAddPage?()
        onBubbleDismiss?()
    }
}
