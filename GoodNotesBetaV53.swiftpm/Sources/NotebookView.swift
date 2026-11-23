import UIKit

// UIKit owns touch routing. Finger touches navigate; Pencil touches make ink.
// No PencilKit; only the requested close/chevron controls use SF Symbols.
final class NotebookView: UIView, UIEditMenuInteractionDelegate, UIGestureRecognizerDelegate {
    // The opener wins the hit test while its window is open. A bubble can
    // overlap the same button (especially in the first layout after launch).
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if draggingFloating { return self } // No second control receives a drag's input.
        var opener: UIView?
        if let kind = preparedPanelKind {
            opener = preparedButtons.first(where: { $0.0 == kind })?.1
        } else if penPanel != nil { opener = penSource }
        else if let kind = openPopover {
            switch kind {
            case .lasso, .lassoAdvanced: opener = lassoButton
            case .laser: opener = preparedButtons.first(where: { $0.0 == .laser })?.1
            case .modes: opener = modeButton
            case .controls: opener = controlsButton
            }
        }
        if let opener, !opener.isHidden, opener.alpha > 0.01 {
            let local = opener.convert(point, from: self)
            if opener.bounds.contains(local) {
                return opener.hitTest(local, with: event) ?? opener
            }
        }
        return super.hitTest(point, with: event)
    }

    private let upperBar = UIView()
    private let lowerBar = UIView()
    private let barContainer = BarContainerView()
    private let floatingBar = UIView()
    private let modeButton = EraserModeButton(frame: .zero)
    private let controlsButton = AccessoryButton(frame: .zero)
    private let sizeButtons = [EraserSizeButton(index: 0, diameter: 28),
                               EraserSizeButton(index: 1, diameter: 50),
                               EraserSizeButton(index: 2, diameter: 80)]
    private let popover = AccessoryBubble(frame: .zero)
    private let penBubble = AccessoryBubble(frame: .zero)
    private var penPanel: (UIViewController & BubbleHostedPanel)?
    private weak var penSource: UIView?
    private var penSelectionOnly = false
    private weak var closingPenView: UIView?
    private var penBubbleEpoch = 0
    private let popoverTitle = UILabel()
    private let popoverClose = GlassCloseButton(frame: .zero)
    private let popoverBack = GlassBackButton(frame: .zero)
    private let lassoModeChoices = [LassoModeChoice(mode: .freehand),
                                    LassoModeChoice(mode: .rectangle)]
    private let lassoFilterHeading = UILabel()
    private let lassoFilterLabel = UILabel()
    private let lassoFilterIcon = UIImageView()
    private let lassoFilterSwitch = PencilSwitch()
    private let noteLassoLabel = UILabel()
    private let noteLassoIcon = UIImageView()
    private let noteLassoSwitch = PencilSwitch()
    private let noteLassoRow = UIView()
    private let extraLassoLabels = (0..<3).map { _ in UILabel() }
    private let extraLassoIcons = (0..<3).map { _ in UIImageView() }
    private let extraLassoSwitches = (0..<3).map { _ in PencilSwitch() }
    private let extraLassoRows = (0..<3).map { _ in UIView() }
    private let extraEraserLabels = (0..<3).map { _ in UILabel() }
    private let extraEraserIcons = (0..<3).map { _ in UIImageView() }
    private let extraEraserSwitches = (0..<3).map { _ in PencilSwitch() }
    private let extraEraserRows = (0..<3).map { _ in UIView() }
    private let lassoFilterHoverRow = UIView()
    private let lassoAdvancedButton = RoundedActionButton(frame: .zero)
    private let lassoRotationLabel = UILabel()
    private let lassoRotationSwitch = PencilSwitch()
    private let lassoRotationHoverRow = UIView()
    private let lassoRotationExplanation = UILabel()
    private let lassoCloseLoopLabel = UILabel()
    private let lassoCloseLoopSwitch = PencilSwitch()
    private let lassoCloseLoopHoverRow = UIView()
    private let lassoColorHoverRow = UIView()
    private let lassoColorLabel = UILabel()
    private let lassoColorButton = AccessoryButton(frame: .zero)
    private let lassoResetButton = RoundedActionButton(frame: .zero)
    private let filterHeading = UILabel()
    private let filterLabel = UILabel()
    private let filterIcon = UIImageView()
    private let filterSwitch = PencilSwitch()
    private let filterHoverRow = UIView()
    private let autoHoverRow = UIView()
    private let filterHint = UILabel()
    private let settingsDivider = UIView()
    private let clearPageButton = RoundedActionButton(frame: .zero)
    private let autoLabel = UILabel()
    private let autoSwitch = PencilSwitch()
    private let resetEraserButton = RoundedActionButton(frame: .zero)
    private let squeezeRing = EmptyRadialBar(frame: .zero)
    private var squeezeArmed = false
    private let preparedPanel = AccessoryBubble(frame: .zero)
    private let preparedPanelTitle = UILabel()
    private let preparedPanelClose = GlassCloseButton(frame: .zero)
    private var preparedPanelKind: PreparedTool?
    private var toolBeforePreparedPanel: DrawingTool = .fineliner
    private var preparedBeforePreparedPanel: PreparedTool?
    private let undoTimeline = UndoTimelineView(frame: .zero)
    private var scrubStart: CGPoint = .zero
    private var scrubCount = 0
    private var scrubTravel: CGFloat = 0
    private var scrubOriginal: [InkStroke]?
    private var restoringHistoryBar = false
    private var scrubIsPencil = false
    private var scrubRedoMode = false
    private var scrubRailFrame: CGRect = .zero
    private var scrubUndoFrame: CGRect = .zero
    private var scrubRedoFrame: CGRect = .zero
    private let modeChoices = EraserMode.allCases.map { EraserModeChoice(mode: $0) }
    private let eraserModeDescription = UILabel()
    private enum PopoverKind: Equatable { case modes, controls, lasso, lassoAdvanced, laser }
    private var lassoItems: [UIView] {
        // Do not concatenate arrays of mixed UIKit subclasses in a single
        // expression: Swift Playgrounds times out on the type inference here.
        var items: [UIView] = []
        for choice in lassoModeChoices { items.append(choice) }
        items.append(lassoFilterHeading)
        items.append(lassoFilterLabel)
        items.append(lassoFilterSwitch)
        items.append(lassoFilterHoverRow)
        items.append(lassoFilterIcon)
        items.append(lassoAdvancedButton)
        for label in extraLassoLabels { items.append(label) }
        for icon in extraLassoIcons { items.append(icon) }
        for toggle in extraLassoSwitches { items.append(toggle) }
        for row in extraLassoRows { items.append(row) }
        items += [noteLassoLabel, noteLassoIcon, noteLassoSwitch, noteLassoRow]
        return items
    }
    private var lassoAdvancedItems: [UIView] {
        let items: [UIView] = [lassoRotationLabel, lassoRotationSwitch, lassoRotationHoverRow,
            lassoRotationExplanation, lassoCloseLoopLabel, lassoCloseLoopSwitch,
            lassoCloseLoopHoverRow, lassoColorHoverRow, lassoColorLabel, lassoColorButton,
            lassoResetButton]
        return items
    }
    private var settingsItems: [UIView] {
        var items: [UIView] = [filterHeading, filterLabel, filterIcon, filterSwitch,
            filterHoverRow, filterHint, settingsDivider, clearPageButton,
            autoLabel, autoSwitch, autoHoverRow, resetEraserButton]
        for label in extraEraserLabels { items.append(label) }
        for icon in extraEraserIcons { items.append(icon) }
        for toggle in extraEraserSwitches { items.append(toggle) }
        for row in extraEraserRows { items.append(row) }
        return items
    }
    private var openPopover: PopoverKind?
    private let historyBar = UIView()
    private let undoButton = HistoryButton(type: .custom)
    private let redoButton = HistoryButton(type: .custom)
    private let upperShape = CAShapeLayer()
    private let lowerShape = CAShapeLayer()
    private let selectedTile = UIView()
    private let penHoverFrame = UIView()
    private let eraserHoverFrame = UIView()
    private let bar2Left = ["Sidebar", "Search", "World", "ReadOnly"].map { _ in PreparedBarButton(frame: .zero) }
    private let bar2Right = ["AddPage", "Share", "More"].map { _ in PreparedBarButton(frame: .zero) }
    private let homeButton = PreparedBarButton(frame: .zero)
    private let lassoButton = ToolButton(type: .custom)
    private let lassoChevron = UIImageView(image: UIImage(systemName: "chevron.down"))
    private var animatingLassoWidth = false
    private var animatingLaserWidth = false
    private var animatingToolRow = false
    private var toolRowEpoch = 0
    private var animatingSelectedTile = false
    private let lassoDivider = UIView()
    private let lassoHoverFrame = UIView()
    private let penButton = ToolButton(type: .custom)
    private let eraserButton = ToolButton(type: .custom)
    private var preparedHoverFrames: [UIView] = []
    private enum PreparedTool: String, CaseIterable {
        case text, stickers, images, forms, note, laser
        var title: String {
            switch self {
            case .text: return "Text"
            case .stickers: return "Objekte (Sticker)"
            case .images: return "Bilder"
            case .forms: return "Formen"
            case .note: return "Notizzettel"
            case .laser: return "Laserpointer"
            }
        }
        var icon: String {
            switch self {
            case .text: return "BWText"
            case .stickers: return "BWSticker"
            case .images: return "BWImages"
            case .forms: return "BWFormsTool"
            case .note: return "BWNote"
            case .laser: return "BWLaser"
            }
        }
        var hasEmptyDock: Bool { self == .text || self == .forms || self == .note }
    }
    private var preparedTool: PreparedTool? = PreparedTool(rawValue:
        UserDefaults.standard.string(forKey: "goodnotes.preparedTool") ?? "")
    private let laserChevron = UIImageView(image: UIImage(systemName: "chevron.down",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .medium)))
    private var laserPointMode = UserDefaults.standard.object(forKey: "goodnotes.laserPointMode") as? Bool ?? true
    private let laserChoices = [AccessoryButton(frame: .zero), AccessoryButton(frame: .zero)]
    private let laserOverlay = LaserOverlay(frame: .zero)
    private weak var laserTouch: UITouch?
    private var laserLineNeedsBreak = false
    private var laserExpiry: Timer?
    private var laserEpoch = 0
    private var laserFadeLink: CADisplayLink?
    private var laserFadeStart: CFTimeInterval = 0
    private lazy var preparedButtons: [(PreparedTool, ToolButton)] = PreparedTool.allCases.map {
        ($0, ToolButton(type: .custom))
    }
    private let hoverOverlay = PencilHoverOverlay(frame: .zero)
    private let previewOverlay = ToolPreviewOverlay(frame: .zero)
    private let selectionOverlay = SelectionOverlay(frame: .zero)
    private let selectionBar = SelectionActionBar(frame: .zero)
    private let copyNotice = UILabel()
    private var copyTimer: Timer?
    private var selectedIDs: Set<UUID> = []
    private var selectionPath: [CGPoint] = []
    private var dropTargetNoteID: UUID?
    private var dragSourceNoteID: UUID?
    private var lassoPoints: [CGPoint] = []
    private var lassoTouch: UITouch?
    private var lassoMode: LassoMode = LassoMode(rawValue:
        UserDefaults.standard.string(forKey: "goodnotes.lassoMode") ?? "") ?? .freehand
    private var lassoIncludePen = UserDefaults.standard.object(forKey: "goodnotes.lassoIncludePen") as? Bool ?? true
    private var closeLassoWhileDrawing = UserDefaults.standard.bool(forKey: "goodnotes.closeLassoWhileDrawing")
    private static let defaultLassoColor = UIColor(red: 0.10, green: 0.31, blue: 0.19, alpha: 1)
    private var lassoColor: UIColor = {
        guard let rgba = UserDefaults.standard.array(forKey: "goodnotes.lassoColor") as? [Double],
              rgba.count == 4 else { return NotebookView.defaultLassoColor }
        return UIColor(red: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3])
    }()
    private var pencilRotationEnabled = UserDefaults.standard.object(forKey:
        "goodnotes.pencilRotationEnabled") as? Bool ?? true
    private var clipboard: [InkStroke] = [] // In-app only: handwriting, not UIPasteboard strings.
    private var clipboardCenter: CGPoint = .zero
    private var selectionResize = false
    private var selectionDirectShape: UUID?
    private var clippedHandleIndices: [Int] = []
    private var lassoPageEpoch = 0
    private var lassoDepartingButton: UIView?
    private var transformTouch: UITouch?
    private var transformStart: CGPoint = .zero
    private var transformBounds: CGRect = .zero
    private var transformBefore: [InkStroke] = []
    private var transformPathSnapshot: [CGPoint] = []
    // Selection movement reuses a cached base with the moving objects removed.
    // Only the changing region is repainted while the selected strokes are live.
    private var transformInkIDs: Set<UUID> = []
    private var transformIndices: [Int] = []
    private var transformBaseRegion: CGRect = .null // local page coordinates
    private var transformLiveBounds: CGRect = .null // canvas coordinates
    private var selectionBaseLayers: [CGLayer?]?
    private var selectionBaseStrokeCount = -1
    private var selectionBaseSize: CGSize = .zero
    private var selectionBaseScale: CGFloat = 0
    // Canvas-space region for scrub/selection edits. Full-page rendering is an
    // explicit escape only when a trustworthy baked base cannot be used.
    private var liveEditRegion: CGRect = .null
    private var liveEditNeedsFullPage = false
    private var pastePoint: CGPoint = .zero
    private var pasteMenuInteraction: UIEditMenuInteraction!
    private var pasteMenuVisible = false
    private var selectionMenuRequested = false
    private var selectionBarVisible = false
    private var transformHandle: Int?
    private var transformRotation = false
    private var closingFragment = false
    private var mergingFragment: (id: UUID, endpoint: Int)?
    private var lastSelectionSnapTime: TimeInterval = 0
    private var lastPencilRoll: CGFloat?
    private var accumulatedRoll: CGFloat = 0
    private var barrelRotationActive = false
    private var lastRotationSnap: Int?
    private var lastShapePreviewTime: TimeInterval = 0
    private var previewShape: InkShape?
    private var fingerDown: [UITouch: CGPoint] = [:]
    private var outsidePencilDown: [UITouch: CGPoint] = [:]
    private var fingerHoldTimer: Timer?
    private let legacyFeedback = UISelectionFeedbackGenerator()
    // Stored properties cannot be conditionally available. Keep the cached
    // generators in types available on our iOS 17 deployment target, and
    // expose their iOS 17.5 APIs only through guarded computed properties.
    private var canvasFeedbackStorage: UIFeedbackGenerator?
    private var selectionFeedbackStorage: UISelectionFeedbackGenerator?

    @available(iOS 17.5, *)
    private var canvasFeedback: UICanvasFeedbackGenerator {
        if let generator = canvasFeedbackStorage as? UICanvasFeedbackGenerator { return generator }
        let generator = UICanvasFeedbackGenerator(view: self)
        canvasFeedbackStorage = generator
        return generator
    }

    @available(iOS 17.5, *)
    private var selectionFeedback: UISelectionFeedbackGenerator {
        if let generator = selectionFeedbackStorage { return generator }
        let generator = UISelectionFeedbackGenerator(view: self)
        selectionFeedbackStorage = generator
        return generator
    }

    private var page = NotebookPage()
    // Persistent surfaces in stable order: marker, ink, tape, then notes.
    // Their contexts are updated in place; panning only repositions them.
    private var inkLayers: [CGLayer?] = [nil, nil, nil, nil]
    private var inkLayerCount = -1
    // Spatial and retained-layer indexes are keyed by stable stroke IDs, not
    // array offsets. Undoing one removal therefore never shifts every suffix
    // index; order keys change only for inserted/reordered IDs.
    private struct IndexedStroke {
        var stroke: InkStroke
        var layer: Int
        var order: Double
    }
    private var indexedStrokesByID: [UUID: IndexedStroke] = [:]
    private var strokeChildrenByNote: [UUID: Set<UUID>] = [:]
    private var layerBuckets: [[UUID]] = [[], [], [], []]
    private var strokeBoundsCache: [UUID: CGRect] = [:]
    private let strokeOrderStride = 1024.0
    private var nextStrokeOrder = 0.0
    // Grid coordinates are page-normalized, projected onto a canonical 720pt
    // reference page. This keeps its 96-unit cells stable across zoom/rotation;
    // canvas queries are converted back to these same reference coordinates.
    private let spatialReferenceWidth: CGFloat = 720
    private var spatialCell: CGFloat = 96
    private var spatialGrid: [Int: [UUID]] = [:]
    private var spatialGridCellsByID: [UUID: Set<Int>] = [:]
    private var spatialAlwaysIDs: Set<UUID> = []
    private var spatialGridStale = false
    private var inkLayerSize: CGSize = .zero
    private var inkLayerScale: CGFloat = 0
    // Raw samples of the current gesture only. Both smoothing passes are
    // computed from these, so repeated Pencil updates never compound blur.
    private var liveRawSamples: [StrokeSample] = []
    private var liveStrokeMaxNormalizedExtent: CGFloat = 0
    private var liveStrokeFarthestDelta = CGPoint.zero
    // Ephemeral predictions are rendered over live ink but never enter page/history/cache.
    private var predictedGhostSamples: [StrokeSample] = []
    private var predictedGhostInk: InkStroke?
    private var predictedGhostRect: CGRect = .null
    // Reused by the live two-pass smoother; capacity stabilizes after its first tail.
    private var stabilizeScratch: [StrokeSample] = []
    private var pendingInkRect: CGRect = .null
#if DEBUG
    private let perfLabel = UILabel()
    private let perfMenuButton = UIButton(type: .system)
    private var debugLiveDrawingEnabled = true
    private var debugAuditEraserDrawing = false
    private var debugAuditSelectionDrawing = false
    private var drawTimes: [Double] = []
    private var touchTimes: [Double] = []
    private var commitTimes: [Double] = []
    private var countingInkRendersForFrame = false
    private var inkRenderCountThisFrame = 0
    private var inkRenderBoundThisFrame = 0
#endif

    /// Coalesce canvas invalidations while asking UIKit to redraw only their union.
    private func invalidateInk(_ rect: CGRect) {
        guard !rect.isNull, !rect.isEmpty else { return }
        let clipped = rect.intersection(bounds)
        guard !clipped.isNull, !clipped.isEmpty else { return }
        pendingInkRect = pendingInkRect.isNull ? clipped : pendingInkRect.union(clipped)
        setNeedsDisplay(pendingInkRect)
    }

    /// Page-normalized coordinates to canvas points.
    @inline(__always)
    private func canvasPoint(_ x: Double, _ y: Double, frame: CGRect) -> CGPoint {
        CGPoint(x: frame.minX + CGFloat(x) * frame.width,
                y: frame.minY + CGFloat(y) * frame.height)
    }

    private func inkWidth(for stroke: InkStroke, frame: CGRect) -> CGFloat {
        max(0.7, CGFloat(max(0.1, stroke.appearance.widthMM) / 148) * frame.width)
    }

    private func inkPadding(for stroke: InkStroke, frame: CGRect) -> CGFloat {
        let multiplier: CGFloat
        if stroke.tool == .pencil { multiplier = 2.6 }
        else if stroke.tool == .fineliner && stroke.appearance.kind == "brush" { multiplier = 7 }
        else if stroke.tool == .fineliner && stroke.appearance.kind == "fountain" { multiplier = 3.5 }
        else { multiplier = 1.6 }
        return inkWidth(for: stroke, frame: frame) * multiplier + 8
    }

    /// Conservative regional bounds for cache commits and non-live mutations.
    /// Shape, note, and Tape extents are indexed explicitly; none expands a
    /// dirty edit to the whole page merely because of its rendering primitive.
    private func dirtyRect(for stroke: InkStroke, frame: CGRect) -> CGRect {
        spatialBounds(for: stroke, referenceFrame: frame)
    }

    /// Tight on-canvas geometry bounds used for ephemeral edits. Unlike
    /// dirtyRect's cache-rebuild escape for complex forms, this never expands a
    /// single shape to the whole page.
    private func liveInkGeometryBounds(for stroke: InkStroke, frame: CGRect) -> CGRect {
        if stroke.isNote {
            let box = StickyNoteGeometry.rect(stroke)
            return CGRect(x: frame.minX + box.minX * frame.width,
                y: frame.minY + box.minY * frame.height,
                width: box.width * frame.width, height: box.height * frame.height)
        }
        guard let first = stroke.samples.first else { return .null }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for sample in stroke.samples.dropFirst() {
            minX = min(minX, sample.x); maxX = max(maxX, sample.x)
            minY = min(minY, sample.y); maxY = max(maxY, sample.y)
        }
        let a = canvasPoint(minX, minY, frame: frame)
        let b = canvasPoint(maxX, maxY, frame: frame)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                      width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private func liveInkPadding(for stroke: InkStroke, frame: CGRect) -> CGFloat {
        if stroke.isNote { return 12 }
        let width = inkWidth(for: stroke, frame: frame)
        return stroke.tool == .tape ? max(8, width / 2 + 7) :
            inkPadding(for: stroke, frame: frame)
    }

    private func liveInkBounds(for stroke: InkStroke, frame: CGRect) -> CGRect {
        let geometry = liveInkGeometryBounds(for: stroke, frame: frame)
        guard !geometry.isNull else { return .null }
        let pad = liveInkPadding(for: stroke, frame: frame)
        return geometry.insetBy(dx: -pad, dy: -pad)
    }

    private func clearPredictedGhost() -> CGRect {
        let previous = predictedGhostRect
        predictedGhostSamples.removeAll(keepingCapacity: true)
        predictedGhostInk = nil
        predictedGhostRect = .null
        return previous
    }

    private func predictedInkBounds(for stroke: InkStroke, frame: CGRect) -> CGRect {
        guard let first = stroke.samples.first else { return .null }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for sample in stroke.samples.dropFirst() {
            minX = min(minX, sample.x); maxX = max(maxX, sample.x)
            minY = min(minY, sample.y); maxY = max(maxY, sample.y)
        }
        // Predictions are a short live tail. Keep invalidation local even for
        // Tape; its committed-cache bounds remain deliberately conservative.
        let a = canvasPoint(minX, minY, frame: frame)
        let b = canvasPoint(maxX, maxY, frame: frame)
        let pad = inkPadding(for: stroke, frame: frame)
        let width = max(abs(b.x - a.x) + 2 * pad, inkWidth(for: stroke, frame: frame) * 4)
        let height = max(abs(b.y - a.y) + 2 * pad, inkWidth(for: stroke, frame: frame) * 4)
        return CGRect(x: (a.x + b.x - width) / 2,
                      y: (a.y + b.y - height) / 2, width: width, height: height)
    }

    private func updatePredictedGhost() {
        guard activePencil != nil, tool != .eraser, tool != .lasso,
              preparedTool == nil, heldShape == nil, previewShape == nil,
              !predictedGhostSamples.isEmpty,
              let real = page.strokes.last, let lastSample = real.samples.last,
              real.shape == nil else {
            predictedGhostSamples.removeAll(keepingCapacity: true)
            predictedGhostInk = nil
            predictedGhostRect = .null
            return
        }
        var ghost = real
        ghost.samples = [lastSample]
        ghost.samples.append(contentsOf: predictedGhostSamples)
        predictedGhostInk = ghost
        predictedGhostRect = predictedInkBounds(for: ghost, frame: pageFrame)
    }

    private func drawPredictedGhost(in ctx: CGContext, frame: CGRect) {
        guard activePencil != nil, let ghost = predictedGhostInk else { return }
        renderInk(ghost, in: ctx, frame: frame, preview: false, opacity: 0.55)
    }

    /// Invalidate the bounded tail that smoothing or the current nib can alter.
    private func invalidateInkTail() {
        // Erasing invalidates its interpolated local sweep in eraseAtPoints;
        // invalidating the whole view here would defeat the spatial draw query.
        if tool == .eraser { return }
        guard let stroke = page.strokes.last, !stroke.samples.isEmpty else {
            invalidateInk(bounds)
            return
        }
        guard tool != .drawShape, stroke.shape == nil, !stroke.isNote else {
            invalidateInk(bounds)
            return
        }
        let frame = pageFrame
        let count = stroke.samples.count
        let straightTape = stroke.tool == .tape && stroke.appearance.straightTape
        let stabilization = stroke.tool == .tape ? 90 :
            penSettings.options(activePenFamily).subtype.stabilization
        let radius = min(12, 3 + stabilization / 10)
        let tailCount = straightTape ? count : min(count, 3 * radius + 5)
        let lower = straightTape ? 0 : count - tailCount
        var minX = stroke.samples[lower].x, maxX = stroke.samples[lower].x
        var minY = stroke.samples[lower].y, maxY = stroke.samples[lower].y
        for sample in stroke.samples[(lower + 1)..<count] {
            minX = min(minX, sample.x); maxX = max(maxX, sample.x)
            minY = min(minY, sample.y); maxY = max(maxY, sample.y)
        }
        let a = canvasPoint(minX, minY, frame: frame)
        let b = canvasPoint(maxX, maxY, frame: frame)
        let pad = inkPadding(for: stroke, frame: frame)
        let width = max(abs(b.x - a.x) + 2 * pad, inkWidth(for: stroke, frame: frame) * 4)
        let height = max(abs(b.y - a.y) + 2 * pad, inkWidth(for: stroke, frame: frame) * 4)
        invalidateInk(CGRect(x: (a.x + b.x - width) / 2,
                             y: (a.y + b.y - height) / 2,
                             width: width, height: height))
    }

#if DEBUG
    private func setupPerfHUD() {
        perfLabel.font = .monospacedSystemFont(ofSize: 10, weight: .medium)
        perfLabel.numberOfLines = 0
        perfLabel.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        perfLabel.textColor = .white
        perfLabel.layer.cornerRadius = 5
        perfLabel.clipsToBounds = true
        perfLabel.isUserInteractionEnabled = false
        perfMenuButton.setImage(UIImage(systemName: "ellipsis"), for: .normal)
        perfMenuButton.tintColor = .white
        perfMenuButton.backgroundColor = UIColor.black.withAlphaComponent(0.65)
        perfMenuButton.layer.cornerRadius = 5
        perfMenuButton.accessibilityLabel = "Performance debug menu"
        perfMenuButton.menu = UIMenu(title: "Performance", children: [
            UIAction(title: "Perf Stress", image: UIImage(systemName: "speedometer")) { [weak self] _ in
                self?.runPerfStress()
            },
            UIAction(title: "Audit O(n)", image: UIImage(systemName: "chart.bar")) { [weak self] _ in
                self?.auditStrokeCountIndependence()
            }
        ])
        perfMenuButton.showsMenuAsPrimaryAction = true
        addSubview(perfLabel)
        addSubview(perfMenuButton)
        updatePerfHUD()
    }

    private func record(_ samples: inout [Double], since start: CFTimeInterval) {
        samples.append((CACurrentMediaTime() - start) * 1000)
        if samples.count > 60 { samples.removeFirst(samples.count - 60) }
    }

    private func updatePerfHUDFrame() {
        let height: CGFloat = 58
        let y = max(8, canvasRect.maxY - height - 8)
        let labelWidth = min(300, max(1, bounds.width - 54))
        perfLabel.frame = CGRect(x: 8, y: y, width: labelWidth, height: height)
        perfMenuButton.frame = CGRect(x: perfLabel.frame.maxX + 4, y: y,
                                      width: 30, height: 30)
    }

    private func updatePerfHUD() {
        func average(_ values: [Double]) -> Double {
            values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        }
        func maximum(_ values: [Double]) -> Double { values.max() ?? 0 }
        perfLabel.text = String(format:
            "draw %.2f/%.2f ms  touch %.2f/%.2f ms\ncommit %.2f/%.2f ms  strokes %ld  zoom %.2f",
            average(drawTimes), maximum(drawTimes), average(touchTimes), maximum(touchTimes),
            average(commitTimes), maximum(commitTimes), page.strokes.count, Double(zoom))
        updatePerfHUDFrame()
    }

    private func appendPerfCSV(toolName: String) {
        func average(_ values: [Double]) -> Double {
            values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
        }
        let url = URL(fileURLWithPath: "/tmp/ink-perf.csv")
        let manager = FileManager.default
        let header = "stroke_count,draw_avg_ms,draw_max_ms,commit_avg_ms,touch_avg_ms,zoom,tool_name\n"
        if !manager.fileExists(atPath: url.path) {
            manager.createFile(atPath: url.path, contents: Data(header.utf8))
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        let attributes = try? manager.attributesOfItem(atPath: url.path)
        if (attributes?[.size] as? NSNumber)?.intValue == 0 {
            try? handle.write(contentsOf: Data(header.utf8))
        }
        try? handle.seekToEnd()
        let row = "\(page.strokes.count),\(average(drawTimes)),\(drawTimes.max() ?? 0)," +
            "\(average(commitTimes)),\(average(touchTimes)),\(Double(zoom)),\(toolName)\n"
        try? handle.write(contentsOf: Data(row.utf8))
    }

    private func runPerfStress() {
        guard activePencil == nil, scrubOriginal == nil else { return }
        debugLiveDrawingEnabled = false
        clearSelection()
        heldShape = nil
        previewShape = nil
        clearPredictedGhost()
        lastEraserPoint = nil
        eraserNoteID = nil
        liveRawSamples.removeAll(keepingCapacity: true)

        var synthetic: [InkStroke] = []
        synthetic.reserveCapacity(500)
        let appearance = InkAppearance(color: "1D1B1C", widthMM: 0.30,
                                       pattern: .solid, kind: "ballpoint")
        for index in 0..<500 {
            let column = index % 25
            let row = index / 25
            let x = 0.035 + Double(column) * 0.038
            let y = 0.035 + Double(row) * 0.047
            let slope = column.isMultiple(of: 2) ? 0.003 : -0.003
            let start = StrokeSample(x: x, y: y, time: 0, force: 0.5,
                                     altitude: .pi / 2, azimuth: 0)
            let end = StrokeSample(x: x + 0.024, y: y + slope, time: 0.02,
                                   force: 0.55, altitude: .pi / 2, azimuth: .pi / 2)
            synthetic.append(InkStroke(tool: .fineliner, samples: [start, end],
                                       appearance: appearance))
        }
        page.strokes = synthetic
        pendingHistoryBefore = nil
        undoStack.removeAll(keepingCapacity: true)
        redoStack.removeAll(keepingCapacity: true)
        rebuildInkLayers()
        drawTimes.removeAll(keepingCapacity: true)
        touchTimes.removeAll(keepingCapacity: true)
        commitTimes.removeAll(keepingCapacity: true)
        select(.fineliner)
        debugLiveDrawingEnabled = true
        updateHistoryButtons()
        updateHoverCursor()
        updatePerfHUD()
    }

    private func makeAuditStrokes(count: Int) -> [InkStroke] {
        guard count > 0 else { return [] }
        var strokes: [InkStroke] = []
        strokes.reserveCapacity(count)
        let appearance = InkAppearance(color: "1D1B1C", widthMM: 0.30,
                                       pattern: .solid, kind: "ballpoint")
        for index in 0..<count {
            let x: Double
            let y: Double
            if index == 0 {
                // Keep one recognized anchor at the page center for the snap row.
                x = 0.48; y = 0.50
            } else {
                let gridIndex = index - 1
                x = 0.035 + Double(gridIndex % 24) * 0.038
                y = 0.035 + Double(gridIndex / 24) * 0.045
            }
            let slope = index.isMultiple(of: 2) ? 0.003 : -0.003
            let start = StrokeSample(x: x, y: y, time: 0, force: 0.5,
                                     altitude: .pi / 2, azimuth: 0)
            let endX = index == 0 ? 0.52 : x + 0.024
            let endY = index == 0 ? y : y + slope
            let end = StrokeSample(x: endX, y: endY, time: 0.02, force: 0.55,
                                  altitude: .pi / 2, azimuth: .pi / 2)
            let isAnchor = index == 0 || index.isMultiple(of: 50)
            var stroke = InkStroke(tool: isAnchor ? .drawShape : .fineliner,
                                   samples: [start, end], appearance: appearance)
            if isAnchor {
                stroke.setShape(InkShape(kind: .line, start: start.point,
                                         end: end.point))
            }
            strokes.append(stroke)
        }
        return strokes
    }

    private func auditAppendStroke() -> InkStroke {
        let appearance = InkAppearance(color: "1D1B1C", widthMM: 0.30,
                                       pattern: .solid, kind: "ballpoint")
        let start = StrokeSample(x: 0.53, y: 0.51, time: 0, force: 0.5,
                                 altitude: .pi / 2, azimuth: 0)
        let end = StrokeSample(x: 0.56, y: 0.515, time: 0.02, force: 0.55,
                               altitude: .pi / 2, azimuth: .pi / 2)
        return InkStroke(tool: .fineliner, samples: [start, end],
                         appearance: appearance)
    }

    private func auditMedian(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    private func auditMeasureMilliseconds(repetitions: Int = 5,
                                          operation: () -> Void) -> Double {
        var timings: [Double] = []
        timings.reserveCapacity(repetitions)
        for _ in 0..<repetitions {
            let start = CACurrentMediaTime()
            operation()
            timings.append((CACurrentMediaTime() - start) * 1000)
        }
        return auditMedian(timings)
    }

    private func auditDrawMilliseconds(eraser: Bool, repetitions: Int = 5) -> Double {
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0 else { return 0 }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = cacheScale(for: frame.size)
        let renderer = UIGraphicsImageRenderer(size: frame.size, format: format)
        let dirty = eraser
            ? CGRect(x: frame.midX - 8, y: frame.midY - 8, width: 16, height: 16)
            : frame
        let previousAuditState = debugAuditEraserDrawing
        debugAuditEraserDrawing = eraser
        defer { debugAuditEraserDrawing = previousAuditState }

        var timings: [Double] = []
        timings.reserveCapacity(repetitions)
        for _ in 0..<repetitions {
            let start = CACurrentMediaTime()
            let image = renderer.image { rendered in
                let context = rendered.cgContext
                context.saveGState()
                context.translateBy(x: -frame.minX, y: -frame.minY)
                context.clip(to: dirty)
                self.drawCachedInk(in: context, frame: frame, dirty: dirty)
                context.restoreGState()
            }
            withExtendedLifetime(image) {}
            timings.append((CACurrentMediaTime() - start) * 1000)
        }
        return auditMedian(timings)
    }

    private func auditNearestAnchorMilliseconds(repetitions: Int = 15) -> Double {
        let center = CGPoint(x: 0.5, y: 0.5)
        var timings: [Double] = []
        timings.reserveCapacity(repetitions)
        for _ in 0..<repetitions {
            let start = CACurrentMediaTime()
            _ = nearestShapeAnchor(to: center, excludingCurrent: false, family: .shape)
            timings.append((CACurrentMediaTime() - start) * 1000)
        }
        return auditMedian(timings)
    }

    private func appendAuditCSV(_ rows: [(String, [Double])]) {
        let url = URL(fileURLWithPath: "/tmp/ink-perf.csv")
        let manager = FileManager.default
        let performanceHeader =
            "stroke_count,draw_avg_ms,draw_max_ms,commit_avg_ms,touch_avg_ms,zoom,tool_name\n"
        if !manager.fileExists(atPath: url.path) {
            manager.createFile(atPath: url.path, contents: Data(performanceHeader.utf8))
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        let attributes = try? manager.attributesOfItem(atPath: url.path)
        if (attributes?[.size] as? NSNumber)?.intValue == 0 {
            try? handle.write(contentsOf: Data(performanceHeader.utf8))
        }
        try? handle.seekToEnd()
        var block = "\naudit_scenario,t_at_1_ms,t_at_50_ms,t_at_500_ms,ratio_t500_over_t1\n"
        for (scenario, times) in rows where times.count == 3 {
            let ratio = times[0] > 0 ? times[2] / times[0] : .infinity
            block += "\(scenario),\(times[0]),\(times[1]),\(times[2]),\(ratio)\n"
        }
        try? handle.write(contentsOf: Data(block.utf8))
    }

    private func auditStrokeCountIndependence() {
        guard activePencil == nil, scrubOriginal == nil, transformTouch == nil,
              pendingHistoryBefore == nil, fingers.isEmpty, !recognizerPinching,
              pageFrame.width > 0 else {
            print("Audit O(n) skipped: finish the current touch/viewport gesture first.")
            return
        }
        let originalStrokes = page.strokes
        let previousAuditState = debugAuditEraserDrawing
        let previousSelectionAuditState = debugAuditSelectionDrawing
        let previousDrawTimes = drawTimes
        let previousTouchTimes = touchTimes
        let previousCommitTimes = commitTimes
        let previousScrubOriginal = scrubOriginal
        let previousTransformBefore = transformBefore
        let previousTransformIndices = transformIndices
        let previousTransformIDs = transformInkIDs
        let previousTransformBaseRegion = transformBaseRegion
        let previousTransformLiveBounds = transformLiveBounds
        let previousSelectionBaseLayers = selectionBaseLayers
        let previousSelectionBaseStrokeCount = selectionBaseStrokeCount
        let previousSelectionBaseSize = selectionBaseSize
        let previousSelectionBaseScale = selectionBaseScale
        let previousLiveEditRegion = liveEditRegion
        let previousLiveEditNeedsFullPage = liveEditNeedsFullPage
        let previousViewportCacheNeedsRebuild = viewportCacheNeedsRebuild
        let previousRecognizerPinching = recognizerPinching
        let previousSelectedIDs = selectedIDs
        var ordinary: [Double] = []
        var eraserLimited: [Double] = []
        var viewport: [Double] = []
        var selectionPrepare: [Double] = []
        var selectionLive: [Double] = []
        var scrubLive: [Double] = []
        var regionalRebake: [Double] = []
        var spatialQuery: [Double] = []
        var snapping: [Double] = []
        var singleRefresh: [Double] = []
        var groupRefresh: [Double] = []
        var appendCommit: [Double] = []
        var historySync: [Double] = []
        let counts = [1, 50, 500]
        defer {
            debugAuditEraserDrawing = previousAuditState
            debugAuditSelectionDrawing = previousSelectionAuditState
            page.strokes = originalStrokes
            rebuildInkLayers() // Restores retained pixels and all stroke-index structures.
            scrubOriginal = previousScrubOriginal
            transformBefore = previousTransformBefore
            transformIndices = previousTransformIndices
            transformInkIDs = previousTransformIDs
            transformBaseRegion = previousTransformBaseRegion
            transformLiveBounds = previousTransformLiveBounds
            selectionBaseLayers = previousSelectionBaseLayers
            selectionBaseStrokeCount = previousSelectionBaseStrokeCount
            selectionBaseSize = previousSelectionBaseSize
            selectionBaseScale = previousSelectionBaseScale
            liveEditRegion = previousLiveEditRegion
            liveEditNeedsFullPage = previousLiveEditNeedsFullPage
            viewportCacheNeedsRebuild = previousViewportCacheNeedsRebuild
            recognizerPinching = previousRecognizerPinching
            selectedIDs = previousSelectedIDs
            invalidateInk(bounds)
            drawTimes = previousDrawTimes
            touchTimes = previousTouchTimes
            commitTimes = previousCommitTimes
            updateHistoryButtons()
            updateHoverCursor()
            updatePerfHUD()
        }

        for count in counts {
            let base = makeAuditStrokes(count: count)
            page.strokes = base
            rebuildInkLayers()
            debugAuditSelectionDrawing = false
            recognizerPinching = false
            viewportCacheNeedsRebuild = false
            liveEditNeedsFullPage = false
            scrubOriginal = nil
            liveEditRegion = .null

            ordinary.append(auditDrawMilliseconds(eraser: false))
            eraserLimited.append(auditDrawMilliseconds(eraser: true))

            recognizerPinching = true
            viewportCacheNeedsRebuild = true
            viewport.append(auditDrawMilliseconds(eraser: false))
            recognizerPinching = false
            viewportCacheNeedsRebuild = false

            let frame = pageFrame
            let localDirty = CGRect(x: max(0, frame.width / 2 - 20),
                                    y: max(0, frame.height / 2 - 20),
                                    width: 40, height: 40)
            let canvasDirty = localDirty.offsetBy(dx: frame.minX, dy: frame.minY)
            spatialQuery.append(auditMeasureMilliseconds {
                _ = self.strokeIDs(near: canvasDirty)
            })
            snapping.append(auditNearestAnchorMilliseconds())

            let selectedIndex = 0
            let selectedID = base[selectedIndex].id
            selectionPrepare.append(auditMeasureMilliseconds {
                self.transformBefore = base
                self.transformIndices = [selectedIndex]
                self.transformInkIDs = [selectedID]
                _ = self.prepareSelectionBaseCache()
                self.clearSelectionBaseCache()
            })

            transformBefore = base
            transformIndices = [selectedIndex]
            transformInkIDs = [selectedID]
            let didPrepareSelection = prepareSelectionBaseCache()
            debugAuditSelectionDrawing = didPrepareSelection
            selectionLive.append(didPrepareSelection
                ? auditDrawMilliseconds(eraser: false) : 0)
            debugAuditSelectionDrawing = false
            clearSelectionBaseCache()

            scrubOriginal = base
            liveEditNeedsFullPage = false
            liveEditRegion = canvasDirty
            scrubLive.append(auditDrawMilliseconds(eraser: false))
            scrubOriginal = nil
            liveEditRegion = .null

            regionalRebake.append(auditMeasureMilliseconds {
                _ = self.rebakeInkRegion(localDirty, previousStrokeCount: base.count)
            })

            let original = base[0]
            var displaced = original
            if !displaced.samples.isEmpty { displaced.samples[0].x += 0.0005 }
            var useDisplaced = false
            singleRefresh.append(auditMeasureMilliseconds {
                self.page.strokes[0] = useDisplaced ? original : displaced
                useDisplaced.toggle()
                self.refreshStrokeIndex(for: [selectedID], using: [self.page.strokes[0]])
            })
            page.strokes[0] = original
            refreshStrokeIndex(for: [selectedID], using: [original])

            let selectedGroupStrokes = Array(base.prefix(min(12, base.count)))
            let selectedGroup = Set(selectedGroupStrokes.map(\.id))
            groupRefresh.append(auditMeasureMilliseconds {
                self.refreshStrokeIndex(for: selectedGroup, using: selectedGroupStrokes)
            })

            let appended = auditAppendStroke()
            var appendTimings: [Double] = []
            appendTimings.reserveCapacity(5)
            for _ in 0..<5 {
                page.strokes = base
                rebuildInkLayers()
                let start = CACurrentMediaTime()
                appendStrokeAndIndex(appended)
                commitStrokeToCache(appended)
                appendTimings.append((CACurrentMediaTime() - start) * 1000)
            }
            appendCommit.append(auditMedian(appendTimings))

            // Exercise undo/redo-style removals and insertions, plus content-only
            // replacements such as the intermediate snapshots used by scrub.
            page.strokes = base
            rebuildInkLayers()
            let removedIndex = count / 2
            let removedID = base[removedIndex].id
            var withoutOne = base
            withoutOne.remove(at: removedIndex)
            let replacementIndex = count - 1
            let replacementID = base[replacementIndex].id
            var replacement = base
            var edited = replacement[replacementIndex]
            if !edited.samples.isEmpty { edited.samples[0].x += 0.0005 }
            replacement[replacementIndex] = edited
            historySync.append(auditMeasureMilliseconds {
                self.page.strokes = withoutOne
                self.synchronizeStrokeIndex(from: base, changedIDs: [removedID],
                    historySourceIndices: [removedIndex], historyTargetIndices: [])
                self.page.strokes = base
                self.synchronizeStrokeIndex(from: withoutOne, changedIDs: [removedID],
                    historySourceIndices: [], historyTargetIndices: [removedIndex])
                self.page.strokes = replacement
                self.synchronizeStrokeIndex(from: base, changedIDs: [replacementID],
                                            changedIndices: [replacementIndex])
                self.page.strokes = base
                self.synchronizeStrokeIndex(from: replacement, changedIDs: [replacementID],
                                            changedIndices: [replacementIndex])
            })
        }

        let rows: [(String, [Double])] = [
            ("ordinary cached render", ordinary),
            ("eraser-limited render", eraserLimited),
            ("viewport cached composition", viewport),
            ("selection base preparation", selectionPrepare),
            ("selection regional live render", selectionLive),
            ("scrub regional render", scrubLive),
            ("regional cache rebake", regionalRebake),
            ("dirty spatial candidate query", spatialQuery),
            ("nearestShapeAnchor", snapping),
            ("single-ID index refresh", singleRefresh),
            ("selection-ID index refresh", groupRefresh),
            ("append index plus cache commit", appendCommit),
            ("history snapshot undo/redo sync", historySync)
        ]
        assert rows.count == 13
        print("13-scenario interaction audit — median milliseconds (1, 50, 500 strokes)")
        print("scenario\tt@1\tt@50\tt@500\tratio t500/t1")
        let paths: [String: String] = [
            "ordinary cached render": "drawCachedInk → retained CGLayers",
            "eraser-limited render": "drawInk(limitedTo:) → spatial candidates",
            "viewport cached composition": "viewportMotion → drawCachedLayerContents",
            "selection base preparation": "prepareSelectionBaseCache → regional candidate repair",
            "selection regional live render": "selection base + drawTransformLiveInk",
            "scrub regional render": "scrubOriginal → regional drawInk(limitedTo:)",
            "regional cache rebake": "rebakeInkRegion → clipped layer redraw",
            "dirty spatial candidate query": "strokeIDs → spatialGrid cells",
            "nearestShapeAnchor": "nearestShapeAnchor → candidate anchor scan",
            "single-ID index refresh": "refreshStrokeIndex → one ID's bounds/cells/layer",
            "selection-ID index refresh": "refreshStrokeIndex → selected IDs",
            "append index plus cache commit": "appendStrokeAndIndex + commitStrokeToCache",
            "history snapshot undo/redo sync": "synchronizeStrokeIndex → structural/content snapshots"
        ]
        for (scenario, times) in rows where times.count == 3 {
            let ratio = times[0] > 0 ? times[2] / times[0] : .infinity
            let t1 = String(format: "%.3f", times[0])
            let t50 = String(format: "%.3f", times[1])
            let t500 = String(format: "%.3f", times[2])
            let ratioText = String(format: "%.2f", ratio)
            print("\(scenario)\t\(t1)\t\(t50)\t\(t500)\t\(ratioText)")
            if ratio > 2.5 {
                print("RATIO > 2.5: \(scenario) — \(paths[scenario] ?? scenario)")
                if scenario == "ordinary cached render" {
                    print("FAILURE: ordinary cached-render ratio exceeds 2.5")
                }
            }
        }
        appendAuditCSV(rows)
    }

#endif

    private func invalidateInkLayers() {
        inkLayerCount = -1
        inkLayerSize = .zero
        inkLayerScale = 0
        inkLayers = [nil, nil, nil, nil]
        selectionBaseLayers = nil
        selectionBaseStrokeCount = -1
        selectionBaseSize = .zero
        selectionBaseScale = 0
        liveEditNeedsFullPage = true
    }
    private struct HistoryIndexDelta {
        let ids: Set<UUID>
        // Non-nil means the ID order/count is unchanged and lists exact touched
        // positions. History scrubs can then skip a full-page ID-order compare.
        let indices: Set<Int>?
        let beforeIndices: Set<Int>
        let afterIndices: Set<Int>
        let idOrderChanged: Bool
    }

    private struct HistoryEntry {
        let before: [InkStroke]
        let after: [InkStroke]
        let changedIDs: Set<UUID>
        let changedIndices: Set<Int>?
        let changedBeforeIndices: Set<Int>
        let changedAfterIndices: Set<Int>
        let idOrderChanged: Bool

        init(before: [InkStroke], after: [InkStroke],
             delta knownDelta: HistoryIndexDelta? = nil) {
            self.before = before
            self.after = after
            let delta = knownDelta ?? Self.changedStrokeIndex(before: before, after: after)
            self.changedIDs = delta.ids
            self.changedIndices = delta.indices
            self.changedBeforeIndices = delta.beforeIndices
            self.changedAfterIndices = delta.afterIndices
            self.idOrderChanged = delta.idOrderChanged
        }

        private static func changedStrokeIndex(before: [InkStroke],
                                               after: [InkStroke]) -> HistoryIndexDelta {
            if before.count == after.count,
               before.indices.allSatisfy({ before[$0].id == after[$0].id }) {
                var identifiers: Set<UUID> = []
                var positions: Set<Int> = []
                for index in before.indices where before[index] != after[index] {
                    identifiers.insert(before[index].id)
                    positions.insert(index)
                }
                return HistoryIndexDelta(ids: identifiers, indices: positions,
                    beforeIndices: positions, afterIndices: positions,
                    idOrderChanged: false)
            }

            var oldPosition: [UUID: Int] = [:]
            var newPosition: [UUID: Int] = [:]
            var oldValue: [UUID: InkStroke] = [:]
            var newValue: [UUID: InkStroke] = [:]
            for (index, stroke) in before.enumerated() {
                oldPosition[stroke.id] = index
                oldValue[stroke.id] = stroke
            }
            for (index, stroke) in after.enumerated() {
                newPosition[stroke.id] = index
                newValue[stroke.id] = stroke
            }
            var identifiers = Set(oldPosition.keys)
            identifiers.formUnion(newPosition.keys)
            var changed = Set(identifiers.filter {
                oldValue[$0] != newValue[$0]
            })

            let commonAfter: [(id: UUID, oldIndex: Int)] = after.compactMap { stroke in
                guard let oldIndex = oldPosition[stroke.id] else { return nil }
                return (stroke.id, oldIndex)
            }
            let oldCommonOrder = before.map(\.id).filter { newPosition[$0] != nil }
            let newCommonOrder = commonAfter.map(\.id)
            let orderChanged = oldCommonOrder != newCommonOrder
            if orderChanged {
                // The LIS identifies the smallest set of common IDs whose order
                // must change; mere suffix rank shifts from insert/remove do not
                // count as moved strokes.
                var tails: [Int] = []
                var tailPositions: [Int] = []
                var previous = Array(repeating: -1, count: commonAfter.count)
                for position in commonAfter.indices {
                    let value = commonAfter[position].oldIndex
                    var lower = 0, upper = tails.count
                    while lower < upper {
                        let middle = (lower + upper) / 2
                        if tails[middle] < value { lower = middle + 1 }
                        else { upper = middle }
                    }
                    if lower > 0 { previous[position] = tailPositions[lower - 1] }
                    if lower == tails.count {
                        tails.append(value)
                        tailPositions.append(position)
                    } else {
                        tails[lower] = value
                        tailPositions[lower] = position
                    }
                }
                var stableIDs: Set<UUID> = []
                var cursor = tailPositions.last ?? -1
                while cursor >= 0 {
                    stableIDs.insert(commonAfter[cursor].id)
                    cursor = previous[cursor]
                }
                let commonIDs = Set(commonAfter.map(\.id))
                changed.formUnion(commonIDs.subtracting(stableIDs))
            }
            let oldPositions = Set(before.indices.filter { changed.contains(before[$0].id) })
            let newPositions = Set(after.indices.filter { changed.contains(after[$0].id) })
            return HistoryIndexDelta(ids: changed, indices: nil,
                beforeIndices: oldPositions, afterIndices: newPositions,
                idOrderChanged: orderChanged)
        }
    }
    private var undoStack: [HistoryEntry] = []
    private var redoStack: [HistoryEntry] = []
    private var pendingHistoryBefore: [InkStroke]?
    private enum PreferenceKey {
        static let tool = "goodnotes.selectedTool"
        static let lastDrawingTool = "goodnotes.lastDrawingTool"
        static let eraserMode = "goodnotes.eraserMode"
        static let eraserSize = "goodnotes.eraserSize"
        static let dock = "goodnotes.dockEdge"
        static let protectPen = "goodnotes.protectFineliner" // V10 migration only
        static let includePen = "goodnotes.includeFineliner"
        static let autoDeselect = "goodnotes.autoDeselectEraser"
    }
    private var tool: DrawingTool = DrawingTool(rawValue:
        UserDefaults.standard.string(forKey: PreferenceKey.tool) ?? "") ?? .fineliner
    private var eraserMode: EraserMode = EraserMode(rawValue:
        UserDefaults.standard.string(forKey: PreferenceKey.eraserMode) ?? "") ?? .standard
    private var eraserSizeIndex: Int = {
        let saved = UserDefaults.standard.object(forKey: PreferenceKey.eraserSize) as? Int ?? 1
        return (0...2).contains(saved) ? saved : 1
    }()
    private var lassoIncludeNotes = UserDefaults.standard.object(
        forKey: "goodnotes.lassoFilter.Notizzettel") as? Bool ?? true
    private var eraserNoteID: UUID?
    private var extraLassoFilters = ["Textmarker", "Buntstift", "Tape"].map {
        UserDefaults.standard.object(forKey: "goodnotes.lassoFilter.\($0)") as? Bool ?? true
    }
    private var extraEraserFilters = ["Textmarker", "Buntstift", "Tape"].map {
        UserDefaults.standard.object(forKey: "goodnotes.eraserFilter.\($0)") as? Bool ?? true
    }
    private var includeFineliner: Bool = {
        if let saved = UserDefaults.standard.object(forKey: PreferenceKey.includePen) as? Bool {
            return saved
        }
        // Preserve an existing V10 protection preference when inverting semantics.
        return !UserDefaults.standard.bool(forKey: PreferenceKey.protectPen)
    }()
    private var autoDeselectEraser = UserDefaults.standard.bool(forKey: PreferenceKey.autoDeselect)
    private var floatingHidden = false // Transient: intentionally NEVER persisted.
    private var animatingFloatingVisibility = false
    private var floatingVisibilityEpoch = 0
    // Painted ring diameters are 26/48/78. Ink follows the EXACT same ratios;
    // even the middle size is 40% larger on the paper than before.
    private let eraserSizeFactors: [CGFloat] = [1.4 * 26 / 48, 1.4, 1.4 * 78 / 48]
    // Keep the last drawing tool separately so later tools can join the toolbar.
    private var lastNonEraserTool: DrawingTool = {
        let saved = DrawingTool(rawValue:
            UserDefaults.standard.string(forKey: PreferenceKey.lastDrawingTool) ?? "")
        // Erasing can restore Draw Shape too; only the eraser and the
        // non-drawing lasso are excluded from the remembered drawing tool.
        if let saved, saved != .eraser && saved != .lasso { return saved }
        let selected = DrawingTool(rawValue:
            UserDefaults.standard.string(forKey: PreferenceKey.tool) ?? "")
        // Migrate an older selected family when no remembered family exists.
        if let selected, selected != .eraser && selected != .lasso { return selected }
        return .fineliner
    }()
    private var queuedTool: (tool: DrawingTool, pencil: Bool)?
    private var consumedWindowTouches: Set<UITouch> = []
    private var suppressHoverUntilLift = false
    private var windowDismissalLiftObserved = false
    private var dismissedHoverPoint: CGPoint = .zero
    private var pageSize: CGSize = .zero
    private var canvasRect: CGRect = .zero
    private var zoom: CGFloat = 1
    private var gestureZoom: CGFloat = 1
    private let maximumZoom: CGFloat = 8
    private var pan: CGPoint = .zero
    // Unrestricted finger translation is kept separately from the rubber-banded display.
    // Never feed the softened position back into the active gesture.
    private var gesturePan: CGPoint = .zero
    private var panVelocity: CGPoint = .zero
    private var panSampleTime: TimeInterval = 0
    private var fingers: [UITouch: CGPoint] = [:]
    private var gestureHadMultipleFingers = false
    private var pencilIntentUntil: TimeInterval = 0
    private var pencilPosition: CGPoint = .zero
    private var hoverGrainSequence = 0
    private var lastPinchCenter: CGPoint?
    private var lastPinchDistance: CGFloat?
    private var canvasPinch: UIPinchGestureRecognizer?
    private var recognizerPinching = false
    private var recognizerPinchCenter: CGPoint = .zero
    private var activePencil: UITouch?
    private var strokeStart: TimeInterval = 0
    private var lastEraserPoint: CGPoint?
    private var eraserDirtyRegion: CGRect = .null
    // inkLayerCount describes the retained pixels before the live erase began.
    private var eraserCachedStrokeCount = -1
    private var spring: CADisplayLink?
    private var viewportCacheNeedsRebuild = false
    private var springPanTarget: CGPoint = .zero
    private var springFreezePanTarget = false
    private var hoverActive = false
    private var hasSeenPencilHover = false
    private var observedPencilRoll = false
    private var currentNibRoll: CGFloat = 0
    private let fountainHoverForce: CGFloat = 0.42
    private var previewTargetVisible = false
    private var shadowTargetVisible = false
    private var hoverExpiry: Timer?
    private var shadowContact = false
    private var pencilOnAccessory = false
    private var holdTimer: Timer?
    private var holdPoint: CGPoint = .zero
    private var heldShape: InkShape?
    private var strokeStartSnap: CGPoint?
    private var lastSnapAnchor: CGPoint?
    private var lastFeedbackSnapAnchor: CGPoint?
    private var angleSnapDirection: Int?
    private let shapeFeedback = UIImpactFeedbackGenerator(style: .medium)
    private var floatingDock: DockEdge = DockEdge(rawValue:
        UserDefaults.standard.string(forKey: PreferenceKey.dock) ?? "") ?? .top
    private var lastPreviewDock: DockEdge = .top
    private var canvasLayoutSize: CGSize = .zero
    private var canvasLayoutStatusInset: CGFloat = -1
    private var canvasLayoutBottomInset: CGFloat = -1
    private var draggingFloating = false
    private var dockTouchOrigin: CGPoint = .zero
    private var dockHoldOrigin: CGPoint = .zero
    private var dockHoldCenter: CGPoint = .zero
    private var dockGripOffset: CGPoint = .zero
    private var dockPreviewSquare = false
    private var dockPreviewEdge: DockEdge = .top
    private var dockFingerPoint: CGPoint = .zero
    private var dockFollowLink: CADisplayLink?
    private var dockFollowTime: CFTimeInterval = 0
    private var dockPreviewHoldPoint: CGPoint = .zero
    private var dockPreviewWaitingForMotion = false
    private var dockSettleAnimation = false
    private var outgoingBar: UIView?
    private let eraserSizesClip = UIView()
    private let floatingIcon = UIImageView()
    private let penSettings = PenSettingsStore()
    private let penDock = PenDockView()
    private let noteDock = NoteColorDock()
    private var activePenFamily: PenFamily {
        PenFamily.allCases.first(where: { $0.drawingTool == tool }) ?? .main
    }

    private enum DockEdge: String { case top, left, right, bottom }
    private var barHeight: CGFloat { 50 } // Room for square Bar-3 controls.
    private var barCornerRadius: CGFloat { 23 } // Outward Bar-2 arcs reach this far below its body.
    private var upperGreenBaseHeight: CGFloat { 38.4 } // Keep bar 1 unchanged.
    private var secondBarHeight: CGFloat { 46 } // Larger toolbar and tool targets.
    // Compact eraser dock: contiguous size rings instead of three huge cells.
    private var dockSize: CGSize { dockSize(for: floatingDock) }
    private func dockSize(for edge: DockEdge) -> CGSize {
        let side: Bool = edge == .left || edge == .right
        if let preparedTool, preparedTool.hasEmptyDock {
            return CGSize(width: min(bounds.width - 20, preparedTool == .note ? 430 : 320),
                          height: barHeight)
        }
        if tool == .eraser {
            let limit: CGFloat = side ? 270 : 366
            let width: CGFloat = min(bounds.width - 20, limit)
            return CGSize(width: width, height: barHeight)
        }
        if tool == .lasso {
            return CGSize(width: bounds.width * 0.30, height: barHeight)
        }
        // The previous nested ternary + map/max/fallback/CGSize expression
        // overloaded the Playgrounds type checker. Keep the same maximum
        // across all five families, with an explicit CGFloat at each step.
        var preferred: CGFloat = PenDockView.preferredWidth(
            colorCount: penSettings.options(.main).colors.count)
        for family in PenFamily.allCases {
            let colorCount: Int = penSettings.options(family).colors.count
            let candidate: CGFloat = PenDockView.preferredWidth(colorCount: colorCount)
            preferred = max(preferred, candidate)
        }
        let width: CGFloat = min(bounds.width - 20, preferred)
        return CGSize(width: width, height: barHeight)
    }
    private var eraserRadiusInPage: CGFloat {
        InkGeometry.eraserRadius * 0.5 * eraserSizeFactors[eraserSizeIndex] * eraserMode.radiusFactor
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Retain the stored subordinate tool: the initial main-pen selection
        // must not overwrite it before the first eraser/double-tap.
        penDock.mainKind = penSettings.options(.main).activeKind
        penDock.display(activePenFamily, options: penSettings.options(activePenFamily))
        isMultipleTouchEnabled = true
        backgroundColor = .clear
        contentMode = .redraw

        barContainer.isUserInteractionEnabled = true
        upperBar.isUserInteractionEnabled = false // Rounded seam must never block tool taps.
        upperShape.fillColor = UIColor(red: 0.14, green: 0.35, blue: 0.24, alpha: 1).cgColor
        lowerShape.fillColor = UIColor(red: 0.62, green: 0.79, blue: 0.65, alpha: 1).cgColor
        upperBar.layer.addSublayer(upperShape)
        lowerBar.layer.addSublayer(lowerShape)
        addSubview(barContainer)
        floatingBar.backgroundColor = AppTheme.surface
        floatingBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        floatingBar.layer.borderWidth = 1
        floatingBar.layer.shadowColor = UIColor.black.cgColor
        floatingBar.layer.shadowOpacity = 0.20
        floatingBar.layer.shadowRadius = 12
        floatingBar.layer.shadowOffset = CGSize(width: 0, height: 5)
        floatingBar.isUserInteractionEnabled = true
        floatingBar.accessibilityLabel = "Werkzeugleiste ziehen und andocken"
        floatingBar.layer.masksToBounds = false
        // Clip only the three rings; the dock shadow must remain outside.
        eraserSizesClip.clipsToBounds = true
        floatingBar.addSubview(eraserSizesClip)
        modeButton.addTarget(self, action: #selector(openModes), for: .touchUpInside)
        modeButton.display(eraserMode)
        floatingBar.addSubview(modeButton)
        let controlImage = UIImage(named: "EraserControls", in: .module, compatibleWith: nil)?
            .withRenderingMode(.alwaysOriginal)
        controlsButton.setImage(controlImage, for: .normal)
        controlsButton.imageView?.contentMode = .scaleAspectFit
        controlsButton.accessibilityLabel = "Erweiterte Einstellungen"
        controlsButton.addTarget(self, action: #selector(openControls), for: .touchUpInside)
        floatingBar.addSubview(controlsButton)
        for sizeButton in sizeButtons {
            sizeButton.isSelectedSize = sizeButton.index == eraserSizeIndex
            sizeButton.addTarget(self, action: #selector(selectEraserSize(_:)), for: .touchUpInside)
            eraserSizesClip.addSubview(sizeButton)
        }
        floatingIcon.contentMode = .scaleAspectFit
        floatingIcon.isUserInteractionEnabled = false
        floatingIcon.isHidden = true
        floatingBar.addSubview(floatingIcon)
        floatingBar.addSubview(penDock)
        floatingBar.addSubview(noteDock)
        noteDock.onSelect = { [weak self] _, pencil in
            guard let self else { return }
            self.interactionFeedback(self.noteDock, pencil: pencil)
        }
        configurePenDock()
        // The custom recognizer does not cancel a button tap on minor Pencil
        // slip: it only begins after a real 32-point drag.
        let dockHold = DockDragRecognizer(target: self, action: #selector(dragFloating(_:)))
        dockHold.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                      NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        floatingBar.addGestureRecognizer(dockHold)
        dockHold.delegate = self
        // The green bars cover the dock as it exits/enters the top edge.
        insertSubview(floatingBar, belowSubview: barContainer)
        historyBar.backgroundColor = AppTheme.surface
        historyBar.layer.borderColor = floatingBar.layer.borderColor
        historyBar.layer.borderWidth = 1
        historyBar.layer.cornerRadius = 12
        historyBar.layer.shadowColor = UIColor.black.cgColor
        historyBar.layer.shadowOpacity = 0.17
        historyBar.layer.shadowRadius = 10
        historyBar.layer.shadowOffset = CGSize(width: 0, height: 4)
        historyBar.isAccessibilityElement = false
        addSubview(historyBar)
        configureHistoryButton(undoButton, image: "Undo", label: "Rückgängig",
                               action: #selector(undoAction))
        configureHistoryButton(redoButton, image: "Redo", label: "Wiederholen",
                               action: #selector(redoAction))
        historyBar.addSubview(undoButton)
        historyBar.addSubview(redoButton)
        updateHistoryButtons()
        let scrub = HistoryScrubRecognizer(target: self, action: #selector(scrubUndo(_:)))
        undoButton.addGestureRecognizer(scrub)
        let redoScrub = HistoryScrubRecognizer(target: self, action: #selector(scrubUndo(_:)))
        redoButton.addGestureRecognizer(redoScrub)
        undoTimeline.isUserInteractionEnabled = false
        undoTimeline.isHidden = true
        historyBar.insertSubview(undoTimeline, at: 0)
        configurePopover()
        penBubble.isHidden = true
        addSubview(penBubble)
        let dismiss = OutsidePopoverTouch(target: nil, action: nil)
        dismiss.cancelsTouchesInView = false
        dismiss.outsideTouch = { [weak self] touch, point in
            guard let self else { return }
            if !self.squeezeRing.isHidden {
                self.hideSqueezeRing() // Any other touch dismisses, without consuming it.
            }
            let onToolbar = [self.barContainer, self.floatingBar, self.historyBar,
                             self.selectionBar].contains { surface in
                !surface.isHidden && (touch.view?.isDescendant(of: surface) == true ||
                    surface.convert(surface.bounds, to: self).contains(point))
            }
            if onToolbar { return } // UIKit button .touchUpInside owns ALL window toggles.
            // Do not dismiss a toolbar window on touch-down. Its opener's
            // touch-up owns the toggle, even if a pointer overlaps the shell.
            if touch.type == .pencil && self.containsPage(point) &&
               (self.penPanel != nil || self.openPopover != nil || self.preparedPanelKind != nil) &&
               !self.barContainer.frame.contains(point) &&
               !(self.floatingBar.isHidden == false && self.floatingBar.frame.contains(point)) &&
               !self.historyBar.frame.contains(point) &&
               !(self.selectionBar.isHidden == false && self.selectionBar.frame.contains(point)) &&
               !(self.penPanel != nil && self.penBubble.frame.contains(point)) &&
               !(self.openPopover != nil && self.popover.frame.contains(point)) &&
               !(self.preparedPanelKind != nil && self.preparedPanel.frame.contains(point)) &&
               !self.draggingFloating {
                self.consumedWindowTouches.insert(touch)
                self.closePenPanel(animated: true)
                self.closePopover(animated: true)
                self.closePreparedPanel(restoreTool: true)
                self.suppressHoverUntilLift = true
                self.windowDismissalLiftObserved = false
                self.dismissedHoverPoint = point
                self.hoverExpiry?.invalidate()
                self.hoverActive = false
                self.suppressWindowHoverImmediately()
                self.updateHoverCursor()
                return
            }
            // A finger outside every interactive surface still dismisses a
            // popup without consuming navigation. Toolbar taps are deliberately
            // excluded: only their touch-up may close or replace the window.
            if touch.type != .pencil && !self.barContainer.frame.contains(point) &&
               !self.floatingBar.frame.contains(point) &&
               !self.historyBar.frame.contains(point) &&
               !self.selectionBar.frame.contains(point) &&
               !(self.penPanel != nil && self.penBubble.frame.contains(point)) &&
               !(self.openPopover != nil && self.popover.frame.contains(point)) &&
               !(self.preparedPanelKind != nil && self.preparedPanel.frame.contains(point)) {
                self.closePenPanel(animated: true)
                self.closePopover(animated: true)
                self.closePreparedPanel(restoreTool: true)
            }
        }
        addGestureRecognizer(dismiss)
        // The upper bar's real circular corners reveal the light green bar underneath.
        barContainer.addSubview(lowerBar)
        barContainer.addSubview(upperBar)
        let leftNames = ["BWSidebarGreen", "BWSearchGreen", "BWWorldGreen", "BWReadOnlyGreen"]
        let rightNames = ["BWAddPageGreen", "Share", "BWMoreGreen"]
        let leftLabels = ["Seitenleiste", "Suche", "Weltkugel", "Nur Lesen"]
        let rightLabels = ["Seite hinzufügen", "Teilen", "Weitere Optionen"]
        for (buttons, names, labels) in [(bar2Left, leftNames, leftLabels),
                                         (bar2Right, rightNames, rightLabels)] {
            for (index, button) in buttons.enumerated() {
                button.setArtwork(UIImage(named: names[index], in: .module, compatibleWith: nil))
                button.restingColor = .clear
                button.hoverSurfaceColor = AppTheme.toolHover
                button.pressedSurfaceColor = AppTheme.pressed
                button.accessibilityLabel = labels[index] + " (noch ohne Funktion)"
                button.layer.cornerRadius = 10
                button.onActivation = { [weak self] view, pencil in
                    guard let self else { return }
                    if pencil { self.buttonFeedback(view, wasPencil: true) }
                    else { self.legacyFeedback.selectionChanged() }
                }
                button.onHoverEntry = { [weak self] view in
                    guard let self, #available(iOS 17.5, *) else { return }
                    let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: self)
                    self.canvasFeedback.alignmentOccurred(at: point)
                }
                lowerBar.addSubview(button) // Visual feedback only; no command.
            }
        }
        homeButton.setArtwork(BlattwerkArtwork.fixed("BWHomeWhite", traits: traitCollection))
        homeButton.iconSize = 22 // Original white art, not a tinted configuration image.
        homeButton.accessibilityLabel = "Startseite (noch ohne Funktion)"
        homeButton.onActivation = { [weak self] view, pencil in
            guard let self else { return }
            if pencil { self.buttonFeedback(view, wasPencil: true) }
            else { self.legacyFeedback.selectionChanged() }
        }
        homeButton.onHoverEntry = { [weak self] view in
            guard let self, #available(iOS 17.5, *) else { return }
            let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: self)
            self.canvasFeedback.alignmentOccurred(at: point)
        }
        upperBar.addSubview(homeButton)
        barContainer.extraButtons = bar2Left + bar2Right + [homeButton]
        configure(lassoButton, image: "BWLassoBlack", label: "Lasso", action: #selector(selectLasso))
        updateLassoIcon()
        setLassoIconInsets(selected: false)
        lassoChevron.contentMode = .scaleAspectFit
        lassoChevron.tintColor = AppTheme.muted
        lassoChevron.isUserInteractionEnabled = false
        lassoButton.addSubview(lassoChevron)
        lassoDivider.backgroundColor = AppTheme.border
        lowerBar.addSubview(lassoDivider)
        configure(penButton, image: "BWPenColor", label: "Fineliner", action: #selector(selectPen))
        configure(eraserButton, image: "BWEraserBlack", label: "Radiergummi", action: #selector(selectEraser))
        // Bar 2 keeps its selected tile white in both appearances.
        selectedTile.backgroundColor = .white
        selectedTile.layer.cornerRadius = 13
        selectedTile.isUserInteractionEnabled = false
        for plate in [lassoHoverFrame, penHoverFrame, eraserHoverFrame] {
            plate.backgroundColor = AppTheme.toolHover
            plate.layer.cornerRadius = 13
            plate.alpha = 0
            plate.isUserInteractionEnabled = false
            lowerBar.addSubview(plate) // Dark translucent frame stays BEHIND the white tile.
        }
        lassoButton.hoverFrame = lassoHoverFrame
        penButton.hoverFrame = penHoverFrame
        eraserButton.hoverFrame = eraserHoverFrame
        lassoButton.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
        penButton.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
        eraserButton.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
        lowerBar.addSubview(selectedTile)
        lowerBar.addSubview(lassoButton)
        lowerBar.addSubview(penButton)
        lowerBar.addSubview(eraserButton)
        for (kind, button) in preparedButtons {
            button.setArtwork(BlattwerkArtwork.image(kind.icon, selected: false,
                traits: UITraitCollection(userInterfaceStyle: .light)))
            button.accessibilityLabel = kind.title + (kind == .laser ? " – Fenster" : " – noch ohne Funktion")
            button.layer.cornerRadius = 10
            button.addAction(UIAction { [weak self, weak button] _ in
                guard let self, let button else { return }
                self.selectPrepared(kind, from: button)
            }, for: .touchUpInside)
            if kind == .laser {
                laserChevron.tintColor = AppTheme.muted
                laserChevron.isUserInteractionEnabled = false
                laserChevron.isHidden = true
                button.addSubview(laserChevron)
            }
            let hover = UIView()
            hover.backgroundColor = AppTheme.toolHover
            hover.layer.cornerRadius = 13
            hover.alpha = 0
            hover.isUserInteractionEnabled = false
            preparedHoverFrames.append(hover)
            lowerBar.addSubview(hover)
            button.hoverFrame = hover
            button.onPressedChange = { [weak self] in self?.updateSelectedTilePress() }
            lowerBar.addSubview(button)
        }
        lowerBar.insertSubview(selectedTile, belowSubview: lassoButton)
        barContainer.extraButtons += preparedButtons.map { $0.1 }
        barContainer.lassoButton = lassoButton
        barContainer.penButton = penButton
        barContainer.eraserButton = eraserButton
        refreshSelection()

        previewOverlay.isUserInteractionEnabled = false
        previewOverlay.backgroundColor = .clear
        previewOverlay.alpha = 0
        insertSubview(previewOverlay, belowSubview: floatingBar)
        hoverOverlay.isUserInteractionEnabled = false
        hoverOverlay.backgroundColor = .clear
        hoverOverlay.alpha = 0
        addSubview(hoverOverlay) // Above both bars, including their outward corners.
        hoverOverlay.layer.zPosition = 1001
        laserOverlay.backgroundColor = .clear
        laserOverlay.isUserInteractionEnabled = false
        // Laser ink is screen-space over the paper, but always behind every
        // toolbar/window. Its draw clip also excludes those surfaces.
        insertSubview(laserOverlay, belowSubview: floatingBar)
        selectionOverlay.isHidden = true
        insertSubview(selectionOverlay, at: 0) // Below every toolbar and popup.
        selectionBar.isHidden = true
        selectionBar.onAction = { [weak self] action in self?.performSelectionAction(action) }
        selectionBar.menuProvider = { [weak self] in self?.selectionActionsMenu() ?? UIMenu(children: []) }
        insertSubview(selectionBar, aboveSubview: selectionOverlay) // Below Bar 3/windows.
        copyNotice.text = "✓  Kopiert"
        copyNotice.font = AppTheme.futuraDemi(18)
        copyNotice.textColor = .white
        copyNotice.textAlignment = .center
        copyNotice.backgroundColor = UIColor(white: 0.08, alpha: 0.90)
        copyNotice.layer.cornerRadius = 13
        copyNotice.clipsToBounds = true
        copyNotice.isHidden = true
        addSubview(copyNotice)
        pasteMenuInteraction = UIEditMenuInteraction(delegate: self)
        addInteraction(pasteMenuInteraction)
        bringSubviewToFront(hoverOverlay) // Pencil shadow remains above all app UI.
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        addGestureRecognizer(hover)
        // Ancestor recognizer also sees Pencil contact on child buttons/bars.
        // It never cancels their touches or tool selection.
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handleCanvasPinch(_:)))
        pinch.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pinch.cancelsTouchesInView = false
        pinch.delaysTouchesBegan = false
        pinch.delegate = self
        canvasPinch = pinch
        addGestureRecognizer(pinch)
        let pose = PencilPoseRecognizer()
        pose.cancelsTouchesInView = false
        pose.delaysTouchesBegan = false
        pose.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        pose.onPose = { [weak self] touch, contacting in
            guard let self else { return }
            self.shadowContact = contacting
            if contacting && touch.phase == .began {
                if #available(iOS 17.5, *),
                   touch.view?.isDescendant(of: self.barContainer) == true ||
                   touch.view?.isDescendant(of: self.floatingBar) == true ||
                   touch.view?.isDescendant(of: self.historyBar) == true {
                    // Prepare on Pencil contact; emit only on button release.
                    self.canvasFeedback.prepare()
                }
            }
            if !contacting && self.suppressHoverUntilLift {
                self.windowDismissalLiftObserved = true
            }
            let location = touch.location(in: self)
            if contacting && !self.pencilOnAccessory && !self.floatingBar.isHidden &&
                self.floatingBar.frame.contains(location) {
                self.pencilOnAccessory = true
                self.hoverActive = false
                self.hoverExpiry?.invalidate()
            }
            if !contacting { self.pencilOnAccessory = false }
            if !self.suppressHoverUntilLift { self.trackPencilPose(touch) }
            if self.preparedTool == .laser && !self.laserPointMode {
                if contacting {
                    if touch === self.laserTouch { self.appendLaserLine(touch) }
                    else if touch.phase == .began && self.laserTouch == nil {
                        // Laser input may begin only on unobstructed paper;
                        // bar taps stay button taps and cannot seed a line.
                        self.startLaserLine(touch)
                    }
                } else { self.endLaserLine(touch) }
            }
            self.updateHoverCursor()
        }
        addGestureRecognizer(pose)
        if #available(iOS 17.5, *) {
            addInteraction(UIPencilInteraction(delegate: self))
        } else {
            let pencilInteraction = UIPencilInteraction()
            pencilInteraction.delegate = self
            addInteraction(pencilInteraction)
        }
        legacyFeedback.prepare()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
            (view: Self, _: UITraitCollection) in
            view.applyTheme()
            view.setNeedsDisplay()
        }
#if DEBUG
        setupPerfHUD()
        bringSubviewToFront(hoverOverlay)
#endif
        applyTheme()
    }

    required init?(coder: NSCoder) { fatalError("Use init(frame:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Always rasterize the vector page at the actual Retina screen scale.
        contentScaleFactor = window?.screen.scale ?? UIScreen.main.scale
        previewOverlay.contentScaleFactor = contentScaleFactor
        hoverOverlay.contentScaleFactor = contentScaleFactor
        laserOverlay.contentScaleFactor = contentScaleFactor
        if pageSize.width > 0 { rebuildInkLayers(rebuildIndex: false) }
        setNeedsDisplay()
    }

    deinit {
        spring?.invalidate()
        hoverExpiry?.invalidate()
        holdTimer?.invalidate()
        fingerHoldTimer?.invalidate()
        copyTimer?.invalidate()
        laserExpiry?.invalidate()
    }

    private func applyTheme() {
        floatingBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        historyBar.layer.borderColor = AppTheme.border.resolvedColor(with: traitCollection).cgColor
        undoButton.setArtwork(BlattwerkArtwork.fixed("BWUndo" +
            (traitCollection.userInterfaceStyle == .dark ? "White" : "Black"), traits: traitCollection))
        redoButton.setArtwork(BlattwerkArtwork.fixed("BWRedo" +
            (traitCollection.userInterfaceStyle == .dark ? "White" : "Black"), traits: traitCollection))
        undoButton.updateAppearance()
        redoButton.updateAppearance()
        updateToolArtwork()
        penDock.display(activePenFamily, options: penSettings.options(activePenFamily))
        sizeButtons.forEach { $0.setNeedsDisplay() }
        squeezeRing.setNeedsDisplay()
        undoTimeline.setNeedsDisplay()
    }

    // UIKit chooses whether a Pencil Pro actually produces tactile feedback.
    // Request it only for successfully activated buttons, never passive hover.
    private func buttonFeedback(_ button: UIView, wasPencil: Bool) {
        // Window/selection-menu controls do not emit Pencil haptics. Keep
        // feedback only on Bar 1/2/3 and the history buttons.
        guard wasPencil, button.isDescendant(of: barContainer) ||
              button.isDescendant(of: floatingBar) ||
              button.isDescendant(of: historyBar) else { return }
        let location = button.convert(CGPoint(x: button.bounds.midX,
                                              y: button.bounds.midY), to: self)
        if #available(iOS 17.5, *) {
            // The view-bound selection generator only addresses selection UI;
            // Pencil Pro contact needs a canvas feedback event at the tip.
            canvasFeedback.pathCompleted(at: location)
            canvasFeedback.prepare()
        } else {
            shapeFeedback.impactOccurred()
            shapeFeedback.prepare()
        }
    }

    private func interactionFeedback(_ button: UIView, pencil: Bool) {
        if pencil { buttonFeedback(button, wasPencil: true); return }
        let position = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: self)
        if #available(iOS 17.5, *) {
            selectionFeedback.selectionChanged(at: position)
            selectionFeedback.prepare()
        } else { legacyFeedback.selectionChanged(); legacyFeedback.prepare() }
    }

    private func configure(_ button: ToolButton, image: String, label: String, action: Selector) {
        button.setArtwork(UIImage(named: image, in: .module, compatibleWith: nil))
        // The icon asset uses alwaysOriginal; ToolButton animates its own
        // background for highlight and hover without deprecated UIButton APIs.
        button.layer.cornerRadius = 10
        button.accessibilityLabel = label
        button.accessibilityHint = "Zeichenwerkzeug auswählen"
        // Commit only on successful release inside the button; dragging away
        // or cancelling must leave the white selection on its previous tool.
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    @objc private func selectLasso(_ sender: ToolButton) { select(.lasso, from: sender) }
    private func selectPrepared(_ kind: PreparedTool, from button: ToolButton,
                                userInitiated: Bool = true) {
        guard activePencil == nil else { return }
        if preparedPanelKind == kind {
            if userInitiated { buttonFeedback(button, wasPencil: button.wasPressedByPencil) }
            closePreparedPanel(restoreTool: true)
            return
        }
        closePreparedPanel(restoreTool: false)
        if kind == .images || kind == .stickers {
            preparedBeforePreparedPanel = preparedTool == .images || preparedTool == .stickers ?
                nil : preparedTool
            toolBeforePreparedPanel = preparedTool == .images || preparedTool == .stickers ?
                lastNonEraserTool : tool
        }
        if userInitiated { buttonFeedback(button, wasPencil: button.wasPressedByPencil) }
        closePenPanel(animated: false)
        if preparedTool == kind {
            if kind == .images || kind == .stickers {
                // A freshly restored session has a selected prepared tool
                // but no transient window. Reopen it on the first tap.
                if preparedPanelKind == nil {
                    toolBeforePreparedPanel = lastNonEraserTool
                    preparedBeforePreparedPanel = nil
                    showPreparedPanel(kind)
                } else { closePreparedPanel(restoreTool: true) }
                return
            }
            if kind == .laser {
                // Laser has no Bar 3. The selected Bar-2 button is the
                // type-window opener; showPopover owns repeat-tap toggling.
                showPopover(.laser)
            } else {
                closePopover(animated: false)
                if kind.hasEmptyDock { setFloatingHidden(!floatingHidden) }
            }
            if kind == .laser {
                laserChevron.layer.removeAllAnimations()
                laserChevron.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
                selectedTile.layer.removeAllAnimations()
                selectedTile.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
                UIView.animate(withDuration: 0.18) {
                    self.laserChevron.transform = .identity
                    self.selectedTile.transform = .identity
                }
            }
            return
        }
        closePopover(animated: false)
        clearSelection() // A Lasso selection never belongs to a prepared tool.
        let comingFromLasso = tool == .lasso && preparedTool == nil && kind == .laser
        let oldTile = selectedTile.layer.presentation()?.frame ?? selectedTile.frame
        let rowStart = captureToolRow()
        selectedTile.layer.removeAllAnimations()
        let wasVisible = !floatingBar.isHidden && !floatingHidden
        let departing = wasVisible ? floatingBar.snapshotView(afterScreenUpdates: false) : nil
        departing?.bounds = floatingBar.bounds
        departing?.center = floatingBar.layer.presentation()?.position ?? floatingBar.center
        departing?.transform = floatingBar.transform
        if let departing {
            departing.isUserInteractionEnabled = false
            insertSubview(departing, belowSubview: barContainer)
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) {
                departing.center = self.offscreenCenter(for: self.floatingDock)
            } completion: { _ in departing.removeFromSuperview() }
        }
        preparedTool = kind
        tool = .fineliner // Placeholder selection is not an ink family.
        UserDefaults.standard.set(kind.rawValue, forKey: "goodnotes.preparedTool")
        UserDefaults.standard.set(kind.rawValue, forKey: PreferenceKey.tool)
        floatingHidden = false
        floatingBar.isHidden = !kind.hasEmptyDock
        configureFloating(square: false, edge: floatingDock)
        if kind.hasEmptyDock {
            floatingVisibilityEpoch += 1
            let epoch = floatingVisibilityEpoch
            animatingFloatingVisibility = true
            floatingBar.layer.removeAllAnimations()
            floatingBar.center = offscreenCenter(for: floatingDock)
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) {
                self.floatingBar.center = self.dockCenter(self.floatingDock)
            } completion: { _ in
                guard self.floatingVisibilityEpoch == epoch else { return }
                self.animatingFloatingVisibility = false
                self.setNeedsLayout()
            }
        }
        animatingSelectedTile = true
        animatingLassoWidth = false
        animatingLaserWidth = false
        animatingToolRow = false
        refreshSelection()
        layoutIfNeeded()
        let destination = button.frame.insetBy(dx: 1, dy: 1)
        let rowTarget = captureToolRow(presentation: false)
        animateToolRow(from: rowStart, to: rowTarget)
        if comingFromLasso {
            lassoChevron.isHidden = false
            lassoChevron.alpha = 1
            laserChevron.isHidden = false
            laserChevron.alpha = 0
        }
        // One white selection surface slides across the whole row; neither
        // end is replaced by a newly popping pill/snapshot.
        selectedTile.frame = oldTile
        selectedTile.alpha = 1
        selectedTile.transform = .identity
        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
            self.selectedTile.frame = destination
            self.selectedTile.transform = .identity
            self.selectedTile.alpha = 1
            self.lassoChevron.alpha = 0
            self.laserChevron.alpha = kind == .laser ? 1 : 0
        } completion: { _ in
            self.animatingSelectedTile = false
            self.setNeedsLayout()
        }
        updateHoverCursor()
        if kind == .images || kind == .stickers { showPreparedPanel(kind) }
        // Laser type selection lives in the Bar-2 window; no Laser Bar 3.
    }

    private func layoutPreparedPanel() {
        guard let kind = preparedPanelKind,
              let opener = preparedButtons.first(where: { $0.0 == kind })?.1 else { return }
        let anchor = opener.convert(opener.bounds, to: self)
        let side = min(390, bounds.width - 24, bounds.height - 92)
        let below = anchor.maxY + side + 12 <= bounds.height - safeAreaInsets.bottom
        let x = min(max(12, anchor.midX - side / 2), bounds.width - side - 12)
        let y = below ? anchor.maxY + 8 : max(12, anchor.minY - side - 8)
        preparedPanel.frame = CGRect(x: x, y: y, width: side, height: side)
        preparedPanel.pointerEdge = below ? .top : .bottom
        preparedPanel.pointerX = anchor.midX - x
        preparedPanel.contentView.contentSize = CGSize(width: side, height: side)
        let top: CGFloat = below ? 12 : 0
        preparedPanelTitle.frame = CGRect(x: 24, y: top + 17,
                                          width: side - 100, height: 40)
        preparedPanelClose.frame = CGRect(x: side - 70, y: top + 9,
                                          width: 54, height: 54)
    }

    private func showPreparedPanel(_ kind: PreparedTool) {
        preparedPanelKind = kind
        updateHoverCursor()
        preparedPanelTitle.text = kind == .images ? "Bilder" : "Objekte"
        layoutPreparedPanel()
        preparedPanel.alpha = 0
        preparedPanel.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        preparedPanel.isHidden = false
        preparedPanel.isUserInteractionEnabled = true
        bringSubviewToFront(preparedPanel)
        preparedPanel.pinAnimationToPointer()
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.79, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.preparedPanel.alpha = 1
            self.preparedPanel.transform = .identity
        }
    }

    private func closePreparedPanel(restoreTool: Bool) {
        guard let kind = preparedPanelKind else { return }
        preparedPanelKind = nil
        preparedPanel.layer.removeAllAnimations()
        preparedPanel.isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.17, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.preparedPanel.alpha = 0
            self.preparedPanel.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        } completion: { _ in
            guard self.preparedPanelKind == nil else { return }
            self.preparedPanel.isHidden = true
            self.preparedPanel.transform = .identity
        }
        if restoreTool && preparedTool == kind {
            // Images and objects are transient placeholders, never each
            // other's remembered tool. Returning is automatic: no button haptic.
            if let previous = preparedBeforePreparedPanel, previous != .images,
               previous != .stickers,
               let button = preparedButtons.first(where: { $0.0 == previous })?.1 {
                selectPrepared(previous, from: button, userInitiated: false)
            } else { select(toolBeforePreparedPanel) }
        }
    }

    @objc private func closePreparedPanelButton(_ sender: GlassCloseButton) {
        closePreparedPanel(restoreTool: true)
    }

    @objc private func selectPen(_ sender: ToolButton) {
        // The selected Bar-2 tile is shared by every Bar-3 drawing family.
        // Read the real tool BEFORE any window or dock transition.
        if PenButtonTransition.action(current: tool.rawValue,
                                      prepared: preparedTool != nil) == .toggleDock {
            guard activePencil == nil else { return }
            buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
            if penPanel != nil { closePenPanel(animated: true); return }
            if openPopover != nil { closePopover(animated: true); return }
            if let presented = window?.rootViewController?.presentedViewController {
                presented.dismiss(animated: false)
                return
            }
            setFloatingHidden(!floatingHidden)
        } else {
            // Return from Lasso, eraser or prepared tools to the last Bar-3
            // family. Never overwrite that family with the main-pen placeholder.
            select(lastNonEraserTool, from: sender)
        }
    }
    @objc private func selectEraser(_ sender: ToolButton) { select(.eraser, from: sender) }

    private func select(_ newTool: DrawingTool, from button: ToolButton? = nil,
                        pencilGesture: Bool = false) {
        guard scrubOriginal == nil else { return }
        closePreparedPanel(restoreTool: false)
        let fromPencil = pencilGesture || button?.wasPressedByPencil == true
        let comingFromLaser = preparedTool == .laser && newTool == .lasso
        let comingFromImageOrObject =
            (preparedTool == .images || preparedTool == .stickers) && newTool == .lasso
        let returningToLasso = comingFromLaser || comingFromImageOrObject
        let rowStart = captureToolRow()
        let previousInk = preparedTool == nil && tool != .eraser && tool != .lasso ? tool : nil
        if preparedTool != nil {
            preparedTool = nil
            UserDefaults.standard.removeObject(forKey: "goodnotes.preparedTool")
            // Do not collapse the new selection into the old tool's repeat
            // branch: restore the actual Bar 3 content and highlight.
            if tool == newTool { tool = newTool == .eraser ? .fineliner : .eraser }
        }
        if activePencil != nil {
            // Don't merge a pen stroke with erasing if a double tap arrives mid-stroke.
            // A second double tap can cancel the pending change before lift.
            queuedTool = newTool == tool ? nil : (newTool, fromPencil)
            return
        }
        if tool == newTool {
            if penPanel != nil {
                closePenPanel(animated: true)
                return // Repeat closes the current window, not Bar 3.
            }
            if openPopover != nil { closePopover(animated: true); return }
            if let presented = window?.rootViewController?.presentedViewController {
                presented.dismiss(animated: false)
                return // A second tap closes the window; it must not hide Bar 3.
            }
            if let button {
                buttonFeedback(button, wasPencil: fromPencil)
                if newTool == .lasso {
                    floatingBar.isHidden = true // Lasso never owns Bar 3.
                    if openPopover == .lassoAdvanced { closePopover(animated: false) }
                    else { showPopover(.lasso) }
                }
                else { setFloatingHidden(!floatingHidden) }
            }
            return
        }
        let last = PenButtonTransition.remembered(previous: previousInk?.rawValue,
                                                   target: newTool.rawValue)
        if let last, let remembered = DrawingTool(rawValue: last) {
            // Also save the family being left for the eraser; never persist
            // the temporary .fineliner placeholder of a prepared tool.
            lastNonEraserTool = remembered
            UserDefaults.standard.set(remembered.rawValue, forKey: PreferenceKey.lastDrawingTool)
        }
        // A new tool always restores the dock, but its visibility is NOT saved.
        if floatingHidden { floatingHidden = false; floatingBar.isHidden = false }
        closePopover(animated: false)
        closePenPanel(animated: true)
        if let presented = window?.rootViewController?.presentedViewController {
            presented.dismiss(animated: false)
        }
        if newTool != .lasso { clearSelection() }
        // If the user switches again mid-flight, start from the actually
        // visible presentation position; never accumulate stale snapshots.
        let visibleCenter = floatingBar.layer.presentation()?.position ?? floatingBar.center
        let penToPen = tool != .lasso && tool != .eraser &&
            newTool != .lasso && newTool != .eraser
        // Only switching to/from the eraser slides the entire dock.
        let previous = tool == .lasso || penToPen ? nil :
            floatingBar.snapshotView(afterScreenUpdates: false)
        floatingBar.layer.removeAllAnimations()
        outgoingBar?.layer.removeAllAnimations()
        outgoingBar?.removeFromSuperview()
        outgoingBar = nil
        if let previous, !draggingFloating {
            previous.bounds = floatingBar.bounds
            previous.center = visibleCenter
            previous.transform = floatingBar.transform
            previous.isUserInteractionEnabled = false
            outgoingBar = previous
            insertSubview(previous, belowSubview: barContainer)
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) {
                previous.center = self.offscreenCenter(for: self.floatingDock)
            } completion: { _ in
                previous.removeFromSuperview()
                if self.outgoingBar === previous { self.outgoingBar = nil }
            }
        }
        tool = newTool
        UserDefaults.standard.set(newTool.rawValue, forKey: PreferenceKey.tool)
        floatingBar.isHidden = newTool == .lasso
        if newTool != .lasso { configureFloating(square: false, edge: floatingDock) }
        let previousTileFrame = selectedTile.layer.presentation()?.frame ?? selectedTile.frame
        selectedTile.layer.removeAllAnimations()
        animatingSelectedTile = true // Layout must not move the white tile yet.
        animatingLassoWidth = false
        animatingLaserWidth = false
        animatingToolRow = false
        refreshSelection()
        penDock.mainKind = penSettings.options(.main).activeKind
        penDock.display(activePenFamily, options: penSettings.options(activePenFamily))
        layoutIfNeeded()
        let targetButton = newTool == .lasso ? lassoButton :
            newTool == .eraser ? eraserButton : penButton
        let tileTarget = targetButton.frame.insetBy(dx: 1, dy: 1)
        let rowTarget = captureToolRow(presentation: false)
        animateToolRow(from: rowStart, to: rowTarget)
        if returningToLasso {
            lassoChevron.isHidden = false
            lassoChevron.alpha = 0
            if comingFromLaser {
                laserChevron.isHidden = false
                laserChevron.alpha = 1
            }
        }
        selectedTile.frame = previousTileFrame
        selectedTile.alpha = 1
        selectedTile.transform = .identity
        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
            self.selectedTile.frame = tileTarget
            self.selectedTile.alpha = 1
            self.selectedTile.transform = .identity
            if returningToLasso {
                self.lassoChevron.alpha = 1
                if comingFromLaser { self.laserChevron.alpha = 0 }
            }
        } completion: { _ in
            self.animatingSelectedTile = false
            self.setNeedsLayout()
        }
        refreshFloatingIcon()
        if !draggingFloating && newTool != .lasso && !penToPen {
            floatingBar.center = offscreenCenter(for: floatingDock)
            UIView.animate(withDuration: 0.26, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) {
                self.floatingBar.center = self.dockCenter(self.floatingDock)
            }
        }
        let target = targetButton
        updateHoverCursor()
        let location = target.convert(CGPoint(x: target.bounds.midX, y: target.bounds.midY), to: self)
        if let button {
            // Only a real toolbar touch emits haptics; note creation,
            // auto-deselect, Squeeze and double-tap do not masquerade as taps.
            interactionFeedback(button, pencil: fromPencil)
        }
        _ = location
    }

    private func configurePopover() {
        popover.isHidden = true
        popoverTitle.font = AppTheme.futuraDemi(20)
        popoverTitle.textColor = AppTheme.ink
        popoverTitle.textAlignment = .center
        popover.contentView.addSubview(popoverTitle)
        popoverClose.addTarget(self, action: #selector(closePopoverButton), for: .touchUpInside)
        popover.contentView.addSubview(popoverClose)
        popoverBack.addTarget(self, action: #selector(backFromLassoSettings(_:)), for: .touchUpInside)
        popover.contentView.addSubview(popoverBack)
        for (index, choice) in laserChoices.enumerated() {
            choice.setTitle(index == 0 ? "Punkt" : "Linie", for: .normal)
            choice.setImage(LaserTypeArtwork.image(point: index == 0), for: .normal)
            var style = UIButton.Configuration.plain()
            style.imagePlacement = .top
            style.imagePadding = 6
            style.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 3, bottom: 4, trailing: 3)
            choice.configuration = style
            choice.setTitleColor(AppTheme.ink, for: .normal)
            choice.titleLabel?.font = AppTheme.futuraDemi(16)
            choice.restingColor = AppTheme.modeRest
            choice.selectedSurfaceColor = AppTheme.penSelection
            choice.accessibilityLabel = index == 0 ? "Laserpunkt" : "Laserlinie"
            choice.tag = index
            choice.addTarget(self, action: #selector(selectLaserType(_:)), for: .touchUpInside)
            popover.contentView.addSubview(choice)
        }
        for choice in modeChoices {
            choice.addTarget(self, action: #selector(selectEraserMode(_:)), for: .touchUpInside)
            popover.contentView.addSubview(choice)
        }
        eraserModeDescription.font = AppTheme.futuraDemi(12)
        eraserModeDescription.textColor = AppTheme.muted
        eraserModeDescription.textAlignment = .center
        eraserModeDescription.numberOfLines = 2
        popover.contentView.addSubview(eraserModeDescription)
        addSubview(popover)
        configureSettings()
        configureLassoPopover()
        setupExtraFilters()
        preparedPanelTitle.font = AppTheme.futuraDemi(22)
        preparedPanelTitle.textColor = AppTheme.ink
        preparedPanel.contentView.addSubview(preparedPanelTitle)
        preparedPanelClose.addTarget(self, action: #selector(closePreparedPanelButton), for: .touchUpInside)
        preparedPanel.contentView.addSubview(preparedPanelClose)
        preparedPanel.isHidden = true
        addSubview(preparedPanel)
        squeezeRing.isHidden = true
        addSubview(squeezeRing)
        bringSubviewToFront(hoverOverlay)
    }

    private func configureSettings() {
        func label(_ label: UILabel, text: String, size: CGFloat, muted: Bool = false) {
            label.text = text
            label.font = AppTheme.futuraDemi(size)
            label.textColor = muted ? AppTheme.muted : AppTheme.ink
            popover.contentView.addSubview(label)
        }
        label(filterHeading, text: "Filter", size: 17)
        label(filterLabel, text: "Stift", size: 15)
        label(filterHint, text: "Schalte alles aus, was vom Radierer ignoriert werden soll!",
              size: 11, muted: true)
        filterHint.adjustsFontSizeToFitWidth = true
        filterHint.minimumScaleFactor = 0.8
        label(autoLabel, text: "Automatisch abwählen", size: 15)
        settingsDivider.backgroundColor = AppTheme.border
        popover.contentView.addSubview(settingsDivider)
        for row in [filterHoverRow, autoHoverRow] {
            row.backgroundColor = AppTheme.hover
            row.layer.cornerRadius = 10
            row.isUserInteractionEnabled = false
            row.alpha = 0
            popover.contentView.insertSubview(row, at: 0)
        }
        for toggle in [filterSwitch, autoSwitch] {
            toggle.onTintColor = .systemGreen
            popover.contentView.addSubview(toggle)
        }
        filterSwitch.isOn = includeFineliner
        autoSwitch.isOn = autoDeselectEraser
        filterSwitch.accessibilityLabel = "Stift mitradieren"
        autoSwitch.accessibilityLabel = "Radierer nach dem Radieren abwählen"
        filterSwitch.addTarget(self, action: #selector(changePenFilter(_:)), for: .valueChanged)
        autoSwitch.addTarget(self, action: #selector(changeAutoDeselect(_:)), for: .valueChanged)
        for (button, title, action) in [
            (clearPageButton, "Seite leeren", #selector(confirmClearPage(_:))),
            (resetEraserButton, "Radierereinstellungen zurücksetzen", #selector(confirmResetEraser(_:)))
        ] {
            button.setLabel(title, destructive: true)
            button.accessibilityLabel = title
            button.addTarget(self, action: action, for: .touchUpInside)
            popover.contentView.addSubview(button)
        }
    }

    @objc private func changePenFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        includeFineliner = sender.isOn
        UserDefaults.standard.set(includeFineliner, forKey: PreferenceKey.includePen)
        UserDefaults.standard.removeObject(forKey: PreferenceKey.protectPen)
    }

    @objc private func changeAutoDeselect(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        autoDeselectEraser = sender.isOn
        UserDefaults.standard.set(autoDeselectEraser, forKey: PreferenceKey.autoDeselect)
    }

    private func confirm(_ title: String, detail: String, action: @escaping () -> Void) {
        guard let presenter = window?.rootViewController else { return }
        let alert = UIAlertController(title: title, message: detail, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Abbrechen", style: .cancel))
        alert.addAction(UIAlertAction(title: title, style: .destructive) { _ in action() })
        presenter.present(alert, animated: true)
    }

    @objc private func confirmClearPage(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        guard activePencil == nil else { return }
        confirm("Seite leeren", detail: "Möchtest du wirklich alles auf dieser Seite entfernen? Das kannst rückgängig gemacht werden!") { [weak self] in
            guard let self, !self.page.strokes.isEmpty else { return }
            let before = self.page.strokes
            self.page.strokes.removeAll()
            self.invalidateInkLayers()
            self.rebuildInkLayers()
            self.clearSelection()
            self.undoStack.append(HistoryEntry(before: before, after: []))
            if self.undoStack.count > 30 { self.undoStack.removeFirst() }
            self.redoStack.removeAll()
            self.updateHistoryButtons()
            self.invalidateInk(self.bounds)
            self.updateHoverCursor()
            self.closePopover()
        }
    }

    @objc private func confirmResetEraser(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        guard activePencil == nil else { return }
        confirm("Radierereinstellungen zurücksetzen", detail:
            "Das kann nicht rückgängig gemacht werden!") { [weak self] in
            guard let self else { return }
            self.eraserMode = .standard
            self.eraserSizeIndex = 1
            self.includeFineliner = true
            self.autoDeselectEraser = false
            self.floatingDock = .top
            self.lastPreviewDock = .top
            for key in [PreferenceKey.eraserMode, PreferenceKey.eraserSize,
                        PreferenceKey.protectPen, PreferenceKey.includePen,
                        PreferenceKey.autoDeselect, PreferenceKey.dock] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            self.modeButton.display(.standard)
            self.modeChoices.forEach { $0.setSelected($0.mode == .standard) }
            self.sizeButtons.forEach { $0.isSelectedSize = $0.index == 1 }
            self.filterSwitch.isOn = true
            self.extraEraserFilters = [true, true, true]
            for (index, toggle) in self.extraEraserSwitches.enumerated() {
                toggle.isOn = true
                UserDefaults.standard.removeObject(forKey:
                    "goodnotes.eraserFilter.\(["Textmarker", "Buntstift", "Tape"][index])")
            }
            self.autoSwitch.isOn = false
            self.configureFloating(square: false, edge: .top)
            self.floatingBar.center = self.floatingHidden ? self.offscreenCenter(for: .top) : self.dockCenter(.top)
            self.updateHoverCursor()
            self.closePopover()
        }
    }

    private func setupExtraFilters() {
        noteLassoLabel.text = "Notizzettel"
        noteLassoLabel.font = AppTheme.futuraDemi(15)
        noteLassoIcon.image = UIImage(named: "BWNoteColor", in: .module, compatibleWith: nil)
        noteLassoIcon.contentMode = .scaleAspectFit
        noteLassoSwitch.isOn = lassoIncludeNotes
        noteLassoSwitch.onTintColor = .systemGreen
        noteLassoSwitch.accessibilityLabel = "Notizzettel in Auswahl inbegriffen"
        noteLassoSwitch.addTarget(self, action: #selector(changeNoteLassoFilter(_:)),
                                  for: .valueChanged)
        noteLassoRow.backgroundColor = AppTheme.hover
        noteLassoRow.layer.cornerRadius = 10
        noteLassoRow.alpha = 0
        noteLassoRow.isUserInteractionEnabled = false
        popover.contentView.insertSubview(noteLassoRow, at: 0)
        for view in [noteLassoLabel, noteLassoIcon, noteLassoSwitch] {
            popover.contentView.addSubview(view)
        }
        for (index, title) in ["Textmarker", "Buntstift", "Tape"].enumerated() {
            for (label, toggle, row, lasso) in [
                (extraLassoLabels[index], extraLassoSwitches[index], extraLassoRows[index], true),
                (extraEraserLabels[index], extraEraserSwitches[index], extraEraserRows[index], false)
            ] {
                let icon = lasso ? extraLassoIcons[index] : extraEraserIcons[index]
                let art = ["BWHighlighterColor", "BWPencilColor", "BWTapeColor"][index]
                icon.image = UIImage(named: art, in: .module, compatibleWith: nil)
                icon.contentMode = .scaleAspectFit
                icon.isUserInteractionEnabled = false
                popover.contentView.addSubview(icon)
                label.text = title
                label.font = AppTheme.futuraDemi(15)
                label.textColor = AppTheme.ink
                popover.contentView.addSubview(label)
                toggle.tag = index
                toggle.isOn = lasso ? extraLassoFilters[index] : extraEraserFilters[index]
                toggle.onTintColor = .systemGreen
                toggle.addTarget(self, action: lasso ? #selector(changeExtraLassoFilter(_:)) :
                    #selector(changeExtraEraserFilter(_:)), for: .valueChanged)
                popover.contentView.addSubview(toggle)
                row.backgroundColor = AppTheme.hover
                row.layer.cornerRadius = 10
                row.alpha = 0
                row.isUserInteractionEnabled = false
                popover.contentView.insertSubview(row, at: 0)
            }
        }
    }
    @objc private func changeNoteLassoFilter(_ sender: PencilSwitch) {
        lassoIncludeNotes = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey: "goodnotes.lassoFilter.Notizzettel")
    }
    @objc private func changeExtraLassoFilter(_ sender: PencilSwitch) {
        guard extraLassoFilters.indices.contains(sender.tag) else { return }
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        extraLassoFilters[sender.tag] = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey:
            "goodnotes.lassoFilter.\(["Textmarker", "Buntstift", "Tape"][sender.tag])")
    }
    @objc private func changeExtraEraserFilter(_ sender: PencilSwitch) {
        guard extraEraserFilters.indices.contains(sender.tag) else { return }
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        extraEraserFilters[sender.tag] = sender.isOn
        UserDefaults.standard.set(sender.isOn, forKey:
            "goodnotes.eraserFilter.\(["Textmarker", "Buntstift", "Tape"][sender.tag])")
    }
    private func filtered(_ stroke: InkStroke, lasso: Bool) -> Bool {
        if stroke.isNote { return lasso && lassoIncludeNotes }
        switch stroke.tool {
        case .fineliner, .drawShape: return lasso ? lassoIncludePen : includeFineliner
        case .highlighter: return lasso ? extraLassoFilters[0] : extraEraserFilters[0]
        case .pencil: return lasso ? extraLassoFilters[1] : extraEraserFilters[1]
        case .tape: return lasso ? extraLassoFilters[2] : extraEraserFilters[2]
        case .lasso, .eraser: return false
        }
    }

    private func configureLassoPopover() {
        for choice in lassoModeChoices {
            choice.addTarget(self, action: #selector(selectLassoMode(_:)), for: .touchUpInside)
            popover.contentView.addSubview(choice)
        }
        for (label, text, size) in [(lassoFilterHeading, "In Auswahl inbegriffen:", CGFloat(16)),
                                    (lassoFilterLabel, "Stift", CGFloat(15)),
                                    (lassoRotationLabel, "Apple Pencil Pro Rotation beim Verschieben", CGFloat(14)),
                                    (lassoCloseLoopLabel, "Während dem Umkreisen den Kreis schon schließen", CGFloat(13)),
                                    (lassoColorLabel, "Farbe des Lassos", CGFloat(15)),
                                    (lassoRotationExplanation,
                                     "Diese Funktion kannst du nur benutzen, wenn du einen Apple Pencil Pro besitzt. Drehe deinen Stift um die eigene Achse, während du etwas ausgewählt hast, um die Auswahl gleichzeitig beim verschieben zu drehen!",
                                     CGFloat(12))] {
            label.text = text
            label.font = AppTheme.futuraDemi(size)
            label.textColor = AppTheme.ink
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.8
            popover.contentView.addSubview(label)
        }
        lassoRotationExplanation.numberOfLines = 0
        lassoRotationExplanation.textColor = AppTheme.muted
        lassoCloseLoopLabel.numberOfLines = 2
        for row in [lassoFilterHoverRow, lassoRotationHoverRow,
                    lassoCloseLoopHoverRow, lassoColorHoverRow] {
            row.backgroundColor = AppTheme.hover
            row.layer.cornerRadius = 10
            row.alpha = 0
            row.isUserInteractionEnabled = false
            popover.contentView.insertSubview(row, at: 0)
        }
        for toggle in [lassoFilterSwitch, lassoRotationSwitch, lassoCloseLoopSwitch] {
            toggle.onTintColor = .systemGreen
            popover.contentView.addSubview(toggle)
        }
        for icon in [lassoFilterIcon, filterIcon] {
            icon.image = UIImage(named: "BWPenColor", in: .module, compatibleWith: nil)
            icon.contentMode = .scaleAspectFit
            icon.isUserInteractionEnabled = false
            popover.contentView.addSubview(icon)
        }
        lassoFilterSwitch.isOn = lassoIncludePen
        lassoFilterSwitch.accessibilityLabel = "Stift in Auswahl inbegriffen"
        lassoFilterSwitch.addTarget(self, action: #selector(changeLassoFilter(_:)), for: .valueChanged)
        lassoRotationSwitch.isOn = pencilRotationEnabled
        lassoRotationSwitch.accessibilityLabel = "Apple Pencil Pro Rotation beim Verschieben"
        lassoRotationSwitch.addTarget(self, action: #selector(changeLassoRotation(_:)), for: .valueChanged)
        lassoCloseLoopSwitch.isOn = closeLassoWhileDrawing
        lassoCloseLoopSwitch.accessibilityLabel = "Während dem Umkreisen den Kreis schon schließen"
        lassoCloseLoopSwitch.addTarget(self, action: #selector(changeLassoClosing(_:)), for: .valueChanged)
        lassoColorButton.backgroundColor = lassoColor
        lassoColorButton.restingColor = lassoColor
        lassoColorButton.hoverSurfaceColor = lassoColor
        lassoColorButton.layer.borderWidth = 1.5
        lassoColorButton.layer.borderColor = AppTheme.border.cgColor
        lassoColorButton.accessibilityLabel = "Farbe des Lassos wählen"
        lassoColorButton.addTarget(self, action: #selector(openLassoColor(_:)), for: .touchUpInside)
        popover.contentView.addSubview(lassoColorButton)
        lassoAdvancedButton.setLabel("Erweiterte Einstellungen")
        lassoAdvancedButton.showsArrow = true
        lassoAdvancedButton.addTarget(self, action: #selector(openLassoAdvanced(_:)), for: .touchUpInside)
        popover.contentView.addSubview(lassoAdvancedButton)
        lassoResetButton.setLabel("Lassoeinstellungen zurücksetzen", destructive: true)
        lassoResetButton.addTarget(self, action: #selector(confirmResetLasso(_:)), for: .touchUpInside)
        popover.contentView.addSubview(lassoResetButton)
    }
    @objc private func selectLassoMode(_ sender: LassoModeChoice) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        lassoMode = sender.mode
        UserDefaults.standard.set(lassoMode.rawValue, forKey: "goodnotes.lassoMode")
        lassoModeChoices.forEach { $0.setSelected($0.mode == lassoMode) }
        updateLassoIcon()
    }
    private func updateLassoIcon() { updateToolArtwork() }

    private func updateToolArtwork() {
        // Bar 2 remains light green even in Dark Mode, so idle icons stay
        // black; Bar 3 and the popovers choose their monochrome by surface.
        let lightBar = UITraitCollection(userInterfaceStyle: .light)
        let lasso = lassoMode == .freehand ? "BWLasso" : "BWBoxLasso"
        lassoButton.setArtwork(BlattwerkArtwork.image(lasso,
            selected: tool == .lasso, traits: lightBar))
        penButton.accessibilityLabel = preparedTool == nil && tool == .fineliner ?
            "Haupt Stift – Leiste ein- oder ausfahren" : "Haupt Stift auswählen"
        penButton.setArtwork(BlattwerkArtwork.image("BWPen",
            selected: tool != .lasso && tool != .eraser, traits: lightBar))
        eraserButton.setArtwork(BlattwerkArtwork.image("BWEraser",
            selected: tool == .eraser, traits: lightBar))
    }

    private func setLassoIconInsets(selected: Bool) {
        lassoButton.iconTrailingSpace = selected ? 17 : 0
    }
    @objc private func changeLassoFilter(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        lassoIncludePen = sender.isOn
        UserDefaults.standard.set(lassoIncludePen, forKey: "goodnotes.lassoIncludePen")
    }
    @objc private func changeLassoRotation(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        pencilRotationEnabled = sender.isOn
        UserDefaults.standard.set(pencilRotationEnabled, forKey: "goodnotes.pencilRotationEnabled")
    }
    @objc private func changeLassoClosing(_ sender: PencilSwitch) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        closeLassoWhileDrawing = sender.isOn
        UserDefaults.standard.set(closeLassoWhileDrawing, forKey: "goodnotes.closeLassoWhileDrawing")
        updateSelectionOverlay()
    }
    @objc private func openLassoColor(_ sender: AccessoryButton) {
        let picker = LassoColorPickerViewController(color: lassoColor)
        picker.onChange = { [weak self] color in self?.updateLassoColor(color) }
        window?.rootViewController?.present(picker, animated: true)
    }
    private func updateLassoColor(_ color: UIColor) {
        lassoColor = color
        lassoColorButton.restingColor = color
        lassoColorButton.hoverSurfaceColor = color
        selectionOverlay.inkColor = color
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return }
        UserDefaults.standard.set([Double(red), Double(green), Double(blue), Double(alpha)],
                                  forKey: "goodnotes.lassoColor")
    }
    @objc private func openLassoAdvanced(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        showPopover(.lassoAdvanced)
    }
    @objc private func backFromLassoSettings(_ sender: GlassBackButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        showPopover(.lasso)
    }
    @objc private func confirmResetLasso(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        confirm("Lassoeinstellungen zurücksetzen", detail: "Das kann nicht rückgängig gemacht werden!") { [weak self] in
            guard let self else { return }
            self.lassoMode = .freehand
            self.lassoIncludePen = true
            self.pencilRotationEnabled = true
            self.closeLassoWhileDrawing = false
            self.lassoColor = Self.defaultLassoColor
            for key in ["goodnotes.lassoMode", "goodnotes.lassoIncludePen",
                        "goodnotes.pencilRotationEnabled", "goodnotes.closeLassoWhileDrawing",
                        "goodnotes.lassoColor"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            self.lassoFilterSwitch.isOn = true
            self.lassoIncludeNotes = true
            self.noteLassoSwitch.isOn = true
            UserDefaults.standard.removeObject(forKey: "goodnotes.lassoFilter.Notizzettel")
            self.extraLassoFilters = [true, true, true]
            for (index, toggle) in self.extraLassoSwitches.enumerated() {
                toggle.isOn = true
                UserDefaults.standard.removeObject(forKey:
                    "goodnotes.lassoFilter.\(["Textmarker", "Buntstift", "Tape"][index])")
            }
            self.lassoRotationSwitch.isOn = true
            self.lassoCloseLoopSwitch.isOn = false
            self.lassoColorButton.restingColor = self.lassoColor
            self.lassoColorButton.hoverSurfaceColor = self.lassoColor
            self.selectionOverlay.inkColor = self.lassoColor
            self.lassoModeChoices.forEach { $0.setSelected($0.mode == .freehand) }
            self.updateLassoIcon()
            self.closePopover()
        }
    }

    @objc private func openModes(_ sender: EraserModeButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        showPopover(.modes)
    }
    @objc private func openControls(_ sender: AccessoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        showPopover(.controls)
    }
    @objc private func closePopoverButton(_ sender: GlassCloseButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        closePopover()
    }

    private func showPopover(_ kind: PopoverKind) {
        guard activePencil == nil else { return }
        if openPopover == kind {
            closePopover(animated: true) // Always use the animated dismissal.
            return
        }
        let withinLasso = (openPopover == .lasso && kind == .lassoAdvanced) ||
            (openPopover == .lassoAdvanced && kind == .lasso)
        let hoverRows = [lassoFilterHoverRow, lassoRotationHoverRow,
                         lassoCloseLoopHoverRow, lassoColorHoverRow]
        let outgoingAll = openPopover == .lasso ? lassoItems : lassoAdvancedItems
        let outgoing = outgoingAll.filter { item in !hoverRows.contains { $0 === item } }
        let incoming = (kind == .lasso ? lassoItems : lassoAdvancedItems).filter { item in
            !hoverRows.contains { $0 === item }
        }
        let direction: CGFloat = kind == .lassoAdvanced ? 1 : -1
        let travel = popover.bounds.width > 0 ? popover.bounds.width : 390
        if openPopover != nil && !withinLasso { closePopover(animated: false) }
        openPopover = kind
        popover.isHidden = false
        popoverTitle.text = kind == .laser ? "Laserpointer" :
            kind == .modes ? "Radierertyp" :
            kind == .lasso ? "Lasso" : "Erweiterte Einstellungen"
        popoverTitle.font = AppTheme.futuraDemi(kind == .modes || kind == .lasso || kind == .laser ? 20 : 16)
        popoverBack.isHidden = kind != .lassoAdvanced
        for item in lassoItems { item.isHidden = kind != .lasso && !withinLasso }
        if withinLasso && kind == .lasso { lassoAdvancedButton.isHidden = false }
        if !withinLasso {
            for item in lassoItems + lassoAdvancedItems { item.transform = .identity; item.alpha = 1 }
        }
        for item in lassoAdvancedItems { item.isHidden = kind != .lassoAdvanced && !withinLasso }
        if kind == .lassoAdvanced && lassoMode == .rectangle {
            for item in [lassoCloseLoopLabel, lassoCloseLoopSwitch, lassoCloseLoopHoverRow] {
                item.isHidden = true
            }
        }
        lassoModeChoices.forEach { $0.setSelected($0.mode == lassoMode) }
        for item in settingsItems { item.isHidden = kind != .controls }
        eraserModeDescription.isHidden = kind != .modes
        updateEraserModeDescription()
        for (index, choice) in laserChoices.enumerated() {
            choice.isHidden = kind != .laser
            choice.isSelectedMode = (index == 0) == laserPointMode
            choice.setTitleColor(choice.isSelectedMode ? .white : AppTheme.ink, for: .normal)
        }
        for choice in modeChoices {
            choice.isHidden = kind != .modes
            choice.setSelected(choice.mode == eraserMode)
        }
        // Position the real views BEFORE applying page translations: assigning
        // a frame to a transformed UIButton on the way back cancels its slide.
        // Keep the taller Lasso viewport until the departing button has slid
        // past the mask. Shrinking to the advanced page NOW clips its bottom
        // row at touch-up, making the button seem to disappear instantly.
        positionPopover(animated: withinLasso && kind != .lassoAdvanced,
                        keepSize: withinLasso && kind == .lassoAdvanced)
        lassoDepartingButton?.removeFromSuperview()
        lassoDepartingButton = nil
        if withinLasso { lassoPageEpoch += 1 }
        let pageEpoch = lassoPageEpoch
        if withinLasso {
            popover.contentView.clipsToBounds = true
            popover.isUserInteractionEnabled = false
            for item in incoming {
                item.alpha = 1
                if item === lassoAdvancedButton {
                    item.center.x += direction * travel
                } else { item.transform = CGAffineTransform(translationX: direction * travel, y: 0) }
            }
        }
        if withinLasso {
            let actionOrigin = kind == .lasso ?
                CGPoint(x: lassoAdvancedButton.center.x - direction * travel,
                        y: lassoAdvancedButton.center.y) : lassoAdvancedButton.center
            if kind == .lassoAdvanced,
               let ghost = lassoAdvancedButton.snapshotView(afterScreenUpdates: false) {
                ghost.frame = lassoAdvancedButton.frame
                popover.contentView.addSubview(ghost)
                lassoDepartingButton = ghost
                lassoAdvancedButton.isHidden = true
            }
            UIView.animate(withDuration: 0.52, delay: 0,
                           options: [.curveEaseInOut, .beginFromCurrentState]) {
                for item in outgoing {
                    if item === self.lassoAdvancedButton {
                        // A UIButton's release animation can override its own
                        // center. The visible snapshot slides uninterrupted.
                        self.lassoDepartingButton?.center.x = actionOrigin.x - direction * travel
                    } else {
                        item.transform = CGAffineTransform(translationX: -direction * travel, y: 0)
                    }
                }
                for item in incoming {
                    if item === self.lassoAdvancedButton { item.center = actionOrigin }
                    else { item.transform = .identity }
                }
            } completion: { _ in
                guard self.lassoPageEpoch == pageEpoch && self.openPopover == kind else { return }
                self.lassoDepartingButton?.removeFromSuperview()
                self.lassoDepartingButton = nil
                if kind == .lassoAdvanced { self.positionPopover(animated: true) }
                // The departing button reaches the clip edge before it is hidden.
                // Never move it back visibly or leave it hidden on return.
                if kind == .lassoAdvanced {
                    self.lassoAdvancedButton.isHidden = true
                    self.lassoAdvancedButton.center = actionOrigin
                }
                if kind == .lassoAdvanced && self.lassoMode == .rectangle {
                    for item in [self.lassoCloseLoopLabel, self.lassoCloseLoopSwitch,
                                 self.lassoCloseLoopHoverRow] { item.isHidden = true }
                }
                for item in outgoing { item.isHidden = true; item.alpha = 1; item.transform = .identity }
                self.lassoFilterHoverRow.isHidden = kind != .lasso
                self.lassoRotationHoverRow.isHidden = kind != .lassoAdvanced
                self.lassoCloseLoopHoverRow.isHidden = kind != .lassoAdvanced || self.lassoMode == .rectangle
                self.lassoColorHoverRow.isHidden = kind != .lassoAdvanced
                self.popover.isUserInteractionEnabled = true
            }
            updateHoverCursor()
            return
        }
        // Grow from the bubble's pointed corner toward the content.
        popover.layer.removeAllAnimations()
        popover.alpha = 0
        popover.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.79, initialSpringVelocity: 0,
                       options: [.allowUserInteraction]) {
            self.popover.alpha = 1
            self.popover.transform = .identity
        }
        updateHoverCursor()
    }

    private func positionPopover(animated: Bool, keepSize: Bool = false) {
        guard let kind = openPopover else { return }
        let isLasso = kind == .lasso || kind == .lassoAdvanced
        let source: UIView = isLasso ? lassoButton : kind == .laser ? preparedButtons.last!.1 :
            kind == .modes ? modeButton : controlsButton
        let anchor = source.convert(source.bounds, to: self)
        let width: CGFloat = kind == .laser ? 290 : kind == .modes ? 410 : kind == .controls ? 358 : 390
        let desiredHeight: CGFloat = kind == .laser ? 210 : kind == .modes ? 258 : kind == .controls ? 490 :
            kind == .lasso ? 514 : (lassoMode == .freehand ? 440 : 375)
        let height = keepSize ? popover.bounds.height :
            min(desiredHeight, max(kind == .laser ? 210 : 190,
                                   bounds.height - safeAreaInsets.top - safeAreaInsets.bottom - 30))
        popover.contentView.contentSize = CGSize(width: width, height: desiredHeight)
        popover.contentView.isScrollEnabled = height < desiredHeight
        let edge: DockEdge = isLasso || kind == .laser ? .top : floatingDock
        let x: CGFloat, y: CGFloat
        let pointer: AccessoryBubble.PointerEdge
        switch edge {
        case .left:
            x = min(bounds.width - width - 12, anchor.maxX + 8)
            y = min(max(12, anchor.midY - height / 2), bounds.height - height - 12)
            pointer = .left
        case .right:
            x = max(12, anchor.minX - width - 8)
            y = min(max(12, anchor.midY - height / 2), bounds.height - height - 12)
            pointer = .right
        case .top, .bottom:
            x = min(max(12, anchor.midX - width / 2), bounds.width - width - 12)
            let below = edge == .top && anchor.maxY + height + 10 < bounds.maxY - safeAreaInsets.bottom
            y = min(max(12, below ? anchor.maxY + 8 : anchor.minY - height - 8),
                    bounds.height - height - 12)
            pointer = below ? .top : .bottom
        }
        let target = CGRect(x: x, y: y, width: width, height: height)
        popover.pointerEdge = pointer
        popover.pointerX = anchor.midX - target.minX
        popover.pointerY = anchor.midY - target.minY
        let contentTop: CGFloat = pointer == .top ? 12 : 0
        let contentLeft: CGFloat = pointer == .left ? 12 : 0
        let contentRight: CGFloat = pointer == .right ? 12 : 0
        popoverTitle.frame = CGRect(x: contentLeft + 35, y: contentTop + 16,
                                     width: width - 70 - contentLeft - contentRight, height: 31)
        popoverClose.frame = CGRect(x: width - 65 - contentRight, y: contentTop + 9,
                                    width: 52, height: 52)
        popoverBack.frame = CGRect(x: contentLeft + 13, y: contentTop + 9,
                                   width: 52, height: 52)
        if kind == .laser {
            for (index, choice) in laserChoices.enumerated() {
                choice.frame = CGRect(x: 16 + CGFloat(index) * 132, y: contentTop + 75,
                                      width: 124, height: 96)
            }
        } else if kind == .modes {
            let margin: CGFloat = 16 + contentLeft
            let gap: CGFloat = 10
            let cardWidth = (width - contentLeft - contentRight - 32 - 2 * gap) / 3
            for (index, choice) in modeChoices.enumerated() {
                choice.frame = CGRect(x: margin + CGFloat(index) * (cardWidth + gap),
                                      y: contentTop + 70, width: cardWidth, height: 112)
            }
            eraserModeDescription.frame = CGRect(x: margin + 8, y: contentTop + 191,
                width: width - 48 - contentLeft - contentRight, height: 44)
        } else if kind == .controls {
            let left: CGFloat = 24 + contentLeft
            let right: CGFloat = width - 75 - contentRight
            filterHeading.frame = CGRect(x: left, y: contentTop + 68, width: 180, height: 25)
            filterIcon.frame = CGRect(x: left, y: contentTop + 103, width: 23, height: 26)
            filterLabel.frame = CGRect(x: left + 29, y: contentTop + 103, width: 190, height: 31)
            filterHoverRow.frame = CGRect(x: left - 8, y: contentTop + 98,
                                          width: width - 32 - contentLeft - contentRight, height: 42)
            filterSwitch.frame = CGRect(x: right, y: contentTop + 101, width: 58, height: 34)
            for index in 0..<3 {
                let rowY = contentTop + 143 + CGFloat(index) * 40
                extraEraserRows[index].frame = CGRect(x: left - 8, y: rowY - 4,
                    width: width - 32 - contentLeft - contentRight, height: 39)
                extraEraserIcons[index].frame = CGRect(x: left, y: rowY + 1, width: 23, height: 25)
                extraEraserLabels[index].frame = CGRect(x: left + 29, y: rowY, width: 180, height: 29)
                extraEraserSwitches[index].frame = CGRect(x: right, y: rowY, width: 58, height: 34)
            }
            filterHint.frame = CGRect(x: left, y: contentTop + 268,
                                      width: width - 48 - contentLeft - contentRight, height: 23)
            settingsDivider.frame = CGRect(x: left, y: contentTop + 298,
                                           width: width - 48 - contentLeft - contentRight, height: 1)
            clearPageButton.frame = CGRect(x: left, y: contentTop + 306,
                                           width: width - 48 - contentLeft - contentRight, height: 40)
            autoLabel.frame = CGRect(x: left, y: contentTop + 354, width: 245, height: 29)
            autoHoverRow.frame = CGRect(x: left - 8, y: contentTop + 345,
                                        width: width - 32 - contentLeft - contentRight, height: 42)
            autoSwitch.frame = CGRect(x: right, y: contentTop + 350, width: 58, height: 34)
            resetEraserButton.frame = CGRect(x: left, y: contentTop + 404,
                width: width - 48 - contentLeft - contentRight, height: 40)
        } else if kind == .lasso {
            let left: CGFloat = contentLeft + 18
            let cardWidth = (width - contentLeft - contentRight - 46) / 2
            for (index, choice) in lassoModeChoices.enumerated() {
                choice.frame = CGRect(x: left + CGFloat(index) * (cardWidth + 10),
                                      y: contentTop + 68, width: cardWidth, height: 98)
            }
            lassoFilterHeading.frame = CGRect(x: left + 4, y: contentTop + 181,
                                              width: width - 55, height: 25)
            lassoFilterIcon.frame = CGRect(x: left + 4, y: contentTop + 214, width: 23, height: 26)
            lassoFilterLabel.frame = CGRect(x: left + 33, y: contentTop + 214,
                                            width: 210, height: 29)
            lassoFilterHoverRow.frame = CGRect(x: left, y: contentTop + 209,
                width: width - 2 * left - contentRight, height: 42)
            lassoFilterSwitch.frame = CGRect(x: width - 76 - contentRight,
                                             y: contentTop + 211, width: 58, height: 34)
            for index in 0..<3 {
                let rowY = contentTop + 250 + CGFloat(index) * 42
                extraLassoRows[index].frame = CGRect(x: left, y: rowY - 3,
                    width: width - 2 * left - contentRight, height: 39)
                extraLassoIcons[index].frame = CGRect(x: left + 4, y: rowY + 1, width: 23, height: 25)
                extraLassoLabels[index].frame = CGRect(x: left + 33, y: rowY, width: 180, height: 29)
                extraLassoSwitches[index].frame = CGRect(x: width - 76 - contentRight,
                    y: rowY, width: 58, height: 34)
            }
            noteLassoRow.frame = CGRect(x: left, y: contentTop + 373,
                width: width - 2 * left - contentRight, height: 39)
            noteLassoIcon.frame = CGRect(x: left + 4, y: contentTop + 377,
                width: 23, height: 25)
            noteLassoLabel.frame = CGRect(x: left + 33, y: contentTop + 376,
                width: 180, height: 29)
            noteLassoSwitch.frame = CGRect(x: width - 76 - contentRight,
                y: contentTop + 376, width: 58, height: 34)
            lassoAdvancedButton.frame = CGRect(x: left, y: contentTop + 433,
                width: width - 2 * left - contentRight, height: 44)
        } else {
            lassoRotationLabel.frame = CGRect(x: contentLeft + 22, y: contentTop + 86,
                width: width - 105 - contentLeft - contentRight, height: 32)
            lassoRotationHoverRow.frame = CGRect(x: contentLeft + 14, y: contentTop + 81,
                width: width - 28 - contentLeft - contentRight, height: 42)
            lassoRotationSwitch.frame = CGRect(x: width - 77 - contentRight,
                y: contentTop + 86, width: 58, height: 34)
            lassoRotationExplanation.frame = CGRect(x: contentLeft + 22, y: contentTop + 134,
                width: width - 44 - contentLeft - contentRight, height: 91)
            lassoCloseLoopLabel.frame = CGRect(x: contentLeft + 22, y: contentTop + 238,
                width: width - 105 - contentLeft - contentRight, height: 42)
            lassoCloseLoopHoverRow.frame = CGRect(x: contentLeft + 14, y: contentTop + 235,
                width: width - 28 - contentLeft - contentRight, height: 48)
            lassoCloseLoopSwitch.frame = CGRect(x: width - 77 - contentRight,
                y: contentTop + 244, width: 58, height: 34)
            let colorY: CGFloat = lassoMode == .freehand ? 301 : 240
            let resetY: CGFloat = lassoMode == .freehand ? 365 : 305
            lassoColorHoverRow.frame = CGRect(x: contentLeft + 14, y: contentTop + colorY - 5,
                width: width - 28 - contentLeft - contentRight, height: 44)
            lassoColorLabel.frame = CGRect(x: contentLeft + 22, y: contentTop + colorY,
                width: 230, height: 32)
            lassoColorButton.frame = CGRect(x: width - 77 - contentRight,
                y: contentTop + colorY - 2, width: 51, height: 34)
            lassoResetButton.frame = CGRect(x: contentLeft + 22, y: contentTop + resetY,
                width: width - 44 - contentLeft - contentRight, height: 42)
        }
        if animated {
            UIView.animate(withDuration: 0.52, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.popover.frame = target
                self.popover.pinAnimationToPointer()
            }
        } else {
            popover.frame = target
            popover.pinAnimationToPointer()
        }
    }

    private func closePopover(animated: Bool = true) {
        guard openPopover != nil else { return }
        lassoPageEpoch += 1 // Invalidate any pending page-slide completion.
        lassoDepartingButton?.removeFromSuperview()
        lassoDepartingButton = nil
        openPopover = nil
        popover.isUserInteractionEnabled = true
        for item in lassoItems + lassoAdvancedItems { item.transform = .identity }
        popover.layer.removeAllAnimations()
        if !animated {
            popover.isHidden = true
            popover.alpha = 1
            popover.transform = .identity
            return
        }
        UIView.animate(withDuration: 0.17, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.popover.alpha = 0
            self.popover.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        } completion: { _ in
            if self.openPopover == nil {
                self.popover.isHidden = true
                self.popover.transform = .identity
            }
        }
    }

    @objc private func selectLaserType(_ choice: AccessoryButton) {
        interactionFeedback(choice, pencil: choice.wasPressedByPencil)
        laserPointMode = choice.tag == 0
        UserDefaults.standard.set(laserPointMode, forKey: "goodnotes.laserPointMode")
        for (index, button) in laserChoices.enumerated() {
            button.isSelectedMode = (index == 0) == laserPointMode
            button.setTitleColor(button.isSelectedMode ? .white : AppTheme.ink, for: .normal)
        }
        laserOverlay.pointMode = laserPointMode
        laserOverlay.setNeedsDisplay()
    }

    private func renewLaserExpiry() {
        laserEpoch += 1
        let epoch = laserEpoch
        laserExpiry?.invalidate()
        laserFadeLink?.invalidate()
        laserFadeLink = nil
        laserOverlay.marksOpacity = 1
        laserExpiry = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in
            guard let self, self.laserEpoch == epoch else { return }
            self.laserFadeStart = CACurrentMediaTime()
            let link = CADisplayLink(target: self, selector: #selector(self.fadeLaserMarksStep))
            link.add(to: .main, forMode: .common)
            self.laserFadeLink = link
        }
    }

    @objc private func fadeLaserMarksStep() {
        let fraction = min(1, (CACurrentMediaTime() - laserFadeStart) / 0.5)
        laserOverlay.marksOpacity = CGFloat(1 - fraction)
        if fraction >= 1 {
            laserFadeLink?.invalidate()
            laserFadeLink = nil
            laserOverlay.marks.removeAll()
            laserOverlay.marksOpacity = 1
        }
    }

    @objc private func selectEraserMode(_ choice: EraserModeChoice) {
        buttonFeedback(choice, wasPencil: choice.wasPressedByPencil)
        eraserMode = choice.mode
        UserDefaults.standard.set(eraserMode.rawValue, forKey: PreferenceKey.eraserMode)
        modeButton.display(eraserMode)
        modeChoices.forEach { $0.setSelected($0.mode == eraserMode) }
        updateEraserModeDescription()
        // Keep the type window open so modes can be compared immediately.
        updateHoverCursor()
    }

    private func updateEraserModeDescription() {
        switch eraserMode {
        case .standard: eraserModeDescription.text = "Effizientes Löschen ohne Spuren zu hinterlassen."
        case .precision: eraserModeDescription.text = "Präzises Löschen für kleine Details."
        case .stroke: eraserModeDescription.text = "Ganze Striche durch einmaliges Berühren löschen."
        }
    }

    @objc private func selectEraserSize(_ button: EraserSizeButton) {
        buttonFeedback(button, wasPencil: button.wasPressedByPencil)
        eraserSizeIndex = button.index
        UserDefaults.standard.set(eraserSizeIndex, forKey: PreferenceKey.eraserSize)
        sizeButtons.forEach { $0.isSelectedSize = $0.index == eraserSizeIndex }
        updateHoverCursor()
    }

    private func configureHistoryButton(_ button: HistoryButton, image: String,
                                        label: String, action: Selector) {
        let base = image == "Undo" ? "BWUndo" : "BWRedo"
        button.setArtwork(BlattwerkArtwork.fixed(base +
            (traitCollection.userInterfaceStyle == .dark ? "White" : "Black"),
            traits: traitCollection))
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func updateHistoryButtons() {
        let idle = activePencil == nil
        // During writing these controls keep their normal appearance but
        // never accept input; no distracting grey/disabled transition.
        if !idle {
            undoButton.isPencilHovered = false
            redoButton.isPencilHovered = false
        }
        // Freeze the visual state while a Pencil stroke is in progress:
        // disable interaction, but do not fade or newly light either button.
        if idle {
            undoButton.showsUnavailable = undoStack.isEmpty
            redoButton.showsUnavailable = redoStack.isEmpty
        }
        undoButton.isEnabled = !undoStack.isEmpty && idle
        redoButton.isEnabled = !redoStack.isEmpty && idle
    }

    private func joinConnectedLines() -> Set<UUID>? {
        guard page.strokes.count >= 2, let newest = page.strokes.last,
              let current = newest.shape, current.kind == .polyline else { return nil }
        for index in page.strokes.indices.dropLast().reversed() {
            let old = page.strokes[index]
            guard old.tool == .drawShape, old.appearance == newest.appearance,
                  let previous = old.shape, previous.kind == .polyline,
                  let shape = ShapeChains.joining(previous, with: current,
                                                  pageWidth: pageFrame.width) else { continue }
            var combined = InkStroke(tool: .drawShape, samples: [], appearance: old.appearance)
            combined.setShape(shape)
            page.strokes.removeLast()
            page.strokes.remove(at: index)
            page.strokes.append(combined)
            return [old.id, newest.id, combined.id]
        }
        return nil
    }

    private func recordCompletedGesture() {
        guard let before = pendingHistoryBefore else { return }
        // The appended live stroke is indexed from touch-down; capture this
        // structural baseline before recognition/rejoining changes the array.
        let indexedBefore = page.strokes
        var changedIndexIDs: Set<UUID> = []
        if let liveStrokeID = page.strokes.last?.id { changedIndexIDs.insert(liveStrokeID) }
        pendingHistoryBefore = nil
        if tool == .drawShape, let index = page.strokes.indices.last {
            let samples = page.strokes[index].samples
            let recognized = ShapeRecognition.recognize(samples, pageWidth: pageFrame.width)
            let polygon = ShapeChains.contour(samples.map(\.point), pageWidth: pageFrame.width)
            let existingAnchors: [CGPoint] = page.strokes.dropLast().flatMap { stroke -> [CGPoint] in
                guard stroke.tool == .drawShape, let shape = stroke.shape,
                      shape.kind == .line || shape.kind == .polyline else { return [] }
                return [shape.start, shape.end]
            }
            let first = samples.first?.point
            let last = samples.last?.point
            let extent = SelectionGeometry.bounds(of: [page.strokes[index]])
            let nearStart: Bool
            if let first, let last, let extent, samples.count >= 8 {
                let distance = hypot((last.x - first.x) * pageFrame.width,
                                     (last.y - first.y) * pageFrame.height)
                let reach = max(extent.width * pageFrame.width,
                                extent.height * pageFrame.height)
                nearStart = distance < 10 && reach > 24
            } else { nearStart = false }
            if let polygon, recognized == nil || recognized?.kind == .polyline ||
                recognized?.kind == .line || recognized?.kind == .curve ||
                (recognized?.kind != .rectangle && polygon.vertices.count >= 6) {
                page.strokes[index].setShape(ShapeChains.snappingEndpoints(polygon,
                    to: existingAnchors, pageWidth: pageFrame.width))
                reportSnap(page.strokes[index].shape?.end)
            } else if nearStart, recognized == nil ||
                recognized?.kind == .line || recognized?.kind == .curve {
                // A narrow closed contour need not resemble a preset shape.
                // Keep its genuine points and an implicit closing edge.
                page.strokes[index].isClosedFragment = true
                page.strokes[index].wasPrecisionClipped = true
                reportSnap(first)
            } else if var recognized {
                if recognized.kind == .polyline {
                    let corners = ShapeChains.strongCorners(recognized.vertices,
                        pageWidth: pageFrame.width)
                    if corners.count >= 2 {
                        recognized.vertices = corners
                        recognized.start = corners[0]
                        recognized.end = corners[corners.count - 1]
                    }
                }
                page.strokes[index].setShape(ShapeChains.snappingEndpoints(recognized,
                    to: existingAnchors, pageWidth: pageFrame.width))
            }
            if let line = page.strokes[index].shape, line.kind == .line {
                // Apply the guide after shape classification, so an optional
                // contour/near-start branch cannot replace the snapped line.
                page.strokes[index].setShape(snappingRecognizedLine(line, touch: activePencil))
            }
            if penSettings.options(.shape).alignShapes {
                // A newly completed segment may join an already joined chain,
                // repeatedly, including the last edge closing a polygon.
                for _ in 0..<min(64, page.strokes.count) {
                    guard let joinedIDs = joinConnectedLines() else { break }
                    changedIndexIDs.formUnion(joinedIDs)
                }
            }
        }
        if tool == .highlighter, let index = page.strokes.indices.last,
           let shape = ShapeRecognition.recognize(page.strokes[index].samples,
                                                pageWidth: pageFrame.width),
           shape.kind == .line { page.strokes[index].setShape(shape) }
        let changedIndices = page.strokes.count == indexedBefore.count
            ? Set(indexedBefore.indices.suffix(1)) : nil
        synchronizeStrokeIndex(from: indexedBefore, changedIDs: changedIndexIDs,
                               changedIndices: changedIndices)
        // A connected Draw Shape chain is committed as ONE undo step from
        // the pre-gesture snapshot; unrelated ink remains independent.
        previewShape = nil
        let appendedIndex = page.strokes.indices.last
        let isSimpleAppend = tool != .eraser && page.strokes.count == before.count + 1 &&
            appendedIndex.map { changedIndexIDs == Set([page.strokes[$0].id]) } == true
        guard isSimpleAppend || before != page.strokes else { return }
        // Keep the pre-gesture cache intact until touchesEnded can rebake the
        // eraser's dirty region. A rejected partial rebake still fully rebuilds.
        // The live stroke already contains both smoothing passes. Its geometry
        // and the undo snapshot are identical at lift: no second pass, delayed
        // morph or transient white cache redraw after releasing the Pencil.
        let historyDelta: HistoryIndexDelta?
        if isSimpleAppend, let lastIndex = appendedIndex {
            historyDelta = HistoryIndexDelta(ids: changedIndexIDs, indices: nil,
                beforeIndices: [], afterIndices: [lastIndex], idOrderChanged: false)
        } else {
            historyDelta = nil
        }
        undoStack.append(HistoryEntry(before: before, after: page.strokes,
                                      delta: historyDelta))
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll() // A new stroke invalidates the redo branch.
        updateHistoryButtons()
        reconcileSelectionAfterHistory()
    }

    private var availableScrubSteps: Int {
        let room = max(0, bounds.height - safeAreaInsets.bottom - historyBar.frame.minY - 58)
        return min(scrubRedoMode ? redoStack.count : undoStack.count, Int(room / 46))
    }

    private func layoutUndoTimeline(animateSnap: Bool = false) {
        let steps = availableScrubSteps
        undoTimeline.steps = steps
        undoTimeline.selectedSteps = scrubCount
        let height = barHeight + CGFloat(steps) * 46
        let railTarget = CGRect(x: scrubRailFrame.minX + (scrubRedoMode ? 47 : 0),
                                y: scrubRailFrame.minY, width: 48, height: height)
        if historyBar.frame != railTarget && !restoringHistoryBar {
            UIView.animate(withDuration: 0.14, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.historyBar.frame = railTarget
                self.historyBar.layer.shadowPath = UIBezierPath(roundedRect: self.historyBar.bounds,
                    cornerRadius: 12).cgPath
            }
        }
        undoTimeline.frame = CGRect(x: 0, y: 0, width: 48, height: height)
        // The handle glides slightly within its square slot, never resting on
        // a separator. Crossing a slot animates smoothly to its new center.
        let nearest = CGFloat(scrubCount) * 46
        let offset = max(-5, min(5, scrubTravel - nearest))
        let target = CGRect(x: 7, y: 6 + nearest + offset,
                            width: 34, height: 34)
        if animateSnap {
            UIView.animate(withDuration: 0.16, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                (self.scrubRedoMode ? self.redoButton : self.undoButton).frame = target
            }
        } else { (scrubRedoMode ? redoButton : undoButton).frame = target }
    }

    /// Apply one stored history diff directly to the spatial/layer index. The
    /// before/after positions avoid rediscovering the changed span on undo/redo.
    private func applyHistoryTransition(from before: [InkStroke], to after: [InkStroke],
                                        entry: HistoryEntry, forward: Bool) {
        let sourceIndices = forward ? entry.changedBeforeIndices : entry.changedAfterIndices
        let targetIndices = forward ? entry.changedAfterIndices : entry.changedBeforeIndices
        page.strokes = after
        synchronizeStrokeIndex(from: before, changedIDs: entry.changedIDs,
            changedIndices: entry.changedIndices,
            historySourceIndices: sourceIndices,
            historyTargetIndices: targetIndices,
            historyOrderChanged: entry.idOrderChanged)
    }

    /// Scrub transitions may cross several history entries. Apply each entry's
    /// own diff so a multi-step scrub never has to rediscover one page-wide span.
    private func applyHistoryScrub(from previousStep: Int, to nextStep: Int,
                                   usingRedoStack: Bool, original: [InkStroke]) {
        guard previousStep != nextStep else { return }
        let entries = usingRedoStack ? redoStack : undoStack
        let direction = nextStep > previousStep ? 1 : -1
        var depth = previousStep
        while depth != nextStep {
            let nextDepth = depth + direction
            let historyStep = max(depth, nextDepth)
            let index = entries.count - historyStep
            guard entries.indices.contains(index) else {
                // A stale scrub depth has no trustworthy per-entry diff.
                page.strokes = original
                rebuildStrokeIndex()
                return
            }
            let entry = entries[index]
            let forward = usingRedoStack == (direction > 0)
            let target: [InkStroke]
            if nextDepth == 0 { target = original }
            else if usingRedoStack {
                target = entries[entries.count - nextDepth].after
            } else {
                target = entries[entries.count - nextDepth].before
            }
            applyHistoryTransition(from: page.strokes, to: target,
                                   entry: entry, forward: forward)
            depth = nextDepth
        }
    }

    private func historyChangedRegion(from previousStep: Int, to nextStep: Int,
                                      redo: Bool) -> CGRect {
        let first = min(previousStep, nextStep) + 1
        let last = max(previousStep, nextStep)
        guard first <= last else { return .null }
        let entries = redo ? redoStack : undoStack
        let localFrame = CGRect(origin: .zero, size: pageFrame.size)
        var region = CGRect.null
        var foundChange = false
        func include(_ stroke: InkStroke) -> Bool {
            let dirty = spatialBounds(for: stroke, referenceFrame: localFrame)
            guard !dirty.isNull, !dirty.isEmpty else { return false }
            region = region.isNull ? dirty : region.union(dirty)
            return true
        }
        for step in first...last {
            let index = entries.count - step
            guard entries.indices.contains(index) else { return .null }
            let entry = entries[index]
            // Only moved/inserted/removed/edited IDs are dirty. Stable order
            // keys preserve unchanged strokes' relative compositing order.
            for position in entry.changedBeforeIndices {
                guard entry.before.indices.contains(position),
                      include(entry.before[position]) else { return .null }
                foundChange = true
            }
            for position in entry.changedAfterIndices {
                guard entry.after.indices.contains(position),
                      include(entry.after[position]) else { return .null }
                foundChange = true
            }
        }
        return foundChange ? region : .null
    }

    @objc private func scrubUndo(_ gesture: HistoryScrubRecognizer) {
        switch gesture.state {
        case .began:
            restoringHistoryBar = false
            undoTimeline.alpha = 1
            historyBar.layer.removeAllAnimations()
            scrubRedoMode = gesture.view === redoButton
            guard activePencil == nil,
                  !(scrubRedoMode ? redoStack : undoStack).isEmpty else { return }
            closePopover()
            if inkLayerCount != page.strokes.count || inkLayerSize.width <= 0 ||
               inkLayerSize.height <= 0 || inkLayerScale <= 0 {
                // Repair a genuinely missing/stale raster once before preview.
                // A valid cache at another zoom is scaled, never rerasterized.
                rebuildInkLayers(rebuildIndex: false)
            }
            guard inkLayerCount == page.strokes.count, inkLayerSize.width > 0,
                  inkLayerSize.height > 0, inkLayerScale > 0 else {
                scrubOriginal = nil
                liveEditNeedsFullPage = true
                return
            }
            scrubOriginal = page.strokes
            liveEditRegion = .null
            liveEditNeedsFullPage = false
            scrubIsPencil = gesture.wasPressedByPencil
            scrubCount = 0
            scrubTravel = 0
            scrubRailFrame = historyBar.frame
            scrubUndoFrame = undoButton.frame
            scrubRedoFrame = redoButton.frame
            (scrubRedoMode ? undoButton : redoButton).isHidden = true
            clearSelection()
            (scrubRedoMode ? redoButton : undoButton).isScrubbing = true
            undoTimeline.isHidden = false
            layoutUndoTimeline()
            if scrubIsPencil, #available(iOS 17.5, *) { canvasFeedback.prepare() }
            else { legacyFeedback.prepare() }
            fallthrough
        case .changed:
            guard let original = scrubOriginal else { return }
            scrubTravel = min(CGFloat(availableScrubSteps) * 46,
                              max(0, gesture.translation(in: self).y))
            let count = min(availableScrubSteps, Int((scrubTravel / 46).rounded()))
            let previousCount = scrubCount
            scrubCount = count
            layoutUndoTimeline(animateSnap: count != previousCount)
            guard count != previousCount else { return }
            let nextPageRegion = historyChangedRegion(from: previousCount, to: count,
                                                      redo: scrubRedoMode)
            guard !nextPageRegion.isNull else {
                // A history entry without trustworthy geometry is not previewed
                // by silently falling back to a full-page render in the event loop.
                scrubCount = previousCount
                layoutUndoTimeline()
                return
            }
            let nextCanvasRegion = nextPageRegion.isNull ? CGRect.null :
                nextPageRegion.offsetBy(dx: pageFrame.minX, dy: pageFrame.minY)
            let previousLiveRegion = liveEditRegion
            applyHistoryScrub(from: previousCount, to: count,
                              usingRedoStack: scrubRedoMode, original: original)
            liveEditRegion = nextCanvasRegion
            // A reorder or unusable stroke bound can change compositing outside
            // a known dirty region; keep the preview correct via a full redraw.
            liveEditNeedsFullPage = nextPageRegion.isNull
            let repaint = previousLiveRegion.isNull ? nextCanvasRegion :
                (nextCanvasRegion.isNull ? previousLiveRegion :
                    previousLiveRegion.union(nextCanvasRegion))
            if !repaint.isNull { invalidateInk(repaint) }
            for step in stride(from: previousCount + (count > previousCount ? 1 : -1),
                               through: count, by: count > previousCount ? 1 : -1) where step > 0 {
                if scrubIsPencil, #available(iOS 17.5, *) {
                    canvasFeedback.alignmentOccurred(at: CGPoint(x: historyBar.frame.midX,
                        y: historyBar.frame.minY + CGFloat(step) * 46 + 23))
                    canvasFeedback.prepare()
                } else { legacyFeedback.selectionChanged(); legacyFeedback.prepare() }
            }
        case .ended, .cancelled, .failed:
            guard let original = scrubOriginal else { return }
            let steps = gesture.state == .ended ? scrubCount : 0
            let previousLiveRegion = liveEditRegion
            applyHistoryScrub(from: scrubCount, to: 0,
                              usingRedoStack: scrubRedoMode, original: original)
            scrubOriginal = nil
            liveEditRegion = .null
            scrubCount = 0
            scrubTravel = 0
            (scrubRedoMode ? redoButton : undoButton).isScrubbing = false
            undoButton.isHidden = false
            redoButton.isHidden = false
            restoringHistoryBar = true
            let targetRail = scrubRailFrame
            let targetUndo = scrubUndoFrame
            let targetRedo = scrubRedoFrame
            UIView.animate(withDuration: 0.27, delay: 0,
                           usingSpringWithDamping: 0.82, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.historyBar.frame = targetRail
                self.undoButton.frame = targetUndo
                self.redoButton.frame = targetRedo
                self.undoTimeline.alpha = 0
                self.historyBar.layer.shadowPath = UIBezierPath(
                    roundedRect: self.historyBar.bounds, cornerRadius: 12).cgPath
            } completion: { _ in
                guard self.restoringHistoryBar else { return }
                self.undoTimeline.isHidden = true
                self.undoTimeline.alpha = 1
                self.restoringHistoryBar = false
            }
            if steps > 0 {
                if scrubRedoMode { performRedo(steps: steps) }
                else { performUndo(steps: steps) }
            }
            if !previousLiveRegion.isNull { invalidateInk(previousLiveRegion) }
        default: break
        }
    }

    /// Clears and re-renders the current cached layers inside a local-page region.
    private func rebakeInkRegion(_ region: CGRect, previousStrokeCount: Int,
                                 regionInCachedCoordinates: Bool = false) -> Bool {
#if DEBUG
        let perfStart = CACurrentMediaTime()
        defer {
            record(&commitTimes, since: perfStart)
            updatePerfHUD()
        }
#endif
        let frame = pageFrame
        let rasterSize = inkLayerSize
        guard frame.width > 0, frame.height > 0,
              rasterSize.width > 0, rasterSize.height > 0, inkLayerScale > 0,
              inkLayerCount == previousStrokeCount else { return false }
        let cacheFrame = CGRect(origin: .zero, size: rasterSize)
        let currentLocalRegion = regionInCachedCoordinates
            ? scaleRect(region, from: rasterSize, to: frame.size) : region
        let cacheRegion = regionInCachedCoordinates
            ? region : scaleRect(region, from: frame.size, to: rasterSize)
        let clippedRegion = cacheRegion.intersection(cacheFrame)
        guard !clippedRegion.isNull, !clippedRegion.isEmpty else {
            inkLayerCount = page.strokes.count
            liveEditNeedsFullPage = false
            return true
        }

        let canvasRegion = currentLocalRegion.offsetBy(dx: frame.minX, dy: frame.minY)
        let candidateIDs = strokeIDs(near: canvasRegion)
        for layerIndex in 0...3 {
            let candidates = indexedStrokes(for: candidateIDs, inLayer: layerIndex)
            let intersecting = orderedLayerStrokes(candidates, layer: layerIndex).filter {
                spatialBounds(for: $0, referenceFrame: cacheFrame).intersects(clippedRegion)
            }
            let layerStrokeCount = layerBuckets[layerIndex].count
            let layer: CGLayer
            if let existing = inkLayers[layerIndex] {
                layer = existing
            } else if !intersecting.isEmpty, intersecting.count == layerStrokeCount,
                      let created = makeInkLayer(size: rasterSize, scale: inkLayerScale) {
                layer = created
            } else if !intersecting.isEmpty || layerStrokeCount > 0 {
                return false
            } else {
                continue
            }
            guard let bitmap = layer.context else { return false }
            bitmap.saveGState()
            bitmap.clip(to: clippedRegion)
            bitmap.clear(clippedRegion)
            prepareInkContext(bitmap)
            for stroke in intersecting {
                renderInk(stroke, in: bitmap, frame: cacheFrame, preview: false)
            }
            bitmap.restoreGState()
            inkLayers[layerIndex] = layer
        }

        inkLayerCount = page.strokes.count
        liveEditNeedsFullPage = false
        invalidateInk(currentLocalRegion.offsetBy(dx: frame.minX, dy: frame.minY))
        return true
    }

    private func scaleRect(_ rect: CGRect, from source: CGSize, to target: CGSize) -> CGRect {
        guard source.width > 0, source.height > 0 else { return .null }
        return CGRect(x: rect.minX * target.width / source.width,
                      y: rect.minY * target.height / source.height,
                      width: rect.width * target.width / source.width,
                      height: rect.height * target.height / source.height)
    }

    private func performUndo(steps: Int) {
        guard activePencil == nil, steps > 0, !undoStack.isEmpty else { return }
        clearSelection()
        let before = page.strokes
        let stepCount = min(steps, undoStack.count)
        let dirty = historyChangedRegion(from: 0, to: stepCount, redo: false)
        for _ in 0..<stepCount {
            let entry = undoStack.removeLast()
            applyHistoryTransition(from: page.strokes, to: entry.before,
                                   entry: entry, forward: false)
            redoStack.append(entry)
            if redoStack.count > 30 { redoStack.removeFirst() }
        }
        if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: before.count) {
            invalidateInkLayers()
            rebuildInkLayers(rebuildIndex: false)
        }
        updateHistoryButtons()
        updateHoverCursor()
    }

    @objc private func undoAction(_ sender: HistoryButton) {
        guard activePencil == nil, !undoStack.isEmpty else { return }
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        performUndo(steps: 1)
    }

    private func performRedo(steps: Int) {
        guard activePencil == nil, steps > 0, !redoStack.isEmpty else { return }
        clearSelection()
        let before = page.strokes
        let stepCount = min(steps, redoStack.count)
        let dirty = historyChangedRegion(from: 0, to: stepCount, redo: true)
        for _ in 0..<stepCount {
            let entry = redoStack.removeLast()
            applyHistoryTransition(from: page.strokes, to: entry.after,
                                   entry: entry, forward: true)
            undoStack.append(entry)
            if undoStack.count > 30 { undoStack.removeFirst() }
        }
        if dirty.isNull || !rebakeInkRegion(dirty, previousStrokeCount: before.count) {
            invalidateInkLayers()
            rebuildInkLayers(rebuildIndex: false)
        }
        updateHistoryButtons()
        updateHoverCursor()
    }

    @objc private func redoAction(_ sender: HistoryButton) {
        buttonFeedback(sender, wasPencil: sender.wasPressedByPencil)
        performRedo(steps: 1)
    }

    private func togglePencilTool() {
        // The system-wide "Off" choice must remain off. The two supported
        // switch actions have identical behavior with one drawing tool. No
        // color palette exists yet, so tool toggling is a safe fallback there.
        guard UIPencilInteraction.preferredTapAction != .ignore else { return }
        let currentlySelected = queuedTool?.tool ?? tool
        select(currentlySelected == .eraser ? lastNonEraserTool : .eraser,
               pencilGesture: true)
    }

    // MARK: - Lasso, whole-stroke selection and editing

    private var selectedStrokes: [InkStroke] {
        guard !selectedIDs.isEmpty else { return [] }
        if transformTouch != nil {
            return transformIndices.compactMap { index in
                guard page.strokes.indices.contains(index),
                      selectedIDs.contains(page.strokes[index].id) else { return nil }
                return page.strokes[index]
            }
        }
        return indexedStrokes(for: selectedIDs)
    }

    private func updateSelectionOverlay() {
        selectionOverlay.paper = pageFrame
        let clipTop = canvasRect.minY
        selectionOverlay.clipRect = pageFrame.intersection(CGRect(x: 0, y: clipTop,
            width: bounds.width, height: max(0, bounds.height - clipTop)))
        let selected = selectedStrokes
        let owners = Set(selected.compactMap(\.noteParent))
        // Note-owned point grips may move outside the sheet; keep those handles
        // visible on the paper while renderInk clips the actual form to its parent.
        if selectionDirectShape == nil && dropTargetNoteID == nil && dragSourceNoteID == nil,
           owners.count == 1, let id = owners.first,
           selected.allSatisfy({ $0.noteParent == id }),
           let note = currentStroke(withID: id), note.isNote, !note.noteCollapsed {
            let box = StickyNoteGeometry.rect(note)
            let clipped = CGRect(x: pageFrame.minX + box.minX * pageFrame.width,
                y: pageFrame.minY + box.minY * pageFrame.height,
                width: box.width * pageFrame.width, height: box.height * pageFrame.height)
            selectionOverlay.clipRect = selectionOverlay.clipRect.intersection(clipped)
        }
        selectionOverlay.transferHighlight = (dropTargetNoteID ?? dragSourceNoteID).flatMap { id in
            currentStroke(withID: id).flatMap { $0.isNote ? StickyNoteGeometry.rect($0) : nil }
        }
        selectionOverlay.inkColor = lassoColor
        selectionOverlay.closeWhileDrawing = lassoMode == .rectangle || closeLassoWhileDrawing
        selectionOverlay.directShape = selectionDirectShape != nil
        selectionOverlay.lasso = lassoPoints
        selectionOverlay.selectedPath = selectionPath
        if let id = selectionDirectShape, let stroke = currentStroke(withID: id) {
            selectionOverlay.shapeHandles = stroke.shape?.anchors() ??
                (stroke.wasPrecisionClipped ? clippedHandleIndices.compactMap {
                    stroke.samples.indices.contains($0) ? stroke.samples[$0].point : nil
                } : [])
        } else { selectionOverlay.shapeHandles = [] }
        selectionOverlay.resizeMode = selectionResize
        selectionOverlay.allowsRotation = !selected.contains(where: { $0.isNote })
        let visible = lassoPoints.count >= 2 || !selectedIDs.isEmpty
        let wasHidden = selectionOverlay.isHidden
        selectionOverlay.isHidden = !visible
        if visible && wasHidden {
            selectionOverlay.alpha = 0
            UIView.animate(withDuration: 0.12) { self.selectionOverlay.alpha = 1 }
        }
        layoutSelectionControls()
    }

    private func setSelectionBarVisible(_ visible: Bool) {
        guard selectionBarVisible != visible else { return }
        selectionBarVisible = visible
        selectionBar.layer.removeAllAnimations()
        if visible {
            selectionBar.alpha = 0
            selectionBar.isHidden = false
        }
        UIView.animate(withDuration: 0.10, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.selectionBar.alpha = visible ? 1 : 0
        } completion: { _ in
            if !self.selectionBarVisible { self.selectionBar.isHidden = true }
        }
    }

    private func layoutSelectionControls() {
        guard transformTouch == nil, !selectedIDs.isEmpty,
              let selected = SelectionGeometry.bounds(of: selectedStrokes) else {
            setSelectionBarVisible(false)
            return
        }
        let visible = pageFrame.intersection(canvasRect)
        // Direct point mode must still expose the switch to bounding-box resize.
        let noResize = selectionResize
        selectionBar.resizing = noResize
        selectionBar.allowsStrokeSettings = selectedStrokes.contains { eligibleForStrokeSettings($0) }
        selectionBar.allowsResize = !selectedStrokes.allSatisfy { $0.isNote && $0.noteCollapsed }
        let notes = selectedStrokes.filter(\.isNote)
        selectionBar.noteAction = notes.count == 1 ?
            (notes[0].noteCollapsed && !selectionResize ? .unfold :
                !notes[0].noteCollapsed ? .fold : nil) : nil
        selectionBar.allowsPointsMode = selectionDirectShape == nil &&
            selectedStrokes.count == 1 && editablePointShape(selectedStrokes[0])
        let width: CGFloat = selectionBar.preferredWidth
        guard !visible.isNull, visible.width >= width + 8, visible.height > 48 else {
            setSelectionBarVisible(false); return
        }
        // Anchor to the actual selected contour, not to the remote unselected
        // half of a long stroke that happens to belong to the same InkStroke.
        let pathBox: CGRect
        if let first = selectionPath.first {
            let xs = selectionPath.map(\.x), ys = selectionPath.map(\.y)
            let minX = xs.min() ?? first.x, maxX = xs.max() ?? first.x
            let minY = ys.min() ?? first.y, maxY = ys.max() ?? first.y
            pathBox = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        } else { pathBox = selected }
        let box = selectionOverlay.screen(pathBox)
        let x = min(max(visible.minX + 4, box.midX - width / 2), visible.maxX - width - 4)
        let vertical = selectionResize ? [box.maxY + 20, box.minY - 60] :
            [box.minY - 60, box.maxY + 20]
        let candidates = vertical.map { CGRect(x: x, y: $0, width: width, height: 40) }
        let handles = selectionResize ? selectionOverlay.resizeHandles() : []
        func clear(_ candidate: CGRect) -> Bool {
            guard candidate.minX >= visible.minX + 4,
                  candidate.maxX <= visible.maxX - 4,
                  candidate.minY >= visible.minY + 4,
                  candidate.maxY <= visible.maxY - 4 else { return false }
            if candidate.intersects(box.insetBy(dx: -5, dy: -5)) { return false }
            if candidate.intersects(floatingBar.frame.insetBy(dx: -6, dy: -6)) { return false }
            if openPopover != nil && candidate.intersects(popover.frame) { return false }
            if let rotationGrip = selectionOverlay.rotationHandle() {
                let padded: CGRect = candidate.insetBy(dx: -20, dy: -20)
                if padded.contains(rotationGrip) { return false }
            }
            let gripArea: CGRect = candidate.insetBy(dx: -16, dy: -16)
            return !handles.contains { gripArea.contains($0) }
        }
        var placement = candidates.first { clear($0) }
        if placement == nil { // Find a reachable place without covering any grip.
            var bestDistance = CGFloat.greatestFiniteMagnitude
            for ySample in stride(from: visible.minY + 4, through: visible.maxY - 44, by: 24) {
                for xSample in stride(from: visible.minX + 4,
                                      through: visible.maxX - width - 4, by: 24) {
                    let trial = CGRect(x: xSample, y: ySample, width: width, height: 40)
                    guard trial.maxY <= box.minY - 8 || trial.minY >= box.maxY + 8,
                          clear(trial) else { continue }
                    let distance = hypot(trial.midX - box.midX, trial.midY - box.midY)
                    if distance < bestDistance { bestDistance = distance; placement = trial }
                }
            }
        }
        guard let placement else { setSelectionBarVisible(false); return }
        selectionBar.frame = placement
        selectionBar.setColors(selectedStrokes.map { $0.appearance.color })
        setSelectionBarVisible(true)
    }

    private func reconcileSelectionAfterHistory() {
        guard !selectedIDs.isEmpty else { return }
        selectedIDs = Set(selectedIDs.filter { indexedStrokesByID[$0] != nil })
        if selectedIDs.isEmpty { clearSelection() }
        else { updateSelectionOverlay() }
    }

    private func clearSelection() {
        // Fade a snapshot of the old contour/handles; the real overlay can
        // immediately stop intercepting and be cleared for the next selection.
        if !selectionOverlay.isHidden,
           let fading = selectionOverlay.snapshotView(afterScreenUpdates: false) {
            fading.frame = selectionOverlay.frame
            fading.isUserInteractionEnabled = false
            insertSubview(fading, aboveSubview: selectionOverlay)
            UIView.animate(withDuration: 0.12, animations: {
                fading.alpha = 0
            }, completion: { _ in fading.removeFromSuperview() })
        }
        selectedIDs.removeAll()
        dropTargetNoteID = nil
        dragSourceNoteID = nil
        selectionPath.removeAll()
        lassoPoints.removeAll()
        selectionDirectShape = nil
        clippedHandleIndices = []
        selectionResize = false
        pasteMenuInteraction.dismissMenu()
        selectionMenuRequested = false
        pasteMenuVisible = false
        updateSelectionOverlay()
    }

    private func selectSingleStroke(_ id: UUID) {
        selectedIDs = [id]
        selectionResize = false
        let stroke = currentStroke(withID: id)
        selectionDirectShape = stroke?.isNote == true ? nil :
            stroke?.tool != .tape && (stroke?.shape != nil || stroke?.wasPrecisionClipped == true ||
            stroke?.isClosedFragment == true) ? id : nil
        if let stroke, stroke.wasPrecisionClipped && stroke.shape == nil {
            clippedHandleIndices = SelectionGeometry.editableIndices(of: stroke)
        } else { clippedHandleIndices = [] }
        if let stroke, stroke.isNote {
            let box = StickyNoteGeometry.rect(stroke)
            selectionPath = [CGPoint(x: box.minX, y: box.minY),
                             CGPoint(x: box.maxX, y: box.minY),
                             CGPoint(x: box.maxX, y: box.maxY),
                             CGPoint(x: box.minX, y: box.maxY)]
        } else if let shape = stroke?.shape {
            selectionPath = shape.points()
        } else if let stroke, stroke.wasPrecisionClipped {
            selectionPath = stroke.samples.map(\.point)
        } else if let stroke, let box = SelectionGeometry.bounds(of: [stroke]) {
            // A tiny dot or vertical line still needs a visible, movable
            // selection; otherwise its Bar appears with no selected outline.
            let pad = 7 / max(1, pageFrame.width)
            let x0 = box.minX - pad, x1 = box.maxX + pad
            let yPad = pad / InkGeometry.pageAspect
            let y0 = box.minY - yPad, y1 = box.maxY + yPad
            selectionPath = [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0),
                             CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1)]
        } else {
            selectionPath = []
        }
        lassoPoints.removeAll()
        updateSelectionOverlay()
    }

    private func tappableNoteGeometry(_ stroke: InkStroke) -> Bool {
        stroke.noteParent != nil && !stroke.isNote && stroke.shape != nil
    }

    private func note(at point: CGPoint) -> InkStroke? {
        page.strokes.last { $0.isNote && StickyNoteGeometry.contains(point, note: $0) }
    }

    private func toggleNote(_ id: UUID) {
        guard let index = pageIndex(of: id), page.strokes[index].isNote else { return }
        let before = page.strokes
        page.strokes[index] = StickyNoteGeometry.toggle(page.strokes[index])
        clearSelection()
        commitSelectionMutation(before)
    }

    private func tapeIndex(at point: CGPoint) -> Int? {
        let frame = pageFrame
        let screen = CGPoint(x: frame.minX + point.x * frame.width,
                             y: frame.minY + point.y * frame.height)
        for index in page.strokes.indices.reversed() {
            let stroke = page.strokes[index]
            guard stroke.tool == .tape, !stroke.samples.isEmpty else { continue }
            let step = max(1, stroke.samples.count / 700)
            var indices = Array(stride(from: 0, to: stroke.samples.count, by: step))
            if let last = stroke.samples.indices.last, indices.last != last { indices.append(last) }
            var positions: [CGPoint] = indices.map { i in
                let sample = stroke.samples[i]
                return CGPoint(x: frame.minX + CGFloat(sample.x) * frame.width,
                               y: frame.minY + CGFloat(sample.y) * frame.height)
            }
            if stroke.appearance.straightTape && positions.count > 4 {
                let count = min(9, positions.count - 1)
                let tail = positions.suffix(count)
                positions[positions.count - 1] = CGPoint(
                    x: tail.reduce(0) { $0 + $1.x } / CGFloat(count),
                    y: tail.reduce(0) { $0 + $1.y } / CGFloat(count))
            }
            if stroke.appearance.straightTape && positions.count > 1 {
                positions = [positions[0], positions[positions.count - 1]]
            }
            let rolls: [CGFloat]
            if stroke.appearance.straightTape && positions.count > 1 {
                let a = positions[0], b = positions[1]
                let angle = atan2(b.y - a.y, b.x - a.x)
                rolls = [angle, angle]
            } else {
                rolls = TapeNib.stabilizedRolls(indices.map { i in
                    stroke.appearance.reactToRotation ? -CGFloat(stroke.samples[i].roll) : 0
                })
            }
            let height = max(8, CGFloat(stroke.appearance.widthMM / 148) * frame.width)
            let painted = TapeNib.sweptPath(points: positions, height: height, rolls: rolls)
            if painted.contains(screen, using: .winding, transform: .identity) { return index }
        }
        return nil
    }

    private func toggleTape(at point: CGPoint, pencil: Bool = false) -> Bool {
        // Pencil may toggle only in Lasso, but a finger can reveal a tape in
        // ANY tool. Hit the painted oval, not only its narrow centerline.
        if pencil && (tool != .lasso || !extraLassoFilters[2]) { return false }
        guard let index = tapeIndex(at: point) else { return false }
        page.strokes[index].appearance.tapeRevealed.toggle()
        let updatedTape = page.strokes[index]
        refreshStrokeIndex(for: [updatedTape.id], using: [updatedTape])
        let location = CGPoint(x: pageFrame.minX + point.x * pageFrame.width,
                               y: pageFrame.minY + point.y * pageFrame.height)
        if !pencil {
            if #available(iOS 17.5, *) {
                selectionFeedback.selectionChanged(at: location)
                selectionFeedback.prepare()
            } else { legacyFeedback.selectionChanged(); legacyFeedback.prepare() }
        }
        let dirty = dirtyRect(for: page.strokes[index], frame: pageFrame)
        invalidateInkLayers()
        rebuildInkLayers(rebuildIndex: false)
        invalidateInk(dirty)
        return true
    }

    private func finishLasso(at point: CGPoint) {
        let end = normalized(point)
        let first = lassoPoints.first ?? end
        if hypot((end.x - first.x) * pageFrame.width,
                 (end.y - first.y) * pageFrame.height) < 10 &&
            (lassoPoints.count < 4 || lassoMode == .rectangle) {
            let sourceNote = note(at: end)
            let insideInk = sourceNote.flatMap { note in
                SelectionGeometry.hit(end, strokes: page.strokes.filter {
                    $0.noteParent == note.id && tappableNoteGeometry($0) &&
                        filtered($0, lasso: true)
                }, radius: 10 / max(1, pageFrame.width), includePen: true)
            }
            if insideInk == nil && toggleTape(at: end, pencil: true) { return }
            let hit = insideInk ?? sourceNote?.id ?? SelectionGeometry.hitShape(end,
                strokes: page.strokes.filter { $0.noteParent == nil },
                radius: 10 / max(1, pageFrame.width))
            if let hit, let stroke = page.strokes.first(where: { $0.id == hit }),
               (stroke.isNote || filtered(stroke, lasso: true)) {
                if stroke.isNote && stroke.noteCollapsed { toggleNote(hit) }
                else {
                    selectSingleStroke(hit)
                    if stroke.isNote { performSelectionAction(.resize, feedback: false) }
                }
            } else if selectionContains(end) {
                return // An empty area inside the existing lasso is still selected.
            } else { clearSelection() }
            return
        }
        if lassoMode == .rectangle {
            lassoPoints = [first, CGPoint(x: end.x, y: first.y), end,
                           CGPoint(x: first.x, y: end.y)]
        }
        let polygon = lassoPoints
        if polygon.count >= 4 {
            let xs = polygon.map(\.x), ys = polygon.map(\.y)
            let width = ((xs.max() ?? 0) - (xs.min() ?? 0)) * pageFrame.width
            let height = ((ys.max() ?? 0) - (ys.min() ?? 0)) * pageFrame.height
            // Tiny accidental loops are neither persistent lasso dots nor a
            // new single-shape selection; a deliberate tap is handled above.
            if width < 4 || height < 4 || width * height < 24 {
                let center = CGPoint(x: (xs.min()! + xs.max()!) / 2,
                                     y: (ys.min()! + ys.max()!) / 2)
                lassoPoints = [center]
                finishLasso(at: CGPoint(x: pageFrame.minX + center.x * pageFrame.width,
                                       y: pageFrame.minY + center.y * pageFrame.height))
                return
            }
        }
        let source = note(at: first).flatMap { $0.noteCollapsed ? nil : $0.id }
        let internalInk = source.map { id in page.strokes.filter { $0.noteParent == id } } ?? []
        // Crossing the note edge selects the note and paper, not its ink.
        let staysInside = source.flatMap { id in
            page.strokes.first(where: { $0.id == id })
        }.map { note in polygon.allSatisfy { StickyNoteGeometry.contains($0, note: note) } } ?? false
        let internalIDs = staysInside ? SelectionGeometry.selectedIDs(in: internalInk,
            polygon: polygon, mode: lassoMode, includePen: true) : []
        let paperStrokes = page.strokes.filter { $0.noteParent == nil && filtered($0, lasso: true) }
        var ids = internalIDs.isEmpty ? SelectionGeometry.selectedIDs(in: paperStrokes,
            polygon: polygon, mode: lassoMode, includePen: true) : internalIDs
        // An empty contour started inside a note selects that sheet, even
        // when the contour is too small to surround its center.
        if internalIDs.isEmpty, let source,
           let note = page.strokes.first(where: { $0.id == source }),
           filtered(note, lasso: true) { ids.insert(source) }
        if ids.isEmpty { clearSelection(); return }
        selectedIDs = ids
        selectionDirectShape = nil
        clippedHandleIndices = []
        selectionResize = false
        selectionPath = polygon // the closing edge is drawn by SelectionOverlay
        lassoPoints.removeAll()
        updateSelectionOverlay()
    }

    private func selectionContains(_ point: CGPoint) -> Bool {
        guard !selectedIDs.isEmpty else { return false }
        let inside = selectionPath.count >= 3 &&
            SelectionGeometry.contains(point, polygon: selectionPath)
        if selectionResize { return inside }
        if selectionDirectShape == nil { return inside }
        let onInk = SelectionGeometry.hit(point, strokes: selectedStrokes,
            radius: 10 / max(1, pageFrame.width), includePen: true) != nil
        let filled = selectedStrokes.contains { $0.appearance.fillOpacity >= 0.1 &&
            InkGeometry.isClosedContour($0) }
        return inside && (onInk || filled)
    }

    private func startSelectionTransform(_ touch: UITouch, at screenPoint: CGPoint) -> Bool {
        guard activePencil == nil || activePencil === touch,
              transformTouch == nil, fingers.isEmpty, !selectedIDs.isEmpty else { return false }
        let selected = selectedStrokes
        guard let bounds = SelectionGeometry.bounds(of: selected) else { return false }
        var directHandles: [CGPoint] = []
        if let id = selectionDirectShape,
           let stroke = currentStroke(withID: id) {
            let anchors: [CGPoint]
            if let shape = stroke.shape {
                anchors = shape.anchors()
            } else if stroke.wasPrecisionClipped {
                anchors = clippedHandleIndices.compactMap { index -> CGPoint? in
                    guard stroke.samples.indices.contains(index) else { return nil }
                    return stroke.samples[index].point
                }
            } else {
                anchors = []
            }
            directHandles = anchors.map { anchor in selectionOverlay.screen(anchor) }
        }
        let handles = selectionResize ? selectionOverlay.resizeHandles() : directHandles
        let visibleHandles = selectionResize ? selectionOverlay.visibleResizeHandleIndices() :
            Array(handles.indices)
        let reach: CGFloat = touch.type == .pencil ? 17 : 22
        transformHandle = visibleHandles.min { lhs, rhs in
            hypot(handles[lhs].x - screenPoint.x, handles[lhs].y - screenPoint.y) <
                hypot(handles[rhs].x - screenPoint.x, handles[rhs].y - screenPoint.y)
        }
        if let handle = transformHandle,
           hypot(handles[handle].x - screenPoint.x, handles[handle].y - screenPoint.y) > reach {
            transformHandle = nil
        }
        let rotate = selected.contains(where: { $0.isNote }) ? nil :
            selectionOverlay.rotationHandle()
        guard canvasRect.contains(screenPoint) || transformHandle != nil ||
              (rotate.map { hypot($0.x - screenPoint.x, $0.y - screenPoint.y) < 25 } ?? false)
        else { return false }
        transformRotation = rotate.map {
            hypot($0.x - screenPoint.x, $0.y - screenPoint.y) < 25
        } ?? false
        let point = normalized(screenPoint)
        let insidePath = selectionPath.count >= 3 &&
            SelectionGeometry.contains(point, polygon: selectionPath)
        let onSelectedInk = SelectionGeometry.hit(point, strokes: selected,
            radius: 9 / max(1, pageFrame.width), includePen: true) != nil
        // A finger may grab near a grip even when the center of its contact
        // lies just outside the paper. Pencil retains the exact page hit rule.
        guard containsPage(screenPoint) || transformHandle != nil || transformRotation else { return false }
        // The rest of a partially selected long stroke is NOT a drag handle.
        // An outline without fill has no draggable interior. A lasso region
        // remains draggable, but a directly selected shape is hit only on
        // its real ink or a grip unless it was explicitly filled.
        let filledShape = selected.contains { $0.appearance.fillOpacity >= 0.1 &&
            InkGeometry.isClosedContour($0) }
        let canDragInside = selectionResize || selectionDirectShape == nil || filledShape
        let directInkDrag = selectionDirectShape != nil && onSelectedInk
        guard transformHandle != nil || transformRotation ||
              (canDragInside && insidePath) || (onSelectedInk && insidePath) || directInkDrag else {
            return false
        }
        clearSelectionBaseCache()
        transformTouch = touch
        transformStart = normalized(screenPoint)
        transformBefore = page.strokes
        var transformIDs = selectedIDs
        for id in selectedIDs {
            transformIDs.formUnion(strokeChildrenByNote[id] ?? [])
        }
        transformIndices = transformIDs.compactMap { pageIndex(of: $0) }.sorted()
        transformInkIDs = Set(transformIndices.map { transformBefore[$0].id })
        transformBounds = bounds
        transformPathSnapshot = selectionPath
        guard prepareSelectionBaseCache() else {
            // Do not enter a drag whose every frame would need a full-page
            // fallback; leave the selection intact and let the touch pan.
            clearSelectionBaseCache()
            transformTouch = nil
            transformBefore.removeAll(keepingCapacity: true)
            transformHandle = nil
            transformRotation = false
            return false
        }
        lastRotationSnap = nil
        closingFragment = false
        mergingFragment = nil
        lastSnapAnchor = nil
        lastFeedbackSnapAnchor = nil
        barrelRotationActive = false
        lastPencilRoll = nil
        accumulatedRoll = 0
        if touch.type == .pencil, #available(iOS 17.5, *) {
            lastPencilRoll = touch.rollAngle
        }
        UIView.transition(with: selectionOverlay, duration: 0.12,
                          options: [.transitionCrossDissolve, .allowAnimatedContent]) {
            self.selectionOverlay.manipulating = true
            self.selectionOverlay.activeHandle = self.transformRotation ? -1 : self.transformHandle
        }
        setSelectionBarVisible(false)
        if !liveEditRegion.isNull { invalidateInk(liveEditRegion) }
        return true
    }

    // Shared endpoint hysteresis for shape grips and held-stroke previews.
    private func latchedSnap(to point: CGPoint, radius: CGFloat) -> CGPoint? {
        guard let anchor = lastSnapAnchor else { return nil }
        let dx: CGFloat = (point.x - anchor.x) * pageFrame.width
        let dy: CGFloat = (point.y - anchor.y) * pageFrame.height
        return hypot(dx, dy) < radius ? anchor : nil
    }

    // Move the shape-edit branch out of the old ~100-line map closure so its
    // geometry and Pencil feedback are type-checked separately.
    private func movedShapeHandle(_ original: InkStroke, shape originalShape: InkShape,
                                  handle: Int, toward point: CGPoint,
                                  touch: UITouch) -> InkStroke {
        var shape = originalShape
        let canSnap = original.tool == .drawShape
        let locked: CGPoint? = canSnap ? latchedSnap(to: point, radius: 22) : nil
        let snapped = canSnap ? (locked ?? nearestShapeAnchor(to: point,
            excludingCurrent: false, excludingIDs: selectedIDs, family: .shape)) : nil
        reportSnap(snapped, tip: point)
        var target = snapped ?? point
        switch shape.kind {
        case .line:
            let fixed = handle == 0 ? shape.end : shape.start
            // Existing endpoint anchors win; otherwise restore the shared
            // 45-degree snap used by live and held line previews.
            if canSnap && snapped == nil {
                target = snappedLineEnd(from: fixed, toward: target, touch: touch)
            } else if snapped != nil { angleSnapDirection = nil }
            if handle == 0 { shape.start = target } else { shape.end = target }
        case .curve:
            if handle == 0 { shape.start = target }
            else if handle == 1 { shape.middle = target }
            else { shape.end = target }
        case .circle:
            let r = hypot(shape.end.x - shape.start.x,
                          (shape.end.y - shape.start.y) * InkGeometry.pageAspect)
            let horizontal = handle < 2
            let newRadius = max(0.002, abs(horizontal ? target.x - shape.start.x :
                                          (target.y - shape.start.y) * InkGeometry.pageAspect))
            // Four independent stretch handles turn a non-circular result
            // into an ellipse instead of silently changing all four sides.
            if abs(newRadius - r) > 0.002 {
                shape.kind = .ellipse
                shape.end = CGPoint(x: shape.start.x + (horizontal ? newRadius : r),
                    y: shape.start.y + (horizontal ? r : newRadius) / InkGeometry.pageAspect)
            }
        case .ellipse:
            if handle < 2 { shape.end.x = shape.start.x + max(0.002, abs(target.x - shape.start.x)) }
            else { shape.end.y = shape.start.y + max(0.002, abs(target.y - shape.start.y)) }
        case .rectangle:
            if shape.corners.count == 4 {
                let opposite = shape.corners[(handle + 2) % 4]
                // Construct the parallelogram on the original local
                // axes so the dragged corner remains EXACTLY under the tip.
                let originalU = CGPoint(x: shape.corners[1].x - shape.corners[0].x,
                                        y: shape.corners[1].y - shape.corners[0].y)
                let length = max(0.00001, hypot(originalU.x, originalU.y * InkGeometry.pageAspect))
                let ux = originalU.x / length
                let uy = originalU.y * InkGeometry.pageAspect / length
                let diagonal = CGPoint(x: target.x - opposite.x,
                    y: (target.y - opposite.y) * InkGeometry.pageAspect)
                let u = diagonal.x * ux + diagonal.y * uy
                let v = diagonal.x * -uy + diagonal.y * ux
                let alongU = CGPoint(x: ux * u, y: uy * u / InkGeometry.pageAspect)
                let alongV = CGPoint(x: -uy * v, y: ux * v / InkGeometry.pageAspect)
                shape.corners[handle] = target
                shape.corners[(handle + 2) % 4] = opposite
                let next = handle.isMultiple(of: 2) ? alongV : alongU
                let previous = handle.isMultiple(of: 2) ? alongU : alongV
                shape.corners[(handle + 1) % 4] = CGPoint(x: opposite.x + next.x,
                                                            y: opposite.y + next.y)
                shape.corners[(handle + 3) % 4] = CGPoint(x: opposite.x + previous.x,
                                                            y: opposite.y + previous.y)
                shape.start = opposite; shape.end = target
            }
        case .polyline:
            if shape.vertices.indices.contains(handle) {
                let last = shape.vertices.count - 1
                if handle == 0 || handle == last, shape.vertices.count >= 3 {
                    let other = shape.vertices[handle == 0 ? last : 0]
                    let distance = hypot((target.x - other.x) * pageFrame.width,
                                         (target.y - other.y) * pageFrame.height)
                    if distance < 19 { target = other; reportSnap(other) }
                }
                shape.vertices[handle] = target
                shape.start = shape.vertices.first ?? target
                shape.end = shape.vertices.last ?? target
            }
        }
        // Note-owned anchors intentionally may leave the sheet; the parent
        // relation stays intact and renderInk clips the geometry to the note.
        var edited = original
        edited.setShape(shape)
        return edited
    }

    private func updateSelectionTransform(_ touch: UITouch) {
        guard touch === transformTouch else { return }
        let selected = selectedStrokes
        let point = normalized(touch.location(in: self))
        let delta = CGPoint(x: point.x - transformStart.x, y: point.y - transformStart.y)
        let frame = transformPathSnapshot
        let center = frame.count == 4 ? CGPoint(
            x: (frame[0].x + frame[2].x) / 2,
            y: (frame[0].y + frame[2].y) / 2) :
            CGPoint(x: transformBounds.midX, y: transformBounds.midY)
        var angle: CGFloat = 0
        var rotate = transformRotation
        if touch.type == .pencil, pencilRotationEnabled,
           !selected.contains(where: { $0.isNote }), transformHandle == nil,
           !transformRotation, let previous = lastPencilRoll, #available(iOS 17.5, *) {
            let now = touch.rollAngle
            accumulatedRoll += atan2(sin(now - previous), cos(now - previous))
            lastPencilRoll = now
            if !barrelRotationActive && abs(accumulatedRoll) >= .pi / 2 {
                barrelRotationActive = true // A deliberate 90° roll arms rotation.
                canvasFeedback.alignmentOccurred(at: touch.location(in: self))
            }
            if barrelRotationActive {
                // Start continuously past 90°; do not rotate or convert shapes
                // while the barrel is still inside the initial dead zone.
                let beyond = max(0, abs(accumulatedRoll) - .pi / 2)
                rotate = beyond > 0.001
                angle = accumulatedRoll < 0 ? beyond : -beyond
            }
        }
        if transformRotation && !barrelRotationActive {
            let physical = InkGeometry.pageAspect
            let before = atan2((transformStart.y - center.y) * physical,
                               transformStart.x - center.x)
            let now = atan2((point.y - center.y) * physical, point.x - center.x)
            angle = now - before
        }
        if rotate && (selectionResize || barrelRotationActive) {
            let step = CGFloat.pi / 4
            let reference = selected.first.flatMap {
                originalTransformStroke(withID: $0.id)
            }?.shape?.corners
            let axes = reference?.count == 4 ? (reference ?? frame) : frame
            let base = axes.count == 4 ? atan2(
                (axes[1].y - axes[0].y) * InkGeometry.pageAspect,
                axes[1].x - axes[0].x) : 0
            let sector = Int(((base + angle) / step).rounded())
            let nearest = CGFloat(sector) * step - base
            // The first 90° only arms the barrel. Do not magnetize the
            // starting angle; afterward every absolute 45° sector is equal.
            if (!barrelRotationActive || abs(accumulatedRoll) > .pi / 2 + 0.18) &&
               abs(angle - nearest) < 0.12 {
                angle = nearest
                if lastRotationSnap != sector {
                    lastRotationSnap = sector
                    let now = CACurrentMediaTime()
                    if now - lastSelectionSnapTime > 0.32 {
                        lastSelectionSnapTime = now
                        if touch.type == .pencil, #available(iOS 17.5, *) {
                            canvasFeedback.alignmentOccurred(at: touch.location(in: self))
                            canvasFeedback.prepare()
                        } else { legacyFeedback.selectionChanged() }
                    }
                }
            } else { lastRotationSnap = nil }
        }
        // Resize in the frame's LOCAL axes, even after it was rotated.
        var scaleX: CGFloat = 1, scaleY: CGFloat = 1
        var loU: CGFloat = 0, loV: CGFloat = 0
        var hiU: CGFloat = 1, hiV: CGFloat = 1
        var origin = CGPoint.zero, unitU = CGPoint(x: 1, y: 0), unitV = CGPoint(x: 0, y: 1)
        if selectionResize, let handle = transformHandle, frame.count == 4, !rotate {
            let aspect = InkGeometry.pageAspect
            origin = CGPoint(x: frame[0].x, y: frame[0].y * aspect)
            let u = CGPoint(x: frame[1].x - frame[0].x,
                            y: (frame[1].y - frame[0].y) * aspect)
            let v = CGPoint(x: frame[3].x - frame[0].x,
                            y: (frame[3].y - frame[0].y) * aspect)
            let width = max(0.0001, hypot(u.x, u.y))
            let height = max(0.0001, hypot(v.x, v.y))
            unitU = CGPoint(x: u.x / width, y: u.y / width)
            unitV = CGPoint(x: v.x / height, y: v.y / height)
            let movedU = delta.x * unitU.x + delta.y * aspect * unitU.y
            let movedV = delta.x * unitV.x + delta.y * aspect * unitV.y
            loU = 0; hiU = width; loV = 0; hiV = height
            // Side handles 6/7 edit local U; 4/5 edit local V. These axes
            // come from the rotated selection frame, not the page's x/y axes.
            switch handle {
            case 0, 3, 6: loU = movedU
            case 1, 2, 7: hiU = width + movedU
            default: break
            }
            switch handle {
            case 0, 1, 4: loV = movedV
            case 2, 3, 5: hiV = height + movedV
            default: break
            }
            if handle < 4 { // Corners keep aspect ratio about their opposite corner.
                let ux = (hiU - loU) / width
                let vy = (hiV - loV) / height
                // Project the finger delta onto the diagonal. Switching
                // dominant axes mid-drag produces a visible size jump.
                let ratio = max(0.04, (ux * width * width + vy * height * height) /
                    (width * width + height * height))
                if [0, 3].contains(handle) { loU = width * (1 - ratio) }
                else { hiU = width * ratio }
                if [0, 1].contains(handle) { loV = height * (1 - ratio) }
                else { hiV = height * ratio }
            } // Mid-edge grips only stretch the touched axis.
            scaleX = (hiU - loU) / width
            scaleY = (hiV - loV) / height
        }
        func apply(_ p: CGPoint) -> CGPoint {
            if selectionResize && transformHandle != nil && frame.count == 4 && !rotate {
                let aspect = InkGeometry.pageAspect
                let px = p.x - origin.x, py = p.y * aspect - origin.y
                let u = px * unitU.x + py * unitU.y
                let v = px * unitV.x + py * unitV.y
                let newU = loU + u * scaleX, newV = loV + v * scaleY
                return CGPoint(x: origin.x + unitU.x * newU + unitV.x * newV,
                               y: (origin.y + unitU.y * newU + unitV.y * newV) / aspect)
            }
            let moved = CGPoint(x: p.x + (transformRotation ? 0 : delta.x),
                                y: p.y + (transformRotation ? 0 : delta.y))
            if !rotate { return moved }
            let ox = p.x - center.x
            let oy = (p.y - center.y) * InkGeometry.pageAspect
            let translationX: CGFloat = transformRotation ? 0 : delta.x
            let translationY: CGFloat = transformRotation ? 0 : delta.y
            let rotatedX: CGFloat = ox * cos(angle) - oy * sin(angle)
            let rotatedY: CGFloat = ox * sin(angle) + oy * cos(angle)
            let x: CGFloat = center.x + translationX + rotatedX
            let y: CGFloat = center.y + translationY + rotatedY / InkGeometry.pageAspect
            return CGPoint(x: x, y: y)
        }
        let directHandle = !selectionResize && transformHandle != nil && selectionDirectShape != nil
        var closingTarget: CGPoint?
        mergingFragment = nil
        if directHandle, let handle = transformHandle, let id = selectionDirectShape,
           let source = originalTransformStroke(withID: id),
           source.wasShapeFragment && !source.isClosedFragment && source.samples.count >= 4,
           clippedHandleIndices.indices.contains(handle) {
            let vertex = clippedHandleIndices[handle]
            if vertex == 0 || vertex == source.samples.count - 1 {
                let other = source.samples[vertex == 0 ? source.samples.count - 1 : 0].point
                let snapRadius: CGFloat = closingFragment ? 25 : 15
                if hypot((point.x - other.x) * pageFrame.width,
                         (point.y - other.y) * pageFrame.height) < snapRadius {
                    closingTarget = other
                } else {
                    // A nearby erased contour may contribute either endpoint.
                    // Query its spatial cells instead of scanning the whole page
                    // on every direct-handle move.
                    let reach: CGFloat = lastSnapAnchor == nil ? 15 : 25
                    let frame = pageFrame
                    let center = CGPoint(x: frame.minX + point.x * frame.width,
                                         y: frame.minY + point.y * frame.height)
                    let nearby = strokeIDs(near: CGRect(x: center.x - reach,
                        y: center.y - reach, width: 2 * reach, height: 2 * reach),
                        includingAlways: false)
                    for candidate in indexedStrokes(for: nearby)
                        where candidate.id != id && candidate.wasShapeFragment &&
                              !candidate.isClosedFragment {
                        for end in [0, candidate.samples.count - 1]
                            where candidate.samples.indices.contains(end) {
                            let anchor = candidate.samples[end].point
                            if hypot((point.x - anchor.x) * frame.width,
                                     (point.y - anchor.y) * frame.height) < reach {
                                closingTarget = anchor
                                mergingFragment = (candidate.id, end)
                                break
                            }
                        }
                        if closingTarget != nil { break }
                    }
                }
            }
        }
        closingFragment = closingTarget != nil && mergingFragment == nil
        // Do not clear the shape's latched anchor before its 20pt hysteresis
        // check below. Only fragment endpoints use this separate snap path.
        if directHandle, let id = selectionDirectShape,
           originalTransformStroke(withID: id)?.wasShapeFragment == true {
            reportSnap(closingTarget, tip: point)
        }
        func updatedStroke(_ original: InkStroke) -> InkStroke {
            guard selectedIDs.contains(original.id) ||
                (original.noteParent.map { selectedIDs.contains($0) } ?? false) else {
                return original
            }
            // Stretching the note changes only its sheet. Its children retain
            // their original coordinates relative to the note's top left.
            if let parentID = original.noteParent, selectionResize,
               transformHandle != nil, !rotate, selectedIDs.contains(parentID),
               let oldNote = originalTransformStroke(withID: parentID) {
                let old = StickyNoteGeometry.rect(oldNote).origin
                let resizedNote = SelectionGeometry.transformed(oldNote, by: apply,
                    keepShape: true)
                let moved = StickyNoteGeometry.rect(resizedNote).origin
                return SelectionGeometry.translated(original,
                    dx: moved.x - old.x, dy: moved.y - old.y)
            }
            if directHandle, original.wasPrecisionClipped, original.shape == nil,
               let handle = transformHandle {
                guard clippedHandleIndices.indices.contains(handle),
                      original.samples.indices.contains(clippedHandleIndices[handle]) else { return original }
                var edited = original
                let destination = closingTarget ?? point
                edited.samples[clippedHandleIndices[handle]].x = Double(destination.x)
                edited.samples[clippedHandleIndices[handle]].y = Double(destination.y)
                return edited
            }
            if directHandle, let shape = original.shape, let handle = transformHandle {
                return movedShapeHandle(original, shape: shape, handle: handle,
                                        toward: point, touch: touch)
            }
            let keepShape: Bool
            if let shape = original.shape {
                if rotate { keepShape = shape.kind != .ellipse }
                else if selectionResize && transformHandle != nil && shape.kind == .circle {
                    keepShape = abs(scaleX - scaleY) < 0.001
                } else { keepShape = true }
            } else { keepShape = false }
            var transformed = SelectionGeometry.transformed(original, by: apply,
                keepShape: keepShape)
            if selectionResize, let handle = transformHandle, handle < 4, !rotate {
                transformed.appearance.widthMM = original.appearance.widthMM *
                    Double(max(0.04, abs(scaleX)))
            }
            return transformed
        }
        let previousLiveBounds = transformLiveBounds
        for index in transformIndices where page.strokes.indices.contains(index) &&
            transformBefore.indices.contains(index) {
            page.strokes[index] = updatedStroke(transformBefore[index])
        }
        // The live transform renderer uses transformIndices, and snapping
        // explicitly excludes selectedIDs. Keep the stable page index untouched
        // during motion; reconcile selected geometry once at touch-up/cancel.
        transformLiveBounds = currentTransformLiveBounds(frame: pageFrame)
        // Union the previous/current raw contours, padded by their largest
        // nib/shadow width, so vacated pixels repaint without ghosts.
        liveEditRegion = previousLiveBounds.isNull ? transformLiveBounds :
            (transformLiveBounds.isNull ? previousLiveBounds :
                previousLiveBounds.union(transformLiveBounds))
        dropTargetNoteID = nil
        dragSourceNoteID = nil
        let editingNoteShapeInPoints: Bool
        if !selectionResize, let shapeID = selectionDirectShape,
           let source = originalTransformStroke(withID: shapeID) {
            editingNoteShapeInPoints = source.noteParent != nil
        } else {
            editingNoteShapeInPoints = false
        }
        if !editingNoteShapeInPoints && !transformRotation &&
           !selected.isEmpty && selected.allSatisfy(StickyNoteGeometry.canAttach) {
            let owners = Set(selected.compactMap(\.noteParent))
            let source = owners.count == 1 ? owners.first : nil
            let frame = pageFrame
            let canvasPoint = CGPoint(x: frame.minX + point.x * frame.width,
                                      y: frame.minY + point.y * frame.height)
            let nearbyNotes = strokeIDs(near: CGRect(x: canvasPoint.x - 1,
                y: canvasPoint.y - 1, width: 2, height: 2), includingAlways: false)
            let target = indexedStrokes(for: nearbyNotes).last(where: {
                $0.isNote && !$0.noteCollapsed && !selectedIDs.contains($0.id) &&
                    StickyNoteGeometry.contains(point, note: $0)
            })?.id
            if target != source { dropTargetNoteID = target; dragSourceNoteID = source }
        }
        selectionPath = transformPathSnapshot.map(apply)
        if directHandle, let id = selectionDirectShape,
           let stroke = currentStroke(withID: id) {
            selectionPath = stroke.shape?.points() ?? stroke.samples.map(\.point)
        }
        invalidateInk(liveEditRegion)
        updateSelectionOverlay()
    }

    // A V31 merge originally bundled five optional bindings, an index check,
    // two reversals and a mutation into one `else if` expression. Keep each
    // lookup typed so Playgrounds can type-check this path independently.
    private func joinFragmentsIfPossible(_ target: (id: UUID, endpoint: Int)) {
        guard let id = selectionDirectShape, let handle = transformHandle else { return }
        guard clippedHandleIndices.indices.contains(handle) else { return }
        guard let index = pageIndex(of: id),
              let otherIndex = pageIndex(of: target.id) else { return }
        let vertex: Int = clippedHandleIndices[handle]
        let source: InkStroke = page.strokes[index]
        let other = page.strokes[otherIndex]
        guard vertex == 0 || vertex == source.samples.count - 1 else { return }
        let leading: [StrokeSample] = vertex == 0 ? Array(source.samples.reversed()) : source.samples
        let trailing: [StrokeSample] = target.endpoint == 0 ? other.samples : Array(other.samples.reversed())
        let joined: [StrokeSample] = leading + Array(trailing.dropFirst())
        page.strokes[index].samples = joined
        page.strokes.removeAll { $0.id == target.id }
        selectedIDs.remove(target.id)
        // The removed target may have been BEFORE the source in the array.
        clippedHandleIndices = Array(joined.indices)
        selectionPath = joined.map(\.point)
    }

    private func finishSelectionTransform(cancelled: Bool) {
        guard transformTouch != nil else { return }
        let before = transformBefore
        let originalBaseRegion = transformBaseRegion
        let previousLiveEditRegion = liveEditRegion
        if cancelled { page.strokes = before; selectionPath = transformPathSnapshot }
        else if let target = mergingFragment { joinFragmentsIfPossible(target) }
        else if closingFragment, let id = selectionDirectShape,
                let handle = transformHandle, clippedHandleIndices.indices.contains(handle),
                let index = page.strokes.firstIndex(where: { $0.id == id }) {
            let vertex = clippedHandleIndices[handle]
            if page.strokes[index].samples.indices.contains(vertex) &&
               page.strokes[index].samples.count >= 4 {
                // The two endpoints become ONE real point. The closing edge
                // is implicit; no duplicate or invisible interpolated samples.
                page.strokes[index].samples.remove(at: vertex)
                page.strokes[index].isClosedFragment = true
                clippedHandleIndices = Array(page.strokes[index].samples.indices)
                selectionPath = page.strokes[index].samples.map(\.point)
            }
        }
        if !cancelled && !transformRotation &&
           !selectedStrokes.isEmpty && selectedStrokes.allSatisfy(StickyNoteGeometry.canAttach),
           (dropTargetNoteID != nil || dragSourceNoteID != nil) {
            for index in page.strokes.indices where selectedIDs.contains(page.strokes[index].id) {
                page.strokes[index].noteParent = dropTargetNoteID
            }
        }
        let historyEntry: HistoryEntry
        if before.count == page.strokes.count {
            var changedIDs: Set<UUID> = []
            var changedIndices: Set<Int> = []
            for index in transformIndices where before.indices.contains(index) &&
                page.strokes.indices.contains(index) && before[index] != page.strokes[index] {
                changedIDs.insert(before[index].id)
                changedIndices.insert(index)
            }
            let delta = HistoryIndexDelta(ids: changedIDs, indices: changedIndices,
                beforeIndices: changedIndices, afterIndices: changedIndices,
                idOrderChanged: false)
            historyEntry = HistoryEntry(before: before, after: page.strokes, delta: delta)
        } else {
            historyEntry = HistoryEntry(before: before, after: page.strokes)
        }
        if !historyEntry.changedIDs.isEmpty {
            synchronizeStrokeIndex(from: before, changedIDs: historyEntry.changedIDs,
                historySourceIndices: historyEntry.changedBeforeIndices,
                historyTargetIndices: historyEntry.changedAfterIndices,
                historyOrderChanged: historyEntry.idOrderChanged)
        }
        let transformFrame = pageFrame
        let cacheFrame = CGRect(origin: .zero, size: selectionBaseSize)
        let currentCacheRegion = currentTransformLiveBoundsInPage(frame: cacheFrame)
        let cacheRegion = originalBaseRegion.isNull ? currentCacheRegion :
            (currentCacheRegion.isNull ? originalBaseRegion :
                originalBaseRegion.union(currentCacheRegion)).intersection(cacheFrame)
        let repaintRegion = cacheRegion.isNull ? CGRect.null :
            scaleRect(cacheRegion, from: selectionBaseSize, to: transformFrame.size)
                .offsetBy(dx: transformFrame.minX, dy: transformFrame.minY)
        dropTargetNoteID = nil
        dragSourceNoteID = nil
        closingFragment = false
        mergingFragment = nil
        transformTouch = nil
        transformBefore.removeAll()
        transformHandle = nil
        transformRotation = false
        if let id = selectionDirectShape,
           let index = pageIndex(of: id),
           page.strokes[index].shape == nil && !page.strokes[index].wasPrecisionClipped {
            selectionDirectShape = nil
            clippedHandleIndices = []
        }
        UIView.transition(with: selectionOverlay, duration: 0.12,
                          options: [.transitionCrossDissolve, .allowAnimatedContent]) {
            self.selectionOverlay.manipulating = false
            self.selectionOverlay.activeHandle = nil
        }
        if !cancelled {
            commitSelectionMutation(before, selectionBaseRegion: cacheRegion,
                                    indexIsCurrent: true, historyEntry: historyEntry)
        } else {
            restoreSelectionBaseCache(region: originalBaseRegion,
                                      previousStrokeCount: before.count)
        }
        clearSelectionBaseCache()
        let repaint = previousLiveEditRegion.isNull ? repaintRegion :
            (repaintRegion.isNull ? previousLiveEditRegion :
                previousLiveEditRegion.union(repaintRegion))
        invalidateInk(repaint.isNull ? bounds : repaint)
        updateSelectionOverlay()
    }

    private func restoreSelectionBaseCache(region: CGRect, previousStrokeCount: Int) {
        guard let base = selectionBaseLayers,
              selectionBaseStrokeCount == previousStrokeCount,
              selectionBaseSize.width > 0, selectionBaseSize.height > 0,
              selectionBaseScale > 0 else {
            invalidateInkLayers()
            rebuildInkLayers(rebuildIndex: false)
            return
        }
        inkLayers = base
        inkLayerCount = selectionBaseStrokeCount
        inkLayerSize = selectionBaseSize
        inkLayerScale = selectionBaseScale
        if region.isNull || !rebakeInkRegion(region, previousStrokeCount: previousStrokeCount,
                                            regionInCachedCoordinates: true) {
            invalidateInkLayers()
            rebuildInkLayers(rebuildIndex: false)
        } else {
            liveEditNeedsFullPage = false
        }
    }

    private func commitSelectionMutation(_ before: [InkStroke],
                                         selectionBaseRegion: CGRect? = nil,
                                         indexIsCurrent: Bool = false,
                                         historyEntry suppliedEntry: HistoryEntry? = nil) {
        let entry = suppliedEntry ?? HistoryEntry(before: before, after: page.strokes)
        let changed = !entry.changedIDs.isEmpty
        if changed, !indexIsCurrent {
            synchronizeStrokeIndex(from: before, changedIDs: entry.changedIDs,
                historySourceIndices: entry.changedBeforeIndices,
                historyTargetIndices: entry.changedAfterIndices,
                historyOrderChanged: entry.idOrderChanged)
        }
        if let selectionBaseRegion {
            restoreSelectionBaseCache(region: selectionBaseRegion,
                                      previousStrokeCount: before.count)
        } else if changed {
            invalidateInkLayers()
            rebuildInkLayers(rebuildIndex: false)
        } else {
            return
        }
        guard changed else {
            let repaint = selectionBaseRegion.map {
                scaleRect($0, from: selectionBaseSize, to: pageFrame.size)
                    .offsetBy(dx: pageFrame.minX, dy: pageFrame.minY)
            } ?? bounds
            invalidateInk(repaint)
            updateSelectionOverlay()
            return
        }
        undoStack.append(entry)
        if undoStack.count > 30 { undoStack.removeFirst() }
        redoStack.removeAll()
        updateHistoryButtons()
        if let selectionBaseRegion {
            invalidateInk(scaleRect(selectionBaseRegion, from: selectionBaseSize,
                                    to: pageFrame.size)
                .offsetBy(dx: pageFrame.minX, dy: pageFrame.minY))
        } else { invalidateInk(bounds) }
        updateSelectionOverlay()
    }

    private func selectionActionFeedback(_ source: UIView, pencil: Bool) {
        // Selection controls are not Bar 1/2/3: no Pencil tactile events.
        if !pencil { legacyFeedback.selectionChanged(); legacyFeedback.prepare() }
    }

    private func performSelectionAction(_ action: SelectionAction, feedback: Bool = true) {
        guard !selectedIDs.isEmpty || action == .paste else { return }
        let before = page.strokes
        if feedback, let button = selectionBar.buttons.first(where: { $0.0 == action })?.1 {
            selectionActionFeedback(button, pencil: button.wasPressedByPencil)
        }
        switch action {
        case .fold, .unfold:
            let notes = selectedStrokes.filter(\.isNote)
            guard notes.count == 1, let note = notes.first,
                  (action == .fold && !note.noteCollapsed ||
                   action == .unfold && note.noteCollapsed && !selectionResize) else { return }
            toggleNote(note.id)
        case .pointsMode:
            // A group is reduced to exactly the foremost editable shape.
            guard let stroke = selectedStrokes.last(where: editablePointShape) else { return }
            selectSingleStroke(stroke.id)
        case .strokeSettings:
            showSelectionStrokeSettings()
        case .recolor:
            if let button = selectionBar.buttons.first(where: { $0.0 == .recolor })?.1 {
                if selectedStrokes.allSatisfy(\.isNote) {
                    if penPanel != nil { closePenPanel(animated: true); return }
                    let panel = StickyNoteColorPanel()
                    panel.activeColors = Set(selectedStrokes.filter(\.isNote).map { $0.appearance.color })
                    panel.onColor = { [weak self] hex in
                        guard let self else { return }
                        let before = self.page.strokes
                        for i in self.page.strokes.indices where
                            self.selectedIDs.contains(self.page.strokes[i].id) &&
                            self.page.strokes[i].isNote {
                            self.page.strokes[i].appearance.color = hex
                        }
                        self.commitSelectionMutation(before)
                    }
                    showPenPanel(panel, from: button, forSelection: true)
                    return
                }
                showPenPalette(for: selectedStrokes.last.map { stroke in
                    PenFamily.allCases.first(where: { $0.drawingTool == stroke.tool }) ?? .main
                } ?? .main, adding: false, from: button, forSelection: true)
            }
        case .menu:
            guard let presenter = window?.rootViewController,
                  presenter.presentedViewController == nil else { return }
            var entries: [(SelectionAction, String, String)] = [
                (.recolor, "Farbe ändern", "paintpalette"),
                (.cut, "Ausschneiden", "scissors"), (.front, "Vorne", "square.3.layers.3d.top.filled"),
                (.back, "Hinten", "square.3.layers.3d.bottom.filled"),
                (.copy, "Kopieren", "doc.on.doc"), (.duplicate, "Duplizieren", "square.on.square"),
                (.paste, "Einsetzen", "doc.on.clipboard"),
                (.screenshot, "Bildschirmfoto", "camera.viewfinder"),
                (.delete, "Löschen", "trash")]
            if let noteAction = selectionBar.noteAction {
                entries.insert((noteAction, noteAction == .fold ? "Einklappen" : "Ausklappen",
                    noteAction == .fold ? "NoteFold" : "NoteUnfold"), at: 0)
            }
            if selectedStrokes.contains(where: eligibleForStrokeSettings) {
                entries.insert((.strokeSettings, "Stiftdicke anpassen", "lineweight"), at: 1)
            }
            if selectionDirectShape == nil && selectedStrokes.count == 1 &&
               selectedStrokes.first.map(editablePointShape) == true {
                entries.insert((.pointsMode, "Punkte verschieben", "circle.dotted"), at: 1)
            }
            let panel = SelectionListViewController(entries: entries)
            panel.canPaste = !clipboard.isEmpty
            panel.onActivation = { [weak self] button, pencil in
                self?.selectionActionFeedback(button, pencil: pencil)
            }
            panel.onChoice = { [weak self] choice in
                guard let self else { return }
                if choice == .paste {
                    let center = SelectionGeometry.bounds(of: self.selectedStrokes)
                    self.pastePoint = CGPoint(x: (center?.midX ?? 0.5) + 18 / max(1, self.pageFrame.width),
                                              y: (center?.midY ?? 0.5) + 18 / max(1, self.pageFrame.height))
                }
                self.performSelectionAction(choice, feedback: false)
            }
            let below = selectionBar.frame.maxY + CGFloat(entries.count) * 43 + 30 < canvasRect.maxY
            let menuButton = selectionBar.buttons.first { $0.0 == .menu }?.1
            panel.popoverPresentationController?.sourceView = menuButton ?? selectionBar
            panel.popoverPresentationController?.sourceRect =
                menuButton?.bounds.insetBy(dx: 0, dy: -7) ?? selectionBar.bounds
            panel.popoverPresentationController?.permittedArrowDirections = below ? [.up] : [.down]
            presenter.present(panel, animated: false)
        case .screenshot:
            showSelectionScreenshot()
        case .copy, .cut:
            clipboard = selectedStrokes + page.strokes.filter { ink in
                ink.noteParent.map { selectedIDs.contains($0) } ?? false
            }
            clipboardCenter = SelectionGeometry.bounds(of: clipboard).map {
                CGPoint(x: $0.midX, y: $0.midY)
            } ?? .zero
            if action == .cut {
                page.strokes.removeAll { selectedIDs.contains($0.id) ||
                    ($0.noteParent.map { selectedIDs.contains($0) } ?? false) }
                clearSelection()
                commitSelectionMutation(before)
            } else { showCopiedNotice() }
        case .duplicate, .paste:
            let originals = action == .paste ? clipboard :
                selectedStrokes + page.strokes.filter { ink in
                    ink.noteParent.map { selectedIDs.contains($0) } ?? false
                }
            guard !originals.isEmpty else { return }
            let center = action == .paste ? clipboardCenter :
                CGPoint(x: SelectionGeometry.bounds(of: originals)?.midX ?? 0,
                        y: SelectionGeometry.bounds(of: originals)?.midY ?? 0)
            let target = action == .paste ? pastePoint :
                CGPoint(x: center.x + 18 / max(1, pageFrame.width),
                        y: center.y + 18 / max(1, pageFrame.height))
            var copies: [InkStroke] = []
            let noteIDs = Dictionary(uniqueKeysWithValues: originals.filter(\.isNote).map {
                ($0.id, UUID())
            })
            for stroke in originals {
                var copy = SelectionGeometry.translated(stroke, dx: target.x - center.x,
                                                        dy: target.y - center.y)
                copy.id = noteIDs[stroke.id] ?? UUID()
                if let parent = stroke.noteParent { copy.noteParent = noteIDs[parent] ?? parent }
                copies.append(copy)
            }
            // Select only objects that were explicitly selected before the
            // duplicate. Children copied with their note remain grouped, while
            // independently selected inner strokes remain movable afterward.
            let copiedSelection = Set(zip(originals, copies).compactMap { source, copy in
                selectedIDs.contains(source.id) || action == .paste && source.noteParent == nil
                    ? copy.id : nil
            })
            page.strokes += copies
            let copiedIDs = Set(copies.map(\.id))
            let copiedIndices = Set(before.count..<page.strokes.count)
            let copyDelta = HistoryIndexDelta(ids: copiedIDs, indices: nil,
                beforeIndices: [], afterIndices: copiedIndices, idOrderChanged: false)
            let copyEntry = HistoryEntry(before: before, after: page.strokes,
                                         delta: copyDelta)
            synchronizeStrokeIndex(from: before, changedIDs: copiedIDs,
                historySourceIndices: [], historyTargetIndices: copiedIndices)
            selectedIDs = copiedSelection
            // Build the controls from COPIES; never leave the stale old
            // contour between the copy commit and the new resize handles.
            selectionPath.removeAll()
            selectionDirectShape = nil
            clippedHandleIndices = []
            selectionResize = false
            if selectedIDs.isEmpty { clearSelection() }
            else { performSelectionAction(.resize, feedback: false) }
            commitSelectionMutation(before, indexIsCurrent: true, historyEntry: copyEntry)
        case .delete:
            page.strokes.removeAll { selectedIDs.contains($0.id) ||
                ($0.noteParent.map { selectedIDs.contains($0) } ?? false) }
            clearSelection()
            commitSelectionMutation(before)
        case .front:
            let moved = selectedStrokes
            page.strokes.removeAll { selectedIDs.contains($0.id) }
            page.strokes += moved
            commitSelectionMutation(before)
        case .back:
            let moved = selectedStrokes
            page.strokes.removeAll { selectedIDs.contains($0.id) }
            page.strokes.insert(contentsOf: moved, at: 0)
            commitSelectionMutation(before)
        case .resize:
            selectedIDs.subtract(page.strokes.filter { $0.isNote && $0.noteCollapsed }.map(\.id))
            if selectedIDs.isEmpty { clearSelection(); return }
            selectionResize = true
            selectionDirectShape = nil
            clippedHandleIndices = []
            if let box = SelectionGeometry.bounds(of: selectedStrokes) {
                let padX = 12 / max(1, pageFrame.width)
                let padY = 12 / max(1, pageFrame.height)
                selectionPath = [CGPoint(x: box.minX - padX, y: box.minY - padY),
                                 CGPoint(x: box.maxX + padX, y: box.minY - padY),
                                 CGPoint(x: box.maxX + padX, y: box.maxY + padY),
                                 CGPoint(x: box.minX - padX, y: box.maxY + padY)]
            }
            updateSelectionOverlay()
        }
    }

    private func showSelectionStrokeSettings() {
        let eligible = selectedStrokes.filter(eligibleForStrokeSettings)
        guard !eligible.isEmpty, let presenter = window?.rootViewController else { return }
        if let current = penPanel as? SelectionStrokeSettingsViewController {
            current.finishChanges()
            closePenPanel(animated: true)
            return
        }
        if let presented = presenter.presentedViewController {
            presented.dismiss(animated: false) { [weak self] in self?.showSelectionStrokeSettings() }
            return
        }
        let average = eligible.reduce(0) { $0 + $1.appearance.widthMM } /
            Double(eligible.count)
        let hasPattern = eligible.contains { $0.tool != .pencil }
        let panel = SelectionStrokeSettingsViewController(
            average: average, pattern: eligible[0].appearance.pattern,
            showPatterns: hasPattern)
        let before = page.strokes
        let ids = Set(eligible.map(\.id))
        panel.onEdit = { [weak self] mm, pattern in
            guard let self else { return }
            var changedStrokes: [InkStroke] = []
            for id in ids {
                guard let index = self.pageIndex(of: id) else { continue }
                self.page.strokes[index].appearance.widthMM = (mm * 20).rounded() / 20
                if self.page.strokes[index].tool != .pencil {
                    self.page.strokes[index].appearance.pattern = pattern
                }
                changedStrokes.append(self.page.strokes[index])
            }
            self.refreshStrokeIndex(for: ids, using: changedStrokes)
            self.invalidateInkLayers()
            self.rebuildInkLayers(rebuildIndex: false)
            self.invalidateInk(self.bounds)
            self.updateSelectionOverlay()
        }
        panel.onFinish = { [weak self] in self?.commitSelectionMutation(before) }
        let button = selectionBar.buttons.first { $0.0 == .strokeSettings }?.1
        showPenPanel(panel, from: button ?? selectionBar, forSelection: true)
    }

    private func showSelectionScreenshot() {
        guard let presenter = window?.rootViewController,
              !selectedIDs.isEmpty, pageFrame.width > 0 else { return }
        let points: [CGPoint]
        if selectionPath.isEmpty {
            points = selectedStrokes.flatMap { stroke -> [CGPoint] in
                stroke.samples.map(\.point)
            }
        } else {
            points = selectionPath
        }
        guard let first = points.first else { return }
        let minX = points.map(\.x).min() ?? first.x
        let maxX = points.map(\.x).max() ?? first.x
        let minY = points.map(\.y).min() ?? first.y
        let maxY = points.map(\.y).max() ?? first.y
        let frame = pageFrame
        var capture = CGRect(x: frame.minX + minX * frame.width,
                             y: frame.minY + minY * frame.height,
                             width: (maxX - minX) * frame.width,
                             height: (maxY - minY) * frame.height)
        if selectionDirectShape != nil { capture = capture.insetBy(dx: -8, dy: -8) }
        let area = capture.intersection(frame).intersection(canvasRect)
        guard !area.isNull, area.width >= 2, area.height >= 2 else { return }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = min(window?.screen.scale ?? 2,
                           2048 / max(area.width, area.height))
        let image = UIGraphicsImageRenderer(size: area.size, format: format).image { renderer in
            let ctx = renderer.cgContext
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: area.size))
            ctx.translateBy(x: -area.minX, y: -area.minY)
            // Export is a deliberate full-image rasterization, not an
            // interaction fallback; it must include every visible stroke.
            self.drawInk(in: ctx, frame: frame)
        }
        presenter.present(SelectionScreenshotViewController(image: image), animated: true)
    }

    private func showCopiedNotice() {
        copyNotice.isHidden = false
        copyTimer?.invalidate()
        copyTimer = Timer.scheduledTimer(withTimeInterval: 1.3, repeats: false) { [weak self] _ in
            self?.copyNotice.isHidden = true
        }
    }

    private func showPasteContext(at point: CGPoint) {
        pastePoint = normalized(point)
        selectionMenuRequested = false
        pasteMenuVisible = true
        pasteMenuInteraction.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil,
                                                                         sourcePoint: point))
    }

    private func eligibleForStrokeSettings(_ stroke: InkStroke) -> Bool {
        if stroke.isNote { return false }
        return stroke.tool == .drawShape || stroke.tool == .pencil ||
            (stroke.tool == .fineliner && stroke.appearance.kind == "ballpoint")
    }

    private func editablePointShape(_ stroke: InkStroke) -> Bool {
        !stroke.isNote && stroke.tool != .tape && (stroke.shape != nil || stroke.wasPrecisionClipped ||
                                  stroke.isClosedFragment)
    }

    private func selectionActionsMenu() -> UIMenu {
            func item(_ action: SelectionAction, _ title: String, _ symbol: String,
                      disabled: Bool = false, destructive: Bool = false) -> UIAction {
                var attributes: UIMenuElement.Attributes = []
                if disabled { attributes.insert(.disabled) }
                if destructive { attributes.insert(.destructive) }
                let beta: [SelectionAction: String] = [
                    .cut: "B01Cut", .copy: "B01Copy", .duplicate: "B01DuplicateGreen",
                    .paste: "B01Paste", .resize: "B01Resize", .delete: "B01Delete",
                    .front: "B02Front", .back: "B02Back",
                    .screenshot: "B04Screenshot", .recolor: "B01Recolor",
                    .fold: "NoteFold", .unfold: "NoteUnfold"
                ]
                let icon = beta[action].flatMap {
                    UIImage(named: $0, in: .module, compatibleWith: nil)
                }?
                    .withRenderingMode(.alwaysOriginal) ?? UIImage(systemName: symbol)
                return UIAction(title: title, image: icon,
                                attributes: attributes) { [weak self] _ in
                    guard let self else { return }
                    if action == .paste {
                        let center = SelectionGeometry.bounds(of: self.selectedStrokes)
                        self.pastePoint = CGPoint(x: (center?.midX ?? 0.5) + 18 / max(1, self.pageFrame.width),
                                                  y: (center?.midY ?? 0.5) + 18 / max(1, self.pageFrame.height))
                    }
                    self.selectionActionFeedback(self.selectionBar, pencil: false)
                    self.performSelectionAction(action, feedback: false)
                }
            }
            var specific: [UIMenuElement] = []
            if selectedStrokes.contains(where: eligibleForStrokeSettings) {
                specific.append(item(.strokeSettings, "Stiftdicke anpassen", "lineweight"))
            }
            if let noteAction = selectionBar.noteAction {
                specific.append(item(noteAction, noteAction == .fold ? "Einklappen" : "Ausklappen",
                    noteAction == .fold ? "NoteFold" : "NoteUnfold"))
            }
            if selectionDirectShape == nil && selectedStrokes.count == 1 &&
               selectedStrokes.first.map(editablePointShape) == true {
                specific.append(item(.pointsMode, "Punkte verschieben", "circle.dotted"))
            }
            let leading = UIMenu(options: .displayInline, children: [
                item(.cut, "Ausschneiden", "scissors"),
                item(.front, "Vorne", "square.3.layers.3d.top.filled"),
                item(.back, "Hinten", "square.3.layers.3d.bottom.filled")])
            let rest = UIMenu(options: .displayInline, children: [
                item(.recolor, "Farbe ändern", "paintpalette"),
                item(.copy, "Kopieren", "doc.on.doc"),
                item(.duplicate, "Duplizieren", "square.on.square"),
                item(.paste, "Einsetzen", "doc.on.clipboard", disabled: clipboard.isEmpty),
                item(.screenshot, "Bildschirmfoto", "camera.viewfinder"),
                item(.delete, "Löschen", "trash", destructive: true)])
            var groups: [UIMenuElement] = []
            if !specific.isEmpty { groups.append(UIMenu(options: .displayInline, children: specific)) }
            groups.append(leading)
            if !selectionResize && selectionBar.allowsResize {
                let resize = item(.resize, "Größe anpassen", "square.dashed.inset.filled")
                groups.append(UIMenu(options: .displayInline, children: [resize]))
            }
            groups.append(rest)
            return UIMenu(children: groups)
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                             menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        if !selectedIDs.isEmpty { return selectionActionsMenu() }
        let paste = UIAction(title: "Einsetzen", image: UIImage(systemName: "doc.on.clipboard"),
                             attributes: clipboard.isEmpty ? [.disabled] : []) { [weak self] _ in
            guard let self, !self.clipboard.isEmpty else { return }
            self.pasteMenuVisible = false
            self.select(.lasso)
            self.performSelectionAction(.paste)
        }
        return UIMenu(children: [paste])
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                             willDismissMenuFor configuration: UIEditMenuConfiguration,
                             animator: any UIEditMenuInteractionAnimating) {
        pasteMenuVisible = false
        selectionMenuRequested = false
    }

    private var toolRowViews: [UIView] {
        let buttons: [UIView] = [lassoButton, penButton, eraserButton] +
            preparedButtons.map { $0.1 }
        let surfaces: [UIView] = [lassoHoverFrame, penHoverFrame, eraserHoverFrame] +
            preparedHoverFrames
        return buttons + surfaces + [lassoDivider, lassoChevron, laserChevron]
    }

    private func captureToolRow(presentation: Bool = true) -> [CGRect] {
        toolRowViews.map { view in
            presentation ? (view.layer.presentation()?.frame ?? view.frame) : view.frame
        }
    }

    private func animateToolRow(from old: [CGRect], to target: [CGRect]) {
        let views = toolRowViews
        guard views.count == old.count && old.count == target.count else { return }
        toolRowEpoch += 1
        let epoch = toolRowEpoch
        animatingToolRow = true
        UIView.performWithoutAnimation {
            for (view, frame) in zip(views, old) {
                view.layer.removeAllAnimations()
                view.frame = frame
            }
        }
        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
            for (view, frame) in zip(views, target) { view.frame = frame }
        } completion: { _ in
            guard self.toolRowEpoch == epoch else { return }
            self.animatingToolRow = false
            self.lassoChevron.isHidden = self.tool != .lasso || self.preparedTool != nil
            self.laserChevron.isHidden = self.preparedTool != .laser
            self.setNeedsLayout()
        }
    }

    private func updateSelectedTilePress() {
        // Tool selection is morphing locally; don't let the incoming button's
        // UIKit highlight restart an animation on the shared white tile.
        if animatingSelectedTile { return }
        let selectedButton = preparedTool.flatMap { kind in
            preparedButtons.first(where: { $0.0 == kind })?.1
        } ?? (tool == .eraser ? eraserButton : tool == .lasso ? lassoButton : penButton)
        let transform = selectedButton.isHighlighted
            ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.selectedTile.transform = transform
        }
    }

    private func refreshSelection() {
        selectedTile.isHidden = false
        laserChevron.isHidden = preparedTool != .laser
        laserChevron.contentMode = .scaleAspectFit
        let light = UITraitCollection(userInterfaceStyle: .light)
        for (kind, button) in preparedButtons {
            let selected = kind == preparedTool
            button.setArtwork(BlattwerkArtwork.image(kind.icon, selected: selected, traits: light))
            button.backgroundColor = .clear // The same shared white tile as the main tools.
            button.isSelectedTool = selected
            button.accessibilityTraits = selected ? [.button, .selected] : .button
        }
        if !animatingLassoWidth { lassoChevron.isHidden = tool != .lasso }
        setLassoIconInsets(selected: tool == .lasso)
        setNeedsLayout()
        updateToolArtwork()
        for (button, isSelected) in [(lassoButton, preparedTool == nil && tool == .lasso),
                                     (penButton, preparedTool == nil && tool != .lasso && tool != .eraser),
                                     (eraserButton, preparedTool == nil && tool == .eraser)] {
            button.isSelectedTool = isSelected
            button.accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
    }

    // The user's sketch: the flat bottom ends at x=r. A genuine circular
    // QUARTER ARC then descends to the screen edge at y=height+r. No arbitrary
    // Bézier control points, S-bends, or radius-dependent pointed tails.
    private func outwardBarPath(width: CGFloat, height: CGFloat, radius: CGFloat) -> UIBezierPath {
        let r: CGFloat = min(radius, min(height, width / 2))
        let path = UIBezierPath()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: width, y: 0))
        path.addLine(to: CGPoint(x: width, y: height + r))
        path.addArc(withCenter: CGPoint(x: width - r, y: height + r), radius: r,
                    startAngle: 0, endAngle: -.pi / 2, clockwise: false)
        path.addLine(to: CGPoint(x: r, y: height))
        path.addArc(withCenter: CGPoint(x: r, y: height + r), radius: r,
                    startAngle: -.pi / 2, endAngle: -.pi, clockwise: false)
        path.close()
        return path
    }

    private func dockCenter(_ edge: DockEdge) -> CGPoint {
        let top = upperGreenBaseHeight + secondBarHeight + max(38, max(safeAreaInsets.top,
                                                window?.safeAreaInsets.top ?? 0) + 6)
        switch edge {
        case .top: return CGPoint(x: bounds.midX, y: top + 3 + barHeight / 2)
        case .bottom: return CGPoint(x: bounds.midX,
                                     y: bounds.maxY - safeAreaInsets.bottom - barHeight / 2 - 12)
        case .left: return CGPoint(x: barHeight / 2 + 12, y: bounds.midY)
        case .right: return CGPoint(x: bounds.maxX - barHeight / 2 - 12, y: bounds.midY)
        }
    }

    private func setFloatingHidden(_ hidden: Bool) {
        guard floatingHidden != hidden else { return }
        floatingHidden = hidden
        if hidden { closePopover() } else { floatingBar.isHidden = false }
        floatingBar.layer.removeAllAnimations()
        animatingFloatingVisibility = true
        floatingVisibilityEpoch += 1
        let epoch = floatingVisibilityEpoch
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.floatingBar.center = hidden ? self.offscreenCenter(for: self.floatingDock) :
                self.dockCenter(self.floatingDock)
        } completion: { _ in
            guard self.floatingVisibilityEpoch == epoch else { return }
            self.animatingFloatingVisibility = false
            // Only the most recent tap owns visibility and destination.
            self.floatingBar.isHidden = self.floatingHidden
            self.floatingBar.center = self.floatingHidden ? self.offscreenCenter(for: self.floatingDock) :
                self.dockCenter(self.floatingDock)
        }
    }

    private func dockAngle(_ edge: DockEdge) -> CGFloat {
        switch edge {
        case .top: return 0
        case .left: return .pi / 2
        case .right: return .pi / 2
        case .bottom: return .pi
        }
    }

    private func configureFloating(square: Bool, edge: DockEdge) {
        // Animating center must never implicitly animate orientation/children.
        UIView.performWithoutAnimation { configureFloatingImmediately(square: square, edge: edge) }
    }

    private func setDockCenterImmediately(_ center: CGPoint) {
        UIView.performWithoutAnimation {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.floatingBar.layer.removeAllAnimations()
            self.floatingBar.center = center
            CATransaction.commit()
        }
    }

    private func configureFloatingImmediately(square: Bool, edge: DockEdge) {
        // No implicit/UIView/Core Animation for shape, rotation or icon visibility.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        floatingBar.transform = .identity
        let side = barHeight * 1.1
        floatingBar.bounds = CGRect(origin: .zero, size: square
                                    ? CGSize(width: side, height: side) : dockSize(for: edge))
        floatingBar.layer.cornerRadius = 12
        floatingBar.layer.shadowPath = UIBezierPath(roundedRect: floatingBar.bounds,
            cornerRadius: 12).cgPath
        let showEraserControls = preparedTool == nil && tool == .eraser && !square
        penDock.isHidden = preparedTool != nil || square || tool == .eraser || tool == .lasso
        penDock.frame = floatingBar.bounds
        noteDock.isHidden = preparedTool != .note || square
        noteDock.frame = floatingBar.bounds
        floatingIcon.isHidden = !square
        modeButton.isHidden = !showEraserControls
        controlsButton.isHidden = !showEraserControls
        sizeButtons.forEach { $0.isHidden = !showEraserControls }
        floatingIcon.frame = floatingBar.bounds.insetBy(dx: 7, dy: 7)
        eraserSizesClip.frame = floatingBar.bounds
        eraserSizesClip.isHidden = !showEraserControls
        if showEraserControls {
            let h = floatingBar.bounds.height
            let side = edge == .left || edge == .right
            let angle = dockAngle(edge)
            let slot = h - 10 // 5pt clear above/below the gray mode surface.
            modeButton.compact = side
            let startX: CGFloat = side ?
                (floatingBar.bounds.width - (2 * slot + 28 + 50 + 80 + 16 + 8)) / 2 : 6
            modeButton.frame = CGRect(x: startX, y: 5, width: side ? slot : 3 * slot, height: slot)
            controlsButton.frame = CGRect(x: modeButton.frame.maxX + 8, y: 5,
                                          width: slot, height: slot)
            var x = controlsButton.frame.maxX + 8
            for button in sizeButtons {
                button.frame = CGRect(x: x, y: (h - button.diameter) / 2,
                                      width: button.diameter, height: button.diameter)
                x += button.diameter + 4
            }
            // Rotate the BAR into the dock, never its controls or lettering.
            // Square controls remain upright and follow one another vertically.
            modeButton.restingTransform = CGAffineTransform(rotationAngle: -angle)
            controlsButton.restingTransform = CGAffineTransform(rotationAngle: -angle)
            sizeButtons.forEach { $0.transform = CGAffineTransform(rotationAngle: -angle) }
        }
        penDock.setOrientation(square ? 0 : -dockAngle(edge))
        floatingIcon.transform = CGAffineTransform(rotationAngle: square ? 0 : -dockAngle(edge))
        floatingBar.transform = CGAffineTransform(rotationAngle: square ? 0 : dockAngle(edge))
    }

    private func offscreenCenter(for edge: DockEdge) -> CGPoint {
        let center = dockCenter(edge)
        switch edge {
        case .top: return CGPoint(x: center.x, y: -barHeight - 12)
        case .bottom: return CGPoint(x: center.x, y: bounds.maxY + barHeight + 12)
        case .left: return CGPoint(x: -barHeight - 12, y: center.y)
        case .right: return CGPoint(x: bounds.maxX + barHeight + 12, y: center.y)
        }
    }

    private func refreshFloatingIcon() {
        let name: String
        switch activePenFamily {
        case .main: name = "BWPen"
        case .marker: name = "BWHighlighter"
        case .pencil: name = "BWPencil"
        case .tape: name = "BWTape"
        case .shape: name = "BWDrawShape"
        }
        floatingIcon.image = BlattwerkArtwork.image(preparedTool?.icon ??
            (tool == .eraser ? "BWEraser" : name), selected: true, traits: traitCollection)
    }

    private func configurePenDock() {
        penDock.onFamily = { [weak self] family, selected, source in
            guard let self, self.activePencil == nil else { return }
            self.buttonFeedback(source, wasPencil: source.wasPressedByPencil)
            if selected {
                self.showPenSettings(for: family, section: .tool, from: source)
            } else {
                self.select(family.drawingTool, pencilGesture: source.wasPressedByPencil)
            }
        }
        penDock.onSize = { [weak self] index, selected, source in
            guard let self, self.activePencil == nil else { return }
            self.interactionFeedback(source, pencil: source.wasPressedByPencil)
            let family = self.activePenFamily
            if selected { self.showPenSettings(for: family, section: .size(index), from: source) }
            else {
                self.penSettings.edit(family) { $0.activeSize = index }
                self.refreshPenUI()
            }
        }
        penDock.onColor = { [weak self] index, selected, source in
            guard let self, self.activePencil == nil else { return }
            self.interactionFeedback(source, pencil: source.wasPressedByPencil)
            let family = self.activePenFamily
            if selected { self.showPenPalette(for: family, adding: false, from: source) }
            else {
                self.penSettings.edit(family) { $0.activeColor = index }
                self.refreshPenUI()
            }
        }
        penDock.onAddColor = { [weak self] source in
            guard let self, self.activePencil == nil else { return }
            self.buttonFeedback(source, wasPencil: source.wasPressedByPencil)
            self.showPenPalette(for: self.activePenFamily, adding: true, from: source)
        }
        penDock.onReorder = { [weak self] from, to, button in
            guard let self else { return }
            self.penSettings.edit(self.activePenFamily) { options in
                options.colors.swapAt(from, to)
                if options.activeColor == from { options.activeColor = to }
                else if options.activeColor == to { options.activeColor = from }
            }
            self.penDock.moveSwatch(from: from, to: to)
            if button.wasPressedByPencil, #available(iOS 17.5, *) {
                self.canvasFeedback.alignmentOccurred(at: button.convert(
                    CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: self))
                self.canvasFeedback.prepare()
            } else { self.legacyFeedback.selectionChanged(); self.legacyFeedback.prepare() }
        }
        penDock.onReorderEnd = { [weak self] in self?.refreshPenUI() }
    }

    private func refreshPenUI() {
        let oldBounds = floatingBar.bounds
        let addingColor = penSettings.options(activePenFamily).colors.count > penDock.colorCount
        penDock.mainKind = penSettings.options(.main).activeKind
        penDock.display(activePenFamily, options: penSettings.options(activePenFamily))
        if !draggingFloating && tool != .eraser && tool != .lasso,
           floatingBar.bounds.size != dockSize(for: floatingDock) {
            configureFloating(square: false, edge: floatingDock)
            if addingColor {
                let widthDelta = floatingBar.bounds.width - oldBounds.width
                switch floatingDock {
                case .top, .bottom:
                    floatingBar.center.x = min(bounds.width - floatingBar.bounds.width / 2 - 10,
                        floatingBar.center.x + widthDelta / 2)
                case .left, .right:
                    floatingBar.center.y = min(bounds.height - floatingBar.bounds.width / 2 - 10,
                        floatingBar.center.y + widthDelta / 2)
                }
            } else { animatePenDockWidth(from: oldBounds) }
        }
        refreshFloatingIcon()
        invalidateInk(bounds)
        updateHoverCursor()
    }

    private func animatePenDockWidth(from oldBounds: CGRect) {
        let targetBounds = floatingBar.bounds
        guard oldBounds.size != targetBounds.size, !floatingHidden,
              window != nil else { return }
        floatingBar.bounds = oldBounds
        penDock.frame = oldBounds
        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) {
            self.floatingBar.bounds = targetBounds
            self.penDock.frame = targetBounds
            self.penDock.layoutIfNeeded()
        }
    }

    // The pen/size/palette windows use precisely the same AccessoryBubble,
    // pointer geometry, shadow and animation as the eraser and Lasso windows.
    // Adding a child VC preserves its native UIKit controls and modal alerts,
    // without UIPopoverPresentationController intercepting Bar-2 taps.
    private func showPenPanel(_ panel: UIViewController & BubbleHostedPanel,
                              from source: UIView, forSelection: Bool = false) {
        guard penPanel == nil, let owner = window?.rootViewController else { return }
        closePopover(animated: false)
        penBubbleEpoch += 1
        penPanel = panel
        updateHoverCursor()
        penSource = source
        penSelectionOnly = forSelection
        panel.onBubbleDismiss = { [weak self] in self?.closePenPanel() }
        owner.addChild(panel)
        panel.loadViewIfNeeded() // Resolve the actual height before showing.
        panel.view.autoresizingMask = []
        panel.onBubbleSizeChange = { [weak self] in self?.layoutPenPanel(animated: true) }
        penBubble.contentView.contentInsetAdjustmentBehavior = .never
        penBubble.isHidden = false
        penBubble.isUserInteractionEnabled = true
        penBubble.alpha = 0
        penBubble.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
        // A previous closing animation can still be in flight when another
        // opener is tapped: never briefly show two panels in one bubble.
        closingPenView?.isHidden = true
        penBubble.contentView.contentOffset = .zero
        penBubble.contentView.addSubview(panel.view)
        panel.didMove(toParent: owner)
        bringSubviewToFront(penBubble)
        layoutPenPanel(animated: false)
        penBubble.pinAnimationToPointer()
        UIView.animate(withDuration: 0.28, delay: 0,
                       usingSpringWithDamping: 0.79, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.penBubble.alpha = 1
            self.penBubble.transform = .identity
        }
    }

    private func layoutPenPanel(animated: Bool) {
        guard let panel = penPanel, let source = penSource,
              bounds.width > 0, bounds.height > 0 else { return }
        let anchor = source.convert(source.bounds, to: self)
        let edge = penSelectionOnly ? DockEdge.top : floatingDock
        let side = edge == .left || edge == .right
        let width = min(panel.preferredContentSize.width + (side ? 16 : 8), bounds.width - 24)
        let desiredHeight = panel.preferredContentSize.height + 16
        let height = min(desiredHeight, max(190,
            bounds.height - safeAreaInsets.top - safeAreaInsets.bottom - 30))
        let minY = max(12, safeAreaInsets.top + 5)
        let maxY = max(minY, bounds.height - safeAreaInsets.bottom - height - 12)
        let pointer: AccessoryBubble.PointerEdge
        let x: CGFloat, y: CGFloat
        switch edge {
        case .left:
            pointer = .left
            x = min(bounds.width - width - 12, anchor.maxX + 10)
            y = min(maxY, max(minY, anchor.midY - height / 2))
        case .right:
            pointer = .right
            x = max(12, anchor.minX - width - 10)
            y = min(maxY, max(minY, anchor.midY - height / 2))
        case .top, .bottom:
            let below = anchor.maxY + height + 10 < bounds.height - safeAreaInsets.bottom
            pointer = below ? .top : .bottom
            x = min(bounds.width - width - 12, max(12, anchor.midX - width / 2))
            y = min(maxY, max(minY, below ? anchor.maxY + 9 : anchor.minY - height - 9))
        }
        let target = CGRect(x: x, y: y, width: width, height: height)
        penBubble.pointerEdge = pointer
        penBubble.pointerX = anchor.midX - target.minX
        penBubble.pointerY = anchor.midY - target.minY
        let padX: CGFloat = pointer == .left ? 12 : 4
        let padY: CGFloat = pointer == .top ? 12 : 0
        let panelWidth = max(1, width - (side ? 16 : 8))
        panel.view.frame = CGRect(x: padX, y: padY,
                                  width: panelWidth, height: panel.preferredContentSize.height)
        // The outer shell scrolls even if the system cannot fit the content
        // between the dock and an iPad edge (including the custom color tab).
        penBubble.contentView.contentSize = CGSize(width: width,
            height: max(height, padY + panel.preferredContentSize.height + 8))
        penBubble.contentView.isScrollEnabled = desiredHeight > height
        if animated {
            UIView.animate(withDuration: 0.24, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.penBubble.frame = target
                self.penBubble.layoutIfNeeded()
            }
        } else {
            penBubble.frame = target
            penBubble.layoutIfNeeded()
        }
    }

    private func closePenPanel(animated: Bool = true) {
        guard let panel = penPanel else { return }
        (panel as? SelectionStrokeSettingsViewController)?.finishChanges()
        penPanel = nil
        penSource = nil
        penBubble.isUserInteractionEnabled = false // Closing shell cannot steal the next tap.
        panel.onBubbleDismiss = nil
        panel.onBubbleSizeChange = nil
        penBubbleEpoch += 1
        let closingEpoch = penBubbleEpoch
        closingPenView = panel.view
        let finish = {
            panel.willMove(toParent: nil)
            panel.view.removeFromSuperview()
            panel.removeFromParent()
            // A newer show/close cycle owns the shell now; never hide it or
            // its scroll indicators when an older animation completes.
            guard self.penBubbleEpoch == closingEpoch else { return }
            self.closingPenView = nil
            self.penBubble.isHidden = true
            self.penBubble.alpha = 1
            self.penBubble.transform = .identity
            self.penBubble.contentView.contentOffset = .zero
        }
        penBubble.layer.removeAllAnimations()
        if animated {
            UIView.animate(withDuration: 0.17, delay: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.penBubble.alpha = 0
                self.penBubble.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            } completion: { _ in finish() }
        } else { finish() }
    }

    private func showPenSettings(for family: PenFamily,
                                 section: PenSettingsViewController.Section, from source: UIView) {
        if penPanel != nil {
            let sameOpener = penSource === source
            closePenPanel(animated: sameOpener)
            if sameOpener { return }
        }
        let panel = PenSettingsViewController(family: family, section: section, store: penSettings)
        panel.hasTapes = page.strokes.contains { $0.tool == .tape }
        panel.onChange = { [weak self] in self?.refreshPenUI() }
        panel.onInteraction = { [weak self] button, pencil in
            guard let self else { return }
            self.interactionFeedback(button, pencil: pencil)
        }
        panel.onChooseKind = { [weak self] button in
            self?.buttonFeedback(button, wasPencil: button.wasPressedByPencil)
        }
        panel.onRemoveTapes = { [weak self, weak panel] in
            guard let self else { return }
            let before = self.page.strokes
            self.page.strokes.removeAll { $0.tool == .tape }
            self.commitSelectionMutation(before)
            PopoverChrome.dismiss(panel)
        }
        showPenPanel(panel, from: source)
    }

    private func showPenPalette(for family: PenFamily, adding: Bool,
                                from source: UIView, forSelection: Bool = false) {
        if penPanel != nil {
            let sameOpener = penSource === source
            closePenPanel(animated: sameOpener)
            if sameOpener { return }
        }
        let panel = PenPaletteViewController(family: family, store: penSettings,
                                             addingFromDock: adding)
        panel.onChange = { [weak self] in self?.refreshPenUI() }
        panel.onInteraction = { [weak self] button, pencil in
            self?.interactionFeedback(button, pencil: pencil)
        }
        panel.onRemoveSelectedColor = { [weak self] index, completion in
            self?.penDock.animateRemoval(at: index, completion: completion) ?? completion()
        }
        if forSelection {
            panel.onSelectionColor = { [weak self] hex in
                guard let self else { return }
                self.penSettings.edit(family) { options in
                    options.colors[options.activeColor] = hex
                }
                self.recolorSelection(hex)
            }
            let closed = selectedStrokes.contains { stroke in
                if stroke.isClosedFragment { return true }
                guard let shape = stroke.shape else { return false }
                return [.circle, .ellipse, .rectangle].contains(shape.kind) ||
                    (shape.kind == .polyline && shape.vertices.count > 2 &&
                     hypot(shape.vertices[0].x - shape.vertices.last!.x,
                           shape.vertices[0].y - shape.vertices.last!.y) < 0.02)
            }
            if closed {
                panel.selectionFill = Int(((selectedStrokes.first?.appearance.fillOpacity ?? 0) * 10).rounded())
                panel.onSelectionFill = { [weak self] step in self?.fillSelection(step) }
            }
        }
        showPenPanel(panel, from: source, forSelection: forSelection)
    }

    private func fillSelection(_ step: Int) {
        let before = page.strokes
        for index in page.strokes.indices where selectedIDs.contains(page.strokes[index].id) {
            let stroke = page.strokes[index]
            if !stroke.isClosedFragment {
                guard let shape = stroke.shape,
                      [.circle, .ellipse, .rectangle, .polyline].contains(shape.kind) else { continue }
            }
            page.strokes[index].appearance.fillOpacity = Double(step) / 10
        }
        commitSelectionMutation(before)
    }

    private func recolorSelection(_ hex: String) {
        guard !selectedIDs.isEmpty else { return }
        let before = page.strokes
        for index in page.strokes.indices where selectedIDs.contains(page.strokes[index].id) {
            if page.strokes[index].isNote { continue }
            page.strokes[index].appearance.color = hex
        }
        commitSelectionMutation(before)
    }

    private func dockingRegion(at point: CGPoint) -> DockEdge? {
        let top = dockCenter(.top)
        let sideHalfSpan = dockSize.width / 2 + 40
        let horizontalHalfSpan = dockSize.width / 2 + 70
        // All four dock zones have BOTH a proximity and a transverse limit.
        // A taller top zone makes deliberate upward docking easier.
        if point.y <= top.y + 105 && abs(point.x - top.x) <= horizontalHalfSpan { return .top }
        if point.x <= 72 && abs(point.y - bounds.midY) <= sideHalfSpan { return .left }
        if point.x >= bounds.maxX - 72 && abs(point.y - bounds.midY) <= sideHalfSpan { return .right }
        let bottom = dockCenter(.bottom)
        if point.y >= bounds.maxY - safeAreaInsets.bottom - 72 &&
           abs(point.x - bottom.x) <= horizontalHalfSpan { return .bottom }
        return nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        if let canvasPinch, gestureRecognizer === canvasPinch {
            let point = touch.location(in: self)
            return touch.type == .direct && canvasRect.contains(point) &&
                !floatingBar.frame.contains(point) &&
                !historyBar.frame.contains(point) &&
                !(penPanel != nil && penBubble.frame.contains(point))
        }
        guard gestureRecognizer.view === floatingBar else { return true }
        // Color scroller/swatches own ALL their touches, including short lists,
        // reorder holds and the plus button. Never arm docking over colors.
        let point = touch.location(in: penDock.colorsScroll)
        guard penDock.isHidden || !penDock.colorsScroll.bounds.contains(point) else { return false }
        return true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let canvasPinch, gestureRecognizer === canvasPinch {
            return activePencil == nil && scrubOriginal == nil
        }
        return true
    }

    @objc private func dragFloating(_ hold: DockDragRecognizer) {
        let point = hold.fingerLocation(in: self)
        switch hold.state {
        case .began:
            dockHoldOrigin = hold.initialLocation(in: self)
            dockHoldCenter = floatingBar.layer.presentation()?.position ?? floatingBar.center
            dockGripOffset = CGPoint(x: dockHoldCenter.x - dockHoldOrigin.x,
                                      y: dockHoldCenter.y - dockHoldOrigin.y)
            lastPreviewDock = floatingDock
            dockPreviewSquare = false
            dockPreviewEdge = floatingDock
            dockFingerPoint = point
            dockFollowLink?.invalidate()
            dockFollowLink = nil
            dockPreviewWaitingForMotion = false
            draggingFloating = false
            floatingBar.layer.shadowOpacity = 0.31 // Armed, not moving yet.
        case .changed:
            let dx = point.x - dockHoldOrigin.x, dy = point.y - dockHoldOrigin.y
            let distance = hypot(dx, dy)
            let threshold: CGFloat = 32
            guard distance > threshold || draggingFloating else { return }
            if !draggingFloating {
                closePenPanel(animated: true)
                closePopover(animated: true)
                closePreparedPanel(restoreTool: false)
                draggingFloating = true
            }
            let region = dockingRegion(at: point)
            if let region { lastPreviewDock = region }
            let square = region == nil
            let previewEdge = region ?? lastPreviewDock
            // Resizing the dock on every moved sample restarts its children'
            // layout animations; only change the geometry at zone crossings.
            if square != dockPreviewSquare || previewEdge != dockPreviewEdge {
                // The square follows the Pencil directly. On its return to a
                // dock preview, rebase at the current input and discard the
                // old grip offset so the bar cannot drift toward a stale spot.
                let wasSquare = dockPreviewSquare
                if wasSquare && !square { dockGripOffset = .zero }
                dockPreviewWaitingForMotion = wasSquare && !square
                dockPreviewHoldPoint = point
                dockFollowLink?.invalidate()
                dockFollowLink = nil
                dockPreviewSquare = square
                dockPreviewEdge = previewEdge
                configureFloating(square: square, edge: previewEdge)
                if wasSquare && !square {
                    // Re-entry is an instantaneous size/orientation swap at
                    // the current Pencil point; only later finger motion may
                    // start the existing proportional glide.
                    setDockCenterImmediately(point)
                }
            }
            dockFingerPoint = point
            if square {
                // The square sits under the tip immediately, without a
                // trailing position animation.
                setDockCenterImmediately(point)
            } else {
                if dockPreviewWaitingForMotion {
                    // Capture the *transition* contact once. No timer moves the
                    // preview to the original grip until a NEW, deliberate drag.
                    setDockCenterImmediately(dockPreviewHoldPoint)
                    guard hypot(point.x - dockPreviewHoldPoint.x,
                                point.y - dockPreviewHoldPoint.y) > 18 else { break }
                    dockPreviewWaitingForMotion = false
                }
                if dockFollowLink == nil {
                    dockFollowTime = CACurrentMediaTime()
                    let link = CADisplayLink(target: self, selector: #selector(followDockFinger(_:)))
                    link.add(to: .main, forMode: .common)
                    dockFollowLink = link
                }
                // No synchronous movement: only the next display frame glides.
            }
        case .ended, .cancelled, .failed:
            floatingBar.layer.shadowOpacity = 0.20
            dockFollowLink?.invalidate()
            dockFollowLink = nil
            dockPreviewWaitingForMotion = false
            guard draggingFloating else { return }
            draggingFloating = false
            floatingDock = hold.state == .ended
                ? (dockingRegion(at: point) ?? lastPreviewDock) : lastPreviewDock
            let destination = dockCenter(floatingDock)
            UserDefaults.standard.set(floatingDock.rawValue, forKey: PreferenceKey.dock)
            floatingBar.layer.removeAllAnimations()
            dockSettleAnimation = true
            configureFloating(square: false, edge: floatingDock)
            UIView.animate(withDuration: 0.32, delay: 0,
                           usingSpringWithDamping: 0.83, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.floatingBar.center = destination
            } completion: { _ in
                self.dockSettleAnimation = false
                self.setNeedsLayout()
            }
        default: break
        }
    }

    @objc private func followDockFinger(_ link: CADisplayLink) {
        guard draggingFloating, !dockPreviewSquare else { return }
        guard !dockPreviewWaitingForMotion else { return }
        let now = CACurrentMediaTime()
        let dt = min(0.05, max(0, now - dockFollowTime))
        dockFollowTime = now
        // One critically damped follower for BOTH the finger and grip offset:
        // the old code eased only the offset and jumped to each new touch sample.
        let step = 1 - exp(-dt / 0.10)
        let goal = CGPoint(x: dockFingerPoint.x + dockGripOffset.x,
                           y: dockFingerPoint.y + dockGripOffset.y)
        UIView.performWithoutAnimation {
            let current = floatingBar.center
            floatingBar.center = CGPoint(x: current.x + (goal.x - current.x) * step,
                                         y: current.y + (goal.y - current.y) * step)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let radius = barCornerRadius // Softer outward quarter-arcs, still tangent to the flat edge.
        let statusInset = max(38, max(safeAreaInsets.top, window?.safeAreaInsets.top ?? 0) + 6)
        let upperHeight = upperGreenBaseHeight + statusInset
        let toolbarHeight = upperHeight + secondBarHeight
        barContainer.frame = CGRect(x: 0, y: 0, width: bounds.width,
                                    height: toolbarHeight + radius)
        upperBar.frame = CGRect(x: 0, y: 0, width: bounds.width,
                                height: upperHeight + radius)
        lowerBar.frame = CGRect(x: 0, y: upperHeight,
                                width: bounds.width, height: secondBarHeight + radius)
        upperShape.frame = upperBar.bounds
        lowerShape.frame = lowerBar.bounds
        upperShape.path = outwardBarPath(width: bounds.width, height: upperHeight,
                                         radius: radius).cgPath
        lowerShape.path = outwardBarPath(width: bounds.width, height: secondBarHeight,
                                         radius: radius).cgPath
        let buttonSize: CGFloat = 42
        let barButtonY: CGFloat = 4 // Real visual breathing room above and below the gray tile.
        for (index, button) in bar2Left.enumerated() {
            button.frame = CGRect(x: 13 + CGFloat(index) * 43, y: barButtonY,
                                  width: buttonSize, height: buttonSize - 4)
        }
        for (index, button) in bar2Right.enumerated() {
            button.frame = CGRect(x: bounds.width - 13 - CGFloat(bar2Right.count - index) * 43,
                                  y: barButtonY, width: buttonSize, height: buttonSize - 4)
        }
        homeButton.frame = CGRect(x: 15, y: statusInset - 4, width: 32, height: 32)
        // All nine tools share one centered row and one tile, with equal gaps.
        // Narrow portrait iPads use 36pt targets so no tool hides behind the
        // navigation buttons; the active Lasso/Laser can still widen.
        if !animatingToolRow {
        let toolSide: CGFloat = bounds.width < 860 ? 36 : 42
        let gap: CGFloat = bounds.width < 860 ? 3 : 5
        let lassoWidth: CGFloat = tool == .lasso && preparedTool == nil ? 56 : toolSide
        let laserWidth: CGFloat = preparedTool == .laser ? 56 : toolSide
        let total = lassoWidth + laserWidth + toolSide * 7 + gap * 9
        var x = (bounds.width - total) / 2
        let y = (secondBarHeight - toolSide) / 2
        if !animatingLassoWidth { lassoButton.frame = CGRect(x: x, y: y, width: lassoWidth, height: toolSide) }
        x += lassoWidth + 2 * gap
        penButton.frame = CGRect(x: x, y: y, width: toolSide, height: toolSide)
        x += toolSide + gap
        eraserButton.frame = CGRect(x: x, y: y, width: toolSide, height: toolSide)
        x += toolSide + gap
        for (index, (kind, button)) in preparedButtons.enumerated() {
            let width = kind == .laser ? laserWidth : toolSide
            button.iconTrailingSpace = kind == .laser && preparedTool == .laser ? 17 : 0
            if kind != .laser || !animatingLaserWidth {
                button.frame = CGRect(x: x, y: y, width: width, height: toolSide)
                preparedHoverFrames[index].frame = button.frame.insetBy(dx: 1, dy: 1)
            }
            if kind == .laser && !animatingLaserWidth {
                laserChevron.frame = CGRect(x: width - 20, y: (toolSide - 12) / 2,
                                            width: 12, height: 12)
            }
            x += width + gap
        }
        if !animatingLassoWidth {
            lassoChevron.frame = CGRect(x: lassoWidth - 18, y: (toolSide - 12) / 2,
                                        width: 12, height: 12)
        }
        lassoDivider.isHidden = false
        lassoDivider.frame = CGRect(x: penButton.frame.minX - gap - 0.5,
                                   y: 9, width: 1, height: 28)
        if !animatingLassoWidth {
            lassoHoverFrame.frame = CGRect(x: lassoButton.frame.midX - 20, y: 2,
                                           width: 40, height: 40)
        }
        penHoverFrame.frame = penButton.frame.insetBy(dx: 1, dy: 1)
        eraserHoverFrame.frame = eraserButton.frame.insetBy(dx: 1, dy: 1)
        let selectedButton = preparedTool.flatMap { kind in
            preparedButtons.first(where: { $0.0 == kind })?.1
        } ?? (tool == .lasso ? lassoButton : tool == .eraser ? eraserButton : penButton)
        if !animatingSelectedTile {
            selectedTile.frame = selectedButton.frame.insetBy(dx: 1, dy: 1)
        }
        selectedTile.isHidden = false
        }
        // Fixed 2:1 sibling of the movable bar; never receives the dock pan.
        let historyWidth = 2 * barHeight
        if scrubOriginal == nil && !restoringHistoryBar {
            historyBar.frame = CGRect(x: 12, y: dockCenter(.top).y - barHeight / 2,
                                      width: historyWidth, height: barHeight)
        }
        let historyButtonSize: CGFloat = 34 // Hit target stays large; artwork is 21pt.
        let historyGap: CGFloat = 8
        let historyStart = (historyWidth - 2 * historyButtonSize - historyGap) / 2
        if scrubOriginal == nil && !restoringHistoryBar {
            undoButton.frame = CGRect(x: historyStart, y: (barHeight - historyButtonSize) / 2,
                                      width: historyButtonSize, height: historyButtonSize)
            redoButton.frame = CGRect(x: historyStart + historyButtonSize + historyGap,
                                      y: (barHeight - historyButtonSize) / 2,
                                      width: historyButtonSize, height: historyButtonSize)
        }
        if !draggingFloating && tool != .lasso {
            configureFloating(square: false, edge: floatingDock)
            if !animatingFloatingVisibility && !dockSettleAnimation {
                floatingBar.center = floatingHidden ? offscreenCenter(for: floatingDock) : dockCenter(floatingDock)
            }
        }
        historyBar.layer.shadowPath = UIBezierPath(roundedRect: historyBar.bounds,
            cornerRadius: 12).cgPath
        if tool == .lasso || (preparedTool != nil && !preparedTool!.hasEmptyDock) {
            floatingBar.isHidden = true
        }
        if openPopover != nil { positionPopover(animated: false) }
        if penPanel != nil { layoutPenPanel(animated: false) }
        refreshFloatingIcon()
        selectionOverlay.frame = bounds
        copyNotice.frame = CGRect(x: bounds.midX - 72, y: bounds.midY - 23,
                                  width: 144, height: 46)
        hoverOverlay.frame = bounds
        previewOverlay.frame = bounds
        laserOverlay.frame = bounds
        if preparedPanelKind != nil { layoutPreparedPanel() }
        if !undoTimeline.isHidden && !restoringHistoryBar { layoutUndoTimeline() }
        // Never recompute/recenter the page because the accessory has moved.
        // Only a real viewport/safe-area change may alter the paper geometry.
        if canvasLayoutSize != bounds.size || canvasLayoutStatusInset != statusInset ||
           canvasLayoutBottomInset != safeAreaInsets.bottom {
            canvasLayoutSize = bounds.size
            canvasLayoutStatusInset = statusInset
            canvasLayoutBottomInset = safeAreaInsets.bottom
            // Bar 3 is an overlay, not a permanent dead strip in the page.
            // In Lasso mode its old height remains drawable when the bar hides.
            let paperTop = upperGreenBaseHeight + secondBarHeight + statusInset + 3
            canvasRect = CGRect(x: 0, y: paperTop, width: bounds.width,
                                height: max(0, bounds.height - paperTop - safeAreaInsets.bottom))
            let availableWidth = max(1, canvasRect.width - 64)
            let availableHeight = max(1, canvasRect.height - 58)
            let width = min(availableWidth, availableHeight * 148 / 210)
            pageSize = CGSize(width: width, height: width * 210 / 148)
            if fingers.isEmpty { pan = constrained(pan); gesturePan = pan }
            rebuildInkLayers(rebuildIndex: false)
            setNeedsDisplay()
            updateHoverCursor()
        }
#if DEBUG
        updatePerfHUDFrame()
#endif
        updateLaserVisibleRegion()
        updateSelectionOverlay()
    }

    private var inkWidth: CGFloat {
        max(0.7, CGFloat(penSettings.options(activePenFamily).sizes[
            penSettings.options(activePenFamily).activeSize] / 148) * pageFrame.width)
    }
    private var eraserRadius: CGFloat { eraserRadiusInPage * pageFrame.width }

    private var pageFrame: CGRect {
        CGRect(x: canvasRect.midX + pan.x - pageSize.width * zoom / 2,
               y: canvasRect.midY + pan.y - pageSize.height * zoom / 2,
               width: pageSize.width * zoom, height: pageSize.height * zoom)
    }

    private func smoothStroke(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count >= 4 else { return points }
        var result = points
        // Two gentle Gaussian passes eliminate high-frequency pencil jitter.
        // Keep both endpoints fixed; cap displacement so deliberate corners
        // and small handwriting details are not rounded out of existence.
        for _ in 0..<2 {
            var next = result
            for i in 1..<(points.count - 1) {
                let a = result[max(0, i - 2)]
                let b = result[i - 1]
                let c = result[i]
                let d = result[i + 1]
                let e = result[min(result.count - 1, i + 2)]
                let average = CGPoint(x: (a.x + 4*b.x + 6*c.x + 4*d.x + e.x) / 16,
                                      y: (a.y + 4*b.y + 6*c.y + 4*d.y + e.y) / 16)
                let dx = average.x - c.x, dy = average.y - c.y
                let distance = hypot(dx, dy)
                let weight = min(1, (1.8 * zoom) / max(0.0001, distance))
                next[i] = CGPoint(x: c.x + dx * weight, y: c.y + dy * weight)
            }
            result = next
        }
        return result
    }

    override func draw(_ rect: CGRect) {
#if DEBUG
        let perfStart = CACurrentMediaTime()
        defer {
            record(&drawTimes, since: perfStart)
            updatePerfHUD()
        }
#endif
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        pendingInkRect = .null
        let dark = traitCollection.userInterfaceStyle == .dark
        (dark ? UIColor(red: 0.065, green: 0.077, blue: 0.071, alpha: 1)
              : UIColor(red: 0.92, green: 0.93, blue: 0.92, alpha: 1)).setFill()
        ctx.fill(rect)
        guard pageSize.width > 0 else { return }
        let frame = pageFrame
        let paperZone = frame.insetBy(dx: -28, dy: -28)
        if rect.intersects(paperZone) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 9), blur: 22,
                          color: UIColor.black.withAlphaComponent(dark ? 0.55 : 0.21).cgColor)
            UIColor.white.setFill() // The sheet remains white even in Dark Mode.
            ctx.fill(frame)
            ctx.restoreGState()
        }

        drawCachedInk(in: ctx, frame: frame, dirty: rect)
    }

    private func drawCachedInk(in ctx: CGContext, frame: CGRect, dirty: CGRect) {
#if DEBUG
        let previousTracking = countingInkRendersForFrame
        countingInkRendersForFrame = true
        inkRenderCountThisFrame = 0
        inkRenderBoundThisFrame = page.strokes.count + 4
        defer {
            countingInkRendersForFrame = previousTracking
            assert(inkRenderCountThisFrame <= inkRenderBoundThisFrame,
                   "Per-frame renderInk bound exceeded: \(inkRenderCountThisFrame) > \(inkRenderBoundThisFrame)")
        }
        // The audit cannot fabricate UIKit's private UITouch; force the exact
        // limited eraser-render call while leaving the document/tool untouched.
        if debugAuditEraserDrawing {
            inkRenderBoundThisFrame = candidateStrokeCount(near: dirty) + 2
            drawInk(in: ctx, frame: frame, includePredictedGhost: true,
                    limitedTo: dirty)
            return
        }
#endif
        if activePencil != nil && tool == .eraser {
#if DEBUG
            inkRenderBoundThisFrame = candidateStrokeCount(near: dirty) + 2
#endif
            drawInk(in: ctx, frame: frame, includePredictedGhost: true,
                    limitedTo: dirty)
            return
        }
#if DEBUG
        let selectionLive = transformTouch != nil || debugAuditSelectionDrawing
#else
        let selectionLive = transformTouch != nil
#endif
        if selectionLive {
            guard !liveEditNeedsFullPage, let base = selectionBaseLayers,
                  selectionBaseStrokeCount == transformBefore.count,
                  selectionBaseSize.width > 0, selectionBaseScale > 0 else {
                // Only a base invalidated mid-transform can require this safe
                // fallback; setup refuses to start a drag without a regional base.
                liveEditNeedsFullPage = true
#if DEBUG
                inkRenderBoundThisFrame = page.strokes.count * 2 + 8
#endif
                drawInk(in: ctx, frame: frame, includePredictedGhost: true)
                return
            }
#if DEBUG
            inkRenderBoundThisFrame = transformIndices.count * 2 + 2
#endif
            drawCachedLayerContents(base, in: ctx, frame: frame, dirty: dirty,
                                    rasterSize: selectionBaseSize)
            let live = dirty.intersection(liveEditRegion.isNull ? transformLiveBounds : liveEditRegion)
            if !live.isNull && !live.isEmpty {
                drawTransformLiveInk(in: ctx, frame: frame, dirty: live)
            }
            return
        }
        if let original = scrubOriginal {
            guard !liveEditNeedsFullPage, inkLayerCount == original.count, inkLayerSize.width > 0,
                  inkLayerScale > 0 else {
                // Reorders/unusable stroke bounds invalidate regional compositing;
                // an invalidated raster cache likewise has no safe base pixels.
                liveEditNeedsFullPage = true
#if DEBUG
                inkRenderBoundThisFrame = page.strokes.count * 2 + 8
#endif
                drawInk(in: ctx, frame: frame, includePredictedGhost: true)
                return
            }
#if DEBUG
            inkRenderBoundThisFrame = liveEditRegion.isNull ? 0 :
                candidateStrokeCount(near: liveEditRegion) + 2
#endif
            drawCachedLayerContents(inkLayers, in: ctx, frame: frame, dirty: dirty,
                                    rasterSize: inkLayerSize)
            let edited = dirty.intersection(liveEditRegion).intersection(frame)
            if !edited.isNull && !edited.isEmpty {
                ctx.saveGState()
                ctx.clip(to: edited)
                // The view has already painted the opaque white sheet. Erase
                // the unchanged cached pixels only inside the scrub diff.
                UIColor.white.setFill()
                ctx.fill(edited)
                drawInk(in: ctx, frame: frame, includePredictedGhost: true,
                        limitedTo: liveEditRegion)
                ctx.restoreGState()
            }
            return
        }

        let writing = activePencil != nil && tool != .lasso
        let stableCount = max(0, page.strokes.count - (writing ? 1 : 0))
        let viewportMotion = recognizerPinching || fingers.count >= 2 || spring != nil ||
            viewportCacheNeedsRebuild
        if viewportMotion {
            if !liveEditNeedsFullPage, inkLayerCount == stableCount, inkLayerSize.width > 0,
               inkLayerScale > 0, frame.width > 0, frame.height > 0 {
                // Pinch, pan, and spring scale the last baked pixels into the
                // current frame. Zoom never rerasterizes the retained strokes.
#if DEBUG
                inkRenderBoundThisFrame = 0
#endif
                drawCachedLayerContents(inkLayers, in: ctx, frame: frame, dirty: dirty,
                                        rasterSize: inkLayerSize)
                return
            }
            // A missing/stale cache (page load or failed layer allocation) has
            // no safe pixels to scale; only this invalid-cache escape is full-page.
            liveEditNeedsFullPage = true
#if DEBUG
            inkRenderBoundThisFrame = page.strokes.count * 2 + 8
#endif
            drawInk(in: ctx, frame: frame, includePredictedGhost: true)
            return
        }
        guard !liveEditNeedsFullPage, inkLayerCount == stableCount,
              inkLayerSize.width > 0, inkLayerSize.height > 0,
              inkLayerScale > 0, frame.width > 0, frame.height > 0 else {
            // Only an invalid retained surface uses this correctness escape.
            // A valid raster is scaled at every settled zoom level.
            liveEditNeedsFullPage = true
#if DEBUG
            inkRenderBoundThisFrame = page.strokes.count * 2 + 8
#endif
            drawInk(in: ctx, frame: frame, includePredictedGhost: true)
            return
        }
        liveEditNeedsFullPage = false
#if DEBUG
        inkRenderBoundThisFrame = writing ? 4 : 0
#endif
        ctx.saveGState()
        ctx.clip(to: frame.intersection(dirty))
        for layerIndex in 0...3 {
            if let layer = inkLayers[layerIndex] {
                drawCachedLayerContents([layer], in: ctx, frame: frame, dirty: dirty,
                                        rasterSize: inkLayerSize)
            }
            if writing, let current = page.strokes.last,
               inkLayer(for: current) == layerIndex {
                if tool == .drawShape, let shape = previewShape {
                    var preview = current
                    preview.setShape(shape)
                    renderInk(current, in: ctx, frame: frame, preview: false)
                    renderInk(preview, in: ctx, frame: frame, preview: true)
                } else {
                    renderInk(current, in: ctx, frame: frame, preview: false)
                }
            }
            if writing, let ghost = predictedGhostInk,
               inkLayer(for: ghost) == layerIndex {
                drawPredictedGhost(in: ctx, frame: frame)
            }
        }
        ctx.restoreGState()
    }

    private func candidateStrokeCount(near region: CGRect) -> Int {
        strokeIDs(near: region).count
    }

    private func indexedStrokes(for identifiers: Set<UUID>,
                                inLayer layer: Int? = nil) -> [InkStroke] {
        identifiers.compactMap { indexedStrokesByID[$0] }
            .filter { record in layer.map { record.layer == $0 } ?? true }
            .sorted {
                if $0.order == $1.order {
                    return $0.stroke.id.uuidString < $1.stroke.id.uuidString
                }
                return $0.order < $1.order
            }
            .map(\.stroke)
    }

    /// Resolve a stable ID to its current array slot by binary-searching order
    /// keys. Structural history edits do not rewrite every suffix position.
    private func pageIndex(of id: UUID) -> Int? {
        guard let order = indexedStrokesByID[id]?.order else { return nil }
        var lower = 0, upper = page.strokes.count
        while lower < upper {
            let middle = (lower + upper) / 2
            let middleStroke = page.strokes[middle]
            let middleOrder = indexedStrokesByID[middleStroke.id]?.order ??
                Double(middle) * strokeOrderStride
            if middleOrder < order { lower = middle + 1 }
            else { upper = middle }
        }
        guard page.strokes.indices.contains(lower), page.strokes[lower].id == id else { return nil }
        return lower
    }

    private func currentStroke(withID id: UUID) -> InkStroke? {
        if transformTouch != nil, let index = pageIndex(of: id) { return page.strokes[index] }
        return indexedStrokesByID[id]?.stroke
    }

    private func originalTransformStroke(withID id: UUID) -> InkStroke? {
        guard let index = pageIndex(of: id), transformBefore.indices.contains(index),
              transformBefore[index].id == id else { return nil }
        return transformBefore[index]
    }

    private func drawCachedLayerContents(_ layers: [CGLayer?], in ctx: CGContext,
                                         frame: CGRect, dirty: CGRect,
                                         rasterSize: CGSize) {
        guard rasterSize.width > 0, rasterSize.height > 0,
              frame.width > 0, frame.height > 0 else { return }
        let visible = frame.intersection(dirty)
        guard !visible.isNull, !visible.isEmpty else { return }
        ctx.saveGState()
        ctx.clip(to: visible)
        ctx.translateBy(x: frame.minX, y: frame.minY)
        ctx.scaleBy(x: frame.width / rasterSize.width,
                    y: frame.height / rasterSize.height)
        for layer in layers {
            if let layer { ctx.draw(layer, at: .zero) }
        }
        ctx.restoreGState()
    }

    private func drawTransformLiveInk(in ctx: CGContext, frame: CGRect, dirty: CGRect) {
        guard !dirty.isNull, !dirty.isEmpty else { return }
        var liveStrokes: [InkStroke] = []
        liveStrokes.reserveCapacity(transformIndices.count)
        for index in transformIndices where page.strokes.indices.contains(index) {
            let stroke = page.strokes[index]
            guard transformInkIDs.contains(stroke.id),
                  liveInkBounds(for: stroke, frame: frame).intersects(dirty) else { continue }
            liveStrokes.append(stroke)
        }
        guard !liveStrokes.isEmpty else { return }
        ctx.saveGState()
        ctx.clip(to: dirty.intersection(frame))
        for layer in 0...3 {
            if layer == 3 && dropTargetNoteID == nil && dragSourceNoteID != nil {
                for stroke in liveStrokes where stroke.noteParent != nil {
                    renderInk(stroke, in: ctx, frame: frame, preview: false)
                }
            }
            let layerStrokes = liveStrokes.filter { inkLayer(for: $0) == layer }
            for stroke in orderedLayerStrokes(layerStrokes, layer: layer) {
                if selectedIDs.contains(stroke.id) &&
                   (stroke.noteParent != nil || dropTargetNoteID != nil &&
                    StickyNoteGeometry.canAttach(stroke)) { continue }
                renderInk(stroke, in: ctx, frame: frame, preview: false)
            }
        }
        for stroke in liveStrokes where
            (stroke.noteParent != nil && dragSourceNoteID == nil) ||
            (dropTargetNoteID != nil && StickyNoteGeometry.canAttach(stroke)) {
            renderInk(stroke, in: ctx, frame: frame, preview: false)
        }
        ctx.restoreGState()
    }

    private func currentTransformLiveBounds(frame: CGRect) -> CGRect {
        var geometry = CGRect.null
        var largestPadding: CGFloat = 0
        for index in transformIndices where page.strokes.indices.contains(index) {
            let stroke = page.strokes[index]
            guard transformInkIDs.contains(stroke.id) else { continue }
            let bounds = liveInkGeometryBounds(for: stroke, frame: frame)
            if !bounds.isNull {
                geometry = geometry.isNull ? bounds : geometry.union(bounds)
                largestPadding = max(largestPadding, liveInkPadding(for: stroke, frame: frame))
            }
        }
        return geometry.isNull ? .null : geometry.insetBy(dx: -largestPadding, dy: -largestPadding)
    }

    private func currentTransformLiveBoundsInPage(frame: CGRect) -> CGRect {
        var geometry = CGRect.null
        var largestPadding: CGFloat = 0
        for id in transformInkIDs {
            guard let stroke = indexedStrokesByID[id]?.stroke else { continue }
            let bounds = liveInkGeometryBounds(for: stroke, frame: frame)
            if !bounds.isNull {
                geometry = geometry.isNull ? bounds : geometry.union(bounds)
                largestPadding = max(largestPadding, liveInkPadding(for: stroke, frame: frame))
            }
        }
        return geometry.isNull ? .null : geometry.insetBy(dx: -largestPadding, dy: -largestPadding)
    }

    /// Copy the retained page once at transform start, then repair only the
    /// selected contour's original bounds with nearby non-selected strokes.
    /// Touch-move frames thereafter draw this base plus only live selection ink.
    private func prepareSelectionBaseCache() -> Bool {
        let frame = pageFrame
        if inkLayerCount != page.strokes.count || inkLayerSize.width <= 0 ||
           inkLayerSize.height <= 0 || inkLayerScale <= 0 {
            // A stale cache is repaired before the transform. A valid raster at
            // another zoom is retained and scaled, never rebaked for the drag.
            rebuildInkLayers(rebuildIndex: false)
        }
        let size = inkLayerSize
        let scale = inkLayerScale
        guard inkLayerCount == page.strokes.count, size.width > 0,
              size.height > 0, scale > 0, frame.width > 0, frame.height > 0 else { return false }
        let liveBounds = currentTransformLiveBounds(frame: frame)
        let cacheFrame = CGRect(origin: .zero, size: size)
        let localRegion = currentTransformLiveBounds(frame: cacheFrame).intersection(cacheFrame)
        guard !liveBounds.isNull, !liveBounds.isEmpty,
              !localRegion.isNull, !localRegion.isEmpty else { return false }
        let identifiers = strokeIDs(near: liveBounds, includingAlways: true)
        var base: [CGLayer?] = [nil, nil, nil, nil]
        for layerIndex in 0...3 {
            let candidates = indexedStrokes(for: identifiers, inLayer: layerIndex).filter { stroke in
                !transformInkIDs.contains(stroke.id) &&
                    liveInkBounds(for: stroke, frame: cacheFrame).intersects(localRegion)
            }
            guard inkLayers[layerIndex] != nil || !candidates.isEmpty else { continue }
            guard let layer = makeInkLayer(size: size, scale: scale),
                  let bitmap = layer.context else { return false }
            if let baked = inkLayers[layerIndex] { bitmap.draw(baked, at: .zero) }
            bitmap.saveGState()
            bitmap.clip(to: localRegion)
            bitmap.clear(localRegion)
            prepareInkContext(bitmap)
            for stroke in orderedLayerStrokes(candidates, layer: layerIndex) {
                renderInk(stroke, in: bitmap, frame: cacheFrame, preview: false)
            }
            bitmap.restoreGState()
            base[layerIndex] = layer
        }
        selectionBaseLayers = base
        selectionBaseStrokeCount = page.strokes.count
        selectionBaseSize = size
        selectionBaseScale = scale
        transformBaseRegion = localRegion
        transformLiveBounds = liveBounds
        liveEditRegion = liveBounds
        liveEditNeedsFullPage = false
        return true
    }

    private func clearSelectionBaseCache() {
        selectionBaseLayers = nil
        selectionBaseStrokeCount = -1
        selectionBaseSize = .zero
        selectionBaseScale = 0
        transformBaseRegion = .null
        transformLiveBounds = .null
        transformInkIDs.removeAll(keepingCapacity: true)
        transformIndices.removeAll(keepingCapacity: true)
        liveEditRegion = .null
    }

    /// A small UIKit renderer supplies the same scale/color-space context used
    /// by UIGraphicsImageRenderer; the retained CGLayer owns the page surface.
    private func makeInkLayer(size: CGSize, scale: CGFloat) -> CGLayer? {
        guard size.width > 0, size.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = scale
        var created: CGLayer?
        let bootstrap = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1),
                                                format: format)
        _ = bootstrap.image { renderer in
            created = CGLayer(renderer.cgContext, size: size, auxiliaryInfo: nil)
        }
        guard let created, let bitmap = created.context else { return nil }
        bitmap.clear(CGRect(origin: .zero, size: size))
        return created
    }

    private func prepareInkContext(_ bitmap: CGContext) {
        bitmap.setAllowsAntialiasing(true)
        bitmap.setShouldAntialias(true)
        bitmap.setLineCap(.round)
        bitmap.setLineJoin(.round)
    }

    /// Rebuilds invalidated layers outside draw(); used for undo/edit/viewport changes.
    private func rebuildInkLayers(rebuildIndex: Bool = true) {
        if rebuildIndex { rebuildStrokeIndex() }
        commitStrokeToCache(nil)
        if inkLayerCount == page.strokes.count && inkLayerSize == pageFrame.size &&
           inkLayerScale == cacheScale(for: pageFrame.size) {
            viewportCacheNeedsRebuild = false
        }
    }

    private func cacheScale(for size: CGSize) -> CGFloat {
        let displayScale = window?.screen.scale ?? 2
        let maxDimension = max(size.width, size.height)
        guard maxDimension > 0 else { return displayScale }
        // Retain one bounded CGLayer surface instead of falling back to a full
        // page render. At extreme zoom cached ink may soften; live ink remains
        // rendered directly at the view's display scale.
        return min(displayScale, 4096 / maxDimension)
    }

    /// Incrementally paints one completed stroke into its persistent layer.
    /// A nil stroke rebuilds all layers after a non-append mutation.
    private func commitStrokeToCache(_ stroke: InkStroke?) {
#if DEBUG
        let perfStart = CACurrentMediaTime()
        defer {
            record(&commitTimes, since: perfStart)
            updatePerfHUD()
        }
#endif
        let frame = pageFrame
        let size = frame.size
        let scale = cacheScale(for: size)
        guard size.width > 0, size.height > 0 else {
            invalidateInkLayers()
            invalidateInk(bounds)
            return
        }
        let localFrame = CGRect(origin: .zero, size: size)
        let canAppend: Bool
        if let stroke, let last = page.strokes.last,
           last.id == stroke.id, inkLayerCount >= 0,
           inkLayerCount == page.strokes.count - 1,
           inkLayerSize == size, inkLayerScale == scale,
           inkLayer(for: stroke) != 3 {
            canAppend = true
        } else {
            canAppend = false
        }

        if canAppend, let stroke {
            let layerIndex = inkLayer(for: stroke)
            guard let layer = inkLayers[layerIndex] ?? makeInkLayer(size: size, scale: scale),
                  let bitmap = layer.context else {
                invalidateInkLayers()
                invalidateInk(bounds)
                return
            }
            let dirty = dirtyRect(for: stroke, frame: localFrame)
            bitmap.saveGState()
            bitmap.clip(to: dirty)
            prepareInkContext(bitmap)
            renderInk(stroke, in: bitmap, frame: localFrame, preview: false)
            bitmap.restoreGState()
            inkLayers[layerIndex] = layer
            inkLayerCount = page.strokes.count
            inkLayerSize = size
            inkLayerScale = scale
            liveEditNeedsFullPage = false
            invalidateInk(dirtyRect(for: stroke, frame: frame))
            return
        }

        // The persistent contexts keep every old pixel in place. Only this
        // rebuild path clears them; normal commits clip the new stroke itself.
        var rebuilt: [CGLayer?] = [nil, nil, nil, nil]
        for layerIndex in 0...3 {
            let strokes = layerBuckets[layerIndex].compactMap { indexedStrokesByID[$0]?.stroke }
            guard !strokes.isEmpty else { continue }
            guard let layer = makeInkLayer(size: size, scale: scale),
                  let bitmap = layer.context else {
                invalidateInkLayers()
                invalidateInk(bounds)
                return
            }
            prepareInkContext(bitmap)
            for item in orderedLayerStrokes(strokes, layer: layerIndex) {
                renderInk(item, in: bitmap, frame: localFrame, preview: false)
            }
            rebuilt[layerIndex] = layer
        }
        inkLayers = rebuilt
        inkLayerCount = page.strokes.count
        inkLayerSize = size
        inkLayerScale = scale
        liveEditNeedsFullPage = false
        invalidateInk(bounds)
    }

    private func orderedLayerStrokes(_ strokes: [InkStroke], layer: Int) -> [InkStroke] {
        guard layer == 3 else { return strokes }
        var result: [InkStroke] = []
        for note in strokes where note.isNote {
            result.append(note)
            result.append(contentsOf: strokes.filter { $0.noteParent == note.id })
        }
        return result
    }

    private func inkLayer(for stroke: InkStroke) -> Int {
        if stroke.isNote || stroke.noteParent != nil { return 3 }
        if stroke.tool == .highlighter { return 0 }
        if stroke.tool == .tape { return 2 }
        return 1
    }

    private func rebuildStrokeIndex() {
        indexedStrokesByID.removeAll(keepingCapacity: true)
        indexedStrokesByID.reserveCapacity(page.strokes.count)
        strokeBoundsCache.removeAll(keepingCapacity: true)
        strokeBoundsCache.reserveCapacity(page.strokes.count)
        spatialGrid.removeAll(keepingCapacity: true)
        spatialGridCellsByID.removeAll(keepingCapacity: true)
        spatialAlwaysIDs.removeAll(keepingCapacity: true)
        strokeChildrenByNote.removeAll(keepingCapacity: true)
        for layer in layerBuckets.indices { layerBuckets[layer].removeAll(keepingCapacity: true) }

        let referenceFrame = CGRect(origin: .zero,
            size: CGSize(width: spatialReferenceWidth,
                         height: spatialReferenceWidth * InkGeometry.pageAspect))
        for (index, stroke) in page.strokes.enumerated() {
            let layer = min(3, max(0, inkLayer(for: stroke)))
            let order = Double(index) * strokeOrderStride
            indexedStrokesByID[stroke.id] = IndexedStroke(stroke: stroke,
                                                           layer: layer, order: order)
            layerBuckets[layer].append(stroke.id)
            if let parentID = stroke.noteParent {
                strokeChildrenByNote[parentID, default: []].insert(stroke.id)
            }

            let bounds = sampleBounds(for: stroke)
            if let previous = strokeBoundsCache[stroke.id], !previous.isNull, !bounds.isNull {
                let minX = min(previous.minX, bounds.minX)
                let minY = min(previous.minY, bounds.minY)
                let maxX = max(previous.maxX, bounds.maxX)
                let maxY = max(previous.maxY, bounds.maxY)
                strokeBoundsCache[stroke.id] = CGRect(x: minX, y: minY,
                    width: maxX - minX, height: maxY - minY)
            } else if strokeBoundsCache[stroke.id] == nil || !bounds.isNull {
                strokeBoundsCache[stroke.id] = bounds
            }

            // Tape shadows and folds can extend beyond sample centers; keep
            // them in every dirty query. Note sheets are indexed by their
            // stored shape bounds like every other stroke.
            if stroke.tool == .tape { spatialAlwaysIDs.insert(stroke.id) }
            for key in spatialCells(for: stroke, referenceFrame: referenceFrame) {
                if !(spatialGrid[key]?.contains(stroke.id) ?? false) {
                    spatialGrid[key, default: []].append(stroke.id)
                }
                spatialGridCellsByID[stroke.id, default: []].insert(key)
            }
        }
        nextStrokeOrder = Double(page.strokes.count) * strokeOrderStride
        spatialGridStale = false
    }

    private func sampleBounds(for stroke: InkStroke) -> CGRect {
        // Notes are rendered from their stored shape; their sample array is
        // intentionally empty. Cache the real sheet bounds for eraser/query use.
        if stroke.isNote, stroke.shape != nil { return StickyNoteGeometry.rect(stroke) }
        guard let first = stroke.samples.first else { return .null }
        var minX = CGFloat(first.x), maxX = CGFloat(first.x)
        var minY = CGFloat(first.y), maxY = CGFloat(first.y)
        for sample in stroke.samples.dropFirst() {
            minX = min(minX, CGFloat(sample.x)); maxX = max(maxX, CGFloat(sample.x))
            minY = min(minY, CGFloat(sample.y)); maxY = max(maxY, CGFloat(sample.y))
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func cellKey(_ x: CGFloat, _ y: CGFloat) -> Int {
        let cx = Int(floor(x / spatialCell)), cy = Int(floor(y / spatialCell))
        return (cx &* 73_856_093) ^ (cy &* 19_349_663)
    }

    /// Store conservative canvas-space bounds. Notes render from shape geometry
    /// rather than samples; reserve 16pt around the sheet for folds and shadows.
    private func spatialBounds(for stroke: InkStroke, referenceFrame: CGRect) -> CGRect {
        let bounds = sampleBounds(for: stroke)
        guard !bounds.isNull else { return .null }
        let a = canvasPoint(Double(bounds.minX), Double(bounds.minY), frame: referenceFrame)
        let b = canvasPoint(Double(bounds.maxX), Double(bounds.maxY), frame: referenceFrame)
        let pad = stroke.isNote ? CGFloat(16) : inkPadding(for: stroke, frame: referenceFrame)
        let width = max(abs(b.x - a.x) + 2 * pad, inkWidth(for: stroke, frame: referenceFrame) * 4)
        let height = max(abs(b.y - a.y) + 2 * pad, inkWidth(for: stroke, frame: referenceFrame) * 4)
        return CGRect(x: (a.x + b.x - width) / 2,
                      y: (a.y + b.y - height) / 2, width: width, height: height)
    }

    private func spatialCells(for stroke: InkStroke, referenceFrame: CGRect) -> Set<Int> {
        let padded = spatialBounds(for: stroke, referenceFrame: referenceFrame)
        guard !padded.isNull, !padded.isEmpty else { return [] }
        let minCellX = Int(floor(padded.minX / spatialCell))
        let maxCellX = Int(floor(padded.maxX / spatialCell))
        let minCellY = Int(floor(padded.minY / spatialCell))
        let maxCellY = Int(floor(padded.maxY / spatialCell))
        var result: Set<Int> = []
        for cellY in minCellY...maxCellY {
            for cellX in minCellX...maxCellX {
                let centerX = (CGFloat(cellX) + 0.5) * spatialCell
                let centerY = (CGFloat(cellY) + 0.5) * spatialCell
                result.insert(cellKey(centerX, centerY))
            }
        }
        return result
    }

    /// Returns a conservative superset of IDs whose padded page bounds touch a
    /// canvas dirty rect. The query pad is 64 actual canvas points, converted
    /// to the same normalized 720pt reference coordinates used by the grid.
    private func strokeIDs(near canvasRect: CGRect) -> Set<UUID> {
        strokeIDs(near: canvasRect, includingAlways: true)
    }

    private func strokeIDs(near canvasRect: CGRect,
                           includingAlways: Bool) -> Set<UUID> {
        ensureSpatialGridCurrent()
        guard !canvasRect.isNull, !canvasRect.isEmpty else {
            return Set(indexedStrokesByID.keys)
        }
        let frame = pageFrame
        guard frame.width > 0, frame.height > 0 else {
            return Set(indexedStrokesByID.keys)
        }
        var result = includingAlways ? spatialAlwaysIDs : []
        let padded = canvasRect.insetBy(dx: -64, dy: -64)
        let scaleX = spatialReferenceWidth / frame.width
        let scaleY = spatialReferenceWidth * InkGeometry.pageAspect / frame.height
        let query = CGRect(
            x: (padded.minX - frame.minX) * scaleX,
            y: (padded.minY - frame.minY) * scaleY,
            width: padded.width * scaleX,
            height: padded.height * scaleY)
        let minCellX = Int(floor(query.minX / spatialCell))
        let maxCellX = Int(floor(query.maxX / spatialCell))
        let minCellY = Int(floor(query.minY / spatialCell))
        let maxCellY = Int(floor(query.maxY / spatialCell))
        for cellY in minCellY...maxCellY {
            for cellX in minCellX...maxCellX {
                let centerX = (CGFloat(cellX) + 0.5) * spatialCell
                let centerY = (CGFloat(cellY) + 0.5) * spatialCell
                if let ids = spatialGrid[cellKey(centerX, centerY)] {
                    result.formUnion(ids)
                }
            }
        }
        return result
    }

    private func ensureSpatialGridCurrent() {
        guard spatialGridStale else { return }
#if DEBUG
        print("spatialGridStale: rebuilding the stroke index before a spatial query")
#endif
        rebuildStrokeIndex()
    }

    private func rebuildAfterIndexFailure(_ reason: String) {
        spatialGridStale = true
#if DEBUG
        print("Incremental stroke-index invariant failed (\(reason)); full rebuild fallback")
#endif
        rebuildStrokeIndex()
    }

    private func removeSpatialEntries(for id: UUID) {
        for key in spatialGridCellsByID[id] ?? [] {
            guard var identifiers = spatialGrid[key] else { continue }
            identifiers.removeAll { $0 == id }
            if identifiers.isEmpty { spatialGrid.removeValue(forKey: key) }
            else { spatialGrid[key] = identifiers }
        }
        spatialGridCellsByID.removeValue(forKey: id)
        spatialAlwaysIDs.remove(id)
        strokeBoundsCache.removeValue(forKey: id)
    }

    private func refreshSpatialEntries(for identifiers: Set<UUID>) {
        let referenceFrame = CGRect(origin: .zero,
            size: CGSize(width: spatialReferenceWidth,
                         height: spatialReferenceWidth * InkGeometry.pageAspect))
        for id in identifiers {
            removeSpatialEntries(for: id)
            guard let record = indexedStrokesByID[id] else { continue }
            let stroke = record.stroke
            let bounds = sampleBounds(for: stroke)
            strokeBoundsCache[id] = bounds
            if stroke.tool == .tape { spatialAlwaysIDs.insert(id) }
            let cells = spatialCells(for: stroke, referenceFrame: referenceFrame)
            if !cells.isEmpty {
                spatialGridCellsByID[id] = cells
                for key in cells {
                    if !(spatialGrid[key]?.contains(id) ?? false) {
                        spatialGrid[key, default: []].append(id)
                    }
                }
            }
        }
    }

    private func removeLayerPosition(_ id: UUID, from layer: Int) {
        guard layerBuckets.indices.contains(layer),
              let position = layerBuckets[layer].firstIndex(of: id) else { return }
        layerBuckets[layer].remove(at: position)
    }

    private func insertLayerPosition(_ id: UUID, into layer: Int) {
        guard layerBuckets.indices.contains(layer),
              let order = indexedStrokesByID[id]?.order else { return }
        var bucket = layerBuckets[layer]
        var lower = 0, upper = bucket.count
        while lower < upper {
            let middle = (lower + upper) / 2
            let middleID = bucket[middle]
            let middleOrder = indexedStrokesByID[middleID]?.order ?? .greatestFiniteMagnitude
            let comesBefore = middleOrder == order
                ? middleID.uuidString < id.uuidString : middleOrder < order
            if comesBefore { lower = middle + 1 }
            else { upper = middle }
        }
        if lower == bucket.count || bucket[lower] != id { bucket.insert(id, at: lower) }
        layerBuckets[layer] = bucket
    }

    private func setIndexedStroke(_ stroke: InkStroke, order requestedOrder: Double? = nil) {
        let old = indexedStrokesByID[stroke.id]
        let nextOrder = requestedOrder ?? old?.order ?? nextStrokeOrder
        let nextLayer = min(3, max(0, inkLayer(for: stroke)))
        let layerPositionChanged: Bool
        if let old {
            layerPositionChanged = old.layer != nextLayer || old.order != nextOrder
            if layerPositionChanged { removeLayerPosition(stroke.id, from: old.layer) }
            if old.stroke.noteParent != stroke.noteParent,
               let oldParent = old.stroke.noteParent {
                strokeChildrenByNote[oldParent]?.remove(stroke.id)
                if strokeChildrenByNote[oldParent]?.isEmpty == true {
                    strokeChildrenByNote.removeValue(forKey: oldParent)
                }
            }
        } else {
            layerPositionChanged = true
        }
        indexedStrokesByID[stroke.id] = IndexedStroke(stroke: stroke,
                                                       layer: nextLayer, order: nextOrder)
        if let parentID = stroke.noteParent {
            strokeChildrenByNote[parentID, default: []].insert(stroke.id)
        }
        if layerPositionChanged { insertLayerPosition(stroke.id, into: nextLayer) }
        if nextOrder >= nextStrokeOrder {
            nextStrokeOrder = nextOrder + strokeOrderStride
        }
        refreshSpatialEntries(for: [stroke.id])
    }

    private func removeIndexedStroke(_ id: UUID) {
        if let old = indexedStrokesByID.removeValue(forKey: id) {
            removeLayerPosition(id, from: old.layer)
            if let parentID = old.stroke.noteParent {
                strokeChildrenByNote[parentID]?.remove(id)
                if strokeChildrenByNote[parentID]?.isEmpty == true {
                    strokeChildrenByNote.removeValue(forKey: parentID)
                }
            }
        }
        removeSpatialEntries(for: id)
    }

    /// Assign order keys only to inserted or moved strokes. Unchanged IDs keep
    /// their keys across array insertions/removals, so a one-stroke history diff
    /// does not renumber the entire page suffix.
    private func orderKeys(in target: [InkStroke], positions: Set<Int>,
                           rekeyIDs: Set<UUID>) -> [UUID: Double]? {
        guard !rekeyIDs.isEmpty else { return [:] }
        let orderedPositions = positions.filter {
            target.indices.contains($0) && rekeyIDs.contains(target[$0].id)
        }.sorted()
        guard Set(orderedPositions.map { target[$0].id }) == rekeyIDs else { return nil }
        var result: [UUID: Double] = [:]
        var cursor = 0
        while cursor < orderedPositions.count {
            let firstPosition = orderedPositions[cursor]
            var end = cursor
            while end + 1 < orderedPositions.count,
                  orderedPositions[end + 1] == orderedPositions[end] + 1 { end += 1 }
            let count = end - cursor + 1
            var leftIndex = firstPosition - 1
            while leftIndex >= 0 && rekeyIDs.contains(target[leftIndex].id) { leftIndex -= 1 }
            let lastPosition = orderedPositions[end]
            var rightIndex = lastPosition + 1
            while rightIndex < target.count && rekeyIDs.contains(target[rightIndex].id) {
                rightIndex += 1
            }
            let leftKey = leftIndex >= 0
                ? indexedStrokesByID[target[leftIndex].id]?.order : nil
            let rightKey = rightIndex < target.count
                ? indexedStrokesByID[target[rightIndex].id]?.order : nil
            if let leftKey, let rightKey {
                let step = (rightKey - leftKey) / Double(count + 1)
                guard step > 0.000001 else { return nil }
                for offset in 0..<count {
                    let id = target[orderedPositions[cursor + offset]].id
                    result[id] = leftKey + step * Double(offset + 1)
                }
            } else if let leftKey {
                for offset in 0..<count {
                    let id = target[orderedPositions[cursor + offset]].id
                    result[id] = leftKey + strokeOrderStride * Double(offset + 1)
                }
            } else if let rightKey {
                for offset in 0..<count {
                    let id = target[orderedPositions[cursor + offset]].id
                    result[id] = rightKey - strokeOrderStride * Double(count - offset)
                }
            } else {
                for offset in 0..<count {
                    let id = target[orderedPositions[cursor + offset]].id
                    result[id] = Double(orderedPositions[cursor + offset]) * strokeOrderStride
                }
            }
            cursor = end + 1
        }
        return result
    }

    /// Refresh geometry/index metadata for a bounded set of IDs. Supplying the
    /// changed values avoids searching the page array for each ID.
    private func refreshStrokeIndex(for identifiers: Set<UUID>,
                                    using changedStrokes: [InkStroke]) {
        guard !identifiers.isEmpty else { return }
        for stroke in changedStrokes where identifiers.contains(stroke.id) {
            setIndexedStroke(stroke)
        }
#if DEBUG
        debugCheckStrokeIndexConsistency(for: identifiers)
#endif
    }

    private func appendStrokeAndIndex(_ stroke: InkStroke) {
        page.strokes.append(stroke)
        setIndexedStroke(stroke, order: nextStrokeOrder)
#if DEBUG
        debugCheckStrokeIndexConsistency(for: [stroke.id])
#endif
    }

    /// Reconcile a page snapshot by updating only IDs in the stored diff. Stable
    /// order keys make append, erase, undo, redo and scrub index work O(diff).
    private func synchronizeStrokeIndex(from before: [InkStroke],
                                        changedIDs: Set<UUID>,
                                        changedIndices: Set<Int>? = nil,
                                        historySourceIndices: Set<Int>? = nil,
                                        historyTargetIndices: Set<Int>? = nil,
                                        historyOrderChanged: Bool = false) {
        let after = page.strokes
        let sourcePositions: Set<Int>
        let targetPositions: Set<Int>
        let affectedIDs: Set<UUID>
        let orderChanged: Bool
        if let source = historySourceIndices, let target = historyTargetIndices {
            sourcePositions = source
            targetPositions = target
            affectedIDs = changedIDs
            orderChanged = historyOrderChanged
        } else if let changedIndices, before.count == after.count {
            sourcePositions = changedIndices
            targetPositions = changedIndices
            affectedIDs = changedIDs
            orderChanged = false
        } else {
            // This compatibility path is for older non-history mutations that
            // have not yet supplied an explicit delta. History transitions and
            // eraser updates always pass positions and never enter this scan.
            let delta = HistoryEntry(before: before, after: after)
            sourcePositions = delta.changedBeforeIndices
            targetPositions = delta.changedAfterIndices
            affectedIDs = delta.changedIDs
            orderChanged = delta.idOrderChanged
        }
        var indexedIDs = affectedIDs
        for index in sourcePositions where before.indices.contains(index) {
            indexedIDs.insert(before[index].id)
        }
        for index in targetPositions where after.indices.contains(index) {
            indexedIDs.insert(after[index].id)
        }
        var targetStrokes: [UUID: InkStroke] = [:]
        for index in targetPositions where after.indices.contains(index) {
            let stroke = after[index]
            if indexedIDs.contains(stroke.id) { targetStrokes[stroke.id] = stroke }
        }
        let removedIDs = indexedIDs.subtracting(targetStrokes.keys)
        for id in removedIDs { removeIndexedStroke(id) }

        var rekeyIDs = Set(targetStrokes.keys.filter { indexedStrokesByID[$0] == nil })
        if orderChanged { rekeyIDs.formUnion(targetStrokes.keys) }
        var keys = orderKeys(in: after, positions: targetPositions, rekeyIDs: rekeyIDs)
        if keys == nil {
            // Extremely dense repeated reorders can exhaust a fractional gap.
            // Rebalance is a rare recovery path; ordinary history remains O(diff).
            rebuildStrokeIndex()
            return
        }
        for (id, stroke) in targetStrokes {
            setIndexedStroke(stroke, order: keys?[id])
        }
#if DEBUG
        debugCheckStrokeIndexConsistency(for: indexedIDs)
#endif
    }

#if DEBUG
    private func debugCheckStrokeIndexConsistency(for identifiers: Set<UUID>) {
        let referenceFrame = CGRect(origin: .zero,
            size: CGSize(width: spatialReferenceWidth,
                         height: spatialReferenceWidth * InkGeometry.pageAspect))
        for id in identifiers {
            guard let record = indexedStrokesByID[id] else {
                if spatialGridCellsByID[id] != nil || strokeBoundsCache[id] != nil {
                    spatialGridStale = true
                    rebuildStrokeIndex()
                }
                continue
            }
            let stroke = record.stroke
            let bounds = sampleBounds(for: stroke)
            let expectedCells = spatialCells(for: stroke, referenceFrame: referenceFrame)
            let expectedAlways = stroke.tool == .tape
            guard let pagePosition = pageIndex(of: id),
                  page.strokes.indices.contains(pagePosition),
                  page.strokes[pagePosition].id == id,
                  strokeBoundsCache[id] == bounds,
                  (spatialGridCellsByID[id] ?? []) == expectedCells,
                  expectedCells.allSatisfy({ spatialGrid[$0]?.contains(id) == true }),
                  spatialAlwaysIDs.contains(id) == expectedAlways,
                  record.layer == min(3, max(0, inkLayer(for: stroke))),
                  layerBuckets[record.layer].contains(id) else {
                spatialGridStale = true
                print("DEBUG stroke index mismatch for \(id); full rebuild fallback")
                rebuildStrokeIndex()
                return
            }
        }
    }
#endif

    // One renderer for the canvas and the screenshot: no UI chrome/handles are
    // captured in the exported paper image.
    private func drawInk(in ctx: CGContext, frame: CGRect,
                         includePredictedGhost: Bool = false,
                         limitedTo dirty: CGRect? = nil) {
        var renderBuckets: [[InkStroke]] = [[], [], [], []]
        if let dirty {
            let candidateIDs = strokeIDs(near: dirty)
            for stroke in indexedStrokes(for: candidateIDs) {
                renderBuckets[min(3, max(0, inkLayer(for: stroke)))].append(stroke)
            }
        } else {
            // Full-render fallbacks (and screenshots) must observe in-flight
            // edits that intentionally have not been written back to the index.
            for stroke in page.strokes {
                renderBuckets[min(3, max(0, inkLayer(for: stroke)))].append(stroke)
            }
        }
        ctx.saveGState()
        ctx.clip(to: frame)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        // Stable layers irrespective of user ordering: marker below all ink,
        // tape above pencil and ballpoint. Front/back only reorders a layer.
        for layer in 0...3 {
            if layer == 3 && transformTouch != nil && dropTargetNoteID == nil &&
               dragSourceNoteID != nil {
                for ink in selectedStrokes where ink.noteParent != nil {
                    renderInk(ink, in: ctx, frame: frame, preview: false)
                }
            }
            let strokes = renderBuckets[layer]
            for stroke in orderedLayerStrokes(strokes, layer: layer) {
                // During transfer, selected ink floats above all notes. Its
                // original parent remains unchanged until touch-up/Undo.
                if transformTouch != nil && selectedIDs.contains(stroke.id) &&
                   (stroke.noteParent != nil || dropTargetNoteID != nil &&
                    StickyNoteGeometry.canAttach(stroke)) { continue }
                if stroke.id == page.strokes.last?.id, tool == .drawShape,
                   activePencil != nil, let shape = previewShape {
                    var preview = stroke
                    preview.setShape(shape)
                    renderInk(stroke, in: ctx, frame: frame, preview: false)
                    renderInk(preview, in: ctx, frame: frame, preview: true)
                } else { renderInk(stroke, in: ctx, frame: frame, preview: false) }
            }
            if includePredictedGhost, let ghost = predictedGhostInk,
               inkLayer(for: ghost) == layer {
                drawPredictedGhost(in: ctx, frame: frame)
            }
        }
        if transformTouch != nil {
            for ink in selectedStrokes where
                (ink.noteParent != nil && dragSourceNoteID == nil) ||
                (dropTargetNoteID != nil && StickyNoteGeometry.canAttach(ink)) {
                renderInk(ink, in: ctx, frame: frame, preview: false)
            }
        }
        ctx.restoreGState()
    }

    private func noteFoldSize(_ rect: CGRect, collapsed: Bool) -> CGFloat {
        min((collapsed ? 9 : 13) * pageFrame.width / 720,
            rect.width / 3, rect.height / 3)
    }

    private func notePath(_ rect: CGRect, collapsed: Bool) -> UIBezierPath {
        let corner: CGFloat = min((collapsed ? 4 : 9) * pageFrame.width / 720,
                                  rect.width / 4, rect.height / 4)
        // Both states retain a continuous rounded sheet. The folded triangle
        // is a shaded overlay, never a complementary cutout in the paper.
        return UIBezierPath(roundedRect: rect, cornerRadius: corner)
    }

    private func renderInk(_ stroke: InkStroke, in ctx: CGContext,
                           frame: CGRect, preview: Bool, opacity: CGFloat = 1) {
#if DEBUG
        if countingInkRendersForFrame { inkRenderCountThisFrame += 1 }
#endif
        // Parent ownership is decided on touch-down. Preserve samples beyond
        // the note edges, but never paint them beyond the expanded note.
        ctx.saveGState()
        defer { ctx.restoreGState() }
        // Preview the *effective* parent during a drag, not the stale
        // stored parent. A target note clips immediately; outside shows the
        // whole ink until it is committed to the paper on release.
        let transferring = transformTouch != nil && selectedIDs.contains(stroke.id) &&
            (dropTargetNoteID != nil || dragSourceNoteID != nil)
        let parentID = transferring ? dropTargetNoteID : stroke.noteParent
        if let parentID {
            guard let parent = currentStroke(withID: parentID),
                  parent.isNote, !parent.noteCollapsed else { return }
            let box = StickyNoteGeometry.rect(parent)
            let clip = CGRect(x: frame.minX + box.minX * frame.width,
                              y: frame.minY + box.minY * frame.height,
                              width: box.width * frame.width, height: box.height * frame.height)
            ctx.addPath(notePath(clip, collapsed: false).cgPath)
            ctx.clip(using: .evenOdd)
        }
        let appearance = stroke.appearance
        let color = PenPalette.color(appearance.color)
        if stroke.isNote {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            let foldedColor = UIColor(red: red * 0.78, green: green * 0.78,
                                      blue: blue * 0.78, alpha: 1)
            let box = StickyNoteGeometry.rect(stroke)
            let noteRect = CGRect(x: frame.minX + box.minX * frame.width,
                y: frame.minY + box.minY * frame.height,
                width: box.width * frame.width, height: box.height * frame.height)
            ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 7,
                          color: UIColor.black.withAlphaComponent(0.17).cgColor)
            color.setFill()
            notePath(noteRect, collapsed: stroke.noteCollapsed).fill()
            ctx.setShadow(offset: .zero, blur: 0)
            if stroke.noteCollapsed {
                ctx.setStrokeColor(foldedColor.cgColor)
                ctx.setLineWidth(2.4 * pageFrame.width / 720)
                let inset = noteRect.insetBy(dx: 1.5, dy: 1.5)
                let outline = UIBezierPath(roundedRect: inset,
                    cornerRadius: min(3 * pageFrame.width / 720,
                                      inset.width / 5, inset.height / 5))
                // Draw the complete icon outline first; the shaded flap and
                // its shadow then cover it naturally, without a reverse-corner mask.
                ctx.addPath(outline.cgPath)
                ctx.strokePath()
            }
            // Keep the one desired dark, sharp-edged triangle and its shadow.
            let fold = noteFoldSize(noteRect, collapsed: stroke.noteCollapsed)
            let triangle = StickyNoteGeometry.foldTriangle(in: noteRect, size: fold)
            ctx.saveGState()
            ctx.addPath(notePath(noteRect, collapsed: stroke.noteCollapsed).cgPath)
            ctx.clip(using: .evenOdd)
            ctx.setShadow(offset: CGSize(width: 1, height: 2), blur: 4,
                          color: UIColor.black.withAlphaComponent(0.28).cgColor)
            ctx.setFillColor(foldedColor.cgColor)
            if triangle.count == 3 {
                ctx.move(to: triangle[0])
                ctx.addLine(to: triangle[1])
                ctx.addLine(to: triangle[2])
                ctx.closePath()
                ctx.fillPath()
            }
            ctx.restoreGState()
            ctx.setShadow(offset: .zero, blur: 0)
            return
        }
        let mm = max(0.1, appearance.widthMM)
        let width = max(0.7, CGFloat(mm / 148) * frame.width)
        // Limit drawing work for extremely long gestures without dropping
        // endpoints. Short handwriting retains every captured Pencil sample.
        let step = max(1, stroke.samples.count / (stroke.tool == .pencil ? 140 : 700))
        var sourceIndices = Array(stride(from: 0, to: stroke.samples.count, by: step))
        if let last = stroke.samples.indices.last, sourceIndices.last != last { sourceIndices.append(last) }
        var rawPoints = sourceIndices.map { index in
            let sample = stroke.samples[index]
            return CGPoint(x: frame.minX + CGFloat(sample.x) * frame.width,
                           y: frame.minY + CGFloat(sample.y) * frame.height)
        }
        // Smooth the straight tape's final direction over recent Pencil
        // samples instead of allowing a single jittery tip to rotate it.
        if stroke.tool == .tape && appearance.straightTape && rawPoints.count > 4 {
            let count = min(9, rawPoints.count - 1)
            let tail = rawPoints.suffix(count)
            let averageX = tail.reduce(CGFloat(0)) { $0 + $1.x } / CGFloat(count)
            let averageY = tail.reduce(CGFloat(0)) { $0 + $1.y } / CGFloat(count)
            rawPoints[rawPoints.count - 1] = CGPoint(x: averageX, y: averageY)
        }
        let points: [CGPoint]
        if appearance.straightTape && stroke.tool == .tape && rawPoints.count > 1 {
            points = [rawPoints[0], rawPoints[rawPoints.count - 1]]
        } else if stroke.shape == nil && !stroke.wasPrecisionClipped &&
                    stroke.tool != .highlighter && stroke.tool != .tape &&
                    stroke.tool != .pencil {
            points = smoothStroke(rawPoints)
        } else {
            points = rawPoints
        }
        guard let first = points.first else { return }
        ctx.saveGState()
        let alpha: CGFloat = (preview ? 0.5 :
            stroke.tool == .highlighter ? CGFloat(appearance.markerOpacity) :
            stroke.tool == .tape && appearance.tapeRevealed ? 0.25 : 1) * opacity
        ctx.setAlpha(alpha)
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        if stroke.tool == .pencil && !stroke.isClosedFragment {
            // Position, force and pose are interpolated along long coalesced
            // segments, so sparse hardware samples cannot leave a dotted gap.
            // The same deterministic stipple function draws the hover.
            var softenedForce: CGFloat = CGFloat(stroke.samples[sourceIndices[0]].force)
            for index in points.indices {
                let end = stroke.samples[sourceIndices[index]]
                let start = stroke.samples[sourceIndices[max(0, index - 1)]]
                let previous = points[max(0, index - 1)]
                let pixelScale = frame.width / max(1, pageSize.width)
                // Safe P3 fallback: keep the existing deterministic grain
                // renderer and stamp once per captured point, not up to 12
                // interpolated subdivisions along each sample pair.
                let subdivisions: Int = index == 0 ? 0 : 1
                for part in (index == 0 ? 0 : 1)...subdivisions {
                    let fraction = index == 0 ? CGFloat(0) : CGFloat(part) / CGFloat(subdivisions)
                    let center = CGPoint(x: previous.x + (points[index].x - previous.x) * fraction,
                                         y: previous.y + (points[index].y - previous.y) * fraction)
                    let nx = CGFloat(start.x) + (CGFloat(end.x) - CGFloat(start.x)) * fraction
                    let ny = CGFloat(start.y) + (CGFloat(end.y) - CGFloat(start.y)) * fraction
                    let rawForce = CGFloat(start.force) + (CGFloat(end.force) - CGFloat(start.force)) * fraction
                    // Low-pass pressure through distance samples, not one
                    // jagged Pencil reading per grain cloud.
                    softenedForce += (rawForce - softenedForce) * 0.23
                    let altitude = CGFloat(start.altitude) +
                        (CGFloat(end.altitude) - CGFloat(start.altitude)) * fraction
                    let angleDelta: CGFloat = CGFloat(end.azimuth - start.azimuth)
                    let shortestTurn: CGFloat = atan2(sin(angleDelta), cos(angleDelta))
                    let azimuth: CGFloat = CGFloat(start.azimuth) + shortestTurn * fraction
                    PencilGrain.draw(in: ctx, at: center, diameter: width,
                        altitude: appearance.pencilTilt ? altitude : .pi / 2,
                        azimuth: azimuth,
                        force: appearance.pencilPressure ? softenedForce : 0.35,
                        seed: PencilGrain.seed(x: nx, y: ny, sequence: index * 7 + part),
                        opacity: (preview ? 0.5 : 1) * opacity, previewQuality: preview,
                        particleScale: pixelScale)
                }
            }
            ctx.restoreGState()
            return
        }
        if points.count == 1 {
            // A tap is a real mark, including the marker/pencil: strokePath on
            // a move-only path draws nothing. Keep the dot in Undo history.
            let diameter: CGFloat
            if stroke.tool == .tape { diameter = max(7, width) }
            else if stroke.tool == .fineliner && appearance.kind == "brush" {
                diameter = max(0.7, width * BrushNib.widthFactor(
                    pressure: CGFloat(stroke.samples[0].force), sensitivity: appearance.pressure))
            } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
                let force = appearance.speedPressure ? CGFloat(0.5) : CGFloat(stroke.samples[0].force)
                diameter = max(0.7, width * FountainNib.widthFactor(force: force,
                    sensitivity: appearance.pressure))
            } else { diameter = width }
            if stroke.tool == .tape ||
               (stroke.tool == .highlighter && appearance.kind == "rounded") {
                if stroke.tool == .highlighter {
                    let roll = appearance.reactToRotation ? -CGFloat(stroke.samples[0].roll) : 0
                    ctx.addPath(MarkerNib.sweptPath(points: [first], inkWidth: diameter,
                                                     rolls: [roll]))
                } else {
                    let nib = TapeNib.sweptPath(points: [first], height: max(8, diameter),
                        rolls: [appearance.reactToRotation ? -CGFloat(stroke.samples[0].roll) : 0])
                    ctx.saveGState()
                    ctx.translateBy(x: 0, y: 3)
                    ctx.addPath(nib)
                    ctx.setFillColor(UIColor.gray.withAlphaComponent(0.36).cgColor)
                    ctx.fillPath()
                    ctx.restoreGState()
                    ctx.addPath(nib)
                }
                ctx.fillPath()
            } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
                let force = appearance.speedPressure ? CGFloat(0.5) :
                    CGFloat(stroke.samples[0].force)
                ctx.addPath(FountainNib.sweptPath(points: [first], forces: [force],
                    rolls: [-CGFloat(stroke.samples[0].roll)], baseWidth: width,
                    pressure: appearance.pressure, rounding: appearance.rounding,
                    sharpness: appearance.sharpness, rotates: appearance.fountainRotation))
                ctx.fillPath()
            } else {
                ctx.fillEllipse(in: CGRect(x: first.x - diameter / 2,
                                           y: first.y - diameter / 2,
                                           width: diameter, height: diameter))
            }
            ctx.restoreGState()
            return
        }
        if stroke.tool == .highlighter { ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
        if stroke.tool == .tape {
            let rolls: [CGFloat] = sourceIndices.map { source in
                appearance.reactToRotation ? -CGFloat(stroke.samples[source].roll) : 0
            }
            let tapePoints = appearance.straightTape && rawPoints.count > 1 ?
                [rawPoints[0], rawPoints[rawPoints.count - 1]] : rawPoints
            let tapeRolls: [CGFloat]
            if appearance.straightTape && tapePoints.count > 1 {
                // Straight tape always follows the LINE, not Pencil roll,
                // regardless of the separate rotation preference.
                let start = tapePoints[0], end = tapePoints[1]
                let angle = atan2(end.y - start.y, end.x - start.x)
                tapeRolls = [angle, angle]
            } else { tapeRolls = TapeNib.stabilizedRolls(rolls) }
            let ribbon = TapeNib.sweptPath(points: tapePoints, height: max(8, width), rolls: tapeRolls)
            // Linked shadow: the exact footprint, displaced below the tape.
            ctx.saveGState()
            ctx.translateBy(x: 0, y: 3)
            ctx.addPath(ribbon)
            ctx.setFillColor(UIColor.gray.withAlphaComponent(0.36).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(ribbon)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
        } else if stroke.isClosedFragment {
            func outline() {
                ctx.beginPath()
                ctx.move(to: first)
                for vertex in points.dropFirst() { ctx.addLine(to: vertex) }
                ctx.closePath()
            }
            if appearance.fillOpacity > 0 {
                ctx.saveGState()
                ctx.setAlpha(alpha * CGFloat(appearance.fillOpacity))
                outline()
                ctx.fillPath()
                ctx.restoreGState()
            }
            outline()
            ctx.strokePath()
        } else if stroke.tool == .highlighter && appearance.kind == "rounded" {
            // Every segment is swept by the same lightly corner-rounded
            // rectangle used by hover. One path and one transparency layer preserve a single
            // opacity across the whole stroke, even at turns and on roll.
            let rolls: [CGFloat]
            if stroke.shape?.kind == .line,
               let first = points.first, let last = points.last {
                let direction = atan2(last.y - first.y, last.x - first.x)
                rolls = Array(repeating: direction + .pi / 2, count: points.count)
            } else {
                rolls = sourceIndices.map { index in
                    appearance.reactToRotation ? -CGFloat(stroke.samples[index].roll) : 0
                }
            }
            ctx.addPath(MarkerNib.sweptPath(points: points, inkWidth: width, rolls: rolls))
            ctx.fillPath()
        } else if stroke.tool == .fineliner && appearance.kind == "fountain" {
            var forces: [CGFloat] = []
            var rolls: [CGFloat] = []
            forces.reserveCapacity(points.count)
            rolls.reserveCapacity(points.count)
            let firstIndex = sourceIndices[0]
            let secondIndex = sourceIndices[min(1, sourceIndices.count - 1)]
            let initialDistance = hypot(points[min(1, points.count - 1)].x - points[0].x,
                                        points[min(1, points.count - 1)].y - points[0].y)
            let initialInterval = stroke.samples[secondIndex].time - stroke.samples[firstIndex].time
            let initialForce = appearance.speedPressure ? FountainNib.speedForce(
                distance: initialDistance, interval: initialInterval) :
                CGFloat(stroke.samples[firstIndex].force)
            var eased = initialForce
            for i in points.indices {
                let currentIndex = sourceIndices[i]
                let previousIndex = sourceIndices[max(0, i - 1)]
                let distance = i == 0 ? initialDistance :
                    hypot(points[i].x - points[i - 1].x, points[i].y - points[i - 1].y)
                let interval = stroke.samples[currentIndex].time - stroke.samples[previousIndex].time
                let raw = CGFloat(stroke.samples[currentIndex].force)
                let force = appearance.speedPressure ? FountainNib.speedForce(
                    distance: distance, interval: interval) : raw
                eased += (force - eased) * 0.50
                forces.append(eased)
                rolls.append(-CGFloat(stroke.samples[currentIndex].roll))
            }
            ctx.addPath(FountainNib.sweptPath(points: points, forces: forces,
                rolls: rolls, baseWidth: width, pressure: appearance.pressure,
                rounding: appearance.rounding, sharpness: appearance.sharpness,
                rotates: appearance.fountainRotation))
            ctx.fillPath()
        } else if stroke.tool == .fineliner && appearance.kind == "brush" {
            // The first cap uses the actual initial Pencil force, not the
            // later low-pass default; subsequent samples recover gradually.
            var eased: CGFloat = CGFloat(stroke.samples[sourceIndices[0]].force)
            var widths: [CGFloat] = []
            widths.reserveCapacity(points.count)
            for index in points.indices {
                let sampleIndex = sourceIndices[index]
                let rawForce = CGFloat(stroke.samples[sampleIndex].force)
                let previousIndex = sourceIndices[max(0, index - 1)]
                let distance = index == 0 ? 0 : hypot(points[index].x - points[index - 1].x,
                                                     points[index].y - points[index - 1].y)
                let seconds = max(0.004, stroke.samples[sampleIndex].time -
                                         stroke.samples[previousIndex].time)
                let velocity = distance / CGFloat(seconds)
                // At fast handwriting speed a maximal pressure stamp should
                // not swallow the gap to the next letter. Preserve pressure
                // at slow speeds, and bound edge growth per pixel of travel.
                let fast = min(1, max(0, (velocity - 250) / 750))
                let force = rawForce * (1 - 0.58 * fast)
                eased += (force - eased) * (force > eased ? 0.27 : 0.29)
                let desired = width * BrushNib.widthFactor(pressure: eased,
                    sensitivity: appearance.pressure)
                let previous = widths.last ?? desired
                widths.append(index == 0 ? desired :
                    max(previous - max(0.9, distance * 0.48),
                        min(previous + max(0.9, distance * 0.48), desired)))
            }
            ctx.addPath(BrushNib.sweptPath(points: points, widths: widths))
            ctx.fillPath()
        } else if stroke.tool == .pencil ||
                  (stroke.tool == .fineliner && appearance.kind != "ballpoint") {
            if stroke.tool == .pencil { ctx.setAlpha(alpha * 0.72) }
            ctx.setLineCap(.round) // Even the first live Fountain segment is round.
            var lengthAlong: CGFloat = 0
            let rasterAlpha = stroke.tool == .pencil ? alpha * 0.72 : alpha
            let canBatch = rasterAlpha >= 0.999
            let widthTolerance: CGFloat = 0.05
            var batchedWidth: CGFloat = -1
            var batch = CGMutablePath()
            @inline(__always) func flushBatch() {
                guard batchedWidth > 0, !batch.isEmpty else { return }
                ctx.setLineWidth(batchedWidth)
                ctx.addPath(batch)
                ctx.drawPath(using: .stroke)
                batch = CGMutablePath()
            }
            for index in points.indices.dropFirst() {
                let pressure = stroke.samples.indices.contains(sourceIndices[index]) ?
                    CGFloat(stroke.samples[sourceIndices[index]].force) : 0.5
                let sensitivity = CGFloat(appearance.pressure) / 4
                let tilt = stroke.samples.indices.contains(sourceIndices[index]) ?
                    CGFloat(stroke.samples[sourceIndices[index]].altitude) : 1
                let nibFactor = stroke.tool == .pencil ?
                    (0.52 + pressure * 0.25 + (1 - min(1, tilt / 1.57)) * 0.18) :
                    appearance.kind == "brush" ? 0.32 + pressure * sensitivity * 3.2 :
                    0.65 + pressure * sensitivity * 1.15
                let roll = stroke.samples.indices.contains(sourceIndices[index]) ?
                    CGFloat(stroke.samples[sourceIndices[index]].roll) : 0
                let fountain = appearance.kind == "fountain" ?
                    (1 + abs(cos(roll)) * CGFloat(appearance.sharpness) / 180) *
                    (1.07 - CGFloat(appearance.rounding) * 0.045) : 1
                let newWidth = max(0.6, width * nibFactor * fountain)
                let segment = hypot(points[index].x - points[index - 1].x,
                                    points[index].y - points[index - 1].y)
                lengthAlong += segment
                let paint = appearance.pattern == .solid ||
                    (appearance.pattern == .dashed && Int(lengthAlong / max(1, width * 4)) % 2 == 0) ||
                    (appearance.pattern == .dotted && Int(lengthAlong / max(1, width * 2)) % 3 == 0)
                if paint {
                    if canBatch {
                        if abs(newWidth - batchedWidth) > widthTolerance {
                            flushBatch()
                            batchedWidth = newWidth
                        }
                        batch.move(to: points[index - 1])
                        batch.addLine(to: points[index])
                    } else {
                        // Flush each translucent segment individually so its
                        // overlapping joints retain V53's original opacity.
                        batchedWidth = newWidth
                        batch.move(to: points[index - 1])
                        batch.addLine(to: points[index])
                        flushBatch()
                    }
                }
                if stroke.tool == .pencil && index % 7 == 0 {
                    // Flush any opaque line batch before changing alpha for grain.
                    flushBatch()
                    // A light, pressure-dependent graphite grain follows the
                    // actual stroke tangent. No loose random dashes or a
                    // second heavy per-sample rendering pass.
                    ctx.setAlpha(alpha * (0.10 + pressure * 0.14))
                    ctx.setLineWidth(max(0.45, width * 0.22))
                    let dx = points[index].x - points[index - 1].x
                    let dy = points[index].y - points[index - 1].y
                    let length = max(0.01, hypot(dx, dy))
                    let offset = CGFloat(sin(Double(index) * 11.17)) * width * 0.38
                    let grain = CGPoint(x: points[index].x - dy / length * offset,
                                        y: points[index].y + dx / length * offset)
                    ctx.move(to: grain)
                    ctx.addLine(to: CGPoint(x: grain.x + dx * 0.45,
                                            y: grain.y + dy * 0.45))
                    ctx.strokePath()
                    ctx.setAlpha(alpha * 0.72)
                }
            }
            flushBatch()
        } else {
            if appearance.pattern == .dashed { ctx.setLineDash(phase: 0, lengths: [width*3, width*2]) }
            if appearance.pattern == .dotted { ctx.setLineDash(phase: 0, lengths: [0.1, width*2.3]) }
            ctx.beginPath()
            ctx.move(to: first)
            if stroke.shape != nil || stroke.tool == .tape || stroke.wasShapeFragment {
                for point in points.dropFirst() { ctx.addLine(to: point) }
            } else {
                for i in 0..<(points.count - 1) {
                    let a = points[max(0, i - 1)], b = points[i]
                    let c = points[i + 1], d = points[min(points.count - 1, i + 2)]
                    ctx.addCurve(to: c,
                        control1: CGPoint(x: b.x + (c.x - a.x) / 6,
                                          y: b.y + (c.y - a.y) / 6),
                        control2: CGPoint(x: c.x - (d.x - b.x) / 6,
                                          y: c.y - (d.y - b.y) / 6))
                }
            }
            if let shape = stroke.shape, appearance.fillOpacity > 0,
               [.circle, .ellipse, .rectangle, .polyline].contains(shape.kind),
               shape.kind != .polyline || hypot(first.x - points.last!.x,
                                               first.y - points.last!.y) < 12 {
                ctx.saveGState()
                ctx.closePath()
                ctx.setFillColor(color.withAlphaComponent(CGFloat(appearance.fillOpacity)).cgColor)
                ctx.fillPath()
                ctx.restoreGState()
                ctx.move(to: first)
                for point in points.dropFirst() { ctx.addLine(to: point) }
            }
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        if stroke.tool == .highlighter { ctx.endTransparencyLayer() }
        ctx.restoreGState()
    }

    private func normalized(_ point: CGPoint) -> CGPoint {
        let frame = pageFrame
        return CGPoint(x: (point.x - frame.minX) / max(1, frame.width),
                       y: (point.y - frame.minY) / max(1, frame.height))
    }

    private func containsPage(_ point: CGPoint) -> Bool {
        canvasRect.contains(point) && pageFrame.contains(point)
    }

    private func sample(_ touch: UITouch) -> StrokeSample {
        let p = normalized(touch.location(in: self))
        let roll: Double
        if #available(iOS 17.5, *) { roll = Double(touch.rollAngle) }
        else { roll = 0 }
        return StrokeSample(x: Double(p.x), y: Double(p.y),
                            time: max(0, touch.timestamp - strokeStart),
                            force: touch.maximumPossibleForce > 0
                                ? Double(tool == .fineliner &&
                                    penSettings.options(.main).activeKind == "fountain"
                                    ? sqrt(min(1, max(0, touch.force / touch.maximumPossibleForce)))
                                    : min(1, max(0, touch.force / touch.maximumPossibleForce))) : 0,
                            altitude: Double(touch.altitudeAngle),
                            azimuth: Double(touch.azimuthAngle(in: self)), roll: roll)
    }

    private func trackPencilPose(_ touch: UITouch) {
        pencilPosition = touch.location(in: self)
        pencilIntentUntil = CACurrentMediaTime() + 0.7
        hoverOverlay.location = pencilPosition
        hoverOverlay.azimuth = touch.azimuthAngle(in: self)
        hoverOverlay.altitude = touch.altitudeAngle
        if #available(iOS 17.5, *) {
            currentNibRoll = touch.rollAngle
            if abs(touch.rollAngle) > 0.001 { observedPencilRoll = true }
        }
    }

    private func nearestShapeAnchor(to position: CGPoint, excludingCurrent: Bool,
                                    excludingIDs: Set<UUID> = [],
                                    family: PenFamily? = nil) -> CGPoint? {
        ensureSpatialGridCurrent()
        // Fingertip placement and Pencil-tip occlusion need a real snap zone.
        // Keep the same physical screen-space distance on both page axes.
        let reach = 15 / max(1, pageFrame.width)
        let excludedCurrentID = excludingCurrent ? page.strokes.last?.id : nil
        let candidateIDs: Set<UUID>
        if page.strokes.count < 20 || spatialGrid.isEmpty {
            // Tiny pages are cheaper to scan; an unbuilt grid must never omit anchors.
            candidateIDs = Set(indexedStrokesByID.keys)
        } else {
            let frame = pageFrame
            let radiusX = reach * frame.width
            let radiusY = (reach / InkGeometry.pageAspect) * frame.height
            let query = CGRect(
                x: frame.minX + position.x * frame.width - radiusX,
                y: frame.minY + position.y * frame.height - radiusY,
                width: 2 * radiusX, height: 2 * radiusY)
            candidateIDs = strokeIDs(near: query, includingAlways: false)
        }
        let candidates = indexedStrokes(for: candidateIDs).filter {
            $0.id != excludedCurrentID
        }
        var closest: CGPoint?
        var bestDistance = reach
        func consider(_ candidate: CGPoint) {
            let distance = hypot(candidate.x - position.x,
                                 (candidate.y - position.y) * InkGeometry.pageAspect)
            if distance < bestDistance { closest = candidate; bestDistance = distance }
        }
        for stroke in candidates {
            if excludingIDs.contains(stroke.id) { continue }
            let targetFamily = family ?? activePenFamily
            guard targetFamily != .tape, stroke.tool != .tape,
                  stroke.tool == targetFamily.drawingTool ||
                    (targetFamily == .shape &&
                     (stroke.tool == .fineliner || stroke.tool == .drawShape)) ||
                    (targetFamily == .main && stroke.tool == .drawShape) else { continue }
            // Recognized shapes expose only their real discrete anchors,
            // including rectangles, circles and ellipses. Never snap to an
            // arbitrary Bézier sample along an edge.
            if let shape = stroke.shape {
                if shape.kind == .line || shape.kind == .polyline {
                    // Only held lines and open chains expose real endpoints.
                    for anchor in [shape.start, shape.end] { consider(anchor) }
                }
            } // Raw strokes have no held-line endpoint anchor.
        }
        return closest
    }

    private func reportSnap(_ anchor: CGPoint?, tip: CGPoint? = nil) {
        if anchor == nil, let tip, let previous = lastFeedbackSnapAnchor,
           hypot((previous.x - tip.x) * pageFrame.width,
                 (previous.y - tip.y) * pageFrame.height) >= 28 {
            lastFeedbackSnapAnchor = nil
        }
        // Keep the latch during a noisy sample, but release feedback once the
        // actual tip has moved beyond the hysteresis radius. Returning to the
        // same anchor then produces a new alignment event.
        lastSnapAnchor = anchor
        guard let anchor else { return }
        if let previous = lastFeedbackSnapAnchor,
           hypot((previous.x - anchor.x) * pageFrame.width,
                 (previous.y - anchor.y) * pageFrame.height) < 22 { return }
        lastFeedbackSnapAnchor = anchor
        let frame = pageFrame
        let location = CGPoint(x: frame.minX + anchor.x * frame.width,
                               y: frame.minY + anchor.y * frame.height)
        if #available(iOS 17.5, *) {
            canvasFeedback.alignmentOccurred(at: location)
            canvasFeedback.prepare()
        } else {
            shapeFeedback.impactOccurred()
            shapeFeedback.prepare()
        }
    }

    // Keep the fitted local axes (including heavily rotated rectangles).
    // The grabbed corner is an exact page coordinate, never an inferred box corner.
    private func resizedRectangle(_ template: InkShape, to target: CGPoint) -> InkShape {
        var shape = template
        let handle = template.draggedCorner
        guard template.corners.count == 4, (0..<4).contains(handle) else {
            shape.end = target
            return shape
        }
        let opposite = template.corners[(handle + 2) % 4]
        let edge = CGPoint(x: template.corners[1].x - template.corners[0].x,
                           y: (template.corners[1].y - template.corners[0].y) * InkGeometry.pageAspect)
        let length = max(0.00001, hypot(edge.x, edge.y))
        let ux = edge.x / length, uy = edge.y / length
        let dx = target.x - opposite.x
        let dy = (target.y - opposite.y) * InkGeometry.pageAspect
        let projectionU = dx * ux + dy * uy
        let projectionV = -dx * uy + dy * ux
        let alongU = CGPoint(x: projectionU * ux,
                             y: projectionU * uy / InkGeometry.pageAspect)
        let alongV = CGPoint(x: -projectionV * uy,
                             y: projectionV * ux / InkGeometry.pageAspect)
        var corners = template.corners
        corners[handle] = target
        corners[(handle + 2) % 4] = opposite
        let next = handle.isMultiple(of: 2) ? alongV : alongU
        let previous = handle.isMultiple(of: 2) ? alongU : alongV
        corners[(handle + 1) % 4] = CGPoint(x: opposite.x + next.x,
                                           y: opposite.y + next.y)
        corners[(handle + 3) % 4] = CGPoint(x: opposite.x + previous.x,
                                           y: opposite.y + previous.y)
        shape.corners = corners
        shape.start = opposite
        shape.end = corners[handle]
        return shape
    }

    private func snappedLineEnd(from start: CGPoint, toward target: CGPoint,
                                touch: UITouch? = nil) -> CGPoint {
        let dx = target.x - start.x
        let dy = (target.y - start.y) * InkGeometry.pageAspect
        let length = hypot(dx, dy)
        guard length * pageFrame.width > 18 else {
            angleSnapDirection = nil
            return target
        }
        let angle = atan2(dy, dx)
        let eighthTurn = CGFloat.pi / 4
        let direction = Int((angle / eighthTurn).rounded())
        let snappedAngle = CGFloat(direction) * eighthTurn
        let angularDistance = abs(atan2(sin(angle - snappedAngle), cos(angle - snappedAngle)))
        guard angularDistance < .pi / 30 else {
            angleSnapDirection = nil
            return target
        }
        if angleSnapDirection != direction {
            angleSnapDirection = direction
            let location = touch?.location(in: self) ?? CGPoint(
                x: pageFrame.minX + target.x * pageFrame.width,
                y: pageFrame.minY + target.y * pageFrame.height)
            if touch?.type == .direct {
                legacyFeedback.selectionChanged()
                legacyFeedback.prepare()
            } else if #available(iOS 17.5, *) {
                canvasFeedback.alignmentOccurred(at: location)
                canvasFeedback.prepare()
            } else {
                shapeFeedback.impactOccurred()
                shapeFeedback.prepare()
            }
        }
        return CGPoint(x: start.x + length * cos(snappedAngle),
                       y: start.y + length * sin(snappedAngle) / InkGeometry.pageAspect)
    }

    private func snappingRecognizedLine(_ shape: InkShape, touch: UITouch?) -> InkShape {
        guard shape.kind == .line else { return shape }
        if penSettings.options(.shape).alignShapes,
           let endpointAnchor = nearestShapeAnchor(to: shape.end, excludingCurrent: true,
                                                   family: .shape) {
            angleSnapDirection = nil
            reportSnap(endpointAnchor, tip: shape.end)
            var anchoredLine = shape
            anchoredLine.end = endpointAnchor
            return anchoredLine
        }
        var line = shape
        line.end = snappedLineEnd(from: shape.start, toward: shape.end, touch: touch)
        return line
    }

    private func eraserSweepRect(for points: [CGPoint], frame: CGRect,
                                 inkPadding: CGFloat) -> CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x, maxX = first.x
        var minY = first.y, maxY = first.y
        for point in points.dropFirst() {
            minX = min(minX, point.x); maxX = max(maxX, point.x)
            minY = min(minY, point.y); maxY = max(maxY, point.y)
        }
        // Cover the physical eraser and the widest changed nib/shadow spread.
        let padding = eraserRadius + max(64, inkPadding)
        return CGRect(x: frame.minX + minX * frame.width - padding,
                      y: frame.minY + minY * frame.height - padding,
                      width: (maxX - minX) * frame.width + 2 * padding,
                      height: (maxY - minY) * frame.height + 2 * padding)
    }

    private func eraseAtPoints(_ points: [CGPoint]) {
        guard !points.isEmpty else { return }
        if let id = eraserNoteID {
            guard indexedStrokesByID[id]?.stroke.isNote == true else { return }
        }
        // A drag across a note boundary keeps its STARTING ink region.
        // The note is never an eraser target; the other region isn't either.
        let frame = pageFrame
        let localFrame = CGRect(origin: .zero, size: frame.size)
        let before = page.strokes
        let sweep = eraserSweepRect(for: points, frame: frame, inkPadding: 0)
        let candidateIDs = strokeIDs(near: sweep, includingAlways: true)
        let orderedCandidates = indexedStrokes(for: candidateIDs).reversed()
        var replacements: [Int: [InkStroke]] = [:]
        var changedIDs: Set<UUID> = []
        var changedRegion = eraserDirtyRegion
        var changedInkPadding: CGFloat = 0
        var changedShapeBounds = CGRect.null
        for candidate in orderedCandidates {
            guard let index = pageIndex(of: candidate.id), before.indices.contains(index) else { continue }
            let stroke = before[index]
            // A stroke cannot cross ownership boundaries during one erase.
            if stroke.isNote || stroke.noteParent != eraserNoteID { continue }
            // An unchecked filter protects its family, regardless of eraser mode.
            if !filtered(stroke, lasso: false) { continue }
            let paintedRadius = eraserRadiusInPage +
                CGFloat(max(0.1, stroke.appearance.widthMM) / 148) / 2
            // Bounds are in normalized page coordinates; expand vertically in
            // the inverse page-aspect scale used by the eraser geometry.
            if let bounds = strokeBoundsCache[stroke.id], !bounds.isNull {
                let paddedBounds = bounds.insetBy(dx: -paintedRadius,
                    dy: -paintedRadius / InkGeometry.pageAspect)
                if !points.contains(where: { paddedBounds.contains($0) }) { continue }
            }
            // Ownership, filtering, bounds, and the spatial candidate superset
            // all precede geometry work. Erase geometry/mode is unchanged.
            let effectiveRadius: CGFloat = paintedRadius
            var pieces = [stroke]
            for point in points {
                switch eraserMode {
                case .stroke:
                    pieces = InkGeometry.eraseWholeStrokes(pieces, at: point,
                                                           radius: effectiveRadius)
                case .precision:
                    pieces = InkGeometry.erasePrecision(pieces, at: point,
                                                        radius: effectiveRadius)
                case .standard:
                    pieces = InkGeometry.erase(pieces, at: point, radius: effectiveRadius)
                }
                if pieces.isEmpty { break }
            }
            guard pieces != [stroke] else { continue }
            let affected = dirtyRect(for: stroke, frame: localFrame)
            changedRegion = changedRegion.isNull ? affected : changedRegion.union(affected)
            changedInkPadding = max(changedInkPadding,
                                    inkPadding(for: stroke, frame: frame))
            if stroke.shape != nil {
                let shapeBounds = spatialBounds(for: stroke, referenceFrame: localFrame)
                if !shapeBounds.isNull {
                    changedShapeBounds = changedShapeBounds.isNull
                        ? shapeBounds : changedShapeBounds.union(shapeBounds)
                }
            }
            changedIDs.insert(stroke.id)
            // Preserve note ownership on every generated fragment.
            replacements[index] = pieces.map { piece in
                var kept = piece
                kept.noteParent = stroke.noteParent
                changedIDs.insert(kept.id)
                return kept
            }
        }
        if !replacements.isEmpty {
            var updated: [InkStroke] = []
            let capacityDelta = replacements.values.reduce(0) { $0 + $1.count - 1 }
            updated.reserveCapacity(max(0, before.count + capacityDelta))
            var changedAfterIndices: Set<Int> = []
            var sourceIndex = 0
            var targetIndex = 0
            for index in replacements.keys.sorted() {
                if sourceIndex < index {
                    updated.append(contentsOf: before[sourceIndex..<index])
                    targetIndex += index - sourceIndex
                }
                for piece in replacements[index] ?? [] {
                    updated.append(piece)
                    changedAfterIndices.insert(targetIndex)
                    targetIndex += 1
                }
                sourceIndex = index + 1
            }
            if sourceIndex < before.count {
                updated.append(contentsOf: before[sourceIndex...])
            }
            page.strokes = updated
            synchronizeStrokeIndex(from: before, changedIDs: changedIDs,
                                   historySourceIndices: Set(replacements.keys),
                                   historyTargetIndices: changedAfterIndices)
        }
        eraserDirtyRegion = changedRegion
        var liveDirty = eraserSweepRect(for: points, frame: frame,
                                        inkPadding: changedInkPadding)
        if !changedShapeBounds.isNull {
            liveDirty = liveDirty.union(changedShapeBounds.offsetBy(
                dx: frame.minX, dy: frame.minY))
        }
        invalidateInk(liveDirty)
    }

    private func currentAppearance() -> InkAppearance {
        let options = penSettings.options(activePenFamily)
        let subtype = options.subtype
        return InkAppearance(color: options.colors[options.activeColor],
                             widthMM: options.sizes[options.activeSize],
                             pattern: options.patterns[options.activeSize],
                             kind: options.activeKind,
                             fillOpacity: options.drawAndHold && options.fill ?
                                Double(options.fillOpacity) / 10 : 0,
                             sharpness: subtype.sharpness, pressure: subtype.pressure,
                             rounding: subtype.rounding,
                             speedPressure: subtype.speedPressure,
                             fountainRotation: subtype.fountainRotation,
                             markerOpacity: tool == .highlighter ? 0.5 : 1,
                             straightTape: options.straightTape,
                             straightMarker: options.straightLine,
                             pencilPressure: options.pencilPressure,
                             pencilTilt: options.pencilTilt,
                             reactToRotation: options.reactToRotation)
    }

    private func drawPencil(_ touch: UITouch, event: UIEvent?) {
#if DEBUG
        guard debugLiveDrawingEnabled else { return }
        let perfStart = CACurrentMediaTime()
        defer {
            record(&touchTimes, since: perfStart)
            updatePerfHUD()
        }
#endif
        let previousPrediction = clearPredictedGhost()
        guard tool != .lasso, preparedTool == nil else {
            invalidateInk(previousPrediction)
            return
        }
        // Prepared tools never deposit ink or erase existing content.
        // Hover gestures pause on contact; UITouch supplies the Pencil pose
        // while writing or erasing, including when the tip leaves the page.
        trackPencilPose(touch)
        let updates = event?.coalescedTouches(for: touch) ?? [touch]
        for update in updates {
            let point = normalized(update.location(in: self))
            if tool != .eraser {
                if page.strokes.isEmpty {
                    appendStrokeAndIndex(InkStroke(tool: tool, samples: [],
                        appearance: currentAppearance()))
                }
                if let template = heldShape {
                    // Discrete anchors work for circles/ellipses too; do not
                    // project to every point along an edge (which would buzz).
                    let maySnap = tool != .tape
                    let latched: CGPoint? = maySnap ? latchedSnap(to: point, radius: 21) : nil
                    let anchor: CGPoint? = maySnap ? (latched ?? nearestShapeAnchor(to: point,
                        excludingCurrent: true)) : nil
                    reportSnap(anchor, tip: point)
                    let target = anchor ?? point
                    let delta = CGPoint(x: target.x - holdPoint.x,
                                        y: target.y - holdPoint.y)
                    var shape = template
                    switch template.kind {
                    case .line:
                        let candidate = CGPoint(x: template.end.x + delta.x,
                                                y: template.end.y + delta.y)
                        if let anchor {
                            angleSnapDirection = nil
                            shape.end = anchor
                        } else {
                            shape.end = snappedLineEnd(from: template.start,
                                                       toward: candidate, touch: touch)
                        }
                    case .curve:
                        shape.end = anchor ?? CGPoint(x: template.end.x + delta.x,
                                                      y: template.end.y + delta.y)
                        shape.middle = CGPoint(x: template.middle.x + (shape.end.x - template.end.x) / 2,
                                               y: template.middle.y + (shape.end.y - template.end.y) / 2)
                    case .rectangle:
                        shape = resizedRectangle(template, to: target)
                    case .circle:
                        let aspect = InkGeometry.pageAspect
                        let radius = max(0.002, hypot(target.x - template.start.x,
                            (target.y - template.start.y) * aspect))
                        shape.end = CGPoint(x: template.start.x + radius, y: template.start.y)
                    case .ellipse:
                        // Keep the oval's aspect ratio while placing its
                        // radial BOUNDARY, not its bounding-box corner, under
                        // the Pencil. A diagonal drag would otherwise leave
                        // the painted edge well behind the tip.
                        let rx = max(0.002, abs(template.end.x - template.start.x))
                        let ry = max(0.002, abs(template.end.y - template.start.y))
                        // The contact angle on the recognized oval identifies
                        // the grabbed part of its contour. Recover the radii
                        // independently instead of forcing the old aspect;
                        // on an axis keep the other radius unchanged.
                        let c = (holdPoint.x - template.start.x) / rx
                        let n = (holdPoint.y - template.start.y) / ry
                        let length = max(0.001, hypot(c, n))
                        let ux = abs(c / length), uy = abs(n / length)
                        let width = ux < 0.12 ? rx :
                            max(0.002, abs(target.x - template.start.x) / ux)
                        let height = uy < 0.12 ? ry :
                            max(0.002, abs(target.y - template.start.y) / uy)
                        shape.end = CGPoint(x: template.start.x + width,
                                            y: template.start.y + height)
                    case .polyline:
                        if !shape.vertices.isEmpty {
                            let last = shape.vertices.count - 1
                            let ownStart = shape.vertices[0]
                            let close = last >= 2 &&
                                hypot((point.x - ownStart.x) * pageFrame.width,
                                      (point.y - ownStart.y) * pageFrame.height) < 20
                            shape.vertices[last] = close ? ownStart :
                                (anchor ?? CGPoint(x: template.vertices[last].x + delta.x,
                                                   y: template.vertices[last].y + delta.y))
                            shape.end = shape.vertices[last]
                            if close { reportSnap(ownStart) }
                        }
                    }
                    page.strokes[page.strokes.count - 1].setShape(shape)
                    continue
                }
                var next = sample(update)
                if page.strokes[page.strokes.count - 1].samples.isEmpty,
                   let anchor = strokeStartSnap {
                    next.x = Double(anchor.x)
                    next.y = Double(anchor.y)
                    strokeStartSnap = nil
                }
                if tool == .drawShape && penSettings.options(.shape).alignShapes &&
                    page.strokes[page.strokes.count - 1].samples.count > 8 {
                    let anchor = nearestShapeAnchor(to: next.point, excludingCurrent: true)
                    if let anchor {
                        next.x = Double(anchor.x); next.y = Double(anchor.y)
                        reportSnap(anchor)
                    }
                }
                if let last = page.strokes[page.strokes.count - 1].samples.last,
                   hypot((next.x - last.x) * Double(pageSize.width),
                         (next.y - last.y) * Double(pageSize.height)) < 0.08 { continue }
                // The raw tip remains under the Pencil; both smoothing passes
                // update the trailing ink BEFORE lift, never at completion.
                page.strokes[page.strokes.count - 1].samples.append(next)
                liveRawSamples.append(next)
                if tool == .drawShape, let first = liveRawSamples.first?.point,
                   let current = liveRawSamples.last {
                    let dx = CGFloat(current.x) - first.x
                    let dy = (CGFloat(current.y) - first.y) * InkGeometry.pageAspect
                    let extent = hypot(dx, dy)
                    if extent > liveStrokeMaxNormalizedExtent {
                        liveStrokeMaxNormalizedExtent = extent
                        liveStrokeFarthestDelta = CGPoint(x: dx, y: dy)
                    }
                }
                let stabilization = tool == .tape ? 90 :
                    penSettings.options(activePenFamily).subtype.stabilization
                // Do not average away short turns in fast handwriting.
                let isFastMainNib = tool == .fineliner &&
                    ["brush", "fountain"].contains(penSettings.options(.main).activeKind)
                let fountain = tool == .fineliner && penSettings.options(.main).activeKind == "fountain"
                let adjusted = fountain ? min(85, stabilization) :
                    (isFastMainNib || tool == .pencil ? min(25, stabilization) : stabilization)
                if adjusted > 0 { stabilizeCurrentStroke(amount: adjusted) }
                if tool == .drawShape && liveRawSamples.count > 8,
                   let first = page.strokes.last?.samples.first?.point {
                    // The farthest normalized sample is updated on append;
                    // rescale that delta here so zoom during contact retains
                    // the prior screen-space 30pt test without rescanning ink.
                    let travelled = hypot(liveStrokeFarthestDelta.x * pageFrame.width,
                                          liveStrokeFarthestDelta.y * pageFrame.height) > 30
                    if travelled {
                        let close = hypot((point.x - first.x) * pageFrame.width,
                                          (point.y - first.y) * pageFrame.height) < 15
                        reportSnap(close ? first : nil, tip: point)
                    }
                }
                if tool == .drawShape, update.timestamp - lastShapePreviewTime >= 0.09 {
                    lastShapePreviewTime = update.timestamp
                    let recognized = ShapeRecognition.recognize(
                        page.strokes[page.strokes.count - 1].samples, pageWidth: pageFrame.width)
                    previewShape = recognized.map { snappingRecognizedLine($0, touch: touch) }
                } else if tool != .drawShape && penSettings.options(activePenFamily).drawAndHold && tool != .tape {
                    scheduleShapeHold(at: update.location(in: self))
                }
            } else {
                // Page-width units yield a physically round eraser at every zoom.
                var erasePoints: [CGPoint] = []
                if let last = lastEraserPoint {
                    let distance = hypot(point.x - last.x, (point.y - last.y) * InkGeometry.pageAspect)
                    let count = min(64, max(1, Int(ceil(distance / (eraserRadiusInPage / 2)))))
                    erasePoints.reserveCapacity(count)
                    for step in 1...count {
                        let t = CGFloat(step) / CGFloat(count)
                        erasePoints.append(CGPoint(x: last.x + (point.x - last.x) * t,
                                                   y: last.y + (point.y - last.y) * t))
                    }
                } else {
                    erasePoints.append(point)
                }
                eraseAtPoints(erasePoints)
                lastEraserPoint = point
                previewOverlay.location = update.location(in: self)
            }
        }
        predictedGhostSamples = tool == .eraser ? [] :
            (event?.predictedTouches(for: touch) ?? []).map { sample($0) }
        updatePredictedGhost()
        let predictionDirty = previousPrediction.isNull ? predictedGhostRect :
            predictedGhostRect.isNull ? previousPrediction :
            previousPrediction.union(predictedGhostRect)
        invalidateInk(predictionDirty)
        invalidateInkTail()
        updateHoverCursor() // The topmost Pencil shadow follows contact, too.
    }

    private func stabilizeCurrentStroke(amount: Int) {
        guard let last = page.strokes.indices.last,
              liveRawSamples.count == page.strokes[last].samples.count,
              liveRawSamples.count >= 4 else { return }
        let count = liveRawSamples.count
        let radius = min(12, 3 + amount / 10)
        let firstWeight = Double(amount) / 100 * 0.85
        let secondWeight = 0.10 + Double(amount) * 0.004
        // Bounded tail: O(radius²) per Pencil sample, not O(total stroke²).
        // Keep the first sample and the newest point fixed at all times.
        let first = max(0, count - 3 * radius - 4)
        stabilizeScratch.removeAll(keepingCapacity: true)
        stabilizeScratch.reserveCapacity(count - first)
        stabilizeScratch.append(contentsOf: liveRawSamples[first..<count])
        if count > 2 {
            for index in max(1, first)..<(count - 1) {
                let before = liveRawSamples[index - 1]
                let after = liveRawSamples[index + 1]
                stabilizeScratch[index - first].x +=
                    ((before.x + after.x) / 2 - liveRawSamples[index].x) * firstWeight
                stabilizeScratch[index - first].y +=
                    ((before.y + after.y) / 2 - liveRawSamples[index].y) * firstWeight
            }
        }
        for index in max(1, count - 2 * radius - 2)..<(count - 1) {
            let left = max(first, index - radius)
            let right = min(count - 1, index + radius)
            var sumX = 0.0, sumY = 0.0, total = 0.0
            for neighbor in left...right {
                let weight = Double(radius + 1 - abs(index - neighbor))
                sumX += stabilizeScratch[neighbor - first].x * weight
                sumY += stabilizeScratch[neighbor - first].y * weight
                total += weight
            }
            let edge = min(1.0, Double(min(index, count - 1 - index)) / Double(radius))
            let blend = secondWeight * edge
            let base = stabilizeScratch[index - first]
            page.strokes[last].samples[index].x = base.x + (sumX / total - base.x) * blend
            page.strokes[last].samples[index].y = base.y + (sumY / total - base.y) * blend
        }
    }

    private func scheduleShapeHold(at point: CGPoint) {
        guard heldShape == nil else { return }
        let nextPoint = normalized(point)
        if holdTimer != nil && hypot((nextPoint.x - holdPoint.x) * pageFrame.width,
                                     (nextPoint.y - holdPoint.y) * pageFrame.height) < 3 {
            return // Pencil jitter must not postpone the one-second hold.
        }
        holdTimer?.invalidate()
        holdPoint = nextPoint
        holdTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            guard let self, self.activePencil != nil, self.tool != .eraser,
                  self.tool != .lasso, self.tool != .tape,
                  self.penSettings.options(self.activePenFamily).drawAndHold,
                  let index = self.page.strokes.indices.last else { return }
            let samples = self.page.strokes[index].samples
            let polygon = ShapeChains.contour(samples.map(\.point),
                                              pageWidth: self.pageFrame.width)
            let fitted = ShapeRecognition.recognize(samples, pageWidth: self.pageFrame.width)
            // Four vertices including the closing point are a triangle. An
            // ellipse fit may have a low radial error on a soft triangle; its
            // strong corners must win. Rectangles retain their dedicated fit.
            let shape: InkShape?
            if let polygon, polygon.vertices.count == 4 ||
                (polygon.vertices.count >= 6 && fitted?.kind != .rectangle) {
                shape = polygon
            } else { shape = fitted ?? polygon }
            guard let shape else { return }
            self.heldShape = shape
            self.page.strokes[index].setShape(shape)
            let dirty = self.dirtyRect(for: self.page.strokes[index], frame: self.pageFrame)
            self.invalidateInk(dirty)
            let location = self.hoverOverlay.location
            if #available(iOS 17.5, *) {
                self.canvasFeedback.pathCompleted(at: location)
            } else {
                self.shapeFeedback.impactOccurred()
            }
        }
    }

    private func schedulePasteHold(_ touch: UITouch, point: CGPoint) {
        fingerHoldTimer?.invalidate()
        fingerHoldTimer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: false) { [weak self, weak touch] _ in
            guard let self, let touch else { return }
            let tracking = touch === self.lassoTouch || touch === self.transformTouch ||
                self.fingerDown[touch] != nil
            guard tracking, self.containsPage(point) else { return }
            let current = touch.location(in: self)
            guard hypot(current.x - point.x, current.y - point.y) < 8 else { return }
            if touch === self.lassoTouch {
                self.lassoTouch = nil
                self.lassoPoints.removeAll()
                self.updateSelectionOverlay()
            }
            if touch === self.transformTouch { self.finishSelectionTransform(cancelled: true) }
            self.fingerDown.removeValue(forKey: touch)
            // A hold in an active selection is intentionally silent. Only an
            // empty paper region may show the native insertion action.
            if self.selectedIDs.isEmpty { self.showPasteContext(at: current) }
        }
    }

    @objc private func handleCanvasPinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            guard activePencil == nil else { return }
            stopSpring()
            if transformTouch != nil { finishSelectionTransform(cancelled: true) }
            fingerHoldTimer?.invalidate()
            gestureHadMultipleFingers = true
            recognizerPinching = true
            gesturePan = pan
            gestureZoom = zoom
            recognizerPinchCenter = gesture.location(in: self)
        case .changed:
            guard recognizerPinching else { return }
            let center = gesture.location(in: self)
            let scale = max(0.2, min(5, gesture.scale))
            let pageX = (recognizerPinchCenter.x - canvasRect.midX - gesturePan.x) / zoom
            let pageY = (recognizerPinchCenter.y - canvasRect.midY - gesturePan.y) / zoom
            gestureZoom = min(maximumZoom + 3, max(0.5, gestureZoom * pow(scale, 1.6)))
            zoom = rubberBandZoom(gestureZoom)
            viewportCacheNeedsRebuild = true
            gesturePan = CGPoint(x: center.x - canvasRect.midX - pageX * zoom,
                                 y: center.y - canvasRect.midY - pageY * zoom)
            pan = rubberBand(gesturePan)
            recognizerPinchCenter = center
            gesture.scale = 1
            panVelocity = .zero
            updateLaserVisibleRegion()
            invalidateInk(bounds)
            updateHoverCursor()
            updateSelectionOverlay()
        case .ended, .cancelled, .failed:
            recognizerPinching = false
            gestureZoom = zoom
            gesturePan = pan
            if fingers.isEmpty { startSpring() }
        default: break
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        stopSpring()
        for touch in touches.sorted(by: { $0.type == .pencil && $1.type != .pencil }) {
            if draggingFloating { continue }
            if touch.type == .pencil {
                if consumedWindowTouches.contains(touch) { continue }
                let location = touch.location(in: self)
                if containsPage(location) &&
                   (penPanel != nil || openPopover != nil || preparedPanelKind != nil) &&
                   !barContainer.frame.contains(location) &&
                   !(floatingBar.isHidden == false && floatingBar.frame.contains(location)) &&
                   !historyBar.frame.contains(location) &&
                   !(selectionBar.isHidden == false && selectionBar.frame.contains(location)) &&
                   !(penPanel != nil && penBubble.frame.contains(location)) &&
                   !(openPopover != nil && popover.frame.contains(location)) &&
                   !(preparedPanelKind != nil && preparedPanel.frame.contains(location)) {
                    consumedWindowTouches.insert(touch)
                    closePenPanel(animated: true)
                    closePopover(animated: true)
                    closePreparedPanel(restoreTool: true)
                    suppressHoverUntilLift = true
                    windowDismissalLiftObserved = false
                    dismissedHoverPoint = location
                    hoverExpiry?.invalidate()
                    hoverActive = false
                    suppressWindowHoverImmediately()
                    updateHoverCursor()
                    continue
                }
                guard activePencil == nil, scrubOriginal == nil else { continue }
                stopSpring()
                fingerHoldTimer?.invalidate()
                if transformTouch != nil { finishSelectionTransform(cancelled: true) }
                fingers.removeAll()
                fingerDown.removeAll()
                // A palm that landed just before the tip must not keep the
                // existing pan/pinch reference alive while Pencil is writing.
                panVelocity = .zero
                gesturePan = pan; gestureZoom = zoom
                gestureHadMultipleFingers = false
                resetPinchReference()
                // Laser can begin in the empty former Bar 3 strip too; a
                // captured Pencil line subsequently crosses Bars 1/2/3.
                if !containsPage(touch.location(in: self)) && preparedTool != .laser {
                    outsidePencilDown[touch] = touch.location(in: self)
                    continue
                }
                if preparedTool == .note {
                    let before = page.strokes
                    let color = NoteColorDock.colors[noteDock.selectedIndex]
                    let note = StickyNoteGeometry.make(at: normalized(location), color: color,
                        size: CGSize(width: 220 / max(1, pageFrame.width),
                                     height: 150 / max(1, pageFrame.height)))
                    page.strokes.append(note)
                    commitSelectionMutation(before)
                    select(.lasso)
                    selectSingleStroke(note.id)
                    performSelectionAction(.resize, feedback: false)
                    continue
                }
                if preparedTool == .laser {
                    if laserPointMode {
                        if laserPositionIsAllowed(location) {
                            laserTouch = touch
                            laserOverlay.pointMode = true
                            laserOverlay.contact = location
                            laserOverlay.hover = nil
                            laserOverlay.setNeedsDisplay()
                        }
                    } else if laserTouch == nil { startLaserLine(touch) }
                    continue
                }
                if preparedTool != nil { continue }
                if tool == .lasso {
                    activePencil = touch
                    updateHistoryButtons()
                    let location = touch.location(in: self)
                    pasteMenuVisible = false
                    // A newly tapped topmost ink line takes precedence over
                    // the old selection's large interior/handle hit region.
                    if !selectedIDs.isEmpty {
                        let selectedParents = Set(selectedStrokes.compactMap(\.noteParent))
                        let unselected = page.strokes.filter { ink in
                            !selectedIDs.contains(ink.id) && !selectedParents.contains(ink.id) &&
                            !(ink.noteParent.map { selectedIDs.contains($0) } ?? false) &&
                            filtered(ink, lasso: true) &&
                            (ink.noteParent == nil || tappableNoteGeometry(ink))
                        }
                        // Duplicate copies often overlap their originals by
                        // 18pt. In resize mode, the copied frame/grips own the
                        // touch: an old stroke beneath must not steal it.
                        let onCopy = selectionResize && (selectionContains(normalized(location)) ||
                            selectionOverlay.resizeHandles().contains {
                                hypot($0.x - location.x, $0.y - location.y) < 22
                            })
                        if !onCopy, let hit = SelectionGeometry.hit(normalized(location),
                            strokes: unselected, radius: 9 / max(1, pageFrame.width),
                            includePen: true) {
                            selectSingleStroke(hit)
                            if page.strokes.first(where: { $0.id == hit })?.isNote == true {
                                performSelectionAction(.resize, feedback: false)
                            }
                            activePencil = nil
                            updateHistoryButtons()
                            continue
                        }
                    }
                    if let sheet = note(at: normalized(location)), !sheet.noteCollapsed,
                       let inkID = SelectionGeometry.hit(normalized(location),
                            strokes: page.strokes.filter {
                                $0.noteParent == sheet.id && tappableNoteGeometry($0)
                            }, radius: 10 / max(1, pageFrame.width), includePen: true),
                       !selectedIDs.contains(inkID) {
                        selectSingleStroke(inkID)
                        activePencil = nil
                        updateHistoryButtons()
                        continue
                    }
                    if startSelectionTransform(touch, at: location) {
                        schedulePasteHold(touch, point: location)
                    } else {
                        // A nearby selected grip must never turn into a fresh
                        // lasso point when the gesture begins at the page edge.
                        let grip = selectionOverlay.shapeHandles.map(selectionOverlay.screen) +
                            selectionOverlay.resizeHandles()
                        let point = normalized(location)
                        let onSelection = selectionContains(point)
                        if !selectedIDs.isEmpty && (onSelection || grip.contains(where: {
                            hypot($0.x - location.x, $0.y - location.y) < 17
                        })) {
                            activePencil = nil
                            updateHistoryButtons()
                            continue
                        }
                        if !selectedIDs.isEmpty { clearSelection() }
                        // One continuous gesture deselects AND draws the new lasso.
                        lassoTouch = touch
                        lassoPoints = [normalized(location)]
                        updateSelectionOverlay()
                        schedulePasteHold(touch, point: location)
                    }
                    continue
                }
                holdTimer?.invalidate()
                holdTimer = nil
                pendingHistoryBefore = page.strokes
                liveRawSamples.removeAll(keepingCapacity: true)
                liveStrokeMaxNormalizedExtent = 0
                liveStrokeFarthestDelta = .zero
                heldShape = nil
                previewShape = nil
                lastShapePreviewTime = 0
                lastSnapAnchor = nil
                lastFeedbackSnapAnchor = nil
                strokeStartSnap = tool == .drawShape &&
                    penSettings.options(.shape).alignShapes
                    ? nearestShapeAnchor(to: normalized(touch.location(in: self)),
                                         excludingCurrent: false) : nil
                // Joining a new stroke at an old endpoint is silent; only
                // dragging an endpoint INTO an anchor gives snap feedback.
                activePencil = touch
                hoverGrainSequence &+= 1
                updateHistoryButtons()
                strokeStart = touch.timestamp
                angleSnapDirection = nil
                lastEraserPoint = nil
                eraserDirtyRegion = .null
                eraserCachedStrokeCount = tool == .eraser ? inkLayerCount : -1
                eraserNoteID = tool == .eraser ? note(at: normalized(location))?.id : nil
                if tool != .eraser {
                    var ink = InkStroke(tool: tool, samples: [],
                        appearance: currentAppearance())
                    if StickyNoteGeometry.canAttach(ink) {
                        let tip = normalized(location)
                        ink.noteParent = page.strokes.last(where: {
                            $0.isNote && !$0.noteCollapsed &&
                            StickyNoteGeometry.contains(tip, note: $0)
                        })?.id
                    }
                    appendStrokeAndIndex(ink)
                    if #available(iOS 17.5, *) { canvasFeedback.prepare() }
                    else { shapeFeedback.prepare() }
                }
                previewOverlay.location = touch.location(in: self)
                updateHoverCursor()
                drawPencil(touch, event: event)
            } else if touch.type == .direct {
                guard activePencil == nil, scrubOriginal == nil else { continue }
                // A second finger cancels a direct shape drag and takes over
                // navigation rather than getting rejected by transformTouch.
                if let first = transformTouch, first.type == .direct {
                    finishSelectionTransform(cancelled: true)
                    let firstPoint = first.location(in: self)
                    fingers[first] = firstPoint
                    fingerDown[first] = firstPoint
                    gesturePan = pan; gestureZoom = zoom
                    panVelocity = .zero
                }
                let location = touch.location(in: self)
                let nearPencil = CACurrentMediaTime() < pencilIntentUntil &&
                    hypot(location.x - pencilPosition.x,
                          location.y - pencilPosition.y) < 140
                // Large contacts and touches around an active/hovering tip
                // are palm contacts; retain normal one-/two-finger navigation
                // when the Pencil is elsewhere or has been put down.
                // UIKit already distinguishes Pencil from direct touches.
                // Reject a broad palm near the hovering tip, not an ordinary
                // second finger trying to pinch while Pencil is nearby.
                guard touch.majorRadius < 42 &&
                    !(nearPencil && touch.majorRadius > 32) else { continue }
                fingerDown[touch] = location
                // A tap on another note wins over the stale selection's
                // bounding box; an already-selected sheet remains draggable.
                let pendingNote = containsPage(location) ? note(at: normalized(location)) : nil
                if let pendingNote, !selectedIDs.contains(pendingNote.id) {
                    clearSelection()
                }
                if startSelectionTransform(touch, at: location) {
                    schedulePasteHold(touch, point: location)
                    continue
                }
                // Deselect on touchdown, not on lift after a possible pan.
                // Toolbar/window touches never reach this canvas path.
                if tool == .lasso && !selectedIDs.isEmpty &&
                   !selectionContains(normalized(location)) {
                    clearSelection()
                }
                if fingers.isEmpty {
                    gestureHadMultipleFingers = false
                    gesturePan = pan; gestureZoom = zoom
                    panVelocity = .zero; panSampleTime = touch.timestamp
                }
                fingers[touch] = location
                if fingers.count >= 2 { gestureHadMultipleFingers = true }
                if fingers.count == 1 { schedulePasteHold(touch, point: location) }
                else { fingerHoldTimer?.invalidate() } // Pinch is never a long-press menu.
            }
        }
        resetPinchReference()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if touch === transformTouch {
                let origin = selectionOverlay.screen(transformStart)
                let position = touch.location(in: self)
                if hypot(position.x - origin.x, position.y - origin.y) > 8 {
                    fingerHoldTimer?.invalidate()
                }
                updateSelectionTransform(touch)
            }
            else if touch === lassoTouch {
                let point = normalized(touch.location(in: self))
                if let first = lassoPoints.first {
                    if hypot((point.x - first.x) * pageFrame.width,
                             (point.y - first.y) * pageFrame.height) > 8 {
                        fingerHoldTimer?.invalidate()
                    }
                    if lassoMode == .rectangle {
                        lassoPoints = [first, CGPoint(x: point.x, y: first.y), point,
                                       CGPoint(x: first.x, y: point.y)]
                    } else if let last = lassoPoints.last,
                              hypot((point.x - last.x) * pageFrame.width,
                                    (point.y - last.y) * pageFrame.height) > 2 {
                        lassoPoints.append(point)
                    }
                    updateSelectionOverlay()
                }
            } else if touch === laserTouch {
                if laserPointMode {
                    laserOverlay.contact = touch.location(in: self)
                    laserOverlay.setNeedsDisplay()
                } else {
                    let updates = event?.coalescedTouches(for: touch) ?? [touch]
                    for update in updates { appendLaserLine(update) }
                }
            } else if touch === activePencil { drawPencil(touch, event: event) }
            if let start = fingerDown[touch] {
                let loc = touch.location(in: self)
                if hypot(loc.x - start.x, loc.y - start.y) > 8 { fingerHoldTimer?.invalidate() }
            }
        }
        let oldFingers = fingers
        for touch in touches where fingers[touch] != nil { fingers[touch] = touch.location(in: self) }
        let positions = Array(fingers.values)
        if positions.count >= 2 && canvasPinch == nil && !recognizerPinching {
            panVelocity = .zero
            let center = CGPoint(x: (positions[0].x + positions[1].x) / 2,
                                 y: (positions[0].y + positions[1].y) / 2)
            let distance = hypot(positions[0].x - positions[1].x, positions[0].y - positions[1].y)
            if let previous = lastPinchCenter, let previousDistance = lastPinchDistance,
               previousDistance > 1 {
                gestureZoom = min(maximumZoom + 3, max(0.5, gestureZoom * pow(distance / previousDistance, 1.4)))
                let displayedZoom = rubberBandZoom(gestureZoom)
                viewportCacheNeedsRebuild = true
                let previousPageX = (previous.x - canvasRect.midX - gesturePan.x) / zoom
                let previousPageY = (previous.y - canvasRect.midY - gesturePan.y) / zoom
                gesturePan = CGPoint(x: center.x - canvasRect.midX - previousPageX * displayedZoom,
                                     y: center.y - canvasRect.midY - previousPageY * displayedZoom)
                zoom = displayedZoom
                pan = rubberBand(gesturePan)
                updateLaserVisibleRegion()
                invalidateInk(bounds)
                updateHoverCursor()
            }
            lastPinchCenter = center
            lastPinchDistance = distance
        } else if positions.count == 1, !recognizerPinching, let touch = fingers.keys.first,
                  let before = oldFingers[touch], let after = fingers[touch] {
            let dx = (after.x - before.x) * 1.08
            let dy = (after.y - before.y) * 1.08
            gesturePan.x += dx
            gesturePan.y += dy
            let dt = touch.timestamp - panSampleTime
            if dt > 0.004 && dt < 0.15 {
                let vx = max(-4000, min(4000, dx / dt))
                let vy = max(-4000, min(4000, dy / dt))
                panVelocity = CGPoint(x: panVelocity.x * 0.35 + vx * 0.65,
                                      y: panVelocity.y * 0.35 + vy * 0.65)
            }
            panSampleTime = touch.timestamp
            pan = rubberBand(gesturePan)
            updateLaserVisibleRegion()
            invalidateInk(bounds)
            updateHoverCursor()
        }
        if !selectedIDs.isEmpty { updateSelectionOverlay() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let endedActivePencil = activePencil.map { touches.contains($0) } ?? false
        let endedTool = tool
        finishTouches(touches, event: event, cancelled: false)
        let strokeID = page.strokes.last?.id
        if endedActivePencil {
            if endedTool == .eraser {
                let region = eraserDirtyRegion
                let previousStrokeCount = eraserCachedStrokeCount
                eraserDirtyRegion = .null
                eraserCachedStrokeCount = -1
                if !region.isNull && !rebakeInkRegion(
                    region, previousStrokeCount: previousStrokeCount) {
                    // Index updates are already committed; only the raster cache
                    // needs the full-render safety fallback.
                    rebuildInkLayers(rebuildIndex: false)
                }
            } else if endedTool != .lasso {
                if let strokeID, let stroke = indexedStrokesByID[strokeID]?.stroke {
                    commitStrokeToCache(stroke)
                } else if let strokeID, page.strokes.contains(where: { $0.id == strokeID }) {
                    rebuildInkLayers()
                }
            }
        }
#if DEBUG
        appendPerfCSV(toolName: endedTool.rawValue)
#endif
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        let cancelledTool = tool
        finishTouches(touches, event: event, cancelled: true)
        if cancelledTool == .eraser {
            eraserDirtyRegion = .null
            eraserCachedStrokeCount = -1
        }
#if DEBUG
        appendPerfCSV(toolName: cancelledTool.rawValue)
#endif
    }

    private func activeTextInputFrames() -> [CGRect] {
        var frames: [CGRect] = []
        func collect(_ view: UIView, visible: Bool) {
            let isVisible = visible && !view.isHidden && view.alpha > 0.01
            guard isVisible else { return }
            if (view is UITextField || view is UITextView),
               !view.bounds.isEmpty {
                frames.append(view.convert(view.bounds, to: self))
            }
            for child in view.subviews { collect(child, visible: isVisible) }
        }
        collect(self, visible: true)
        return frames
    }

    private var laserWindowOpen: Bool {
        penPanel != nil || openPopover != nil || preparedPanelKind != nil ||
            !activeTextInputFrames().isEmpty
    }

    private func laserOcclusionRects() -> [CGRect] {
        var rects: [CGRect] = []
        if !barContainer.isHidden {
            // barContainer includes the outward corner arcs' 23pt reach so they
            // can render correctly. Laser masking stops at Bar 2's body edge,
            // leaving the page directly below the toolbar drawable.
            let frame = barContainer.frame
            rects.append(CGRect(x: frame.minX, y: frame.minY, width: frame.width,
                                height: max(0, frame.height - barCornerRadius)))
        }
        if !floatingBar.isHidden { rects.append(floatingBar.frame) }
        if !historyBar.isHidden { rects.append(historyBar.frame) }
        if !selectionBar.isHidden { rects.append(selectionBar.frame) }
        if openPopover != nil { rects.append(popover.frame) }
        if penPanel != nil { rects.append(penBubble.frame) }
        if preparedPanelKind != nil { rects.append(preparedPanel.frame) }
        rects += activeTextInputFrames()
        return rects.filter { !$0.isNull && !$0.isEmpty && $0.intersects(bounds) }
    }

    private func updateLaserVisibleRegion() {
        laserOverlay.paper = pageFrame
        laserOverlay.contentRect = pageFrame.intersection(canvasRect)
        laserOverlay.exclusionRects = laserOcclusionRects()
    }

    private func laserPositionIsAllowed(_ point: CGPoint) -> Bool {
        updateLaserVisibleRegion()
        guard preparedTool == .laser, !draggingFloating, containsPage(point),
              !laserWindowOpen else { return false }
        return !laserOverlay.exclusionRects.contains { $0.contains(point) }
    }

    private func startLaserLine(_ touch: UITouch) {
        guard laserTouch == nil else { return }
        let point = touch.location(in: self)
        guard laserPositionIsAllowed(point) else { return }
        laserTouch = touch
        laserLineNeedsBreak = false
        laserOverlay.pointMode = false
        let force = touch.force / max(0.1, touch.maximumPossibleForce)
        laserOverlay.marks.append(LaserMark(points: [point], pointMode: false,
            width: 11 + 5 * min(1, max(0, force))))
        laserExpiry?.invalidate()
        laserFadeLink?.invalidate()
        laserFadeLink = nil
        laserOverlay.marksOpacity = 1
        laserOverlay.hover = nil
        laserOverlay.setNeedsDisplay()
    }

    private func appendLaserLine(_ touch: UITouch) {
        guard touch === laserTouch, let index = laserOverlay.marks.indices.last else { return }
        let point = touch.location(in: self)
        guard laserPositionIsAllowed(point) else {
            laserLineNeedsBreak = true
            return
        }
        let resumesAfterBlockedArea = laserLineNeedsBreak
        if resumesAfterBlockedArea {
            laserOverlay.marks[index].pathBreaks.insert(laserOverlay.marks[index].points.count)
            laserLineNeedsBreak = false
        }
        if !resumesAfterBlockedArea,
           let previous = laserOverlay.marks[index].points.last,
           hypot(point.x - previous.x, point.y - previous.y) < 0.8 { return }
        laserOverlay.marks[index].points.append(point)
        let force = touch.force / max(0.1, touch.maximumPossibleForce)
        laserOverlay.marks[index].width = max(laserOverlay.marks[index].width,
            11 + 5 * min(1, max(0, force)))
        if laserOverlay.marks[index].points.count > 480 {
            let oldPoints = laserOverlay.marks[index].points
            let oldBreaks = laserOverlay.marks[index].pathBreaks
            var kept = Array(stride(from: 0, to: oldPoints.count, by: 2))
            if kept.last != oldPoints.indices.last { kept.append(oldPoints.count - 1) }
            var compressedBreaks: Set<Int> = []
            if kept.count > 1 {
                for newIndex in 1..<kept.count {
                    let lower = kept[newIndex - 1]
                    let upper = kept[newIndex]
                    if oldBreaks.contains(where: { $0 > lower && $0 <= upper }) {
                        compressedBreaks.insert(newIndex)
                    }
                }
            }
            laserOverlay.marks[index].points = kept.map { oldPoints[$0] }
            laserOverlay.marks[index].pathBreaks = compressedBreaks
        }
        laserOverlay.setNeedsDisplay()
    }

    private func endLaserLine(_ touch: UITouch) {
        guard touch === laserTouch else { return }
        appendLaserLine(touch)
        laserTouch = nil
        laserLineNeedsBreak = false
        laserOverlay.contact = nil
        if let index = laserOverlay.marks.indices.last {
            laserOverlay.marks[index].pagePoints = laserOverlay.marks[index].points.map(normalized)
        }
        laserOverlay.setNeedsDisplay()
        renewLaserExpiry()
        updateHoverCursor()
    }

    private func finishTouches(_ touches: Set<UITouch>, event: UIEvent?, cancelled: Bool) {
        let releasedFinger = touches.contains { fingers[$0] != nil }
        let releasedPencil = touches.contains { $0 === activePencil }
        for touch in touches {
            if consumedWindowTouches.remove(touch) != nil {
                // Explicit release is proof of lift; hover can rearm later.
                windowDismissalLiftObserved = true
                hoverActive = false
                updateHoverCursor()
                continue
            }
            if touch === laserTouch {
                if laserPointMode {
                    laserTouch = nil
                    laserOverlay.contact = nil
                    laserOverlay.setNeedsDisplay()
                    updateHoverCursor()
                } else { endLaserLine(touch) }
                continue
            }
            if touch === activePencil && tool == .lasso {
                let stalePrediction = clearPredictedGhost()
                invalidateInk(stalePrediction)
                fingerHoldTimer?.invalidate()
                if touch === transformTouch {
                    if !cancelled { updateSelectionTransform(touch) }
                    finishSelectionTransform(cancelled: cancelled)
                } else if touch === lassoTouch {
                    if !cancelled { finishLasso(at: touch.location(in: self)) }
                    else { lassoPoints.removeAll(); updateSelectionOverlay() }
                    lassoTouch = nil
                }
                activePencil = nil
                updateHistoryButtons()
                updateHoverCursor()
            } else if touch === activePencil {
                holdTimer?.invalidate()
                holdTimer = nil
                if !cancelled { drawPencil(touch, event: event) }
                let stalePrediction = clearPredictedGhost()
                invalidateInk(stalePrediction)
                heldShape = nil
                strokeStartSnap = nil
                lastSnapAnchor = nil
                lastFeedbackSnapAnchor = nil
                if tool != .eraser, page.strokes.last?.samples.isEmpty == true {
                    let beforeRemoval = page.strokes
                    let removed = page.strokes.removeLast()
                    synchronizeStrokeIndex(from: beforeRemoval, changedIDs: [removed.id],
                        historySourceIndices: [beforeRemoval.count - 1],
                        historyTargetIndices: [])
                }
                if cancelled, let before = pendingHistoryBefore {
                    page.strokes = before
                    pendingHistoryBefore = nil
                    invalidateInkLayers()
                    rebuildInkLayers()
                    invalidateInk(bounds)
                    angleSnapDirection = nil
                } else {
                    recordCompletedGesture()
                    angleSnapDirection = nil
                }
                activePencil = nil
                liveRawSamples.removeAll(keepingCapacity: true)
                liveStrokeMaxNormalizedExtent = 0
                liveStrokeFarthestDelta = .zero
                updateHistoryButtons()
                lastEraserPoint = nil
                eraserNoteID = nil
                // Hover recognition may pause during contact. Show a provisional
                // cursor immediately after lift, then expire it if hover does not resume.
                if hasSeenPencilHover && !suppressHoverUntilLift {
                    hoverActive = true
                    hoverOverlay.location = touch.location(in: self)
                    hoverExpiry?.invalidate()
                    hoverExpiry = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: false) { [weak self] _ in
                        self?.hoverActive = false
                        self?.updateHoverCursor()
                    }
                }
                updateHoverCursor() // Never fade the shadow between touch and hover.
                if let queued = queuedTool {
                    queuedTool = nil
                    select(queued.tool, pencilGesture: queued.pencil)
                } else if tool == .eraser && autoDeselectEraser && !cancelled {
                    select(lastNonEraserTool)
                }
            }
            if touch === transformTouch {
                if !cancelled { updateSelectionTransform(touch) }
                finishSelectionTransform(cancelled: cancelled)
            } else if let start = fingerDown[touch],
                      activePencil == nil && !cancelled && !pasteMenuVisible && !gestureHadMultipleFingers &&
                      hypot(touch.location(in: self).x - start.x,
                            touch.location(in: self).y - start.y) < 8 {
                if containsPage(start), let found = note(at: normalized(start)) {
                    if found.noteCollapsed { toggleNote(found.id) }
                    else {
                        let internalHit = SelectionGeometry.hit(normalized(start),
                            strokes: page.strokes.filter {
                                $0.noteParent == found.id && tappableNoteGeometry($0)
                            }, radius: 12 / max(1, pageFrame.width), includePen: true)
                        select(.lasso)
                        if let internalHit { selectSingleStroke(internalHit) }
                        else {
                            selectSingleStroke(found.id)
                            performSelectionAction(.resize, feedback: false)
                        }
                    }
                } else if containsPage(start), preparedTool == nil {
                    if toggleTape(at: normalized(start)) {
                        if !selectedIDs.isEmpty { clearSelection() }
                    } else {
                        let note = note(at: normalized(start))
                        let insideInk = note.flatMap { sheet in
                            SelectionGeometry.hit(normalized(start), strokes: page.strokes.filter {
                                $0.noteParent == sheet.id && tappableNoteGeometry($0)
                            }, radius: 12 / max(1, pageFrame.width), includePen: true)
                        }
                        let hit = insideInk ?? note.flatMap { lassoIncludeNotes ? $0.id : nil } ??
                            SelectionGeometry.hitShape(normalized(start),
                                strokes: page.strokes.filter { $0.noteParent == nil },
                                radius: 14 / max(1, pageFrame.width))
                        if preparedTool == nil, let hit,
                           let stroke = page.strokes.first(where: { $0.id == hit }),
                           (stroke.noteParent != nil || filtered(stroke, lasso: true)) {
                            if stroke.isNote && stroke.noteCollapsed { toggleNote(hit) }
                            else {
                                select(.lasso)
                                selectSingleStroke(hit)
                                if stroke.isNote { performSelectionAction(.resize, feedback: false) }
                            }
                        } else if !selectedIDs.isEmpty && !selectionContains(normalized(start)) {
                            clearSelection()
                        }
                    }
                } else if !selectedIDs.isEmpty { clearSelection() }
            }
            if let start = outsidePencilDown.removeValue(forKey: touch), !cancelled,
               hypot(touch.location(in: self).x - start.x,
                     touch.location(in: self).y - start.y) < 8, !selectedIDs.isEmpty {
                clearSelection()
            }
            fingerDown.removeValue(forKey: touch)
            fingers.removeValue(forKey: touch)
        }
        fingerHoldTimer?.invalidate()
        resetPinchReference()
        if (releasedFinger || releasedPencil) && fingers.isEmpty && !recognizerPinching {
            gesturePan = pan
            gestureZoom = zoom
            startSpring()
        }
    }

    private func resetPinchReference() {
        lastPinchCenter = nil
        lastPinchDistance = nil
        if fingers.count >= 2 {
            let positions = Array(fingers.values)
            lastPinchCenter = CGPoint(x: (positions[0].x + positions[1].x) / 2,
                                      y: (positions[0].y + positions[1].y) / 2)
            lastPinchDistance = hypot(positions[0].x - positions[1].x,
                                      positions[0].y - positions[1].y)
        }
    }

    private func panLimit(_ dimension: CGFloat, viewport: CGFloat) -> CGFloat {
        guard pageSize.width > 0 else { return 0 }
        // Keep the pinch anchor while temporarily rubber-banding below 1x.
        // At rest, a fully visible sheet must return to its original limit.
        guard fingers.count >= 2 || zoom < 1 ||
              pageSize.width * zoom > canvasRect.width ||
              pageSize.height * zoom > canvasRect.height else { return 0 }
        // As soon as ANY edge is no longer fully visible, EACH edge may reach
        // the center of the viewport, independently of zoom or aspect ratio.
        // The other edge stays at or past the center: the sheet cannot disappear.
        return dimension * zoom / 2
    }

    private func constrained(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(panLimit(pageSize.width, viewport: canvasRect.width),
                       max(-panLimit(pageSize.width, viewport: canvasRect.width), point.x)),
                y: min(panLimit(pageSize.height, viewport: canvasRect.height),
                       max(-panLimit(pageSize.height, viewport: canvasRect.height), point.y)))
    }

    private func rubberBandZoom(_ requested: CGFloat) -> CGFloat {
        if requested > maximumZoom {
            let excess = requested - maximumZoom
            let resistance: CGFloat = 0.34
            return maximumZoom + resistance * excess / (resistance + excess)
        }
        guard requested < 1 else { return requested }
        // Same diminishing resistance as dragging past a page boundary: the
        // whole sheet can compress a little, but cannot be zoomed out freely.
        let excess = 1 - requested
        let resistance: CGFloat = 0.12
        return 1 - resistance * excess / (resistance + excess)
    }

    private func rubberBand(_ point: CGPoint) -> CGPoint {
        func softened(_ value: CGFloat, limit: CGFloat) -> CGFloat {
            guard abs(value) > limit else { return value }
            let excess = abs(value) - limit
            let resistance: CGFloat = 52
            return (value < 0 ? -1 : 1) * (limit + resistance * excess / (resistance + excess))
        }
        return CGPoint(x: softened(point.x, limit: panLimit(pageSize.width, viewport: canvasRect.width)),
                       y: softened(point.y, limit: panLimit(pageSize.height, viewport: canvasRect.height)))
    }

    private func restingPanTarget(at settledZoom: CGFloat) -> CGPoint {
        // The release destination is independent of transient pinch and of
        // the zoom's intermediate animation frames at the fit threshold.
        if pageSize.width * settledZoom <= canvasRect.width &&
           pageSize.height * settledZoom <= canvasRect.height { return .zero }
        let x = pageSize.width * settledZoom / 2
        let y = pageSize.height * settledZoom / 2
        return CGPoint(x: min(x, max(-x, pan.x)), y: min(y, max(-y, pan.y)))
    }

    private func startSpring() {
        let targetZoom = min(maximumZoom, max(1, zoom))
        springFreezePanTarget = abs(targetZoom - zoom) > 0.0003
        springPanTarget = restingPanTarget(at: targetZoom)
        let target = springPanTarget
        guard abs(targetZoom - zoom) > 0.0003 ||
              hypot(target.x - pan.x, target.y - pan.y) > 0.25 ||
              hypot(panVelocity.x, panVelocity.y) > 35 else {
            zoom = targetZoom
            pan = target
            // Preserve the retained raster through the release; draw scales it
            // into the final frame instead of rebuilding at the settled zoom.
            viewportCacheNeedsRebuild = false
            updateLaserVisibleRegion()
            invalidateInk(bounds)
            return
        }
        spring?.invalidate()
        spring = CADisplayLink(target: self, selector: #selector(springStep))
        spring?.preferredFramesPerSecond = 60
        spring?.add(to: .main, forMode: .common)
    }

    private func stopSpring() { spring?.invalidate(); spring = nil; panVelocity = .zero }

    @objc private func springStep() {
        if hypot(panVelocity.x, panVelocity.y) > 8 {
            pan = rubberBand(CGPoint(x: pan.x + panVelocity.x / 60,
                                     y: pan.y + panVelocity.y / 60))
            panVelocity.x *= 0.95
            panVelocity.y *= 0.95
        } else { panVelocity = .zero }
        let targetZoom = min(maximumZoom, max(1, zoom))
        zoom += (targetZoom - zoom) * 0.12
        // Preserve ordinary finger-pan inertia. Only a zoom release freezes
        // the center target across the fit-to-viewport threshold.
        if !springFreezePanTarget { springPanTarget = restingPanTarget(at: targetZoom) }
        let target = springPanTarget
        pan.x += (target.x - pan.x) * 0.12
        pan.y += (target.y - pan.y) * 0.12
        if abs(targetZoom - zoom) < 0.0003 &&
           hypot(target.x - pan.x, target.y - pan.y) < 0.25 &&
           hypot(panVelocity.x, panVelocity.y) < 8 {
            zoom = targetZoom
            pan = target
            stopSpring()
            // Settling stops animation only; the page stays on its retained
            // source raster and is scaled by drawCachedInk at the new zoom.
            viewportCacheNeedsRebuild = false
        }
        updateLaserVisibleRegion()
        invalidateInk(bounds)
        updateHoverCursor()
        updateSelectionOverlay()
    }

    @objc private func handleHover(_ recognizer: UIHoverGestureRecognizer) {
        hoverExpiry?.invalidate()
        switch recognizer.state {
        case .began, .changed:
            // Fresh airborne tracking recovers even if UIKit never forwarded
            // touchesEnded for a window-dismissal tap. Contact never revives it.
            guard recognizer.altitudeAngle > 0 else { return }
            if suppressHoverUntilLift {
                // A fresh .changed is only valid AFTER a real Pencil lift,
                // never while the dismissal tap is still held down.
                let airborne = recognizer.location(in: self)
                let movedAway = hypot(airborne.x - dismissedHoverPoint.x,
                                      airborne.y - dismissedHoverPoint.y) > 20
                guard windowDismissalLiftObserved && !shadowContact && movedAway else { return }
                consumedWindowTouches.removeAll()
                suppressHoverUntilLift = false
                windowDismissalLiftObserved = false
            }
            if !shadowContact { pencilOnAccessory = false }
            if !hoverActive { hoverGrainSequence &+= 1 }
            hasSeenPencilHover = true
            suppressHoverUntilLift = false
            pencilPosition = recognizer.location(in: self)
            pencilIntentUntil = CACurrentMediaTime() + 0.7
            hoverActive = true
            hoverOverlay.location = recognizer.location(in: self)
            hoverOverlay.azimuth = recognizer.azimuthAngle(in: self)
            hoverOverlay.altitude = recognizer.altitudeAngle
            // The contextual quarter-ring is fixed where Squeeze opened it.
            if #available(iOS 17.5, *) {
                currentNibRoll = recognizer.rollAngle
                if abs(recognizer.rollAngle) > 0.001 { observedPencilRoll = true }
            }
            updateHoverCursor()
        case .ended, .cancelled, .failed:
            hoverActive = false
            pencilOnAccessory = false
            // A contact ending is not a fresh airborne hover pose. The next
            // .began/.changed hover event explicitly clears suppression.
            updateHoverCursor()
        default: break
        }
    }

    private func suppressWindowHoverImmediately() {
        hoverOverlay.layer.removeAllAnimations()
        hoverOverlay.alpha = 0
        hoverOverlay.showShadow = false
        shadowTargetVisible = false
        previewOverlay.layer.removeAllAnimations()
        previewOverlay.alpha = 0
        previewTargetVisible = false
        laserOverlay.hover = nil
        laserOverlay.setNeedsDisplay()
        // Keep the last real Pencil pose. Never teleport its shadow to .zero.
    }

    private func updateHoverCursor() {
        let position = hoverOverlay.location
        let previewPosition = activePencil != nil && tool == .eraser
            ? previewOverlay.location : position
        let overControls = (preparedPanelKind != nil && preparedPanel.frame.contains(position)) ||
            barContainer.frame.contains(position) ||
            (!floatingBar.isHidden && floatingBar.frame.contains(position)) ||
            historyBar.frame.contains(position) ||
            (openPopover != nil && popover.frame.contains(position)) ||
            (penPanel != nil && penBubble.frame.contains(position))
        let anyWindowOpen = penPanel != nil || openPopover != nil || preparedPanelKind != nil
        let suppressPreview = suppressHoverUntilLift || anyWindowOpen || draggingFloating ||
            pencilOnAccessory || overControls || (shadowContact && activePencil == nil)
        laserOverlay.pointMode = laserPointMode
        updateLaserVisibleRegion()
        let laserBlocked = suppressHoverUntilLift || anyWindowOpen || draggingFloating ||
            pencilOnAccessory || !laserPositionIsAllowed(position)
        laserOverlay.hover = !laserBlocked && preparedTool == .laser &&
            hoverActive && laserTouch == nil ? position : nil
        // The mark opacity is independent of the live cursor and shadow.
        laserOverlay.setNeedsDisplay()
        let showPreview = preparedTool == nil && tool != .lasso && !suppressPreview && containsPage(previewPosition) &&
            (activePencil != nil && tool == .eraser || hoverActive && activePencil == nil)
        if showPreview {
            previewOverlay.location = previewPosition
            previewOverlay.paper = pageFrame.intersection(canvasRect)
            previewOverlay.tool = tool
            previewOverlay.inkDiameter = inkWidth
            let mainOptions = penSettings.options(.main)
            previewOverlay.fountainNib = tool == .fineliner && mainOptions.activeKind == "fountain"
            previewOverlay.fountainRounding = mainOptions.subtype.rounding
            previewOverlay.fountainPressure = mainOptions.subtype.pressure
            previewOverlay.fountainForce = fountainHoverForce
            previewOverlay.fountainRoll = mainOptions.subtype.fountainRotation ? -currentNibRoll : 0
            previewOverlay.fountainSharpness = mainOptions.subtype.sharpness
            previewOverlay.fullPage = pageFrame
            previewOverlay.pencilAltitude = hoverOverlay.altitude
            previewOverlay.pencilAzimuth = hoverOverlay.azimuth
            previewOverlay.grainSeed = UInt64(bitPattern: Int64(hoverGrainSequence))
            previewOverlay.grainZoom = zoom
            previewOverlay.markerRectangular = tool == .highlighter &&
                penSettings.options(.marker).activeKind == "rounded"
            let rotationFamily: PenFamily = tool == .tape ? .tape : .marker
            let rotateNib: Bool = penSettings.options(rotationFamily).reactToRotation
            previewOverlay.nibRoll = rotateNib ? -currentNibRoll : 0
            let palette = penSettings.options(activePenFamily)
            let selectedHex = palette.colors[palette.activeColor]
            previewOverlay.inkColor = PenPalette.color(selectedHex)
            previewOverlay.eraserDiameter = 2 * eraserRadius
            previewOverlay.eraserNoteClip = nil
            previewOverlay.eraserOcclusions = []
            if tool == .eraser {
                let noteID = activePencil != nil ? eraserNoteID :
                    note(at: normalized(previewPosition))?.id
                let notes = page.strokes.filter(\.isNote)
                func screenRect(_ note: InkStroke) -> CGRect {
                    let box = StickyNoteGeometry.rect(note)
                    return CGRect(x: pageFrame.minX + box.minX * pageFrame.width,
                                  y: pageFrame.minY + box.minY * pageFrame.height,
                                  width: box.width * pageFrame.width,
                                  height: box.height * pageFrame.height)
                }
                if let noteID, let sheet = notes.first(where: { $0.id == noteID }) {
                    previewOverlay.eraserNoteClip = screenRect(sheet)
                } else {
                    previewOverlay.eraserOcclusions = notes.map(screenRect)
                }
            }
            previewOverlay.isTouching = activePencil != nil && tool == .eraser
            previewOverlay.setNeedsDisplay()
        }
        // Keep the last drawn preview in place while fading OUT. Clearing the
        // drawing first would make the alpha animation visually instantaneous.
        if suppressPreview && !showPreview {
            previewOverlay.layer.removeAllAnimations()
            previewOverlay.alpha = 0
            previewTargetVisible = false
        } else if previewTargetVisible != showPreview {
            previewTargetVisible = showPreview
            UIView.animate(withDuration: showPreview ? 0.28 : 0.40,
                           delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.previewOverlay.alpha = showPreview ? 1 : 0
            }
        }

        let toolbarPoint = lowerBar.convert(position, from: self)
        let lassoHovered = hoverActive && activePencil == nil && lassoButton.frame.contains(toolbarPoint)
        let penHovered = hoverActive && activePencil == nil && penButton.frame.contains(toolbarPoint)
        let eraserHovered = hoverActive && activePencil == nil && eraserButton.frame.contains(toolbarPoint)
        let enteringTool = lassoHovered && !lassoButton.isPencilHovered ||
                           penHovered && !penButton.isPencilHovered ||
                           eraserHovered && !eraserButton.isPencilHovered
        lassoButton.isPencilHovered = lassoHovered
        for (_, button) in preparedButtons {
            button.isPencilHovered = hoverActive && activePencil == nil &&
                button.convert(button.bounds, to: self).contains(position)
        }
        penButton.isPencilHovered = penHovered
        eraserButton.isPencilHovered = eraserHovered
        let historyPoint = historyBar.convert(position, from: self)
        undoButton.isPencilHovered = activePencil == nil && hoverActive && !shadowContact &&
            undoButton.frame.contains(historyPoint)
        redoButton.isPencilHovered = activePencil == nil && hoverActive && !shadowContact &&
            redoButton.frame.contains(historyPoint)
        let accessoryPoint = floatingBar.convert(position, from: self)
        modeButton.isPencilHovered = hoverActive && !shadowContact &&
            !modeButton.isHidden && modeButton.frame.contains(accessoryPoint)
        controlsButton.isPencilHovered = hoverActive && !shadowContact &&
            !controlsButton.isHidden && controlsButton.frame.contains(accessoryPoint)
        for button in sizeButtons {
            button.isPencilHovered = hoverActive && !shadowContact &&
                !button.isHidden && button.frame.contains(accessoryPoint)
        }
        for choice in modeChoices {
            let choicePoint = choice.convert(position, from: self)
            choice.isPencilHovered = openPopover == .modes && hoverActive && !shadowContact &&
                choice.bounds.contains(choicePoint)
        }
        for choice in lassoModeChoices {
            let choicePoint = choice.convert(position, from: self)
            choice.isPencilHovered = openPopover == .lasso && hoverActive && !shadowContact &&
                choice.bounds.contains(choicePoint)
        }
        let extraRows: [(UIView, PopoverKind)] = extraEraserRows.map { ($0, .controls) } +
            extraLassoRows.map { ($0, .lasso) }
        for (row, kind) in [(filterHoverRow, PopoverKind.controls),
                            (autoHoverRow, .controls),
                            (lassoFilterHoverRow, .lasso),
                            (lassoRotationHoverRow, .lassoAdvanced),
                            (lassoCloseLoopHoverRow, .lassoAdvanced),
                            (lassoColorHoverRow, .lassoAdvanced),
                            (noteLassoRow, .lasso)] + extraRows {
            let point = row.convert(position, from: self)
            let hovered = openPopover == kind && hoverActive && !shadowContact &&
                row.bounds.contains(point)
            let alpha: CGFloat = hovered ? 1 : 0
            if row.alpha != alpha {
                UIView.animate(withDuration: 0.12, delay: 0,
                               options: [.beginFromCurrentState, .allowUserInteraction]) {
                    row.alpha = alpha
                }
            }
        }
        for (button, kind) in [(clearPageButton, PopoverKind.controls),
                               (resetEraserButton, .controls),
                               (lassoAdvancedButton, .lasso),
                               (lassoResetButton, .lassoAdvanced)] {
            let point = button.convert(position, from: self)
            button.isPencilHovered = openPopover == kind && hoverActive && !shadowContact &&
                button.bounds.contains(point)
        }
        for button in bar2Left + bar2Right + [homeButton] {
            let point = button.convert(position, from: self)
            button.isPencilHovered = hoverActive && !shadowContact && button.bounds.contains(point)
        }
        penDock.hover(at: penDock.convert(position, from: self),
                      active: hoverActive && !shadowContact && !penDock.isHidden)
        noteDock.hover(at: noteDock.convert(position, from: self),
                       active: hoverActive && !shadowContact && !noteDock.isHidden)
        for button in selectionBar.buttons.map({ $0.1 }) {
            let point = button.convert(position, from: self)
            button.isPencilHovered = hoverActive && !button.isHidden &&
                !selectionBar.isHidden && button.bounds.contains(point)
        }
        if enteringTool, #available(iOS 17.5, *) { canvasFeedback.prepare() }

        // Do not gate the shadow on a NONZERO roll: a perfectly upright
        // Pencil Pro reports zero roll and otherwise loses its shadow forever.
        let showShadow = !suppressHoverUntilLift &&
            (hoverActive || activePencil != nil || shadowContact)
        if showShadow {
            hoverOverlay.showShadow = true
            hoverOverlay.setNeedsDisplay()
        }
        if shadowTargetVisible != showShadow {
            shadowTargetVisible = showShadow
            UIView.animate(withDuration: showShadow ? 0.32 : 0.46,
                           delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.hoverOverlay.alpha = showShadow ? 1 : 0
            } completion: { finished in
                if finished && !showShadow && !self.shadowTargetVisible {
                    self.hoverOverlay.showShadow = false
                    self.hoverOverlay.setNeedsDisplay()
                }
            }
        }
    }
}

extension NotebookView: UIPencilInteractionDelegate {
    private func positionSqueezeRing(at point: CGPoint) {
        let radius: CGFloat = 159
        let x = min(max(radius + 8, point.x), max(radius + 8, bounds.width - radius - 8))
        let y = min(max(radius + 8, point.y), max(radius + 8, bounds.height - radius - 8))
        squeezeRing.frame = CGRect(x: x - radius, y: y - radius,
                                   width: radius * 2, height: radius * 2)
    }

    private func hideSqueezeRing() {
        guard !squeezeRing.isHidden else { return }
        squeezeRing.layer.removeAllAnimations()
        UIView.animate(withDuration: 0.11, animations: {
            self.squeezeRing.alpha = 0
        }, completion: { _ in
            if self.squeezeRing.alpha == 0 { self.squeezeRing.isHidden = true }
        })
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction,
                           didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard UIPencilInteraction.preferredSqueezeAction == .showContextualPalette else { return }
        if squeeze.phase == .began { squeezeArmed = true }
        else if squeeze.phase == .ended {
            if squeezeArmed { squeezeArmed = false; return }
        } else { return }
        if !squeezeRing.isHidden { hideSqueezeRing(); return }
        let location = squeeze.hoverPose?.location ??
            (hasSeenPencilHover ? hoverOverlay.location : CGPoint(x: bounds.midX, y: bounds.midY))
        positionSqueezeRing(at: location)
        squeezeRing.direction = hoverOverlay.azimuth
        squeezeRing.layer.removeAllAnimations()
        squeezeRing.alpha = 0
        squeezeRing.isHidden = false
        bringSubviewToFront(squeezeRing)
        bringSubviewToFront(hoverOverlay) // Only the Pencil shadow covers it.
        UIView.animate(withDuration: 0.11) { self.squeezeRing.alpha = 1 }
    }
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction,
                           didReceiveTap tap: UIPencilInteraction.Tap) {
        togglePencilTool()
    }

    // Keep double tap working on iPadOS 17.0–17.4 without calling a deprecated
    // API on newer versions. UIKit uses the new callback when available.
    @available(iOS, introduced: 12.1, deprecated: 17.5)
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        if #available(iOS 17.5, *) { return }
        togglePencilTool()
    }
}

// Pencil hover and ordinary finger/Pencil presses use the SAME feedback.
// This button never changes the drawing tool or intercepts dock gestures.
private final class HistoryButton: UIButton {
    private let glyph = UIImageView()
    func setArtwork(_ image: UIImage?) {
        glyph.image = image?.withRenderingMode(.alwaysOriginal)
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        if glyph.superview == nil { addSubview(glyph) }
        glyph.alpha = showsUnavailable ? 0.42 : 1
    }
    var wasPressedByPencil = false
    var showsUnavailable = false { didSet {
        if showsUnavailable != oldValue { updateAppearance() }
    } }
    var isScrubbing = false { didSet { updateAppearance() } }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    var isPencilHovered = false { didSet {
        if isPencilHovered != oldValue { updateAppearance() }
    } }

    override var isHighlighted: Bool { didSet {
        if isHighlighted != oldValue { updateAppearance() }
    } }

    override var isEnabled: Bool { didSet {
        if isEnabled != oldValue { updateAppearance() }
    } }

    func updateAppearance() {
        let color: UIColor = isScrubbing ? AppTheme.modeRest :
            isHighlighted ? AppTheme.pressed :
            isPencilHovered && isEnabled ? AppTheme.hover : .clear
        // A disabled icon is NEUTRAL GRAY, without a green fill or glow.
        // While drawing, showsUnavailable is frozen by updateHistoryButtons().
        glyph.alpha = showsUnavailable ? 0.42 : 1
        UIView.animate(withDuration: 0.16, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.backgroundColor = color
            self.transform = self.isHighlighted
                ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        }
        layer.cornerRadius = 11
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = CGRect(x: (bounds.width - 27) / 2,
                             y: (bounds.height - 27) / 2, width: 27, height: 27)
        layer.shadowPath = UIBezierPath(roundedRect: bounds,
            cornerRadius: 11).cgPath
    }
}

// The translucent gray frame is a SIBLING behind the selection tile. A
// selected button therefore remains white on hover; gray appears around it.
private final class ToolButton: UIButton {
    private let glyph = UIImageView()
    var iconTrailingSpace: CGFloat = 0 { didSet { setNeedsLayout() } }
    func setArtwork(_ image: UIImage?) {
        glyph.image = image?.withRenderingMode(.alwaysOriginal)
        glyph.contentMode = .scaleAspectFit
        glyph.isUserInteractionEnabled = false
        if glyph.superview == nil { addSubview(glyph) }
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let available = max(0, bounds.width - iconTrailingSpace)
        glyph.frame = CGRect(x: (available - 29) / 2,
                             y: (bounds.height - 29) / 2, width: 29, height: 29)
    }
    weak var hoverFrame: UIView?
    var onPressedChange: (() -> Void)?
    var wasPressedByPencil = false
    var isSelectedTool = false { didSet {
        if isSelectedTool != oldValue { updateAppearance() }
    } }
    var isPencilHovered = false { didSet {
        if isPencilHovered != oldValue { updateAppearance() }
    } }

    override var isHighlighted: Bool { didSet {
        if isHighlighted != oldValue { updateAppearance() }
    } }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        wasPressedByPencil = touches.contains { $0.type == .pencil }
        super.touchesBegan(touches, with: event)
    }

    private func updateAppearance() {
        let pressed = isHighlighted
        let visible = pressed || isPencilHovered
        let scale = pressed ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.transform = scale
            self.hoverFrame?.transform = scale
            self.hoverFrame?.alpha = visible && !self.isSelectedTool ? 1 : 0
        }
        onPressedChange?()
    }
}

// One vector preview for both tools; radius/ink width come from the SAME
// constants as rendering and erasing, then scale with the page, not the screen.
private final class ToolPreviewOverlay: UIView {
    var location: CGPoint = .zero
    var paper: CGRect = .zero
    var fullPage: CGRect = .zero
    var pencilAltitude: CGFloat = .pi / 2
    var pencilAzimuth: CGFloat = 0
    var grainSeed: UInt64 = 0
    var grainZoom: CGFloat = 1
    var tool: DrawingTool = .fineliner
    var inkDiameter: CGFloat = 1.8
    var markerRectangular = false
    var fountainNib = false
    var fountainRounding = 0
    var fountainPressure = 2
    var fountainForce: CGFloat = 0.5
    var fountainSharpness = 50
    var fountainRoll: CGFloat = 0
    var nibRoll: CGFloat = 0
    var inkColor: UIColor = UIColor(red: 0.13, green: 0.17, blue: 0.15, alpha: 1)
    var eraserDiameter: CGFloat = 20
    var eraserNoteClip: CGRect?
    var eraserOcclusions: [CGRect] = []
    var isTouching = false

    override func draw(_ rect: CGRect) {
        guard !paper.isNull, paper.contains(location),
              let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.saveGState()
        ctx.clip(to: paper)
        if tool == .eraser {
            if let eraserNoteClip { ctx.clip(to: eraserNoteClip) }
            else if !eraserOcclusions.isEmpty {
                let visible = UIBezierPath(rect: paper)
                for note in eraserOcclusions { visible.append(UIBezierPath(rect: note)) }
                visible.usesEvenOddFillRule = true
                ctx.addPath(visible.cgPath)
                ctx.clip(using: .evenOdd)
            }
        }
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        switch tool {
        case .lasso: return
        case .fineliner, .highlighter, .pencil, .tape, .drawShape:
            if tool == .pencil {
                ctx.setFillColor(inkColor.cgColor)
                PencilGrain.draw(in: ctx, at: location, diameter: inkDiameter,
                    altitude: pencilAltitude, azimuth: pencilAzimuth, force: 0.18,
                    seed: grainSeed, particleScale: grainZoom)
                break
            }
            let radius = inkDiameter / 2
            ctx.setFillColor(inkColor.withAlphaComponent(tool == .highlighter ? 0.5 : 0.9).cgColor)
            if tool == .tape {
                ctx.addPath(TapeNib.sweptPath(points: [location],
                                              height: max(8, inkDiameter), rolls: [nibRoll]))
                ctx.fillPath()
            } else if fountainNib {
                // Hover is one real nib impression, not an artificial short
                // stroke with two tapered caps. The same one-sample geometry
                // is used for an actual Pencil tap.
                let nib = FountainNib.sweptPath(points: [location],
                    forces: [fountainForce], rolls: [fountainRoll],
                    baseWidth: inkDiameter, pressure: fountainPressure,
                    rounding: fountainRounding, sharpness: fountainSharpness,
                    rotates: true)
                ctx.addPath(nib)
                ctx.fillPath()
            } else if markerRectangular {
                ctx.addPath(MarkerNib.sweptPath(points: [location],
                                                 inkWidth: inkDiameter, rolls: [nibRoll]))
                ctx.fillPath()
            } else {
                ctx.fillEllipse(in: CGRect(x: location.x - radius, y: location.y - radius,
                                           width: inkDiameter, height: inkDiameter))
            }
        case .eraser:
            let radius = eraserDiameter / 2
            let circle = CGRect(x: location.x - radius, y: location.y - radius,
                                width: eraserDiameter, height: eraserDiameter)
            if isTouching {
                ctx.setFillColor(UIColor(white: 0.42, alpha: 0.18).cgColor)
                ctx.fillEllipse(in: circle)
            }
            ctx.setStrokeColor(UIColor(white: 0.38, alpha: 0.80).cgColor)
            ctx.setLineWidth(max(1.1, min(2.3, 1.2 * eraserDiameter / 24)))
            ctx.strokeEllipse(in: circle)
        }
        ctx.restoreGState()
    }
}

// A separate, pass-through overlay keeps the projected shadow above every toolbar.
private final class PencilHoverOverlay: UIView {
    var location: CGPoint = .zero
    var azimuth: CGFloat = 0
    var altitude: CGFloat = .pi / 2
    var showShadow = false

    override func draw(_ rect: CGRect) {
        guard showShadow, let ctx = UIGraphicsGetCurrentContext() else { return }
        drawShadow(in: ctx)
    }

    private func drawShadow(in ctx: CGContext) {
        // 2.25× the previous silhouette. Upright => short visible shaft;
        // shallow shading => a long projected shaft and correspondingly long fade.
        let direction = CGVector(dx: cos(azimuth), dy: sin(azimuth))
        let normal = CGVector(dx: -direction.dy, dy: direction.dx)
        let tilt = pow(max(0, min(1, 1 - altitude / (.pi / 2))), 1.5)
        let scale: CGFloat = 2.25
        // At full sideways tilt the shaft and its fade are 1.5× longer.
        let length = (76 + 92 * tilt) * scale * (1 + 0.5 * tilt)
        // A fixed shaft thickness at EVERY altitude and roll angle.
        let halfWidth: CGFloat = 23
        // Upright => compact triangle; maximum sideways tilt retains V1's
        // 91-point triangle. Only its LENGTH follows the pencil's attitude.
        let shoulderX: CGFloat = 46 + 45 * tilt
        let tipX: CGFloat = 9
        let tipHalfWidth: CGFloat = 6 // Keep the approved rounded nib.
        // Each shoulder uses a *quadratic fillet* controlled by the actual
        // triangle/shaft intersection. Its tangents follow the sloping side
        // and then the horizontal shaft, with no overshoot or flattened tip.
        let cut = min(10, (shoulderX - tipX) * 0.23)
        let tipSlope = (halfWidth - tipHalfWidth) / (shoulderX - tipX)
        let shoulderSide = halfWidth - tipSlope * cut
        func p(_ forward: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: location.x + direction.dx * forward + normal.dx * side,
                    y: location.y + direction.dy * forward + normal.dy * side)
        }
        let path = UIBezierPath()
        // Straight triangular flanks until the short shoulder fillet.
        path.move(to: p(tipX, -tipHalfWidth))
        path.addLine(to: p(shoulderX - cut, -shoulderSide))
        path.addQuadCurve(to: p(shoulderX + cut, -halfWidth),
                          controlPoint: p(shoulderX, -halfWidth))
        path.addLine(to: p(length - halfWidth * 0.7, -halfWidth))
        path.addQuadCurve(to: p(length, -halfWidth * 0.3),
                          controlPoint: p(length, -halfWidth))
        path.addLine(to: p(length, halfWidth * 0.3))
        path.addQuadCurve(to: p(length - halfWidth * 0.7, halfWidth),
                          controlPoint: p(length, halfWidth))
        path.addLine(to: p(shoulderX + cut, halfWidth))
        path.addQuadCurve(to: p(shoulderX - cut, shoulderSide),
                          controlPoint: p(shoulderX, halfWidth))
        path.addLine(to: p(tipX, tipHalfWidth))
        path.addQuadCurve(to: p(tipX, -tipHalfWidth), controlPoint: p(-5, 0))
        path.close()
        ctx.saveGState()
        ctx.addPath(path.cgPath)
        ctx.clip()
        // 84% transparent at the tip (was 70%); the far end fades to zero.
        // At a vertical angle the body vanishes quickly; when shading the
        // gradient covers almost the entire, much longer body.
        let fadeEnd = length * (0.65 + 0.35 * tilt) // The longer tip stays visible upright.
        let colors = [UIColor.black.withAlphaComponent(0.16).cgColor,
                      UIColor.black.withAlphaComponent(0.12).cgColor,
                      UIColor.black.withAlphaComponent(0).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                     colors: colors, locations: [0, 0.24, 1]) {
            ctx.drawLinearGradient(gradient, start: p(0, 0), end: p(fadeEnd, 0), options: [])
        }
        ctx.restoreGState()
    }
}

// Screen-space ephemeral laser ink; it never enters page.strokes or undo history.
private struct LaserMark {
    var points: [CGPoint]
    let pointMode: Bool
    var pagePoints: [CGPoint]? = nil
    var pathBreaks: Set<Int> = []
    var width: CGFloat = 11
}

private final class LaserOverlay: UIView {
    var marks: [LaserMark] = []
    var marksOpacity: CGFloat = 1 { didSet { setNeedsDisplay() } }
    var paper: CGRect = .zero { didSet {
        if paper != oldValue { setNeedsDisplay() }
    } }
    var contentRect: CGRect = .zero { didSet {
        if contentRect != oldValue { setNeedsDisplay() }
    } }
    var exclusionRects: [CGRect] = [] { didSet {
        if exclusionRects != oldValue { setNeedsDisplay() }
    } }
    var hover: CGPoint?
    var contact: CGPoint?
    var pointMode = true

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let visiblePaper = contentRect.intersection(bounds)
        guard !visiblePaper.isNull, !visiblePaper.isEmpty else { return }
        ctx.saveGState()
        ctx.clip(to: visiblePaper)
        // Intersect one even-odd mask per blocked surface. Successive clips
        // subtract the UNION of overlapping bars/windows without parity holes.
        for exclusion in exclusionRects {
            let blocked = exclusion.intersection(visiblePaper)
            guard !blocked.isNull, !blocked.isEmpty else { continue }
            let allowed = UIBezierPath(rect: visiblePaper)
            allowed.append(UIBezierPath(rect: blocked))
            allowed.usesEvenOddFillRule = true
            ctx.addPath(allowed.cgPath)
            ctx.clip(using: .evenOdd)
        }
        // Compose all visible strokes into one path so crossings/retracing do
        // not stack red shadows. Gaps at blocked UI are separate subpaths.
        let lines = marks.filter { !$0.pointMode }
        if !lines.isEmpty {
            let combined = CGMutablePath()
            for mark in lines {
                let points = mark.pagePoints?.map { CGPoint(x: paper.minX + $0.x * paper.width,
                                                           y: paper.minY + $0.y * paper.height) } ?? mark.points
                guard points.count > 1 else { continue }
                for index in points.indices {
                    if index == 0 || mark.pathBreaks.contains(index) {
                        combined.move(to: points[index])
                    } else {
                        combined.addLine(to: points[index])
                    }
                }
            }
            ctx.saveGState()
            ctx.setAlpha(marksOpacity)
            drawLine(combined, width: lines.map(\.width).max() ?? 11, in: ctx)
            ctx.restoreGState()
        }
        if let point = contact ?? hover {
            if contact == nil { ctx.saveGState(); ctx.setAlpha(0.48) }
            drawPoint(point, in: ctx)
            if contact == nil { ctx.restoreGState() }
        }
        ctx.restoreGState()
    }

    private func drawPoint(_ point: CGPoint, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 9, color: UIColor.systemRed.cgColor)
        ctx.setFillColor(UIColor.systemRed.cgColor)
        ctx.fillEllipse(in: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12))
        ctx.setShadow(offset: .zero, blur: 0)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: point.x - 3.5, y: point.y - 3.5,
                                   width: 7, height: 7))
        ctx.restoreGState()
    }

    private func drawLine(_ path: CGPath, width: CGFloat, in ctx: CGContext) {
        guard !path.isEmpty else { return }
        // One continuous opaque white path, one red outline. Overlapping
        // translucent per-segment stamps caused the striped "snake" effect.
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setShadow(offset: .zero, blur: 9, color: UIColor.systemRed.cgColor)
        ctx.setStrokeColor(UIColor.systemRed.cgColor)
        ctx.setLineWidth(width)
        ctx.addPath(path)
        ctx.strokePath()
        ctx.setShadow(offset: .zero, blur: 0)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(max(4, width - 6))
        ctx.addPath(path)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
