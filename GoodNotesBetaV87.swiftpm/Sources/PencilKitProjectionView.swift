import CoreImage
import PencilKit
import UIKit

/// A non-interactive PencilKit display surface for committed strokes.
/// NotebookView owns Pencil input; its legacy renderer paints active strokes
/// in screen-resolved overlays between the matching semantic ink layers.
final class PencilKitProjectionView: UIView {
    static let referenceSize = CGSize(width: 720, height: 720 * 210 / 148)
    private static let layerCount = 2 // highlighter, all other ink
    private static let zoomTileSize: CGFloat = 128
    private static let zoomTileBleed: CGFloat = 4
    private static let zoomTileMaximumDimension: CGFloat = 3072
    private static let zoomTileMemoryBudget = 96 * 1024 * 1024
    private static let zoomTileSupersampling: CGFloat = 1.0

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
    private struct CachedProjectedStroke {
        let stroke: InkStroke
        let projected: [PKStroke]
    }
    private static var projectedStrokeCache: [UUID: CachedProjectedStroke] = [:]
    private static let projectedStrokeCacheLimit = 2000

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
    private static let calibrationPointSize: CGFloat = 3
    /// Hover and the first painted sample use one force; otherwise the cursor
    /// and the first ink segment disagree before real pressure has arrived.
    private static let hoverForce: CGFloat = 0
    private static let calibrationRasterScale: CGFloat = 4
    private static let calibrationProbeLength: CGFloat = 64

