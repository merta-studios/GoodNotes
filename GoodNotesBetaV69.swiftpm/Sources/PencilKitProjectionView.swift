import PencilKit
import UIKit

/// A non-interactive PencilKit display surface for committed strokes.
/// NotebookView owns Pencil input; its legacy renderer paints active strokes
/// in screen-resolved overlays between the matching semantic ink layers.
final class PencilKitProjectionView: UIView {
    static let referenceSize = CGSize(width: 720, height: 720 * 210 / 148)
    private static let layerCount = 3 // marker, ordinary ink, tape
    private static let zoomTileSize: CGFloat = 128
    private static let zoomTileBleed: CGFloat = 2
    private static let zoomTileMaximumDimension: CGFloat = 3072
    private static let zoomTileMemoryBudget = 96 * 1024 * 1024
    private static let zoomTileSupersampling: CGFloat = 3.0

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
            case .pencil: return .pencil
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
    private static var widthCalibrationCache: [WidthCalibrationMode: WidthCalibration] = [:]
    private static let calibrationPointSize: CGFloat = 8
    private static let calibrationRasterScale: CGFloat = 4
    private static let calibrationProbeLength: CGFloat = 64

    private let committedCanvases = (0..<3).map { _ in PKCanvasView(frame: .zero) }
    private let highResolutionTileContainers = (0..<3).map { _ in UIView(frame: .zero) }
    private let committedCanvasMasks = (0..<3).map { _ in CAShapeLayer() }
    private let liveInkOverlays = (0..<4).map { _ in ProjectionOverlayView(frame: .zero) }
    /// Tool families whose committed ink must match the app renderer exactly.
    /// They stay Core Graphics overlays instead of going through PencilKit.
    private let committedCustomOverlays = (0..<3).map { _ in ProjectionOverlayView(frame: .zero) }
    private var liveInkLayer: Int?
    private var zoomTiles: [ZoomTileKey: ZoomTile] = [:]
    private var zoomTileMemoryBytes = 0
    private var zoomTileAccessClock: UInt64 = 0
    private var highResolutionRefreshWork: DispatchWorkItem?
    private var highResolutionGeneration: UInt64 = 0
    private var pageScreenFrame = CGRect.zero
    private var screenViewport = CGRect.null
    private var pageScale: CGFloat = 1
    private let fillOverlay = ProjectionOverlayView(frame: .zero)
    private let objectOverlay = ProjectionOverlayView(frame: .zero)
    private var committedRevision: UInt64?
    private var committedSourceCount = 0
    private var committedProjectedStrokes = Array(repeating: [PKStroke](), count: 3)
    private var committedLayerDrawings = Array(repeating: PKDrawing(), count: 3)