    private let committedCanvases = (0..<PencilKitProjectionView.layerCount).map { _ in PKCanvasView(frame: .zero) }
    private let highResolutionTileContainers = (0..<PencilKitProjectionView.layerCount).map { _ in UIView(frame: .zero) }
    private let committedCanvasMasks = (0..<PencilKitProjectionView.layerCount).map { _ in CAShapeLayer() }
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
    private let fillOverlay = ProjectionOverlayView(frame: .zero)
    private let underlayObjectOverlay = ProjectionOverlayView(frame: .zero)
    private let crispUnderlayObjectView = UIImageView(frame: .zero)
    private let underlayBaseMask = CAShapeLayer()
    private let objectOverlay = ProjectionOverlayView(frame: .zero)
    private let objectBaseMask = CAShapeLayer()
    private let crispObjectView = UIImageView(frame: .zero)
    var hasAnyObjects: (() -> Bool)?
    var hasAnyUnderlayObjects: (() -> Bool)?
    var drawUnderlayObjects: ((CGContext, CGRect) -> Void)? {
        didSet {
            underlayObjectOverlay.drawObjects = drawUnderlayObjects
            underlayObjectOverlay.setNeedsDisplay()
            refreshCrispObjects()
        }
    }
    private var committedRevision: UInt64?
    private var committedSourceCount = 0
    private var committedSourceStrokes: [InkStroke] = []
    private var hiddenStrokeIDs: Set<UUID> = []
    private var committedProjectedStrokes = Array(repeating: [PKStroke](), count: PencilKitProjectionView.layerCount)
    private var committedLayerDrawings = Array(repeating: PKDrawing(), count: PencilKitProjectionView.layerCount)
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
            canvas.contentSize = Self.referenceSize
            canvas.contentOffset = .zero
        }
        fillOverlay.frame = pageBounds
        for container in highResolutionTileContainers { container.frame = pageBounds }
        underlayObjectOverlay.frame = pageBounds
        objectOverlay.frame = pageBounds
    }

    /// Mounts the projection at 1× paper coordinates inside `UIScrollView`'s
    /// zoomed paper view so pinch/pan transform paper + ink atomically on GPU.
    func setHostedPageSize(_ pageSize: CGSize) {
        hostedPageSize = pageSize
        guard pageSize.width > 0, pageSize.height > 0 else { return }
        bounds = CGRect(origin: .zero, size: Self.referenceSize)
        center = CGPoint(x: pageSize.width / 2, y: pageSize.height / 2)
        transform = CGAffineTransform(
            scaleX: pageSize.width / Self.referenceSize.width,
            y: pageSize.height / Self.referenceSize.height)
    }

    /// `InkStroke` coordinates are normalized to A5. PencilKit remains vector
    /// data; zoomed output is re-rasterized into bounded visible-page tiles so
    /// Core Animation never has to magnify a screen-resolution canvas bitmap.
    func setPageFrame(_ pageFrame: CGRect, viewport: CGRect,
                      allowsHighResolutionRefresh: Bool = true) {
        pageScreenFrame = pageFrame
        screenViewport = viewport
        let geometryUnchanged = pageFrame == lastConfiguredPageFrame &&
            viewport == lastConfiguredViewport && lastConfiguredPageFrame != .zero
        lastConfiguredPageFrame = pageFrame
        lastConfiguredViewport = viewport
        guard pageFrame.width > 0, pageFrame.height > 0 else {
            isHidden = true
            for container in highResolutionTileContainers { container.isHidden = true }
            for canvas in committedCanvases { canvas.layer.mask = nil }
            cancelHighResolutionRefresh()
            return
        }
        isHidden = false
        pageScale = pageFrame.width / Self.referenceSize.width
        if hostedPageSize == .zero {
            bounds = CGRect(origin: .zero, size: Self.referenceSize)
            center = CGPoint(x: pageFrame.midX, y: pageFrame.midY)
            transform = CGAffineTransform(scaleX: pageScale,
                                          y: pageFrame.height / Self.referenceSize.height)
        }
        if allowsHighResolutionRefresh {
            // A lift often only flips the idle flag without changing geometry.
            // Keep the already queued incremental commit refresh instead of
            // replacing it with a full-page rebuild.
            let hasQueuedRefresh = highResolutionRefreshWork != nil ||
                inFlightBakeGeneration != nil ||
                !pendingDirtyRects.isEmpty || pendingFullRefresh
            if !geometryUnchanged || (!hasQueuedRefresh && !hasCurrentHighResolutionTilesForViewport()) {
                scheduleHighResolutionRefresh(after: geometryUnchanged ? 0 : 0.05)
            }
        } else {
            cancelHighResolutionRefresh()
        }
        if let host = coordinateHostView ?? superview {
            updateLiveInkOverlayGeometry(screenBounds: host.bounds)
        }
    }

    /// Keep active vector ink screen-resolved while placing it in the matching
    /// semantic layer between PencilKit's committed layers.
    func updateLiveInkOverlayGeometry(screenBounds: CGRect) {
        guard !screenBounds.isEmpty,
              pageScreenFrame.width > 0, pageScreenFrame.height > 0 else { return }
        let scaleX = pageScreenFrame.width / Self.referenceSize.width
        let scaleY = pageScreenFrame.height / Self.referenceSize.height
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
    }

    func setLiveInkLayer(_ layer: Int?) {
        let layers: Set<Int> = layer.flatMap { liveInkOverlays.indices.contains($0) ? [$0] : [] } ?? []
        setActiveLiveInkLayers(layers)
    }

    func setActiveLiveInkLayers(_ layers: Set<Int>) {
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

    /// Prevents the unmasked low-resolution PKCanvasView from flashing behind
    /// the crisp vector live/handoff stroke on the first stroke(s) of a page
    /// before high-resolution tiles have been baked and swapped in.
    private func syncCommittedCanvasVisibility() {
        let tilesReady = !zoomTiles.isEmpty
        for layer in 0..<Self.layerCount {
            committedCanvases[layer].isHidden = !tilesReady && activeLiveInkLayers.contains(layer)
        }
    }

    private func refreshObjectLayer(
        hasContent: Bool,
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
            return
        }
        // V85 (#18): Always render the full-page base object layer so Sticky Notes
        // and Images off-screen at high zoom stay visible immediately while panning,
        // never popping in or clipping along the zoom viewport boundary.
        let pageBounds = CGRect(origin: .zero, size: Self.referenceSize)
        baseView.frame = pageBounds
        baseView.isHidden = false
        baseView.setNeedsDisplay()

        var targetRect = pageBounds
        if pageScreenFrame.width > 1, pageScreenFrame.height > 1,
           !screenViewport.isNull, !screenViewport.isEmpty {
            let visibleScreen = pageScreenFrame.intersection(screenViewport)
            if !visibleScreen.isNull && !visibleScreen.isEmpty {
                let scaleX = pageScreenFrame.width / Self.referenceSize.width
                let scaleY = pageScreenFrame.height / Self.referenceSize.height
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
            let maskPath = CGMutablePath()
            maskPath.addRect(pageBounds)
            maskPath.addRect(targetRect)
            baseMask.frame = pageBounds
            baseMask.path = maskPath
            baseView.layer.mask = baseMask
        }
    }

    func refreshCrispObjects() {
        let hasObjects = hasAnyObjects?() ??
            committedSourceStrokes.contains { $0.isNote || $0.noteParent != nil || $0.isImage }
        refreshObjectLayer(hasContent: hasObjects, draw: drawObjects,
                           baseView: objectOverlay, baseMask: objectBaseMask,
                           crispView: crispObjectView)
        let hasUnderlay = hasAnyUnderlayObjects?() ?? false
        refreshObjectLayer(hasContent: hasUnderlay, draw: drawUnderlayObjects,
                           baseView: underlayObjectOverlay, baseMask: underlayBaseMask,
                           crispView: crispUnderlayObjectView)
    }

    func updateLiveTipRect(_ screenRect: CGRect?, forLayer layer: Int? = nil) {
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
        guard liveInkOverlays.indices.contains(layer) else { return }
        liveInkOverlays[layer].setFrozenImage(image, screenRect: screenRect, scale: scale)
    }

    func clearAllFrozenLiveImages() {
        for overlay in liveInkOverlays {
            overlay.setFrozenImage(nil, screenRect: .zero, scale: 1)
            overlay.setTipFrame(nil)
        }
    }

    func invalidateLiveInk(_ rect: CGRect? = nil) {
        _ = rect
        guard !activeLiveInkLayers.isEmpty else { return }
        // Always repaint the full live tip view: partial dirty rectangles clip
        // round start/end caps into angular flats whenever the tail invalidates.
        for index in activeLiveInkLayers where liveInkOverlays.indices.contains(index) {
            liveInkOverlays[index].invalidateTip()
        }
    }

    /// Keep the screen-resolved lift overlay until the viewport's committed
    /// layer tiles have caught up; at ordinary zoom the PencilKit canvases are
    /// already at device resolution, so no tile wait is needed.
    func hasCurrentHighResolutionTilesForViewport() -> Bool {
        // While a swap is pending or baking in the background, the old tiles are
        // still the visible, stable image. The live vector overlay must not be
        // removed before the new tiles carry the committed stroke.
        guard !pendingFullRefresh, pendingDirtyRects.isEmpty,
              highResolutionRefreshWork == nil,
              inFlightBakeGeneration == nil else { return false }
        guard !isHidden, window != nil, pageScale > 0,
              committedProjectedStrokes.contains(where: { !$0.isEmpty }) else { return true }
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

    /// Several commits can arrive before the idle pass runs. Merge their dirty
    /// regions instead of cancelling earlier work, so no stroke is dropped from
    /// the incremental rebuild.
    private func requestHighResolutionRefresh(dirtyRects: [CGRect]?,
                                              after delay: TimeInterval) {
        if inFlightBakeGeneration != nil {
            if inFlightFullRefresh {
                pendingFullRefresh = true
            } else if !pendingFullRefresh {
                pendingDirtyRects.append(contentsOf: inFlightDirtyRects)
            }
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
        highResolutionRefreshWork?.cancel()
        highResolutionGeneration &+= 1
        let generation = highResolutionGeneration
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.highResolutionGeneration == generation else { return }
            self.highResolutionRefreshWork = nil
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

    /// PencilKit paints committed ink with a soft translucent edge while the
    /// live Core Graphics vector has a hard edge. At high zoom the difference
    /// is visible even with a 1:1 raster. TileImageSharpener applies a very
    /// small unsharp mask off-main-thread on the ordinary-ink tile only (never
    /// the translucent highlighter) to restore edge contrast.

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

    private func layerIndexSharpeningEnabled(screenScale: CGFloat,
                                             scale: CGFloat) -> Bool {
        scale > screenScale * 1.2
    }

    private func refreshHighResolutionTiles(dirtyRects: [CGRect]?) {
        guard !isHidden, pageScale > 0,
              committedProjectedStrokes.contains(where: { !$0.isEmpty }) else {
            for tile in zoomTiles.values { tile.views.forEach { $0.removeFromSuperview() } }
            zoomTiles.removeAll(keepingCapacity: true)
            zoomTileMemoryBytes = 0
            baselineValidTileRevision = nil
            for container in highResolutionTileContainers { container.isHidden = true }
            for canvas in committedCanvases { canvas.layer.mask = nil }
            onCommittedTilesSwapped?()
            return
        }
        let descriptors = visibleZoomTileDescriptors()
        guard !descriptors.isEmpty else {
            for container in highResolutionTileContainers { container.isHidden = true }
            for canvas in committedCanvases { canvas.layer.mask = nil }
            onCommittedTilesSwapped?()
            return
        }
        let revision = tileRevisionCounter
        let acceptedBaseRevision = baselineValidTileRevision ?? revision
        let scale = zoomTileRasterScale(for: descriptors)
        let screenScale = window?.screen.scale ?? UIScreen.main.scale
        let sharpenInk = layerIndexSharpeningEnabled(screenScale: screenScale, scale: scale)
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
                tile.views.forEach { $0.isHidden = true }
            }
            updateCommittedCanvasMasks(coveredRects: coveredRects)
            for container in highResolutionTileContainers {
                container.isHidden = coveredRects.isEmpty
            }
            CATransaction.commit()
            onCommittedTilesSwapped?()
            return
        }

        // Snapshot immutable inputs for off-main-thread rasterization so pencil
        // lifts, rapid follow-up strokes, hover shadows, and eraser sweeps never
        // stall the Main Thread.
        let generation = advanceBakeGeneration()
        inFlightBakeGeneration = generation
        inFlightFullRefresh = !hasDirtySubset
        inFlightDirtyRects = dirtyRects ?? []
        let drawingsSnapshot = committedLayerDrawings
        let layerHasInk = committedProjectedStrokes.map { !$0.isEmpty }
        let layerCount = Self.layerCount
        let gate = bakeGate

        tileBakeQueue.async { [weak self] in
            guard gate.current() == generation else { return }
            var bakedResults: [BakedTileResult] = []
            bakedResults.reserveCapacity(staleDescriptors.count)
            var totalBytes = 0

            for descriptor in staleDescriptors {
                if gate.current() != generation { return }
                var images: [UIImage?] = Array(repeating: nil, count: layerCount)
                var imageBytes = 0
                for layerIndex in 0..<layerCount where layerHasInk[layerIndex] {
                    if gate.current() != generation { return }
                    var image: UIImage?
                    // `PKDrawing.image` resolves adaptive ink colours against
                    // the current trait collection. Pin it to light because
                    // the paper underneath is always light.
                    UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                        image = drawingsSnapshot[layerIndex].image(
                            from: descriptor.renderRect, scale: scale)
                    }
                    if sharpenInk && layerIndex == 1, let raster = image {
                        image = TileImageSharpener.sharpen(raster)
                    }
                    images[layerIndex] = image
                    imageBytes += (image?.cgImage).map { $0.bytesPerRow * $0.height } ??
                        Int(ceil(descriptor.renderRect.width * scale) *
                            ceil(descriptor.renderRect.height * scale) * 4)
                }
                totalBytes += imageBytes
                bakedResults.append(BakedTileResult(
                    descriptor: descriptor,
                    images: images,
                    estimatedBytes: imageBytes))
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, gate.current() == generation else { return }
                self.inFlightBakeGeneration = nil
                self.inFlightFullRefresh = false
                self.inFlightDirtyRects.removeAll(keepingCapacity: true)
                if !self.pendingFullRefresh && self.pendingDirtyRects.isEmpty {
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
                            imageView.layer.magnificationFilter = scale >= screenScale ? .nearest : .linear
                            imageView.layer.minificationFilter = .linear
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
                    tile.views.forEach { $0.isHidden = true }
                }
                self.updateCommittedCanvasMasks(coveredRects: coveredRects)
                for container in self.highResolutionTileContainers {
                    container.isHidden = coveredRects.isEmpty
                }
                self.syncCommittedCanvasVisibility()
                self.refreshCrispObjects()
                CATransaction.commit()
                // Remove the live vector in the same run-loop turn in which the
                // committed tiles became visible: no frame can show both.
                self.onCommittedTilesSwapped?()
            }
        }
    }

    private func trimZoomTiles(keeping required: Set<ZoomTileKey>, budget: Int) {
        while zoomTileMemoryBytes > budget {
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
        cancelHighResolutionRefresh()
        for tile in zoomTiles.values { tile.views.forEach { $0.removeFromSuperview() } }
        zoomTiles.removeAll(keepingCapacity: true)
        zoomTileMemoryBytes = 0
        for container in highResolutionTileContainers { container.isHidden = true }
        for canvas in committedCanvases { canvas.layer.mask = nil }
        syncCommittedCanvasVisibility()
    }

    private func rebuildProjectedDrawingsFromSource() {
        let visible = hiddenStrokeIDs.isEmpty
            ? committedSourceStrokes
            : committedSourceStrokes.filter { !hiddenStrokeIDs.contains($0.id) }
        committedProjectedStrokes = Self.project(visible)
        committedLayerDrawings = committedProjectedStrokes.map { PKDrawing(strokes: $0) }
        for layer in 0..<Self.layerCount {
            committedCanvases[layer].drawing = committedLayerDrawings[layer]
        }
    }

    private static func isPaperInkStroke(_ stroke: InkStroke) -> Bool {
        !stroke.isNote && !stroke.isImage && stroke.noteParent == nil &&
            !stroke.samples.isEmpty &&
            stroke.tool != .eraser && stroke.tool != .lasso
    }

    private static func paperInkSubset(_ strokes: [InkStroke]) -> [InkStroke] {
        strokes.filter(isPaperInkStroke)
    }

    func setCommitted(_ strokes: [InkStroke], revision: UInt64, force: Bool = false,
                      dirtyRects: [CGRect]? = nil,
                      preserveUnaffectedTiles: Bool = false,
                      allowsHighResolutionRefresh: Bool = true) {
        guard force || committedRevision != revision else { return }
        // V85 (#13): Writing inside, moving, resizing, or folding Sticky Notes
        // (or manipulating Images) does not modify paper PencilKit strokes.
        // Keep all high-resolution ink tiles completely untouched!
        if !force && Self.paperInkSubset(committedSourceStrokes) == Self.paperInkSubset(strokes) {
            committedRevision = revision
            committedSourceStrokes = strokes
            committedSourceCount = strokes.count
            refreshCrispObjects()
            return
        }
        let canPreserveTiles = preserveUnaffectedTiles &&
            (dirtyRects.map { !$0.isEmpty } ?? false) && !zoomTiles.isEmpty
        if canPreserveTiles {
            if baselineValidTileRevision == nil {
                baselineValidTileRevision = tileRevisionCounter
            }
        } else {
            // Structural full-page changes (undo, clear, note moves) replace
            // the tile set cleanly instead of leaving stale tiles behind.
            invalidateHighResolutionTiles()
        }
        tileRevisionCounter &+= 1
        committedRevision = revision
        committedSourceStrokes = strokes
        committedSourceCount = strokes.count
        rebuildProjectedDrawingsFromSource()
        fillOverlay.setNeedsDisplay()
        refreshCrispObjects()
        if allowsHighResolutionRefresh {
            requestHighResolutionRefresh(dirtyRects: canPreserveTiles ? dirtyRects : nil, after: 0)
        }
    }

    /// Temporarily hides specific stroke IDs from the committed PencilKit layers
    /// (used for GPU Lasso transform previews and Precision Eraser live cuts)
    /// while updating only the local tiles that intersect those strokes.
    func setHiddenStrokeIDs(_ ids: Set<UUID>, dirtyRects: [CGRect]? = nil,
                            allowsHighResolutionRefresh: Bool = true) {
        guard ids != hiddenStrokeIDs else { return }
        let changedIDs = ids.symmetricDifference(hiddenStrokeIDs)
        hiddenStrokeIDs = ids
        // V85 (#13): Hiding/showing Sticky Notes, note children, or Images never
        // alters PencilKit ink layers — skip tile invalidation completely!
        let affectsPaperInk = committedSourceStrokes.contains { stroke in
            changedIDs.contains(stroke.id) && Self.isPaperInkStroke(stroke)
        }
        guard affectsPaperInk else {
            refreshCrispObjects()
            return
        }
        let canPreserveTiles = (dirtyRects.map { !$0.isEmpty } ?? false) && !zoomTiles.isEmpty
        if canPreserveTiles {
            if baselineValidTileRevision == nil {
                baselineValidTileRevision = tileRevisionCounter
            }
        } else if !zoomTiles.isEmpty {
            invalidateHighResolutionTiles()
        }
        tileRevisionCounter &+= 1
        rebuildProjectedDrawingsFromSource()
        fillOverlay.setNeedsDisplay()
        refreshCrispObjects()
        if allowsHighResolutionRefresh {
            requestHighResolutionRefresh(dirtyRects: canPreserveTiles ? dirtyRects : nil, after: 0)
        }
    }

    /// Reuse immutable PencilKit strokes for a simple page append. Structural
    /// edits and note-owned marks take the full-sync path instead.
    func appendCommitted(_ stroke: InkStroke, previousSourceCount: Int,
                         revision: UInt64, dirtyRect: CGRect? = nil,
                         allowsHighResolutionRefresh: Bool = true) -> Bool {
        guard previousSourceCount == committedSourceCount,
              !stroke.isNote, !stroke.isImage, stroke.noteParent == nil,
              !stroke.samples.isEmpty else { return false }
        let appended = Self.project([stroke])
        guard appended.contains(where: { !$0.isEmpty }) else { return false }
        if !zoomTiles.isEmpty, dirtyRect != nil, baselineValidTileRevision == nil {
            baselineValidTileRevision = tileRevisionCounter
        }
        tileRevisionCounter &+= 1
        committedSourceStrokes.append(stroke)
        if !hiddenStrokeIDs.contains(stroke.id) {
            for layer in 0..<Self.layerCount where !appended[layer].isEmpty {
                committedProjectedStrokes[layer].append(contentsOf: appended[layer])
                committedLayerDrawings[layer] = PKDrawing(strokes: committedProjectedStrokes[layer])
                committedCanvases[layer].drawing = committedLayerDrawings[layer]
            }
        }
        committedSourceCount += 1
        committedRevision = revision
        if stroke.appearance.fillOpacity > 0 { fillOverlay.setNeedsDisplay() }
        if stroke.isNote || stroke.noteParent != nil || stroke.isImage ||
           (hasAnyUnderlayObjects?() ?? false) {
            refreshCrispObjects()
        }
        syncCommittedCanvasVisibility()
        if allowsHighResolutionRefresh {
            let rects: [CGRect]? = zoomTiles.isEmpty ? nil : dirtyRect.map { [$0] }
            requestHighResolutionRefresh(dirtyRects: rects, after: 0)
        }
        return true
    }

    func invalidateDecorations() {
        fillOverlay.setNeedsDisplay()
        refreshCrispObjects()
    }

    private static func cachedProjectedStrokes(for stroke: InkStroke) -> [PKStroke] {
        if let cached = projectedStrokeCache[stroke.id], cached.stroke == stroke {
            return cached.projected
        }
        let built = makeStrokes(stroke)
        if projectedStrokeCache.count >= projectedStrokeCacheLimit {
            projectedStrokeCache.removeAll(keepingCapacity: true)
        }
        projectedStrokeCache[stroke.id] = CachedProjectedStroke(stroke: stroke, projected: built)
        return built
    }

    private static func project(_ source: [InkStroke]) -> [[PKStroke]] {
        // Note-owned marks, note cards, and inserted images remain app objects
        // painted by the crisp/base object overlays because PencilKit has no
        // note/clip/image primitives.
        let ordered = source.enumerated().filter { isPaperInkStroke($0.element) }.sorted { left, right in
            let leftLayer = layer(for: left.element)
            let rightLayer = layer(for: right.element)
            return leftLayer == rightLayer ? left.offset < right.offset : leftLayer < rightLayer
        }
        var result = Array(repeating: [PKStroke](), count: layerCount)
        for item in ordered {
            result[layer(for: item.element)].append(contentsOf: cachedProjectedStrokes(for: item.element))
        }
        return result
    }

    private static func layer(for stroke: InkStroke) -> Int {
        // Only the highlighter keeps its own layer behind all normal ink.
        if stroke.tool == .highlighter { return 0 }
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
        // Pencil's textured ink needs a larger anchor for a legible grain;
        // the mask supplies geometry, so the visible width stays unchanged.
        return mode == .pencil ? 6 : calibrationPointSize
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

    private static func makeStrokes(_ stroke: InkStroke) -> [PKStroke] {
        guard let first = stroke.samples.first else { return [] }
        let appearance = stroke.appearance
        let requestedReferenceWidth = CGFloat(max(0.1, appearance.widthMM) / 148) *
            referenceSize.width
        // PencilKit honours transforms below 1 (PKDrawing.transformed is
        // explicitly documented for scale 0.5), so the app-side floor can be
        // as small as the live/hover floor. A visible 3 pt anchor plus the
        // stroke transform reproduces 0.1 mm instead of clamping it to ~0.4 mm.
        let minimumReferenceWidth: CGFloat = 0.05
        let baseWidth = max(minimumReferenceWidth, requestedReferenceWidth)

        if stroke.tool == .pencil && !stroke.isClosedFragment {
            return makePencilStrokes(stroke, baseWidth: baseWidth)
        }

        let straightTape = stroke.tool == .tape && appearance.straightTape &&
            stroke.samples.count > 1
        let samples: [StrokeSample]
        if straightTape, let last = stroke.samples.last { samples = [first, last] }
        else { samples = stroke.samples }

        let inkType = inkType(for: stroke)
        let calibration = widthCalibration(for: widthCalibrationMode(for: stroke))
        var alpha: CGFloat = 1
        if stroke.tool == .highlighter { alpha = CGFloat(appearance.markerOpacity) }
        if stroke.tool == .pencil { alpha = 0.72 }
        if stroke.tool == .tape && stroke.tapeRevealed { alpha = 0.38 }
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
        let isBrush = stroke.tool == .fineliner && appearance.kind == "brush"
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

        let samplePoints = samples.map { location(for: $0) }
        // Brush uses the exact same pressure curve and easing as NotebookView's
        // live renderer so live and committed strokes stay identical and high
        // sensitivity produces full calligraphic dynamic range.
        let brushMaskWidths: [CGFloat] = isBrush ? BrushNib.strokeWidths(
            points: samplePoints, samples: samples, baseWidth: baseWidth,
            pageWidth: referenceSize.width, sensitivity: appearance.pressure,
            initialForce: samples.count > 1 ? Self.hoverForce : nil) : []

        // Points stay in page-reference units until every sample has been
        // shaped. Pattern dashes and interpolated nibs are therefore measured
        // with the same millimetre geometry the live renderer uses.
        var referencePoints: [PKStrokePoint] = []
        referencePoints.reserveCapacity(samples.count + 1)
        var easedForce: CGFloat = (isFountain || isBrush) ? Self.hoverForce :
            CGFloat(first.force).clamped(to: 0...1)
        var previousTime = first.time
        var previousLocation = samplePoints[0]
        var distanceAlong: CGFloat = 0
        var fountainMaskForces: [CGFloat] = []
        var fountainMaskRolls: [CGFloat] = []
        fountainMaskForces.reserveCapacity(samples.count)
        fountainMaskRolls.reserveCapacity(samples.count)
        for (index, sample) in samples.enumerated() {
            let point = samplePoints[index]
            let rawForce = CGFloat(sample.force).clamped(to: 0...1)
            let elapsed = max(0, sample.time - first.time)
            let interval = max(0.004, sample.time - previousTime)
            let distance = index == 0 ? 0 : hypot(point.x - previousLocation.x,
                                                  point.y - previousLocation.y)
            distanceAlong += distance
            let force: CGFloat
            if index == 0 && (isFountain || isBrush) {
                force = Self.hoverForce
            } else if isFountain && appearance.speedPressure {
                force = FountainNib.speedForce(distance: distance, interval: interval)
            } else {
                force = rawForce
            }
            let smoothing: CGFloat = isFountain ? 0.50 :
                stroke.tool == .pencil ? 0.72 : 0.38
            easedForce += (force - easedForce) * smoothing

            let untrimmedWidth: CGFloat
            if isBrush && brushMaskWidths.indices.contains(index) {
                untrimmedWidth = brushMaskWidths[index]
            } else {
                untrimmedWidth = width(for: stroke, base: baseWidth, force: easedForce,
                                       distance: distance, interval: interval)
            }
            if isFountain {
                fountainMaskForces.append(easedForce)
                fountainMaskRolls.append(appearance.fountainRotation ?
                    -CGFloat(sample.roll) : 0)
            }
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
                if stroke.shape?.kind == .line,
                   let startPoint = samplePoints.first, let endPoint = samplePoints.last {
                    rotation = atan2(endPoint.y - startPoint.y, endPoint.x - startPoint.x) + .pi / 2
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
        if stroke.tool == .highlighter, appearance.kind == "rounded" {
            let rolls: [CGFloat]
            if stroke.shape?.kind == .line,
               let firstPoint = samplePoints.first, let lastPoint = samplePoints.last {
                let direction = atan2(lastPoint.y - firstPoint.y, lastPoint.x - firstPoint.x)
                rolls = Array(repeating: direction + .pi / 2, count: samplePoints.count)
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
                let angle = atan2(CGFloat(last.y - first.y) * InkGeometry.pageAspect,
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
            primaryMaskPath = FountainNib.sweptPath(
                points: samplePoints,
                forces: fountainMaskForces, rolls: fountainMaskRolls,
                baseWidth: baseWidth, pressure: appearance.pressure,
                rounding: appearance.rounding, sharpness: appearance.sharpness,
                rotates: appearance.fountainRotation)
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
            return .pencil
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
                sensitivity: stroke.appearance.pressure))
        }
        if stroke.tool == .fineliner && stroke.appearance.kind == "brush" {
            let velocity = distance / CGFloat(max(0.004, interval))
            let speedAttenuation = max(0.82, 1.0 - max(0, velocity - 700) / 3600)
            return max(0.05, base * BrushNib.widthFactor(pressure: force * speedAttenuation,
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
                                   transform: CGAffineTransform,
                                   mask: UIBezierPath? = nil) -> PKStroke? {
        PKStroke(ink: ink, path: path, transform: transform, mask: mask)
    }

    private static func location(for sample: StrokeSample) -> CGPoint {
        CGPoint(x: CGFloat(sample.x) * referenceSize.width,
                y: CGFloat(sample.y) * referenceSize.height)
    }

    /// Renders committed Bleistift strokes on PencilKit's native GPU-accelerated
    /// `.pencil` ink so colored-pencil grain, pressure shading, and tilt
    /// broadening stay lightweight, silky-fast, and matched to `PencilGrain`.
    private static func makePencilStrokes(_ stroke: InkStroke,
                                          baseWidth: CGFloat) -> [PKStroke] {
        let samples = stroke.samples
        guard let firstSample = samples.first else { return [] }
        let appearance = stroke.appearance
        let points = samples.map { location(for: $0) }
        let minStep = max(0.6, min(2.2, baseWidth * 0.18))
        let keptIndices = points.count <= 2 ? Array(points.indices) :
            StrokePointDecimator.indices(points, minDistance: minStep)

        let calibration = widthCalibration(for: .pencil)
        // V87 (#1): Keep fine small-pencil particle scale across ALL normal
        // widths (0.10–2.00 mm) by widening PKStrokePoint.size directly rather
        // than magnifying a tiny stroke with a large transform (which blurred grain).
        let renderedAnchor = max(1, calibration.renderedWidth)
        let naturalScale = baseWidth / renderedAnchor
        let maxFineGrainScale: CGFloat = 0.55
        let maxNativePointSize: CGFloat = 26.0
        let scale: CGFloat
        if naturalScale <= maxFineGrainScale {
            scale = max(0.001, naturalScale)
        } else {
            scale = min(256, max(maxFineGrainScale, baseWidth / maxNativePointSize))
        }
        let inverseScale = 1 / scale
        let strokeTransform = CGAffineTransform(scaleX: scale, y: scale)
        let nominalPointDiameter = calibration.pointSize * (baseWidth / (renderedAnchor * scale))

        var controlPoints: [PKStrokePoint] = []
        controlPoints.reserveCapacity(keptIndices.count)
        var softenedForce = CGFloat(firstSample.force).clamped(to: 0...1)

        for idx in keptIndices {
            let sample = samples[idx]
            let point = points[idx]
            let rawForce = CGFloat(sample.force).clamped(to: 0...1)
            softenedForce += (rawForce - softenedForce) * 0.42
            let effectiveForce = appearance.pencilPressure ? softenedForce : 0.65
            let strength = PencilGrain.pressureStrength(
                force: effectiveForce, pressureEnabled: appearance.pencilPressure)
            let rawAltitude = CGFloat(sample.altitude).clamped(to: 0.16...(.pi / 2))
            let altitude = appearance.pencilTilt ? rawAltitude : (.pi / 2)
            let tilt = PencilGrain.tiltAmount(
                altitude: altitude, tiltEnabled: appearance.pencilTilt)

            let widthMultiplier = (0.86 + 0.30 * sqrt(strength)) * (1 + tilt * 1.45)
            let pointDiameter = nominalPointDiameter * widthMultiplier
            let opacity = min(0.96, max(0.18, (0.20 + 0.76 * strength) * (1 - tilt * 0.25)))
            let pkForce = appearance.pencilPressure ? max(0.12, min(1.0, 0.12 + 0.88 * strength)) : 0.65
            let pkAzimuth = appearance.pencilTilt ? CGFloat(sample.azimuth) : 0
            let timeOffset = max(0, sample.time - firstSample.time)

            controlPoints.append(PKStrokePoint(
                location: CGPoint(x: point.x * inverseScale, y: point.y * inverseScale),
                timeOffset: timeOffset,
                size: CGSize(width: pointDiameter, height: pointDiameter),
                opacity: opacity,
                force: pkForce,
                azimuth: pkAzimuth,
                altitude: altitude))
        }

        guard let path = makePath(controlPoints) else { return [] }
        let ink = PKInk(.pencil, color: PenPalette.color(appearance.color))
        guard let pkStroke = makeStroke(ink: ink, path: path,
                                        transform: strokeTransform, mask: nil) else {
            return []
        }
        return [pkStroke]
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

private enum TileImageSharpener {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func sharpen(_ image: UIImage) -> UIImage? {
        guard let cgImage = image.cgImage,
              let filter = CIFilter(name: "CIUnsharpMask") else { return image }
        let input = CIImage(cgImage: cgImage)
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(0.45, forKey: kCIInputRadiusKey)
        filter.setValue(0.32, forKey: "inputIntensity")
        guard let output = filter.outputImage,
              let sharpened = context.createCGImage(output, from: input.extent) else {
            return image
        }
        return UIImage(cgImage: sharpened,
                       scale: image.scale, orientation: image.imageOrientation)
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
        let clamped = bounds.isEmpty ? rect.integral : rect.integral.intersection(bounds)
        if clamped.isNull || clamped.isEmpty {
            customTipFrame = .zero
            tipView.frame = .zero
        } else {
            customTipFrame = clamped
            tipView.frame = clamped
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