    var drawLiveInk: ((CGContext, CGRect) -> Void)? {
        didSet { liveInkOverlays.forEach { $0.drawObjects = drawLiveInk } }
    }
    var drawCommittedCustomInk: ((CGContext, CGRect) -> Void)? {
        didSet { committedCustomOverlays.forEach { $0.drawObjects = drawCommittedCustomInk } }
    }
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
        for layer in 0..<Self.layerCount {
            configure(committedCanvases[layer])
            addSubview(committedCanvases[layer])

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

            // Committed custom ink sits in the same semantic layer, directly
            // above the PencilKit canvas and its tiles but below fills/objects.
            let committedOverlay = committedCustomOverlays[layer]
            committedOverlay.backgroundColor = .clear
            committedOverlay.isOpaque = false
            committedOverlay.isUserInteractionEnabled = false
            committedOverlay.layer.shouldRasterize = false
            committedOverlay.layer.allowsEdgeAntialiasing = true
            addSubview(committedOverlay)

            if layer == 0 {
                fillOverlay.backgroundColor = .clear
                fillOverlay.isOpaque = false
                fillOverlay.isUserInteractionEnabled = false
                addSubview(fillOverlay) // Fill follows marker and precedes normal ink.
            }
        }
        for mask in committedCanvasMasks {
            mask.fillColor = UIColor.white.cgColor
            mask.fillRule = .evenOdd
        }
        objectOverlay.backgroundColor = .clear
        objectOverlay.isOpaque = false
        objectOverlay.isUserInteractionEnabled = false
        addSubview(objectOverlay)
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
        for overlay in liveInkOverlays + committedCustomOverlays {
            overlay.contentScaleFactor = scale
            overlay.layer.contentsScale = scale
        }
        if let host = superview { updateLiveInkOverlayGeometry(screenBounds: host.bounds) }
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
        canvas.contentSize = Self.referenceSize
        canvas.minimumZoomScale = 1
        canvas.maximumZoomScale = 1
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let pageBounds = CGRect(origin: .zero, size: Self.referenceSize)
        for canvas in committedCanvases {
            canvas.bounds = pageBounds
            canvas.center = CGPoint(x: pageBounds.midX, y: pageBounds.midY)
            canvas.transform = .identity
            canvas.frame = pageBounds
            canvas.contentSize = Self.referenceSize
            canvas.contentOffset = .zero
        }
        fillOverlay.frame = pageBounds
        for container in highResolutionTileContainers { container.frame = pageBounds }
        objectOverlay.frame = pageBounds
    }

    /// `InkStroke` coordinates are normalized to A5. PencilKit remains vector
    /// data; zoomed output is re-rasterized into bounded visible-page tiles so
    /// Core Animation never has to magnify a screen-resolution canvas bitmap.
    func setPageFrame(_ pageFrame: CGRect, viewport: CGRect,
                      allowsHighResolutionRefresh: Bool = true) {
        pageScreenFrame = pageFrame
        screenViewport = viewport
        guard pageFrame.width > 0, pageFrame.height > 0 else {
            isHidden = true
            for container in highResolutionTileContainers { container.isHidden = true }
            for canvas in committedCanvases { canvas.layer.mask = nil }
            cancelHighResolutionRefresh()
            return
        }
        isHidden = false
        bounds = CGRect(origin: .zero, size: Self.referenceSize)
        center = CGPoint(x: pageFrame.midX, y: pageFrame.midY)
        pageScale = pageFrame.width / Self.referenceSize.width
        transform = CGAffineTransform(scaleX: pageScale,
                                      y: pageFrame.height / Self.referenceSize.height)
        if allowsHighResolutionRefresh {
            scheduleHighResolutionRefresh(after: 0.12)
        } else {
            cancelHighResolutionRefresh()
        }
        if let host = superview { updateLiveInkOverlayGeometry(screenBounds: host.bounds) }
        invalidateCommittedCustomInk()
    }

    /// Keep active vector ink screen-resolved while placing it in the matching
    /// semantic layer between PencilKit's committed layers.
    func updateLiveInkOverlayGeometry(screenBounds: CGRect) {
        guard !screenBounds.isEmpty, let host = superview,
              pageScreenFrame.width > 0, pageScreenFrame.height > 0 else { return }
        let screenCenter = CGPoint(x: screenBounds.midX, y: screenBounds.midY)
        let localCenter = convert(screenCenter, from: host)
        let scaleX = pageScreenFrame.width / Self.referenceSize.width
        let scaleY = pageScreenFrame.height / Self.referenceSize.height
        guard scaleX > 0, scaleY > 0 else { return }
        let screenScale = window?.screen.scale ?? UIScreen.main.scale
        for overlay in liveInkOverlays + committedCustomOverlays {
            overlay.bounds = screenBounds
            overlay.center = localCenter
            overlay.transform = CGAffineTransform(scaleX: 1 / scaleX, y: 1 / scaleY)
            overlay.contentScaleFactor = screenScale
            overlay.layer.contentsScale = screenScale
        }
    }

    func setLiveInkLayer(_ layer: Int?) {
        let selected = layer.flatMap { liveInkOverlays.indices.contains($0) ? $0 : nil }
        liveInkLayer = selected
        for (index, overlay) in liveInkOverlays.enumerated() {
            let isSelected = selected.map { $0 == index } ?? false
            overlay.isHidden = !isSelected
            if isSelected { overlay.setNeedsDisplay() }
        }
    }

    func invalidateLiveInk(_ rect: CGRect? = nil) {
        guard let liveInkLayer, liveInkOverlays.indices.contains(liveInkLayer) else { return }
        if let rect { liveInkOverlays[liveInkLayer].setNeedsDisplay(rect) }
        else { liveInkOverlays[liveInkLayer].setNeedsDisplay() }
    }

    /// Committed custom ink is vector Core Graphics, so it is already sharp at
    /// every zoom and only needs a redraw when the model or geometry changes.
    func invalidateCommittedCustomInk(_ rect: CGRect? = nil) {
        for overlay in committedCustomOverlays {
            if let rect { overlay.setNeedsDisplay(rect) }
            else { overlay.setNeedsDisplay() }
        }
    }

    /// Keep the screen-resolved lift overlay until the viewport's committed
    /// layer tiles have caught up; at ordinary zoom the PencilKit canvases are
    /// already at device resolution, so no tile wait is needed.
    func hasCurrentHighResolutionTilesForViewport() -> Bool {
        guard !isHidden, window != nil, pageScale > 1.01,
              committedProjectedStrokes.contains(where: { !$0.isEmpty }) else { return true }
        let descriptors = visibleZoomTileDescriptors()
        guard !descriptors.isEmpty else { return true }
        let revision = committedRevision ?? 0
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

    private func cancelHighResolutionRefresh() {
        highResolutionRefreshWork?.cancel()
        highResolutionRefreshWork = nil
        highResolutionGeneration &+= 1
    }

    private func scheduleHighResolutionRefresh(after delay: TimeInterval) {
        highResolutionRefreshWork?.cancel()
        highResolutionGeneration &+= 1
        let generation = highResolutionGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.highResolutionGeneration == generation else { return }
            self.highResolutionRefreshWork = nil
            self.refreshHighResolutionTiles()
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
        let scaleX = pageScreenFrame.width / Self.referenceSize.width
        let scaleY = pageScreenFrame.height / Self.referenceSize.height
        let pageBounds = CGRect(origin: .zero, size: Self.referenceSize)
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
        // A small edge-quality oversample smooths residual softness; the existing
        // tile-memory and maximum-dimension caps still take precedence.
        let requested = displayScale * pageScale * Self.zoomTileSupersampling
        let maximumDimensionScale = Self.zoomTileMaximumDimension /
            (Self.zoomTileSize + 2 * Self.zoomTileBleed)
        let activeLayerCount = CGFloat(committedProjectedStrokes.filter { !$0.isEmpty }.count)
        let memoryScale = sqrt(CGFloat(Self.zoomTileMemoryBudget) /
                               (area * 4 * max(1, activeLayerCount)))
        return max(1, min(min(requested, maximumDimensionScale), memoryScale))
    }

    private func refreshHighResolutionTiles() {
        guard !isHidden, pageScale > 1.01,
              committedProjectedStrokes.contains(where: { !$0.isEmpty }) else {
            for container in highResolutionTileContainers { container.isHidden = true }
            for canvas in committedCanvases { canvas.layer.mask = nil }
            return
        }
        let descriptors = visibleZoomTileDescriptors()
        guard !descriptors.isEmpty else {
            for container in highResolutionTileContainers { container.isHidden = true }
            for canvas in committedCanvases { canvas.layer.mask = nil }
            return
        }
        let revision = committedRevision ?? 0
        let scale = zoomTileRasterScale(for: descriptors)
        let required = Set(descriptors.map(\.key))
        var coveredRects: [CGRect] = []
        coveredRects.reserveCapacity(descriptors.count)

        for descriptor in descriptors {
            zoomTileAccessClock &+= 1
            if var cached = zoomTiles[descriptor.key], cached.revision == revision,
               cached.rasterScale >= scale * 0.9 {
                for view in cached.views {
                    view.frame = descriptor.coreRect
                    view.isHidden = false
                }
                cached.lastUse = zoomTileAccessClock
                zoomTiles[descriptor.key] = cached
                coveredRects.append(cached.coreRect)
                continue
            }

            if let replaced = zoomTiles.removeValue(forKey: descriptor.key) {
                replaced.views.forEach { $0.removeFromSuperview() }
                zoomTileMemoryBytes = max(0, zoomTileMemoryBytes - replaced.estimatedBytes)
            }
            var tileViews: [UIView] = []
            var imageBytes = 0
            tileViews.reserveCapacity(Self.layerCount)
            for layerIndex in 0..<Self.layerCount {
                let tileView = UIView(frame: descriptor.coreRect)
                tileView.backgroundColor = .clear
                tileView.isOpaque = false
                tileView.isUserInteractionEnabled = false
                tileView.clipsToBounds = true
                if !committedProjectedStrokes[layerIndex].isEmpty {
                    var image: UIImage?
                    // `PKDrawing.image` resolves adaptive ink colours against
                    // the current trait collection. Pin it to light because
                    // the paper underneath is always light.
                    UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                        image = committedLayerDrawings[layerIndex].image(
                            from: descriptor.renderRect, scale: scale)
                    }
                    let imageView = UIImageView(frame: CGRect(
                        x: descriptor.renderRect.minX - descriptor.coreRect.minX,
                        y: descriptor.renderRect.minY - descriptor.coreRect.minY,
                        width: descriptor.renderRect.width, height: descriptor.renderRect.height))
                    imageView.backgroundColor = .clear
                    imageView.isOpaque = false
                    imageView.isUserInteractionEnabled = false
                    imageView.contentMode = .scaleToFill
                    imageView.layer.magnificationFilter = .linear
                    imageView.layer.minificationFilter = .linear
                    imageView.layer.allowsEdgeAntialiasing = true
                    imageView.image = image
                    tileView.addSubview(imageView)
                    imageBytes += (image?.cgImage).map { $0.bytesPerRow * $0.height } ??
                        Int(ceil(descriptor.renderRect.width * scale) *
                            ceil(descriptor.renderRect.height * scale) * 4)
                }
                highResolutionTileContainers[layerIndex].addSubview(tileView)
                tileViews.append(tileView)
            }

            zoomTileMemoryBytes += imageBytes
            zoomTiles[descriptor.key] = ZoomTile(views: tileViews,
                coreRect: descriptor.coreRect, rasterScale: scale, revision: revision,
                lastUse: zoomTileAccessClock, estimatedBytes: imageBytes)
            coveredRects.append(descriptor.coreRect)
        }

        for (key, tile) in zoomTiles where !required.contains(key) {
            tile.views.forEach { $0.isHidden = true }
        }
        trimZoomTiles(keeping: required)
        updateCommittedCanvasMasks(coveredRects: coveredRects)
        for container in highResolutionTileContainers {
            container.isHidden = coveredRects.isEmpty
        }
    }

    private func trimZoomTiles(keeping required: Set<ZoomTileKey>) {
        while zoomTileMemoryBytes > Self.zoomTileMemoryBudget {
            guard let oldest = zoomTiles.keys.filter({ !required.contains($0) }).min(by: {
                (zoomTiles[$0]?.lastUse ?? 0) < (zoomTiles[$1]?.lastUse ?? 0)
            }), let removed = zoomTiles.removeValue(forKey: oldest) else { break }
            removed.views.forEach { $0.removeFromSuperview() }
            zoomTileMemoryBytes = max(0, zoomTileMemoryBytes - removed.estimatedBytes)
        }
    }

    private func updateCommittedCanvasMasks(coveredRects: [CGRect]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard !coveredRects.isEmpty else {
            for canvas in committedCanvases { canvas.layer.mask = nil }
            return
        }
        let pageBounds = CGRect(origin: .zero, size: Self.referenceSize)
        let path = CGMutablePath()
        path.addRect(pageBounds)
        for rect in coveredRects { path.addRect(rect) }
        for (index, canvas) in committedCanvases.enumerated() {
            let mask = committedCanvasMasks[index]
            mask.frame = pageBounds
            mask.path = path
            canvas.layer.mask = mask
        }
    }

    private func invalidateHighResolutionTiles() {
        highResolutionRefreshWork?.cancel()
        highResolutionRefreshWork = nil
        highResolutionGeneration &+= 1
        for tile in zoomTiles.values { tile.views.forEach { $0.removeFromSuperview() } }
        zoomTiles.removeAll(keepingCapacity: true)
        zoomTileMemoryBytes = 0
        for container in highResolutionTileContainers { container.isHidden = true }
        for canvas in committedCanvases { canvas.layer.mask = nil }
    }

    func setCommitted(_ strokes: [InkStroke], revision: UInt64, force: Bool = false,
                      allowsHighResolutionRefresh: Bool = true) {
        guard force || committedRevision != revision else { return }
        committedRevision = revision
        committedSourceCount = strokes.count
        invalidateHighResolutionTiles()
        committedProjectedStrokes = Self.project(strokes)
        committedLayerDrawings = committedProjectedStrokes.map { PKDrawing(strokes: $0) }
        for layer in 0..<Self.layerCount {
            committedCanvases[layer].drawing = committedLayerDrawings[layer]
        }
        fillOverlay.setNeedsDisplay()
        objectOverlay.setNeedsDisplay()
        invalidateCommittedCustomInk()
        if allowsHighResolutionRefresh { scheduleHighResolutionRefresh(after: 0) }
    }

    /// Reuse immutable PencilKit strokes for a simple page append. Structural
    /// edits and note-owned marks take the full-sync path instead.
    func appendCommitted(_ stroke: InkStroke, previousSourceCount: Int,
                         revision: UInt64,
                         allowsHighResolutionRefresh: Bool = true) -> Bool {
        guard previousSourceCount == committedSourceCount,
              !stroke.isNote, stroke.noteParent == nil,
              !stroke.samples.isEmpty else { return false }
        let appended = Self.project([stroke])
        guard appended.contains(where: { !$0.isEmpty }) else { return false }
        for layer in 0..<Self.layerCount where !appended[layer].isEmpty {
            committedProjectedStrokes[layer].append(contentsOf: appended[layer])
            committedLayerDrawings[layer] = PKDrawing(strokes: committedProjectedStrokes[layer])
            committedCanvases[layer].drawing = committedLayerDrawings[layer]
        }
        committedSourceCount += 1
        committedRevision = revision
        invalidateHighResolutionTiles()
        if stroke.appearance.fillOpacity > 0 { fillOverlay.setNeedsDisplay() }
        objectOverlay.setNeedsDisplay()
        invalidateCommittedCustomInk()
        if allowsHighResolutionRefresh { scheduleHighResolutionRefresh(after: 0) }
        return true
    }

    func invalidateDecorations() {
        fillOverlay.setNeedsDisplay()
        objectOverlay.setNeedsDisplay()
        invalidateCommittedCustomInk()
    }

    /// These families are projected by the app's own renderer even after lift:
    /// PencilKit's pencil, highlighter and tape shaders cannot reproduce the
    /// app's nib geometry, so routing them through PencilKit changed their
    /// shape. Laser marks are already owned by the app's laser overlay.
    static func usesCommittedCustomRenderer(_ stroke: InkStroke) -> Bool {
        if stroke.tool == .pencil || stroke.tool == .tape { return true }
        return stroke.tool == .highlighter && stroke.appearance.kind == "rounded"
    }

    private static func project(_ source: [InkStroke]) -> [[PKStroke]] {
        // Note-owned marks and note cards remain app objects and are painted by
        // the overlay because PencilKit has no note/clip primitive.
        let ordered = source.enumerated().filter {
            !$0.element.isNote && $0.element.noteParent == nil &&
                !$0.element.samples.isEmpty &&
                $0.element.tool != .eraser && $0.element.tool != .lasso &&
                !Self.usesCommittedCustomRenderer($0.element)
        }.sorted { left, right in
            let leftLayer = layer(for: left.element)
            let rightLayer = layer(for: right.element)
            return leftLayer == rightLayer ? left.offset < right.offset : leftLayer < rightLayer
        }
        var result = Array(repeating: [PKStroke](), count: layerCount)
        for item in ordered {
            result[layer(for: item.element)].append(contentsOf: makeStrokes(item.element))
        }
        return result
    }

    private static func layer(for stroke: InkStroke) -> Int {
        if stroke.tool == .highlighter { return 0 }
        if stroke.tool == .tape { return 2 }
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
        if let cached = widthCalibrationCache[mode] { return cached }
        let pointSize = calibrationPointSize(for: mode)
        let calibration = WidthCalibration(
            pointSize: pointSize,
            renderedWidth: measuredInkExtent(for: mode, pointSize: pointSize,
                                             vertical: true),
            renderedHeight: measuredInkExtent(for: mode, pointSize: pointSize,
                                              vertical: false))
        widthCalibrationCache[mode] = calibration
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
        // Monoline's documented tool range ends at 4 pt. Eight points stays in
        // the visible range of every used ink without asking for a clamped size.
        mode == .monoline ? 6 : calibrationPointSize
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
            return stroke.appearance.kind == "rounded" ? .marker : .pen
        }
        if stroke.tool == .fineliner,
           ["ballpoint", "brush", "fountain"].contains(stroke.appearance.kind) {
            return .monoline
        }
        // Draw Shape and any future main-pen nib use the same round pen ink.
        return .pen
    }

    private static func makeStrokes(_ stroke: InkStroke) -> [PKStroke] {
        guard let first = stroke.samples.first else { return [] }
        let appearance = stroke.appearance
        let straightTape = stroke.tool == .tape && appearance.straightTape &&
            stroke.samples.count > 1
        let samples: [StrokeSample]
        if straightTape, let last = stroke.samples.last { samples = [first, last] }
        else { samples = stroke.samples }

        let requestedBaseWidth = CGFloat(max(0.1, appearance.widthMM) / 148) *
            referenceSize.width
        // A .1 mm ballpoint becomes less than half a reference point on the
        // paper. Keep its minimum safely above a single antialiased pixel; the
        // user's stored millimeter setting remains unchanged.
        let minimumBallpointWidth: CGFloat =
            stroke.tool == .fineliner && appearance.kind == "ballpoint" ? 1.35 : 0.7
        let baseWidth = max(minimumBallpointWidth, requestedBaseWidth)
        let inkType = inkType(for: stroke)
        let calibration = widthCalibration(for: widthCalibrationMode(for: stroke))
        var alpha: CGFloat = 1
        if stroke.tool == .highlighter { alpha = CGFloat(appearance.markerOpacity) }
        if stroke.tool == .pencil { alpha = 0.72 }
        // Tape's colored layer is intentionally opaque; only its separate
        // shadow carries alpha. A legacy reveal tap must not wash out the ink.
        let ink = PKInk(inkType,
                        color: PenPalette.color(appearance.color).withAlphaComponent(alpha))

        let straightTapeAngle: CGFloat
        if straightTape, let last = samples.last {
            straightTapeAngle = atan2(CGFloat(last.y - first.y) * InkGeometry.pageAspect,
                                      CGFloat(last.x - first.x))
        } else {
            straightTapeAngle = 0
        }

        let isFountain = stroke.tool == .fineliner && appearance.kind == "fountain"
        let fountainSharpness = CGFloat(max(0, min(100, appearance.sharpness))) / 100
        let fountainRounding = CGFloat(max(0, min(3, appearance.rounding))) / 3
        let fountainCapLength = max(2, baseWidth *
            (0.8 + fountainSharpness * 4.8 + fountainRounding * 1.2))
        var totalTravel: CGFloat = 0
        if isFountain && samples.count > 1 {
            var previous = location(for: samples[0])
            for sample in samples.dropFirst() {
                let point = location(for: sample)
                totalTravel += hypot(point.x - previous.x, point.y - previous.y)
                previous = point
            }
        }

        // Points stay in page-reference units until every sample has been
        // shaped. Pattern dashes and interpolated nibs are therefore measured
        // with the same millimetre geometry the live renderer uses.
        var referencePoints: [PKStrokePoint] = []
        referencePoints.reserveCapacity(samples.count + 1)
        var easedForce = CGFloat(first.force).clamped(to: 0...1)
        var previousTime = first.time
        var previousLocation = location(for: first)
        var distanceAlong: CGFloat = 0
        for (index, sample) in samples.enumerated() {
            let point = location(for: sample)
            let rawForce = CGFloat(sample.force).clamped(to: 0...1)
            let elapsed = max(0, sample.time - first.time)
            let interval = max(0.004, sample.time - previousTime)
            let distance = index == 0 ? 0 : hypot(point.x - previousLocation.x,
                                                  point.y - previousLocation.y)
            distanceAlong += distance
            let force: CGFloat
            if isFountain && appearance.speedPressure {
                force = FountainNib.speedForce(distance: distance, interval: interval)
            } else {
                force = rawForce
            }
            easedForce += (force - easedForce) * (isFountain ? 0.50 : 0.38)

            let untrimmedWidth = width(for: stroke, base: baseWidth, force: easedForce,
                                       distance: distance, interval: interval)
            let nibWidth: CGFloat
            if isFountain && samples.count > 1 {
                let edgeDistance = min(distanceAlong, max(0, totalTravel - distanceAlong))
                let capProgress = min(1, edgeDistance / fountainCapLength)
                let taper = 1 - fountainSharpness * (1 - capProgress) *
                    (0.998 - fountainRounding * 0.85)
                nibWidth = max(0.16, untrimmedWidth * taper)
            } else {
                nibWidth = untrimmedWidth
            }
            let minorFactor: CGFloat
            if isFountain {
                minorFactor = 1 - 0.68 * fountainRounding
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
            } else if stroke.tool == .highlighter && appearance.kind == "rounded" {
                rotation = appearance.reactToRotation ? -CGFloat(sample.roll) : 0
            } else if stroke.tool == .tape {
                rotation = appearance.reactToRotation ? -CGFloat(sample.roll) : 0
            } else {
                rotation = CGFloat(sample.azimuth)
            }

            let targetPointSize: CGSize
            if stroke.tool == .tape {
                let tapeHeight = max(8, nibWidth)
                // TapeNib's ellipse is 9.5% as wide as it is tall (with a
                // 2-point minimum), not 19%. Apply the in-plane roll to its
                // local bounds instead of misusing PencilKit's tilt azimuth.
                let tapeSize = CGSize(width: max(2, tapeHeight * 0.095),
                                      height: tapeHeight)
                targetPointSize = rotatedNibBounds(tapeSize, angle: rotation,
                                                    rectangular: false)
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
            let projectedForce: CGFloat
            if stroke.tool == .pencil && appearance.pencilPressure {
                projectedForce = 0.8 + 0.2 * easedForce
            } else {
                projectedForce = 1.0
            }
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
        let scaleX = min(64, max(0.001, referenceWidth / calibration.renderedWidth))
        let scaleY = min(64, max(0.001, referenceHeight / calibration.renderedHeight))
        let strokeTransform = CGAffineTransform(scaleX: scaleX, y: scaleY)
        let shadowTransform = CGAffineTransform(a: scaleX, b: 0, c: 0,
                                                d: scaleY, tx: 0, ty: 3)
        func localPoint(_ point: PKStrokePoint) -> PKStrokePoint {
            PKStrokePoint(
                location: CGPoint(x: point.location.x / scaleX,
                                  y: point.location.y / scaleY),
                timeOffset: point.timeOffset,
                size: CGSize(
                    width: max(0.01, calibration.pointSize * point.size.width / referenceWidth),
                    height: max(0.01, calibration.pointSize * point.size.height / referenceHeight)),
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
            if stroke.tool == .tape {
                let shadowAlpha = 0.36 * alpha
                let shadowInk = PKInk(inkType,
                    color: UIColor.gray.withAlphaComponent(shadowAlpha))
                if let shadow = makeStroke(ink: shadowInk, path: path,
                    transform: shadowTransform) {
                    result.append(shadow)
                }
            }
            if let mark = makeStroke(ink: ink, path: path, transform: strokeTransform) {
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
            return .pencil
        case .highlighter:
            // The rounded tip uses PencilKit's marker geometry so its
            // non-square point size is interpreted as a marker nib; the round
            // tip keeps the pen ink's appearance but receives width calibration.
            return stroke.appearance.kind == "rounded" ? .marker : .pen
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
            return max(0.7, base * FountainNib.widthFactor(force: force,
                sensitivity: stroke.appearance.pressure))
        }
        if stroke.tool == .fineliner && stroke.appearance.kind == "brush" {
            let velocity = distance / CGFloat(max(0.004, interval))
            let fast = min(1, max(0, (velocity - 250) / 750))
            let adjustedForce = force * (1 - 0.58 * fast)
            return max(0.7, base * BrushNib.widthFactor(pressure: adjustedForce,
                sensitivity: stroke.appearance.pressure))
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
        return PKStrokePath(controlPoints: controlPoints, creationDate: Date())
    }

    private static func makeStroke(ink: PKInk, path: PKStrokePath,
                                   transform: CGAffineTransform) -> PKStroke? {
        PKStroke(ink: ink, path: path, transform: transform, mask: nil)
    }

    private static func location(for sample: StrokeSample) -> CGPoint {
        CGPoint(x: CGFloat(sample.x) * referenceSize.width,
                y: CGFloat(sample.y) * referenceSize.height)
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
